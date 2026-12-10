#!/usr/bin/env python3
# vastai-gpu skill template v2
"""Host record: remember vast.ai machines and hosts that failed, so list_offers.sh hides them.

Usage (LOCAL, stdlib only):
    vastai show instance <id> --raw | hosts.py record --step <step> [--detail TEXT] [--instance ID]
    hosts.py show                                  blocked machines/hosts and why, known-good ones
    hosts.py block   (--machine ID | --host ID) [--reason TEXT]
    hosts.py unblock (--machine ID | --host ID)
list_offers.sh imports it (load, blocked, good). The scripts record failures themselves
(_common.sh vast_record); `record` by hand is rarely needed.

File: VAST_HOSTS_FILE (default ~/.local/state/vast/hosts.jsonl), one JSON object per line, shared by
all projects on this machine: it fills faster that way. Window: VAST_BLOCK_DAYS (default 45).

Blocking rules, over the records inside the window and after the last `unblock` of that id:
    machine  one failure at a HARD step, or two at a NET step (one network blip is not enough)
    host     one `power` failure (the offer passed the advertised-power filter: the host
             misreports), a manual block, or HARD/NET failures on two different machines
SOFT steps (env, prefetch: slow builds are often our own dependencies) and `ok` never block.
Unknown step names count as NET.
"""

import argparse
import json
import os
import sys
import time
from collections import defaultdict
from pathlib import Path

HARD = {"start", "power", "burn", "throttle", "block"}
NET = {"ssh", "link", "hf", "sync", "tools"}
SOFT = {"env", "prefetch", "ok", "unblock"}


def path():
    return Path(os.environ.get("VAST_HOSTS_FILE") or Path.home() / ".local/state/vast/hosts.jsonl")


def window_s():
    return float(os.environ.get("VAST_BLOCK_DAYS", "45")) * 86400


def load(now=None):
    """Records inside the window, oldest first. A broken line is skipped, not fatal."""
    p, now = path(), now or time.time()
    if not p.exists():
        return []
    out = []
    for line in p.read_text(encoding="utf-8").splitlines():
        try:
            r = json.loads(line)
        except ValueError:
            continue
        if now - float(r.get("ts", 0)) <= window_s():
            out.append(r)
    return out  # file order: appended in time order, which unblock relies on


def append(rec):
    p = path()
    p.parent.mkdir(parents=True, exist_ok=True)
    rec = {"ts": time.time(), "time": time.strftime("%Y-%m-%d %H:%M"), **rec}
    for k in ("machine_id", "host_id", "instance_id"):
        if rec.get(k) is not None:
            rec[k] = str(rec[k])
    with p.open("a", encoding="utf-8") as f:
        f.write(json.dumps(rec) + "\n")
    return rec


def _after_unblock(recs, key):
    """Drop each id's records from before its last unblock (key: machine_id or host_id)."""
    last = {}
    for n, r in enumerate(recs):
        if r.get("step") == "unblock" and r.get(key):
            last[r[key]] = n
    return [r for n, r in enumerate(recs) if r.get(key) and n > last.get(r[key], -1)]


def blocked(recs):
    """({machine_id: reason}, {host_id: reason})"""
    machines = {}
    hard, net = defaultdict(list), defaultdict(list)
    for r in _after_unblock(recs, "machine_id"):
        step = r.get("step", "?")
        if step in SOFT:
            continue
        (hard if step in HARD else net)[r["machine_id"]].append(r)
    for m, rs in hard.items():
        machines[m] = f"{rs[-1]['step']}: {rs[-1].get('detail', '')}".strip(": ")
    for m, rs in net.items():
        if m not in machines and len(rs) >= 2:
            machines[m] = f"{len(rs)}x {rs[-1]['step']}: {rs[-1].get('detail', '')}".strip(": ")

    hosts = {}
    failed_machines = defaultdict(set)
    for r in _after_unblock(recs, "host_id"):
        step = r.get("step", "?")
        if step in SOFT:
            continue
        h = r["host_id"]
        if step == "power":
            hosts.setdefault(h, f"power limit below advertised (machine {r.get('machine_id')})")
        elif step == "block" and not r.get("machine_id"):
            hosts.setdefault(h, f"blocked by hand: {r.get('detail', '')}".rstrip(": "))
        if r.get("machine_id"):
            failed_machines[h].add(r["machine_id"])
    for h, ms in failed_machines.items():
        if len(ms) >= 2:
            hosts.setdefault(h, f"failures on {len(ms)} machines ({', '.join(sorted(ms))})")
    return machines, hosts


def good(recs):
    """(machine ids, host ids) with a finished prepare (`ok`) inside the window."""
    oks = [r for r in recs if r.get("step") == "ok"]
    return {r["machine_id"] for r in oks if r.get("machine_id")}, {r["host_id"] for r in oks if r.get("host_id")}


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    rec = sub.add_parser("record", help="instance JSON on stdin")
    rec.add_argument("--step", required=True)
    rec.add_argument("--detail", default="")
    rec.add_argument("--instance", default=None)
    sub.add_parser("show")
    for name in ("block", "unblock"):
        p = sub.add_parser(name)
        g = p.add_mutually_exclusive_group(required=True)
        g.add_argument("--machine")
        g.add_argument("--host")
        if name == "block":
            p.add_argument("--reason", default="")
    a = ap.parse_args()

    if a.cmd == "record":
        i = json.load(sys.stdin)
        i = i.get("instances", i) if isinstance(i, dict) else i
        if isinstance(i, list):
            i = i[0] if i else {}
        r = append({
            "step": a.step, "detail": a.detail, "instance_id": a.instance or i.get("id"),
            "machine_id": i.get("machine_id"), "host_id": i.get("host_id"),
            "gpu": i.get("gpu_name"), "advertised_w": i.get("gpu_max_power"),
            "geo": i.get("geolocation"), "dph": i.get("dph_total"),
        })
        print(f"host record: {r['step']} for machine {r['machine_id']} / host {r['host_id']} ({path()})")
    elif a.cmd in ("block", "unblock"):
        r = append({"step": a.cmd, "detail": getattr(a, "reason", ""),
                    "machine_id": a.machine, "host_id": a.host})
        print(f"{a.cmd}: machine {a.machine}" if a.machine else f"{a.cmd}: host {a.host}")
    else:
        recs = load()
        bm, bh = blocked(recs)
        gm, gh = good(recs)
        print(f"{path()}: {len(recs)} records in the last {window_s() / 86400:.0f} days")
        print(f"blocked machines ({len(bm)}):")
        for m, why in sorted(bm.items()):
            print(f"  {m:>8}  {why}")
        print(f"blocked hosts ({len(bh)}):")
        for h, why in sorted(bh.items()):
            print(f"  {h:>8}  {why}")
        print(f"known-good: {len(gm)} machines, {len(gh)} hosts")
        print("last records:")
        for r in recs[-10:]:
            print(f"  {r.get('time', '?')}  {r.get('step', '?'):<9} machine {r.get('machine_id')} "
                  f"host {r.get('host_id')}  {r.get('detail', '')}")


if __name__ == "__main__":
    main()
