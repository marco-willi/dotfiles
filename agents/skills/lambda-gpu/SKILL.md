---
name: lambda-gpu
description: >-
  Set up scripts, config and SSH access for Lambda Labs GPU instances in a repository: check GPU
  availability, launch/terminate a box, SSH in, sync code, prepare the remote Python env, and run a
  job that auto-terminates. Invoke when the user wants to use "lambda" GPU resources, add Lambda
  Labs scripts to a project, or fix/extend an existing scripts/lambda setup. Trigger on phrases like
  "set up lambda", "lambda gpu", "launch a lambda box", "train on lambda labs", or "ssh into lambda".
metadata:
  domain: compute
---

# Lambda-GPU Skill

> **Invoke when:** User wants Lambda Labs GPU boxes (launch, access, run, terminate) wired into a repo.

## Overview

Copies a small, self-contained set of bash scripts into `scripts/lambda/`, plus optional `.env`,
Makefile and README pieces. Templates live in `templates/` next to this file — use them verbatim,
substituting `<project-name>` (kebab-case) and `<project_name>` (snake_case). Nothing is written
until the user confirms.

If the repo already has `scripts/lambda/` (e.g. from the `init-repo` `lambda` extra), compare
before overwriting: show what differs and only add the missing/new scripts unless the user says
to replace.

---

## Template directory layout

```
templates/
  _common.sh            Sourced by all scripts: loads .env, SSH_OPTS (key file), lambda_ip()
  list_instances.sh     Running instances + available GPU types/regions/pricing
  setup_instance.sh     Launch a box (checks capacity, falls back region, waits until active)
  get_instance_ip.sh    IP of the first active instance
  ssh.sh                SSH into the box (extra args = command or ssh flags like -L)
  sync_up.sh            rsync code (respects .gitignore) and optionally .env to the box
  setup_remote.sh       Runs ON the box: venv with --system-site-packages + project install
  run_and_terminate.sh  Runs ON the box: run a job, sync results, terminate box on success
  terminate_instance.sh Terminate an instance (non-interactive safe, FORCE=1)
  README.md             Usage doc, copied to scripts/lambda/README.md
  env.snippet           Appended to .env.example
  makefile.snippet      Appended to Makefile
```

---

## Step 1 — Gather choices

Ask in a single message:

1. **Instance defaults**: `LAMBDA_INSTANCE_TYPE` (default `gpu_1x_a10`) and `LAMBDA_REGION`
   (default `us-west-1`). Offer to run `list_instances.sh` later to see what's available.
2. **Code transfer**: `rsync` (uncommitted changes, default) or `git clone` on the box. `rsync`
   needs nothing extra; for git, the user must handle auth on the box (token / deploy key).
3. **Remote install command**: default `pip install -e ".[dev]"`. For `uv`/`poetry` projects ask
   whether to keep using pip into the system-site-packages venv (recommended on Lambda, keeps the
   preinstalled torch/CUDA) or swap in their tool.
4. **Result sync** (`LAMBDA_SYNC_CMD`): where logs/checkpoints go before the box is terminated
   (rsync to a host, GCS/S3 bucket, W&B only, or nothing yet).
5. **Makefile**: add the targets? (only if a `Makefile` exists or the user wants one)
6. **Project name** (default: current directory name).

## Step 2 — Confirm

Print choices and the file tree before writing:

```
scripts/lambda/
  _common.sh  list_instances.sh  setup_instance.sh  get_instance_ip.sh  ssh.sh
  sync_up.sh  setup_remote.sh  run_and_terminate.sh  terminate_instance.sh  README.md
.env.example        (append Lambda block)
Makefile            (append lambda-* targets, if chosen)
```

## Step 3 — Emit files

1. Copy all `templates/*.sh` and `README.md` to `scripts/lambda/`, substituting placeholders;
   `chmod +x scripts/lambda/*.sh`.
2. Apply the chosen install command in `setup_remote.sh` (the `pip install` line) and defaults from
   Step 1 in the env snippet.
3. Append `templates/env.snippet` to `.env.example` (create it if missing). Ensure `.env` is in
   `.gitignore` — it holds `LAMBDA_API_KEY`. Never write the real key anywhere.
4. If a Makefile is wanted, append `templates/makefile.snippet` (tabs preserved; check
   `.PHONY`/help conventions of the existing Makefile — see the `makefile` skill).
5. If the user gave a sync command, put it in `.env.example` as a commented example, not a secret.

## Step 4 — Access setup (tell the user)

- API key: https://cloud.lambdalabs.com/api-keys → `LAMBDA_API_KEY` in `.env`.
- SSH key: register the **public** key at https://cloud.lambdalabs.com/ssh-keys; put its name in
  `LAMBDA_SSH_KEY_NAME`. If the private key isn't in the ssh agent, set `LAMBDA_SSH_KEY_FILE`.
- Inside a devcontainer, the key must be reachable there. Prefer host ssh-agent forwarding (VS Code
  does it automatically, so leave `LAMBDA_SSH_KEY_FILE` empty). The fallback is the `ssh-mount`
  extra from `init-repo`. `LAMBDA_SSH_KEY_FILE` is a **container** path (`~/.ssh/id_ed25519`), never
  a host path. Also needs `rsync` and `openssh-client` in the container.
- On Windows, run the scripts from Git Bash/WSL (they are bash).
- Typical flow: `list_instances` → `setup_instance` → `sync_up --env` → `setup_remote` →
  `ssh` (tmux) → train → `terminate_instance`.

---

## Rules

- Never write files before the user confirms in Step 2.
- Never launch or terminate an instance on your own: launching bills money, terminating destroys
  unsynced data. Only run `setup_instance.sh` / `terminate_instance.sh` when the user explicitly
  asks, and say which instance is affected. `list_instances.sh` is safe (read-only).
- Never print or commit `LAMBDA_API_KEY`; `.env` stays gitignored.
- Remind the user that billing runs until terminated, and boxes are ephemeral — sync results off
  before terminating.
- `run_and_terminate.sh` terminates on success or when the `LAMBDA_MAX_HOURS` cap is hit; a failed
  job keeps billing unless `LAMBDA_TERMINATE_ON_FAILURE=1`. It warns when `LAMBDA_SYNC_CMD` is unset.
- Before launching, tell the user the hourly price. `FORCE=1` is only for a launch they approved.
- End every session with `list_instances.sh` so no box is left running.
- `sync_up.sh --env` uploads the whole `.env` to the box: say so before using it.
- Keep scripts generic; project-specific logic (data download, cloud auth like gcloud) belongs in a
  separate script added on request (e.g. `setup_gcp.sh`, `train_multi.sh`).
