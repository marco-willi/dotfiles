# Install or upgrade `scripts/vast/`

Read this only when installing the scripts into a repo or upgrading an installed copy. Templates
live in `../templates/`. Use them verbatim, substituting the placeholders below. Nothing is written
until the user confirms (Step 2).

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
(that branch never runs). The remote and results dirs used on the box come from the local `.env`
(`remote.sh` passes them), so both sides agree.

## Templates

```
templates/
  _common.sh            Sourced by all local scripts: .env, CLI, vast_id, ssh target, guard, vast_step,
                        host record + hook + destroy-after-failure helpers
  list_offers.sh        Offers for VAST_GPU, cheapest first; power-capped and blocked hosts dropped (free)
  list_instances.sh     This account's instances with uptime and cost so far (read-only)
  prepare.sh            PAID: rent offers in order (retry budget) and prepare: link, HF, sync, env,
                        burn, prefetch, each under a deadline; destroys and records a failed box
  setup_instance.sh     PAID: rent one offer, wait until running + SSH, power limit, load test,
                        apt tools; destroys and records a failed box
  hosts.py              Host record: record / show / block / unblock; list_offers.sh imports it
  gpu_check.py          Runs ON the box: ~45 s bf16 load test, or --watch under the real job; exit 3 throttled
  ssh.sh                SSH into the box (agent forwarding off; extra args = command or -L forward)
  sync_up.sh            rsync the files git sees, minus .env* and likely secret files; data list; env allowlist
  remote.sh             Local: setup, burn, exec, job (run_capped.sh in tmux), log, gpu
  setup_remote.sh       Runs ON the box: phases env (pip venv or uv) and gpu (load test)
  run_capped.sh         Runs ON the box: job under `timeout`, marker, wait for pull, ALWAYS destroy
  collect.sh            Local: wait for the marker, snapshots, pull, destroy; own deadline as backstop
  terminate_instance.sh Destroy an instance (FORCE=1; --failed STEP records the host first)
  perms.json            Permissions for a restricted local API key (no billing, no key management)
  box-data.txt          Optional: data paths to push (rsync --files-from)
  README.md             Usage + security doc, copied to scripts/vast/README.md
  env.snippet           Appended to .env.example
  makefile.snippet      Appended to Makefile
  tests/                Not copied: run.sh + fake_vastai.py, tests against a fake CLI (Step 3)
```

Every emitted file carries `vastai-gpu skill template v<N>` (except `perms.json`): the version of
the skill it came from. `metadata.version` in `../SKILL.md` is the current one.

## Step 1: Gather choices

Ask in a single message:

1. **GPU and image**: `VAST_GPU` (default `RTX_4090`; others: `RTX_5090`, `RTX_3090`, `A100_SXM4`,
   `H100_SXM`, as vast.ai spells them), `VAST_MIN_CUDA` (default `12.4`; must be ≥ the CUDA of the
   torch wheels the project installs, e.g. `12.8` for Blackwell / cu128), `VAST_DISK_GB` (default
   `60`; weights + data + checkpoints), `VAST_IMAGE` (default: the pytorch image in
   `templates/env.snippet`, torch preinstalled; or a bare `nvidia/cuda:<ver>-cudnn-devel-ubuntu22.04`
   when the project brings its own torch via uv).
2. **Host trust**: Community Cloud (cheapest) or Secure Cloud only (`list_offers.sh --secure`,
   vetted datacenters). Recommend Secure when results feed a decision and could be tampered with,
   or when the code/data are confidential.
3. **Remote install**: `pip` mode (default): `pip install -e ".[dev]"` into a
   `--system-site-packages` venv, which keeps the pytorch image's torch. `uv` mode (projects with a
   `uv.lock`): installs uv on the box, then `uv sync` with the project's GPU group/extra (e.g.
   `uv sync --group gpu`); the project brings its own torch, so a bare CUDA image is fine. Compiled
   dependencies (flash-attn, causal-conv1d) take ~20 min: prebuilt wheels, or a higher `VAST_ENV_SECS`.
4. **Inputs**: does the job need local data on the box? If yes, list paths for
   `scripts/vast/box-data.txt` (pushed with rsync). Downloads on the box are fine only if they need
   no credentials (public HF models, public URLs). A model download can go in `VAST_PREFETCH_CMD`;
   a job that downloads nothing sets `VAST_SKIP_HF_CHECK=1`.
5. **Secrets on the box** (`VAST_BOX_ENV_KEYS`): default **none**. If the job truly needs one (gated
   HF model → `HF_TOKEN`, W&B → `WANDB_API_KEY`), name each key; explain that the host can read it
   and suggest a scoped / short-lived token. Never the vast.ai account key.
