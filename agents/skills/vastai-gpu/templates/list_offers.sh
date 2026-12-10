#!/bin/bash
# vastai-gpu skill template v2
# List rentable vast.ai offers, cheapest first (LOCAL, read-only, free)
#
# Usage:
#   ./scripts/vast/list_offers.sh                  # VAST_GPU x VAST_NUM_GPUS, on-demand
#   ./scripts/vast/list_offers.sh --secure         # only Secure Cloud (vetted datacenters)
#   ./scripts/vast/list_offers.sh --any-power      # keep power-capped offers too
#   ./scripts/vast/list_offers.sh --all-hosts      # keep machines/hosts the host record blocks
#   VAST_GPU=RTX_5090 VAST_MIN_CUDA=12.8 ./scripts/vast/list_offers.sh
#
# Filters: GPU model and count, verified host, reliability, max CUDA >= VAST_MIN_CUDA (must cover
# the torch wheels you install), disk, download >= 200 and upload >= VAST_MIN_INET_UP (100) Mbit/s
# (the pull at the end goes over the box's upload), a direct SSH port. Prices include the disk.
# Bandwidth is billed separately per GB ($/GB dn). On-demand only: setup_instance.sh rents at the
# on-demand price, so bid (interruptible) prices are not shown.
#
# Power caps (README "Capped or throttled GPUs"): offers whose host-reported gpu_max_power is below
# VAST_MIN_POWER_FRAC (0.85) x the card's stock power are dropped; W = reported/stock ("?" kept).
# Host record (hosts.py): blocked machines and hosts are hidden (the count is printed); `known`
# marks machines (ok) and hosts (host-ok) that prepared fine before: a preference, not a filter.
# Fallback offers for one approval: prefer different hosts (the `host` column).

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

GPU="${VAST_GPU:-RTX_4090}"
NUM="${VAST_NUM_GPUS:-1}"
CUDA="${VAST_MIN_CUDA:-12.4}"
DISK="${VAST_DISK_GB:-60}"
ANY_POWER=0
ALL_HOSTS=0
QUERY="num_gpus=$NUM gpu_name=$GPU verified=true rentable=true reliability>0.98 cuda_vers>=$CUDA disk_space>=$DISK inet_down>=200 inet_up>=${VAST_MIN_INET_UP:-100} direct_port_count>=1"
for arg in "$@"; do
    case "$arg" in
        --secure) QUERY+=" datacenter=true" ;;
        --any-power) ANY_POWER=1 ;;
        --all-hosts) ALL_HOSTS=1 ;;
        *) echo "unknown option $arg" >&2; exit 2 ;;
    esac
done

FILTER_PY=$(cat <<'EOF'
import os, sys, json
sys.path.insert(0, os.environ["VAST_DIR"])
import hosts

rows = json.load(sys.stdin)
if not rows:
    print("no offers"); sys.exit()

# Stock board power (W) per card; keys are gpu_name lowercased without spaces/underscores.
# Checked 2026-12. A100 PCIe: 250 W (40 GB) / 300 W (80 GB); the lower value is the lenient floor.
STOCK_W = {"rtx5090": 575, "rtx4090": 450, "rtx3090": 350, "rtx6000ada": 300, "rtxa6000": 300,
           "l40s": 350, "l40": 300, "a100sxm4": 400, "a100pcie": 250, "h100sxm": 700, "h100pcie": 350}
FRAC = float(os.environ["FRAC"])
key = lambda n: str(n).lower().replace(" ", "").replace("_", "")

def power(r):
    stock, got = STOCK_W.get(key(r.get("gpu_name", ""))), r.get("gpu_max_power")
    return stock, got, (stock is None or not got or got >= FRAC * stock)

recs = hosts.load()
bad_m, bad_h = hosts.blocked(recs)
ok_m, ok_h = hosts.good(recs)
mid = lambda r: str(r.get("machine_id"))
hid = lambda r: str(r.get("host_id"))

kept = rows if os.environ["ANY_POWER"] == "1" else [r for r in rows if power(r)[2]]
n_power = len(rows) - len(kept)
if os.environ["ALL_HOSTS"] != "1":
    before = len(kept)
    kept = [r for r in kept if mid(r) not in bad_m and hid(r) not in bad_h]
    n_hosts = before - len(kept)
else:
    n_hosts = 0

print(f"{'offer':>10} {'$/h':>6} {'gpu':<12} {'n':>2} {'vram':>5} {'W':>9} {'cuda':>5} {'rel':>5} "
      f"{'down':>5} {'up':>5} {'$/GB dn':>7} {'dc':>3} {'geo':<3} {'machine':>8} {'host':>8} known")
for r in kept[: int(os.environ["SHOW"])]:
    stock, got, _ = power(r)
    w = f"{round(got) if got else '?'}/{stock or '?'}"
    known = "ok" if mid(r) in ok_m else "host-ok" if hid(r) in ok_h else ""
    if os.environ["ALL_HOSTS"] == "1" and (mid(r) in bad_m or hid(r) in bad_h):
        known = "BLOCKED"
    print(f"{r['id']:>10} {r['dph_total']:>6.3f} {r['gpu_name'][:12]:<12} {r.get('num_gpus', 1):>2} "
          f"{r['gpu_ram'] / 1024:>4.0f}G {w:>9} {r.get('cuda_max_good', 0):>5.1f} "
          f"{r.get('reliability2', r.get('reliability', 0)):>5.3f} {r.get('inet_down', 0):>5.0f} "
          f"{r.get('inet_up', 0):>5.0f} {r.get('inet_down_cost', 0):>7.4f} "
          f"{'y' if r.get('hosting_type') == 1 or r.get('datacenter') else 'n':>3} "
          f"{str(r.get('geolocation', ''))[-2:]:<3} {mid(r):>8} {hid(r):>8} {known}")
if n_power:
    print(f"(dropped {n_power} of {len(rows)} offers with gpu_max_power < {FRAC} x stock W; --any-power shows them)")
if n_hosts:
    print(f"(hid {n_hosts} offers on blocked machines/hosts; hosts.py show says why, --all-hosts shows them)")
EOF
)

echo "Query: $QUERY --on-demand (disk ${DISK} GB priced in)"
# Fetch more than we show: the power and host filters drop some.
vast search offers "$QUERY" --on-demand --storage "$DISK" -o 'dph_total' --limit "${VAST_OFFER_FETCH:-100}" --raw |
    VAST_DIR="$_VAST_DIR" ANY_POWER="$ANY_POWER" ALL_HOSTS="$ALL_HOSTS" SHOW="${VAST_OFFER_LIMIT:-15}" \
        FRAC="${VAST_MIN_POWER_FRAC:-0.85}" python3 -c "$FILTER_PY"
echo ""
echo "Rent and prepare (PAID): ./scripts/vast/prepare.sh <offer> [<fallback offer>...] [--max-tries N] [--max-usd X]"
