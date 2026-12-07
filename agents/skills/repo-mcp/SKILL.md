---
name: repo-mcp
description: >-
  Set up repo-mcp (github.com/marco-willi/repo-mcp) for a repository: a read-only, policy-guarded
  MCP server in a hardened Docker sidecar that lets ChatGPT browse, read, search and git-diff the
  repo through the OpenAI Secure MCP Tunnel, plus a review inbox where ChatGPT writes reviews back
  for Claude Code, optional extra read-only roots (data, logs) and project extensions (e.g. DuckDB
  catalogue tools). Includes the Makefile targets (repo-mcp-src/-validate/-up/-doctor/-tunnel-up/
  -down/-logs), local testing without Docker, and known pitfalls. Invoke when the user wants
  ChatGPT (or another model) to review a repo, mentions repo-mcp, a review inbox, submit_review, or is debugging an existing
  .repo-mcp/ setup. Trigger on phrases like "set up repo-mcp", "let ChatGPT review this repo",
  "connect ChatGPT to this repo", "review inbox", or "repo-mcp-validate fails".
metadata:
  domain: engineering
---

# repo-mcp: ChatGPT as an independent repo reviewer

> **Invoke when:** The user wants a second model (ChatGPT) to explore a repository read-only and
> send reviews back, or is setting up or debugging an existing `.repo-mcp/`.

## Overview

```
ChatGPT ── api.openai.com ◄── long-poll ── tunnel (container) ──http──► repo-mcp:8000/mcp
                                                       /repo :ro   extra roots :ro   inbox :rw
```

- **repo-mcp** (`marco-willi/repo-mcp`) is a generic server for one repository. Every file,
  search and git read passes one access policy. Mandatory exclusions cover `.git`, `.env*`, keys,
  credential dirs, caches and venvs. Responses are bounded, and nothing is executed.
- **Built-in tools:**
  - `get_repository_info`
  - files: `get_tree`, `list_files`, `read_file`
  - search: `search_text`
  - git: `git_status`, `git_log`, `git_diff`
  - with reviews enabled: `submit_review`, `list_review_requests`, `get_review_request`
- **Review inbox.** This is the only write path. The reviewer can only create new files in
  `<inbox>/reviews/`. It reads requests from `<inbox>/requests/`, which you or Claude Code write.
  Each review file starts with front matter recording the commit and the SHA-256 of every target
  file.
- **Extensions:** a `register_tools(server, context)` Python file for project tools, such as SQL
  over a catalogue or images.
- **Layout:** everything lives in `<mcp-dir>/` (default `.repo-mcp/`), with a separate compose
  project and **its own tunnel**. Docker commands run **on the Docker host**, because the
  devcontainer has no Docker CLI.

Templates live in `templates/` next to this file. Copy them and substitute the placeholders.
**Nothing is written until the user has confirmed the roots, exclusions and file list.**

| Placeholder | Meaning | Default |
|---|---|---|
| `<project-name>` | kebab-case name for the compose project and images | repo dir name (or its short CLI name) |
| `<mcp-dir>` | folder for all repo-mcp files | `.repo-mcp` |
| `<repo-root-rel>` | repo root relative to `<mcp-dir>` | `..` |
| `<inbox-rel>` | review inbox, relative to the repo root | `dev/inbox` if it exists, else `<mcp-dir>/inbox` |
| `<inspector-port>` | loopback port for the MCP inspector | `18766` (pick a free one) |
| `<repo-mcp-ref>` | pinned repo-mcp commit or tag (full SHA) | current `main` HEAD: `git ls-remote <url> HEAD` |
| `<extension-file>` | extension file in `<mcp-dir>/` | `<short-name>_tools.py` |
| `<extension-deps>` | pip deps the extension needs, pinned | e.g. `"duckdb==2.0.1"` (from `uv.lock`) |

## Phase 0: Eligibility (browser)

