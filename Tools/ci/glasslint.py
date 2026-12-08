#!/usr/bin/env python3
"""Fails the build when a screen's glass isn't Apple's standard glass, or when glass sits on glass.

Apple's guidance (Adopting Liquid Glass): use the system's glass and let it decide how it looks; don't
add custom tints, blurs or backgrounds to it; don't put glass on glass. So:
  - no tint on glass (.tint(...) on a Glass, tintColor on a UIGlassEffect) and no blur materials
  - one corner size per kind of surface (UIK.bar / UIK.panel), no shadows on glass
  - no glass inside glass: a glass button, glass effect or glass panel inside a view that is itself glass
    (a bar, a panel, a popover — popovers are glass) is reported. Use plain, .bordered or .borderedProminent
    buttons and .fieldBG() fills inside glass instead.
Run from the repo root: python3 Tools/ci/glasslint.py"""
import re, sys, pathlib

rules = [
    (r"Glass\.\w+(\.interactive\(\))?\.tint\(|\.regular\.tint\(", "tinted glass: use Apple's plain glass"),
    (r"UIK\.tint|tintColor\s*=\s*UIColor\(UIK", "the old app tint: use Apple's plain glass"),
    (r"\b(ultraThin|thin|regular|thick|ultraThick)Material\b|UIBlurEffect", "a blur material: use the system glass"),
    (r"\.glassRect\(\s*\d", "a one-off corner size: use UIK.panel / UIK.bar"),
    (r"\.shadow\(", None),   # checked below: no shadows on glass
]
GLASS = re.compile(r"\.glassEffect\(|\.glassRect\(|\.glass\(\s*(Capsule|Circle|RoundedRectangle)|\.buttonStyle\(\s*\.glass(Prominent)?\b")
# presentations whose content is its own surface (a sheet or a cover is not glass on the view below it)
SEPARATE = re.compile(r"\.(sheet|fullScreenCover|confirmationDialog|alert|contextMenu|fileImporter|photosPicker)\s*\(")
POPOVER = re.compile(r"\.popover\s*\(")
allowed = {"UI/Theme.swift"}            # where the one glass is defined

def match_back(text, i, close, open_):
    """index of the bracket that opens the one closing at i"""
    d = 0
    while i >= 0:
        c = text[i]
        if c == close: d += 1
        elif c == open_:
            d -= 1
            if d == 0: return i
        i -= 1
    return -1

def strip(text):
    """blank out comments and string contents (keeping positions) so brackets in them don't count"""
    out, i, n = list(text), 0, len(text)
    while i < n:
        if text.startswith("//", i):
            j = text.find("\n", i); j = n if j < 0 else j
            for k in range(i, j): out[k] = " "
            i = j
        elif text[i] == '"':
            j = i + 1
            while j < n and text[j] != '"' and text[j] != "\n":
                if text[j] == "\\": j += 1
                j += 1
            for k in range(i + 1, min(j, n)): out[k] = " "
            i = j + 1
        else: i += 1
    return "".join(out)

def subject(code, pos):
    """the span of the view a modifier at pos applies to: walks back over the modifier chain to the view's
    opening, returning (start, end) of everything the modifier wraps"""
    i = pos - 1
    start = pos
    while i >= 0:
        while i >= 0 and code[i] in " \t\n": i -= 1
        if i < 0: break
        c = code[i]
        if c == "}":
            o = match_back(code, i, "}", "{")
            if o < 0: break
            start = o; i = o - 1
            continue
        if c == ")":
            o = match_back(code, i, ")", "(")
            if o < 0: break
            start = o; i = o - 1
            continue
        if c.isalnum() or c == "_":
            j = i
            while j >= 0 and (code[j].isalnum() or code[j] in "_"): j -= 1
            word = code[j + 1:i + 1]
            start = j + 1; i = j
            # a chain keeps going through ".name", "label:" (Button { } label: { }), or a type name
            k = i
            while k >= 0 and code[k] in " \t\n": k -= 1
            if k >= 0 and code[k] == ".": i = k - 1; continue
            break
        if c == ":":                       # "label:" between two closures: Button { } label: { }
            j = i - 1
            while j >= 0 and (code[j].isalnum() or code[j] == "_"): j -= 1
            if code[j + 1:i].strip() in ("label", "content", "currentValueLabel", "minimumValueLabel", "maximumValueLabel"):
                i = j
                while i >= 0 and code[i] in " \t\n": i -= 1
                continue
            break
        if c == ".": i -= 1; continue
        break
    return start, pos

