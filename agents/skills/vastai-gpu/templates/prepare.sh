#!/bin/bash
# vastai-gpu skill template v2
# Rent (optionally) and prepare a vast.ai box, every step under a deadline (LOCAL, PAID)
#
# Usage:
#   ./scripts/vast/prepare.sh <offer> [<offer>...] [--max-tries N] [--max-usd X]
#       rent the offers in order (setup_instance.sh) until one passes every step
#   ./scripts/vast/prepare.sh
#       prepare the box that is already rented (vast_id)
#
# Steps, cheapest first (limit in seconds, override in .env). A box that fails or overruns a step
# goes into the host record (hosts.py) and is destroyed: nothing of ours is on it yet, and a host
# that is slow at one step tends to be slow at the next. VAST_KEEP_FAILED=1 keeps it (billing).
#   link      push VAST_LINK_MB (64) MB of random bytes to the box             VAST_LINK_SECS=30
#   hf        ranged 256 MB download of VAST_HF_PROBE_MODEL's first .safetensors file at
#             >= VAST_HF_MIN_MBPS (10) MB/s; VAST_SKIP_HF_CHECK=1 skips it     VAST_HF_SECS=60
#   sync      sync_up.sh: code + box-data.txt (+ VAST_BOX_ENV_KEYS)           VAST_SYNC_SECS=900
#   env       remote.sh setup --no-gpu-check                                  VAST_ENV_SECS=1800
#   burn      remote.sh burn (skipped if setup_instance.sh already passed it)  VAST_BURN_SECS=300
#   prefetch  VAST_PREFETCH_CMD on the box, if set (e.g. a model download)    VAST_PREFETCH_SECS=1200
# setup_instance.sh has its own steps before these (start, ssh, power, burn, tools).
# Compiled dependencies (flash-attn, causal-conv1d) can take ~20 min to build: raise VAST_ENV_SECS
# or use prebuilt wheels. An env overrun is recorded as `env`, which never blocks a host.
#
# Retry budget (with offers): after a failed box the next offer is rented without asking, until a
# box is ready, --max-tries boxes were rented (default: one per offer), or the failed boxes cost
# --max-usd in total. Each failed box is reported with its cost. Exit 0: the box is ready (its id is
# in the id cache); exit 1: none ready, ask the user before renting more.

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

OFFERS=()
MAX_TRIES=""
MAX_USD=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --max-tries) MAX_TRIES="${2:?--max-tries needs a value}"; shift 2 ;;
        --max-usd) MAX_USD="${2:?--max-usd needs a value}"; shift 2 ;;
        -h | --help) sed -n '3,30p' "$0"; exit 0 ;;
        -*) echo "ERROR: unknown option $1" >&2; exit 2 ;;
        *) OFFERS+=("$1"); shift ;;
    esac
done
command -v timeout >/dev/null || { echo "ERROR: needs timeout (coreutils)" >&2; exit 1; }

# remote.sh setup/burn: leave destroying to this script, which knows the step.
export _VAST_OUTER_HANDLES_FAILURE=1

