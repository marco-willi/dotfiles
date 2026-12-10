# vast.ai GPU boxes

<!-- vastai-gpu skill template v2 -->

Scripts to rent a GPU on the vast.ai marketplace, push code and data, run one job under a hard time
cap, pull the results back and destroy the box. Configured through `.env` (see `.env.example`);
every local script loads it via `_common.sh`.

## Security model

A vast.ai host (on Community Cloud, an anonymous individual) has root on the machine. It can read
the container's files and environment and, we assume, its memory. vast.ai says so itself and advises
against putting credentials in instances. So by default **the box gets none of our secrets**:

| What | Where it lives | Sent to the box? |
| - | - | - |
| `VAST_API_KEY` (restricted, below) | local `.env` | no |
| Other keys in `.env` | local `.env` | no: `sync_up.sh` excludes `.env*`; only keys named in `VAST_BOX_ENV_KEYS` go to `.env.box` |
| SSH private key | local agent / `VAST_SSH_KEY_FILE` | no (`ForwardAgent=no`) |
| Code (the files git sees: tracked + untracked, not ignored) | rsync | yes, minus `.env*` and likely secret files (`VAST_SYNC_EXCLUDE`; listed as "Not sent") |
| Data in `scripts/vast/box-data.txt` | rsync | yes |
| Results (`<results-dir>`) | pulled back by `collect.sh` | created there |
| `CONTAINER_API_KEY`, `CONTAINER_ID` | injected by vast.ai into every container | already there |

The host can see the code, the data and the outputs, and could in principle tamper with results.
For confidential code/data or results that feed decisions, use Secure Cloud
(`list_offers.sh --secure`, vetted datacenters).

### Restricted local key

The web console only creates full-access keys. Mint a restricted one with the CLI, using a
full-access key once, and put only the restricted one in `.env`:

```bash
read -rs FULL_KEY    # paste the full-access key (not echoed, not in shell history)
vastai create api-key --name <project-name> --permission_file scripts/vast/perms.json --api-key "$FULL_KEY"
unset FULL_KEY
```

Put the printed key in `.env` as `VAST_API_KEY`, then delete the full-access key in the console. If
`~/.config/vastai/vast_api_key` exists (an earlier `vastai set api-key`), delete it too. The scripts
pass `--api-key "$VAST_API_KEY"` on every call, so they never fall back to a stored key.

`perms.json` grants `misc` (search offers), `user_read`, `instance_read` and `instance_write`. No
billing, no user writes (API-key management), no team access. A leaked key can still rent GPUs on
your credit, so keep the credit low and auto-top-up off: that is the spend limit.

## Prerequisites

- `vastai` CLI locally (`uv tool install vastai`; otherwise `uvx vastai` is used).
- `VAST_API_KEY` in `.env` (restricted, above).
- Your SSH public key on the account **before** renting: `vastai create ssh-key "$(cat ~/.ssh/id_ed25519.pub)"`.
- Local tools: `bash`, `python3`, `ssh`, `git`, rsync ≥ 3.1. Git Bash on Windows has no rsync and
  macOS ships an old or `openrsync` one: use the devcontainer or WSL, or `brew install rsync`.

## Workflow

```bash
./scripts/vast/list_offers.sh                # free: offers for VAST_GPU, cheapest first, bad hosts hidden
./scripts/vast/prepare.sh <offer> <fallback> --max-tries 3 --max-usd 1   # PAID: rent + checks + sync + env
./scripts/vast/remote.sh job --max-hours 4 python -u train.py   # run_capped.sh in tmux "job"
./scripts/vast/collect.sh --max-hours 4      # right away, in the background: waits, pulls, destroys
./scripts/vast/remote.sh log                 # after the first step: OOM? sane step time?
./scripts/vast/remote.sh gpu                 # ~15 min in: clocks under the real load
./scripts/vast/list_instances.sh             # confirm nothing is left (everything listed bills)
```

`prepare.sh <offer>` runs `setup_instance.sh` (rent, wait until running + SSH, power limit, load
test if the image has torch, apt tools) and then the steps below. Without offers it prepares the
box that is already rented. The single steps also work on their own: `sync_up.sh`,
`remote.sh setup`, `remote.sh burn`.

`remote.sh` runs the on-box scripts in `~/$VAST_REMOTE_DIR` and passes `VAST_REMOTE_DIR` /
`VAST_RESULTS_DIR` from your `.env`, so both sides agree. `remote.sh job` refuses to start a second
job and prints the first log lines; `remote.sh log` tails the newest log later; `remote.sh exec`
runs a command in the project dir with the env activated.

`run_capped.sh` runs the job under `timeout`, writes `<results-dir>/.job-done`, waits up to
`--pull-wait` minutes (default 60) for `collect.sh` to pull, and then destroys the box in any case.
This runs from an EXIT trap, so it also happens when the script fails early (a bad command line
too) or the tmux session is killed. The destroy call is retried five times.

