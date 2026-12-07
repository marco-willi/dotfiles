---
name: vastai-gpu
description: >-
  Set up scripts, config and SSH access for vast.ai GPU instances in a repository: search the
  marketplace for offers, rent a box, SSH in, push code and data (no secrets by default), prepare
  the remote Python env, run a job under a hard time cap that destroys the box, pull results back,
  and destroy. Invoke when the user wants to use "vast.ai" / "vastai" GPU resources, add vast.ai
  scripts to a project, rent a cheap marketplace GPU (RTX 4090/5090, A100, H100), or fix/extend an
  existing scripts/vast setup. Trigger on phrases like "set up vast", "vast.ai gpu", "rent a 4090 on
  vast", "train on vastai", "launch a vast box", or "ssh into vast".
metadata:
  domain: compute
---

# vastai-GPU Skill

> **Invoke when:** User wants vast.ai marketplace GPUs (search, rent, access, run, collect,
> destroy) wired into a repo, or wants to operate an existing `scripts/vast/` setup.

## Overview

Copies a small, self-contained set of bash scripts into `scripts/vast/`, plus optional `.env`,
Makefile and README pieces. Templates live in `templates/` next to this file. Use them verbatim,
substituting the placeholders below. Nothing is written until the user confirms.

| Placeholder | Meaning | Default |
| - | - | - |
| `<project-name>` | kebab-case name: instance label, remote dir | current directory name |
| `<project_name>` | snake_case name: venv dir on the box | derived |
| `<results-dir>` | repo-relative dir the job writes to and `collect.sh` pulls | `outputs` |
| `<install-mode>` | `pip` or `uv`: how `setup_remote.sh` builds the env on the box | `pip` |
| `<pip-install-command>` | marks the pip-mode install line (into a `--system-site-packages` venv) | `pip install -q -e ".[dev]"` |
| `<uv-sync-command>` | marks the uv-mode install line | `uv sync` |

The two install placeholders are trailing comments on lines that already hold the default command:
replace the command on that line if needed and drop the marker; leave the unused mode's line as is
(that branch never runs). The remote and results
dirs used on the box come from the local `.env` (`remote.sh` passes them), so both sides agree.

It differs from a Lambda Labs setup in four ways that the scripts and rules below handle:

1. **Untrusted hosts.** vast.ai is a marketplace. On Community Cloud the host is an anonymous
   individual with root on the machine; they can read the container's files and environment (vast.ai
   says so itself). Default: **no secret of ours goes to the box.** Code and data are pushed from
   local, results are pulled back, and the box destroys itself with the per-instance
   `CONTAINER_API_KEY` that vast.ai injects. Secrets are sent only through an explicit allowlist.
2. **Offers, not instance types.** You pick a concrete machine (offer id) from a search, priced per
   hour plus storage and per-GB bandwidth. Prices and reliability vary by host.
3. **Billing traps.** A *stopped* instance still bills storage, so the scripts only ever *destroy*.
   A failed create can leave a stopped instance (`--cancel-unavail` prevents that).
4. **Throttled hosts.** Some hosts cap the GPU's power limit or lock its clocks and still charge
   full price; such a card can train at under half speed. `gpu_max_power` (host-reported, possibly
   stale) is the only signal before renting; `dlperf` and `total_flops` ignore caps. So:
   `list_offers.sh` drops offers below `VAST_MIN_POWER_FRAC` (0.85) × stock watts and shows a `W`
   column; `setup_instance.sh` checks `nvidia-smi` `power.limit` right after SSH and runs the
   `gpu_check.py` load test when the image has torch (else `remote.sh setup` runs it); a failed
   check destroys the box (cents instead of hours).

If the repo already has `scripts/vast/`, compare before overwriting: show what differs and only add
missing or new scripts unless the user says to replace.

---

## Template directory layout

