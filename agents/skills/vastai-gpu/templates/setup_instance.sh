#!/bin/bash
# Rent a vast.ai offer and wait until it is reachable over SSH (LOCAL, PAID)
#
# Usage: ./scripts/vast/setup_instance.sh <offer-id>      # offer ids from list_offers.sh
#
# The container gets no environment variables or secrets from us (no --env, no onstart secrets).
# vast.ai itself injects CONTAINER_ID and a per-instance CONTAINER_API_KEY, which run_capped.sh
# uses to destroy the box. Your SSH public key must be on the account before creating the
# instance (vastai create ssh-key "$(cat ~/.ssh/id_ed25519.pub)").
#
# If the new box never becomes usable (not running after 15 min, no SSH after 5 min, GPU power
# limit below VAST_MIN_POWER_FRAC x default, GPU load test failed, tool install fails), it is
# destroyed right away: nothing is on it yet, and it bills. VAST_KEEP_FAILED=1 keeps it for
# debugging (it keeps billing). The load test (gpu_check.py) runs here only if the image already
# has torch; otherwise at the end of remote.sh setup.

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

OFFER="${1:?usage: $0 <offer-id> (see list_offers.sh)}"
IMAGE="${VAST_IMAGE:-pytorch/pytorch:2.5.1-cuda12.4-cudnn9-devel}"
DISK="${VAST_DISK_GB:-60}"

EXISTING=$(vast show instances --raw | python3 -c "$vast_rows_py
for r in rows:
    print(r['id'], r.get('label'), r.get('actual_status'), r.get('gpu_name'), r.get('dph_total'))")
if [[ -n "$EXISTING" ]]; then
    echo "Existing instances (billing):"
    echo "$EXISTING"
    if [[ -t 0 ]]; then
        read -rp "Create another one? (y/N): " confirm
        [[ "$confirm" =~ ^[Yy]$ ]] || exit 0
    elif [[ "${FORCE:-}" != "1" ]]; then
        echo "ERROR: instances exist and there is no terminal to confirm at (FORCE=1 to override)" >&2
        exit 1
    fi
fi

echo "Creating instance from offer $OFFER (image $IMAGE, disk $DISK GB) ..."
# --cancel-unavail: fail instead of leaving a stopped (storage-billing) instance behind.
RESP=$(vast create instance "$OFFER" --image "$IMAGE" --disk "$DISK" --ssh --direct \
    --label "$VAST_LABEL" --cancel-unavail --raw 2>&1) || true
ID=$(echo "$RESP" | python3 -c "import sys, json; print(json.load(sys.stdin).get('new_contract') or '')" 2>/dev/null || true)
[[ -n "$ID" ]] || { echo "ERROR: create failed: $RESP" >&2; exit 1; }
echo "$ID" >"$_VAST_ID_CACHE"
# shellcheck disable=SC2034  # read by vast_id in _common.sh
VAST_INSTANCE_ID="$ID"   # this run's instance, even if others carry the same label

READY=false
on_exit() {
    $READY && return
    if [[ "${VAST_KEEP_FAILED:-}" == "1" ]]; then
        echo "Setup failed; VAST_KEEP_FAILED=1, so instance $ID is kept - it is billing." >&2
        echo "Destroy it: ./scripts/vast/terminate_instance.sh $ID" >&2
        return
    fi
    echo "Setup failed: destroying instance $ID (nothing on it yet) ..." >&2
    if vast destroy instance "$ID" -y >/dev/null; then
        rm -f "$_VAST_ID_CACHE"
        echo "Destroyed $ID." >&2
    else
        echo "ERROR: destroy failed - run ./scripts/vast/terminate_instance.sh $ID now" >&2
    fi
}
trap on_exit EXIT
if [[ -n "${VAST_MAX_HOURLY_USD:-}" ]]; then
    DPH=$(vast_field "$ID" "i.get('dph_total')")
    if [[ -z "$DPH" ]] || ! awk -v p="$DPH" -v m="$VAST_MAX_HOURLY_USD" 'BEGIN { exit !(p <= m) }'; then
        echo "ERROR: price ${DPH:-unknown} USD/h is not within VAST_MAX_HOURLY_USD=$VAST_MAX_HOURLY_USD" >&2
        exit 1
    fi
fi
echo "Instance $ID created; waiting for it to run (image pull can take minutes) ..."

STATUS=unknown
for i in {1..90}; do
    STATUS=$(vast_field "$ID" "i.get('actual_status')" 2>/dev/null || echo unknown)
    echo "  status: $STATUS ($i/90)"
    case "$STATUS" in
        running) break ;;
        exited | offline | stopped)
            echo "ERROR: instance went to '$STATUS' instead of running (host or image problem)" >&2
            exit 1 ;;
    esac
    sleep 10
done
[[ "$STATUS" == "running" ]] || { echo "ERROR: not running after 15 min" >&2; exit 1; }

vast_ssh_target
REACHABLE=false
for i in {1..30}; do
    if ssh "${SSH_OPTS[@]}" -o ConnectTimeout=10 "$VAST_USER@$VAST_HOST" true 2>/dev/null; then
        REACHABLE=true
        break
    fi
    sleep 10
done
$REACHABLE || { echo "ERROR: no SSH after 5 min (key added after create? wrong key?)" >&2; exit 1; }

# Capped/throttled GPUs rent at full price but can train at half speed. Check before installing
# anything (seconds): the power limit now, the load test too if the image already has torch.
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
sys.exit(3 if bad else 0)" || { echo "ERROR: power-capped GPU" >&2; exit 1; }

GPU_CHECK="$(dirname "${BASH_SOURCE[0]}")/gpu_check.py"
if ssh "${SSH_OPTS[@]}" "$VAST_USER@$VAST_HOST" 'python3 -c "import torch"' 2>/dev/null; then
    rc=0
    ssh "${SSH_OPTS[@]}" "$VAST_USER@$VAST_HOST" \
        "python3 - --secs ${VAST_GPU_CHECK_SECS:-45} --min-tflops ${VAST_MIN_TFLOPS:-0}" <"$GPU_CHECK" || rc=$?
    [[ $rc == 3 ]] && { echo "ERROR: GPU failed the load test (throttled or slow)" >&2; exit 1; }
    [[ $rc != 0 ]] && echo "WARNING: GPU load test could not run (rc $rc); remote.sh setup runs it again"
else
    echo "No torch in the image yet: the GPU load test runs at the end of remote.sh setup."
fi

echo "Installing rsync/tmux/curl/git on the box ..."
# ~/.no_auto_tmux: vast.ai otherwise opens tmux on every interactive login (tmux inside tmux).
ssh "${SSH_OPTS[@]}" "$VAST_USER@$VAST_HOST" \
    'touch ~/.no_auto_tmux
     command -v rsync >/dev/null && command -v tmux >/dev/null && command -v curl >/dev/null && command -v git >/dev/null ||
     (apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq rsync tmux curl git >/dev/null)'

READY=true
PRICE=$(vast_field "$ID" "round(i.get('dph_total') or 0, 3)")
echo ""
echo "Instance $ID ready: ssh -p $VAST_PORT $VAST_USER@$VAST_HOST  (\$$PRICE/h)"
echo "Next: ./scripts/vast/sync_up.sh   |   stop paying: ./scripts/vast/terminate_instance.sh"
