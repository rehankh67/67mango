import Foundation

/// Samsung Notes' .sdocx: a zip with note.note (the note, its typed text), one .page file per page (layers of strokes,
/// shapes, pictures, text boxes) and media/. Records are little-endian frames that say which fields they have.
enum SamsungRead {
    /// A frame: fixed fields, then optional ones picked by bits.
    private struct Frame { var c: Bytes; let flex: Int; let props: Int; var fields: Int
        /// Moves to the optional fields; false when there are none.
        mutating func toFlex() -> Bool { guard flex > 0, flex <= c.b.count else { fields = 0; return false }; c.p = flex; return true }
        func has(_ b: Int) -> Bool { fields >> b & 1 == 1 }
    }
    private struct Style { var col: FColor?, w: Double?, none = false, dash = false, a0 = 0, a1 = 0 }
    private struct Words { var text = [UInt16](), bold = [(Int, Int, Bool)](), ital = [(Int, Int, Bool)](), under = [(Int, Int, Bool)](), col = [(Int, Int, FColor)](), size = [(Int, Int, Double)](), margin = [Double](), inline: [Shape] = [] }
    private final class Shape { var type = 0, rect = (0.0, 0.0, 0.0, 0.0), turn = 0.0, style = Style(), path: [(Int, [(Double, Double)])] = [], fill: FColor?, image: Int?, words: Words?, crop: (Double, Double, Double, Double)?, whole: (Double, Double, Double, Double)? }

    static let dp = 600.0 / 360        // Samsung's text sizes are for a page 360 wide; ours come out 600 points wide

    static func read(_ z: ZipFile) -> FNote? {
        guard let nn = z.names.filter({ ($0 as NSString).lastPathComponent == "note.note" && !$0.hasPrefix("__MACOSX") }).min(by: { $0.count < $1.count }) else { return nil }
        let root = String(nn.dropLast("note.note".count))
        var note = FNote()
        var media: [Int: String] = [:]
        if let d = z.read(root + "media/mediaInfo.dat") { media = mediaInfo(d) }
        let doc = z.read(nn).flatMap { noteFile($0) }
        note.title = doc?.title.map { String(decoding: $0.text, as: UTF16.self).replacingOccurrences(of: "\u{fffc}", with: "").trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        // the pages, in order
        let have = Set(z.names.filter { $0.hasPrefix(root) && $0.hasSuffix(".page") && !$0.dropFirst(root.count).contains("/") }.map { String($0.dropFirst(root.count).dropLast(5)) })
        var order: [String] = []
        if let d = z.read(root + "pageIdInfo.dat") { var c = Bytes(d); if c.skip(32), let n = c.u16() { for _ in 0..<n { guard let s = str(&c), c.skip(32) else { break }; if have.contains(s) { order.append(s) } } } }
        if order.isEmpty { order = have.sorted() }
        func image(_ id: Int?) -> Data? { id.flatMap { media[$0] }.flatMap { z.read(root + "media/" + $0) }.flatMap { Foreign.kind($0) == .other ? nil : $0 } }
        for id in order.prefix(5000) {
            guard let d = z.read("\(root)\(id).page") else { continue }
            page(d, doc?.strings ?? [:], doc?.size ?? (1080, 0), media, { z.read(root + "media/" + $0) }, image, &note)
        }
        if note.pages.isEmpty { var p = FPage(); p.w = 600; p.h = 848; note.pages = [p] }
        // the note's own typed text, above everything, with the pictures put into it under it
        if let b = doc?.body {
            var y = 40.0, i = 0, tall = note.pages[0].h
            let r = runs(b)
            if !r.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let lines = r.map(\.text).joined().components(separatedBy: "\n").reduce(0.0) { $0 + max(1, (Double($1.count) / 62).rounded(.up)) }
                note.pages[0].texts.append(FText(x: 28, y: 30, w: 544, h: lines * 33, runs: r)); y += lines * 33
            }
            for s in b.inline {
                guard let d = image(s.image), s.rect.2 > s.rect.0, s.rect.3 > s.rect.1 else { note.lose("objects in text"); continue }
                let k = 600 / max(1, doc?.size.0 ?? 1080), w = min(544, (s.rect.2 - s.rect.0) * k), h = w * (s.rect.3 - s.rect.1) / (s.rect.2 - s.rect.0)
                while y + h > tall, y > 60 { i += 1; if i >= note.pages.count { var p = FPage(); p.w = 600; p.h = note.pages[0].h; note.pages.append(p) }; y = max(30, y - tall); tall = note.pages[i].h; if h > tall - 60 { break } }
                note.pages[min(i, note.pages.count - 1)].pics.append(FPic(x: 28, y: y, w: w, h: h, data: d)); y += h + 12
            }
        }
        return note
    }

