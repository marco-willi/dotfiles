#!/bin/bash
# Run a command ON the box, then optionally terminate the box (stop billing).
# Intended to be run inside tmux on the Lambda instance.
#
# Usage:
#   ./scripts/lambda/run_and_terminate.sh python -u scripts/train.py experiment=foo
#   ./scripts/lambda/run_and_terminate.sh --no-terminate python -u scripts/train.py
#
# Env:
#   LAMBDA_SYNC_CMD   command run after the job (success OR failure) to save results
#                     off the box, e.g. "rsync -az logs/ me@host:logs/" or
#                     "gsutil -m rsync -r logs/ gs://bucket/logs/"
#
#   LAMBDA_MAX_HOURS  cap on the job's wall time; when hit, results are synced and the box
#                     is terminated (unless --no-terminate)
#   LAMBDA_TERMINATE_ON_FAILURE=1   also terminate when the job fails
#
# On success the box terminates after a 30s grace period; on failure it stays up
# for debugging and KEEPS BILLING. Anything not synced off the box is lost on termination.

set -e

PROJECT_DIR="${PROJECT_DIR:-$HOME/<project-name>}"
cd "$PROJECT_DIR"

if [[ -f .env ]]; then
    set -a
    # shellcheck source=/dev/null
    source .env
    set +a
fi

LAMBDA_API_KEY="${LAMBDA_API_KEY:?ERROR: LAMBDA_API_KEY not set (upload .env with sync_up.sh --env)}"
API_BASE="https://cloud.lambdalabs.com/api/v1"

# shellcheck source=/dev/null
[[ -f "$HOME/.venvs/<project_name>/bin/activate" ]] && source "$HOME/.venvs/<project_name>/bin/activate"

AUTO_TERMINATE=true
if [[ "${1:-}" == "--no-terminate" ]]; then
    AUTO_TERMINATE=false
    shift
fi
[[ $# -gt 0 ]] || { echo "Usage: $0 [--no-terminate] <command...>"; exit 2; }

# Lambda has no metadata endpoint: identify this box by matching its public IP.
terminate_self() {
    local my_ip id
    my_ip=$(curl -s --connect-timeout 5 ifconfig.me || true)
    [[ "$my_ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || my_ip=$(curl -s --connect-timeout 5 ipinfo.io/ip || true)
    id=$(curl -s -H "Authorization: Bearer $LAMBDA_API_KEY" "$API_BASE/instances" | python3 -c "
import sys, json
for inst in json.load(sys.stdin).get('data', []):
    if inst.get('ip') == '$my_ip':
        print(inst['id']); break
" 2>/dev/null || true)
    if [[ -z "$id" ]]; then
        echo "ERROR: could not determine instance ID - box NOT terminated, still billing!"
        return 1
    fi
    local response
    response=$(curl -sS -H "Authorization: Bearer $LAMBDA_API_KEY" -H "Content-Type: application/json" \
        -X POST "$API_BASE/instance-operations/terminate" \
        -d "{\"instance_ids\": [\"$id\"]}")
    echo "$response"
    if ! grep -q '"terminated_instances"' <<<"$response"; then
        echo "ERROR: termination not confirmed - box may still be billing!"
        return 1
    fi
}

CAP=()
if [[ -n "${LAMBDA_MAX_HOURS:-}" ]]; then
    CAP=(timeout --foreground --kill-after=5m "${LAMBDA_MAX_HOURS}h")
else
    echo "NOTE: LAMBDA_MAX_HOURS not set - the job has no time cap."
fi

set +e
"${CAP[@]}" "$@"
EXIT_CODE=$?
set -e

CAP_HIT=false
if [[ ${#CAP[@]} -gt 0 && ($EXIT_CODE -eq 124 || $EXIT_CODE -eq 137) ]]; then
    echo "Job hit the ${LAMBDA_MAX_HOURS} h cap"
    CAP_HIT=true
fi

echo "Command finished with exit code $EXIT_CODE"

if [[ -n "${LAMBDA_SYNC_CMD:-}" ]]; then
    echo "Syncing results: $LAMBDA_SYNC_CMD"
    bash -c "$LAMBDA_SYNC_CMD" || echo "WARNING: sync failed"
else
    echo "WARNING: LAMBDA_SYNC_CMD not set - results exist only on this box."
fi

if [[ $EXIT_CODE -ne 0 && $CAP_HIT == false && "${LAMBDA_TERMINATE_ON_FAILURE:-}" != "1" ]]; then
    echo "FAILED - box stays up for debugging. Terminate with: make lambda-terminate"
    exit $EXIT_CODE
fi

if [[ "$AUTO_TERMINATE" == "true" ]]; then
    echo "Terminating in 30s (Ctrl+C to cancel)..."
    sleep 30
    terminate_self
fi
exit $EXIT_CODE
