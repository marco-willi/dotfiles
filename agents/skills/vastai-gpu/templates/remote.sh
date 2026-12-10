#!/bin/bash
# vastai-gpu skill template v2
# Run the on-box scripts from your machine (LOCAL), in ~/VAST_REMOTE_DIR on the box, with the
# remote and results dirs taken from the local .env (so both sides agree).
#
# Usage:
#   ./scripts/vast/remote.sh setup [--no-gpu-check]   # setup_remote.sh: Python env (+ GPU load test)
#   ./scripts/vast/remote.sh burn                     # GPU load test only (skipped if it passed)
#   ./scripts/vast/remote.sh exec <command...>        # a command in the project dir, env activated
#   ./scripts/vast/remote.sh job [--max-hours H] [--pull-wait MIN] [--keep] <command...>
#                                                     # run_capped.sh in tmux session "job"
#   ./scripts/vast/remote.sh log [N]                  # last N (default 40) lines of the newest job log
#   ./scripts/vast/remote.sh gpu [SECS]               # while the job runs: sample clocks for SECS
#                                                     # (30); exit 3 = throttled under load
#
# setup/burn destroy the box when the GPU fails the load test (exit 3), unless prepare.sh runs them
# (it destroys and records itself). `gpu` never destroys: the job may have results; pull a snapshot
# (collect.sh --now), then terminate_instance.sh --failed throttle.
# `job` refuses to start a second job, and shows the log after a few seconds: a bad command line
# also ends the box (run_capped.sh destroys it after --pull-wait). Read `log` again after the first
# training step (an OOM shows up only then). Then run collect.sh --max-hours <H> with the same H.

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

vast_ssh_target
REMOTE="$VAST_USER@$VAST_HOST"
DIR_Q="\$HOME/$(printf '%q' "$VAST_REMOTE_DIR")"
RES_Q="$(printf '%q' "$VAST_RESULTS_DIR")"
ENV_Q="PROJECT_DIR=$DIR_Q RESULTS_DIR=$RES_Q"
ENV_Q+=" VAST_GPU_CHECK_SECS=$(printf '%q' "${VAST_GPU_CHECK_SECS:-45}") VAST_MIN_TFLOPS=$(printf '%q' "${VAST_MIN_TFLOPS:-0}")"
# Activate the env that setup_remote.sh built, and the allowlisted secrets (sync_up.sh), if any.
# shellcheck disable=SC2016  # expands on the box
ACTIVATE_Q='if [ -f ~/.vast_activate ]; then . "$(cat ~/.vast_activate)"; fi; if [ -f .env.box ]; then set -a; . ./.env.box; set +a; fi'

# shellcheck disable=SC2029  # the command lines are built to expand here, quoted with %q
remote() { ssh "${SSH_OPTS[@]}" "$REMOTE" "$@"; }

show_log() {
    remote "f=\$(ls -t $DIR_Q/$RES_Q/logs/job-*.log 2>/dev/null | head -1);
            if [ -n \"\$f\" ]; then echo \"== \$f\"; tail -n ${1:-40} \"\$f\"; else echo 'no job log yet'; fi"
}

# Exit code 3 from the GPU load test: destroy, unless prepare.sh handles failures itself.
gpu_failed() {
    [[ -n "${_VAST_OUTER_HANDLES_FAILURE:-}" ]] && return 0
    vast_destroy_failed "$(vast_id)" burn "GPU failed the load test" || true
    echo "Rent another offer (list_offers.sh)." >&2
}

case "${1:-}" in
    setup)
        PHASE=all
        [[ "${2:-}" == "--no-gpu-check" ]] && PHASE="env"
        rc=0
        remote "cd $DIR_Q && $ENV_Q bash scripts/vast/setup_remote.sh $PHASE" || rc=$?
        [[ $rc == 3 ]] && gpu_failed
        exit "$rc"
        ;;
    burn)
        rc=0
        remote "cd $DIR_Q && $ENV_Q bash scripts/vast/setup_remote.sh gpu" || rc=$?
        [[ $rc == 3 ]] && gpu_failed
        exit "$rc"
        ;;
    exec)
        shift
        [[ $# -gt 0 ]] || { echo "usage: $0 exec <command...>" >&2; exit 2; }
        remote "cd $DIR_Q && $ACTIVATE_Q; $ENV_Q$(printf ' %q' "$@")"
        ;;
    gpu)
        rc=0
        remote "$ACTIVATE_Q; python3 - --watch ${2:-30}" <"$_VAST_DIR/gpu_check.py" || rc=$?
        if [[ $rc == 3 ]]; then
            echo "THROTTLED under load. If the job's throughput confirms it: ./scripts/vast/collect.sh --now," >&2
            echo "then ./scripts/vast/terminate_instance.sh --failed throttle (within the approved run)." >&2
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
        echo "Now, in the background: ./scripts/vast/collect.sh --max-hours <same H>"
        echo "Then: ./scripts/vast/remote.sh log after the first step (OOM?), remote.sh gpu at ~15 min."
        ;;
    log)
        show_log "${2:-40}"
        ;;
    *)
        sed -n '6,15p' "$0"
        exit 2
        ;;
esac
