# Lambda Labs GPU boxes

Scripts to check availability, launch, access, use, and terminate a Lambda
Labs GPU instance. Configured through `.env` (see `.env.example`); every script
loads it via `_common.sh`.

## Prerequisites

- `LAMBDA_API_KEY` in `.env` (https://cloud.lambdalabs.com/api-keys)
- An SSH key registered at https://cloud.lambdalabs.com/ssh-keys, its name in
  `LAMBDA_SSH_KEY_NAME`, and the matching private key available locally
  (ssh agent, or `LAMBDA_SSH_KEY_FILE`)
- Local tools: `bash`, `curl`, `python3`, `ssh`, `rsync`

## Workflow

```bash
./scripts/lambda/list_instances.sh     # what's running + what's available and at what price
./scripts/lambda/setup_instance.sh     # launch (checks capacity, falls back region, waits until active)
./scripts/lambda/sync_up.sh --env      # push code (+ .env) to the box
./scripts/lambda/ssh.sh 'bash ~/<project-name>/scripts/lambda/setup_remote.sh'   # one-time env setup
./scripts/lambda/ssh.sh                # log in (use tmux for long jobs)
./scripts/lambda/terminate_instance.sh # stop paying
```

On the box, `run_and_terminate.sh <cmd>` runs a job, syncs results via
`LAMBDA_SYNC_CMD`, and terminates the box on success.

With the `makefile` snippet: `make lambda-list | lambda-up | lambda-ip |
lambda-ssh | lambda-sync | lambda-setup-remote | lambda-terminate`.

## Safety limits

- `setup_instance.sh` shows the hourly price and asks before launching. Without a terminal it
  needs `FORCE=1`. `LAMBDA_MAX_HOURLY_USD` refuses pricier instance types.
- A box that never becomes active is terminated (`LAMBDA_KEEP_FAILED=1` keeps it).
- `run_and_terminate.sh` caps the job at `LAMBDA_MAX_HOURS` if set. A failed job leaves the box
  running and billing, unless `LAMBDA_TERMINATE_ON_FAILURE=1`.
- `sync_up.sh` sends neither `.env` nor key files. `--env` (used by `make lambda-sync`) uploads
  `.env`, including `LAMBDA_API_KEY`, which the box needs to terminate itself. Keep unrelated
  secrets out of it.

## Notes

- Billing runs until the instance is **terminated**. Always check
  `list_instances.sh` when done.
- Lambda boxes are ephemeral: anything not synced off (logs, checkpoints) is
  lost on termination.
- `LAMBDA_INSTANCE_TYPE` / `LAMBDA_REGION` pick what gets launched;
  `setup_instance.sh` falls back to a region with capacity.
- Lambda Stack provides PyTorch/CUDA; the remote venv uses
  `--system-site-packages` so torch is not reinstalled.
