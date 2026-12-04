"""GoodNotes backup (.zip of .goodnotes files) -> Superior Notes .snote packages, ink kept editable.

What the .goodnotes format turned out to be (worked out from this backup):
  zip with index.events.pb (length-prefixed protobuf event log: pages, paper/background, attachments),
  notes/<page uuid + 1> (one per page: element records), attachments/<id> (PDF backgrounds, images).
  Strokes: protobuf -> field 2 = Apple LZ4 ('bv41' blocks) -> 'tpl' typed tuple.
"""
import io, json, os, re, shutil, struct, subprocess, sys, tempfile, uuid, zipfile, datetime
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pb import parse, records
from gn import apple_lz4, tpl
import pikepdf

PW = 800.0                          # Superior Notes page width
MAIN = 'vuA(v)A(S(uu))A(S(uuuu))vA(f)'
NEW = 'vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))A(S(uu))A(v)A(S(uu))A(S(uuuu))A(u)'

def uid():
    import random, string
    return ''.join(random.choice(string.ascii_lowercase + string.digits) for _ in range(12))

def fields(b):
    d = {}
    for f, w, v in parse(b) or []: d.setdefault(f, []).append(v)
    return d

def f32s(b):
    return {f: struct.unpack('<f', v)[0] for f, w, v in parse(b) or [] if w == 5}

def hexcol(r, g, b):
    c = lambda x: max(0, min(255, int(round(x * 255))))
    return '#%02x%02x%02x' % (c(r), c(g), c(b))

def notes_id(pid):
    return str(uuid.UUID(int=(uuid.UUID(pid).int + 1) % (1 << 128))).upper()

def read_events(path):
    pages, papers, atts, title = {}, {}, {}, None
    for r in records(open(path, 'rb').read()):
        m = parse(r)
        if not m: continue
        k = m[-1][0]; d = fields(m[-1][2])
        g = lambda f: d[f][0] if f in d else None
        try:
            if k == 54 and g(2):
                key = (fields(g(4)).get(1, [b''])[0]).decode() if g(4) else ''
                paper = (fields(g(3)).get(1, [b''])[0]).decode() if g(3) else None
                pages[g(2).decode()] = dict(key=key, id=g(2).decode(), paper=paper)
            elif k == 2 and g(2):
                sz = f32s(g(8)) if g(8) else {}
                papers[g(2).decode()] = dict(att=g(4).decode() if g(4) else None, n=g(5) or 1,
                                             W=sz.get(1, 1122.0), H=sz.get(2, 1452.0))
            elif k == 6 and g(1):
                atts[g(1).decode()] = (g(2) or g(1)).decode()
            elif k == 30 and g(2):
                title = fields(g(2)).get(1, [b''])[0].decode()
        except Exception:
            continue
    return sorted(pages.values(), key=lambda p: p['key']), papers, atts, title

def stroke_from(vals, sig, color, s):
    """-> Superior Notes stroke dict, or None. s = page scale (800 / GoodNotes page width)."""
    r, g, b, a = color
    if sig == MAIN:
        if not vals[3]: return None
        pts = [vals[3][0]] + [q for seg in vals[4] for q in ((seg[0], seg[1]), (seg[2], seg[3]))]
        widths = None; w = vals[1]
    elif sig == NEW:
        if vals[3]:
            st = vals[3][0]
            pts = [(st[0], st[1])]; widths = [st[2]]
            for seg in vals[4]:
                pts += [(seg[1], seg[2]), (seg[6], seg[7])]; widths += [seg[3], seg[8]]
        elif vals[5]:
            pts = [vals[5][0]] + [q for seg in vals[6] for q in ((seg[0], seg[1]), (seg[2], seg[3]))]; widths = None
        else: return None
        w = vals[1]
    else:
        return None
    pts = [(x, y) for x, y in pts if x == x and y == y]          # drop NaN
    if not pts: return None
    hl = a < 0.99 and w >= 8
    flat = []
    if widths and len(widths) == len(pts) and max(widths) > 0:
        mean = sum(widths) / len(widths)
        w = mean
        for (x, y), wi in zip(pts, widths):
            # Superior Notes width = w * (0.35 + 0.9 p): solve for p so each point keeps its width
            p = max(0.0, min(1.0, (wi / mean - 0.35) / 0.9))
            flat += [round(x * s, 2), round(y * s, 2), round(p, 3)]
    else:
        for x, y in pts: flat += [round(x * s, 2), round(y * s, 2), 0.722]   # 0.722 -> exactly the stroke width
    if len(flat) == 3: flat += [flat[0] + 0.01, flat[1] + 0.01, flat[2]]     # a dot
    st = dict(id=uid(), tool='hl' if hl else 'pen', color=hexcol(r, g, b), w=round(max(0.3, w * s), 3), pts=flat)
    if hl: st['cap'] = 'round'
    elif a < 0.99: st['op'] = round(a, 3)
    return st

