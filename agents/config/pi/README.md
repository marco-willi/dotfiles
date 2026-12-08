# Pi configuration

The Pi packages I want in every environment. [settings.json](settings.json) is the only list of them
and of their versions. Pi's own package manager installs them.

| Package | Why it is a default |
| --- | --- |
| [pi-subagents](https://github.com/nicobailon/pi-subagents) | delegation, parallel and background subagents |
| [pi-mcp-adapter](https://github.com/nicobailon/pi-mcp-adapter) | MCP servers behind one proxy tool, to save context |
| [pi-web-access](https://github.com/nicobailon/pi-web-access) | web search and page, PDF and GitHub retrieval |
| [pi-interactive-shell](https://github.com/nicobailon/pi-interactive-shell) | drive REPLs, TUIs and long-running terminal programs |
| [pi-lens](https://github.com/apmantza/pi-lens) | LSP diagnostics, linting and structural search |

**Packages are third-party code running with all of your permissions.** None of the defaults is a
sandbox, and neither are subagent sessions or git worktrees.

## Optional packages

Never installed automatically. Install one with `pi install <source>`, remove it with
`pi remove <source>`. Versions were reviewed on 2026-12-07 from docs and registry data; none was run.

| Source | Use it for | Needs and configuration | Overlap and security |
| --- | --- | --- | --- |
| [`npm:@plannotator/pi-extension@0.29.22`](https://github.com/backnotprop/plannotator) | reviewing plans and diffs in a browser | Pi 0.79.1+, a browser. `~/.pi/agent/plannotator.json`; in a devcontainer set `PLANNOTATOR_REMOTE=1`, a fixed `PLANNOTATOR_PORT` and forward it | adds its own plan mode. Runs a local web server; its code has sharing, remote-access and telemetry endpoints, so check those settings before using it on private code |
| [`npm:@quintinshaw/pi-dynamic-workflows@3.15.3`](https://github.com/QuintinShaw/pi-dynamic-workflows) | scripted fan-out to many subagents | Pi 0.80.8+. State in `~/.pi/workflows` | a second orchestrator next to `pi-subagents`. The word "workflow" in a prompt arms it (`/workflows-trigger off`). Up to 1000 subagents, no token budget unless set |
| [`npm:pi-processes@0.4.3`](https://github.com/jvm/pi-mono/tree/HEAD/packages/pi-processes) | background processes from `bash` | Linux or macOS | replaces Pi's `bash` tool, overlaps `pi-interactive-shell`. Sends install telemetry unless `PI_TELEMETRY=0` |
| [`npm:pi-sandbox@0.9.0`](https://github.com/carderne/pi-sandbox) | limiting file and network access of commands | Pi 1.5.2+, ripgrep; on Linux also bubblewrap and socat. `~/.pi/agent/sandbox.json`. In Docker it usually needs extra privileges: check with `/sandbox` | wraps `bash`, so it may clash with `pi-processes`. Other extensions stay unsandboxed, possibly including `interactive_shell` commands |
| [`npm:@tintinweb/pi-subagents@0.26.3`](https://github.com/tintinweb/pi-subagents) | alternative to `pi-subagents`, with scheduling | Pi 1.1.0+ | **replaces** the default: `pi remove` that first, never load both. The installer then reports a conflict and keeps your choice |

All are MIT licensed, Plannotator MIT or Apache-2.0.

## Install

```bash
~/dotfiles/install.sh                          # skills, global instructions and Pi packages
~/dotfiles/install.sh --components pi-config   # Pi packages only
~/dotfiles/install.sh --dry-run                # show what would change
```

Needs Pi 1.2.0 or newer, `node`, `npm` and access to the npm registry (tested with Pi 1.8.0). Without
Pi, a default run skips this step; `--components pi-config` fails instead. A failed package install
makes the script exit 1; run it again once the cause is fixed.

The script writes to `~/.pi/agent`, or `$PI_CODING_AGENT_DIR`:

- `pi install` adds the packages to `settings.json` and installs them under `npm/`.
- `extensions/pi-lens-no-autoinstall.ts` links to [the file here](pi-lens-no-autoinstall.ts).
- `APPEND_SYSTEM.md` links to [my working preferences](APPEND_SYSTEM.md).
- `dotfiles-packages.json` records which versions the script put there.

## Working preferences

[APPEND_SYSTEM.md](APPEND_SYSTEM.md) is added to Pi's default system prompt (there is no
`SYSTEM.md`, which would replace it). An existing file of your own is a conflict and kept; `--force`
replaces it and keeps a `.bak.<timestamp>` copy next to it. Edits and `git pull` apply to new
sessions through the link.

Pi uses **one** appended file, it does not combine them:

| Situation | What is appended |
| --- | --- |
| `--append-system-prompt` on the command line | only that |
| trusted project with `.pi/APPEND_SYSTEM.md` | only the project file |
| otherwise, including an untrusted project | this file |

A project that needs its own additions and these preferences has to repeat them in its file.

With `pi-subagents`:

- **Fresh subagents (the default) do not get the preferences**, nor a project's `APPEND_SYSTEM.md`:
  the package leaves it out on purpose. They work from their agent prompt and the task, so state
  agreed decisions and limits (such as "report only, change nothing") in the delegation.
- **Forked subagents** (`context: "fork"`, the default of `oracle`) inherit the parent's system
  prompt, preferences included.

## Local settings

Other settings, your own packages and per-package filters (`{"source": ..., "skills": []}`) are kept.

| Local state | Result |
| --- | --- |
| package missing | installed |
| the version this script installed, and the pin here changed | updated |
| another version you chose, or an unpinned entry | conflict, kept |
| same name from elsewhere (another npm scope, git, a local path), e.g. `@tintinweb/pi-subagents` | conflict, kept; the managed one is not added |
| package removed from `settings.json` here | kept and reported once; `pi remove <source>` removes it |

`--force` replaces conflicting entries after copying `settings.json` to `settings.json.bak.<timestamp>`.
Filters survive a version change, but not the replacement of a package from elsewhere.
`--uninstall` removes the links only, never packages. Conflicts are found in the user settings, not
in a project's `.pi/settings.json`.

## Change, update and pin

- **Add:** read the source of the new version, add `npm:<name>@<version>` to `settings.json` and a row
  above, test, commit.
- **Update:** compare versions (`npm view <name> version`), read the changes (`npm diff
  --diff=<name>@<old> --diff=<name>@<new>`), edit the pin, run `install.sh`. `pi update` leaves
  pinned packages alone, so nothing updates unattended.
- **Remove:** delete the entry and its row, then `pi remove` it where it is installed.

Only the packages themselves are pinned. Their npm dependencies are resolved within the declared
ranges at install time. npm may warn that `@ast-grep/cli` has an unapproved install script; its
binary works without it.

## Package notes

Credentials and private endpoints stay in `~/.pi/agent` or in environment variables, never in this
repo. In the `agents` devcontainer, `~/.pi` is a volume and survives rebuilds; `~/.config` and
`~/.pi-lens` do not.

### pi-subagents

- Works without configuration. Built-in agents use the session's model. Optional settings:
  `subagents.defaultModel` and `subagents.agentOverrides` in `settings.json`, own agents in
  `~/.pi/agent/agents/*.md`, limits and `asyncByDefault` in
  `~/.pi/agent/extensions/subagent/config.json`.
- Parallel and background runs are built in. Children work in the current directory unless told
  otherwise, and run tools without extra approval. Each one costs model tokens.
- Bundled `claude-code`, `codex-exec` and `cursor-agent` profiles call those CLIs, with their own
  login and billing. They need the CLI installed.

### pi-mcp-adapter

- Pi has built-in MCP. The adapter replaces it and adds `-builtin:mcp` to your `extensions` on first
  start. If you remove the adapter, re-enable `mcp` in `pi config`.
- Put private servers in `~/.pi/agent/mcp.json` (`pi mcp add` still writes it). It also reads
  `~/.config/mcp/mcp.json` and a project's `.mcp.json`; the latter needs your approval, and is
  skipped in non-interactive runs. Reference secrets as `${VAR}`.
- The [repo-mcp](../../skills/repo-mcp/SKILL.md) skill is unaffected: it serves a repo to ChatGPT and
  configures no MCP client.

### pi-web-access

- No key needed: search uses Exa's free MCP endpoint, pages are fetched directly. Queries and URLs
  leave your machine.
- **It uses provider keys it finds** (`OPENAI_API_KEY`, `BRAVE_API_KEY`, ...) and a ChatGPT
  subscription login as search backends, some of them billed. To allow only Exa, put
  `{"webSearch": {"allowedProviders": ["exa"]}}` in `~/.pi/agent/web-search.json`.
- Browser cookies, hosted page-fetching fallbacks and the browser-based result curator are off by
  default. Video frames need `ffmpeg` (and `yt-dlp` for YouTube); `gh` improves GitHub fetches.

### pi-interactive-shell

- Ships prebuilt PTY binaries for Linux (glibc and musl), macOS and Windows; no compiler needed.
  Upstream calls Linux experimental.
- The interactive and hands-free modes need Pi's terminal UI. In `pi -p`, a `dispatch` run left Pi
  hanging in testing: don't use this tool in scripted runs.
- Commands run unrestricted. A `launchPolicy` in `~/.pi/agent/interactive-shell.json` can require
  confirmation. The optional TypeSafe supervision sends terminal text out and is off by default.
- `npm audit` reports a denial-of-service advisory in its `re2js` dependency (used for its own
  output patterns).

### pi-lens

- **It edits files:** formatting and autofixes run by default. Turn them off with
  `{"format": {"enabled": false}, "autofix": {"enabled": false}}` in `~/.pi-lens/config.json`, or
  per project in `.pi-lens.json`. It also warns about or blocks edits to files not read first.
- **Downloads are turned off** by the linked extension, so it uses project tools or `PATH`. Set
  `PI_LENS_DISABLE_TOOL_INSTALL=0` and `PI_LENS_DISABLE_LSP_INSTALL=0` to allow them again.
- Python: `uv add --dev pyright ruff`. TypeScript: `npm install -D typescript` (version 7; older
  versions also need `typescript-language-server`). Pi must trust the project to run its binaries.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `skipped pi is not on PATH` | install Pi, then run `install.sh` again |
| `failed pi install ...` | read the npm error above it: network, proxy or registry access, or a version that does not exist |
| `conflict npm:...` | keep your version, or `--force` |
| `settings.json: ... Fix it and re-run` | repair the JSON. `pi install` would report success without saving |
| warning that built-in `mcp` was not loaded | expected with the adapter |
| a tool is "not installed" in `/lens-health` | add it to the project or `PATH` |
| a package fails to load | `pi list`, then `pi remove <source>` and run `install.sh` again; `pi -ne` starts without extensions |
