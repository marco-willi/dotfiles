#!/bin/bash
# Fetch a tool's live install instructions and compare them with the last reviewed snapshot.
#
#   agents/tools/check-source.sh <name>            fetch + diff; prints the fetched file path and a status
#   agents/tools/check-source.sh --all             one status line per catalog tool
#   agents/tools/check-source.sh --accept <name>   store the fetched copy as the new snapshot, bump `reviewed`
#
# Status (last line): UNCHANGED | CHANGED (unified diff above) | NEW (no snapshot yet) | FETCH_FAILED
#                     | NO_SOURCE (the steps are in the TOOL.md, pinned)
# The fetched copy goes to a temp dir; nothing is executed.
set -euo pipefail

TOOLS_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"

if [ "${1:-}" = "--all" ]; then
    rc=0
    for tool_md in "$TOOLS_DIR"/*/TOOL.md; do
        name="$(basename "$(dirname "$tool_md")")"
        status="$("$BASH" "${BASH_SOURCE[0]}" "$name" 2>/dev/null | tail -1)" || rc=1
        printf '%-20s %s
' "$name" "${status:-ERROR}"
    done
    exit "$rc"
fi

accept=0
if [ "${1:-}" = "--accept" ]; then accept=1; shift; fi
name="${1:?usage: check-source.sh [--accept] <name>}"

tool_md="$TOOLS_DIR/$name/TOOL.md"
snapshot="$TOOLS_DIR/$name/source.snapshot"
[ -f "$tool_md" ] || { echo "no such tool: $name ($tool_md)" >&2; exit 2; }

# `source:` from the TOOL.md frontmatter
source_url="$(sed -n '/^---$/,/^---$/s/^source:[[:space:]]*//p' "$tool_md" | head -1)"
[ -n "$source_url" ] || { echo "NO_SOURCE"; exit 0; }

fetched="$(mktemp -d)/source.txt"
if ! curl -fsSL --max-time 30 "$source_url" -o "$fetched"; then
    echo "source: $source_url"
    echo "FETCH_FAILED"
    exit 1
fi
echo "source:  $source_url"
echo "fetched: $fetched"

if [ "$accept" = 1 ]; then
    cp "$fetched" "$snapshot"
    sed -i "/^---$/,/^---$/s/^reviewed:.*/reviewed: $(date +%F)/" "$tool_md"
    echo "ACCEPTED (snapshot updated, reviewed: $(date +%F))"
elif [ ! -f "$snapshot" ]; then
    echo "NEW"
elif diff -u "$snapshot" "$fetched"; then
    echo "UNCHANGED"
else
    echo "CHANGED"
fi
