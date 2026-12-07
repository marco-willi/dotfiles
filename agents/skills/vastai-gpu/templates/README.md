# vast.ai GPU boxes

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
./scripts/vast/list_offers.sh                # free: offers for VAST_GPU, cheapest first
./scripts/vast/setup_instance.sh <offer-id>  # PAID: rent, wait until running + ssh, GPU checks, apt rsync/tmux
./scripts/vast/sync_up.sh                    # code (+ box-data.txt, + VAST_BOX_ENV_KEYS) to the box
./scripts/vast/remote.sh setup               # one-time env setup on the box (setup_remote.sh)
./scripts/vast/remote.sh job --max-hours 4 python -u train.py   # run_capped.sh in tmux "job"
./scripts/vast/collect.sh --max-hours 4      # waits, pulls <results-dir>, destroys the box
./scripts/vast/list_instances.sh             # confirm nothing is left (everything listed bills)
```

`remote.sh` runs the on-box scripts in `~/$VAST_REMOTE_DIR` and passes `VAST_REMOTE_DIR` /
`VAST_RESULTS_DIR` from your `.env`, so both sides agree. `remote.sh job` refuses to start a second
job and prints the first log lines; `remote.sh log` tails the newest log later.

`run_capped.sh` runs the job under `timeout`, writes `<results-dir>/.job-done`, waits up to
`--pull-wait` minutes (default 60) for `collect.sh` to pull, and then destroys the box in any case.
This runs from an EXIT trap, so it also happens when the script fails early (a bad command line
too) or the tmux session is killed. The destroy call is retried five times.

Keep `collect.sh` running for the whole job; if it isn't, the box still destroys itself and the
results are lost. Give it the same `--max-hours` as the job. It is the safety net on your machine for
when the box can't end itself (host restart, the self-destroy failing): if no `.job-done` shows up
within that many hours + `VAST_COLLECT_MARGIN_MIN` (default 30), it pulls what exists and destroys
the instance. If the box stays unreachable and the instance is gone, it exits. `collect.sh --now`
pulls a snapshot and keeps the box.

`setup_instance.sh` destroys a new box right away if it never becomes usable (not running after 15
min, no SSH after 5 min, capped GPU, tool install failed); `VAST_KEEP_FAILED=1` keeps it for
debugging (it keeps billing).

## Capped or throttled GPUs

Some hosts cap the GPU's power limit or lock its clocks. The box rents at the full price but trains
much slower (seen: an RTX 6000 Ada at 180 of 300 W and 315 MHz, under half speed). Three checks:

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
   runs in `setup_instance.sh` when the image has torch (the pytorch images do), else at the end
   of `remote.sh setup`, which then destroys the box on failure (exit code 3).

What none of this sees before renting: `gpu_max_power` is self-reported and can be stale; clock
locks, thermal throttling under sustained load and power sag only show in the load test. With a
bare CUDA image (no torch), a clock-locked box is caught only after `remote.sh setup` installed the
environment (~10 min).

With the Makefile snippet: `make vast-offers | vast-list | vast-up OFFER=<id> | vast-ssh | vast-sync
| vast-setup-remote | vast-run HOURS=<H> CMD="<command>" | vast-log | vast-collect HOURS=<H> |
vast-terminate`.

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
3. Throughput and peak memory on a short run before a long one; consumer cards (24/32 GB) may need a
   smaller batch than an A100/H100.
4. Optional: the scope of `CONTAINER_API_KEY`. On the box,
   `curl -s -H "Authorization: Bearer $KEY" https://console.vast.ai/api/v0/instances/` with the key
   from `/proc/1/environ`. If it lists other instances, it is account-wide; note it here.
