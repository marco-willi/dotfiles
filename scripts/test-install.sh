#!/bin/bash
# Smoke test for install.sh in throwaway HOME directories. Linux/macOS (needs real symlinks).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
unset CLAUDE_CONFIG_DIR PI_CODING_AGENT_DIR DOTFILES_AGENTS DOTFILES_COMPONENTS
# The skill tests must not install real Pi packages where pi happens to be on PATH.
export DOTFILES_COMPONENTS=skills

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

# pi-config against a stand-in for pi, which records packages without downloading anything
mkdir -p "$WORK/bin"
cat > "$WORK/bin/pi" <<'EOF'
#!/usr/bin/env node
const fs = require("fs");
const [command, spec] = process.argv.slice(2);
if (command === "--version") { console.log("1.8.0"); process.exit(0); }
if (process.env.FAKE_PI_FAIL && spec.includes(process.env.FAKE_PI_FAIL)) process.exit(1);
const dir = process.env.PI_CODING_AGENT_DIR || `${process.env.HOME}/.pi/agent`;
const file = `${dir}/settings.json`;
const settings = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file)) : {};
const name = (s) => s.replace(/^npm:/, "").replace(/(?<=.)@[^@/]*$/, "");
const packages = (settings.packages ??= []);
const i = packages.findIndex((p) => name(p.source ?? p) === name(spec));
if (command === "remove") packages.splice(i, 1);
else {
  if (i < 0) packages.push(spec);
  else if (packages[i].source) packages[i].source = spec;
  else packages[i] = spec;
  const pkg = `${dir}/npm/node_modules/${name(spec)}`;
  fs.mkdirSync(pkg, { recursive: true });
  fs.writeFileSync(`${pkg}/package.json`, JSON.stringify({ version: spec.split("@").pop() }));
}
fs.writeFileSync(file, JSON.stringify(settings));
EOF
chmod +x "$WORK/bin/pi"
unset DOTFILES_COMPONENTS
PATH="$WORK/bin:$PATH"
has() { grep -qF -- "$1" "$HOME/.pi/agent/settings.json"; }

new_home pi
cp -R "$REPO" "$HOME/dotfiles"
managed="$HOME/dotfiles/agents/config/pi/settings.json"
n_pkgs=$(grep -c '"npm:' "$managed")
mkdir -p "$HOME/.pi/agent"
echo '{"theme":"dark","packages":["npm:mine@1.0.0",{"source":"npm:pi-web-access@0.0.1","skills":[]}]}' > "$HOME/.pi/agent/settings.json"
"$HOME/dotfiles/install.sh" --components pi-config --dry-run >/dev/null
if [ -e "$HOME/.pi/agent/extensions" ] || has pi-lens; then fail "--dry-run changed pi"; fi
out=$("$HOME/dotfiles/install.sh" --components pi-config)
expect "$out" "installed $((n_pkgs + 1)), updated 0, unchanged 0, removed 0, conflicts 1"
if ! { has '"theme":"dark"' && has npm:mine@1.0.0 && has npm:pi-web-access@0.0.1; }; then fail "local settings not preserved"; fi
[ -L "$HOME/.pi/agent/extensions/pi-lens-no-autoinstall.ts" ] || fail "pi-lens guard not linked"
[ ! -e "$HOME/.claude" ] || fail "pi-config touched claude"
out=$("$HOME/dotfiles/install.sh" --components pi-config)
expect "$out" "installed 0, updated 0, unchanged $((n_pkgs + 1)), removed 0, conflicts 1"
out=$("$HOME/dotfiles/install.sh" --components pi-config --force)
expect "$out" "updated 1"
has '"skills":[]' || fail "package filter lost"

# a new pin updates what the script installed; a dropped package is kept
sed -i.orig 's/pi-lens@[0-9.]*/pi-lens@99.0.0/; s/"npm:pi-interactive-shell@[0-9.]*",//' "$managed"
out=$("$HOME/dotfiles/install.sh" --components pi-config)
# unchanged counts the two links too: n_pkgs - 2 packages plus 2
expect "$out" "updated 1, unchanged $n_pkgs, removed 0, conflicts 0"
expect "$out" "unmanaged"
if ! { has npm:pi-lens@99.0.0 && has pi-interactive-shell; }; then fail "update or keep failed"; fi
sed -i.orig 's/pi-lens@99.0.0/pi-lens@99.0.1/' "$managed"
if out=$(FAKE_PI_FAIL=pi-lens "$HOME/dotfiles/install.sh" --components pi-config); then fail "failed install exited 0"; fi
expect "$out" "failed 1"
echo '{ broken' > "$HOME/.pi/agent/settings.json"
if "$HOME/dotfiles/install.sh" --components pi-config >/dev/null 2>&1; then fail "broken settings.json accepted"; fi

# another source of a managed package, such as the other subagent implementation, blocks it
new_home pi-other
mkdir -p "$HOME/.pi/agent"
echo '{"packages":["npm:@tintinweb/pi-subagents@0.1.0","git:github.com/apmantza/pi-lens@v1"]}' > "$HOME/.pi/agent/settings.json"
out=$("$REPO/install.sh" --components pi-config)
expect "$out" "conflicts 2"
if has npm:pi-subagents || has npm:pi-lens; then fail "installed next to another source"; fi

