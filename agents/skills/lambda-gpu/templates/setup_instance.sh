#!/bin/bash
# Launch a Lambda Labs GPU instance for <project-name>
# Configuration is read from .env (see .env.example)

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

LAMBDA_API_KEY="${LAMBDA_API_KEY:?ERROR: LAMBDA_API_KEY not set}"
LAMBDA_INSTANCE_TYPE="${LAMBDA_INSTANCE_TYPE:-gpu_1x_a10}"
LAMBDA_REGION="${LAMBDA_REGION:-us-west-1}"
LAMBDA_SSH_KEY_NAME="${LAMBDA_SSH_KEY_NAME:-}"
LAMBDA_INSTANCE_NAME="${LAMBDA_INSTANCE_NAME:-<project-name>}"

API_BASE="https://cloud.lambdalabs.com/api/v1"

echo "=================================================="
echo "Lambda Labs Instance Setup"
echo "=================================================="
echo "Instance type: $LAMBDA_INSTANCE_TYPE"
echo "Region: $LAMBDA_REGION"
echo "=================================================="

# Check for existing running instances
echo ""
echo "Checking for existing instances..."
EXISTING=$(curl -s -H "Authorization: Bearer $LAMBDA_API_KEY" \
    "$API_BASE/instances" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for inst in data.get('data', []):
    print(f\"{inst['id']} {inst['instance_type']['name']} {inst['status']} {inst.get('ip', 'no-ip')}\")
" 2>/dev/null || echo "")

if [[ -n "$EXISTING" ]]; then
    echo "Existing instances:"
    echo "$EXISTING"
    echo ""
    read -rp "Continue creating a new instance? (y/N): " confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        echo "Exiting."
        exit 0
    fi
fi

# Check capacity for the requested instance type
echo ""
echo "Checking availability for $LAMBDA_INSTANCE_TYPE..."
AVAILABILITY=$(curl -s -H "Authorization: Bearer $LAMBDA_API_KEY" \
    "$API_BASE/instance-types" | python3 -c "
import sys, json
data = json.load(sys.stdin)
instance_type = '$LAMBDA_INSTANCE_TYPE'
for name, info in data.get('data', {}).items():
    if name == instance_type:
        regions = info.get('regions_with_capacity_available', [])
        print(' '.join([r['name'] for r in regions]) if regions else 'NONE')
        break
" 2>/dev/null || echo "ERROR")

if [[ "$AVAILABILITY" == "NONE" || "$AVAILABILITY" == "ERROR" || -z "$AVAILABILITY" ]]; then
    echo "ERROR: $LAMBDA_INSTANCE_TYPE not available in any region"
    echo ""
    echo "Available instance types:"
    ./scripts/lambda/list_instances.sh 2>/dev/null || \
        "$(dirname "$0")/list_instances.sh"
    exit 1
fi

echo "Available in regions: $AVAILABILITY"

# Fall back to the first available region if the requested one has no capacity
pattern=" $LAMBDA_REGION "
if [[ ! " $AVAILABILITY " =~ $pattern ]]; then
    LAMBDA_REGION=$(echo "$AVAILABILITY" | awk '{print $1}')
    echo "Requested region not available, using: $LAMBDA_REGION"
fi

# Get SSH key name if not set
if [[ -z "$LAMBDA_SSH_KEY_NAME" ]]; then
    echo ""
    echo "Available SSH keys:"
    curl -s -H "Authorization: Bearer $LAMBDA_API_KEY" \
        "$API_BASE/ssh-keys" | python3 -c "
import sys, json
data = json.load(sys.stdin)
for key in data.get('data', []):
    print(f\"  {key['name']}\")
" 2>/dev/null
    echo ""
    read -rp "Enter SSH key name to use: " LAMBDA_SSH_KEY_NAME
fi

if [[ -z "$LAMBDA_SSH_KEY_NAME" ]]; then
    echo "ERROR: SSH key name required"
    echo "Add one at: https://cloud.lambdalabs.com/ssh-keys"
    exit 1
fi

# Show the price, enforce the optional budget, and confirm before spending money
PRICE=$(curl -s -H "Authorization: Bearer $LAMBDA_API_KEY" \
    "$API_BASE/instance-types" | python3 -c "
import sys, json
info = json.load(sys.stdin)['data']['$LAMBDA_INSTANCE_TYPE']
print(f\"{info['instance_type']['price_cents_per_hour'] / 100:.2f}\")
" 2>/dev/null || echo "")
echo ""
echo "Price: ${PRICE:-unknown} USD/hour, billed until terminated"
if [[ -n "${LAMBDA_MAX_HOURLY_USD:-}" ]]; then
    if [[ -z "$PRICE" ]] || ! awk -v p="$PRICE" -v m="$LAMBDA_MAX_HOURLY_USD" 'BEGIN { exit !(p <= m) }'; then
        echo "ERROR: price ${PRICE:-unknown} is not within LAMBDA_MAX_HOURLY_USD=$LAMBDA_MAX_HOURLY_USD"
        exit 1
    fi
fi
if [[ "${FORCE:-}" != "1" ]]; then
    if [[ -t 0 ]]; then
        read -rp "Launch? (y/N): " confirm
        [[ "$confirm" =~ ^[Yy]$ ]] || exit 0
    else
        echo "ERROR: no terminal to confirm at (set FORCE=1 to launch non-interactively)"
        exit 1
    fi
fi

# Launch instance
echo ""
echo "Launching $LAMBDA_INSTANCE_TYPE in $LAMBDA_REGION..."

LAUNCH_RESPONSE=$(curl -s -H "Authorization: Bearer $LAMBDA_API_KEY" \
    -H "Content-Type: application/json" \
    -X POST "$API_BASE/instance-operations/launch" \
    -d "{
        \"instance_type_name\": \"$LAMBDA_INSTANCE_TYPE\",
        \"region_name\": \"$LAMBDA_REGION\",
        \"ssh_key_names\": [\"$LAMBDA_SSH_KEY_NAME\"],
        \"name\": \"$LAMBDA_INSTANCE_NAME\"
    }")

INSTANCE_ID=$(echo "$LAUNCH_RESPONSE" | python3 -c "
import sys, json
data = json.load(sys.stdin)
ids = data.get('data', {}).get('instance_ids', [])
if ids:
    print(ids[0])
elif 'error' in data:
    print('ERROR: ' + data['error'].get('message', 'Unknown error'))
" 2>/dev/null)

if [[ "$INSTANCE_ID" == ERROR* ]]; then
    echo "$INSTANCE_ID"
    exit 1
fi

if [[ -z "$INSTANCE_ID" ]]; then
    echo "ERROR: Failed to launch instance"
    echo "Response: $LAUNCH_RESPONSE"
    exit 1
fi

echo "Instance launched: $INSTANCE_ID"
echo "$INSTANCE_ID" > /tmp/lambda_instance_id

# A box that never becomes usable still bills: terminate it unless LAMBDA_KEEP_FAILED=1.
READY=false
on_exit() {
    $READY && return
    if [[ "${LAMBDA_KEEP_FAILED:-}" == "1" ]]; then
        echo "Setup failed; instance $INSTANCE_ID is kept and BILLING." >&2
        return
    fi
    echo "Setup failed: terminating $INSTANCE_ID ..." >&2
    FORCE=1 "$(dirname "${BASH_SOURCE[0]}")/terminate_instance.sh" "$INSTANCE_ID" >&2 ||
        echo "ERROR: terminate failed. Terminate $INSTANCE_ID in the Lambda console now." >&2
}
trap on_exit EXIT

# Wait for the instance to become active
echo ""
echo "Waiting for instance to be ready..."
for i in {1..60}; do
    STATUS_RESPONSE=$(curl -s -H "Authorization: Bearer $LAMBDA_API_KEY" \
        "$API_BASE/instances/$INSTANCE_ID")

    STATUS=$(echo "$STATUS_RESPONSE" | python3 -c "
import sys, json
print(json.load(sys.stdin).get('data', {}).get('status', 'unknown'))
" 2>/dev/null)

    IP=$(echo "$STATUS_RESPONSE" | python3 -c "
import sys, json
print(json.load(sys.stdin).get('data', {}).get('ip', ''))
" 2>/dev/null)

    echo "  Status: $STATUS (attempt $i/60)"

    if [[ "$STATUS" == "active" && -n "$IP" ]]; then
        break
    fi

    sleep 10
done

if [[ "$STATUS" != "active" || -z "$IP" ]]; then
    echo "ERROR: Instance did not become ready in time"
    exit 1
fi

READY=true

# Cache the IP for the other lambda-* scripts
echo "$IP" > /tmp/lambda_instance_ip

echo ""
echo "=================================================="
echo "Instance Ready!"
echo "=================================================="
echo "Instance ID: $INSTANCE_ID"
echo "IP Address:  $IP"
echo "SSH:         ssh ubuntu@$IP"
echo "=================================================="
echo ""
echo "Pin it in .env (optional):"
echo "  LAMBDA_INSTANCE_ID=$INSTANCE_ID"
echo "  LAMBDA_INSTANCE_IP=$IP"
echo ""
echo "When you're done:"
echo "  ./scripts/lambda/terminate_instance.sh   # stop paying"
echo ""