```
templates/
  _common.sh            Sourced by all local scripts: .env, vastai CLI, vast_id, vast_ssh_target, SSH_OPTS
  list_offers.sh        Search offers for VAST_GPU, cheapest first, power-capped ones dropped (free)
  list_instances.sh     This account's instances with uptime and cost so far (read-only)
  setup_instance.sh     PAID: rent an offer, wait until running + ssh-reachable, GPU power/load
                        checks (destroys a capped box), apt install rsync/tmux
  gpu_check.py          Runs ON the box: ~45 s bf16 matmul load test; exit 3 if throttled/capped
  ssh.sh                SSH into the box (agent forwarding off; extra args = command or -L forward)
  sync_up.sh            rsync the files git sees, minus .env* and likely secret files (listed);
                        optional data list + env allowlist
  remote.sh             Local: `setup` (runs setup_remote.sh; destroys on exit 3), `job`
                        (run_capped.sh in tmux), `log`
  setup_remote.sh       Runs ON the box: GPU info, pip venv or uv env + project install, torch check,
                        gpu_check.py unless it already passed
  run_capped.sh         Runs ON the box: job under `timeout`, marker file, wait for pull, ALWAYS
                        destroy (EXIT trap: also on errors and signals)
  collect.sh            Local: wait for the marker, pull <results-dir>, destroy, confirm none left;
                        own deadline (--max-hours + margin) as the local backstop
  terminate_instance.sh Destroy an instance (non-interactive safe, FORCE=1)
  perms.json            Permissions for a restricted local API key (no billing, no key management)
  box-data.txt          Optional: data paths to push (rsync --files-from)
  README.md             Usage + security doc, copied to scripts/vast/README.md
  env.snippet           Appended to .env.example
  makefile.snippet      Appended to Makefile
```

---

## Step 1 — Gather choices

Ask in a single message:

1. **GPU and image**: `VAST_GPU` (default `RTX_4090`; others: `RTX_5090`, `RTX_3090`, `A100_SXM4`,
   `H100_SXM`, as vast.ai spells them), `VAST_MIN_CUDA` (default `12.4`; must be ≥ the CUDA of the
   torch wheels the project installs, e.g. `12.8` for Blackwell / cu128), `VAST_DISK_GB` (default
   `60`; weights + data + checkpoints), `VAST_IMAGE` (default
   `pytorch/pytorch:2.5.1-cuda12.4-cudnn9-devel`, torch preinstalled; or a bare
   `nvidia/cuda:<ver>-cudnn-devel-ubuntu22.04` when the project brings its own torch via uv).
2. **Host trust**: Community Cloud (cheapest) or Secure Cloud only (`list_offers.sh --secure`,
   vetted datacenters). Recommend Secure when results feed a decision and could be tampered with,
   or when the code/data are confidential.
3. **Remote install**: `pip` mode (default): `pip install -e ".[dev]"` into a
   `--system-site-packages` venv, which keeps the pytorch image's torch. `uv` mode (projects with a
   `uv.lock`): installs uv on the box, then `uv sync` with the project's GPU group/extra (e.g.
   `uv sync --group gpu`); the project brings its own torch, so a bare CUDA image is fine.
4. **Inputs**: does the job need local data on the box? If yes, list paths for
   `scripts/vast/box-data.txt` (pushed with rsync). Downloads on the box are fine only if they need
   no credentials (public HF models, public URLs).
5. **Secrets on the box** (`VAST_BOX_ENV_KEYS`): default **none**. If the job truly needs one (gated
   HF model → `HF_TOKEN`, W&B → `WANDB_API_KEY`), name each key; explain that the host can read it
   and suggest a scoped / short-lived token. Never the vast.ai account key.
6. **Results**: `<results-dir>` the job writes to (default `outputs`); `collect.sh` pulls it.
7. **Makefile**: add the `vast-*` targets? (only if a `Makefile` exists or the user wants one)
8. **Project name** (default: current directory name).

## Step 2 — Confirm

Print choices and the file tree before writing:

