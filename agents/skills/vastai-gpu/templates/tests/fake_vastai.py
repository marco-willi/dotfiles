#!/usr/bin/env python3
# vastai-gpu skill template v2
"""A fake `vastai` CLI for the template tests: state in the JSON file $FAKE_VAST.

State: {"offers": [...], "instances": [...], "create_status": {"<offer>": "exited"},
        "next_id": 1000, "calls": [...], "destroyed": [...]}
Supports: search offers, show instances, show instance, create instance, destroy instance, ssh-url.
"""

import json
import os
import sys
import time

path = os.environ["FAKE_VAST"]
st = json.load(open(path))
args = sys.argv[1:]
if "--api-key" in args:
    i = args.index("--api-key")
    del args[i:i + 2]
st.setdefault("calls", []).append(" ".join(args))


def out(obj):
    sys.stdout.write(json.dumps(obj) + "\n")


def save():
    json.dump(st, open(path, "w"))


def find(i):
    return next((r for r in st.get("instances", []) if str(r["id"]) == str(i)), None)


rc = 0
cmd = args[:2]
if cmd == ["search", "offers"]:
    out(st.get("offers", []))
elif cmd == ["show", "instances"]:
    out(st.get("instances", []))
elif cmd == ["show", "instance"]:
    r = find(args[2])
    if r is None:
        sys.stderr.write("instance not found\n")
        rc = 1
    else:
        out(r)
elif cmd == ["create", "instance"]:
    offer = args[2]
    o = next((x for x in st.get("offers", []) if str(x["id"]) == offer), {})
    nid = st.get("next_id", 1000)
    st["next_id"] = nid + 1
    label = args[args.index("--label") + 1] if "--label" in args else None
    st.setdefault("instances", []).append({
        "id": nid, "label": label, "actual_status": st.get("create_status", {}).get(offer, "running"),
        "machine_id": o.get("machine_id"), "host_id": o.get("host_id"), "gpu_name": o.get("gpu_name"),
        "dph_total": o.get("dph_total", 0.5), "start_date": time.time() - 600, "geolocation": "XX",
    })
    out({"success": True, "new_contract": nid})
elif cmd == ["destroy", "instance"]:
    r = find(args[2])
    if r is None:
        rc = 1
    else:
        st["instances"].remove(r)
        st.setdefault("destroyed", []).append(r["id"])
elif args[:1] == ["ssh-url"]:
    sys.stdout.write("ssh://root@127.0.0.1:2222\n")
else:
    sys.stderr.write(f"fake vastai: unsupported {args}\n")
    rc = 2
save()
sys.exit(rc)