    // MARK: small pieces
    private static func str(_ c: inout Bytes) -> String? { c.u16().flatMap { c.take($0 * 2) }.map { utf16($0) } }
    private static func utf16(_ b: [UInt8]) -> String { String(decoding: units(b), as: UTF16.self) }
    private static func units(_ b: [UInt8]) -> [UInt16] { stride(from: 0, to: b.count - 1, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 } }
    private static func bits(_ c: inout Bytes) -> Int? { c.u8().flatMap { $0 <= 4 ? c.le($0).map(Int.init) : nil } }
    private static func pt(_ c: inout Bytes) -> (Double, Double)? { guard let x = c.f64(), let y = c.f64() else { return nil }; return (x, y) }
    private static func rect(_ c: inout Bytes) -> (Double, Double, Double, Double)? { guard let a = pt(&c), let b = pt(&c) else { return nil }; return (a.0, a.1, b.0, b.1) }
    private static func bgra(_ b: [UInt8]) -> FColor { FColor(Double(b[2]) / 255, Double(b[1]) / 255, Double(b[0]) / 255, Double(b[3]) / 255) }
    private static func frame(_ c: inout Bytes, _ type: Int) -> Frame? {
        let at = c.p
        guard let n = c.u32(), n >= 12 else { return nil }
        c.p = at
        guard let raw = c.take(n) else { return nil }
        var b = Bytes(raw); _ = b.skip(4)
        guard b.u16() == type, let flex = b.u32(), let p = bits(&b), let f = bits(&b) else { return nil }
        return Frame(c: b, flex: flex, props: p, fields: f)
    }
    private static func mediaInfo(_ d: Data) -> [Int: String] {
        let newer = d.suffix(4) == Data("EOFX".utf8); var c = Bytes(Data(d.dropLast(newer ? 4 : 3))), out: [Int: String] = [:]
        if newer { _ = c.skip(4) }
        for _ in 0..<(c.u16() ?? 0) {
            if newer { guard let n = c.u32(), let e = c.take(n) else { break }; var b = Bytes(e); if let id = b.u32(), let s = str(&b) { out[id] = s } }
            else { guard let id = c.u32(), let s = str(&c), c.skip(74) else { break }; out[id] = s }
        }
        return out
    }

    // MARK: the note
    private static func noteFile(_ d: Data) -> (title: Words?, body: Words?, strings: [Int: String], size: (Double, Double))? {
        var c = Bytes(d)
        guard let flex = c.u32(), bits(&c) != nil, let f = bits(&c), c.skip(4), str(&c) != nil, c.skip(4 + 16), let w = c.u32(), let h = c.u32(), c.skip(12),
              let tn = c.u32(), let t = c.take(tn), let bn = c.u32(), let b = c.take(bn) else { return nil }
        var names: [Int: String] = [:]
        if flex > 0, flex < c.b.count {
            c.p = flex
            func has(_ k: Int) -> Bool { f >> k & 1 == 1 }
            var ok = f & ((1 << 10) - 1) & ~0b1011001111 == 0          // only fields whose length is known come before the names
            if ok, has(0) { ok = str(&c) != nil }
            if ok, has(1) { ok = c.skip(8) && str(&c) != nil }
            if ok, has(2) { ok = str(&c) != nil && str(&c) != nil && str(&c) != nil && c.skip(4) }
            if ok, has(3) { ok = c.skip(16) }
            if ok, has(6) { ok = str(&c) != nil }
            if ok, has(7) { ok = c.skip(4) }
            if ok, has(9) { ok = c.skip(12) }
            if ok, has(10), let n = c.u32(), let r = c.take(n) { var q = Bytes(r); for _ in 0..<(q.u16() ?? 0) { guard let k = q.u32(), let s = str(&q) else { break }; names[k] = s } }
        }
        func words(_ b: [UInt8]) -> Words? { var q = Bytes(b); return b.isEmpty ? nil : (object(&q, 2, names, 0) as? Shape)?.words }
        return (words(t), words(b), names, (Double(w), Double(h)))
    }