def shape_strokes(vals, color, s):
    """The rare vector-shape format (snapped lines/arrows): xy pairs in vals[4], broken at (0,0) or big jumps."""
    a = vals[4] if len(vals) > 4 and isinstance(vals[4], list) else []
    out, cur, prev = [], [], None
    for i in range(0, len(a) - 1, 2):
        x, y = a[i], a[i + 1]
        if (abs(x) < 1e-3 and abs(y) < 1e-3) or x != x or y != y:
            if len(cur) > 1: out.append(cur)
            cur, prev = [], None; continue
        if prev and abs(x - prev[0]) + abs(y - prev[1]) > 400:
            if len(cur) > 1: out.append(cur)
            cur = []
        cur.append((x, y)); prev = (x, y)
    if len(cur) > 1: out.append(cur)
    res = []
    for line in out:
        flat = []
        for x, y in line: flat += [round(x * s, 2), round(y * s, 2), 0.722]
        res.append(dict(id=uid(), tool='pen', color=hexcol(*color[:3]), w=round(max(0.3, (vals[1] or 2) * s), 3), pts=flat))
    return res

def text_of(blob):
    try: raw = apple_lz4(blob)
    except Exception: raw = blob
    best = ''
    def walk(b, depth=0):
        nonlocal best
        for f, w, v in parse(b) or []:
            if w != 2: continue
            try:
                t = v.decode('utf-8')
                if len(t) > len(best) and sum(c.isprintable() or c == '\n' for c in t) >= 0.95 * len(t): best = t
            except UnicodeDecodeError: pass
            if depth < 6: walk(v, depth + 1)
    walk(raw)
    return best.strip()

def page_elements(notes_path, s, att_dir, pkg, atts):
    strokes, images, stats = [], [], {'strokes': 0, 'shapes': 0, 'images': 0, 'text': 0, 'skipped': 0}
    if not os.path.exists(notes_path) or not os.path.getsize(notes_path): return strokes, images, stats
    deleted = set()
    data = []
    for r in records(open(notes_path, 'rb').read()):
        m = parse(r)
        if not m: continue
        ks = [x[0] for x in m]
        if 2 in ks and 8 in ks:                          # header record: 3 = deleted
            if 3 in ks: deleted.add(m[0][2])
            continue
        data.append((ks[0], m[0][2]))
    last = {}
    for k, body in data:
        d = fields(body); eid = d.get(1, [b''])[0]
        last[eid] = (k, d)                               # later records replace earlier ones
    for eid, (k, d) in last.items():
        if eid in deleted: continue
        try:
            if k == 7 and 2 in d:
                raw = apple_lz4(d[2][0])
                if not raw.startswith(b'tpl'): stats['skipped'] += 1; continue
                sig, vals, _, _ = tpl(raw)
                c = f32s(d[4][0]) if 4 in d else {}
                color = (c.get(1, 0.0), c.get(2, 0.0), c.get(3, 0.0), c.get(4, 1.0))
                if sig in (MAIN, NEW):
                    st = stroke_from(vals, sig, color, s)
                    if st: strokes.append(st); stats['strokes'] += 1
                elif sig.startswith('vuA(v)A(u)'):
                    ss = shape_strokes(vals, color, s); strokes += ss; stats['shapes'] += len(ss)
                else: stats['skipped'] += 1
            elif k == 1 and 4 in d:                       # picture
                fr = fields(d[2][0]); o = f32s(fr[1][0]); z = f32s(fr[2][0])
                aid = d[4][0].decode(); src = os.path.join(att_dir, atts.get(aid, aid))
                if not os.path.exists(src): stats['skipped'] += 1; continue
                head = open(src, 'rb').read(8)
                ext = '.png' if head[:4] == b'\x89PNG' else '.jpg' if head[:2] == b'\xff\xd8' else None
                if not ext: stats['skipped'] += 1; continue
                name = uid() + ext
                os.makedirs(os.path.join(pkg, 'images'), exist_ok=True)
                shutil.copy(src, os.path.join(pkg, 'images', name))
                images.append(dict(id=uid(), kind='image', x=round(o.get(1, 0) * s, 2), y=round(o.get(2, 0) * s, 2),
                                   w=round(z.get(1, 100) * s, 2), h=round(z.get(2, 100) * s, 2), blob=name))
                stats['images'] += 1
            elif k == 21:                                 # typed text box
                o = f32s(fields(d[20][0])[1][0]) if 20 in d else {}
                box = fields(d[32][0]) if 32 in d else {}
                txt = text_of(fields(box[1][0])[2][0]) if 1 in box and 2 in fields(box[1][0]) else ''
                z = f32s(box[2][0]) if 2 in box else {}
                if txt:
                    images.append(dict(id=uid(), kind='text', x=round(o.get(1, 0) * s, 2), y=round(o.get(2, 0) * s, 2),
                                       w=round(z.get(1, 300) * s, 2), h=round(z.get(2, 40) * s, 2), text=txt, size=round(24 * s, 1)))
                    stats['text'] += 1
            else:
                stats['skipped'] += 1
        except Exception as e:
            stats['skipped'] += 1
    return strokes, images, stats

