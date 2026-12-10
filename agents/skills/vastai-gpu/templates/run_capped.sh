#!/bin/bash
# vastai-gpu skill template v2
# Run a job ON the vast.ai box under a hard time cap, wait for the results to be pulled, then
# ALWAYS destroy the box. Uses no secret of ours: the destroy call authenticates with the
# CONTAINER_API_KEY that vast.ai injects into every instance.
#
# Usage (from your machine; starts this script in tmux session "job" on the box):
#   ./scripts/vast/remote.sh job [--max-hours H] [--pull-wait MIN] [--keep] <command...>
# or on the box, inside tmux:
#   ./scripts/vast/run_capped.sh [--max-hours H] [--pull-wait MIN] [--keep] <command...>
#
#   --max-hours H    hard cap on the job's wall time (default 6); SIGTERM, then SIGKILL after 5 min
#   --pull-wait MIN  after the job, wait this long for collect.sh to pull the results (default 60)
#   --keep           do not destroy (debugging only; the box keeps billing)
#
# After the job it writes <results-dir>/.job-done (the exit code). collect.sh (local) pulls
# <results-dir> and touches <results-dir>/.pulled, which ends the wait early. If nobody pulls within
# --pull-wait, the box is destroyed anyway and the results are lost: the cost cap wins.
#
# The wait-and-destroy runs from an EXIT trap, so it also happens when the script fails early
# (bad arguments, missing project dir, broken venv) or is sent HUP/INT/TERM (tmux session killed).

set -e

# remote.sh passes both from the local .env (VAST_REMOTE_DIR, VAST_RESULTS_DIR); the defaults are
# this script's project (scripts/vast/ two levels down) and the results dir it was generated with.
PROJECT_DIR="${PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd || echo "$HOME/<project-name>")}"
RESULTS_DIR="${RESULTS_DIR:-<results-dir>}"
RESULTS_PATH="$PROJECT_DIR/$RESULTS_DIR"
LOG="$RESULTS_PATH/logs/job-$(date +%Y%m%d-%H%M%S).log"
MAX_HOURS=6
PULL_WAIT_MIN=60
DESTROY=true
EXIT_CODE=1   # until the job itself reports an exit code

# Log to the job log and, if it is still there, the terminal.
say() {
    echo "$*" >>"$LOG" 2>/dev/null
    echo "$*" 2>/dev/null
    return 0
}

# vast.ai passes CONTAINER_ID / CONTAINER_API_KEY to the container's PID 1; SSH sessions may not
# inherit them.
container_var() {
    local name="$1"
    if [[ -n "${!name:-}" ]]; then
        echo "${!name}"
    else
        tr '\0' '\n' </proc/1/environ 2>/dev/null | sed -n "s/^$name=//p" | head -1
    fi
}

destroy_self() {
    local id key code attempt
    id="$(container_var CONTAINER_ID)"
    key="$(container_var CONTAINER_API_KEY)"
    if [[ -z "$id" || -z "$key" ]]; then
        say "ERROR: CONTAINER_ID/CONTAINER_API_KEY not found - box NOT destroyed, still billing!"
        return 1
    fi
    for attempt in 1 2 3 4 5; do
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 -X DELETE \
            -H "Authorization: Bearer $key" "https://console.vast.ai/api/v0/instances/$id/") || true
        case "$code" in
            2*) say "Destroy requested for instance $id."; return 0 ;;
            404) say "Instance $id is already gone (HTTP 404)."; return 0 ;;
        esac
        say "Destroy attempt $attempt/5 returned HTTP ${code:-000}; retrying in 20 s"
        sleep 20
    done
    say "ERROR: destroy failed (last HTTP ${code:-000}) - box NOT destroyed, still billing!"
    return 1
}

finish() {
    set +e
    trap - EXIT
    trap '' HUP INT TERM   # a second signal must not skip the destroy
    mkdir -p "$RESULTS_PATH/logs" 2>/dev/null
    echo "$EXIT_CODE" >"$RESULTS_PATH/.job-done"

    say "Waiting up to ${PULL_WAIT_MIN} min for collect.sh to pull $RESULTS_PATH ..."
    for ((s = 0; s < PULL_WAIT_MIN * 60; s += 30)); do
        [[ -f "$RESULTS_PATH/.pulled" ]] && { say "Results pulled."; break; }
        sleep 30
    done
    [[ -f "$RESULTS_PATH/.pulled" ]] || say "WARNING: results were not pulled - they are lost with the box."

    if [[ "$DESTROY" == "true" ]]; then
        destroy_self
    else
        say "--keep: NOT destroying, the box keeps billing."
    fi
    exit "$EXIT_CODE"
}

usage() {
    say "Usage: $0 [--max-hours H] [--pull-wait MIN] [--keep] <command...>"
    EXIT_CODE=2
    exit 2
}

# From here on, every way out (success, error, signal) goes through finish.
trap finish EXIT
trap 'EXIT_CODE=129; exit 129' HUP
trap 'EXIT_CODE=130; exit 130' INT
trap 'EXIT_CODE=143; exit 143' TERM

mkdir -p "$RESULTS_PATH/logs"
rm -f "$RESULTS_PATH/.job-done" "$RESULTS_PATH/.pulled"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --max-hours) [[ $# -ge 2 ]] || usage; MAX_HOURS="$2"; shift 2 ;;
        --pull-wait) [[ $# -ge 2 ]] || usage; PULL_WAIT_MIN="$2"; shift 2 ;;
        --keep) DESTROY=false; shift ;;
        *) break ;;
    esac
done
[[ $# -gt 0 ]] || usage

cd "$PROJECT_DIR"
# shellcheck source=/dev/null
[[ -f "$HOME/.venvs/<project_name>/bin/activate" ]] && source "$HOME/.venvs/<project_name>/bin/activate"
# shellcheck source=/dev/null
[[ -f .venv/bin/activate ]] && source .venv/bin/activate
# Allowlisted secrets from sync_up.sh (VAST_BOX_ENV_KEYS), if any
if [[ -f .env.box ]]; then
    set -a
    # shellcheck source=/dev/null
    source .env.box
    set +a
fi

say "Job (cap ${MAX_HOURS} h): $*"
set +e
timeout --kill-after=5m "${MAX_HOURS}h" "$@" 2>&1 | tee -a "$LOG"
EXIT_CODE=${PIPESTATUS[0]}
set -e
[[ $EXIT_CODE -eq 124 ]] && say "Job hit the ${MAX_HOURS} h cap"
say "Job exit code $EXIT_CODE"
# finish (EXIT trap) writes .job-done, waits for the pull and destroys the box.