    // MARK: a page
    private static func page(_ d: Data, _ names: [Int: String], _ size: (Double, Double), _ media: [Int: String], _ file: (String) -> Data?, _ image: (Int?) -> Data?, _ note: inout FNote) {
        var c = Bytes(d)
        guard let end = c.u32(), let flex = c.u32(), bits(&c) != nil, let f = bits(&c), c.skip(4), let w0 = c.u32(), let h0 = c.u32(), c.skip(8), str(&c) != nil, c.skip(8), let ver = c.u32(), end > 0, end <= c.b.count else { note.lose("pages"); return }
        let w = w0 > 15 ? Double(w0) : size.0 > 15 ? size.0 : 1080, h = h0 > 15 ? Double(h0) : size.1 > 15 ? size.1 : w * 1.4142, s = 600 / w
        var p = FPage(); p.w = 600; p.h = min(h * s, 60_000)
        // its paper and the PDF under it
        if flex > 0, flex < end {
            c.p = flex
            func has(_ k: Int) -> Bool { f >> k & 1 == 1 }
            var ok = true
            if has(0) { ok = c.skip(32) }
            if ok, has(1) { for _ in 0..<(c.u16() ?? 0) where ok { ok = str(&c) != nil } }
            if ok, has(2) { ok = str(&c) != nil }
            if ok, has(3) { if let i = c.i32(), i >= 0, let d = image(i) { p.pics.append(FPic(x: 0, y: 0, w: p.w, h: p.h, data: d)) } }
            for k in 4...7 where ok && has(k) { ok = c.skip(4) }
            if ok, has(8) {
                for _ in 0..<(c.u16() ?? 0) {
                    guard let id = c.u32(), let n = c.u32(), ver < 2034 ? c.skip(32) : c.skip(16) else { ok = false; break }
                    if p.pdf == nil, let name = media[id], note.pdfs[name] != nil || (file(name).map { Foreign.kind($0) == .pdf ? { note.pdfs[name] = $0; return true }($0) : false } ?? false) { p.pdf = (name, n) }
                }
            }
            if ok, has(9), let t = c.u32() { p.paper = [1: "lined", 2: "lined", 3: "lined", 4: "grid", 5: "grid", 6: "grid", 7: "dots", 8: "dots", 9: "dots"][t] ?? "blank" }
        }
        c.p = end
        guard let layers = c.u16(), c.skip(2) else { note.pages.append(p); return }
        layer: for _ in 0..<layers {
            let at = c.p
            guard let n = c.u32(), n >= 4 else { break }
            c.p = at
            guard let hb = c.take(n) else { break }
            var q = Bytes(hb); _ = q.skip(8)
            let hidden = (bits(&q) ?? 0) & 1 == 1
            guard let count = c.u32() else { break }
            for _ in 0..<count {
                guard let type = c.u8(), let kids = c.u16(), let len = c.u32(), let body = c.take(len) else { break layer }
                if kids > 0 || hidden || len < 32 { continue }
                var b = Bytes(Array(body.dropLast(32)))
                switch object(&b, type, names, 0) {
                case let k as FInk: p.ink.append(scaled(k, s))
                case let sh as Shape: put(sh, s, image, &p, &note)
                default: note.lose(type == 1 ? "strokes" : type == 11 || type == 21 ? "formulas" : type == 10 ? "recordings" : type == 22 ? "tables" : "objects")
                }
            }
            _ = c.skip(32)
        }
        note.pages.append(p)
    }
    private static func scaled(_ k: FInk, _ s: Double) -> FInk { var k = k; for i in k.pts.indices { k.pts[i] *= s }; return k }

