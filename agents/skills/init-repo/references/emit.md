# Emit files

Apply the sections in order. Template paths are relative to `../templates/`.

## Placeholders

| Placeholder | Replace with |
| --- | --- |
| `<project-name>` | kebab-case project name (also in the `agents` named volumes) |
| `<project_name>` | snake_case project name |
| `<project description>` | short description (from the user or the project description), else blank |
| `<author>` / `<email>` | always substitute, see below |
| `<python-interpreter>` | `python` container: `/workspace/.venv/bin/python` (env `uv`) or `/usr/local/bin/python` (env `none`) |
| `<python-version>` | `requires-python` lower bound: `3.14` (`python` container) or `3.13` (`agents`) |
| `<knowledge-policy>` | instructions file only: the whole of [policy.md](../../memory/references/policy.md), verbatim |
| `<env-setup-command>` | instructions file only: `uv sync` (env `uv`) or `none — no Python project yet (python3 + uv available; start one with uv init)` |

**Author and email.** hatchling parses the email as an RFC 5322 address, so a literal `<email>`
fails `uv sync` in `setup-env.sh`. Fill in this order:
1. Values the user gave.
2. `git config user.name` / `user.email` on the host (read-only, allowed). Show them in the confirm
   summary so the user can correct them.
3. No email: `authors = [{ name = "<author>" }]`. No name either: remove the `authors` line.

## Container layer

1. Copy every file in `container/<container>/` to `.devcontainer/`.
2. Copy `env/<environment>/setup-env.sh` to `.devcontainer/setup-env.sh`. The container's
   `post-create.sh` calls it after the dotfiles and agent setup.
3. Copy `shared/.gitignore` and `shared/.gitattributes` to the repo root.
4. Copy each selected extra (`.pre-commit-config.yaml`, `.env.example`, `Makefile`) from `shared/`.

## Environment layer (`uv` only)

1. Copy `env/uv/pyproject.toml` to the repo root.
2. Replace its `dependencies` list with the chosen groups, with a `# <group>` comment above each
   group and `# Project-specific` above extra packages. Keep `dev` in `[dependency-groups]`.
3. torch: torch/torchvision/torchaudio go **only** in the `cpu`/`gpu` dependency groups, never in
   `dependencies`; the rest of `deep-learning` goes in `dependencies`. Without `deep-learning`,
   remove the `cpu`/`gpu` groups, `conflicts`, `[tool.uv.sources]` and both `[[tool.uv.index]]`
   blocks, and set `default-groups = ["dev"]`.
4. Create `src/<project_name>/__init__.py` (empty) and `.gitkeep` in `tests/`, `data/`, `logs/`,
   `notebooks/`. Copy `shared/notebooks/00-xy-example-notebook.ipynb` verbatim into `notebooks/`.
5. `agents` container: add `"ms-python.python"` to `customizations.vscode.extensions` and
   `"python.defaultInterpreterPath": "/workspace/.venv/bin/python"` to its `settings`.

Edit `pyproject.toml` as text only. Never run uv or write `uv.lock` on the host (see the SKILL.md
rules).

Environment `none`: skip this section. In the instructions file, remove the `## Structure`
section, since those folders aren't created.

## Agent instructions file

Render `shared/AGENTS.md` to `AGENTS.md`, the one place for project instructions, for every agent
choice. With `claude` or `both` (always for `agents`) also write `.claude/CLAUDE.md` containing only
`@../AGENTS.md` (Claude Code follows the import).

If the repository already has an `AGENTS.md` or a `CLAUDE.md`, don't overwrite or move it: show what
you would add and ask. Don't create `.dev/`, handover files, decision logs or docs folders: they
appear when first needed.

## Agent CLI (`python` container)

The template installs Claude Code. Leave the dotfiles-clone block in `post-create.sh` untouched.
(`agents` has both agents baked into its Dockerfile, so skip this section.)
- `pi`: in `post-create.sh` replace the `# Install Claude Code CLI` block with the pi block; add the
  node feature to `devcontainer.json` `features`; remove `"anthropic.claude-code"` from
  `customizations.vscode.extensions` (keep the JSON valid).