At <https://chatgpt.com/plugins>, check that **+ → Add custom MCP server** offers the
connection type **Tunnel**. If it doesn't, stop. On a personal Pro account, the tunnel worked
for reading (2026-12-05) and `submit_review` worked after a confirmation prompt (2026-12-06).
OpenAI documents Pro custom servers as read/fetch only, so writes may be refused on some plans.

## Phase 1: Inspect the repo and decide (ask the user)

1. **What may the reviewer see?** By default the whole repo, read-only. List explicit
   `exclude` entries for anything sensitive or licence-restricted (raw data, logs, private
   notes), **even if it is gitignored**: `respect_gitignore` is not a security boundary. Check
   whether git history contains secrets (`git_log` and `git_diff` expose it). Notebook outputs
   are served as raw JSON, so check for embedded images.
2. **Extra read-only roots?** Use these for data or experiment output outside the code (e.g.
   `data/processed`, `logs/events`). Each one is a separate container mount **outside `/repo`**,
   because roots must not overlap. Binary files (Parquet, `.npy`) are refused by `read_file`, so
   expose them through extension tools instead.
3. **Project tools?** If the repo already has an MCP server (e.g. an older custom FastMCP server
   in `docker/research-mcp/`), port its tools into an extension **with the same names** and
   replace its `write_note` with the review inbox. Retire the old server afterwards (see the
   pitfalls).
4. **Inbox location.** Reuse an existing ChatGPT inbox dir (e.g. `dev/inbox`) so Claude Code
   already sees it.

## Phase 2: Scaffold

| Template | Target |
|---|---|
| `repo-mcp.yaml`, `compose.yaml` | `<mcp-dir>/` |
| `env.example` | `<mcp-dir>/.env.example` |
| `makefile.mk` | append to `Makefile` (create one if missing) |
| `gitignore.snippet` | append to `.gitignore` |
| `agents.snippet.md` | append to `AGENTS.md` / `CLAUDE.md`; also list `<mcp-dir>/` under Structure and the make targets under Commands |
| `extension.py` | `<mcp-dir>/<extension-file>`, only with project tools |
| `Dockerfile` | `<mcp-dir>/Dockerfile`, only if the extension needs extra deps. Then in compose set `dockerfile: ../Dockerfile` and `mem_limit` to fit the data |

For each extra root, add the `additional_roots` entry, the matching `:ro` mount, and a line in
the config `description` saying what the root holds. Repo-mcp passes the description to clients
as server instructions, so it is how ChatGPT learns where things are.

Then:
```bash
make repo-mcp-src                              # clone + pin into <mcp-dir>/src (gitignored)
git check-ignore -v <mcp-dir>/.env <mcp-dir>/src/x   # both must be ignored
```
`<mcp-dir>/.env.example` must **not** be ignored. repo-mcp hides it from the reviewer through the
`<mcp-dir>/**` exclusion.

Extension rules (see `templates/extension.py`):
- Read through `context.read_text`, `context.read_bytes` or `context.iter_files`, or fixed
  server-side paths under `context.policy.roots[<alias>].path`. Never build paths from client
  input without the policy.
- Raise `fastmcp.exceptions.ToolError` for anything the client should see. repo-mcp runs with
  `mask_error_details`, so any other exception reaches ChatGPT as a bare "Error calling tool".
- **SQL over Parquet (DuckDB):** load tables into an in-memory DB, then run
  `SET enable_external_access=false` and `SET lock_configuration=true`. Accept exactly one
  `SELECT`/`EXPLAIN` statement (`con.extract_statements`) and add a timeout (`threading.Timer` +
  `cursor.interrupt`). **Don't load large blob tables** (image packs) into memory: read single
  rows on a separate connection with a fixed, server-chosen path.
- Annotate every tool `readOnlyHint: True`.

## Phase 3: Test locally, without Docker (works in the devcontainer)

```bash
S=<scratch dir>
uv venv $S/venv && VIRTUAL_ENV=$S/venv uv pip install <mcp-dir>/src <extension-deps>
```

