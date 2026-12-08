# Native memory and session files

Where Claude Code and Pi keep memory and history. Checked against their documentation in December
2026. Paths and formats are internal and change between versions: if something is not where this
says, look around the agent's configuration directory, and say so if you find nothing. Read-only.

`~` below is the current user's home (`$HOME`, `%USERPROFILE%` on Windows). Devcontainers, WSL and
remote hosts each have their own; files from another environment are simply not accessible.

## Claude Code

Configuration directory: `$CLAUDE_CONFIG_DIR`, else `~/.claude`.

| What | Where |
| --- | --- |
| Auto memory | `<config>/projects/<project>/memory/`: `MEMORY.md` (index) and topic files |
| Session transcripts | `<config>/projects/<project>/<session-id>.jsonl` |
| Local, unshared instructions | `CLAUDE.local.md` in the repository, `<config>/CLAUDE.md` |

- `<project>` is a path with every non-alphanumeric character replaced by `-` (long names are cut
  and hashed). Sessions use the working directory; memory is shared per git repository, so it sits
  under the main checkout's root even for worktrees and subdirectories.
- The `autoMemoryDirectory` setting moves memory elsewhere; `CLAUDE_CODE_PROJECT_DIR_NAME` renames
  `<project>`.
- Transcripts are deleted after 30 days by default (`cleanupPeriodDays`); memory files stay.
- Transcript lines are JSON objects carrying `type`, `timestamp`, `cwd` and `gitBranch`.

## Pi

Agent directory: `$PI_CODING_AGENT_DIR`, else `~/.pi/agent`.

| What | Where |
| --- | --- |
| Session histories | `<agent>/sessions/--<path>--/<timestamp>_<session-id>.jsonl` |
| User instructions | `<agent>/AGENTS.md` (or `CLAUDE.md`), `<agent>/APPEND_SYSTEM.md` |

- `<path>` is the working directory without its leading separator, with `/`, `\` and `:` replaced
  by `-`.
- The session directory can be moved with `--session-dir`, `$PI_CODING_AGENT_SESSION_DIR` or the
  `sessionDir` setting.
- The first line of a session is a header with the `cwd`. Entries form a tree (`id`, `parentId`), so
  one file can hold abandoned branches: follow the parents of the last entry for what was kept.
  `compaction` and `branch_summary` entries are useful summaries.
- Pi has no built-in memory store. An installed package may add one: check `packages` in
  `<agent>/settings.json`.

## Make sure the files belong to this project

Directory names are lossy and paths such as `/workspace` are reused by unrelated containers. Before
using a session, check that its recorded `cwd` is this repository (or a worktree or subdirectory of
it). For memory files, check that the content matches the project. Skip anything doubtful.
