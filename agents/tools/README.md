# Agent tools catalog

Tools coding agents can install on demand (skills, CLIs, MCP servers). Installs are done by an
agent through the `agent-tools` skill, using each tool's **live** install instructions, so they
don't go stale here.

Pi packages are not listed here: see [agents/config/pi](../config/pi/README.md#optional-packages).

| Tool | Kind | Use when |
| --- | --- | --- |
| [archify](archify/TOOL.md) | skill | the user wants an interactive diagram or explainer of a system, plan or codebase |
| [diagram-design](diagram-design/TOOL.md) | skill | alternative to archify: polished static diagrams and charts in a brand style, or redrawing Mermaid, draw.io, Excalidraw or PlantUML |
| [rtk](rtk/TOOL.md) | cli | the user wants to cut token usage by compressing verbose command output (git, tests, linters) |

## Entry layout

```
agents/tools/<name>/
  TOOL.md           frontmatter: name, kind (skill|cli|mcp), repo (upstream), license, source (URL
                    of the live install instructions, e.g. llms.txt), needs, reviewed (date)
                    body: what it is, when to reach for it, local notes (agent ids, pi, scope),
                    environments, usage, verify, security
  source.snapshot   last reviewed copy of `source`, used to show what changed upstream
```

Where upstream offers releases or tags, install a specific version rather than a mutable script,
and note it in the TOOL.md.

`check-source.sh <name>` fetches `source` and diffs it against the snapshot (`--all` prints one
status per tool). It never executes what it fetched.
`check-source.sh --accept <name>` stores the fetched copy after review.
Tools without a live source put their steps in the TOOL.md body instead, with pinned versions.
