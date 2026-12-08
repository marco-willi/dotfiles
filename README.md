# Dotfiles

My personal development tooling and preferences. Mostly skills and tools for coding agents (Claude Code, pi).

## Install

```bash
git clone https://github.com/marco-willi/dotfiles.git ~/dotfiles
~/dotfiles/install.sh        # --help for options
```

This symlinks the skills, links the [knowledge policy](agents/skills/memory/references/policy.md) as global
instructions and, where Pi is installed, adds my [Pi packages and preferences](agents/config/pi/README.md).
Existing files and local settings are left alone. To update, `git pull` and run it again.
`--components skills,instructions,pi-config` selects parts.
Devcontainers get it through VS Code's `"dotfiles.repository": "marco-willi/dotfiles"` or the
`post-create.sh` from [init-repo](agents/skills/init-repo/SKILL.md). On Windows, use WSL or a devcontainer.

Skills are instructions your agent follows, and some spend money or run remote commands: read them before use.

## Skills

<!-- skills:begin -->

- **Software engineering:** [agent-tools](agents/skills/agent-tools/SKILL.md), [handover](agents/skills/handover/SKILL.md), [init-repo](agents/skills/init-repo/SKILL.md), [makefile](agents/skills/makefile/SKILL.md), [memory](agents/skills/memory/SKILL.md), [plan](agents/skills/plan/SKILL.md), [pre-commit](agents/skills/pre-commit/SKILL.md), [repo-mcp](agents/skills/repo-mcp/SKILL.md), [takeover](agents/skills/takeover/SKILL.md)
- **GPU compute:** [lambda-gpu](agents/skills/lambda-gpu/SKILL.md), [vastai-gpu](agents/skills/vastai-gpu/SKILL.md)
- **Data and ML:** [create-figures](agents/skills/create-figures/SKILL.md), [duckdb-python](agents/skills/duckdb-python/SKILL.md), [notebooks](agents/skills/notebooks/SKILL.md), [pandas](agents/skills/pandas/SKILL.md)

<!-- skills:end -->

## Continuity between agents and sessions

The project repository holds knowledge and working state; native memory and session histories are
caches. Native memory can stay on, but must not be the only place for anything important.

| Skill | Role |
| --- | --- |
| [plan](agents/skills/plan/SKILL.md) | intended work and progress, `.dev/plans/`, kept current at milestones |
| [memory](agents/skills/memory/SKILL.md) | durable knowledge in the project's own documents: capture, consolidate, audit |
| [handover](agents/skills/handover/SKILL.md) | the current working state, replaced each time, `.dev/HANDOVER.md` |
| [takeover](agents/skills/takeover/SKILL.md) | rebuild that state, check it against git, continue |

To switch agents, say "prepare a handover" in one and "take over the previous session" in the other:

```text
Claude Code:  work on the active plan, persist knowledge as it emerges,
              update the plan at milestones, prepare a handover
Pi:           take over, verify the actual repository state, continue,
              update the plan and shared knowledge
Claude Code:  take over, continue or review
```

**No handover** (usage limit, crash)? Say "take over" anyway: it works from the active plan, git
status and diffs, commits, logs and, if accessible, the old session's history.

**Policy delivery.** The `instructions` component links one
[policy file](agents/skills/memory/references/policy.md) to `~/.claude/rules/persistent-knowledge.md`
(your `CLAUDE.md` is untouched) and `~/.pi/agent/AGENTS.md`. Pi has only that one global file, so if
you already have instructions there, they are kept and reported: add the policy to them yourself.
Projects created with `init-repo` also carry a copy in their `AGENTS.md`.

**Limitations**

- Following the policy and picking a skill is up to the model; nothing runs automatically (no hooks).
- Consolidation reads only files accessible from the current environment: not another machine, host
  versus devcontainer, or cloud sessions.
- Memory and session paths and formats are internal to each agent and may change. Claude Code
  deletes transcripts after 30 days by default.
- Handovers and uncommitted changes don't travel to another clone unless you commit them.
- Two agents working in the same working tree at once is not coordinated.

## Pi packages

[agents/config/pi](agents/config/pi/README.md) declares the default Pi packages with pinned versions, lists optional ones, and documents prerequisites, secrets and troubleshooting.

## Tools

External tools are installed on demand, see the [catalog](agents/tools/README.md).

## Maintenance

After adding or changing a skill (`agents/skills/<name>/SKILL.md`):

```bash
python scripts/validate.py --catalog   # regenerate the skill list above
python scripts/validate.py
bash scripts/test-install.sh           # Linux/macOS
```

After changing the Pi packages, see [agents/config/pi](agents/config/pi/README.md#change-update-and-pin).

`install.sh` must stay at the root, executable and non-interactive: devcontainers depend on it.
Conventional dotfiles would go in `config/`, agent settings in `agents/config/<agent>/`.

## License

[MIT](LICENSE); third-party material is listed in [NOTICE](NOTICE).
