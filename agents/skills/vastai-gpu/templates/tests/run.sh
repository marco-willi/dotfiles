#!/bin/bash
# vastai-gpu skill template v2
# Tests for the vast.ai scripts: a fake vastai CLI and a fake ssh, no account, no box, no cost.
# Needs Linux/WSL/a container (bash, python3, coreutils); not Git Bash (CRLF from Windows python).
#
# Usage: bash templates/tests/run.sh               # the templates next to this file
#        bash templates/tests/run.sh scripts/vast  # an installed copy (after an upgrade)
#        docker run --rm -v "$PWD:/w" -w /w python:3.13-slim bash templates/tests/run.sh
#
# Covers what goes wrong silently: a failed box is destroyed and recorded (or not, when it was
# our fault), hooks fire, the retry loop stops at its limit, offers are filtered by power and host
# record, and collect.sh stops when the box is gone.

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$(cd "${1:-$HERE/..}" && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
V="$WORK/repo/scripts/vast"
mkdir -p "$V" "$WORK/bin"
cp "$SRC"/*.sh "$SRC"/*.py "$V/"
printf '#!/bin/bash\nexit 255\n' >"$WORK/bin/ssh"
chmod +x "$WORK/bin/ssh" "$V"/*.sh

export PATH="$WORK/bin:$PATH" VASTAI="python3 $HERE/fake_vastai.py" VAST_API_KEY=test
export FAKE_VAST="$WORK/state.json" VAST_LABEL=t VAST_HOSTS_FILE="$WORK/hosts.jsonl"
export VAST_ID_CACHE="$WORK/id" VAST_ON_EVENT="echo >>$WORK/events"
unset VAST_INSTANCE_ID FORCE VAST_KEEP_FAILED VAST_MAX_HOURLY_USD VAST_SPENT_FILE

PASS=0
FAILED=0
check() {
    local name="$1"
    shift
    if "$@"; then
        echo "ok    $name"
        PASS=$((PASS + 1))
    else
        echo "FAIL  $name"
        FAILED=$((FAILED + 1))
    fi
}
# Python expression over the fake's state `s`, printed
state() { python3 -c "import json, sys; s = json.load(open('$FAKE_VAST')); print(eval(sys.argv[1]))" "$1"; }
eq() { [[ "$1" == "$2" ]] || { echo "      expected '$2', got '$1'"; return 1; }; }
has() { grep -q -- "$2" "$1" 2>/dev/null || { echo "      '$2' not in $1"; return 1; }; }
hosts_py() { python3 "$V/hosts.py" "$@"; }
reset() {
    rm -f "$VAST_HOSTS_FILE" "$WORK/events" "$VAST_ID_CACHE"
    cat >"$FAKE_VAST"
}

OFFERS='[
 {"id": 1, "dph_total": 0.30, "gpu_name": "RTX 4090", "gpu_ram": 24564, "gpu_max_power": 450, "machine_id": 11, "host_id": 101},
 {"id": 2, "dph_total": 0.31, "gpu_name": "RTX 4090", "gpu_ram": 24564, "gpu_max_power": 250, "machine_id": 12, "host_id": 102},
 {"id": 3, "dph_total": 0.32, "gpu_name": "RTX 4090", "gpu_ram": 24564, "gpu_max_power": 450, "machine_id": 13, "host_id": 103},
 {"id": 4, "dph_total": 0.33, "gpu_name": "RTX 4090", "gpu_ram": 24564, "gpu_max_power": 450, "machine_id": 14, "host_id": 104}]'

echo "== hosts.py rules"
reset <<<'{}'
rec() { echo "{\"machine_id\": $1, \"host_id\": $2}" | hosts_py record --step "$3" >/dev/null; }
blocked() { python3 -c "import sys; sys.path.insert(0, '$V'); import hosts; m, h = hosts.blocked(hosts.load()); print(sorted(m), sorted(h))"; }
rec 1 100 link
check "one network failure does not block" eq "$(blocked)" "[] []"
rec 1 100 hf
check "two network failures block the machine" eq "$(blocked)" "['1'] []"
rec 2 100 env
check "env overruns never block" eq "$(blocked)" "['1'] []"
rec 3 100 start
check "failures on two machines block the host" eq "$(blocked)" "['1', '3'] ['100']"
rec 4 200 power
check "one power failure blocks the host" eq "$(blocked)" "['1', '3', '4'] ['100', '200']"
hosts_py unblock --host 100 >/dev/null
hosts_py unblock --machine 1 >/dev/null
check "unblock clears earlier records" eq "$(blocked)" "['3', '4'] ['200']"
python3 -c "
import json, time
with open('$VAST_HOSTS_FILE', 'a') as f:
    f.write(json.dumps({'ts': time.time() - 50 * 86400, 'step': 'power', 'machine_id': '9', 'host_id': '900'}) + '\n')
    f.write('not json\n')"
check "old records and broken lines are ignored" eq "$(blocked)" "['3', '4'] ['200']"

echo "== list_offers.sh"
reset <<<"{\"offers\": $OFFERS}"
rec 13 103 burn
echo '{"machine_id": 14, "host_id": 104}' | hosts_py record --step ok >/dev/null
OUT=$("$V/list_offers.sh" 2>&1)
check "capped offer dropped" bash -c '! grep -qE "^ +2 " <<<"$1" && grep -q "dropped 1 of 4" <<<"$1"' _ "$OUT"
check "blocked machine hidden" bash -c '! grep -qE "^ +3 " <<<"$1" && grep -q "hid 1 offers" <<<"$1"' _ "$OUT"
check "known-good machine marked" bash -c 'grep -E "^ +4 " <<<"$1" | grep -q " ok$"' _ "$OUT"
OUT=$("$V/list_offers.sh" --all-hosts 2>&1)
check "--all-hosts shows it as BLOCKED" bash -c 'grep -E "^ +3 " <<<"$1" | grep -q BLOCKED' _ "$OUT"

echo "== setup_instance.sh"
reset <<<"{\"offers\": $OFFERS, \"create_status\": {\"1\": \"exited\"}}"
OUT=$("$V/setup_instance.sh" 1 2>&1)
RC=$?
check "exited box: non-zero exit" eq "$RC" 1
check "exited box: destroyed" eq "$(state 'len(s["instances"]), s.get("destroyed")')" "(0, [1000])"
check "exited box: recorded as start" has "$VAST_HOSTS_FILE" '"step": "start"'
check "hook: launched, failed, destroyed" eq "$(tr '\n' ' ' <"$WORK/events")" "launched 1000 1 failed 1000 start destroyed 1000 start "
check "id cache removed" eq "$(test -e "$VAST_ID_CACHE" && echo yes || echo no)" no

reset <<<"{\"offers\": $OFFERS}"
OUT=$(VAST_MAX_HOURLY_USD=0.1 "$V/setup_instance.sh" 1 2>&1)
check "price ceiling: destroyed" eq "$(state 's.get("destroyed")')" "[1000]"
check "price ceiling: not recorded (our limit)" eq "$(test -s "$VAST_HOSTS_FILE" && echo yes || echo no)" no

reset <<<"{\"offers\": $OFFERS, \"instances\": [{\"id\": 7, \"label\": \"other\", \"actual_status\": \"running\"}]}"
OUT=$("$V/setup_instance.sh" 1 </dev/null 2>&1)
check "existing instance, no terminal: refuses" eq "$(state 'len(s["instances"])')" 1
check "existing instance: says FORCE=1" bash -c 'grep -q "FORCE=1" <<<"$1"' _ "$OUT"

reset <<<"{\"offers\": $OFFERS, \"create_status\": {\"1\": \"running\"}}"
OUT=$(VAST_SSH_SECS=1 "$V/setup_instance.sh" 1 2>&1)
check "no ssh: destroyed and recorded as ssh" has "$VAST_HOSTS_FILE" '"step": "ssh"'
check "failure message names the cost" bash -c 'grep -q "cost so far ~\$0.0" <<<"$1"' _ "$OUT"

echo "== prepare.sh retry budget"
reset <<<"{\"offers\": $OFFERS, \"create_status\": {\"1\": \"exited\", \"3\": \"exited\", \"4\": \"exited\"}}"
OUT=$("$V/prepare.sh" 1 3 4 --max-tries 2 2>&1)
RC=$?
check "stops after --max-tries" eq "$(state 's.get("destroyed")')" "[1000, 1001]"
check "exit 1 and asks before renting more" bash -c '[[ $1 == 1 ]] && grep -q "Ask the user" <<<"$2"' _ "$RC" "$OUT"
check "reports what the failed boxes cost" bash -c 'grep -q "failed boxes cost ~\$0.1" <<<"$1"' _ "$OUT"
reset <<<"{\"offers\": $OFFERS, \"create_status\": {\"1\": \"exited\", \"3\": \"exited\"}}"
OUT=$("$V/prepare.sh" 1 3 --max-usd 0.01 2>&1)
check "stops at --max-usd" eq "$(state 's.get("destroyed")')" "[1000]"

echo "== terminate_instance.sh"
reset <<<'{"instances": [{"id": 5, "label": "t", "machine_id": 50, "host_id": 500, "dph_total": 1, "start_date": 0}]}'
OUT=$("$V/terminate_instance.sh" --failed throttle --detail "3.2 s/step" 2>&1)
check "--failed: destroyed" eq "$(state 's.get("destroyed")')" "[5]"
check "--failed: recorded before the destroy" has "$VAST_HOSTS_FILE" '"machine_id": "50"'
check "--failed: hook" eq "$(tr '\n' ' ' <"$WORK/events")" "failed 5 throttle destroyed 5 throttle "

echo "== collect.sh"
reset <<<'{"instances": []}'
OUT=$(VAST_INSTANCE_ID=6 timeout 20 "$V/collect.sh" --max-hours 1 2>&1)
RC=$?
check "box gone: exits 1 at once" eq "$RC" 1
check "box gone: says so" bash -c 'grep -q "no longer exists" <<<"$1"' _ "$OUT"

echo "== vast_id"
reset <<<'{"instances": [{"id": 8, "label": "t"}, {"id": 9, "label": "t"}]}'
echo 9 >"$VAST_ID_CACHE"
check "cached id wins while it exists" eq "$(bash -c "source $V/_common.sh && vast_id")" 9
echo 3 >"$VAST_ID_CACHE"
check "stale cache + two boxes: refuses" bash -c "! (source $V/_common.sh && vast_id) 2>/dev/null"

echo ""
echo "$PASS passed, $FAILED failed"
((FAILED == 0))
