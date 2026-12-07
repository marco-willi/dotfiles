# Dotfiles

My personal development tooling and preferences. Mostly skills and tools for coding agents (Claude Code, pi).

## Install

```bash
git clone https://github.com/marco-willi/dotfiles.git ~/dotfiles
~/dotfiles/install.sh        # --help for options
```

This symlinks the skills and leaves existing files alone. To update, `git pull` and run it again.
Devcontainers get it through VS Code's `"dotfiles.repository": "marco-willi/dotfiles"` or the
`post-create.sh` from [init-repo](agents/skills/init-repo/SKILL.md). On Windows, use WSL or a devcontainer.

Skills are instructions your agent follows, and some spend money or run remote commands: read them before use.

## Skills

<!-- skills:begin -->

- **Software engineering:** [agent-tools](agents/skills/agent-tools/SKILL.md), [init-repo](agents/skills/init-repo/SKILL.md), [makefile](agents/skills/makefile/SKILL.md), [plan](agents/skills/plan/SKILL.md), [pre-commit](agents/skills/pre-commit/SKILL.md), [repo-mcp](agents/skills/repo-mcp/SKILL.md)
- **GPU compute:** [lambda-gpu](agents/skills/lambda-gpu/SKILL.md), [vastai-gpu](agents/skills/vastai-gpu/SKILL.md)
- **Data and ML:** [create-figures](agents/skills/create-figures/SKILL.md), [duckdb-python](agents/skills/duckdb-python/SKILL.md), [notebooks](agents/skills/notebooks/SKILL.md), [pandas](agents/skills/pandas/SKILL.md)

<!-- skills:end -->

## Tools

External tools are installed on demand, see the [catalog](agents/tools/README.md).

## Maintenance

After adding or changing a skill (`agents/skills/<name>/SKILL.md`):

```bash
python scripts/validate.py --catalog   # regenerate the skill list above
python scripts/validate.py
bash scripts/test-install.sh           # Linux/macOS
```

`install.sh` must stay at the root, executable and non-interactive: devcontainers depend on it.
Conventional dotfiles would go in `config/`, agent settings in `agents/config/`.

## License

[MIT](LICENSE); third-party material is listed in [NOTICE](NOTICE).
