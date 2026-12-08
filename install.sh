#!/bin/bash
# Provision this environment from the repo. Each component installs independently:
#   skills      links agents/skills into the user's coding agents
#   instructions  links the persistent-knowledge policy as global instructions of those agents
#   pi-config   installs the Pi packages declared in agents/config/pi/settings.json and links
#               Pi's APPEND_SYSTEM.md
#
# Run with no arguments by devcontainer post-create scripts and by VS Code's `dotfiles.repository`
# setting, so the default must stay non-interactive, need no privileges and exit 0 on conflicts.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: install.sh [options]

  --components LIST
                  comma-separated components to install: skills, instructions, pi-config
                  (default: $DOTFILES_COMPONENTS, else all three; by default
                  pi-config is skipped when pi is not installed)
  --agents LIST   comma-separated agents to configure: claude, pi
                  (default: $DOTFILES_AGENTS, else claude,pi)
  --dry-run       report what would change, change nothing
  --force         replace conflicting entries, keeping each as <name>.bak.<timestamp>
                  (conflicting Pi packages are replaced, settings.json is backed up)
  --strict        exit 1 if there are conflicts
  --uninstall     remove the links that point into this repo (Pi packages are kept)
  -h, --help      show this help

Directories: ~/.claude/skills (or $CLAUDE_CONFIG_DIR/skills),
~/.pi/agent/skills (or $PI_CODING_AGENT_DIR/skills). Instructions: rules/persistent-knowledge.md
in the Claude directory, AGENTS.md in the Pi directory. Pi settings: ~/.pi/agent/settings.json
(or $PI_CODING_AGENT_DIR/settings.json).
EOF
}

COMPONENTS="${DOTFILES_COMPONENTS:-skills,instructions,pi-config}"
# Whether the components were asked for: only then is a missing prerequisite an error.
EXPLICIT="${DOTFILES_COMPONENTS:+1}"
AGENTS="${DOTFILES_AGENTS:-claude,pi}"
DRY_RUN=0 FORCE=0 STRICT=0 UNINSTALL=0
while [ $# -gt 0 ]; do
    case "$1" in
        --components) [ $# -ge 2 ] || { echo "--components needs a value" >&2; exit 2; }; COMPONENTS="$2"; EXPLICIT=1; shift ;;
        --components=*) COMPONENTS="${1#*=}"; EXPLICIT=1 ;;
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
PI_SRC="$DOTFILES_DIR/agents/config/pi"
PI_DIR="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"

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

installed=0 updated=0 unchanged=0 removed=0 conflicts=0 failures=0

run() { [ "$DRY_RUN" = 1 ] || "$@"; }
report() { printf '  %-10s %s\n' "$1" "$2"; }