6. **Results**: `<results-dir>` the job writes to (default `outputs`); `collect.sh` pulls it.
7. **Makefile**: add the `vast-*` targets? (only if a `Makefile` exists or the user wants one)
8. **Project name** (default: current directory name).
9. **Project hook** (optional): a command for `VAST_ON_EVENT` (e.g. an existing journal script).

## Step 2: Confirm

Print choices and the file tree before writing:

```
scripts/vast/
  _common.sh  list_offers.sh  list_instances.sh  prepare.sh  setup_instance.sh  hosts.py  ssh.sh
  sync_up.sh  remote.sh  setup_remote.sh  gpu_check.py  run_capped.sh  collect.sh
  terminate_instance.sh  perms.json  README.md
  box-data.txt        (if inputs were listed)
.env.example          (append vast.ai block)
Makefile              (append vast-* targets, if chosen)
```

## Step 3: Emit files

1. Copy `templates/*.sh`, `*.py`, `perms.json` and `README.md` to `scripts/vast/` (not `tests/`),
   substituting the placeholders; `chmod +x scripts/vast/*.sh scripts/vast/*.py`.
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
6. Check: `bash -n` and, if available, `shellcheck -x` on the emitted scripts; `python3 -m py_compile`
   on the `.py` files; then the tests against the emitted copy, on Linux/WSL or in a container:
   `bash <skill>/templates/tests/run.sh scripts/vast` (or
   `docker run --rm -v "$PWD:/w" -w /w python:3.13-slim bash <path>/run.sh scripts/vast` with the
   skill's `tests/` mounted too). They use a fake `vastai` and `ssh`: no account, no cost.

## Step 4: Access setup (tell the user)

- CLI: `uv tool install vastai` (or `pipx install vastai`); `_common.sh` falls back to
  `uvx vastai` if it is not on PATH. Pin a version in `VASTAI` if the project pins tools.
- **Restricted API key**: README "Restricted local key" (mint it with `perms.json` using a
  full-access key once, then delete that key and any `~/.config/vastai/vast_api_key`). A leaked
  key can still rent GPUs on the credit, so **keep the credit low and auto-top-up off**: that is
  the real spend limit.
- SSH key: `vastai create ssh-key "$(cat ~/.ssh/id_ed25519.pub)"`. It applies to instances created
  *after* adding it. If the private key isn't in the ssh agent, set `VAST_SSH_KEY_FILE`.
- Devcontainer: prefer host ssh-agent forwarding (VS Code does it), else mount the key;
  `VAST_SSH_KEY_FILE` is a **container** path. The container needs `rsync`, `openssh-client`,
  `curl`, `python3`, `git`, coreutils `timeout`.
- Where to run the scripts: bash and rsync ≥ 3.1 (`--info=progress2`, `--from0`). Git Bash on
  Windows has no rsync, and macOS ships an old or `openrsync` one. Run them in the devcontainer or
  WSL, or install rsync with Homebrew on macOS.
- On a new account, run the self-destroy smoke test from the README before the first real job.
- The host record is shared across projects at `~/.local/state/vast/hosts.jsonl`; mention it.

## Upgrading an installed copy

1. Read the version stamp of the installed files (`grep -h "vastai-gpu skill template" scripts/vast/*`;
   no stamp = v1). Compare it with `metadata.version` in `../SKILL.md`.
2. Substitute the repo's placeholder values into a temporary copy of the templates, then diff each
   file against the installed one.
3. Sort every hunk into **template-only** (the skill is newer: port it) or **repo-only** (the repo
   changed it: keep it, and if it is generic, propose it for the skill). Show both lists to the
   user and port what they accept. New files (e.g. `prepare.sh`, `hosts.py` in v2) are template-only.
4. Project-specific code in the installed scripts is a sign it belongs in `VAST_ON_EVENT` or a
   wrapper script; offer to move it there, so the next upgrade stays a plain diff.
5. Append new `.env.example` keys from `env.snippet`, update the Makefile targets, run Step 3.6.

From v1 to v2, the visible changes for the user: `prepare.sh` replaces the manual
`setup_instance → sync_up → remote.sh setup`. Failures go into the host record, and
`list_offers.sh` hides blocked hosts. The approval covers a retry budget. `collect.sh` pulls a
snapshot every 30 min. There are new `remote.sh gpu|burn|exec` subcommands and
`terminate_instance.sh --failed`, plus `VAST_ON_EVENT` and `VAST_ID_CACHE`.
`VAST_KEEP_FAILED` keeps its name; an installed `VAST_KEEP_ON_FAIL` should be renamed.