    private static func put(_ h: Shape, _ s: Double, _ image: (Int?) -> Data?, _ p: inout FPage, _ note: inout FNote) {
        let r = h.rect, w = r.2 - r.0, t = r.3 - r.1, turn = h.turn.isFinite ? h.turn : 0
        guard [r.0, r.1, r.2, r.3].allSatisfy(Foreign.ok) else { note.lose("objects"); return }
        if h.type == 3 {
            guard let d = image(h.image), w > 0, t > 0 else { note.lose("pictures"); return }
            // a cropped one comes whole, where its shown part was
            var q = r; if let o = h.whole, h.crop != nil, o.2 > o.0, o.3 > o.1 { q = o }
            p.pics.append(FPic(x: q.0 * s, y: q.1 * s, w: (q.2 - q.0) * s, h: (q.3 - q.1) * s, data: d, turn: turn)); return
        }
        // the outline
        var cur: [Double] = [], start = (0.0, 0.0), closed = false
        let lw = max(0.3, (h.style.w ?? 2)) * s, cx = (r.0 + r.2) / 2, cy = (r.1 + r.3) / 2, line = h.style.col ?? .black, seen = !h.style.none && (h.style.w ?? 2) > 0 && line.a > 0 && (h.style.col != nil || h.style.w != nil)
        func at(_ q: (Double, Double)) -> [Double] { [q.0 * s, q.1 * s, lw] }
        func flush() {
            defer { cur = []; closed = false }
            guard cur.count >= 6, seen || (closed && h.fill != nil) else { return }
            var k = FInk(); k.pts = h.type == 8 ? cur : Foreign.turned(cur, about: cx * s, cy * s, turn * .pi / 180); k.color = seen ? line : h.fill!; k.dash = h.style.dash ? "dash" : nil; k.closed = closed; k.fill = closed ? h.fill : nil
            p.ink.append(k)
        }
        func last() -> (Double, Double) { cur.count >= 3 ? (cur[cur.count - 3] / s, cur[cur.count - 2] / s) : start }
        func curve(_ a: (Double, Double), _ b: (Double, Double), _ e: (Double, Double)) { let l = last(); cur += Foreign.flatten([(l.0 * s, l.1 * s, lw), (e.0 * s, e.1 * s, lw)], [(a.0 * s, a.1 * s, b.0 * s, b.1 * s)]).dropFirst(3) }
        for (kind, q) in h.path where q.allSatisfy({ Foreign.ok($0.0) && Foreign.ok($0.1) }) {
            switch kind {
            case 1: flush(); start = q[0]; cur = at(q[0])
            case 2: if cur.isEmpty { cur = at(start) }; cur += at(q[0])
            case 3: if cur.isEmpty { cur = at(start) }; let l = last(); curve((l.0 + 2 / 3 * (q[0].0 - l.0), l.1 + 2 / 3 * (q[0].1 - l.1)), (q[1].0 + 2 / 3 * (q[0].0 - q[1].0), q[1].1 + 2 / 3 * (q[0].1 - q[1].1)), q[1])
            case 4: if cur.isEmpty { cur = at(start) }; curve(q[0], q[1], q[2])
            case 5:
                let ex = (q[0].0 + q[1].0) / 2, ey = (q[0].1 + q[1].1) / 2, rx = (q[1].0 - q[0].0) / 2, ry = (q[1].1 - q[0].1) / 2, n = max(4, Int(abs(q[2].1) / 6))
                for i in 0...n { let a = (q[2].0 + q[2].1 * Double(i) / Double(n)) * .pi / 180; cur += at((ex + rx * cos(a), ey + ry * sin(a))) }
                if abs(q[2].1) >= 359 { closed = true }
            case 6: if cur.count >= 6 { cur += Array(cur.prefix(3)); closed = true; flush() }
            case 7: flush(); cur = Foreign.ellipse((q[0].0 + q[1].0) / 2 * s, (q[0].1 + q[1].1) / 2 * s, abs(q[1].0 - q[0].0) / 2 * s, abs(q[1].1 - q[0].1) / 2 * s, lw); closed = true; flush()
            default: break
            }
        }
        flush()
        if h.type == 8, seen, let a = p.ink.last, a.pts.count >= 6 {
            func head(_ tip: Int, _ from: Int) {
                let x = a.pts[tip], y = a.pts[tip + 1], ang = atan2(y - a.pts[from + 1], x - a.pts[from]), l = 6 + lw * 3
                var k = FInk(); k.color = line; k.pts = Foreign.lines([(x - l * cos(ang - 0.45), y - l * sin(ang - 0.45)), (x, y), (x - l * cos(ang + 0.45), y - l * sin(ang + 0.45))], lw); p.ink.append(k)
            }
            if h.style.a1 != 0 { head(a.pts.count - 3, max(0, a.pts.count - 6)) }
            if h.style.a0 != 0 { head(0, 3) }
        }
        if let t0 = h.words {
            let m = t0.margin.map { max(0, min(200, $0.isFinite ? $0 : 0)) * dp } + [0, 0, 0, 0], rs = runs(t0)
            if !rs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { p.texts.append(FText(x: r.0 * s + m[0], y: r.1 * s + m[1], w: max(20, w * s - m[0] - m[2]), h: max(10, t * s - m[1] - m[3]), runs: rs)) }
        }
    }
    /// A text cut where its look changes.
    private static func runs(_ w: Words) -> [FRun] {
        let n = w.text.count
        guard n > 0, n < 400_000 else { return [] }
        var b = [Bool](repeating: false, count: n), i = b, u = b, col = [FColor?](repeating: nil, count: n), size = [Double](repeating: 15, count: n), cut: Set<Int> = [0, n]
        func each(_ a: Int, _ z: Int, _ f: (Int) -> Void) { let lo = max(0, a), hi = min(n, z); guard lo < hi else { return }; cut.insert(lo); cut.insert(hi); for k in lo..<hi { f(k) } }
        for x in w.bold { each(x.0, x.1) { b[$0] = x.2 } }
        for x in w.ital { each(x.0, x.1) { i[$0] = x.2 } }
        for x in w.under { each(x.0, x.1) { u[$0] = x.2 } }
        for x in w.col { each(x.0, x.1) { col[$0] = x.2 } }
        for x in w.size { each(x.0, x.1) { size[$0] = x.2 } }
        let e = cut.sorted()
        return zip(e, e.dropFirst()).compactMap { a, z in
            let t = String(decoding: w.text[a..<z], as: UTF16.self).replacingOccurrences(of: "\u{fffc}", with: "")
            return t.isEmpty ? nil : FRun(text: t, bold: b[a], italic: i[a], underline: u[a], size: size[a] * dp, color: col[a])
        }
    }