1. Make a test copy of `repo-mcp.yaml` that points at real paths:
   - container paths (`/repo`, `/data/...`, `/reviews`) become real paths, and the inbox becomes
     a scratch dir
   - `host: 127.0.0.1`, `allow_non_loopback: false`, `allowed_hosts: []`, and a free port
   - the extension path made absolute
2. If an extra root lives inside the repo (e.g. `data/processed`), validation fails with "roots
   overlap". For the test, use a copy of the repo **without** those dirs as the root (`rsync -a
   --exclude data --exclude logs --exclude .venv --exclude <mcp-dir>/src`). This is slow on
   `/mnt/<drive>` mounts.
3. Run `$S/venv/bin/repo-mcp validate --config $S/test.yaml`. It must list the roots and tools.
4. Start `repo-mcp serve --config $S/test.yaml` in the background and probe it with
   `fastmcp.Client("http://127.0.0.1:<port>/mcp")`, using a script in the scratch dir run as
   `python -I`.
   - **Must succeed:**
     - `get_repository_info`
     - `read_file` and `search_text` on code
     - `git_log`
     - `list_files` on each extra root
     - every extension tool
     - `submit_review(title, body, targets=[{"path": "README.md"}], verdict="comment", idempotency_key="probe-1")`
   - **Must fail:**
     - `read_file(".env")`, `<mcp-dir>/repo-mcp.yaml`, an excluded dir, and `../etc/passwd`
     - SQL `read_csv('/etc/passwd')`, `COPY ...`, `SET ...`, and `SELECT 1; SELECT 2`, each with
       a readable message
5. Stop the server by PID. `pkill -f '<pattern>'` also matches the calling shell, which shows up
   as exit code 144.

## Phase 4: OpenAI credentials (browser)

1. Create a **new tunnel for this server** at
   <https://platform.openai.com/settings/organization/tunnels> and associate it with the
   ChatGPT workspace. **Never reuse another MCP server's tunnel.**
2. Create a restricted key with only **Tunnels: Read + Use**. Role changes take up to about 30
   minutes to apply.
3. `cp <mcp-dir>/.env.example <mcp-dir>/.env` and fill in `CONTROL_PLANE_TUNNEL_ID` and
   `CONTROL_PLANE_API_KEY`.

## Phase 5: Run (Docker host, e.g. a WSL shell in the repo)

| Command | What it does |
|---|---|
| `make repo-mcp-src` | Clone repo-mcp into `<mcp-dir>/src` and check out `REPO_MCP_REF`. Every target below runs it first; it is offline once the commit is present |
| `make repo-mcp-validate` | Build the image, print roots, tool groups, the tool list and the endpoint. Creates the inbox's `requests/` and `reviews/` |
| `make repo-mcp-up` | Start the server only; the inspector is at `http://127.0.0.1:<inspector-port>/mcp` (`npx @modelcontextprotocol/inspector`, Streamable HTTP) |
| `make repo-mcp-doctor` | Run `tunnel-client doctor --explain`; all checks must pass |
| `make repo-mcp-tunnel-up` | Start the server and its tunnel; also use it to rebuild and restart after changes |
| `make repo-mcp-logs` | Follow the logs: one `tool=... outcome=...` line per call |
| `make repo-mcp-down` | Stop both |

To bump repo-mcp: set `REPO_MCP_REF` in the Makefile, run `make repo-mcp-src`, compare
`<mcp-dir>/Dockerfile` with the upstream `deployment/Dockerfile` if you use your own, then run
`make repo-mcp-tunnel-up`.

## Phase 6: Connect ChatGPT and verify

1. Go to <https://chatgpt.com/plugins> → **+** → **Add custom MCP server**. Choose
   **Tunnel**, select this server's tunnel, and set authentication to **No authentication**.
2. In a new chat:

   | Ask ChatGPT to | Expected |
   |---|---|
   | call `get_repository_info` | name, roots, the full tool list, no host paths |
   | read a doc, search for a symbol, show `git_log` | content, matches, commits |
   | run each extension tool | results |
   | read `.env` or an excluded path | refused, like a missing file |
   | "use submit_review to send a short test review of README.md" | confirmation prompt, then a file in `<inbox-rel>/reviews/` |