bad = []
root = pathlib.Path("SuperiorNotes")
files = {}          # rel -> (code, marks, spans, seps)
structs = {}        # name -> (rel, start, end)
for f in sorted(root.rglob("*.swift")):
    rel = str(f.relative_to(root))
    if rel in allowed: continue
    raw = f.read_text()
    lines = raw.splitlines()
    for n, line in enumerate(lines, 1):
        code = line.split("//")[0]
        for pat, msg in rules:
            if not re.search(pat, code): continue
            if msg is None:
                near = "\n".join(lines[max(0, n - 4):n + 3])
                if re.search(r"glass|Glass", near): bad.append(f"{rel}:{n}: shadow on glass")
            else:
                bad.append(f"{rel}:{n}: {msg}")
    # glass inside glass
    code = strip(raw)
    marks = [m.start() for m in GLASS.finditer(code)]
    pops = []
    for m in POPOVER.finditer(code):
        o = code.find("{", m.end())
        if o < 0: continue
        # the popover's content closure: the first "{" after its arguments' ")"
        d, j = 0, o
        while j < len(code):
            if code[j] == "{": d += 1
            elif code[j] == "}":
                d -= 1
                if d == 0: break
            j += 1
        pops.append((o, j))
    seps = []
    for m in SEPARATE.finditer(code):
        o = code.find("{", m.end())
        if o < 0: continue
        d, j = 0, o
        while j < len(code):
            if code[j] == "{": d += 1
            elif code[j] == "}":
                d -= 1
                if d == 0: break
            j += 1
        seps.append((o, j))
    spans = []
    for p in marks:
        s, e = subject(code, p)
        if s < e: spans.append((s, e, p))
    spans += [(o, j, o) for o, j in pops]       # a popover's content sits on the popover's glass
    def inside_sep(pos, outer):
        return any(o <= pos <= j and not (o <= outer[0] <= j) for o, j in seps)
    files[rel] = (code, marks, spans, seps)
    for m in re.finditer(r"\bstruct\s+([A-Z]\w*)[^{]*:\s*View\b[^{]*\{", code):
        o = m.end() - 1; d, j = 0, o
        while j < len(code):
            if code[j] == "{": d += 1
            elif code[j] == "}":
                d -= 1
                if d == 0: break
            j += 1
        structs[m.group(1)] = (rel, o, j)
    for p in marks:
        for s, e, owner in spans:
            if owner == p or not (s < p < e): continue
            if inside_sep(p, (s, e)): continue
            # a GlassEffectContainer groups siblings; that's not nesting
            ln = code[:p].count("\n") + 1
            bad.append(f"{rel}:{ln}: glass inside glass (line {code[:owner].count(chr(10)) + 1} is already glass)")
            break
# views shown on glass (inside a glass bar or panel, or in a popover), followed through the views they use:
# glass anywhere in their own body is glass on glass too
def used(code, a, b, seps):
    out = set()
    for m in re.finditer(r"\b([A-Z]\w*)\s*\(", code[a:b]):
        pos = a + m.start()
        if any(o <= pos <= j for o, j in seps): continue
        if m.group(1) in structs: out.add(m.group(1))
    return out
on_glass, why = set(), {}
for rel, (code, marks, spans, seps) in files.items():
    for s0, e0, owner in spans:
        for n in used(code, s0, e0, seps):
            if n not in on_glass: on_glass.add(n); why[n] = f"{rel}:{code[:owner].count(chr(10)) + 1}"
changed = True
while changed:
    changed = False
    for n in list(on_glass):
        rel, a, b = structs[n]
        code, marks, spans, seps = files[rel]
        for k in used(code, a, b, seps):
            if k not in on_glass: on_glass.add(k); why[k] = why[n]; changed = True
for n in sorted(on_glass):
    rel, a, b = structs[n]
    code, marks, spans, seps = files[rel]
    for p in marks:
        if a < p < b and not any(o <= p <= j for o, j in seps):
            bad.append(f"{rel}:{code[:p].count(chr(10)) + 1}: glass inside glass ({n} is shown on glass at {why[n]})")
if bad:
    print("Glass check failed — Apple's standard glass only, and never glass on glass:"); print("\n".join(sorted(set(bad)))); sys.exit(1)
print("Glass check passed")
