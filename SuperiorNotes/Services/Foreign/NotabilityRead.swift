import Foundation

/// Notability's .note: a zip with a Session.plist (a keyed archive) holding every stroke as packed arrays, where the
/// pictures and text boxes are, and which PDF page is under each page. One long column: pages follow each other down it.
enum NotabilityRead {
    private struct Curve { var p: [(Double, Double)]; var w: Double; var f: [Double]; var rgba: [UInt8]; var style: Int?; var bez: Bool; var dash: String?; var fill: FColor?; var closed = false }
    /// A page's place in the column.
    private struct Slot { var y: Double, h: Double, w: Double, hpt: Double, k: Double; var gap = 0.0; var pdf: (String, Int)? }

    /// `pdfSizes`: the size of every page of a PDF, as shown (the importer asks the system; tests say).
    static func read(_ z: ZipFile, pdfSizes: (Data) -> [(Double, Double)]) -> FNote? {
        guard let sess = z.names.filter({ $0 == "Session.plist" || $0.hasSuffix("/Session.plist") && !$0.hasPrefix("__MACOSX") }).min(by: { $0.count < $1.count }),
              let d = z.read(sess), let a = Archive(d) else { return nil }
        let base = String(sess.dropLast("Session.plist".count))
        func file(_ n: String) -> Data? { z.read(base + n) ?? z.names.first { $0.lowercased() == (base + n).lowercased() }.flatMap(z.read) }
        var note = FNote()
        if let m = file("metadata.plist").flatMap(Archive.init), let n = m.string(m.get(m.root, "noteName")) { note.title = n }
        if note.title.isEmpty { note.title = a.string(a.get(a.root, "name")) ?? (base.isEmpty ? "" : String(base.dropLast())) }
        let rich = a.get(a.root, "richText")
        guard rich != nil else { return nil }

        // the page width everything is measured in
        let model = a.get(a.root, "NBNoteTakingSessionDocumentPaperLayoutModelKey"), attrs = a.get(model, "documentPaperAttributes")
        func attr(_ k: String) -> String { a.string(a.get(attrs, k)) ?? "" }
        let sizing = attr("paperSizingBehavior")
        var W = a.num(a.get(a.get(rich, "reflowState"), "pageWidthInDocumentCoordsKey")) ?? 0
        if !(W >= 16 && W < 1e5), sizing.hasPrefix("lockedWidth:") { W = Double(sizing.split(separator: ":").dropFirst().first ?? "") ?? 0 }
        if !(W >= 16 && W < 1e5) { W = 565 }
        let plainH = sizing == "staticWidth" && attr("paperSize").lowercased() == "letter" ? (W * 11 / 8.5).rounded(.down) : W * 1.3125
        let x0 = -W * 20 / 768

        var sizes: [String: [(Double, Double)]] = [:]
        func pdf(_ name: String?) -> String? {
            guard let name, !name.isEmpty else { return nil }
            if sizes[name] != nil { return name }
            guard let d = file("PDFs/" + name) ?? file(name) else { return nil }
            let s = pdfSizes(d); guard !s.isEmpty else { return nil }
            sizes[name] = s; note.pdfs[name] = d
            return name
        }
        // the paper's own picture (ruled, grid…) is a PDF too
        var template: (String, Double, Double)?
        let ident = attr("paperIdentifier").split(separator: ":").map(String.init)
        if ident.count >= 2, ident[0] == "TemplatePDF", let n = pdf(ident[1] + ".pdf"), let s = sizes[n]?.first { template = (n, s.0, s.1) }
        func plain(_ y: Double) -> Slot {
            if let t = template { return Slot(y: y, h: plainH, w: t.1, hpt: t.2, k: t.1 / W, pdf: (t.0, 0)) }
            return Slot(y: y, h: plainH, w: 612, hpt: plainH * 612 / W, k: 612 / W)
        }
        var slots: [Slot] = [], y = 0.0
        var layout = a.array(a.get(rich, "pageLayoutArray")); if layout.isEmpty { layout = a.array(a.get(model, "pageLayoutArray")) }
        for e in layout.prefix(5000) {
            let m = a.dict(e), n = a.num(m["kPageLayoutPDFPageNumberKey"]) ?? -1
            let name = a.string(m["kPageLayoutPDFFileNameKey"]) ?? a.string(a.get(m["kPageLayoutPDFFileKey"], "pdfFileName"))
            var s = plain(y)
            if n >= 1, n < 1e6, let f = pdf(name), let sz = sizes[f], Int(n) <= sz.count, sz[Int(n) - 1].0 > 0 {
                let (w, h) = sz[Int(n) - 1], exact = h * W / w, tall = exact.rounded(.up)
                s = Slot(y: y, h: tall, w: w, hpt: h, k: w / W, gap: tall - exact, pdf: (f, Int(n) - 1))
            }
            slots.append(s); y += s.h
        }
        let end = y
        func index(_ y: Double) -> Int {
            guard y >= 0, y.isFinite else { return 0 }
            if y < end { return slots.firstIndex { y < $0.y + $0.h } ?? 0 }
            return min(4999, slots.count + Int((y - end) / plainH))
        }
        func slot(_ i: Int) -> Slot { i < slots.count ? slots[i] : plain(end + Double(i - slots.count) * plainH) }

        // ink
        var curves = collect(a, a.get(a.get(rich, "Handwriting Overlay"), "SpatialHash"), 0, &note)
        if curves.isEmpty { for o in a.objs { if (o as? [String: Any])?["curvespoints"] != nil { curves += collect(a, o, 0, &note) } } }       // older notes keep it elsewhere
        var pages: [Int: FPage] = [:], last = max(0, slots.count - 1)
        func put(_ i: Int, _ f: (inout FPage) -> Void) { var p = pages[i] ?? FPage(); f(&p); pages[i] = p; last = max(last, i) }
        for (_, c) in curves.sorted(by: { $0.0 < $1.0 }) {
            guard let f = c.p.first else { continue }
            let i = index(f.1), s = slot(i)
            func pt(_ q: (Double, Double)) -> (Double, Double) { ((q.0 - x0) * s.k, (q.1 - s.y - s.gap) * s.k) }
            let hl = c.style == 4 || (c.style == nil && c.rgba[3] < 255)
            var k = FInk(); k.hl = hl
            k.color = FColor(Double(c.rgba[0]) / 255, Double(c.rgba[1]) / 255, Double(c.rgba[2]) / 255, Double(c.rgba[3]) / 255)
            k.dash = c.dash; k.closed = c.closed; k.fill = c.fill
            func w(_ n: Int) -> Double { max(0.05, c.w * s.k * (n < c.f.count ? c.f[n] : 1)) }
            if c.bez {
                let n = (c.p.count - 1) / 3
                let an = (0...n).map { j -> (x: Double, y: Double, w: Double) in let q = pt(c.p[3 * j]); return (q.0, q.1, w(j)) }
                k.pts = Foreign.flatten(an, (0..<n).map { j in let p = pt(c.p[3 * j + 1]), q = pt(c.p[3 * j + 2]); return (p.0, p.1, q.0, q.1) })
            } else { k.pts = c.p.enumerated().flatMap { j, q -> [Double] in let r = pt(q); return [r.0, r.1, w(j)] } }
            put(i) { $0.ink.append(k) }
        }

        // pictures and text boxes
        for m in a.array(a.get(rich, "mediaObjects")) {
            let cls = a.className(m)
            var o = a.nums(a.get(m, "documentOrigin")); if o.count < 2 { o = a.nums(a.get(m, "documentContentOrigin")) }
            let size = a.nums(a.get(m, "unscaledContentSize"))
            guard o.count >= 2, size.count >= 2, size[0] > 0, size[1] > 0 else { note.lose("objects"); continue }
            let i = index(o[1]), s = slot(i), x = (o[0] - x0) * s.k, y = (o[1] - s.y - s.gap) * s.k
            if cls.hasSuffix("ImageMediaObject") {
                let snap = a.get(a.get(a.get(m, "figure"), "FigureBackgroundObjectKey"), "kImageObjectSnapshotKey")
                guard let path = a.string(a.get(snap, "relativePath")) ?? a.string(a.get(a.get(m, "contentSnapshot"), "relativePath")), let d = file(path) ?? file("Images/" + path) else { note.lose("pictures"); continue }
                put(i) { $0.pics.append(FPic(x: x, y: y, w: size[0] * s.k, h: size[1] * s.k, data: d, turn: (a.num(a.get(m, "rotationDegrees")) ?? 0) * 180 / .pi)) }
            } else if cls.hasSuffix("TextBlockMediaObject") {
                let r = runs(a, a.get(a.get(m, "textStore"), "attributedString"), s.k)
                guard !r.isEmpty else { continue }
                put(i) { $0.texts.append(FText(x: x + 5 * s.k, y: y + 2 * s.k, w: max(20, (size[0] - 10) * s.k), h: max(10, (size[1] - 4) * s.k), runs: r)) }
            } else { note.lose(cls.hasSuffix("MathMediaObject") ? "formulas" : cls.hasSuffix("CanvasMediaObject") ? "sticky notes" : "objects") }
        }
        // typed straight onto the pages
        let s0 = slot(0)
        for (i, t) in Foreign.flowed(runs(a, a.get(rich, "attributedString"), s0.k), x: 14, y: 6, w: s0.w - 28, h: s0.hpt - 6).enumerated() where !t.text.allSatisfy(\.isWhitespace) { put(i) { $0.texts.insert(t, at: 0) } }
        for i in 0...last {
            var p = pages[i] ?? FPage(); let s = slot(i)
            p.w = s.w; p.h = s.hpt; if let q = s.pdf { p.pdf = (q.0, q.1) }
            note.pages.append(p)
        }
        for n in z.names where n.hasPrefix(base + "Recordings/") && ["m4a", "mp3", "aac", "wav", "caf"].contains((n as NSString).pathExtension.lowercased()) {
            if let d = z.read(n) { note.sounds.append(((n as NSString).lastPathComponent, d)) }
        }
        return note
    }