def convert(gn_path, out_pkg):
    tmp = tempfile.mkdtemp()
    try:
        zipfile.ZipFile(gn_path).extractall(tmp)
        ev = os.path.join(tmp, 'index.events.pb')
        if not os.path.exists(ev): return None
        pages, papers, atts, title = read_events(ev)
        if not pages: return None
        os.makedirs(out_pkg, exist_ok=True)
        att_dir = os.path.join(tmp, 'attachments')
        out_pdf = pikepdf.Pdf.new(); opened = {}
        nb_pages, totals, used_atts = [], {'strokes': 0, 'shapes': 0, 'images': 0, 'text': 0, 'skipped': 0}, set()
        for i, p in enumerate(pages):
            pa = papers.get(p['paper'], {})
            W, H = pa.get('W', 1122.0), pa.get('H', 1452.0)
            s = PW / W
            # background: the PDF page GoodNotes drew under the ink (template paper or a document page)
            src = os.path.join(att_dir, atts.get(pa.get('att'), pa.get('att') or '')) if pa.get('att') else None
            added = False
            if src and os.path.exists(src):
                try:
                    if src not in opened: opened[src] = pikepdf.Pdf.open(src)
                    sp = opened[src]
                    n = int(pa.get('n', 1)) - 1
                    if 0 <= n < len(sp.pages):
                        out_pdf.pages.append(sp.pages[n]); added = True; used_atts.add((src, len(sp.pages)))
                except Exception: pass
            if not added:
                out_pdf.add_blank_page(page_size=(W * 6 / 11, H * 6 / 11))
            strokes, images, st = page_elements(os.path.join(tmp, 'notes', notes_id(p['id'])), s, att_dir, out_pkg, atts)
            for k in totals: totals[k] += st[k]
            nb_pages.append(dict(id=uid(), strokes=strokes, images=images, pdf=i, h=round(PW * H / W, 2), paper='blank'))
        out_pdf.save(os.path.join(out_pkg, 'source.pdf'))
        for f in opened.values(): f.close()
        # a document (homework, handout) rather than notebook paper: shown as a PDF in the library
        is_pdf = any(n > 1 for _, n in used_atts) or len(used_atts) > 1
        nb = dict(paper='blank', pages=nb_pages, isPDF=is_pdf, named=True, index=[], comments=[], marks=[], chat=[], draw=[])
        json.dump(nb, open(os.path.join(out_pkg, 'notebook.json'), 'w'), separators=(',', ':'))
        now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace('+00:00', 'Z')
        json.dump(dict(pages=len(nb_pages), isPDF=is_pdf, created=now), open(os.path.join(out_pkg, 'meta.json'), 'w'))
        # searchable text for document pages, like a normal PDF import
        try:
            texts = []
            for j in range(len(nb_pages)):
                t = subprocess.run(['pdftotext', '-f', str(j + 1), '-l', str(j + 1), '-layout', os.path.join(out_pkg, 'source.pdf'), '-'],
                                   capture_output=True, text=True, timeout=30).stdout
                texts.append(t)
            json.dump(texts, open(os.path.join(out_pkg, 'text.json'), 'w'))
        except Exception: pass
        totals['pages'] = len(nb_pages); totals['isPDF'] = is_pdf
        return totals
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

if __name__ == '__main__':
    src_zip, out_root = sys.argv[1], sys.argv[2]
    work = tempfile.mkdtemp(); z = zipfile.ZipFile(src_zip); z.extractall(work)
    meta = {}
    mp = os.path.join(work, '.goodnotesmeta')
    if os.path.exists(mp):
        for it in json.load(open(mp)).get('items', []): meta[it['path']] = it
    report = []
    for root, dirs, files in os.walk(work):
        for f in sorted(files):
            if not f.endswith('.goodnotes'): continue
            rel = os.path.relpath(os.path.join(root, f), work)
            folder = os.path.dirname(rel)
            name = re.sub(r'[/\\:]', '-', f[:-len('.goodnotes')]).strip() or 'Untitled'
            dest = os.path.join(out_root, folder, name + '.snote')
            try: t = convert(os.path.join(root, f), dest)
            except Exception as e: t = None; print('FAILED', rel, e)
            report.append((rel, t))
            print(('OK ' if t else '-- '), rel, t)
    # folders keep their GoodNotes colour
    for path, it in meta.items():
        d = os.path.join(out_root, path)
        if os.path.isdir(d):
            c = it.get('color', '')
            fm = dict(type='folder')
            if re.fullmatch(r'#?[0-9A-Fa-f]{6}', c): fm['color'] = '#' + c.lstrip('#').lower()
            json.dump(fm, open(os.path.join(d, '.folder.json'), 'w'))
    json.dump(report, open(os.path.join(out_root, '..', 'report.json'), 'w'), indent=1)
