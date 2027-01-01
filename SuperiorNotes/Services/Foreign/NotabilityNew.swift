import Foundation

/// Notability's newer .ntb: a zip with a FlatBuffers file of events (ink, shapes, pictures, text and its styles) and the
/// files they use. How it's laid out was worked out by inkterop and by the makers of Notability-notes-converter.
enum NotabilityNew {
    /// A FlatBuffers table. Reading outside the file gives nil.
    private struct T {
        let b: [UInt8], p: Int, v: Int, n: Int
        init?(_ b: [UInt8], _ p: Int) {
            guard p >= 0, p + 4 <= b.count else { return nil }
            let v = p - Int(Int32(truncatingIfNeeded: T.le(b, p, 4)))
            guard v >= 0, v + 4 <= b.count, v + T.le(b, v, 2) <= b.count else { return nil }
            self.b = b; self.p = p; self.v = v; n = (T.le(b, v, 2) - 4) / 2
        }
        static func le(_ b: [UInt8], _ p: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 | Int(b[p + $1]) << (8 * $1) } }
        /// Where field `i` is, if it's there and `len` bytes long.
        func at(_ i: Int, _ len: Int) -> Int? { guard i < n else { return nil }; let o = T.le(b, v + 4 + i * 2, 2); return o == 0 || p + o + len > b.count ? nil : p + o }
        func u8(_ i: Int) -> Int? { at(i, 1).map { Int(b[$0]) } }
        func u32(_ i: Int, _ off: Int = 0) -> Int? { at(i, off + 4).map { T.le(b, $0 + off, 4) } }
        func f(_ i: Int, _ k: Int = 0) -> Double? { u32(i, k * 4).map { Double(Float(bitPattern: UInt32($0))) }.flatMap { Foreign.ok($0) ? $0 : nil } }
        func pair(_ i: Int) -> (Double, Double)? { f(i).flatMap { x in f(i, 1).map { (x, $0) } } }
        func id(_ i: Int) -> Int? { at(i, 8).map { T.le(b, $0, 8) } }
        func colour(_ i: Int) -> FColor? { at(i, 4).map { FColor(Double(b[$0]) / 255, Double(b[$0 + 1]) / 255, Double(b[$0 + 2]) / 255, Double(b[$0 + 3]) / 255) } }
        private func target(_ i: Int) -> Int? { at(i, 4).map { $0 + T.le(b, $0, 4) }.flatMap { $0 + 4 <= b.count ? $0 : nil } }
        func table(_ i: Int) -> T? { target(i).flatMap { T(b, $0) } }
        func bytes(_ i: Int) -> [UInt8]? { target(i).flatMap { t in let n = T.le(b, t, 4); return t + 4 + n <= b.count ? Array(b[t + 4..<t + 4 + n]) : nil } }
        func text(_ i: Int) -> String? { bytes(i).map { String(decoding: $0, as: UTF8.self) } }
        func pairs(_ i: Int) -> [(Double, Double)] { guard let t = target(i) else { return [] }; let n = T.le(b, t, 4); guard t + 4 + n * 8 <= b.count else { return [] }; var r = Bytes(Array(b[t + 4..<t + 4 + n * 8])); return (0..<n).compactMap { _ in r.f32().flatMap { x in r.f32().map { (x, $0) } } }.filter { Foreign.ok($0.0) && Foreign.ok($0.1) } }
        func tables(_ i: Int) -> [T] { guard let t = target(i) else { return [] }; let n = T.le(b, t, 4); guard t + 4 + n * 4 <= b.count else { return [] }; return (0..<n).compactMap { let e = t + 4 + $0 * 4; return T(b, e + T.le(b, e, 4)) } }
    }

    static func read(_ z: ZipFile, pdfSizes: (Data) -> [(Double, Double)]) -> FNote? {
        guard let d = z.read("noteBundle"), d.count > 8 else { return nil }
        let b = [UInt8](d)
        guard let root = T(b, T.le(b, 0, 4)) else { return nil }
        let evs = root.tables(6).compactMap { e in e.u8(4).flatMap { k in e.table(5).map { (k: k, id: e.id(0) ?? 0, t: $0) } } }
        guard !evs.isEmpty else { return nil }
        var n = FNote(), size = (612.0, 792.0), margin = 36.0, plain = 12.0
        if let doc = evs.first(where: { $0.k == 1 })?.t {
            n.title = doc.table(0)?.text(0) ?? ""
            let paper = doc.table(1)?.table(0)
            if let s = paper?.pair(3), s.0 > 20, s.1 > 20 { size = s }
            if let m = paper?.f(4, 2), m >= 0, m < size.0 / 3 { margin = max(12, m) }
            if let f = doc.f(5), f > 2 { plain = f }
        }
        // the PDF underneath; which page goes where isn't known when there are several
        let pdfs = z.names.filter { $0.hasPrefix("assets/") && $0.lowercased().hasSuffix(".pdf") }
        var under: [(Double, Double)] = []
        if pdfs.count == 1, let p = z.read(pdfs[0]) { under = pdfSizes(p); if !under.isEmpty { n.pdfs["0"] = p } } else { n.lose("PDFs", pdfs.count) }
        var pages: [FPage] = []
        func page(_ i: Int, _ f: (inout FPage) -> Void) {
            guard i >= 0, i < 5000 else { n.lose("objects"); return }
            while pages.count <= i {
                let k = pages.count; var p = FPage(w: size.0, h: size.1)
                if k < under.count, under[k].0 > 0 { p.h = size.0 * under[k].1 / under[k].0; p.pdf = ("0", k) }
                pages.append(p)
            }
            f(&pages[i])
        }
        page(max(0, under.count - 1)) { _ in }

        for e in evs {
            let t = e.t
            switch e.k {
            case 15:
                guard let o = t.pair(1), let w = t.f(8), let raw = t.bytes(9) else { n.lose("strokes"); continue }
                let s = t.pair(3) ?? (1, 1), turn = t.f(2) ?? 0, tool = t.u8(4) ?? 0
                let parts = path(raw)
                if parts.isEmpty { n.lose("strokes") }
                for q in parts {
                    var k = FInk(); k.color = t.colour(7) ?? .black; k.hl = tool == 2; k.dash = dash(t.u8(5))
                    if tool == 1 { k.color.a *= max(0.35, q.alpha) }
                    k.pts = Foreign.turned(q.pts, about: 0, 0, turn)
                    for i in stride(from: 0, to: k.pts.count - 2, by: 3) { k.pts[i] = o.0 + k.pts[i] * s.0; k.pts[i + 1] = o.1 + k.pts[i + 1] * s.1; k.pts[i + 2] *= w * abs(s.0) }
                    page(t.u32(0, 8) ?? 0) { $0.ink.append(k) }
                }
            case 18:
                guard let o = t.pair(1), let w = t.f(10), let g = t.table(5) else { n.lose("shapes"); continue }
                var k = FInk(); k.color = t.colour(9) ?? .black; k.hl = t.u8(6) == 2; k.dash = dash(t.u8(7)); if let a = t.f(14), a > 0, a < 1 { k.color.a *= a }
                switch t.u8(4) ?? 0 {
                case 1:
                    let a = g.pair(0) ?? (0, 0), c = g.pair(3) ?? (0, 0)
                    if let m = g.pair(1) { k.pts = Foreign.flatten([(a.0, a.1, w), (c.0, c.1, w)], [(a.0 + (m.0 - a.0) * 2 / 3, a.1 + (m.1 - a.1) * 2 / 3, c.0 + (m.0 - c.0) * 2 / 3, c.1 + (m.1 - c.1) * 2 / 3)]) } else { k.pts = Foreign.lines([a, c], w) }
                case 2: let p = g.pairs(0); guard p.count > 1 else { n.lose("shapes"); continue }; k.pts = Foreign.lines(p + [p[0]], w); k.closed = true
                case 3: guard let r = g.pair(1) else { n.lose("shapes"); continue }; k.pts = Foreign.ellipse(r.0 / 2, r.1 / 2, abs(r.0) / 2, abs(r.1) / 2, w); k.closed = true
                default: n.lose("shapes"); continue
                }
                if k.closed, let f = t.colour(8), f.a > 0 { k.fill = f }
                k.pts = Foreign.turned(k.pts, about: 0, 0, t.f(2) ?? 0)
                for i in stride(from: 0, to: k.pts.count - 2, by: 3) { k.pts[i] += o.0; k.pts[i + 1] += o.1 }
                page(t.u32(0, 8) ?? 0) { $0.ink.append(k) }
            case 22:
                guard let o = t.pair(3), let s = t.pair(6), s.0 > 0, s.1 > 0 else { continue }
                let turn = t.f(4) ?? 0, c = (o.0 + s.0 / 2 * cos(turn) - s.1 / 2 * sin(turn), o.1 + s.0 / 2 * sin(turn) + s.1 / 2 * cos(turn)), i = t.u32(2, 8) ?? 0
                let box = (c.0 - s.0 / 2, c.1 - s.1 / 2)
                if let a = t.table(10), let f = a.table(0), let h = f.at(0, 64) {
                    let key = b[h..<h + 64].map { String(format: "%02x", $0) }.joined()
                    guard let d = z.names.first(where: { $0.hasPrefix("assets/" + key) }).flatMap(z.read) else { n.lose("pictures"); continue }
                    var p = FPic(x: box.0, y: box.1, w: s.0, h: s.1, data: d, turn: turn * 180 / .pi)
                    // only the part that shows, as a share of the picture
                    if let w = a.f(1), let h = a.f(1, 1), w > 0, h > 0, let x = t.f(11), let y = t.f(11, 1), let cw = t.f(11, 2), let ch = t.f(11, 3), cw > 0, ch > 0, x > 0.5 || y > 0.5 || cw < w - 0.5 || ch < h - 0.5 { p.crop = (x / w, y / h, cw / w, ch / h) }
                    page(i) { $0.pics.append(p) }
                } else {
                    let r = words(evs.map { ($0.k, $0.id, $0.t) }, in: e.id, plain)
                    if r.isEmpty { n.lose("sticky notes") } else { page(i) { $0.texts.append(FText(x: box.0, y: box.1, w: s.0, h: s.1, runs: r)) } }
                }
            default: break
            }
        }
        // typed straight onto the pages
        let typed = words(evs.map { ($0.k, $0.id, $0.t) }, in: nil, plain)
        var i = 0
        for t in Foreign.flowed(typed, x: margin, y: 6, w: size.0 - 2 * margin, h: size.1 - 6) { page(i) { if !t.text.allSatisfy(\.isWhitespace) { $0.texts.insert(t, at: 0) } }; i += 1 }
        n.pages = pages
        return n
    }
    private static func dash(_ v: Int?) -> String? { v == 2 ? "dash" : v == 3 ? "dot" : nil }

    /// A path from its start: pieces the eraser cut apart come out one by one.
    private static func path(_ raw: [UInt8]) -> [(pts: [Double], alpha: Double)] {
        var b = Bytes(raw)
        guard let wide = b.u8(), wide < 2, b.skip(2), let kind = b.u8(), b.skip(wide == 1 ? 8 : 4) else { return [] }
        func half() -> Double? {
            guard let h = b.u16() else { return nil }
            let e = h >> 10 & 31, m = Double(h & 1023), s = h & 0x8000 == 0 ? 1.0 : -1.0
            return e == 31 ? nil : e == 0 ? s * m / 16777216 : s * (1 + m / 1024) * pow(2, Double(e - 15))
        }
        func pt() -> (Double, Double)? { guard let x = wide == 1 ? b.f32() : half(), let y = wide == 1 ? b.f32() : half(), Foreign.ok(x), Foreign.ok(y) else { return nil }; return (x, y) }
        var out: [(pts: [Double], alpha: Double)] = [], an: [(x: Double, y: Double, w: Double)] = [], hs: [(Double, Double, Double, Double)] = [], al: [Double] = []
        func end() { if an.count > 1 || an.count == 1 && out.isEmpty { out.append((Foreign.flatten(an, hs, step: 1.5), al.isEmpty ? 1 : al.reduce(0, +) / Double(al.count))) }; an = []; hs = []; al = [] }
        let styled = kind & 7 == 3
        func look() -> Double? { guard styled else { return 1 }; guard let w = half(), b.skip(2), let a = b.u8(), b.skip(1) else { return nil }; al.append(Double(a) / 255); return max(0, min(w, 20)) }
        guard let w0 = look() else { return [] }
        an = [(0, 0, w0)]
        while let c = b.u8() {
            switch c {
            case 0: guard let p = pt(), let q = pt(), let e = pt(), let w = look() else { end(); return out }; hs.append((p.0, p.1, q.0, q.1)); an.append((e.0, e.1, w))
            case 6: guard let e = pt(), let w = look(), let a = an.last else { end(); return out }; hs.append((a.x, a.y, e.0, e.1)); an.append((e.0, e.1, w))
            case 3, 7: guard let e = pt() else { end(); return out }; end(); guard let w = look() else { return out }; an = [(e.0, e.1, w)]
            default: end(); return out
            }
        }
        end()
        return out
    }

    /// The text of a box (nil: the page's own), with its styles and list marks.
    private static func words(_ evs: [(Int, Int, T)], in box: Int?, _ plain: Double) -> [FRun] {
        var u: [UInt16] = [], from: [Int: Int] = [:]
        for (k, id, t) in evs where k == 8 { if t.id(0) == box, let s = t.text(1) { from[id] = u.count; u += Array(s.utf16) } }
        guard !u.isEmpty else { return [] }
        var look = Array(repeating: FRun(text: "", size: plain), count: u.count), deep: [Int: Int] = [:], list: [Int: Int] = [:]
        func range(_ t: T) -> Range<Int>? {
            guard let a = t.id(0), let s = from[a] else { return nil }
            let lo = min(u.count, s + (t.u32(0, 8) ?? 0)), hi = t.id(1).flatMap { from[$0] }.map { min(u.count, $0 + (t.u32(1, 8) ?? 0)) } ?? u.count
            return lo < hi ? lo..<hi : nil
        }
        for (k, _, t) in evs {
            if k == 12, let r = range(t) {
                let font = (t.table(7)?.text(0) ?? "").lowercased()
                for i in r {
                    if let b = t.table(3) { look[i].bold = b.u8(0) == 1 }; if let b = t.table(4) { look[i].italic = b.u8(0) == 1 }; if let b = t.table(5) { look[i].underline = b.u8(0) == 1 }
                    if font.contains("bold") { look[i].bold = true }; if font.contains("italic") { look[i].italic = true }
                    if let s = t.table(8)?.f(0), s > 1, s < 500 { look[i].size = s }; if let c = t.table(9)?.colour(0) { look[i].color = c }
                }
            } else if k == 13, let r = range(t) {
                for i in r { if let d = t.table(2) { deep[i] = d.u8(0) ?? 0 }; if let l = t.table(5) { list[i] = l.u8(0) ?? 0 } }
            }
        }
        var out: [FRun] = [], counts: [Int: Int] = [:], last = 0, at = 0
        for line in u.split(separator: 10, omittingEmptySubsequences: false) {
            let e = at + line.count
            if at > 0 { out.append(FRun(text: "\n", size: look[min(at, u.count) - 1].size)) }
            if let kind = list[at] ?? list[min(e, u.count - 1)], kind > 0, !line.isEmpty {
                let d = deep[at] ?? 0
                if kind != last { counts = [:]; last = kind }
                counts = counts.filter { $0.key <= d }; counts[d, default: 0] += 1
                out.append(FRun(text: String(repeating: "    ", count: d) + (kind == 1 ? "• " : "\(counts[d]!). "), size: look[at].size, color: look[at].color))
            } else if !line.isEmpty { counts = [:]; last = 0 }
            var i = at
            while i < e {
                var j = i + 1
                while j < e, look[j].bold == look[i].bold, look[j].italic == look[i].italic, look[j].underline == look[i].underline, look[j].size == look[i].size, look[j].color == look[i].color { j += 1 }
                var r = look[i]; r.text = String(decoding: u[i..<j], as: UTF16.self); out.append(r); i = j
            }
            at = e + 1
        }
        return out
    }
}
