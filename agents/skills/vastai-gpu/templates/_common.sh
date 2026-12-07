#!/bin/bash
# Shared helpers for the vast.ai scripts (run LOCALLY). Source this, don't run it.
#   - loads .env from the repo root (if present); the vastai CLI reads VAST_API_KEY from the env
#   - vast: the CLI (vastai on PATH, or VASTAI, e.g. "uvx vastai@<version>")
#   - vast_field <id> <expr>: one field of an instance's JSON
#   - vast_id: the instance id (VAST_INSTANCE_ID > cache > the single instance labelled VAST_LABEL)
#   - vast_ssh_target: sets VAST_HOST, VAST_PORT and SSH_OPTS for that instance
#
# Security model (README.md): nothing from .env goes to the box unless listed in VAST_BOX_ENV_KEYS.
# VAST_API_KEY should be a restricted key (perms.json) and stays on this machine.

_VAST_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

if [[ -f "$_VAST_REPO_ROOT/.env" ]]; then
    set -a
    # shellcheck source=/dev/null
    source "$_VAST_REPO_ROOT/.env"
    set +a
fi

VAST_LABEL="${VAST_LABEL:-<project-name>}"
VAST_REMOTE_DIR="${VAST_REMOTE_DIR:-<project-name>}"
VAST_RESULTS_DIR="${VAST_RESULTS_DIR:-<results-dir>}"
# shellcheck disable=SC2034  # used by the scripts that source this file
VAST_USER=root
_VAST_ID_CACHE="/tmp/vast_instance_id_${VAST_LABEL}"

if [[ -z "${VASTAI:-}" ]]; then
    if command -v vastai &>/dev/null; then
        VASTAI=vastai
    elif command -v uvx &>/dev/null; then
        VASTAI="uvx vastai"
    else
        echo "ERROR: vastai CLI not found (uv tool install vastai, or set VASTAI)" >&2
        exit 1
    fi
fi
# shellcheck disable=SC2206
VASTAI=($VASTAI)

if [[ -z "${VAST_API_KEY:-}" ]]; then
    echo "ERROR: VAST_API_KEY not set in .env (use a restricted key: scripts/vast/README.md)" >&2
    exit 1
fi
export VAST_API_KEY

# Pass the key explicitly: otherwise the CLI may prefer a (full-access) key stored in
# ~/.config/vastai/vast_api_key over the restricted one from .env.
vast() { "${VASTAI[@]}" "$@" --api-key "$VAST_API_KEY"; }

# JSON field of an instance: vast_field <id> <python expression over `i`>
vast_field() {
    vast show instance "$1" --raw | python3 -c "
import sys, json
i = json.load(sys.stdin)
i = i.get('instances', i) if isinstance(i, dict) else i
v = $2
print('' if v is None else v)"
}

# All instances as JSON rows (the CLI returns a list, some versions wrap it in a dict)
vast_rows_py='
import sys, json
rows = json.load(sys.stdin)
rows = rows.get("instances", rows) if isinstance(rows, dict) else rows
'

# The cached id is used only while that instance still exists (it may have destroyed itself).
vast_id() {
    if [[ -n "${VAST_INSTANCE_ID:-}" ]]; then
        echo "$VAST_INSTANCE_ID"
        return
    fi
    local cached="" ids
    [[ -f "$_VAST_ID_CACHE" ]] && cached="$(cat "$_VAST_ID_CACHE")"
    ids=$(vast show instances --raw | python3 -c "$vast_rows_py
cached = '$cached'
if cached and any(str(r['id']) == cached for r in rows):
    print(cached)
else:
    print(' '.join(str(r['id']) for r in rows if r.get('label') == '$VAST_LABEL'))")
    if [[ -z "$ids" || "$ids" == *" "* ]]; then
        rm -f "$_VAST_ID_CACHE"
        echo "ERROR: expected one instance labelled $VAST_LABEL, found: ${ids:-none} (set VAST_INSTANCE_ID)" >&2
        return 1
    fi
    echo "$ids" | tee "$_VAST_ID_CACHE"
}

# Same rule as `vastai ssh-url`: a direct port mapping if there is one, else the proxy host.
vast_ssh_target() {
    local id url
    id="$(vast_id)"
    url=$(vast ssh-url "$id")
    [[ "$url" =~ ^ssh://([^@]+)@([^:]+):([0-9]+)$ ]] || { echo "ERROR: no ssh url for $id: $url" >&2; return 1; }
    # shellcheck disable=SC2034  # read by the caller
    VAST_HOST="${BASH_REMATCH[2]}"
    VAST_PORT="${BASH_REMATCH[3]}"
    # Boxes are ephemeral and host:port pairs get reused, so don't pollute known_hosts.
    # ForwardAgent=no: the host has root and could use a forwarded agent.
    SSH_OPTS=(-p "$VAST_PORT" -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null
              -o LogLevel=ERROR -o ForwardAgent=no -o ServerAliveInterval=30)
    if [[ -n "${VAST_SSH_KEY_FILE:-}" ]]; then
        SSH_OPTS+=(-i "${VAST_SSH_KEY_FILE/#\~/$HOME}" -o IdentitiesOnly=yes)
    fi
}
