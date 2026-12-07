#!/bin/bash
# Shared helpers for the Lambda Labs scripts. Source this, don't run it.
#   - loads .env from the repo root (if present)
#   - SSH_OPTS: ssh options incl. optional LAMBDA_SSH_KEY_FILE
#   - lambda_ip: resolves the box IP (LAMBDA_INSTANCE_IP > cache > API)

_LAMBDA_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

if [[ -f "$_LAMBDA_REPO_ROOT/.env" ]]; then
    set -a
    # shellcheck source=/dev/null
    source "$_LAMBDA_REPO_ROOT/.env"
    set +a
fi

LAMBDA_USER="${LAMBDA_USER:-ubuntu}"

# Boxes are ephemeral and IPs get reused, so don't pollute known_hosts.
SSH_OPTS=(-o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
if [[ -n "${LAMBDA_SSH_KEY_FILE:-}" ]]; then
    SSH_OPTS+=(-i "${LAMBDA_SSH_KEY_FILE/#\~/$HOME}" -o IdentitiesOnly=yes)
fi

lambda_ip() {
    if [[ -n "${LAMBDA_INSTANCE_IP:-}" ]]; then
        echo "$LAMBDA_INSTANCE_IP"
    elif [[ -f /tmp/lambda_instance_ip ]]; then
        cat /tmp/lambda_instance_ip
    else
        "$(dirname "${BASH_SOURCE[0]}")/get_instance_ip.sh"
    fi
}