Keep `collect.sh` running for the whole job; if it isn't, the box still destroys itself and the
results are lost. Never take "the tmux session is gone" or "SSH fails" as "the job is done, pull
later": by then the box may be gone. Give it the same `--max-hours` as the job. It pulls a
snapshot every `VAST_SNAPSHOT_MIN` (30) minutes, since hosts can die mid-job without an error. It
is the safety net on your machine for when the box can't end itself (host restart, the
self-destroy failing): if no `.job-done` shows up within that many hours +
`VAST_COLLECT_MARGIN_MIN` (default 30), it pulls what exists and destroys the instance.
`collect.sh --now` pulls a snapshot and keeps the box.

## Deadlines on every step (`prepare.sh`)

A host that is slow at one step tends to be slow at the next, and every minute bills. So each step
has a limit, the cheap checks run first, and a box that fails or overruns one is destroyed (nothing
of ours is on it yet) and recorded in the host record:

| Step | Script | Default limit | Catches |
| - | - | - | - |
| start | `setup_instance.sh` | 15 min (`VAST_START_SECS`) | box never `running`, or `exited` |
| ssh | `setup_instance.sh` | 5 min (`VAST_SSH_SECS`) | no SSH |
| power | `setup_instance.sh` | seconds | `power.limit` < 0.85 × default |
| burn | `setup_instance.sh` (torch image) or `prepare.sh` | 45 s test, 5 min limit | throttled clocks, low TFLOPS |
| tools | `setup_instance.sh` | 10 min (`VAST_TOOLS_SECS`) | slow package mirror |
| link | `prepare.sh` | 30 s for 64 MB (`VAST_LINK_SECS`) | slow link to the box |
| hf | `prepare.sh` | 60 s, ≥ 10 MB/s (`VAST_HF_SECS`, `VAST_HF_MIN_MBPS`) | Hugging Face unreachable or slow |
| sync | `prepare.sh` | 15 min (`VAST_SYNC_SECS`) | code + data push |
| env | `prepare.sh` | 30 min (`VAST_ENV_SECS`) | slow installs |
| prefetch | `prepare.sh` | 20 min (`VAST_PREFETCH_SECS`) | `VAST_PREFETCH_CMD`, if set |

The HF probe needs only `curl` on the box and downloads the first 256 MB of
`VAST_HF_PROBE_MODEL`'s first `.safetensors` file; set `VAST_SKIP_HF_CHECK=1` for jobs that
download nothing. Compiled dependencies (flash-attn, causal-conv1d) can take ~20 min to build:
raise `VAST_ENV_SECS` or use prebuilt wheels. `VAST_KEEP_FAILED=1` keeps a failed box for
debugging (it keeps billing).

**Retries.** With several offers, `prepare.sh` rents the next one after a failed box, until one is
ready, `--max-tries` boxes were rented or the failed boxes cost `--max-usd`. Each failed box is
reported with its cost. Prefer fallbacks on different hosts (the `host` column).

## Host record

Failures are remembered so the same bad cheap offer doesn't come back the next day.
`hosts.py` appends one JSON line per failed box (and an `ok` per prepared one) to
`VAST_HOSTS_FILE` (default `~/.local/state/vast/hosts.jsonl`, shared by all projects on this
machine). `list_offers.sh` hides what it blocks and marks known-good machines (`ok`) and hosts
(`host-ok`). Over the last `VAST_BLOCK_DAYS` (45) days:

- a **machine** is blocked after one failure at `start`, `power`, `burn` or `throttle`, or two at a
  network step (`ssh`, `link`, `hf`, `sync`, `tools`);
- a **host** is blocked after one `power` failure (its offer passed the advertised-power filter,
  so the host misreports) or failures on two different machines;
- `env` and `prefetch` overruns are recorded but never block: they are often our own dependencies.
  Failures on our side (bad arguments, OOM, the price ceiling) are not recorded at all.

```bash
python3 scripts/vast/hosts.py show                          # blocked and why, known-good
python3 scripts/vast/hosts.py block --host 12345 --reason "slow steps"
python3 scripts/vast/hosts.py unblock --machine 67890
./scripts/vast/terminate_instance.sh --failed throttle --detail "3.2 s/step at 15 min"
```

## Two boxes at once

The instance-id cache is per label (`/tmp/vast_instance_id_<label>`), so two sessions of one
project would share it. For a second box, give each session its own cache and confirm the second
rental explicitly:

```bash
# session A (as usual)
./scripts/vast/prepare.sh <offer-a>
# session B
export VAST_ID_CACHE=/tmp/vast_instance_id_<label>-b FORCE=1   # FORCE: other instances exist
./scripts/vast/prepare.sh <offer-b>
export VAST_INSTANCE_ID=$(cat "$VAST_ID_CACHE")               # pin it for every later script
```

Give each job its own `VAST_RESULTS_DIR` if both pull into the same repo.

## Project hook

