#!/bin/bash
# Provision this environment from the repo. Each component installs independently; today there is
# one, `skills`, which links agents/skills into the user's coding agents.
#
# Run with no arguments by devcontainer post-create scripts and by VS Code's `dotfiles.repository`
# setting, so the default must stay non-interactive, need no privileges and exit 0 on conflicts.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: install.sh [options]

  --components LIST
                  comma-separated components to install: skills
                  (default: $DOTFILES_COMPONENTS, else skills)
  --agents LIST   comma-separated agents to configure: claude, pi
                  (default: $DOTFILES_AGENTS, else claude,pi)
  --dry-run       report what would change, change nothing
  --force         replace conflicting entries, keeping each as <name>.bak.<timestamp>
                  next to the skills directory
  --strict        exit 1 if there are conflicts
  --uninstall     remove the links that point into this repo
  -h, --help      show this help

Directories: ~/.claude/skills (or $CLAUDE_CONFIG_DIR/skills),
~/.pi/agent/skills (or $PI_CODING_AGENT_DIR/skills).
EOF
}

COMPONENTS="${DOTFILES_COMPONENTS:-skills}"
AGENTS="${DOTFILES_AGENTS:-claude,pi}"
DRY_RUN=0 FORCE=0 STRICT=0 UNINSTALL=0
while [ $# -gt 0 ]; do
    case "$1" in
        --components) [ $# -ge 2 ] || { echo "--components needs a value" >&2; exit 2; }; COMPONENTS="$2"; shift ;;
        --components=*) COMPONENTS="${1#*=}" ;;
        --agents) [ $# -ge 2 ] || { echo "--agents needs a value" >&2; exit 2; }; AGENTS="$2"; shift ;;
        --agents=*) AGENTS="${1#*=}" ;;
        --dry-run) DRY_RUN=1 ;;
        --force) FORCE=1 ;;
        --strict) STRICT=1 ;;
        --uninstall) UNINSTALL=1 ;;
        -h | --help) usage; exit 0 ;;
        *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