# Runs ON the box with sh (bare CUDA images have no python): $1 model, $2 MB/s floor, $3 seconds.
# On a timeout curl still prints the speed it reached, so a slow link fails on speed.
# shellcheck disable=SC2016
HF_PROBE='m=$1; min=$2; secs=$3
f=$(curl -s -m 15 "https://huggingface.co/api/models/$m" | grep -o "\"rfilename\":\"[^\"]*\.safetensors\"" | head -1 | cut -d\" -f4)
[ -n "$f" ] || { echo "hf: no .safetensors file listed for $m (Hugging Face unreachable?)"; exit 1; }
out=$(curl -sL -m "$secs" -r 0-268435455 -o /dev/null -w "%{http_code} %{size_download} %{speed_download}" "https://huggingface.co/$m/resolve/main/$f")
set -- $out
awk -v c="$1" -v n="$2" -v s="$3" -v min="$min" "BEGIN { printf \"hf: HTTP %s, %.0f MB at %.1f MB/s (floor %s)\n\", c, n / 1e6, s / 1e6, min; exit !((c == 200 || c == 206) && s / 1e6 >= min) }"'

# The steps on the instance vast_id points to. Returns non-zero at the first failed step, with
# VAST_STEP / VAST_STEP_DETAIL set (vast_step).
prepare_steps() {
    VAST_STEP=ssh
    vast_ssh_target || return 1
    local remote="$VAST_USER@$VAST_HOST" hf_secs="${VAST_HF_SECS:-60}"

    # shellcheck disable=SC2016
    vast_step link "${VAST_LINK_SECS:-30}" bash -c 'head -c "$1"M /dev/urandom | ssh "${@:2}" "cat >/dev/null"' \
        _ "${VAST_LINK_MB:-64}" "${SSH_OPTS[@]}" "$remote" || return 1

    if [[ "${VAST_SKIP_HF_CHECK:-}" == "1" ]]; then
        echo "== [hf] skipped (VAST_SKIP_HF_CHECK=1)"
    else
        vast_step hf "$hf_secs" ssh "${SSH_OPTS[@]}" "$remote" \
            "sh -s -- $(printf '%q' "${VAST_HF_PROBE_MODEL:-openai-community/gpt2}") ${VAST_HF_MIN_MBPS:-10} $((hf_secs - 20))" \
            <<<"$HF_PROBE" || return 1
    fi

    vast_step sync "${VAST_SYNC_SECS:-900}" "$_VAST_DIR/sync_up.sh" || return 1
    vast_step env "${VAST_ENV_SECS:-1800}" "$_VAST_DIR/remote.sh" setup --no-gpu-check || return 1
    vast_step burn "${VAST_BURN_SECS:-300}" "$_VAST_DIR/remote.sh" burn || return 1
    if [[ -n "${VAST_PREFETCH_CMD:-}" ]]; then
        vast_step prefetch "${VAST_PREFETCH_SECS:-1200}" "$_VAST_DIR/remote.sh" exec bash -c "$VAST_PREFETCH_CMD" || return 1
    fi
}

CUR_ID=""
# shellcheck disable=SC2329  # run by the EXIT trap
on_exit() {
    [[ -n "$CUR_ID" ]] && vast_destroy_failed "$CUR_ID" "${VAST_STEP:-prepare}" "interrupted"
    [[ -n "${SPENT_FILE:-}" ]] && rm -f "$SPENT_FILE"
    return 0
}
trap on_exit EXIT
trap 'exit 130' INT TERM HUP

# Prepare one rented box; destroy it if a step fails.
try_box() {
    CUR_ID="$1"
    export VAST_INSTANCE_ID="$1"
    local t0
    t0=$(date +%s)
    if prepare_steps; then
        CUR_ID=""
        vast_record "$1" ok "prepared in $(($(date +%s) - t0)) s"
        vast_event prepared "$1"
        echo ""
        echo "Box $1 is prepared (\$$(vast_field "$1" "round(i.get('dph_total') or 0, 3)")/h)."
        echo "Next: ./scripts/vast/remote.sh job --max-hours <H> <command...>, then collect.sh --max-hours <H> in the background"
        return 0
    fi
    CUR_ID=""
    vast_destroy_failed "$1" "$VAST_STEP" "${VAST_STEP_DETAIL:-}" || true
    return 1
}

spent() { awk '{ s += $1 } END { printf "%.2f", s }' "$SPENT_FILE"; }

if [[ ${#OFFERS[@]} -eq 0 ]]; then
    try_box "$(vast_id)"
    exit
fi

vast_guard_existing || exit 1
export FORCE=1   # checked once above; the boxes this script destroyed may still be listed for a while
SPENT_FILE=$(mktemp)
export VAST_SPENT_FILE="$SPENT_FILE"
MAX_TRIES="${MAX_TRIES:-${#OFFERS[@]}}"
TRIES=0
for OFFER in "${OFFERS[@]}"; do
    ((TRIES < MAX_TRIES)) || break
    if [[ -n "$MAX_USD" ]] && awk -v s="$(spent)" -v m="$MAX_USD" 'BEGIN { exit !(s >= m) }'; then
        echo "Budget: failed boxes cost \$$(spent) >= --max-usd $MAX_USD; stopping."
        break
    fi
    TRIES=$((TRIES + 1))
    echo ""
    echo "=== Try $TRIES/$MAX_TRIES: offer $OFFER (failed boxes so far: \$$(spent))"
    unset VAST_INSTANCE_ID
    rm -f "$_VAST_ID_CACHE"
    if ! "$_VAST_DIR/setup_instance.sh" "$OFFER"; then
        echo "Offer $OFFER failed in setup_instance.sh."
        continue
    fi
    if try_box "$(cat "$_VAST_ID_CACHE")"; then
        echo "($TRIES tries; failed boxes cost \$$(spent))"
        exit 0
    fi
done
echo ""
echo "No box ready after $TRIES tries; failed boxes cost ~\$$(spent). Ask the user before renting more."
exit 1
