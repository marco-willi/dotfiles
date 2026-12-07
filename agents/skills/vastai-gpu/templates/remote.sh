#!/bin/bash
# Run the on-box scripts from your machine (LOCAL), in ~/VAST_REMOTE_DIR on the box, with the
# remote and results dirs taken from the local .env (so both sides agree).
#
# Usage:
#   ./scripts/vast/remote.sh setup                    # setup_remote.sh: Python env + GPU load test
#                                                     # (destroys the box if the GPU is throttled)
#   ./scripts/vast/remote.sh job [--max-hours H] [--pull-wait MIN] [--keep] <command...>
#                                                     # run_capped.sh in tmux session "job"
#   ./scripts/vast/remote.sh log [N]                  # last N (default 40) lines of the newest job log
#
# `job` refuses to start a second job, and shows the log after a few seconds: a bad command line
# also ends the box (run_capped.sh destroys it after --pull-wait), so check it. Then run
# ./scripts/vast/collect.sh --max-hours <H> with the same H.

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

vast_ssh_target
REMOTE="$VAST_USER@$VAST_HOST"
DIR_Q="\$HOME/$(printf '%q' "$VAST_REMOTE_DIR")"
RES_Q="$(printf '%q' "$VAST_RESULTS_DIR")"
ENV_Q="PROJECT_DIR=$DIR_Q RESULTS_DIR=$RES_Q"
ENV_Q+=" VAST_GPU_CHECK_SECS=$(printf '%q' "${VAST_GPU_CHECK_SECS:-45}") VAST_MIN_TFLOPS=$(printf '%q' "${VAST_MIN_TFLOPS:-0}")"

remote() { ssh "${SSH_OPTS[@]}" "$REMOTE" "$@"; }

show_log() {
    remote "f=\$(ls -t $DIR_Q/$RES_Q/logs/job-*.log 2>/dev/null | head -1);
            if [ -n \"\$f\" ]; then echo \"== \$f\"; tail -n ${1:-40} \"\$f\"; else echo 'no job log yet'; fi"
}

case "${1:-}" in
    setup)
        rc=0
        remote "cd $DIR_Q && $ENV_Q bash scripts/vast/setup_remote.sh" || rc=$?
        if [[ $rc == 3 ]]; then
            # Throttled/capped GPU (gpu_check.py). Code and data came from here: nothing is lost.
            ID="$(vast_id)"
            if [[ "${VAST_KEEP_FAILED:-}" == "1" ]]; then
                echo "GPU check failed; VAST_KEEP_FAILED=1, so instance $ID is kept - it is billing." >&2
                echo "Destroy it: ./scripts/vast/terminate_instance.sh $ID" >&2
            else
                echo "GPU check failed: destroying instance $ID ..." >&2
                if vast destroy instance "$ID" -y >/dev/null; then
                    rm -f "$_VAST_ID_CACHE"
                    echo "Destroyed $ID. Rent another offer (list_offers.sh)." >&2
                else
                    echo "ERROR: destroy failed - run ./scripts/vast/terminate_instance.sh $ID now" >&2
                fi
            fi
        fi
        exit "$rc"
        ;;
    job)
        shift
        [[ $# -gt 0 ]] || { echo "usage: $0 job [--max-hours H] [--pull-wait MIN] [--keep] <command...>" >&2; exit 2; }
        if remote "tmux has-session -t job 2>/dev/null"; then
            echo "ERROR: tmux session 'job' already runs on the box (./scripts/vast/ssh.sh -t tmux attach -t job)" >&2
            exit 1
        fi
        # Two levels of quoting: the remote shell parses the tmux line, tmux's shell parses $INNER.
        INNER="$ENV_Q bash scripts/vast/run_capped.sh$(printf ' %q' "$@")"
        remote "cd $DIR_Q && tmux new -d -s job $(printf '%q' "$INNER")"
        echo "Started: run_capped.sh $*"
        sleep 8
        show_log 20
        remote "tmux has-session -t job 2>/dev/null" ||
            echo "WARNING: the job session already ended - read the log above; the box is being destroyed."
        echo ""
        echo "Now keep this running: ./scripts/vast/collect.sh --max-hours <same H>"
        ;;
    log)
        show_log "${2:-40}"
        ;;
    *)
        sed -n '5,10p' "$0"
        exit 2
        ;;
esac
