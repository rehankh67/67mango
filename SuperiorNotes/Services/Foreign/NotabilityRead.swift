import Foundation

/// Notability's .note: a zip with a Session.plist (a keyed archive) holding every stroke as packed arrays, where the
/// pictures and text boxes are, and which PDF page is under each page. One long column: pages follow each other down it.
enum NotabilityRead {
    private struct Curve { var p: [(Double, Double)]; var w: Double; var f: [Double]; var rgba: [UInt8]; var style: Int?; var bez: Bool; var dash = false }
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
            k.dash = c.dash ? "dash" : nil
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
        // typed straight onto the page: one box at the top
        let s0 = slot(0), typed = runs(a, a.get(rich, "attributedString"), s0.k)
        if !typed.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            put(0) { $0.texts.insert(FText(x: 36, y: 36, w: s0.w - 72, h: 40, runs: typed), at: 0) }
        }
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
        var dashed = Set<Int>()
        if let t = BPlist.parse(d("dashStyles")) as? [String: Any], let o = t["objectPatterns"] as? [String: Any] {
            for (k, v) in o { if let i = Int(k), let m = v as? [String: Any], (m["pattern"] as? Int ?? 0) != 0 { dashed.insert(i) } }
        }
        var out: [(Double, Curve)] = [], p = 0, f = 0
        for (i, c) in n.enumerated() where c > 0 {
            guard (p + c) * 2 <= P.count else { break }
            let bez = (c - 1) % 3 == 0, anchors = bez ? (c - 1) / 3 + 1 : c
            let pts = (p..<p + c).map { (P[$0 * 2], P[$0 * 2 + 1]) }
            if pts.allSatisfy({ Foreign.ok($0.0) && Foreign.ok($0.1) }) {
                out.append((Double(i), Curve(p: pts, w: i < W.count && W[i].isFinite ? W[i] : 2, f: f + anchors <= F.count ? Array(F[f..<f + anchors]) : [], rgba: i * 4 + 3 < C.count ? Array(C[(i * 4)..<(i * 4 + 4)]) : [0, 0, 0, 255],
                                            style: i < S.count ? Int(S[i]) : nil, bez: bez, dash: dashed.contains(i))))
            }
            p += c; f += anchors
        }
        if let s = BPlist.parse(d("shapes")) as? [String: Any], let l = s["shapes"] as? [Any] { note.lose("shapes", l.count) }
        for g in a.array(a.get(hash, "groupsArrays")) {
            guard let m = BPlist.parse(a.data(g)) as? [String: Any], let ink = m["inkGroup"] as? [String: Any] else { continue }
            let z = ((m["index"] as? NSNumber)?.doubleValue ?? Double(out.count)) + 0.5
            let t = (ink["transform"] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
            for o in ink["inkGroupObjects"] as? [[String: Any]] ?? [] {
                guard (o["type"] as? NSNumber)?.intValue == 1, let b = o["object"] as? Data, let inner = Archive(b) else { continue }
                for (_, c) in collect(inner, inner.root, depth + 1, &note) {
                    var c = c
                    if t.count >= 6 { c.p = c.p.map { (t[0] * $0.0 + t[2] * $0.1 + t[4], t[1] * $0.0 + t[3] * $0.1 + t[5]) }; c.w *= max(0.01, hypot(t[0], t[1])) }
                    out.append((z, c))
                }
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
