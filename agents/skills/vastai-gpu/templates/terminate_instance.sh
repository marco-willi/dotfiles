#!/bin/bash
# Destroy a vast.ai instance (LOCAL). Destroying deletes the disk; a *stopped* instance still bills
# storage, so this never just stops.
#
# Usage: ./scripts/vast/terminate_instance.sh [instance-id]    # default: vast_id (see _common.sh)
#        FORCE=1 ./scripts/vast/terminate_instance.sh          # skip the prompt on a terminal

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

ID="${1:-$(vast_id)}"
echo "Destroying instance $ID. Anything not pulled (collect.sh) is lost."
# Prompt only when there is a terminal: a failing `read` under `set -e` in a non-interactive context
# would exit and leave the box billing.
if [[ -t 0 && "${FORCE:-}" != "1" ]]; then
    read -rp "Are you sure? (y/N): " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || { echo "Cancelled"; exit 0; }
fi
vast destroy instance "$ID" -y
rm -f "$_VAST_ID_CACHE"
echo "Destroyed."
