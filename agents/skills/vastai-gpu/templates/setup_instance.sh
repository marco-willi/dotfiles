#!/bin/bash
# vastai-gpu skill template v2
# Rent a vast.ai offer and wait until it is reachable over SSH (LOCAL, PAID)
#
# Usage: ./scripts/vast/setup_instance.sh <offer-id>      # offer ids from list_offers.sh
# Usually called by prepare.sh, which adds the remaining checks, the sync and the env setup.
#
# The container gets no environment variables or secrets from us (no --env, no onstart secrets).
# vast.ai itself injects CONTAINER_ID and a per-instance CONTAINER_API_KEY, which run_capped.sh
# uses to destroy the box. Your SSH public key must be on the account before creating the
# instance (vastai create ssh-key "$(cat ~/.ssh/id_ed25519.pub)").
#
# Steps and deadlines; a failure destroys the box (nothing is on it yet) and, except for `price`,
# goes into the host record (hosts.py):
#   price  VAST_MAX_HOURLY_USD (optional): the rented price is above the ceiling
#   start  not running after VAST_START_SECS (900), or went to exited/offline/stopped
#   ssh    no SSH after VAST_SSH_SECS (300)
#   power  nvidia-smi power.limit < VAST_MIN_POWER_FRAC (0.85) x power.default_limit
#   burn   gpu_check.py load test failed (only if the image has torch; else prepare.sh runs it)
#   tools  apt install rsync/tmux/curl/git not done within VAST_TOOLS_SECS (600)
# VAST_KEEP_FAILED=1 keeps a failed box for debugging (it keeps billing).
# Other instances on the account: asks on a terminal, else needs FORCE=1 (README "Two boxes").

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

OFFER="${1:?usage: $0 <offer-id> (see list_offers.sh)}"
IMAGE="${VAST_IMAGE:-pytorch/pytorch:2.5.1-cuda12.4-cudnn9-devel}"
DISK="${VAST_DISK_GB:-60}"

vast_guard_existing || exit 1

echo "Creating instance from offer $OFFER (image $IMAGE, disk $DISK GB) ..."
# --cancel-unavail: fail instead of leaving a stopped (storage-billing) instance behind.
RESP=$(vast create instance "$OFFER" --image "$IMAGE" --disk "$DISK" --ssh --direct \
    --label "$VAST_LABEL" --cancel-unavail --raw 2>&1) || true
ID=$(echo "$RESP" | python3 -c "import sys, json; print(json.load(sys.stdin).get('new_contract') or '')" 2>/dev/null || true)
[[ -n "$ID" ]] || { echo "ERROR: create failed: $RESP" >&2; exit 1; }
echo "$ID" >"$_VAST_ID_CACHE"
# shellcheck disable=SC2034  # read by vast_id in _common.sh
VAST_INSTANCE_ID="$ID"   # this run's instance, even if others carry the same label
vast_event launched "$ID" "$OFFER"

READY=false
STEP=start
DETAIL=""
on_exit() {
    $READY || vast_destroy_failed "$ID" "$STEP" "$DETAIL" || true
}
trap on_exit EXIT
trap 'DETAIL="interrupted"; exit 130' INT TERM HUP
fail() {
    DETAIL="$1"
    echo "ERROR: $1" >&2
    exit 1
}

if [[ -n "${VAST_MAX_HOURLY_USD:-}" ]]; then
    STEP=price
    DPH=$(vast_field "$ID" "i.get('dph_total')")
    if [[ -z "$DPH" ]] || ! awk -v p="$DPH" -v m="$VAST_MAX_HOURLY_USD" 'BEGIN { exit !(p <= m) }'; then
        fail "price ${DPH:-unknown} USD/h is not within VAST_MAX_HOURLY_USD=$VAST_MAX_HOURLY_USD"
    fi
fi

STEP=start
START_SECS="${VAST_START_SECS:-900}"
echo "Instance $ID created; waiting up to ${START_SECS} s for it to run (image pull can take minutes) ..."
STATUS=unknown
T0=$(date +%s)
while true; do
    STATUS=$(vast_field "$ID" "i.get('actual_status')" 2>/dev/null || echo unknown)
    echo "  status: $STATUS ($(($(date +%s) - T0)) s)"
    case "$STATUS" in
        running) break ;;
        exited | offline | stopped) fail "instance went to '$STATUS' instead of running (host or image problem)" ;;
    esac
    (($(date +%s) - T0 < START_SECS)) || fail "not running after ${START_SECS} s"
    sleep 10