    private static func ints(_ d: Data) -> [Int] { var b = Bytes(d); return (0..<b.left / 4).map { _ in b.i32() ?? 0 } }
    private static func floats(_ d: Data) -> [Double] { var b = Bytes(d); return (0..<b.left / 4).map { _ in b.f32() ?? 0 } }

    /// The ink of one store, and of the groups in it, with the order they're drawn in.
    private static func collect(_ a: Archive, _ hash: Any?, _ depth: Int, _ note: inout FNote) -> [(Double, Curve)] {
        guard a.deref(hash) is [String: Any], depth < 8 else { return [] }
        func d(_ k: String) -> Data { a.data(a.get(hash, k)) }
        let n = ints(d("curvesnumpoints")), P = floats(d("curvespoints")), W = floats(d("curveswidth")), F = floats(d("curvesfractionalwidths")), C = [UInt8](d("curvescolors")), S = [UInt8](d("curvesstyles"))
        var dashed: [Int: String] = [:]
        if let t = BPlist.parse(d("dashStyles")) as? [String: Any], let o = t["objectPatterns"] as? [String: Any] {
            for (k, v) in o { if let i = Int(k), let m = v as? [String: Any] { dashed[i] = dash(m) } }
        }
        var out: [(Double, Curve)] = [], p = 0, f = 0
        // shapes have a place among the strokes: the strokes take the places between
        let shapes = (BPlist.parse(d("shapes")) as? [String: Any]) ?? [:], list = (shapes["shapes"] as? [Any] ?? []).map { $0 as? [String: Any] ?? [:] }
        let place = (shapes["indices"] as? [Any] ?? []).map { ($0 as? NSNumber)?.intValue ?? Int.max }, taken = Set(place); var at = 0
        for (i, c) in n.enumerated() where c > 0 {
            guard (p + c) * 2 <= P.count else { break }
            let bez = (c - 1) % 3 == 0, anchors = bez ? (c - 1) / 3 + 1 : c
            let pts = (p..<p + c).map { (P[$0 * 2], P[$0 * 2 + 1]) }
            if pts.allSatisfy({ Foreign.ok($0.0) && Foreign.ok($0.1) }) {
                while taken.contains(at) { at += 1 }
                out.append((Double(at), Curve(p: pts, w: i < W.count && W[i].isFinite ? W[i] : 2, f: f + anchors <= F.count ? Array(F[f..<f + anchors]) : [], rgba: i * 4 + 3 < C.count ? Array(C[(i * 4)..<(i * 4 + 4)]) : [0, 0, 0, 255],
                                            style: i < S.count ? Int(S[i]) : nil, bez: bez, dash: dashed[i])))
            }
            p += c; f += anchors; at += 1
        }
        for (i, s) in list.enumerated() { if let c = shape(s) { out.append((i < place.count ? Double(min(place[i], 10_000_000)) : Double(n.count + i), c)) } else { note.lose("shapes") } }
        for g in a.array(a.get(hash, "groupsArrays")) {
            guard let m = BPlist.parse(a.data(g)) as? [String: Any], let ink = m["inkGroup"] as? [String: Any] else { continue }
            let z = ((m["index"] as? NSNumber)?.doubleValue ?? Double(out.count)) + 0.5
            let t = (ink["transform"] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
            for o in ink["inkGroupObjects"] as? [[String: Any]] ?? [] {
                var got: [(Double, Curve)] = []
                if let b = o["object"] as? Data, let inner = Archive(b) { got = collect(inner, inner.root, depth + 1, &note) } else if let m = o["object"] as? [String: Any] { got = (m["shapes"] as? [Any] ?? [m]).compactMap { ($0 as? [String: Any]).flatMap(shape) }.map { (0, $0) } }
                for (_, c) in got {
                    var c = c
                    if t.count >= 6 { c.p = c.p.map { (t[0] * $0.0 + t[2] * $0.1 + t[4], t[1] * $0.0 + t[3] * $0.1 + t[5]) }; c.w *= max(0.01, hypot(t[0], t[1])) }
                    out.append((z, c))
                }
            }
        }
        return out
    }
    private static func dash(_ m: [String: Any]?) -> String? { switch (m?["pattern"] as? NSNumber)?.intValue ?? 0 { case 1: return "dash"; case 2: return "dot"; default: return nil } }
    /// A line, a polygon, an ellipse, or what the eraser left of one.
    private static func shape(_ s: [String: Any]) -> Curve? {
        let a = s["appearance"] as? [String: Any] ?? [:]
        func list(_ v: Any?) -> [Double] { (v as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue } }
        func colour(_ k: String) -> FColor? { let c = list((a[k] as? [String: Any])?["rgba"]); return c.count == 4 ? FColor(c[0], c[1], c[2], c[3]) : nil }
        func pair(_ v: Any?) -> (Double, Double)? { let l = list(v); return l.count == 2 && l.allSatisfy(Foreign.ok) ? (l[0], l[1]) : nil }
        func pairs(_ v: Any?) -> [(Double, Double)] { (v as? [Any] ?? []).compactMap(pair) }
        let c = colour("strokeColor") ?? .black, w = Foreign.num(a["strokeWidth"]) ?? 1
        let style = (a["style"] as? NSNumber)?.intValue
        var k = Curve(p: [], w: w, f: [], rgba: [c.r, c.g, c.b, c.a].map { UInt8(max(0, min(255, $0 * 255))) }, style: style, bez: false, dash: dash((a["dashStyle"] ?? s["dashStyle"]) as? [String: Any]))
        if let p = pair(s["startPt"]), let q = pair(s["endPt"]) {
            if let c1 = pair(s["controlPoint1"]) ?? pair(s["controlPoint2"]) {
                if let c2 = pair(s["controlPoint2"]), s["controlPoint1"] != nil { k.p = [p, c1, c2, q] } else { k.p = [p, (p.0 + (c1.0 - p.0) * 2 / 3, p.1 + (c1.1 - p.1) * 2 / 3), (q.0 + (c1.0 - q.0) * 2 / 3, q.1 + (c1.1 - q.1) * 2 / 3), q] }
                k.bez = true
            } else { k.p = [p, q] }
            if ((a["dashStyle"] as? [String: Any])?["arrowHead"] as? NSNumber)?.intValue ?? 0 != 0, !k.bez { k.p += arrow(p, q, w) }
        } else if let r = (s["rotatedRect"] as? [String: Any]).map({ pairs($0["corners"]) }), r.count == 4 {
            let m = ((r[0].0 + r[2].0) / 2, (r[0].1 + r[2].1) / 2), u = ((r[1].0 - r[0].0) / 2, (r[1].1 - r[0].1) / 2), v = ((r[3].0 - r[0].0) / 2, (r[3].1 - r[0].1) / 2)
            k.p = (0...72).map { let t = Double($0) / 36 * .pi; return (m.0 + u.0 * cos(t) + v.0 * sin(t), m.1 + u.1 * cos(t) + v.1 * sin(t)) }; k.closed = true
        } else if let o = s["outlinePath"] as? Data { k.p = path(o) } else {
            k.p = pairs(s["points"])
            if k.p.count > 2, (s["isClosed"] as? NSNumber)?.boolValue ?? true { k.p.append(k.p[0]); k.closed = true }
        }
        if k.closed { k.fill = colour("fillColor") }
        return k.p.count > 1 ? k : nil
    }
    static func arrow(_ p: (Double, Double), _ q: (Double, Double), _ w: Double) -> [(Double, Double)] {
        let d = hypot(q.0 - p.0, q.1 - p.1); guard d > 1e-6 else { return [] }
        let ux = (q.0 - p.0) / d, uy = (q.1 - p.1) / d, h = min(max(4 * w, 7), d / 2), c = cos(Double.pi / 6), s = 0.5
        return [(q.0 - h * (ux * c - uy * s), q.1 - h * (uy * c + ux * s)), q, (q.0 - h * (ux * c + uy * s), q.1 - h * (uy * c - ux * s))]
    }
    /// A packed path: what to do at each step (0 move, 1 line, 2 quad, 3 curve, 4 close), then the points.
    private static func path(_ d: Data) -> [(Double, Double)] {
        var b = Bytes(d)
        guard b.skip(4), let n = b.u32(), n < 100_000, let ops = b.take(n + 1) else { return [] }
        var out: [(Double, Double)] = []
        func pt() -> (Double, Double)? { guard let x = b.f64(), let y = b.f64(), Foreign.ok(x), Foreign.ok(y) else { return nil }; return (x, y) }
        for o in ops.dropFirst() {
            switch o {
            case 0, 1: guard let p = pt() else { return out }; out.append(p)
            case 2, 3:
                let l = (0..<Int(o)).compactMap { _ in pt() }; guard l.count == Int(o), let a = out.last else { return out }
                let c1 = o == 3 ? l[0] : (a.0 + (l[0].0 - a.0) * 2 / 3, a.1 + (l[0].1 - a.1) * 2 / 3), e = l[l.count - 1], c2 = o == 3 ? l[1] : (e.0 + (l[0].0 - e.0) * 2 / 3, e.1 + (l[0].1 - e.1) * 2 / 3)
                let f = Foreign.flatten([(a.0, a.1, 1), (e.0, e.1, 1)], [(c1.0, c1.1, c2.0, c2.1)])
                for i in stride(from: 3, to: f.count, by: 3) { out.append((f[i], f[i + 1])) }
            default: if let f = out.first { out.append(f) }
            }
        }
        return out
    }
    /// A styled text: its pieces.
    private static func runs(_ a: Archive, _ v: Any?, _ k: Double) -> [FRun] {
        let d = a.dict(v)
        guard let text = a.string(d["stringKey"]), !text.isEmpty else { return [] }
        let u = Array(text.utf16)
        var out: [FRun] = []
        for s in a.array(d["subRangesKey"]) {
            let m = a.dict(s), r = a.nums(m["subRangeRangeKey"])
            guard r.count == 2, r[0] >= 0, r[1] > 0, Int(r[0]) < u.count else { continue }
            let f = a.dict(m["subRangeFontKey"]), name = (a.string(f["NSFontNameAttribute"]) ?? "").lowercased()
            let c = (a.string(m["subRangeColorCrossPlatformKey"]) ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            out.append(FRun(text: String(decoding: u[Int(r[0])..<min(u.count, Int(r[0] + r[1]))], as: UTF16.self), bold: name.contains("bold") || name.contains("heavy") || name.contains("black"),
                            italic: name.contains("italic") || name.contains("oblique"), underline: (a.num(a.dict(m["subRangeOtherAttributesKey"])["NSUnderline"]) ?? 0) != 0,
                            size: a.num(f["NSFontSizeAttribute"]).map { $0 * k }, color: c.count >= 3 ? FColor(c[0], c[1], c[2], c.count > 3 ? c[3] : 1) : a.color(m["subRangeColorKey"])))
        }
        return out.isEmpty ? [FRun(text: text, size: 12 * k)] : out
    }
}