# APPEND_SYSTEM.md is linked into the agent dir, never over a file of the user's
new_home pi-prompt
export PI_CODING_AGENT_DIR="$HOME/custom"
mkdir -p "$PI_CODING_AGENT_DIR"
prompt="$PI_CODING_AGENT_DIR/APPEND_SYSTEM.md"
echo mine > "$prompt"
out=$("$REPO/install.sh" --components pi-config)
expect "$out" "conflicts 1"
[ ! -L "$prompt" ] && [ "$(cat "$prompt")" = mine ] || fail "user APPEND_SYSTEM.md overwritten"
"$REPO/install.sh" --components pi-config --force >/dev/null
cmp -s "$prompt" "$REPO/agents/config/pi/APPEND_SYSTEM.md" && [ -L "$prompt" ] || fail "APPEND_SYSTEM.md not linked"
[ "$(cat "$PI_CODING_AGENT_DIR"/APPEND_SYSTEM.md.bak.*)" = mine ] || fail "no APPEND_SYSTEM.md backup"
"$REPO/install.sh" --components pi-config --uninstall >/dev/null
[ ! -e "$prompt" ] && [ ! -L "$prompt" ] || fail "uninstall kept the APPEND_SYSTEM.md link"
[ ! -e "$PI_CODING_AGENT_DIR/SYSTEM.md" ] && [ ! -e "$HOME/.claude" ] || fail "unexpected files"
unset PI_CODING_AGENT_DIR

# instructions: one policy file linked for both agents, user files untouched
policy="$REPO/agents/skills/memory/references/policy.md"
new_home instructions
mkdir -p "$HOME/.claude"
echo mine > "$HOME/.claude/CLAUDE.md"
"$REPO/install.sh" --components instructions --dry-run >/dev/null
[ ! -e "$HOME/.claude/rules" ] && [ ! -e "$HOME/.pi" ] || fail "--dry-run created instructions"
out=$("$REPO/install.sh" --components instructions)
expect "$out" "installed 2, updated 0, unchanged 0, removed 0, conflicts 0"
for link in "$HOME/.claude/rules/persistent-knowledge.md" "$HOME/.pi/agent/AGENTS.md"; do
    [ -L "$link" ] && cmp -s "$link" "$policy" || fail "policy not linked at $link"
done
[ "$(cat "$HOME/.claude/CLAUDE.md")" = mine ] || fail "CLAUDE.md changed"
out=$("$REPO/install.sh" --components instructions)
expect "$out" "installed 0, updated 0, unchanged 2, removed 0, conflicts 0"
out=$("$REPO/install.sh" --components instructions --uninstall)
expect "$out" "removed 2"

# custom directories, an existing Pi AGENTS.md, and another Pi context file
new_home instructions-conflict
export PI_CODING_AGENT_DIR="$HOME/custom-pi" CLAUDE_CONFIG_DIR="$HOME/custom-claude"
mkdir -p "$PI_CODING_AGENT_DIR"
echo mine > "$PI_CODING_AGENT_DIR/AGENTS.md"
out=$("$REPO/install.sh" --components instructions)
expect "$out" "installed 1, updated 0, unchanged 0, removed 0, conflicts 1"
[ -L "$CLAUDE_CONFIG_DIR/rules/persistent-knowledge.md" ] || fail "custom CLAUDE_CONFIG_DIR ignored"
[ "$(cat "$PI_CODING_AGENT_DIR/AGENTS.md")" = mine ] || fail "user AGENTS.md overwritten"
"$REPO/install.sh" --components instructions --force >/dev/null
[ -L "$PI_CODING_AGENT_DIR/AGENTS.md" ] || fail "--force did not link AGENTS.md"
[ "$(cat "$PI_CODING_AGENT_DIR"/AGENTS.md.bak.*)" = mine ] || fail "no AGENTS.md backup"
rm "$PI_CODING_AGENT_DIR/AGENTS.md"
echo mine > "$PI_CODING_AGENT_DIR/CLAUDE.md"
out=$("$REPO/install.sh" --components instructions --agents pi --force)
expect "$out" "installed 0, updated 0, unchanged 0, removed 0, conflicts 1"
[ ! -e "$PI_CODING_AGENT_DIR/AGENTS.md" ] || fail "AGENTS.md added next to the user's CLAUDE.md"
unset PI_CODING_AGENT_DIR CLAUDE_CONFIG_DIR

# the default run installs skills and instructions
new_home default
out=$("$REPO/install.sh" --agents claude)
expect "$out" "installed $((n_skills + 1)), updated 0"

new_home pi-excluded
"$REPO/install.sh" --agents claude >/dev/null
[ ! -e "$HOME/.pi" ] || fail "--agents claude touched pi"

echo "OK: install.sh smoke test ($n_skills skills, $n_pkgs Pi packages)"
