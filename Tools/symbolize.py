#!/usr/bin/env python3
"""Names the app's functions in a performance recording (Report -> Record 1 minute).

TestFlight builds carry no function names, so the recording lists the app's code as app@0x<function start>
(unslid addresses). This swaps each one for its name, from that build's dSYM (CI artifact dsym-<build number>).

    python3 Tools/symbolize.py recording.txt path/to/dSYMs > named.txt
"""
import os, re, subprocess, sys

def dwarf(path):
    if os.path.isfile(path):
        return path
    for root, _, files in os.walk(path):
        if root.endswith("Contents/Resources/DWARF") and "SuperiorNotes" in files:
            return os.path.join(root, "SuperiorNotes")
    sys.exit("No SuperiorNotes DWARF file under " + path)

def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    text = open(sys.argv[1], encoding="utf-8").read()
    obj = dwarf(sys.argv[2])
    addrs = sorted(set(re.findall(r"app@(0x[0-9a-f]+)", text)))
    if not addrs:
        sys.stdout.write(text)
        return
    out = subprocess.run(["llvm-symbolizer", "--obj=" + obj, "-C", "--no-inlines", "--functions=linkage"],
                         input="\n".join(addrs), capture_output=True, text=True).stdout
    # llvm-symbolizer prints a name line and a file:line line per address, then a blank line
    blocks = [b.splitlines() for b in out.strip().split("\n\n")]
    names = {}
    for a, b in zip(addrs, blocks):
        n = b[0] if b else "??"
        if n == "??":
            continue
        for p in ("SuperiorNotes.", "Swift.", "__C.", "SwiftUI.", "Foundation.", "CoreGraphics."):
            n = n.replace(p, "")
        names[a] = n if len(n) <= 150 else n[:150] + "…"
    sys.stdout.write(re.sub(r"app@(0x[0-9a-f]+)", lambda m: names.get(m.group(1), m.group(0)), text))

if __name__ == "__main__":
    main()
