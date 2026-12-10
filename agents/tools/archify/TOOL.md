---
name: archify
kind: skill
repo: https://github.com/tt-a1i/archify
license: Apache-2.0
source: https://raw.githubusercontent.com/tt-a1i/archify/main/llms.txt
needs: node (npx)
reviewed: 2026-12-05
---

# archify

Turns ideas, plans, workflows, Mermaid drafts or codebases into interactive offline HTML diagrams
(architecture, workflow, sequence, dataflow, ERD, class, …) and one-page explainers. Installs two
skills: `archify` and `archify-pr`.

**Reach for it when** the user wants a diagram or visual explainer of a system, plan or codebase,
or a diagram for a pull request.
For static, brand-styled figures there is [diagram-design](../diagram-design/TOOL.md).

## Local notes (apply on top of the live source)

- Agent id for Claude Code: `claude-code`. pi is not a target of the `skills` installer: install for
  `claude-code` with `--global --copy`, then link both skill folders into
  `${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/skills/` with `ln -sfn`.
- Default scope: `--global`. In the `agents` devcontainer, `~/.claude` is a named volume, so a
  global install survives rebuilds. In the `python` container it doesn't: reinstall after a
  rebuild, or install per project.
- `--copy` puts plain files into `~/.claude/skills/`; they sit next to the dotfiles skill links
  without conflict.

## Environments, usage, verify, security

- **Environments:** anywhere Claude Code and Node run (host or devcontainer).
- **Usage:** ask the agent, e.g. "draw the architecture of this repo with archify".
- **Verify:** `ls ~/.claude/skills/archify/SKILL.md ~/.claude/skills/archify-pr/SKILL.md`, plus the
  source's own verification step.
- **Security:** `npx` runs third-party code, and installed skills are instructions the agent
  follows. Read the diff from `check-source.sh` before installing.
