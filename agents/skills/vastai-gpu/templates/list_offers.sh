#!/bin/bash
# List rentable vast.ai offers, cheapest first (LOCAL, read-only, free)
#
# Usage:
#   ./scripts/vast/list_offers.sh                  # VAST_GPU x VAST_NUM_GPUS, on-demand
#   ./scripts/vast/list_offers.sh --secure         # only Secure Cloud (vetted datacenters)
#   ./scripts/vast/list_offers.sh --any-power      # keep power-capped offers too
#   VAST_GPU=RTX_5090 VAST_MIN_CUDA=12.8 ./scripts/vast/list_offers.sh
#
# Filters: GPU model and count, verified host, reliability, max CUDA >= VAST_MIN_CUDA (must cover
# the torch wheels you install), disk, download speed, a direct SSH port. Prices include the disk.
# Bandwidth is billed separately per GB ($/GB dn): large model downloads add up. On-demand only:
# setup_instance.sh rents at the on-demand price, so bid (interruptible) prices are not shown.
#
# Power caps: some hosts cap the GPU's power limit and rent it at full price; a capped card can
# train at half speed. gpu_max_power (the host-reported limit) is the only signal before renting:
# dlperf and total_flops ignore caps. Offers below VAST_MIN_POWER_FRAC (default 0.85) x the card's
# stock power are dropped; the W column shows reported/stock watts ("?" = unknown, kept).
# gpu_max_power is self-reported and can be stale: setup_instance.sh checks again on the box.

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

GPU="${VAST_GPU:-RTX_4090}"
NUM="${VAST_NUM_GPUS:-1}"
CUDA="${VAST_MIN_CUDA:-12.4}"
DISK="${VAST_DISK_GB:-60}"
ANY_POWER=0
QUERY="num_gpus=$NUM gpu_name=$GPU verified=true rentable=true reliability>0.98 cuda_vers>=$CUDA disk_space>=$DISK inet_down>=200 direct_port_count>=1"
for arg in "$@"; do
    case "$arg" in
        --secure) QUERY+=" datacenter=true" ;;
        --any-power) ANY_POWER=1 ;;
        *) echo "unknown option $arg" >&2; exit 2 ;;
    esac
done

echo "Query: $QUERY --on-demand (disk ${DISK} GB priced in)"
# Fetch more than we show: the power filter drops some.
vast search offers "$QUERY" --on-demand --storage "$DISK" -o 'dph_total' --limit "${VAST_OFFER_FETCH:-100}" --raw |
    ANY_POWER="$ANY_POWER" SHOW="${VAST_OFFER_LIMIT:-15}" FRAC="${VAST_MIN_POWER_FRAC:-0.85}" python3 -c "
import os, sys, json
rows = json.load(sys.stdin)
if not rows:
    print('no offers'); sys.exit()

# Stock board power (W) per card; keys are gpu_name lowercased without spaces/underscores.
# A100 PCIe: 250 W (40 GB) / 300 W (80 GB); the lower value is the lenient floor.
STOCK_W = {'rtx5090': 575, 'rtx4090': 450, 'rtx3090': 350, 'rtx6000ada': 300, 'rtxa6000': 300,
           'l40s': 350, 'l40': 300, 'a100sxm4': 400, 'a100pcie': 250, 'h100sxm': 700, 'h100pcie': 350}
FRAC = float(os.environ['FRAC'])
key = lambda n: str(n).lower().replace(' ', '').replace('_', '')

def power(r):
    stock, got = STOCK_W.get(key(r.get('gpu_name', ''))), r.get('gpu_max_power')
    return stock, got, (stock is None or not got or got >= FRAC * stock)

kept = rows if os.environ['ANY_POWER'] == '1' else [r for r in rows if power(r)[2]]
dropped = len(rows) - len(kept)

print(f\"{'offer':>10} {'\$/h':>6} {'gpu':<12} {'n':>2} {'vram':>5} {'W':>9} {'cuda':>5} {'rel':>5} {'down':>6} {'\$/GB dn':>7} {'dc':>3} {'geo':<4}\")
for r in kept[:int(os.environ['SHOW'])]:
    stock, got, _ = power(r)
    w = f\"{round(got) if got else '?'}/{stock or '?'}\"
    print(f\"{r['id']:>10} {r['dph_total']:>6.3f} {r['gpu_name'][:12]:<12} {r.get('num_gpus',1):>2} {r['gpu_ram']/1024:>4.0f}G \"
          f\"{w:>9} {r.get('cuda_max_good',0):>5.1f} {r.get('reliability2', r.get('reliability',0)):>5.3f} \"
          f\"{r.get('inet_down',0):>6.0f} {r.get('inet_down_cost',0):>7.4f} \"
          f\"{'y' if r.get('hosting_type')==1 or r.get('datacenter') else 'n':>3} {str(r.get('geolocation',''))[-2:]:<4}\")
if dropped:
    print(f'(dropped {dropped} of {len(rows)} offers with gpu_max_power < {FRAC} x stock W; --any-power shows them)')
"
echo ""
echo "Rent one (PAID): ./scripts/vast/setup_instance.sh <offer>"
