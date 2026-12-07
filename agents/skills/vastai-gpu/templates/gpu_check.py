#!/usr/bin/env python3
"""Load-test the box's GPUs; exit 3 if one is throttled or capped (runs ON the box).

Usage:
    python3 scripts/vast/gpu_check.py [--secs 45] [--min-tflops F]
    ssh <box> python3 - --secs 45 < scripts/vast/gpu_check.py     # before sync_up (setup_instance.sh)

Runs bf16 8192x8192 matmuls on every GPU for --secs seconds and samples nvidia-smi once a second.
Judges only the second half of the samples (boost clocks fade in early). Fails (exit 3) when:
  - the median SM clock is below half of clocks.max.sm, or
  - a hardware/thermal slowdown is active in more than 20% of samples, or
  - the measured TFLOPS per GPU are below --min-tflops (0 = no floor; set ~0.7x a known-good box).
Exit 2: torch/CUDA unusable (the test could not run). On success writes ~/.vast_gpu_ok (TFLOPS).
"""

import argparse
import pathlib
import statistics
import subprocess
import sys
import time

FIELDS = [
    "index", "name", "clocks.sm", "power.draw", "temperature.gpu",
    # clocks_throttle_reasons.* works on old and new drivers (newer alias: clocks_event_reasons.*)
    "clocks_throttle_reasons.hw_slowdown",
    "clocks_throttle_reasons.hw_thermal_slowdown",
    "clocks_throttle_reasons.hw_power_brake_slowdown",
    "clocks_throttle_reasons.sw_thermal_slowdown",
]
SLOW = range(5, len(FIELDS))
N = 8192


def smi(fields, *extra):
    return subprocess.Popen(
        ["nvidia-smi", "--query-gpu=" + ",".join(fields), "--format=csv,noheader,nounits", *extra],
        stdout=subprocess.PIPE, text=True)


def table(text):
    return [[c.strip() for c in line.split(",")] for line in text.splitlines() if line.strip()]


def num(s):
    try:
        return float(s)
    except ValueError:
        return None  # "[N/A]"


ap = argparse.ArgumentParser()
ap.add_argument("--secs", type=float, default=45)
ap.add_argument("--min-tflops", type=float, default=0, help="per GPU; 0 = no floor")
args = ap.parse_args()

try:
    import torch
    assert torch.cuda.is_available(), "torch.cuda.is_available() is False"
except Exception as e:  # noqa: BLE001
    print(f"gpu_check: torch/CUDA unusable: {e}", file=sys.stderr)
    sys.exit(2)

max_sm = {r[0]: num(r[1]) for r in table(smi(["index", "clocks.max.sm"]).communicate()[0])}
mats = []
for d in range(torch.cuda.device_count()):
    a = torch.randn(N, N, device=f"cuda:{d}", dtype=torch.bfloat16)
    mats.append((a, a.clone(), torch.empty_like(a)))

print(f"GPU load test: bf16 {N}x{N} matmuls on {len(mats)} GPU(s) for {args.secs:.0f} s ...", flush=True)
sampler = smi(FIELDS, "-lms", "1000")
t0, done, marks = time.time(), 0, []
while time.time() - t0 < args.secs:
    for a, b, c in mats:  # async launches: all GPUs are loaded at once
        for _ in range(10):
            torch.mm(a, b, out=c)
    for d in range(len(mats)):
        torch.cuda.synchronize(d)
    done += 10
    marks.append((time.time(), done))
sampler.terminate()
samples = table(sampler.communicate()[0])

late = [m for m in marks if m[0] >= t0 + args.secs / 2]
if len(late) < 2:
    late = marks[-2:] if len(marks) >= 2 else [(t0, 0)] + marks
tflops = (late[-1][1] - late[0][1]) * 2 * N**3 / max(late[-1][0] - late[0][0], 1e-9) / 1e12

bad = False
for idx in sorted(max_sm):  # nvidia-smi indices (may differ from torch's device order)
    s = [r for r in samples if r[0] == idx and len(r) == len(FIELDS)]
    s = s[len(s) // 2:]
    clk = [c for c in (num(r[2]) for r in s) if c is not None]
    med = statistics.median(clk) if clk else None
    pw = statistics.median([p for p in (num(r[3]) for r in s) if p is not None] or [0])
    temp = max([t for t in (num(r[4]) for r in s) if t is not None] or [0])
    # Fields read "Active" / "Not Active": compare with ==, a substring test matches both.
    slow = {FIELDS[i].split(".")[-1]: sum(r[i] == "Active" for r in s) / max(len(s), 1) for i in SLOW}
    name = s[0][1] if s else "?"
    print(f"GPU{idx} {name}: median sm {med or '?'}/{max_sm[idx] or '?'} MHz, {pw:.0f} W, max {temp:.0f} C; "
          + ", ".join(f"{k} {v:.0%}" for k, v in slow.items()))
    if not s:
        print("  WARNING: no nvidia-smi samples for this GPU")
    if med and max_sm[idx] and med < 0.5 * max_sm[idx]:
        print("  FAIL: median SM clock below half of clocks.max.sm (clocks locked or throttled)")
        bad = True
    if any(v > 0.2 for v in slow.values()):
        print("  FAIL: hardware/thermal slowdown active in more than 20% of samples")
        bad = True

print(f"bf16 matmul: {tflops:.0f} TFLOPS per GPU (second half; the slowest GPU gates)")
if args.min_tflops and tflops < args.min_tflops:
    print(f"  FAIL: below --min-tflops {args.min_tflops:g}")
    bad = True
if bad:
    sys.exit(3)
pathlib.Path.home().joinpath(".vast_gpu_ok").write_text(f"{tflops:.1f}\n")
print("GPU check passed.")