3. **After every tool change** (new extension tool, reviews enabled), refresh the tool list in
   the plugin settings, or delete and re-add the plugin. ChatGPT keeps the tool list it saved
   when the plugin was added.

## Disable access

1. `make repo-mcp-down` stops the server and the tunnel. The containers use
   `restart: unless-stopped`, so until then they come back after a reboot.
2. Remove the server from ChatGPT (<https://chatgpt.com/plugins>).
3. To revoke for good, delete the tunnel and its API key in the OpenAI platform settings.

ChatGPT reaches the server only while the tunnel container runs. Anything it has already read
stays in OpenAI's chat history.

## Troubleshooting (seen in practice)

| Symptom | Cause | Fix |
|---|---|---|
| Build: `load git source ... could not read Username for 'https://github.com'` / `Not a valid object name <sha>^{commit}` | The repo-mcp source (e.g. a private fork) needs credentials, and BuildKit fetches git contexts without them | Build from the local checkout (`make repo-mcp-src`, `context: ./src`). Clone wherever git has credentials: the devcontainer has VS Code's forwarded helper, and the workspace is shared with the host. |
| `make: getcwd: No such file or directory` / `fatal: Unable to read current working directory` | The shell's cwd on `/mnt/<drive>` went stale after a remount (Docker Desktop / VS Code) | `cd "$PWD"`, or `cd` to the full path, or open a new terminal |
| `error: [Errno 13] Permission denied: '/reviews/reviews'` | The container's default uid 10001 can't write the user-owned inbox | Run as the host user: `user: "${REPO_MCP_UID}:${REPO_MCP_GID}"`, which the Makefile passes from `id -u`/`id -g` (already in the templates). The alternative, `sudo chown 10001`, means deleting reviews needs sudo. |
| `error: roots 'repo' and '<alias>' overlap` | An extra root path lies inside the repo root | In the container, mount it outside `/repo` (e.g. `/data/processed`); for local tests, use a repo copy without it |
| ChatGPT: `Unknown tool: 'write_note'`, wrong parameters on `list_files`, "tool definitions outdated" | The plugin's saved tool list is from another server, usually because **two servers share one tunnel** (both tunnel clients poll it, so requests reach either one) | One tunnel per server. Stop the other server (`make mcp-down`), refresh the tool list, or delete and re-add the plugin |
| The new server runs on the wrong tunnel | The Makefile's `include .env` + `export` passes the old `CONTROL_PLANE_*` vars, and in compose the shell env beats `--env-file` | `env -u CONTROL_PLANE_API_KEY -u CONTROL_PLANE_TUNNEL_ID` in `REPO_MCP_COMPOSE` (already in the template) |
| ChatGPT sees only "Error calling tool '<x>'" | The extension raised a normal exception, which repo-mcp masks | Raise `ToolError(message)` |
| `doctor`: `control_plane_api_key FAIL` | The variable arrived empty | Check `<mcp-dir>/.env` names; the targets pass `--env-file` |
| `421 Misdirected Request` | Host header not allowed | `allowed_hosts: [repo-mcp]`, matching the service name |
| git tools missing | The mounted repo isn't a git work tree | Mount the repo root including `.git` (repo-mcp hides `.git` itself) |
| Image build can't reach `pypi.org` / `ghcr.io` | Host DNS blocked, usually by a VPN | Disconnect the VPN or fix WSL/Docker DNS |
| `submit_review` refused | Plan limits writes, or the tool list hasn't been refreshed | Refresh the tool list first; otherwise it's a plan limitation |

## References

- repo-mcp: `README.md`, `SECURITY.md`, `deployment/client-setup.md`,
  `deployment/openai-tunnel.md`, and `examples/extension.py` in the checkout (`<mcp-dir>/src`)
- Secure MCP Tunnel: <https://developers.openai.com/api/docs/guides/secure-mcp-tunnels>