    // MARK: objects: FInk for a stroke, Shape for the rest we know
    private static func object(_ c: inout Bytes, _ type: Int, _ names: [Int: String], _ depth: Int) -> Any? {
        guard depth < 5, let base = frame(&c, 0) else { return nil }
        var q = base.c
        guard let ver = q.u32() else { return nil }
        if base.props & 8 == 0 { return Shape() }         // hidden
        switch type {
        case 1: return stroke(&c, names)
        case 2, 3, 7: return shape(&c, type, ver, names, depth)
        case 8:
            guard let st = style(&c), var f = frame(&c, 8), f.c.skip(2), let n = f.c.u8(), f.c.skip(16 * n), let a = pt(&f.c), let b = pt(&f.c), f.c.skip(68) else { return nil }
            let s = Shape(); s.type = 8; s.style = st; s.path = [(1, [a]), (2, [b])]
            s.rect = (min(a.0, b.0), min(a.1, b.1), max(a.0, b.0), max(a.1, b.1))
            if f.toFlex(), f.fields & ~15 == 0 { for k in 0..<3 where f.has(k) { _ = f.c.skip(4) }; if f.has(3), let p = path(&f.c), !p.isEmpty { s.path = p } }
            return s
        default: return nil
        }
    }
    private static func stroke(_ c: inout Bytes, _ names: [Int: String]) -> Any? {
        guard var f = frame(&c, 1), let n = f.c.u16() else { return nil }
        let packed = f.props & 1 == 1, tilt = f.props & 4 == 4, at = f.c.p
        let len = n == 0 ? 0 : packed ? 24 + 8 * (n - 1) + (tilt ? 2 * (4 + 2 * (n - 1)) : 0) : n * (tilt ? 32 : 24)
        guard f.c.skip(len), let tool = f.c.u16() else { return nil }
        var col = FColor.black, size = 2.0, pen = ""
        if f.toFlex() {
            guard f.fields & ~0x3ffff9e == 0 else { return nil }          // a field of a newer version: where things are isn't certain
            if f.has(1) { _ = f.c.skip(4) }
            if f.has(2), let b = f.c.take(4) { col = bgra(b) }
            if f.has(3), let w = f.c.f32(), w.isFinite, w > 0 { size = w }
            if f.has(4) { _ = f.c.skip(4) }
            if f.has(7), let k = f.c.u32() { pen = names[k] ?? "" }
        }
        if f.props >> 3 & 1 == 1 || tool == 4 { return Shape() }          // the eraser's own stroke
        guard n > 0 else { return nil }
        f.c.p = at
        var xs: [Double] = [], ys: [Double] = [], ps: [Double] = []
        if packed {
            guard var x = f.c.f64(), var y = f.c.f64() else { return nil }
            func big(_ v: Int) -> Double { let a = Double((v & 0x7fff) >> 5) + Double(v & 31) / 32; return v & 0x8000 != 0 ? -a : a }
            func small(_ v: Int) -> Double { let a = Double((v & 0x7fff) >> 12) + Double(v & 0xfff) / 4096; return v & 0x8000 != 0 ? -a : a }
            xs = [x]; ys = [y]
            for _ in 1..<max(1, n) where n > 1 { x += big(f.c.u16() ?? 0); y += big(f.c.u16() ?? 0); xs.append(x); ys.append(y) }
            var p = f.c.f32() ?? 0.5; ps = [p]
            for _ in 1..<max(1, n) where n > 1 { p += small(f.c.u16() ?? 0); ps.append(p) }
        } else {
            for _ in 0..<n { xs.append(f.c.f64() ?? .nan); ys.append(f.c.f64() ?? .nan) }
            for _ in 0..<n { ps.append(f.c.f32() ?? 0.5) }
        }
        let name = pen.split(separator: ".").last.map(String.init) ?? ""
        var k = FInk(); k.color = col
        k.hl = ["Marker3", "Marker4", "StraightMarker", "StraightHighlighter"].contains(name)
        let soft = ["FountainPen", "InkPen2", "Pencil2"].contains(name) && !(name == "InkPen2" && f.props >> 4 & 1 == 1)
        for i in 0..<n where Foreign.ok(xs[i]) && Foreign.ok(ys[i]) { k.pts += [xs[i], ys[i], size * (k.hl ? 1 : soft ? min(0.7, max(0.4, ps[i].isFinite ? ps[i] : 0.45)) : 0.45)] }
        if k.hl, name.hasPrefix("Straight"), k.pts.count > 6 { k.pts = Array(k.pts.prefix(3)) + Array(k.pts.suffix(3)) }
        return k.pts.isEmpty ? nil : k
    }
    private static func style(_ c: inout Bytes) -> Style? {
        guard var f = frame(&c, 6) else { return nil }
        var s = Style()
        guard f.toFlex() else { return s }
        if f.fields & 3 != 0 { return s }
        if f.has(2), let n = f.c.u32(), let b = f.c.take(n) { var q = Bytes(b); _ = bits(&q); let t = q.u8() ?? 0; if let x = q.take(4) { s.col = bgra(x) }; s.none = t == 2 }
        if f.has(3), f.c.u32() == 12, let w = f.c.f32(), let b = f.c.take(8) { s.w = w.isFinite ? w : nil; s.dash = b[1] != 0; s.a0 = Int(b[4]); s.a1 = Int(b[6]) }
        return s
    }
    private static func path(_ c: inout Bytes) -> [(Int, [(Double, Double)])]? {
        guard let n = c.u32(), n <= c.left else { return nil }
        var out: [(Int, [(Double, Double)])] = []
        for _ in 0..<n {
            guard let k = c.u8(), let m = [1: 1, 2: 1, 3: 2, 4: 3, 5: 3, 6: 0, 7: 2][k] else { return out }
            var q: [(Double, Double)] = []; for _ in 0..<m { guard let p = pt(&c) else { return out }; q.append(p) }
            out.append((k, q))
        }
        return out
    }
    private static func shape(_ c: inout Bytes, _ type: Int, _ ver: Int, _ names: [Int: String], _ depth: Int) -> Any? {
        guard let st = style(&c), var f = frame(&c, 7), f.c.skip(4), let r = rect(&f.c), let a = f.c.f32(), let pn = f.c.u32(), let pb = f.c.take(pn), let cn = f.c.u8(), f.c.skip(16 * cn) else { return nil }
        let s = Shape(); s.type = type; s.style = st; s.rect = r; s.turn = a
        if pn > 0 { var q = Bytes(pb); s.path = path(&q) ?? [] }
        if f.toFlex() {
            let sizes = [1: 1, 2: 4, 3: 4, 4: 4, 6: 4, 7: 4, 8: 2, 10: 4, 11: 4]
            for k in 0..<12 where f.has(k) {
                if k == 0 { guard let w = words(&f.c, ver, names, depth) else { break }; s.words = w }
                else if k == 5 {
                    guard f.c.skip(4), let kind = f.c.u8() else { break }
                    if kind == 1 { let p = bits(&f.c) ?? 0; if let b = f.c.take(4), p & 1 == 0 { let x = bgra(b); if x.a > 0 { s.fill = x } }; _ = f.c.skip(11); _ = f.c.u8().map { f.c.skip(8 * $0) } }
                    else if kind == 2 { _ = f.c.skip(1); if let i = f.c.i32(), i >= 0 { s.image = i }; _ = f.c.skip(53) }
                    else if kind == 3 { _ = f.c.skip(16) } else if kind == 4 { _ = f.c.skip(4) } else { break }
                } else if k == 9 { if str(&f.c) == nil { break } } else if !f.c.skip(sizes[k] ?? 0) { break }
            }
        }
        if type == 3, var g = frame(&c, 3), g.toFlex() {
            for k in 0..<19 where g.has(k) {
                switch k {
                case 1: if let a = g.c.i32(), let b = g.c.i32(), let d = g.c.i32(), let e = g.c.i32() { s.crop = (Double(a), Double(b), Double(d), Double(e)) }
                case 17: s.whole = rect(&g.c)
                case 3, 4, 9, 12, 18: _ = g.c.skip(4)
                case 5: _ = g.c.skip(2)
                case 10: _ = g.c.skip(16)
                case 11: _ = g.c.skip(32)
                default: return s
                }
            }
        }
        return s
    }
    private static func words(_ c: inout Bytes, _ ver: Int, _ names: [Int: String], _ depth: Int) -> Words? {
        guard let n = c.u32(), let raw = c.take(n) else { return nil }
        var q = Bytes(raw), w = Words()
        guard let len = q.u32(), len <= q.left / 2, let t = q.take(2 * len) else { return nil }
        w.text = units(t)
        for (head, spans) in [(16, true), (12, false)] {
            guard let m = q.u32(), m <= q.left / 2 else { return w }
            for _ in 0..<m {
                guard let sz = q.u16(), let b = q.take(sz) else { return w }
                var x = Bytes(b)
                guard spans, let kind = x.u32(), let a = x.u32(), let z = x.u32(), x.skip(head - 12) else { continue }
                switch kind {
                case 1: if let v = x.take(4) { w.col.append((a, z, bgra(v))) }
                case 3: if let v = x.f32(), v >= 1, v <= 500 { w.size.append((a, z, v)) }
                case 5: w.bold.append((a, z, (x.u32() ?? 0) != 0))
                case 6: w.ital.append((a, z, (x.u32() ?? 0) != 0))
                case 7: w.under.append((a, z, (x.u32() ?? 0) != 0))
                default: break
                }
            }
        }
        w.margin = (0..<4).compactMap { _ in q.f32() }
        _ = q.skip(1); _ = q.u16().map { q.skip(8 * $0) }
        // pictures put between the words
        if ver >= 2035, q.left >= 8, let fl = q.u32(), q.skip(4), fl & 1 == 1, let m = q.u32(), m <= q.left / 12 {
            for _ in 0..<m {
                guard let sz = q.u32(), let b = q.take(sz) else { break }
                var x = Bytes(b)
                guard let on = x.u32(), let type = x.u32(), let o = x.take(on) else { continue }
                var y = Bytes(o)
                if let s = object(&y, type, names, depth + 1) as? Shape, s.type != 0 { w.inline.append(s) }
            }
        }
        return w
    }
}
