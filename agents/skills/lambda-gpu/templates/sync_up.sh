#!/bin/bash
# Push the local project (and optionally .env) to the Lambda Labs box
#
# Usage:
#   ./scripts/lambda/sync_up.sh            # rsync code (respects .gitignore) to ~/<project-name>
#   ./scripts/lambda/sync_up.sh --env      # also upload .env
#
# Alternative: git clone on the box (see setup_remote.sh). rsync is handy for
# uncommitted changes.

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

REMOTE_DIR="${LAMBDA_REMOTE_DIR:-<project-name>}"
IP="$(lambda_ip)"
SSH_CMD="ssh ${SSH_OPTS[*]}"

cd "$_LAMBDA_REPO_ROOT"

echo "Syncing code to $LAMBDA_USER@$IP:~/$REMOTE_DIR ..."
rsync -az --info=progress2 -e "$SSH_CMD" \
    --filter=':- .gitignore' --exclude '.git/' \
    --exclude '.env*' --exclude '*.pem' --exclude '*.key' --exclude 'id_rsa*' --exclude 'id_ed25519*' \
    ./ "$LAMBDA_USER@$IP:~/$REMOTE_DIR/"

if [[ "${1:-}" == "--env" ]]; then
    echo "Uploading .env ..."
    rsync -az -e "$SSH_CMD" .env "$LAMBDA_USER@$IP:~/$REMOTE_DIR/.env"
fi

echo "Done."
