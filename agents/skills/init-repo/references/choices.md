# Choices

The setup has two independent layers: the **container** (where code runs) and the **environment**
(the uv Python project inside it).

## 0. Project description (optional)

If the user points to a description (a file such as a README or proposal, or plain text), read it
before asking anything and **propose** answers for questions 1–8, each with a one-line reason
("GPU: yes, because it trains a ViT"). The user confirms or changes them in the normal question
rounds; nothing is applied silently. Explicit answers win over anything inferred.

| Signal in the text | Proposal |
| --- | --- |
| trains neural nets, CNN/ViT/LLM fine-tuning, "GPU" | `deep-learning` (+`vision` / `hf`), GPU = yes, maybe `lambda`/`vast` |
| tabular data, regression, scikit-learn | `classic-ml`, preset `light` + `classic-ml`, GPU = no |
| images, segmentation, detection | `vision` |
| transformers, HF datasets, diffusion | `hf` |
| report, paper, thesis, Quarto | Quarto = yes |
| experiment tracking, sweeps, W&B | `tracking` |
| "just agents", no Python code | container `agents`, environment `none` |
| explicit names (Lambda, vast.ai, pi, …) | taken as stated |

Also use the description for `<project description>` (one or two sentences) and the project name
if it states one.

## Question rounds

Ask 1–7 in one message, then dependencies (8) as a separate follow-up step (its defaults depend on
the earlier answers). If the agent has a structured / multi-select question tool, use it. Otherwise
list the options and ask the user to reply with the ones they want.

## 1. Container

| Container | Image | User | Description |
| --- | --- | --- | --- |
| `python` *(default)* | Dockerfile: devcontainers Python 3.14 (Debian bookworm) + uv + system libs (ffmpeg, libgl, graphviz, …) | `vscode` | Python / ML development, Jupyter and TensorBoard ports, GPU optional |
| `agents` | Dockerfile: `node:lts-trixie-slim` + Debian python3 (3.13) + uv + CLI tools (curl, wget, git, zip/unzip, tar, xz, jq, ripgrep, rsync, ssh, make, sudo), Claude Code **and** pi baked in | `node` | Lightweight container for running coding agents |

Files: `templates/container/<container>/` (Dockerfile, devcontainer.json, post-create.sh,
post-start.sh).

**`agents` container:** skip 4–6. The agent is always `both` (baked in), Quarto is no and GPU is
no.

## 2. Environment

| Environment | What it adds | Default for |
| --- | --- | --- |
| `uv` | `pyproject.toml` (hatchling), in-project `.venv`, `uv.lock` resolved in the container, `src/`/`tests/`/`notebooks/` scaffold | `python` |
| `none` | No Python project; only pre-commit hooks if selected. Add one later with `uv init` | `agents` |

Files: `templates/env/<environment>/` (`setup-env.sh`, plus `pyproject.toml` for `uv`).
Environment `none` skips question 8.

## 3. Extras (multi-select, all optional)

| Extra | What it adds |
| --- | --- |
| `pre-commit` | `.pre-commit-config.yaml` |
| `dotenv` | `.env.example` (the `.env` entry is already in `.gitignore`) |
| `makefile` | `Makefile` |
| `lambda` | `scripts/lambda/`: Lambda Labs GPU boxes (delegates to the `lambda-gpu` skill) |
| `vast` | `scripts/vast/`: vast.ai marketplace GPUs, time-capped jobs, auto-destroy (delegates to the `vastai-gpu` skill) |
| `ssh-mount` | Read-only bind mount of the host `~/.ssh`, keys copied into the container user's `~/.ssh` on every start. Fallback for when agent forwarding doesn't work (see `ssh.md`) |

Don't pre-select `ssh-mount`. Agent forwarding (the default, needs no extra) covers git and the
GPU-box scripts. Offer `ssh-mount` only when the user says agent forwarding doesn't work for them.

## 4. Agent CLI

| Choice | What it does |
| --- | --- |
| `claude` *(default)* | Claude Code in the devcontainer + VS Code extension |
| `pi` | The [pi](https://pi.dev) coding agent |
| `both` | Both |

## 5. Quarto

Ask on its own (yes/no, default **no**); don't fold it into the extras. Yes adds the Quarto CLI
(devcontainer feature) and a `reports/report.qmd` starter.

## 6. GPU

Should the *local* devcontainer use a GPU (yes/no, default **no**)? Yes enables GPU passthrough in
the container and selects CUDA torch wheels in the environment (the wheels bundle the CUDA
runtime, so no CUDA image is needed). GPU-box extras have their own GPU either way.

## 7. Project name

Default: current directory name (or the name from the description). Used as `<project-name>`
(kebab-case: container and display names) and `<project_name>` (snake_case: Python package).

## 8. Dependencies (environment `uv` only, separate follow-up step)

Offer a preset as the starting point (from the description if given, else `ml`), then let the user
toggle groups and name extra packages in free text.

| Preset | Groups |
| --- | --- |
| `light` | core, viz, config, dev |
| `ml` *(default)* | light + utils, tracking, classic-ml, deep-learning, vision |
| `full` | ml + hf |

| Group | Packages |
| --- | --- |
| `core` *(always)* | numpy, pandas, jupyter, ipykernel, ipywidgets, python-dotenv, pyrootutils |
| `viz` | matplotlib, seaborn, Pillow |
| `utils` | pydantic, tqdm, fire, icecream |
| `config` | hydra-core, hydra-colorlog |
| `tracking` | wandb, dvc, hydra-optuna-sweeper |
| `classic-ml` | scikit-learn |
| `deep-learning` | torch, torchvision, torchaudio, torchmetrics, lightning, captum |
| `vision` *(needs deep-learning)* | opencv-python-headless, scikit-image, kornia, timm, torchshow |
| `hf` *(needs deep-learning)* | transformers, diffusers, datasets, img2dataset |
| `dev` *(always)* | pytest, mypy, pre-commit, rich, ruff |

- `core` and `dev` can't be deselected: the example notebook needs `pyrootutils`/`ipykernel`, and
  `setup-env.sh` uses `pre-commit`.
- If `vision` or `hf` is selected without `deep-learning`, add `deep-learning` and say so.
- Use extra packages exactly as named, unpinned unless the user gives a pin. Add nothing else.
