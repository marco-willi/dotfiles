#!/bin/bash
# SSH into the Lambda Labs box (optionally run a command there)
#
# Usage:
#   ./scripts/lambda/ssh.sh                 # interactive shell
#   ./scripts/lambda/ssh.sh nvidia-smi      # run a command
#   ./scripts/lambda/ssh.sh -L 8888:localhost:8888   # forward a port (jupyter)

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

IP="$(lambda_ip)"
exec ssh "${SSH_OPTS[@]}" "$LAMBDA_USER@$IP" "$@"
