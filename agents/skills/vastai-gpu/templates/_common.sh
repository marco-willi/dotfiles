#!/bin/bash
# vastai-gpu skill template v2
# Shared helpers for the vast.ai scripts (run LOCALLY). Source this, don't run it.
#   - loads .env from the repo root (if present); the vastai CLI reads VAST_API_KEY from the env
#   - vast: the CLI (vastai on PATH, or VASTAI, e.g. "uvx vastai@<version>")
#   - vast_field <id> <expr>: one field of an instance's JSON
#   - vast_id: the instance id (VAST_INSTANCE_ID > id cache > the single instance labelled VAST_LABEL)
#   - vast_ssh_target: sets VAST_HOST, VAST_PORT and SSH_OPTS for that instance
#   - vast_guard_existing: refuse to rent while other instances bill (FORCE=1 / a terminal prompt)
#   - vast_step <name> <secs> <cmd...>: run a command under a deadline (prepare.sh)
#   - vast_record <id> <step> [detail]: host record (hosts.py); call before the destroy
#   - vast_destroy_failed <id> <step> [detail]: record, hook, destroy a box that failed setup
#   - vast_event <event> <id> [info]: the optional project hook VAST_ON_EVENT
#
# Security model (README.md): nothing from .env goes to the box unless listed in VAST_BOX_ENV_KEYS.
# VAST_API_KEY should be a restricted key (perms.json) and stays on this machine.

_VAST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_VAST_REPO_ROOT="$(cd "$_VAST_DIR/../.." && pwd)"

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
# One cache per label by default. Two sessions with a box each: give each its own VAST_ID_CACHE
# (or VAST_INSTANCE_ID), see README "Two boxes at once".
_VAST_ID_CACHE="${VAST_ID_CACHE:-/tmp/vast_instance_id_${VAST_LABEL}}"
# Host record, shared by all projects on this machine (hosts.py)
export VAST_HOSTS_FILE="${VAST_HOSTS_FILE:-$HOME/.local/state/vast/hosts.jsonl}"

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
# A separate array: VASTAI stays a plain (exportable) string for scripts that call other scripts.
# shellcheck disable=SC2206
_VASTAI_CMD=($VASTAI)

if [[ -z "${VAST_API_KEY:-}" ]]; then
    echo "ERROR: VAST_API_KEY not set in .env (use a restricted key: scripts/vast/README.md)" >&2
    exit 1
fi
export VAST_API_KEY

# Pass the key explicitly: otherwise the CLI may prefer a (full-access) key stored in
# ~/.config/vastai/vast_api_key over the restricted one from .env.
vast() { "${_VASTAI_CMD[@]}" "$@" --api-key "$VAST_API_KEY"; }

# JSON field of an instance: vast_field <id> <python expression over `i`>
vast_field() {
    vast show instance "$1" --raw | python3 -c "
import sys, json, time
i = json.load(sys.stdin)
i = i.get('instances', i) if isinstance(i, dict) else i
v = $2
print('' if v is None else v)"
}

