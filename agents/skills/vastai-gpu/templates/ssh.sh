#!/bin/bash
# vastai-gpu skill template v2
# SSH into the vast.ai box (optionally run a command there). Agent forwarding is off.
#
# Usage:
#   ./scripts/vast/ssh.sh                            # interactive shell
#   ./scripts/vast/ssh.sh nvidia-smi                 # run a command
#   ./scripts/vast/ssh.sh -L 8888:localhost:8888     # forward a port (jupyter, tensorboard)

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

vast_ssh_target
exec ssh "${SSH_OPTS[@]}" "$VAST_USER@$VAST_HOST" "$@"