`VAST_ON_EVENT="<command>"` (in `.env`) is called from the repo root as
`<command> launched|failed|prepared|finished|destroyed <instance-id> [<offer, step or exit code>]`,
e.g. to journal rentals or send a notification. A failing hook only warns. Keep project logic there
rather than in these scripts, so that upgrading them from the skill stays a plain diff.

## Capped or throttled GPUs

Some hosts cap the GPU's power limit or lock its clocks. The box rents at the full price but trains
much slower (seen: an RTX 6000 Ada at 180 of 300 W and 315 MHz, under half speed). Four checks:

1. **Before renting** (`list_offers.sh`): drops offers whose `gpu_max_power` (the host-reported
   limit) is below `VAST_MIN_POWER_FRAC` (default 0.85) × the card's stock power; the `W` column
   shows reported/stock watts. A mild cap (500 W on a 5090) costs a few percent; 0.95 would hide
   good cheap offers. `dlperf` and `total_flops` don't reflect caps. `--any-power` shows all.
2. **Right after SSH** (`setup_instance.sh`, seconds): `nvidia-smi` `power.limit` vs
   `power.default_limit`; below the same fraction, the box is destroyed. `[N/A]` skips the check.
3. **Load test** (`gpu_check.py`, ~45 s of bf16 matmuls, `VAST_GPU_CHECK_SECS`): fails when the
   median SM clock is below half of `clocks.max.sm`, a hardware/thermal slowdown is active in > 20%
   of samples, or TFLOPS are below `VAST_MIN_TFLOPS` (set it to ~0.7× what a good box of that card
   measured; the result is in `~/.vast_gpu_ok`). Only the second half of the samples counts. It
   runs in `setup_instance.sh` when the image has torch (the pytorch images do), else as
   `prepare.sh`'s burn step after the env setup; a failure destroys the box (exit code 3).
4. **Under the real job** (`remote.sh gpu`, ~15 min in): the same clock and slowdown rules over
   30 s of samples in which the GPU is busy. Seen: a box that passed the load test ran at 600 W
   and 607 MHz ("SW power cap") under sustained load, 3.2 s/step instead of ~0.9. Compare the
   job's own throughput with what that card did before; if it is clearly below, pull a snapshot
   and `terminate_instance.sh --failed throttle`.

What none of this sees before renting: `gpu_max_power` is self-reported and can be stale; clock
locks, thermal throttling under sustained load and power sag only show on the box. With a bare
CUDA image (no torch), a clock-locked box is caught only after the env setup (~10 min).

With the Makefile snippet: `make vast-offers | vast-list | vast-prepare OFFERS="<id> <id>" |
vast-up OFFER=<id> | vast-ssh | vast-sync | vast-setup-remote | vast-run HOURS=<H> CMD="<command>" |
vast-log | vast-gpu | vast-collect HOURS=<H> | vast-hosts | vast-terminate`.

## Billing notes

- Price = GPU $/h + disk (priced into `$/h` by `list_offers.sh`) + bandwidth per GB (`$/GB dn`).
  Large model or dataset downloads add up.
- A **stopped** instance still bills storage. Always destroy, never stop.
- Only on-demand offers are listed and rented. Interruptible (bid) boxes are cheaper but get paused
  when outbid, which a time-capped run can't plan around.
- `VAST_MIN_CUDA` must cover the CUDA version of the torch wheels you install (e.g. 12.8 for
  RTX 50xx / cu128); the host driver decides the maximum.

## First-box checks

1. **Self-destroy smoke test** (once per account, on the cheapest offer). The cost cap assumes the
   injected `CONTAINER_API_KEY` may *destroy* the instance, not just stop it. Check that:

   ```bash
   ./scripts/vast/setup_instance.sh <cheap-offer> && ./scripts/vast/sync_up.sh
   ./scripts/vast/remote.sh job --pull-wait 0 true
   sleep 60
   ./scripts/vast/list_instances.sh    # must show nothing (not "stopped"/"exited")
   ```

   If the instance is still listed, the key can't destroy it: destroy with `terminate_instance.sh`
   and rely on `collect.sh` (deadline) to end runs.
2. `nvidia-smi`, the `torch.cuda.is_available()` line from `setup_remote.sh`, and the
   `gpu_check.py` output (clocks, watts, TFLOPS). Note the TFLOPS of a good box per card and set
   `VAST_MIN_TFLOPS` from it.
3. Throughput and peak memory on a short run before a long one, on the first box of each card ×
   model size; consumer cards (24/32 GB) may need a smaller batch than an A100/H100 (seen: a 4B
   model at batch 16 OOMs on 32 GB). Note the batch size that fits and the step time per card:
   the step time is what the throttle check at ~15 min compares against.
4. Optional: the scope of `CONTAINER_API_KEY`. On the box,
   `curl -s -H "Authorization: Bearer $KEY" https://console.vast.ai/api/v0/instances/` with the key
   from `/proc/1/environ`. If it lists other instances, it is account-wide; note it here.
