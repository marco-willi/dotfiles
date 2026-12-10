#!/bin/bash
# vastai-gpu skill template v2
# List this account's vast.ai instances (LOCAL, read-only). Everything listed is billing,
# including stopped instances (storage).

set -e

# shellcheck source=_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

vast show instances --raw | python3 -c "$vast_rows_py
import time
if not rows:
    print('No instances')
for r in rows:
    h = (time.time() - (r.get('start_date') or time.time())) / 3600
    dph = r.get('dph_total') or 0
    print(f\"{r['id']} {r.get('label')} | {r.get('actual_status')} | {r.get('num_gpus', 1)}x {r.get('gpu_name')} | \"
          f\"\${dph:.3f}/h | up {h:.1f} h | ~\${h * dph:.2f}\")
"