```
scripts/vast/
  _common.sh  list_offers.sh  list_instances.sh  setup_instance.sh  ssh.sh  sync_up.sh  remote.sh
  setup_remote.sh  gpu_check.py  run_capped.sh  collect.sh  terminate_instance.sh  perms.json
  README.md
  box-data.txt        (if inputs were listed)
.env.example          (append vast.ai block)
Makefile              (append vast-* targets, if chosen)
```

## Step 3 — Emit files

1. Copy `templates/*.sh`, `gpu_check.py`, `perms.json` and `README.md` to `scripts/vast/`,
   substituting the placeholders; `chmod +x scripts/vast/*.sh scripts/vast/gpu_check.py`.
2. In `setup_remote.sh`, set `<install-mode>` and the matching `<pip-install-command>` or
   `<uv-sync-command>`. Put the defaults from Step 1 in the env snippet and in the
   `list_offers.sh` / `setup_instance.sh` fallbacks.
3. If inputs were listed, write `scripts/vast/box-data.txt` from the template with those paths;
   otherwise skip it (`sync_up.sh` only pushes it when it exists).
4. Append `templates/env.snippet` to `.env.example` (create it if missing). Ensure `.env` and
   `.env.*` are in `.gitignore`; `.env` holds `VAST_API_KEY`. Never write the real key anywhere.
