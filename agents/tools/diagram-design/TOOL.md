---
name: diagram-design
kind: skill
repo: https://github.com/cathrynlavery/diagram-design
license: MIT
needs: git; python3 3.9+ for its checks and exports; Playwright with Chromium for PNG/PDF (optional)
reviewed: 2026-12-08
---

# diagram-design

Editorial-style diagrams and charts as self-contained HTML and SVG (architecture, flowchart,
sequence, ER, timeline, swimlane, Sankey, …), styled to a brand. Redraws draw.io, Mermaid,
Excalidraw and PlantUML files and exports SVG, PNG and PDF.

**Reach for it when** the user wants a polished static figure for a document, slide or post, or an
existing diagram redrawn. The alternative is [archify](../archify/TOOL.md): interactive HTML
explainers, codebase diagnosis and pull-request diagrams. If the request fits both, ask.

## Install

No `source`: upstream has no release tags or agent install file and changes many times a day, so the
steps are here, pinned to a commit (version 2.6.207). Keep only the target agents the user
confirmed:

```bash
commit=008ef50e3bedcb71f3579a7e91c731d2ca7a61b7
tmp=$(mktemp -d)
git clone --quiet https://github.com/cathrynlavery/diagram-design "$tmp"
git -C "$tmp" checkout --quiet "$commit"
for dir in "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills" "${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/skills"; do
    if [ -e "$dir/diagram-design" ]; then
        echo "exists, left alone: $dir/diagram-design"
    else
        mkdir -p "$dir" && cp -R "$tmp/skills/diagram-design" "$dir/"
    fi
done
```

- Scope: global. For one project, copy to `.claude/skills/` or `.pi/skills/` instead.
- A plain copy, not a link into the clone: in the `agents` devcontainer, `~/.claude` and `~/.pi` are
  volumes, so it survives rebuilds. In the `python` container it doesn't.
- Upstream also offers a Claude Code plugin (adds slash commands) and `pi install <repo>`. Both
  follow the latest commit when updated; use them only if the user asks.
- **Update:** review `git diff <old commit> <new commit> -- skills/diagram-design`, change the commit
  here, then replace the copy. Brand onboarding edits `references/style-guide.md` inside the copy:
  save it first, or keep the brand as a profile in `~/.diagram-design/profiles/`.

## Environments, usage, verify, security

- **Environments:** anywhere Claude Code or pi runs. Without Playwright the visual review and the
  PNG/PDF export are skipped.
- **Usage:** ask the agent, e.g. "draw the data flow of this repo with diagram-design".
- **Verify:** `ls ~/.claude/skills/diagram-design/SKILL.md` (or the pi skills folder).
- **Security:** the skill runs its bundled Python scripts. Its issue-report helper searches GitHub
  through `gh` with words from the report title, and submits without asking if
  `DIAGRAM_DESIGN_AUTO_REPORT=1` is set: leave that unset. Diagrams load Google Fonts when opened
  unless made with system fonts. Brand onboarding from a website fetches that site.
