#!/bin/bash
# vastai-gpu skill template v2
# Destroy a vast.ai instance (LOCAL). Destroying deletes the disk; a *stopped* instance still bills
# storage, so this never just stops.
#
# Usage: ./scripts/vast/terminate_instance.sh [--failed STEP [--detail TEXT]] [instance-id]
#        FORCE=1 ./scripts/vast/terminate_instance.sh          # skip the prompt on a terminal
#
#   instance-id     default: vast_id (see _common.sh)
#   --failed STEP   the box is bad (e.g. throttle: slow steps under the real job): record its
#                   machine and host in the host record (hosts.py) before destroying, so
#                   list_offers.sh hides it. Not for failures on our side (OOM, bad arguments).

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

STEP=""
DETAIL=""
ID=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --failed) STEP="${2:?--failed needs a step name}"; shift 2 ;;
        --detail) DETAIL="${2:?--detail needs a text}"; shift 2 ;;
        -*) echo "ERROR: unknown option $1" >&2; exit 2 ;;
        *) ID="$1"; shift ;;
    esac
done
ID="${ID:-$(vast_id)}"

echo "Destroying instance $ID. Anything not pulled (collect.sh) is lost."
# Prompt only when there is a terminal: a failing `read` under `set -e` in a non-interactive context
# would exit and leave the box billing.
if [[ -t 0 && "${FORCE:-}" != "1" ]]; then
    read -rp "Are you sure? (y/N): " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo "Cancelled"; exit 0; }
fi
COST=$(vast_cost "$ID" 2>/dev/null) || COST="?"
if [[ -n "$STEP" ]]; then
    vast_record "$ID" "$STEP" "$DETAIL"
    vast_event failed "$ID" "$STEP"
fi
vast destroy instance "$ID" -y
[[ "$(cat "$_VAST_ID_CACHE" 2>/dev/null)" == "$ID" ]] && rm -f "$_VAST_ID_CACHE"
vast_event destroyed "$ID" "${STEP:-manual}"
echo "Destroyed $ID (cost ~\$$COST)."