# Path of this repo, independent of the cwd and of a symlinked install.sh.
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
    link="$(readlink "$SOURCE")"
    case "$link" in
        /*) SOURCE="$link" ;;
        *) SOURCE="$(dirname "$SOURCE")/$link" ;;
    esac
done
DOTFILES_DIR="$(cd "$(dirname "$SOURCE")" && pwd)"
DOTFILES_REAL="$(cd "$(dirname "$SOURCE")" && pwd -P)"
SKILLS_SRC="$DOTFILES_DIR/agents/skills"

# Git Bash on Windows silently copies instead of linking unless native symlinks are available.
case "$(uname -s)" in
    MINGW* | MSYS*)
        export MSYS=winsymlinks:nativestrict
        probe="$(mktemp -d)"
        if ! ln -s "$probe" "$probe/link" 2>/dev/null; then
            rmdir "$probe"
            echo "Cannot create symlinks. Enable Windows Developer Mode, or run this in WSL or a devcontainer." >&2
            exit 1
        fi
        rm "$probe/link" && rmdir "$probe"
        ;;
esac

installed=0 updated=0 unchanged=0 removed=0 conflicts=0

run() { [ "$DRY_RUN" = 1 ] || "$@"; }
report() { printf '  %-10s %s\n' "$1" "$2"; }

# Does this symlink target belong to this repo? (also matches the old .claude/skills layout)
ours() {
    local root
    for root in "$DOTFILES_DIR" "$DOTFILES_REAL"; do
        case "$1" in
            "$root"/agents/skills/* | "$root"/.claude/skills | "$root"/.claude/skills/*) return 0 ;;
        esac
    done
    return 1
}

# Remove links into this repo: all of them (uninstall) or only dangling ones (renamed/removed skills).
prune() {
    local dir="$1" all="$2" entry
    [ -d "$dir" ] || return 0
    for entry in "$dir"/*; do
        [ -L "$entry" ] || continue
        ours "$(readlink "$entry")" || continue
        # A skill that still exists in the repo is relinked below, not removed.
        if [ "$all" = 0 ] && { [ -e "$entry" ] || [ -d "$SKILLS_SRC/$(basename "$entry")" ]; }; then
            continue
        fi
        run rm "$entry"
        report removed "$entry"
        removed=$((removed + 1))
    done
}

link_skill() {
    local src="$1" dest="$2" current
    if [ -L "$dest" ]; then
        current="$(readlink "$dest")"
        if [ "$current" = "$src" ]; then
            unchanged=$((unchanged + 1))
            return
        fi
        if ours "$current"; then
            run ln -sfn "$src" "$dest"
            report updated "$dest"
            updated=$((updated + 1))
            return
        fi
    fi
    if [ -e "$dest" ] || [ -L "$dest" ]; then
        if [ "$FORCE" != 1 ]; then
            report conflict "$dest (exists and is not managed by this repo; left alone)"
            conflicts=$((conflicts + 1))
            return
        fi
        # Back up outside the skills dir, so the agent doesn't load the old copy as a skill.
        local backup
        backup="$(dirname "$(dirname "$dest")")/$(basename "$dest").bak.$(date +%Y%m%d%H%M%S)"
        run mv "$dest" "$backup"
        report backup "$backup"
    fi
    run ln -s "$src" "$dest"
    report installed "$dest"
    installed=$((installed + 1))
}

install_agent_skills() {
    local agent="$1" dir skill
    case "$agent" in
        claude) dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills" ;;
        pi) dir="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}/skills" ;;
        *) echo "unknown agent: $agent (supported: claude, pi)" >&2; exit 2 ;;
    esac
    echo "$agent: $dir"

    # The skills dir must be a real directory (Claude Code keeps its own files there). Older
    # versions of this script linked the whole directory, or nested a link inside it.
    if [ -L "$dir" ] && ours "$(readlink "$dir")"; then
        run rm "$dir"
        report removed "$dir (old whole-directory link)"
    fi
    if [ -L "$dir/skills" ] && ours "$(readlink "$dir/skills")"; then
        run rm "$dir/skills"
        report removed "$dir/skills (old nested link)"
    fi

    if [ "$UNINSTALL" = 1 ]; then
        prune "$dir" 1
        return
    fi
    run mkdir -p "$dir"
    prune "$dir" 0
    for skill in "$SKILLS_SRC"/*/; do
        [ -f "$skill/SKILL.md" ] || continue
        skill="${skill%/}"
        link_skill "$skill" "$dir/$(basename "$skill")"
    done
}

# A new component is a function install_<name> plus its name in the check below.
install_skills() {
    local agent
    for agent in "${agent_list[@]}"; do
        install_agent_skills "$agent"
    done
}

# Validate every name before changing anything.
IFS=',' read -r -a component_list <<<"$COMPONENTS"
IFS=',' read -r -a agent_list <<<"$AGENTS"
for component in "${component_list[@]}"; do
    case "$component" in
        skills) ;;
        *) echo "unknown component: '$component' (available: skills)" >&2; exit 2 ;;
    esac
done
for agent in "${agent_list[@]}"; do
    case "$agent" in
        claude | pi) ;;
        *) echo "unknown agent: '$agent' (supported: claude, pi)" >&2; exit 2 ;;
    esac
done
for component in "${component_list[@]}"; do
    "install_$component"
done

summary="installed $installed, updated $updated, unchanged $unchanged, removed $removed, conflicts $conflicts"
[ "$DRY_RUN" = 1 ] && summary="$summary (dry run, nothing changed)"
echo "$summary"
if [ "$conflicts" -gt 0 ]; then
    echo "Conflicting items were kept. Re-run with --force to replace them (a backup is kept)."
    [ "$STRICT" = 1 ] && exit 1
fi
exit 0