# Cost of an instance so far (USD, uptime x $/h)
vast_cost() {
    vast_field "$1" "round((time.time() - (i.get('start_date') or time.time())) / 3600 * (i.get('dph_total') or 0), 2)"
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
    id="$(vast_id)" || return 1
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

# Before renting: other instances on the account bill. Without a terminal, FORCE=1 is required
# (e.g. a deliberate second box, README "Two boxes at once").
vast_guard_existing() {
    local existing confirm
    existing=$(vast show instances --raw | python3 -c "$vast_rows_py
for r in rows:
    print(r['id'], r.get('label'), r.get('actual_status'), r.get('gpu_name'), r.get('dph_total'))")
    [[ -z "$existing" ]] && return 0
    echo "Existing instances (billing):"
    echo "$existing"
    [[ "${FORCE:-}" == "1" ]] && return 0
    if [[ -t 0 ]]; then
        read -rp "Create another one? (y/N): " confirm
        [[ "$confirm" =~ ^[Yy]$ ]]
        return
    fi
    echo "ERROR: instances exist and there is no terminal to confirm at (FORCE=1 to override)" >&2
    return 1
}

# Optional project hook: VAST_ON_EVENT="<command>" is called from the repo root as
#   <command> launched|failed|prepared|finished|destroyed <instance-id> [<step, offer or exit code>]
# A failing hook only warns. Use it for journals or notifications; keep the templates unedited.
vast_event() {
    [[ -n "${VAST_ON_EVENT:-}" ]] || return 0
    (cd "$_VAST_REPO_ROOT" && bash -c "$VAST_ON_EVENT"' "$@"' vast_event "$@") ||
        echo "WARNING: VAST_ON_EVENT hook failed: $*" >&2
    return 0
}

# Append a failure (or "ok") for the instance's machine and host to the host record. Call it
# while the instance still exists: the machine and host ids come from the API.
vast_record() {
    local json
    json=$(vast show instance "$1" --raw 2>/dev/null) || {
        echo "WARNING: host record: cannot read instance $1" >&2
        return 0
    }
    printf '%s' "$json" | python3 "$_VAST_DIR/hosts.py" record --instance "$1" --step "$2" --detail "${3:-}" >&2 ||
        echo "WARNING: host record not written" >&2
    return 0
}

# A box failed before the job (setup, a prepare step, a check): nothing of ours is on it. Record
# the failure (unless it was ours: step "price" or "ours"), call the hook, destroy, report the cost.
# VAST_KEEP_FAILED=1 keeps the box for debugging (it keeps billing). VAST_SPENT_FILE, if set,
# collects the cost of each failed box (prepare.sh's budget).
vast_destroy_failed() {
    local id="$1" step="$2" detail="${3:-}" cost
    cost=$(vast_cost "$id" 2>/dev/null) || cost="?"
    case "$step" in
        price | ours) ;;
        *) vast_record "$id" "$step" "$detail" ;;
    esac
    vast_event failed "$id" "$step"
    [[ -n "${VAST_SPENT_FILE:-}" && "$cost" != "?" ]] && echo "$cost" >>"$VAST_SPENT_FILE"
    if [[ "${VAST_KEEP_FAILED:-}" == "1" ]]; then
        echo "FAILED at '$step' ($detail); VAST_KEEP_FAILED=1, so instance $id is kept - it is billing." >&2
        echo "Destroy it: ./scripts/vast/terminate_instance.sh $id" >&2
        return 0
    fi
    echo "FAILED at '$step' ($detail): destroying instance $id (cost so far ~\$$cost) ..." >&2
    if vast destroy instance "$id" -y >/dev/null; then
        [[ "$(cat "$_VAST_ID_CACHE" 2>/dev/null)" == "$id" ]] && rm -f "$_VAST_ID_CACHE"
        vast_event destroyed "$id" "$step"
        echo "Destroyed $id." >&2
    else
        echo "ERROR: destroy failed - instance $id NOT destroyed, still billing. Run ./scripts/vast/terminate_instance.sh $id now" >&2
        return 1
    fi
}

# vast_step <name> <secs> <cmd...>: run an executable (not a shell function) under a deadline and
# print how long it took. Sets VAST_STEP (and VAST_STEP_DETAIL on failure) for the caller.
vast_step() {
    local name="$1" secs="$2" t0 rc=0
    shift 2
    # shellcheck disable=SC2034  # read by the caller (prepare.sh)
    VAST_STEP="$name"
    VAST_STEP_DETAIL=""
    t0=$(date +%s)
    echo "== [$name] (limit ${secs} s)"
    timeout --kill-after=10 "$secs" "$@" || rc=$?
    if ((rc == 124 || rc == 137)); then
        VAST_STEP_DETAIL="over the ${secs} s limit"
    elif ((rc != 0)); then
        VAST_STEP_DETAIL="exit code $rc"
    fi
    echo "== [$name] $( ((rc == 0)) && echo ok || echo "FAILED: $VAST_STEP_DETAIL") after $(($(date +%s) - t0)) s"
    return "$rc"
}
