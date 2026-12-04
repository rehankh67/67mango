import struct, sys
from pb import parse, records, varint
def lz4_block(src, out_size):
    dst = bytearray(); i = 0
    while i < len(src):
        tok = src[i]; i += 1
        lit = tok >> 4
        if lit == 15:
            while True:
                b = src[i]; i += 1; lit += b
                if b != 255: break
        dst += src[i:i+lit]; i += lit
        if i >= len(src): break
        off = src[i] | (src[i+1] << 8); i += 2
        ml = tok & 15
        if ml == 15:
            while True:
                b = src[i]; i += 1; ml += b
                if b != 255: break
        ml += 4
        start = len(dst) - off
        for k in range(ml): dst.append(dst[start + k])
    return bytes(dst)
def apple_lz4(b):
    """Apple Compression framework LZ4 stream: blocks 'bv41'(raw,len,data) / 'bv4-'(raw) ... 'bv4$'."""
    out = bytearray(); i = 0
    while i + 4 <= len(b):
        m = b[i:i+4]; i += 4
        if m == b'bv41':
            raw, n = struct.unpack_from('<II', b, i); i += 8
            out += lz4_block(b[i:i+n], raw); i += n
        elif m == b'bv4-':
            raw, = struct.unpack_from('<I', b, i); i += 4
            out += b[i:i+raw]; i += raw
        elif m == b'bv4$': break
        else: raise ValueError(f"bad magic {m!r} at {i-4}")
    return bytes(out)

def tpl(raw):
    """GoodNotes typed tuple: 'tpl\\0', u32 size, signature, values. v=u16, u=4 bytes (float here),
    f=float32, A(x)=u32 count + items, S(...)=struct."""
    assert raw[:4] == b'tpl\0', raw[:8]
    end = raw.index(b'\0', 8); sig = raw[8:end].decode(); i = end + 1
    def items(s, j):
        out = []; k = 0
        while k < len(s):
            c = s[k]
            if c in 'AS':
                d = 0; m = k + 1
                while True:
                    if s[m] == '(': d += 1
                    elif s[m] == ')':
                        d -= 1
                        if d == 0: break
                    m += 1
                out.append((c, s[k + 2:m])); k = m + 1
            else: out.append((c, None)); k += 1
        return out
    def read(t, sub):
        nonlocal i
        if t == 'v': v = struct.unpack_from('<H', raw, i)[0]; i += 2; return v
        if t in 'uf': v = struct.unpack_from('<f', raw, i)[0]; i += 4; return v
        if t == 'S': return tuple(read(a, b) for a, b in items(sub, 0))
        if t == 'A':
            n = struct.unpack_from('<I', raw, i)[0]; i += 4
            ts = items(sub, 0)
            return [tuple(read(a, b) for a, b in ts) if len(ts) > 1 else read(*ts[0]) for _ in range(n)]
        raise ValueError(t)
    vals = [read(a, b) for a, b in items(sig, 0)]
    return sig, vals, i, len(raw)

def strokes(notes_path):
    b = open(notes_path, 'rb').read()
    out = []
    for r in records(b):
        m = parse(r)
        if not m: continue
        for f, w, v in m:
            if f != 7: continue
            im = parse(v)
            if not im: continue
            d = {}
            for ff, ww, vv in im: d.setdefault(ff, []).append((ww, vv))
            if 2 not in d: continue
            try: raw = apple_lz4(d[2][0][1])
            except Exception as e: continue
            if raw[:4] != b'tpl\0': continue
            sig, vals, used, total = tpl(raw)
            col = (0, 0, 0, 1)
            if 4 in d:
                cm = parse(d[4][0][1]) or []
                cd = {ff: struct.unpack('<f', vv)[0] for ff, ww, vv in cm if ww == 5}
                col = (cd.get(1, 0), cd.get(2, 0), cd.get(3, 0), cd.get(4, 1))
            out.append(dict(sig=sig, vals=vals, color=col, fields=sorted(d), id=d[1][0][1].decode() if 1 in d else None))
    return out
