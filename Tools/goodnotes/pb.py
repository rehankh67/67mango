import sys
def varint(b, i):
    r = s = 0
    while True:
        c = b[i]; i += 1; r |= (c & 0x7f) << s; s += 7
        if c < 0x80: return r, i
def parse(b, depth=0, maxd=6):
    """Try to parse b as a protobuf message; return list of (field, wiretype, value) or None."""
    out = []; i = 0
    try:
        while i < len(b):
            k, i = varint(b, i); f, w = k >> 3, k & 7
            if f == 0: return None
            if w == 0: v, i = varint(b, i)
            elif w == 1: v = b[i:i+8]; i += 8
            elif w == 5: v = b[i:i+4]; i += 4
            elif w == 2:
                n, i = varint(b, i); v = b[i:i+n]; i += n
            else: return None
            if i > len(b): return None
            out.append((f, w, v))
        return out
    except IndexError: return None
def show(b, ind=0, maxd=7, lim=40):
    m = parse(b)
    if m is None: return False
    for n, (f, w, v) in enumerate(m):
        if n >= lim: print(" " * ind + f"... {len(m)-lim} more"); break
        p = " " * ind + f"{f}:"
        if w == 0: print(p, "varint", v)
        elif w == 5:
            import struct; print(p, "f32", struct.unpack('<f', v)[0], v.hex())
        elif w == 1:
            import struct; print(p, "f64", struct.unpack('<d', v)[0])
        else:
            txt = None
            try:
                t = v.decode('utf-8')
                if t.isprintable() and len(t) > 0: txt = t
            except: pass
            if txt is not None and len(v) < 120: print(p, "str", repr(txt)); continue
            print(p, f"bytes[{len(v)}]")
            if ind // 2 < maxd and len(v) > 1:
                if not show(v, ind + 2, maxd, lim): print(" " * (ind+2) + v[:48].hex())
    return True
def records(b):
    """length-prefixed records"""
    i = 0; out = []
    while i < len(b):
        n, i = varint(b, i); out.append(b[i:i+n]); i += n
    return out
if __name__ == "__main__":
    b = open(sys.argv[1], 'rb').read()
    mode = sys.argv[2] if len(sys.argv) > 2 else 'rec'
    if mode == 'rec':
        rs = records(b); print(len(rs), "records", [len(r) for r in rs[:20]])
        for j, r in enumerate(rs[:int(sys.argv[3]) if len(sys.argv) > 3 else 3]):
            print(f"--- record {j} ({len(r)})"); show(r)
    else: show(b)