done

STEP=ssh
SSH_SECS="${VAST_SSH_SECS:-300}"
vast_ssh_target
REACHABLE=false
T0=$(date +%s)
while (($(date +%s) - T0 < SSH_SECS)); do
    if ssh "${SSH_OPTS[@]}" -o ConnectTimeout=10 "$VAST_USER@$VAST_HOST" true 2>/dev/null; then
        REACHABLE=true
        break
    fi
    sleep 10
done
$REACHABLE || fail "no SSH after ${SSH_SECS} s (key added after create? wrong key?)"

# Capped/throttled GPUs rent at full price but can train at half speed. Check before installing
# anything (seconds): the power limit now, the load test too if the image already has torch.
STEP=power
echo "Checking GPU power limits ..."
ssh "${SSH_OPTS[@]}" "$VAST_USER@$VAST_HOST" nvidia-smi \
    --query-gpu=index,name,power.limit,power.default_limit,power.max_limit,clocks.max.sm \
    --format=csv,noheader,nounits | python3 -c "
import sys
frac, bad, seen = float('${VAST_MIN_POWER_FRAC:-0.85}'), False, False
for line in sys.stdin:
    print('  ' + line.rstrip())
    seen = True
    idx, name, lim, dflt, *_ = [c.strip() for c in line.split(',')]
    try:
        lim, dflt = float(lim), float(dflt)
    except ValueError:
        print(f'  GPU{idx}: power limit not reported, check skipped'); continue
    if lim < frac * dflt:
        print(f'  GPU{idx} {name}: power limit {lim:.0f} W < {frac} x default {dflt:.0f} W: capped', file=sys.stderr)
        bad = True
if not seen:
    print('  nvidia-smi returned nothing, check skipped')
sys.exit(3 if bad else 0)" || fail "power-capped GPU"

STEP=burn
GPU_CHECK="$(dirname "${BASH_SOURCE[0]}")/gpu_check.py"
if ssh "${SSH_OPTS[@]}" "$VAST_USER@$VAST_HOST" 'python3 -c "import torch"' 2>/dev/null; then
    rc=0
    # shellcheck disable=SC2029  # meant to expand here
    ssh "${SSH_OPTS[@]}" "$VAST_USER@$VAST_HOST" \
        "python3 - --secs ${VAST_GPU_CHECK_SECS:-45} --min-tflops ${VAST_MIN_TFLOPS:-0}" <"$GPU_CHECK" || rc=$?
    [[ $rc == 3 ]] && fail "GPU failed the load test (throttled or slow)"
    [[ $rc != 0 ]] && echo "WARNING: GPU load test could not run (rc $rc); prepare.sh runs it again"
else
    echo "No torch in the image yet: the GPU load test runs in prepare.sh after the env setup."
fi

STEP=tools
echo "Installing rsync/tmux/curl/git on the box ..."
# ~/.no_auto_tmux: vast.ai otherwise opens tmux on every interactive login (tmux inside tmux).
timeout "${VAST_TOOLS_SECS:-600}" ssh "${SSH_OPTS[@]}" "$VAST_USER@$VAST_HOST" \
    'touch ~/.no_auto_tmux
     command -v rsync >/dev/null && command -v tmux >/dev/null && command -v curl >/dev/null && command -v git >/dev/null ||
     (apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq rsync tmux curl git >/dev/null)' ||
    fail "tool install failed or took over ${VAST_TOOLS_SECS:-600} s (slow package mirror?)"

READY=true
PRICE=$(vast_field "$ID" "round(i.get('dph_total') or 0, 3)")
echo ""
echo "Instance $ID ready: ssh -p $VAST_PORT $VAST_USER@$VAST_HOST  (\$$PRICE/h)"
echo "Next: ./scripts/vast/prepare.sh   |   stop paying: ./scripts/vast/terminate_instance.sh $ID"
