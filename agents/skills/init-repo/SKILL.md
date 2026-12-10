---
name: init-repo
description: >-
  Scaffold a new repository by interactively selecting a devcontainer, a uv Python environment and
  optional tooling (GPU support, agents, Quarto, GPU-box scripts, etc.), optionally inferring the
  choices from a project description. Invoke when the user asks to initialize, scaffold, or set up
  a new repository. Trigger on phrases like "init a repo", "scaffold a new project",
  "set up a repository", "create a new repo with devcontainer", or "bootstrap a project".
metadata:
  domain: engineering
---

# Init-Repo Skill

> **Invoke when:** User wants to scaffold a new repository with a devcontainer setup.

A repo is built from two independent layers: a **container** (`python` or `agents`) and an
**environment** (`uv` project or `none`). Five steps: (infer), ask, confirm, emit, report. Details
live next to this file. Open each one when its step starts:

| File | Use in |
| --- | --- |
| [references/choices.md](references/choices.md) | Steps 0–1: description inference, every question, options and defaults |
| [references/emit.md](references/emit.md) | Step 3: file operations per choice, placeholders |
| [references/notes.md](references/notes.md) | Step 4: what to tell the user per choice |
| [references/ssh.md](references/ssh.md) | SSH agent forwarding vs. the `ssh-mount` extra |
| `templates/container/<container>/` | Dockerfile, devcontainer.json, post-create.sh, post-start.sh |
| `templates/env/<environment>/` | `setup-env.sh` (called by post-create.sh), `pyproject.toml` for `uv` |
| `templates/shared/` | files shared by all setups, extras, Quarto starter |

## Step 0: Infer (only if the user points to a project description)

Read it and propose an answer for every question, each with a one-line reason. These are proposals
only: they pre-fill Step 1, where the user confirms or changes them.

## Step 1: Ask

Follow `choices.md`. Ask in two rounds:

1. Container, environment, extras, agent CLI, Quarto, GPU, project name, all in one message.
   The `agents` container skips agent CLI, Quarto and GPU.
2. Dependency groups, starting from a preset (environment `uv` only).

If `lambda` or `vast` is selected, also collect the delegated skill's remaining questions
(`../lambda-gpu/`, `../vastai-gpu/references/setup.md`) before Step 2.

## Step 2: Confirm

Print the configuration and the file tree, including the author/email that will be used, and wait
for confirmation. Example:

```
Configuration
  Container: python    Environment: uv    Name: my-project
  Extras:    pre-commit, dotenv, makefile, lambda
  Agent:     claude    Quarto: no    GPU: no
  Deps:      preset ml (core, viz, utils, config, tracking, classic-ml, deep-learning, vision, dev) + polars
  Author:    Jane Doe <jane@example.com>   (from git config)

Files to create
  .devcontainer/  Dockerfile  devcontainer.json  post-create.sh  post-start.sh  setup-env.sh
  pyproject.toml  .gitignore  .gitattributes  .pre-commit-config.yaml  .env.example  Makefile
  AGENTS.md   .claude/CLAUDE.md (claude/both, imports AGENTS.md)
  scripts/lambda/  scripts/vast/    (file lists from the delegated skills)
  reports/report.qmd                (Quarto)
  src/my_project/__init__.py  tests/  data/  logs/  notebooks/00-xy-example-notebook.ipynb  (env uv)
```

## Step 3: Emit

Apply `emit.md` section by section. Finish by checking that no `<...>` placeholder is left in any
emitted file.

## Step 4: Report

Give the user the notes from `notes.md` for every choice that applies, ending with
**Dev Containers: Reopen in Container**.

## Rules

- Write nothing before the user confirms in Step 2. Inferred choices are always shown as proposals.
- Use the templates verbatim: don't invent structure. Dependencies come only from the chosen groups
  and the extra packages the user named.
- uv is the only Python environment manager. Never run it (or pip) on the host and never write
  `uv.lock`: a lock resolved on the host can pick platform-specific wheels and leaves a host `.venv`
  in the bind-mounted workspace. `setup-env.sh` resolves it inside the container. Reading
  `git config` is the only host command allowed.
- The devcontainer folder is always `.devcontainer/`.
- GPU-box scripts come from their own skills (`lambda-gpu`, `vastai-gpu`); don't keep copies here.