# Does this symlink target belong to this repo? (also matches the old .claude/skills layout)
ours() {
    local root
    for root in "$DOTFILES_DIR" "$DOTFILES_REAL"; do
        case "$1" in
            "$root"/agents/skills/* | "$root"/agents/config/pi/* | "$root"/.claude/skills | "$root"/.claude/skills/*) return 0 ;;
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

# Link a skill directory or a config file, never replacing something of the user's without --force.
link_entry() {
    local src="$1" dest="$2" backup_dir="${3:-}" current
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
        # By default one level up, so the agent doesn't load the old copy.
        local backup
        [ -n "$backup_dir" ] || backup_dir="$(dirname "$(dirname "$dest")")"
        backup="$backup_dir/$(basename "$dest").bak.$(date +%Y%m%d%H%M%S)"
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
        pi) dir="$PI_DIR/skills" ;;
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
        link_entry "$skill" "$dir/$(basename "$skill")"
    done
}

# One policy file for all agents. Claude Code loads every file in rules/, so CLAUDE.md is untouched.
# Pi has a single global context file, so an existing one of the user's is a conflict.
install_instructions() {
    local src="$SKILLS_SRC/memory/references/policy.md" agent dest other
    for agent in "${agent_list[@]}"; do
        case "$agent" in
            claude) dest="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/rules/persistent-knowledge.md" ;;
            pi) dest="$PI_DIR/AGENTS.md" ;;
        esac
        echo "instructions ($agent): $dest"

        if [ "$UNINSTALL" = 1 ]; then
            if [ -L "$dest" ] && ours "$(readlink "$dest")"; then
                run rm "$dest"
                report removed "$dest"
                removed=$((removed + 1))
            fi
            continue
        fi
        # Pi also reads these names; adding AGENTS.md next to one could hide it, even with --force.
        if [ "$agent" = pi ] && ! { [ -L "$dest" ] && ours "$(readlink "$dest")"; }; then
            for other in AGENTS.override.md CLAUDE.md CLAUDE.MD AGENTS.MD; do
                [ -e "$PI_DIR/$other" ] || continue
                # On a case-insensitive filesystem AGENTS.MD is AGENTS.md, handled below.
                [ "$PI_DIR/$other" -ef "$dest" ] && continue
                report conflict "$PI_DIR/$other (your instructions; add $src to it yourself)"
                conflicts=$((conflicts + 1))
                continue 2
            done
        fi
        run mkdir -p "$(dirname "$dest")"
        # Pi's backup stays in its directory, as for APPEND_SYSTEM.md.
        if [ "$agent" = pi ]; then
            link_entry "$src" "$dest" "$PI_DIR"
        else
            link_entry "$src" "$dest"
        fi
    done
}

# A prerequisite of pi-config is missing: an error if the component was asked for, else a skip.
pi_unavailable() {
    if [ -n "$EXPLICIT" ]; then
        report failed "$1"
        failures=$((failures + 1))
    else
        report skipped "$1"
    fi
}

install_pi_config() {
    local planner="$DOTFILES_DIR/scripts/pi-packages.mjs" managed="$PI_SRC/settings.json"
    local extension="$PI_DIR/extensions/pi-lens-no-autoinstall.ts"
    local prompt="$PI_DIR/APPEND_SYSTEM.md" link
    local plan action spec detail version major minor backed_up=0
    local done_specs=()

    case ",$AGENTS," in
        *,pi,*) ;;
        *) return 0 ;;
    esac
    echo "pi-config: $PI_DIR"

    if [ "$UNINSTALL" = 1 ]; then
        for link in "$extension" "$prompt"; do
            if [ -L "$link" ] && ours "$(readlink "$link")"; then
                run rm "$link"
                report removed "$link"
                removed=$((removed + 1))
            fi
        done
        report kept "Pi packages (see \`pi list\`; remove one with \`pi remove <source>\`)"
        return
    fi

    command -v pi >/dev/null 2>&1 || { pi_unavailable "pi is not on PATH"; return; }
    command -v node >/dev/null 2>&1 || { pi_unavailable "node is not on PATH"; return; }
    version="$(pi --version 2>/dev/null </dev/null)" || version=""
    IFS=. read -r major minor _ <<<"$version"
    if ! [[ "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ ]] || { [ "$major" -lt 2 ] && { [ "$major" -lt 1 ] || [ "$minor" -lt 2 ]; }; }; then
        pi_unavailable "pi 1.2.0 or newer is needed, found '${version:-unknown}'"
        return
    fi
    if ! plan="$(node "$planner" plan "$managed" "$PI_DIR")"; then
        report failed "could not read the Pi settings"
        failures=$((failures + 1))
        return
    fi

    # Before the packages, so pi-lens never runs without it.
    run mkdir -p "$PI_DIR/extensions"
    link_entry "$PI_SRC/pi-lens-no-autoinstall.ts" "$extension"
    link_entry "$PI_SRC/APPEND_SYSTEM.md" "$prompt" "$PI_DIR"

    while IFS=$'\t' read -r action spec detail; do
        spec="${spec%$'\r'}" detail="${detail%$'\r'}"
        case "$action" in
            ok)
                unchanged=$((unchanged + 1))
                done_specs+=("$spec")
                continue
                ;;
            dropped)
                report unmanaged "$spec (no longer in dotfiles; kept, remove with \`pi remove $spec\`)"
                continue
                ;;
            conflict)
                if [ "$FORCE" != 1 ]; then
                    report conflict "$spec (local settings have $detail; left alone)"
                    conflicts=$((conflicts + 1))
                    continue
                fi
                if [ "$backed_up" = 0 ]; then
                    local backup
                    backup="$PI_DIR/settings.json.bak.$(date +%Y%m%d%H%M%S)"
                    run cp -p "$PI_DIR/settings.json" "$backup"
                    report backup "$backup"
                    backed_up=1
                fi
                # `pi install` replaces another version of the same npm package, but a different
                # package or source has to be removed first.
                case "$detail" in
                    "${spec%@*}" | "${spec%@*}"@*) ;;
                    *)
                        if ! run pi remove "$detail" </dev/null; then
                            report failed "pi remove $detail"
                            failures=$((failures + 1))
                            continue
                        fi
                        report removed "$detail"
                        removed=$((removed + 1))
                        ;;
                esac
                action=update
                ;;
        esac
        [ -n "$action" ] || continue
        if ! run pi install "$spec" </dev/null; then
            report failed "pi install $spec (output above; re-run when fixed)"
            failures=$((failures + 1))
            continue
        fi
        done_specs+=("$spec")
        if [ "$action" = update ]; then
            report updated "$spec"
            updated=$((updated + 1))
        else
            report installed "$spec"
            installed=$((installed + 1))
        fi
    done <<<"$plan"

    run node "$planner" record "$managed" "$PI_DIR" ${done_specs[@]+"${done_specs[@]}"}
}

# A new component is a function install_<name> (dashes as underscores) plus its name in the check below.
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
        skills | instructions | pi-config) ;;
        *) echo "unknown component: '$component' (available: skills, instructions, pi-config)" >&2; exit 2 ;;
    esac
done
for agent in "${agent_list[@]}"; do
    case "$agent" in
        claude | pi) ;;
        *) echo "unknown agent: '$agent' (supported: claude, pi)" >&2; exit 2 ;;
    esac
done
for component in "${component_list[@]}"; do
    "install_${component//-/_}"
done

summary="installed $installed, updated $updated, unchanged $unchanged, removed $removed, conflicts $conflicts"
[ "$failures" -gt 0 ] && summary="$summary, failed $failures"
[ "$DRY_RUN" = 1 ] && summary="$summary (dry run, nothing changed)"
echo "$summary"
if [ "$conflicts" -gt 0 ]; then
    echo "Conflicting items were kept. Re-run with --force to replace them (a backup is kept)."
    [ "$STRICT" = 1 ] && exit 1
fi
[ "$failures" -eq 0 ] || exit 1
exit 0
