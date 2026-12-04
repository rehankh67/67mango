#!/usr/bin/env python3
"""Fails the build when a screen draws glass, blur or a panel background any way other than the app's
one glass (UIK.tint through Glass.sn / glassRect / glass(...) / popGlass / UIGlass.make).
Run from the repo root: python3 Tools/ci/glasslint.py"""
import re, sys, pathlib
rules = [
    (r"\.glassEffect\(\s*\.(regular|clear|identity)", "plain system glass: use Glass.sn()"),
    (r"\.buttonStyle\(\s*\.glass\s*\)", "plain glass button: use .buttonStyle(.glass(Glass.sn()))"),
    (r"Glass\.regular(?!\.tint\(UIK\.tint\))", "system glass without the app's tint: use Glass.sn()"),
    (r"UIGlassEffect\(\)", "UIKit glass without the tint: use UIGlass.make()"),
    (r"\b(ultraThin|thin|regular|thick|ultraThick)Material\b|\(\s*\.bar\s*\)|UIBlurEffect", "a blur material: use the app's glass"),
    (r"\.glassRect\(\s*\d", "a one-off corner size: use UIK.panel / UIK.bar"),
    (r"\.shadow\(", None),   # checked below: no shadows on glass
]
allowed = {"UI/Theme.swift"}            # where the one glass is defined
bad = []
root = pathlib.Path("SuperiorNotes")
for f in sorted(root.rglob("*.swift")):
    rel = str(f.relative_to(root))
    if rel in allowed: continue
    lines = f.read_text().splitlines()
    for n, line in enumerate(lines, 1):
        code = line.split("//")[0]
        for pat, msg in rules:
            if not re.search(pat, code): continue
            if msg is None:
                # a shadow is only allowed on paper (covers, page previews, swatches, pins, crop handles),
                # never on a line that also draws glass, or within 3 lines of glass
                near = "\n".join(lines[max(0, n - 4):n + 3])
                if re.search(r"glass|Glass", near): bad.append(f"{rel}:{n}: shadow on glass")
            else:
                bad.append(f"{rel}:{n}: {msg}")
    # every popover gets the app's tint
    text = f.read_text()
    for m in re.finditer(r"\.popover\(", text):
        body = text[m.end():m.end() + 900]
        if ".popGlass()" not in body:
            bad.append(f"{rel}:{text[:m.start()].count(chr(10)) + 1}: popover without .popGlass()")
if bad:
    print("Glass check failed — every surface must use the app's one glass:"); print("\n".join(bad)); sys.exit(1)
print("Glass check passed")
