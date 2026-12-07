---
name: rtk
kind: cli
repo: https://github.com/rtk-ai/rtk
license: Apache-2.0 (check the edition, see below)
source: https://raw.githubusercontent.com/rtk-ai/rtk/master/INSTALL.md
needs: curl or winget (or cargo)
reviewed: 2026-12-06
---

# rtk (Rust Token Killer)

CLI that compresses command output (git, test runners, linters, docker, ...) before the agent reads
it, via a Claude Code PreToolUse hook that rewrites commands transparently. `rtk gain` shows the
savings. Repo: https://github.com/rtk-ai/rtk

**Reach for it when** the user wants to cut token usage / cost from verbose command output in coding
agent sessions.

## Local notes (apply on top of the live source)

- Name collision: another crate called `rtk` (Rust Type Kit) exists. Never `cargo install rtk` from
  crates.io. After install, `rtk gain` must show the savings dashboard.
- Install: Windows `winget install rtk-ai.rtk`; macOS/Linux/WSL `brew install rtk` or the install
  script from the source. Prefer the Apache-2.0 edition (`RTK_EDITION=oss`) if a source-available
  licence (BUSL-1.1) is not acceptable.
- Claude Code hook: `rtk init -g` patches `~/.claude/settings.json` (prompts, makes a `.bak`) and
  edits `~/.claude/CLAUDE.md`. In this repo `~/.claude` may hold dotfiles-managed links: check before
  confirming the patch, and don't let it overwrite unmanaged files.
- pi has no hook support here: not a target.
- In the `agents` devcontainer `~/.claude` is a named volume (hook persists); the binary does not, so
  reinstall it after a rebuild.

## Environments, usage, verify, security

- **Environments:** Windows, macOS, Linux, WSL, devcontainers.
- **Usage:** transparent once the hook is installed; `rtk gain` shows the savings.
- **Verify:** `rtk --version` and `rtk gain`.
- **Security:** the hook rewrites every shell command the agent runs, so the binary sees all of
  them and their output. Prefer a package manager or a tagged release over piping the install
  script from `master` into a shell.
