#!/bin/bash
# vastai-gpu skill template v2
# Push the project code (and optionally input data) to the vast.ai box (LOCAL). Never sends .env.
#
# Usage: ./scripts/vast/sync_up.sh
#
# Code:    exactly the files git sees (tracked + untracked, minus everything git ignores:
#          .gitignore, .git/info/exclude, the global excludes file), minus likely secret files
#          (VAST_SYNC_EXCLUDE, default below; the skipped files are listed). Outside a git repo it
#          falls back to rsync's .gitignore filter. Submodule contents are not sent.
# Data:    paths listed in scripts/vast/box-data.txt (if it exists), so the box needs no credentials
#          to fetch its inputs. Not filtered: you listed them on purpose.
#          Multi-GB files: a local rsync can fail with "Cannot allocate memory"; check local memory,
#          or push them first with their own time limit (prepare.sh's sync step allows VAST_SYNC_SECS).
# Secrets: only the keys named in VAST_BOX_ENV_KEYS (comma-separated, default none) are written to
#          ~/<remote-dir>/.env.box. The host can read them: use scoped, short-lived tokens.

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

# Basename globs that are never sent with the code (space-separated)
EXCLUDE="${VAST_SYNC_EXCLUDE:-.env* .envrc *.pem *.key *.p12 *.pfx id_rsa* id_ecdsa* id_ed25519* .netrc .git-credentials .pypirc kaggle.json *credentials*.json *service-account*.json}"

vast_ssh_target
SSH_CMD="ssh ${SSH_OPTS[*]}"
REMOTE="$VAST_USER@$VAST_HOST"
DEST="$REMOTE:~/$VAST_REMOTE_DIR/"

cd "$_VAST_REPO_ROOT"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Syncing code to $DEST ..."
if git rev-parse --is-inside-work-tree &>/dev/null; then
    git ls-files -z --cached --others --exclude-standard | VAST_SYNC_EXCLUDE="$EXCLUDE" python3 -c "
import fnmatch, os, sys
pats = os.environ['VAST_SYNC_EXCLUDE'].split()
keep, skipped = [], []
for p in sys.stdin.buffer.read().decode().split('\0'):
    if not p or not os.path.lexists(p):   # deleted but still in the index
        continue
    name = os.path.basename(p)
    (skipped if any(fnmatch.fnmatch(name, pat) for pat in pats) else keep).append(p)
if skipped:
    print('Not sent (VAST_SYNC_EXCLUDE): ' + ', '.join(skipped), file=sys.stderr)
sys.stdout.write(''.join(p + '\0' for p in keep))
" >"$TMP_DIR/files"
    rsync -az --info=progress2 -e "$SSH_CMD" --from0 --files-from="$TMP_DIR/files" ./ "$DEST"
else
    echo "WARNING: not a git repo - falling back to rsync's .gitignore filter"
    FILTERS=()
    for pat in $EXCLUDE; do FILTERS+=(--exclude "$pat"); done
    rsync -az --info=progress2 -e "$SSH_CMD" \
        --filter=':- .gitignore' --exclude '.git/' "${FILTERS[@]}" \
        ./ "$DEST"
fi

DATA_LIST="scripts/vast/box-data.txt"
if [[ -f "$DATA_LIST" ]]; then
    echo "Syncing data ($DATA_LIST) ..."
    rsync -az -r --info=progress2 -e "$SSH_CMD" \
        --files-from=<(grep -Ev '^[[:space:]]*(#|$)' "$DATA_LIST") ./ "$DEST"
fi

if [[ -n "${VAST_BOX_ENV_KEYS:-}" ]]; then
    IFS=',' read -ra KEYS <<<"$VAST_BOX_ENV_KEYS"
    echo "WARNING: sending ${KEYS[*]} to the box - the host can read them."
    for k in "${KEYS[@]}"; do
        k="${k// /}"
        [[ "$k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { echo "ERROR: bad key name '$k' in VAST_BOX_ENV_KEYS" >&2; exit 1; }
        [[ "$k" == "VAST_API_KEY" ]] && { echo "ERROR: refusing to send VAST_API_KEY" >&2; exit 1; }
        [[ -n "${!k:-}" ]] || { echo "ERROR: $k is not set locally" >&2; exit 1; }
        printf '%s=%q\n' "$k" "${!k}" >>"$TMP_DIR/env.box"
    done
    rsync -az -e "$SSH_CMD" --chmod=600 "$TMP_DIR/env.box" "$REMOTE:~/$VAST_REMOTE_DIR/.env.box"
fi

echo "Done."