- `both`: keep the Claude block, add the pi block right after it, add the node feature.

Node feature: `"ghcr.io/devcontainers/features/node:1": {"version": "lts"}`. Pi block:
```bash
# Install pi coding agent
npm install -g --ignore-scripts --engine-strict @earendil-works/pi-coding-agent
```
`lts` tracks the current LTS; `--engine-strict` fails loudly if that Node doesn't satisfy pi's
`engines.node`. Don't use `curl … pi.dev/install.sh | sh`: it prompts on `/dev/tty` and can stall
post-create.

## GPU (`python` container)

| | GPU = yes | GPU = no |
| --- | --- | --- |
| `devcontainer.json` | keep `hostRequirements.gpu: "optional"`; add `"runArgs": ["--shm-size=8g"]` | remove the `hostRequirements` block and its comment |
| `pyproject.toml` (env `uv` with `deep-learning`) | `default-groups = ["dev", "gpu"]` | keep `default-groups = ["dev", "cpu"]` |

GPU = yes without `deep-learning` (or with env `none`): apply the container part anyway, and tell
the user nothing in the env uses the GPU yet.

## GPU-box extras

- `lambda`: follow the `lambda-gpu` skill (`../../lambda-gpu/`) Steps 1–4.
- `vast`: follow the `vastai-gpu` skill's install guide (`../../vastai-gpu/references/setup.md`) Steps 1–4.

Reuse what is already decided: the project name; env `uv` → `uv` install mode; append the env
snippet only if `dotenv` is selected and the Makefile snippet only if `makefile` is. Ask the
skill's remaining questions together with the init-repo confirmation. If `dotenv` isn't selected,
tell the user the scripts read their keys from the shell environment or their own `.env`.

## Quarto (`python` container)

1. In `.devcontainer/devcontainer.json`:
   - `features`: add `"ghcr.io/rocker-org/devcontainer-features/quarto-cli:1": {"version": "latest"}`.
   - `customizations.vscode.extensions`: add `"quarto.quarto"`.
   - `forwardPorts`: add `4200`.
   - `portsAttributes`: add `"4200": {"label": "Quarto Preview", "onAutoForward": "ignore"}`.
2. Render `shared/quarto/report.qmd` to `reports/report.qmd`.
3. Append `shared/quarto/gitignore.snippet` to `.gitignore`.
4. If `makefile`: append `shared/quarto/makefile.snippet` to `Makefile`.

## ssh-mount

Background in `ssh.md`. Container user: `vscode` (`python`) or `node` (`agents`).

1. `devcontainer.json` `mounts` (create the array if missing; `agents` already has one):
   ```jsonc
   // ssh-mount: host ~/.ssh, read-only, staged outside $HOME. post-start.sh copies the keys into
   // the container user's ~/.ssh with the permissions ssh requires. Use the mount directly and
   // ssh rejects the keys: wrong owner, and 0777 on Windows hosts.
   "source=${localEnv:HOME}${localEnv:USERPROFILE}/.ssh,target=/mnt/host-ssh,type=bind,readonly"
   ```
2. `post-start.sh`, right after `set -e`:
   ```bash
   # ssh-mount: copy host SSH keys into this user's ~/.ssh
   if [ -d /mnt/host-ssh ]; then
       mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
       for f in /mnt/host-ssh/id_* /mnt/host-ssh/known_hosts; do
           [ -f "$f" ] || continue
           install -m 600 "$f" "$HOME/.ssh/$(basename "$f")"
       done
       chmod 644 "$HOME"/.ssh/*.pub 2>/dev/null || true
   fi
   ```
   The host `~/.ssh/config` is left out on purpose: its host-specific paths (`IdentityFile C:\...`)
   break inside the container.
