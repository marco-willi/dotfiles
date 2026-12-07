#!/bin/bash
# Smoke test for install.sh in throwaway HOME directories. Linux/macOS (needs real symlinks).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
unset CLAUDE_CONFIG_DIR PI_CODING_AGENT_DIR DOTFILES_AGENTS DOTFILES_COMPONENTS

n_skills=$(find "$REPO/agents/skills" -mindepth 2 -maxdepth 2 -name SKILL.md | wc -l)
total=$((2 * n_skills))

fail() { echo "FAIL: $1" >&2; exit 1; }
expect() { grep -qF -- "$2" <<<"$1" || { echo "$1" >&2; fail "expected '$2'"; }; }
new_home() { export HOME="$WORK/$1"; mkdir -p "$HOME"; }

# clean install from another cwd, then a repeat run
new_home clean
cp -R "$REPO" "$HOME/dotfiles"
cd /
out=$("$HOME/dotfiles/install.sh")
expect "$out" "installed $total, updated 0, unchanged 0, removed 0, conflicts 0"
[ -f "$HOME/.claude/skills/pandas/SKILL.md" ] || fail "claude skill not readable"
[ -f "$HOME/.pi/agent/skills/pandas/SKILL.md" ] || fail "pi skill not readable"
[ -f "$HOME/.claude/skills/agent-tools/../../tools/README.md" ] || fail "tools catalog not at ../../tools from agent-tools"
[ -x "$HOME/dotfiles/agents/tools/check-source.sh" ] || fail "check-source.sh not executable"
out=$("$HOME/dotfiles/install.sh")
expect "$out" "installed 0, updated 0, unchanged $total, removed 0, conflicts 0"

# links from the old .claude/skills layout, a removed skill, and a foreign dangling link
new_home upgrade
cp -R "$REPO" "$HOME/dotfiles"
mkdir -p "$HOME/.claude/skills"
ln -s "$HOME/dotfiles/.claude/skills/pandas" "$HOME/.claude/skills/pandas"
ln -s "$HOME/dotfiles/.claude/skills/gone" "$HOME/.claude/skills/gone"
ln -s /nowhere "$HOME/.claude/skills/foreign"
out=$("$HOME/dotfiles/install.sh" --agents claude)
expect "$out" "installed $((n_skills - 1)), updated 1, unchanged 0, removed 1, conflicts 0"
[ -L "$HOME/.claude/skills/foreign" ] || fail "foreign link removed"
[ ! -e "$HOME/.pi" ] || fail "--agents claude touched pi"

# existing user files are kept; --strict reports them; --force backs them up
new_home conflict
cp -R "$REPO" "$HOME/dotfiles"
mkdir -p "$HOME/.claude/skills/pandas"
echo mine > "$HOME/.claude/skills/pandas/SKILL.md"
out=$(DOTFILES_AGENTS=claude "$HOME/dotfiles/install.sh")
expect "$out" "conflicts 1"
[ "$(cat "$HOME/.claude/skills/pandas/SKILL.md")" = mine ] || fail "user skill overwritten"
if "$HOME/dotfiles/install.sh" --agents claude --strict >/dev/null; then fail "--strict exited 0"; fi
"$HOME/dotfiles/install.sh" --agents claude --force >/dev/null
[ -L "$HOME/.claude/skills/pandas" ] || fail "--force did not link"
[ "$(cat "$HOME"/.claude/pandas.bak.*/SKILL.md)" = mine ] || fail "no backup"

# dry run, uninstall, bad arguments
new_home dry
"$REPO/install.sh" --dry-run >/dev/null
[ ! -e "$HOME/.claude" ] || fail "--dry-run created files"
"$REPO/install.sh" >/dev/null
mkdir "$HOME/.claude/skills/own"
out=$("$REPO/install.sh" --uninstall)
expect "$out" "removed $total"
[ -d "$HOME/.claude/skills/own" ] || fail "uninstall removed a user dir"
if "$REPO/install.sh" --agents nope >/dev/null 2>&1; then fail "unknown agent accepted"; fi

# component selection
new_home components
if "$REPO/install.sh" --components skills,nope >/dev/null 2>&1; then fail "unknown component accepted"; fi
[ ! -e "$HOME/.claude" ] || fail "installed before rejecting a component"
out=$(DOTFILES_COMPONENTS=skills "$REPO/install.sh")
expect "$out" "installed $total"

echo "OK: install.sh smoke test ($n_skills skills)"
