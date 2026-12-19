#!/usr/bin/env python3
"""Prints "<runtime id> <device type id>": the first of the given iPad names (or name prefixes) that an
installed iPadOS 26+ simulator can run, trying the newest runtime first. The newest runtime drops older
iPads (the M1 iPad Air 5 among them), so the M1 models come first and still run on an older iPadOS 26
runtime when the build Mac has one; otherwise the nearest newer iPad with the same screen size.
  pickdev.py "iPad Air (5th generation)" "iPad Air 11-inch" ...
  pickdev.py --list        every runtime and the iPads it runs
  pickdev.py --oldest ...  the oldest iPadOS 26+ runtime first (what older iPads run)"""
import json, subprocess, sys
rts = [r for r in json.loads(subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
       if r["platform"] == "iOS" and r["isAvailable"] and int(r["version"].split(".")[0]) >= 26]
rts.sort(key=lambda r: [int(x) for x in r["version"].split(".")], reverse="--oldest" not in sys.argv)
args = [a for a in sys.argv[1:] if not a.startswith("--")]
if "--list" in sys.argv:
    for r in rts:
        print(r["name"] + ": " + ", ".join(d["name"] for d in r.get("supportedDeviceTypes", []) if d["name"].startswith("iPad")))
    sys.exit()
for want in args:
    for r in rts:
        sup = [(d["name"], d["identifier"]) for d in r.get("supportedDeviceTypes", [])]
        hits = [i for n, i in sup if n == want] or [i for n, i in sup if n.startswith(want)]
        if hits:
            print(r["identifier"], hits[-1]); sys.exit()