5. If a Makefile is wanted, append `templates/makefile.snippet` (tabs preserved; follow the existing
   Makefile's `.PHONY`/help conventions, see the `makefile` skill). If `<results-dir>` is not
   gitignored, offer to add it.
6. Run `bash -n` and, if available, `shellcheck` on the emitted scripts; `python3 -m py_compile`
   on `gpu_check.py`.

## Step 4 — Access setup (tell the user)

- CLI: `uv tool install vastai` (or `pipx install vastai`); `_common.sh` falls back to
  `uvx vastai` if it is not on PATH. Pin a version in `VASTAI` if the project pins tools.
- **Restricted API key.** The web console creates full-access keys only. Use one once to mint a
  restricted key without storing it anywhere, then revoke it:

  ```bash
  read -rs FULL_KEY    # paste the full-access key (not echoed, not in shell history)
  vastai create api-key --name <project-name> --permission_file scripts/vast/perms.json --api-key "$FULL_KEY"
  unset FULL_KEY
  ```

  Put the printed key in `.env` as `VAST_API_KEY`, then delete the full-access key in the console.
  If `~/.config/vastai/vast_api_key` exists from an earlier `vastai set api-key`, delete it. The
  scripts pass `--api-key` explicitly anyway, so a stored key is never used by them. `perms.json` allows searching offers, reading the
  user, and reading/creating/destroying instances; no billing, no API-key management. A leaked key
  can still rent GPUs on the credit, so **keep the credit low and auto-top-up off**: that is the
  real spend limit.
- SSH key: `vastai create ssh-key "$(cat ~/.ssh/id_ed25519.pub)"`. It applies to instances created
  *after* adding it. If the private key isn't in the ssh agent, set `VAST_SSH_KEY_FILE`.
- Devcontainer: same as Lambda. Prefer host ssh-agent forwarding (VS Code does it), else mount the
  key; `VAST_SSH_KEY_FILE` is a **container** path. The container needs `rsync`, `openssh-client`,
  `curl`, `python3`, `git`.
- Where to run the scripts: they need bash and rsync ≥ 3.1 (`--info=progress2`, `--from0`). Git
  Bash on Windows has no rsync, and macOS ships an old or `openrsync` one. Run them in the
  devcontainer or WSL, or install rsync with Homebrew on macOS.
- Typical flow: `list_offers` → (approval) `setup_instance <offer>` → `sync_up` → `remote.sh setup`
  → `remote.sh job --max-hours <H> <command...>` → `collect.sh --max-hours <H>` locally (keep it running) → `list_instances` shows nothing left.
  On a new account, run the self-destroy smoke test from the README first.

---

## Operating an existing setup

When the user asks to *use* the box rather than set it up:

1. `list_offers.sh` (free). Pick an offer; report its `$/h`, `$/GB` download, reliability, Secure or
   Community, reported/stock watts (`W`; flag a mild cap or `?`), and the estimate **$/h × capped
   hours + bandwidth**. Say when the hours are a guess (no throughput measured on that GPU yet).
2. **Ask for approval** of that offer and estimate before `setup_instance.sh <offer>`.
   If `setup_instance.sh` destroyed the box for a capped GPU or a failed load test, say so and
   propose the next offer (same approval rule).
3. `sync_up.sh` (check the "Not sent" list it prints), then `remote.sh setup`. Read the GPU,
   driver, `torch.cuda.is_available()` and `gpu_check.py` lines (clocks, watts, TFLOPS); stop and
   destroy if CUDA is unusable. Report the TFLOPS; on the first good box of a card, suggest setting
   `VAST_MIN_TFLOPS` to ~0.7× of it.
   **First box on this account** (README "First-box checks"): before the real job, run the
   self-destroy smoke test on a cheap offer and confirm `list_instances.sh` is empty afterwards.
   Until it has passed, don't rely on `run_capped.sh` destroying the box; rely on `collect.sh`.
4. Start the job detached (tmux session `job` on the box) so it survives disconnects:

   ```bash
   ./scripts/vast/remote.sh job --max-hours <H> python -u train.py --epochs 10
   ```

   Arguments are passed through as they are (no extra quoting needed). A bad command line also
   ends the box (the EXIT trap writes `.job-done` and destroys), so read the log lines `remote.sh`
   prints after a few seconds; `remote.sh log` shows them again later.
5. Right away, run `collect.sh --max-hours <H>` locally in the background (or a local tmux), with
   the same `<H>`. It polls for the marker, pulls `<results-dir>`, destroys the box, and prints
   how many instances are left. It is also the backstop on this machine: after `<H>` hours + 30
   min without a marker it pulls what exists and destroys, and it exits when the instance is gone.
   `collect.sh --now` pulls a progress snapshot and keeps the box.
6. Finish with `list_instances.sh`. Report the actual cost (uptime × $/h) and anything still
   running.

---

## Rules

- Never write files before the user confirms in Step 2.
- **Never rent on your own.** `setup_instance.sh` bills money: run it only after the user approved
  that offer and estimate. `list_offers.sh` and `list_instances.sh` are read-only and free.
- **Never destroy on your own** unless it is the planned end of a run the user approved (collect
  finished, or the job is broken and billing). Destroying deletes the disk and unpulled results; say
  which instance is affected.
- Always destroy, never stop: a stopped instance keeps billing storage.
- No secrets on the box by default. `sync_up.sh` never sends `.env`; anything in
  `VAST_BOX_ENV_KEYS` is a deliberate, user-approved exception. Never send `VAST_API_KEY`, cloud
  credentials, or the SSH private key (agent forwarding stays off).
- Never print or commit `VAST_API_KEY`; `.env` stays gitignored.
- Treat everything coming back from the box (results, logs) as possibly tampered with when the host
  is Community Cloud; say so if results feed a selection or a claim.
- `run_capped.sh` destroys the box even when the job fails, the script errors or is killed, or
  results were not pulled: the cost cap wins over the results. Make sure `collect.sh --max-hours
  <H>` runs for the whole job with the same `<H>`, and size `--max-hours` and `--pull-wait`
  accordingly. If a script prints "NOT destroyed", run `terminate_instance.sh` at once
  and tell the user.
- `setup_instance.sh` destroys a box that never became usable (not running, no SSH, power-capped
  GPU, failed load test, tool install failed): nothing is on it yet. `remote.sh setup` destroys a
  box whose GPU fails `gpu_check.py` (exit 3); code and data came from local. Both are part of the
  approved rental, not a separate destroy. `VAST_KEEP_FAILED=1` keeps the box for debugging; say
  that it keeps billing.
- Don't judge offers by `dlperf` or `total_flops`: they don't reflect power caps.
- Keep scripts generic; project-specific logic (data prep, a job wrapper, experiment tracking) goes
  in a separate script added on request, which `run_capped.sh` then calls.
