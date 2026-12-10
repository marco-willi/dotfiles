# Dotfiles

My personal development tooling and preferences. Mostly skills and tools for coding agents (Claude Code, pi).

## Install

```bash
git clone https://github.com/marco-willi/dotfiles.git ~/dotfiles
~/dotfiles/install.sh        # --help for options
```

This symlinks the skills, links the [knowledge policy](agents/skills/memory/references/policy.md) as global instructions and, where Pi is installed, adds [Pi packages and preferences](agents/config/pi/README.md).

Existing files and local settings are left alone. To update, `git pull` and run it again. `--components skills,instructions,pi-config` selects parts.

Devcontainers get it through VS Code's `"dotfiles.repository": "marco-willi/dotfiles"` or the `post-create.sh` from [init-repo](agents/skills/init-repo/SKILL.md). 


## Skills

<!-- skills:begin -->

- **Software engineering:** [agent-tools](agents/skills/agent-tools/SKILL.md), [handover](agents/skills/handover/SKILL.md), [init-repo](agents/skills/init-repo/SKILL.md), [makefile](agents/skills/makefile/SKILL.md), [memory](agents/skills/memory/SKILL.md), [plan](agents/skills/plan/SKILL.md), [pre-commit](agents/skills/pre-commit/SKILL.md), [repo-mcp](agents/skills/repo-mcp/SKILL.md), [takeover](agents/skills/takeover/SKILL.md)
- **GPU compute:** [lambda-gpu](agents/skills/lambda-gpu/SKILL.md), [vastai-gpu](agents/skills/vastai-gpu/SKILL.md)
- **Data and ML:** [create-figures](agents/skills/create-figures/SKILL.md), [duckdb-python](agents/skills/duckdb-python/SKILL.md), [notebooks](agents/skills/notebooks/SKILL.md), [pandas](agents/skills/pandas/SKILL.md)

<!-- skills:end -->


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

`pre-commit install` (once per clone) runs `scripts/validate.py` before each commit that touches
`README.md`, `agents/` or the validator.

After changing the Pi packages, see [agents/config/pi](agents/config/pi/README.md#change-update-and-pin).

`install.sh` must stay at the root, executable and non-interactive: devcontainers depend on it.
Conventional dotfiles would go in `config/`, agent settings in `agents/config/<agent>/`.

## License

[MIT](LICENSE); third-party material is listed in [NOTICE](NOTICE).
