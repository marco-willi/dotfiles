#!/bin/bash
# vastai-gpu skill template v2
# Wait for the capped job on the vast.ai box, pull its results, then destroy the box (LOCAL)
#
# Usage:
#   ./scripts/vast/collect.sh [--max-hours H]  # wait for <results-dir>/.job-done, pull, destroy
#   ./scripts/vast/collect.sh --now            # pull what exists now, keep the box (progress check)
#
# Pulls <results-dir>/ (VAST_RESULTS_DIR) into the local repo, touches .pulled on the box (so
# run_capped.sh stops waiting) and destroys the instance from here as well. Polls every VAST_POLL_S
# seconds (default 300). Start it right after `remote.sh job`, in the background (local tmux, or a
# background task), and keep it running for the whole job: the box destroys itself after the job,
# so "tmux session gone" or "SSH fails" never means "done, pull later".
#
# Snapshots: every VAST_SNAPSHOT_MIN minutes (default 30, 0 = off) it also pulls what exists, since
# hosts can die mid-job without an error. If the job log already shows final results, pull at once
# with --now rather than waiting for the marker.
#
# Local backstop for the cost cap, independent of the box: pass the same --max-hours as
# run_capped.sh (default 6). If no .job-done shows up within H hours + VAST_COLLECT_MARGIN_MIN
# (default 30) of starting collect.sh, it pulls whatever exists and destroys the box anyway. If the
# box stays unreachable, it checks whether the instance still exists and stops when it is gone.

# shellcheck disable=SC2029  # $RDIR is meant to expand locally
set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

NOW=false
MAX_HOURS=6
while [[ $# -gt 0 ]]; do
    case "$1" in
        --now) NOW=true; shift ;;
        --max-hours)
            [[ $# -ge 2 ]] || { echo "ERROR: --max-hours needs a value" >&2; exit 2; }
            MAX_HOURS="$2"; shift 2 ;;
        *) echo "ERROR: unknown option $1" >&2; exit 2 ;;
    esac
done
POLL="${VAST_POLL_S:-300}"
SNAP_S=$((${VAST_SNAPSHOT_MIN:-30} * 60))
LAST_SNAP=$(date +%s)
MARGIN_MIN="${VAST_COLLECT_MARGIN_MIN:-30}"
DEADLINE=$(python3 -c "import time; print(int(time.time() + $MAX_HOURS * 3600 + $MARGIN_MIN * 60))")

ID="$(vast_id)"
RDIR="$VAST_REMOTE_DIR/$VAST_RESULTS_DIR"
REMOTE=""
cd "$_VAST_REPO_ROOT"

# (Re)resolve host/port: they can change when the host restarts the container.
connect() {
    vast_ssh_target || return 1
    SSH_CMD="ssh ${SSH_OPTS[*]}"
    REMOTE="$VAST_USER@$VAST_HOST"
}

pull() {
    [[ -n "$REMOTE" ]] || return 1
    mkdir -p "$VAST_RESULTS_DIR"
    rsync -az --info=progress2 -e "$SSH_CMD" \
        --exclude '.job-done' --exclude '.pulled' \
        "$REMOTE:~/$RDIR/" "$VAST_RESULTS_DIR/"
}

# 0: instance exists, 1: it is gone, 2: could not ask the API
instance_exists() {
    local out
    out=$(vast show instances --raw | python3 -c "$vast_rows_py
print(any(str(r['id']) == '$ID' for r in rows))") || return 2
    [[ "$out" == "True" ]]
}

destroy() {
    local cost
    cost=$(vast_cost "$ID" 2>/dev/null) || cost="?"
    echo "Destroying instance $ID (cost ~\$$cost) ..."
    if ! vast destroy instance "$ID" -y; then
        echo "ERROR: destroy failed - instance $ID may still be billing. Run: ./scripts/vast/terminate_instance.sh $ID" >&2
        exit 1
    fi
    [[ "$(cat "$_VAST_ID_CACHE" 2>/dev/null)" == "$ID" ]] && rm -f "$_VAST_ID_CACHE"
    vast_event destroyed "$ID" "${1:-collected}"
    return 0
}

if $NOW; then
    connect
    pull
    echo "Pulled $VAST_RESULTS_DIR (box kept)."
    exit 0
fi

connect || true
echo "Watching instance $ID; local deadline $(date -d "@$DEADLINE" +'%F %H:%M' 2>/dev/null || echo "in ${MAX_HOURS} h + ${MARGIN_MIN} min")"
FAILS=0
while true; do
    STATE=""
    if [[ -n "$REMOTE" ]]; then
        STATE=$(ssh "${SSH_OPTS[@]}" -o ConnectTimeout=20 "$REMOTE" \
            "test -f ~/$RDIR/.job-done && echo done || echo running" 2>/dev/null) || true
    fi
    [[ "$STATE" == "done" ]] && break

    if [[ "$STATE" == "running" ]]; then
        FAILS=0
        if ((SNAP_S > 0 && $(date +%s) - LAST_SNAP >= SNAP_S)); then
            echo "$(date +%H:%M) snapshot pull ..."
            pull >/dev/null || echo "WARNING: snapshot pull failed"
            LAST_SNAP=$(date +%s)
        fi
    else
        FAILS=$((FAILS + 1))
        echo "$(date +%H:%M) cannot reach $ID (attempt $FAILS)"
        rc=0
        instance_exists || rc=$?
        if [[ $rc -eq 1 ]]; then
            echo "Instance $ID no longer exists (destroyed itself, or by the host). Nothing left to pull;"
            echo "what the last snapshot pulled is in $VAST_RESULTS_DIR."
            [[ "$(cat "$_VAST_ID_CACHE" 2>/dev/null)" == "$ID" ]] && rm -f "$_VAST_ID_CACHE"
            vast_event destroyed "$ID" gone
            exit 1
        fi
        connect || true
    fi

    NOW_S=$(date +%s)
    if ((NOW_S >= DEADLINE)); then
        echo "DEADLINE: no .job-done after ${MAX_HOURS} h + ${MARGIN_MIN} min. Pulling what exists, then destroying (cost cap)."
        pull || echo "WARNING: pull failed - results are lost with the box."
        destroy deadline
        exit 1
    fi
    LEFT=$((DEADLINE - NOW_S))
    SLEEP=$((LEFT < POLL ? LEFT : POLL))
    echo "$(date +%H:%M) job ${STATE:-unreachable} on $ID; next check in ${SLEEP}s"
    sleep "$SLEEP"
done

JOB_RC=$(ssh "${SSH_OPTS[@]}" "$REMOTE" "cat ~/$RDIR/.job-done" 2>/dev/null || echo '?')
echo "Job finished with exit code $JOB_RC"
vast_event finished "$ID" "$JOB_RC"

# A failed pull is retried for a few minutes; after that the box is destroyed anyway, since
# run_capped.sh would destroy it after --pull-wait regardless.
PULLED=false
for attempt in 1 2 3; do
    if pull; then
        PULLED=true
        break
    fi
    echo "Pull attempt $attempt/3 failed; retrying in 60 s"
    sleep 60
    connect || true
done
if $PULLED; then
    echo "Pulled $VAST_RESULTS_DIR."
    ssh "${SSH_OPTS[@]}" "$REMOTE" "touch ~/$RDIR/.pulled" || true
else
    echo "WARNING: could not pull $VAST_RESULTS_DIR - results are lost with the box."
fi

destroy
sleep 5
LEFT=$(vast show instances --raw | python3 -c "$vast_rows_py
print(len(rows))")
echo "Instances left on the account: $LEFT"
$PULLED
