import Foundation

/// Flexcil (.flx): lists of JSON per page, everything measured in page widths.
enum FlexcilRead {
    static func read(_ z: ZipFile, pdfSizes: (Data) -> [(Double, Double)]) -> FNote? {
        func json(_ f: String) -> Any? { z.read(f).flatMap(Foreign.json) }
        guard let pages = json("pages.index") as? [Any] else { return nil }
        var n = FNote(), sizes: [String: [(Double, Double)]] = [:]
        n.title = ((json("info") as? [String: Any])?["name"] as? String) ?? ""
        for e in pages.prefix(5000) {
            let e = e as? [String: Any] ?? [:], fr = e["frame"] as? [String: Any] ?? [:]
            var p = FPage(w: 768, h: 1024)
            if let a = e["attachmentPage"] as? [String: Any], let f = a["file"] as? String, !f.contains("/") {
                if sizes[f] == nil { let d = z.read("attachment/PDF/" + f); sizes[f] = d.map(pdfSizes) ?? []; if sizes[f]?.isEmpty == false { n.pdfs[f] = d } }
                let i = (a["index"] as? NSNumber)?.intValue ?? 0
                if let s = sizes[f], s.indices.contains(i) { p.pdf = (f, i); (p.w, p.h) = s[i] } else { n.lose("PDF pages") }
            }
            if let w = Foreign.num(fr["width"]), let h = Foreign.num(fr["height"]), w >= 1, h >= 1, w < 1e5, h < 1e5 { (p.w, p.h) = (w, h) }
            if let k = e["key"] as? String, !k.isEmpty, !k.contains("/") { fill(&p, k, { ((json("objects/\(k).\($0)") as? [Any]) ?? []).compactMap { $0 as? [String: Any] } }, z, &n) }
            n.pages.append(p)
        }
        return n
    }
    private static func fill(_ p: inout FPage, _ key: String, _ layer: (String) -> [[String: Any]], _ z: ZipFile, _ n: inout FNote) {
        // drawings and shapes in the order they lie
        var by: [String: (Bool, [String: Any])] = [:], rest: [(Bool, [String: Any])] = [], ids: [String] = []
        for (shape, l) in [(false, layer("drawings")), (true, layer("shapes"))] { for o in l { if let k = o["key"] as? String, by[k] == nil { by[k] = (shape, o); ids.append(k) } else { rest.append((shape, o)) } } }
        var all: [(Bool, [String: Any])] = []
        for k in layer("objects").compactMap({ $0["key"] as? String }) + ids { if let o = by.removeValue(forKey: k) { all.append(o) } }
        for (shape, o) in all + rest { if let s = shape ? self.shape(o, p.w) : drawing(o, p.w) { p.ink.append(s) } else { n.lose("strokes") } }
        for o in layer("texts") { if let t = text(o, p.w, p.h) { p.texts.append(t) } }
        for o in layer("images") {
            guard let k = o["key"] as? String, !k.contains("/"), let f = frame(o), let d = z.read("attachment/image/" + k), Foreign.kind(d) != .other else { n.lose("pictures"); continue }
            // heights are in page heights, or in page widths when that fits the picture better
            var sy = p.h
            if let px = Foreign.pixels(d), px.0 > 0, px.1 > 0 { let a = px.0 / px.1; if abs(log(f.2 * p.w / (f.3 * p.w) / a)) + 0.05 < abs(log(f.2 * p.w / (f.3 * p.h) / a)) { sy = p.w } }
            p.pics.append(FPic(x: f.0 * p.w, y: f.1 * sy, w: f.2 * p.w, h: f.3 * sy, data: d, turn: (Foreign.num(o["rotate"]) ?? 0) * 180 / .pi))
        }
        n.lose("covers", layer("maskings").count); n.lose("links", layer("hyperlinks").count)
    }
    private static func frame(_ o: [String: Any]) -> (Double, Double, Double, Double)? {
        let f = o["frame"] as? [String: Any] ?? [:], v = ["x", "y", "width", "height"].compactMap { Foreign.num(f[$0]) }
        return v.count == 4 && v[2] > 0 && v[3] > 0 && v.allSatisfy { abs($0) < 100 } ? (v[0], v[1], v[2], v[3]) : nil
    }
    /// A count, then x, y and width for each point, from the start.
    private static func points(_ o: [String: Any], _ w: Double) -> [(x: Double, y: Double, w: Double)]? {
        guard let s = o["points"] as? String, let d = Data(base64Encoded: s), d.count >= 16 else { return nil }
        var b = Bytes(d)
        let skip = (d.count - 4) % 12 == 0 ? 4 : (d.count - 8) % 12 == 0 ? 8 : -1
        guard b.skip(skip) else { return nil }
        let st = o["start"] as? [String: Any] ?? [:], sx = Foreign.num(st["x"]) ?? 0, sy = Foreign.num(st["y"]) ?? 0
        var out: [(x: Double, y: Double, w: Double)] = []
        while let x = b.f32(), let y = b.f32(), let t = b.f32() { guard abs(x + sx) < 100, abs(y + sy) < 100, t.isFinite else { return nil }; out.append(((sx + x) * w, (sy + y) * w, max(0.1, min(t, 1) * w))) }
        return out.isEmpty ? nil : out
    }
    private static func drawing(_ o: [String: Any], _ w: Double) -> FInk? {
        points(o, w).map { FInk(pts: $0.flatMap { [$0.x, $0.y, $0.w] }, color: Foreign.argb(o["strokeColor"]) ?? .black, hl: (o["mode"] as? NSNumber)?.intValue == 2, dash: (Foreign.num(o["dashtype"]) ?? 0) == 0 ? nil : "dash") }
    }
    private static func shape(_ o: [String: Any], _ w: Double) -> FInk? {
        guard let p = points(o, w), let a = p.first, let z = p.last else { return nil }
        let lw = a.w, x0 = min(a.x, z.x), x1 = max(a.x, z.x), y0 = min(a.y, z.y), y1 = max(a.y, z.y), cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, rx = (x1 - x0) / 2, ry = (y1 - y0) / 2
        var k = FInk(color: Foreign.argb(o["strokeColor"]) ?? .black, dash: (Foreign.num(o["dashtype"]) ?? 0) == 0 ? nil : "dash")
        var l = p.map { ($0.x, $0.y) }
        switch (o["shapeType"] as? NSNumber)?.intValue ?? 0 {
        case 1: k.pts = Foreign.ellipse(cx, cy, rx, ry, lw); k.closed = true
        case 3: l = [(x0, y0), (x1, y0), (x1, y1), (x0, y1), (x0, y0)]; k.closed = true
        case 4:
            let s = min(64, max(3, (o["sides"] as? NSNumber)?.intValue ?? 5))
            l = (0...s).map { let t = Double($0) / Double(s) * 2 * .pi - .pi / 2; return (cx + rx * cos(t), cy + ry * sin(t)) }; k.closed = true
        case 5: l = [(a.x, a.y), (z.x, z.y)]
        case 6:
            l = [(a.x, a.y), (z.x, z.y)]
            if let c = (o["controlPoints"] as? [Any])?.first as? [String: Any], let x = Foreign.num(c["x"]), let y = Foreign.num(c["y"]), abs(x) < 100, abs(y) < 100 {
                let c1 = (a.x + (x * w - a.x) * 2 / 3, a.y + (y * w - a.y) * 2 / 3), c2 = (z.x + (x * w - z.x) * 2 / 3, z.y + (y * w - z.y) * 2 / 3)
                k.pts = Foreign.flatten([(a.x, a.y, lw), (z.x, z.y, lw)], [(c1.0, c1.1, c2.0, c2.1)])
            }
        case 7:
            let b = l.count > 1 ? l[l.count - 2] : l[0], d = hypot(z.x - b.0, z.y - b.1)
            if d > 1e-6 {
                let ux = (z.x - b.0) / d, uy = (z.y - b.1) / d, h = min(max(3 * lw, 6), d / 2), c = cos(Double.pi / 6), s = sin(Double.pi / 6)
                l += [(z.x - h * (ux * c - uy * s), z.y - h * (uy * c + ux * s)), (z.x, z.y), (z.x - h * (ux * c + uy * s), z.y - h * (uy * c - ux * s))]
            }
        case 9: if l.count > 2 { l.append(l[0]); k.closed = true }
        default: break
        }
        if k.pts.isEmpty { k.pts = Foreign.lines(l, lw) }
        if k.closed, let f = Foreign.argb(o["fillColor"]), f.a > 0 { k.fill = f }
        return k
    }
    private static func text(_ o: [String: Any], _ w: Double, _ h: Double) -> FText? {
        guard let f = frame(o) else { return nil }
        var runs: [FRun] = []
        for c in o["columns"] as? [Any] ?? [] {
            let p = (c as? [String: Any])?["p"]
            for q in p as? [Any] ?? [p as Any] {
                for s in (q as? [String: Any])?["span"] as? [Any] ?? [] {
                    guard let s = s as? [String: Any], let t = s["text"] as? String else { continue }
                    let y = s["style"] as? [String: Any] ?? [:], font = ((y["font-family"] as? String) ?? "").lowercased(), wt = "\(y["font-weight"] ?? "")".lowercased()
                    runs.append(FRun(text: t, bold: wt.contains("bold") || (Int(wt) ?? 0) >= 600 || font.contains("bold"), italic: "\(y["font-style"] ?? "")".contains("italic") || font.contains("italic"),
                                     underline: "\(y["text-decoration"] ?? "")".contains("underline"), size: Foreign.num(y["font-size"]).map { $0 * w }.flatMap { $0 > 0 && $0 < 1000 ? $0 : nil }, color: Foreign.argb(y["color"])))
                }
            }
        }
        if let t = o["text"] as? String, t != runs.map(\.text).joined() { var r = runs.first ?? FRun(text: ""); r.text = t; runs = [r] }
        return FText(x: f.0 * w, y: f.1 * h, w: f.2 * w, h: f.3 * h, runs: runs)
    }
}

/// CollaNote (.cnote): a JSON file per page with its ink packed inside.
enum CollaNoteRead {
    /// `pencil` opens Apple's own drawings, which early notes used.
    static func read(_ d: Data, zip: ZipFile?, pdfSizes: (Data) -> [(Double, Double)], pencil: (Data) -> [FInk] = { _ in [] }) -> FNote? {
        func dict(_ d: Data?) -> [String: Any]? { d.flatMap(Foreign.json) as? [String: Any] }
        func b64(_ v: Any?) -> Data? { ((v as? [Any])?.first as? String ?? v as? String).flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) } }
        var note: [String: Any] = [:], pages: [[String: Any]] = [], pdf: (Int) -> Data? = { _ in nil }, n = FNote()
        if let z = zip {
            func base(_ s: String) -> String { (s as NSString).lastPathComponent }
            let l = z.names.filter { !$0.hasPrefix("__MACOSX") && !base($0).hasPrefix("._") }
            if l.count == 1, l[0].hasSuffix(".cnote"), let i = z.read(l[0]) { return read(i, zip: ZipFile(i), pdfSizes: pdfSizes, pencil: pencil) }
            guard let root = l.filter({ ["note without pdf.cnote", "basenote.cdat", "manifest.cnm"].contains(base($0)) || $0.hasSuffix(".cpage") }).map({ ($0 as NSString).deletingLastPathComponent }).min(by: { $0.count < $1.count }) else { return nil }
            let at = root.isEmpty ? "" : root + "/"
            let names = ["basenote.cdat", "note without pdf.cnote"]
            note = (l.contains(at + "manifest.cnm") ? names : names.reversed()).lazy.compactMap { dict(z.read(at + $0)) }.first ?? [:]
            let files = l.filter { ($0 as NSString).deletingLastPathComponent == root && $0.hasSuffix(".cpage") }.compactMap { f in Int(base(f).dropLast(6)).map { ($0, f) } }.sorted { $0.0 < $1.0 }
            pages = files.map { dict(z.read($0.1)) ?? [:] }
            pdf = { z.read(at + "\($0).pdf") }
            for f in l where ["m4a", "caf", "aac", "wav", "mp3"].contains((f as NSString).pathExtension.lowercased()) { if let a = z.read(f) { n.sounds.append((base(f), a)) } }
            n.title = (root as NSString).lastPathComponent
        } else if let j = dict(d) {
            note = j; pages = (j["pages"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? (j["_dkDrawing"] != nil || j["drawing"] != nil ? [j] : [])
        }
        guard !pages.isEmpty else { return nil }
        if let t = note["name"] as? String, !t.isEmpty { n.title = t }
        let inline = note["importedPdfDatas"] as? [Any] ?? []
        func file(_ i: Int) -> Data? { pdf(i) ?? (inline.indices.contains(i) ? [b64(inline[i])] + ((inline[i] as? [String: Any])?.values.map { b64($0) } ?? []) : []).compactMap { $0 }.first { Foreign.kind($0) == .pdf } }
        func pair(_ v: Any?) -> (Double, Double)? { (v as? [Any]).flatMap { a in a.count >= 2 ? Foreign.num(a[0]).flatMap { x in Foreign.num(a[1]).map { (x, $0) } } : nil } }
        let size = pair(note["size"]).flatMap { $0.0 >= 1 && $0.1 >= 1 ? $0 : nil } ?? (1050, 1485)
        let look = ((note["paperOrTemplate"] as? String) ?? "").lowercased(), paper = look.contains("line") ? "lined" : look.contains("grid") || look.contains("square") ? "grid" : look.contains("dot") ? "dots" : "blank"
        var sizes: [Int: [(Double, Double)]] = [:], scale: Double?
        for (k, j) in pages.prefix(5000).enumerated() {
            var p = FPage(), s = 72 / 25.4 * 0.2
            if let q = j["pdfPointer"] as? [String: Any], let f = (q["pdfIndex"] as? NSNumber)?.intValue, let i = (q["pageIndex"] as? NSNumber)?.intValue {
                if sizes[f] == nil { let d = file(f); sizes[f] = d.map(pdfSizes) ?? []; if sizes[f]?.isEmpty == false { n.pdfs["\(f)"] = d } }
                if let z = sizes[f], z.indices.contains(i) { p.pdf = ("\(f)", i); (p.w, p.h) = z[i]; s = p.w / size.0; scale = s } else { n.lose("PDF pages") }
            }
            if p.pdf == nil { s = scale ?? s; p.w = size.0 * s; p.h = size.1 * s; p.paper = paper }
            if let old = (j["drawing"] as? String).flatMap({ b64($0) }), !old.isEmpty {
                // early notes counted down through the whole notebook
                var ink = pencil(old); let ys = ink.flatMap { q in stride(from: 1, to: q.pts.count, by: 3).map { q.pts[$0] } }, off = Double(k) * size.1
                let dy = k > 0 && (ys.max() ?? 0) > 1.25 * size.1 && (ys.min() ?? 0) >= off - 0.25 * size.1 ? off : 0
                for i in ink.indices { for m in stride(from: 0, to: ink[i].pts.count - 2, by: 3) { ink[i].pts[m] *= s; ink[i].pts[m + 1] = (ink[i].pts[m + 1] - dy) * s; ink[i].pts[m + 2] *= s } }
                p.ink += ink
            }
            for l in (j["_dkDrawing"] as? [Any]) ?? [j["_dkDrawing"]].compactMap({ $0 }) {
                guard let b = b64(l) else { n.lose("strokes"); continue }
                for f in fields([UInt8](b)) where f.n == 1 { if let r = f.raw { if let q = stroke(r, s) { p.ink.append(q) } else { n.lose("strokes") } } }
            }
            for a in (j["attachments"] as? [Any] ?? []).compactMap({ $0 as? [String: Any] }) {
                let isText = a["type"] as? String == "text"
                guard let c = pair(a["center"]), let bd = a["bound"] as? [Any], let m = bd.count == 2 ? pair(bd[1]) ?? pair(bd) : pair(bd), m.0 > 0, m.1 > 0 else { n.lose(isText ? "text boxes" : "pictures"); continue }
                let w = m.0 * size.0 * s, h = m.1 * size.1 * s, x = c.0 * size.0 * s - w / 2, y = c.1 * size.1 * s - h / 2
                if isText {
                    guard let runs = b64(a["attStringData"]).flatMap({ words($0, s) }), !runs.map(\.text).joined().hasPrefix("This Sticker should be") else { n.lose("text boxes"); continue }
                    p.texts.append(FText(x: x, y: y, w: w, h: h, runs: runs))
                } else if let d = b64(a["imageInData"]), Foreign.kind(d) != .other { p.pics.append(FPic(x: x, y: y, w: w, h: h, data: d, turn: Foreign.num(a["rotatedDegree"]) ?? 0)) } else { n.lose("pictures") }
            }
            n.pages.append(p)
        }
        return n
    }
    /// A protobuf message's fields.
    private static func fields(_ b: [UInt8]) -> [(n: Int, v: Int, f: Double, raw: [UInt8]?)] {
        var r = Bytes(b), out: [(n: Int, v: Int, f: Double, raw: [UInt8]?)] = []
        while r.left > 0, let k = r.varint(), k > 7 {
            switch k & 7 {
            case 0: guard let v = r.varint() else { return out }; out.append((k >> 3, v, 0, nil))
            case 1: guard r.skip(8) else { return out }
            case 2: guard let l = r.varint(), let x = r.take(l) else { return out }; out.append((k >> 3, 0, 0, x))
            case 5: guard let f = r.f32() else { return out }; out.append((k >> 3, 0, f, nil))
            default: return out
            }
        }
        return out
    }
    private static func stroke(_ b: [UInt8], _ s: Double) -> FInk? {
        var k = FInk(), w = 0.0, pts: [(Double, Double, Double)] = []
        for f in fields(b) {
            guard let raw = f.raw else { continue }
            if f.n == 2 { var p = (0.0, 0.0, 0.0); for c in fields(raw) { if c.n == 1 { p.0 = c.f } else if c.n == 2 { p.1 = c.f } else if c.n == 3 { p.2 = c.f } }; if Foreign.ok(p.0), Foreign.ok(p.1) { pts.append(p) } }
            else if f.n == 3 {
                for c in fields(raw) {
                    if c.n == 1 { w = c.f } else if c.n == 3 { k.hl = c.v == 27 }
                    else if c.n == 2, let q = c.raw { var v = [0.0, 0, 0, 0]; for x in fields(q) where (1...4).contains(x.n) { v[x.n - 1] = min(1, max(0, x.f.isFinite ? x.f : 0)) }; k.color = FColor(v[0], v[1], v[2], v[3]) }
                }
            }
        }
        guard !pts.isEmpty else { return nil }
        func good(_ v: Double) -> Bool { v > 0 && v < 1e5 }
        if !good(w) { let l = pts.map(\.2).filter(good).sorted(); w = l.isEmpty ? 1 : l[l.count / 2] }
        k.pts = pts.flatMap { [$0.0 * s, $0.1 * s, (good($0.2) ? $0.2 : w) * s] }
        return k
    }
    /// An archived attributed string.
    private static func words(_ d: Data, _ s: Double) -> [FRun]? {
        guard let a = Archive(d), let t = a.string(a.get(a.root, "NSString")), !t.isEmpty else { return nil }
        let u = Array(t.utf16), at = a.get(a.root, "NSAttributes"), info = a.data(a.get(a.root, "NSAttributeInfo")), list = info.isEmpty ? [] : a.array(at)
        var spans: [(Int, Any?)] = []
        if !list.isEmpty { var b = Bytes(info), n = 0; while let l = b.varint(), let i = b.varint(), list.indices.contains(i), l >= 0, n + l <= u.count { spans.append((l, list[i])); n += l }; if n != u.count { spans = [(u.count, list[0])] } } else { spans = [(u.count, at)] }
        var from = 0, out: [FRun] = []
        for (l, v) in spans {
            let m = a.dict(v), f = m["NSFont"], name = (a.string(a.get(f, "NSName")) ?? a.string(a.get(f, "UIFontName")) ?? "").lowercased(), tr = Int(a.num(a.get(f, "UIFontTraits")) ?? 0)
            out.append(FRun(text: String(decoding: u[from..<from + l], as: UTF16.self), bold: tr & 2 != 0 || name.contains("bold") || name.contains("heavy"), italic: tr & 1 != 0 || name.contains("italic") || name.contains("oblique"),
                            underline: (a.num(m["NSUnderline"]) ?? 0) != 0, size: (a.num(a.get(f, "NSSize")) ?? a.num(a.get(f, "UIFontPointSize"))).flatMap { $0 > 0 && $0 < 1000 ? $0 * s : nil }, color: a.color(m["NSColor"])))
            from += l
        }
        return out
    }
}

/// Nebo (.nebo): MyScript's ink in millimetres, styled by a small style sheet. Its converted text is in a form nobody has worked out.
enum NeboRead {
    private struct Line { let n: Int; let pts: [(Double, Double)]; let force: [UInt8] }
    static func read(_ z: ZipFile) -> FNote? {
        func json(_ f: String) -> [String: Any] { (z.read(f).flatMap(Foreign.json) as? [String: Any]) ?? [:] }
        let meta = json("meta.json"), rel = json("rel.json")
        var n = FNote(), ids: [String] = []
        n.title = (meta["pageTitle"] as? String) ?? (meta["automaticPageTitle"] as? String) ?? ""
        if let l = rel["pages"] as? [Any] { ids = l.compactMap { $0 as? String ?? ($0 as? [String: Any])?["id"] as? String } }
        else if let m = rel["pages"] as? [String: Any] { ids = m.keys.sorted { (Foreign.num($0) ?? .infinity, $0) < (Foreign.num($1) ?? .infinity, $1) } }
        let inside = z.names.filter { $0.hasPrefix("pages/") }.sorted().compactMap { $0.split(separator: "/").dropFirst().first.map(String.init) }
        ids = ids.filter { !$0.isEmpty && !$0.contains("/") }; if ids.isEmpty { ids = inside }
        var seen = Set<String>(); ids = ids.filter { seen.insert($0).inserted }
        for id in ids.prefix(5000) {
            let at = "pages/\(id)/", pm = json(at + "meta.json")
            func box(_ v: Any?) -> (Double, Double, Double, Double)? { let a = (v as? [Any] ?? []).compactMap(Foreign.num); return a.count == 4 && a[2] > 0 && a[3] > 0 ? (a[0], a[1], a[2], a[3]) : nil }
            var (x0, y0, w, h) = box(pm["pageExtent"]) ?? box(meta["pageExtent"]) ?? box((pm["raw-content"] as? [String: Any])?["page-size"]) ?? (0, 0, 210, 297)
            let css = rules(String(decoding: z.read(at + "style.css") ?? Data(), as: UTF8.self))
            var ink = z.read(at + "ink.bink").map { strokes([UInt8]($0), css, &n) } ?? []
            var l = Double.infinity, t = Double.infinity, r = -Double.infinity, b = -Double.infinity
            for s in ink { for i in stride(from: 0, to: s.pts.count - 2, by: 3) { l = min(l, s.pts[i]); r = max(r, s.pts[i]); t = min(t, s.pts[i + 1]); b = max(b, s.pts[i + 1]) } }
            if l < x0 - 1 { w += x0 - l + 5; x0 = l - 5 }; if t < y0 - 1 { h += y0 - t + 5; y0 = t - 5 }
            if r > x0 + w + 1 { w = r - x0 + 5 }; if b > y0 + h + 1 { h = b - y0 + 5 }
            let k = 72 / 25.4
            for i in ink.indices { for j in stride(from: 0, to: ink[i].pts.count - 2, by: 3) { ink[i].pts[j] = (ink[i].pts[j] - x0) * k; ink[i].pts[j + 1] = (ink[i].pts[j + 1] - y0) * k; ink[i].pts[j + 2] *= k } }
            n.pages.append(FPage(w: w * k, h: h * k, ink: ink))
        }
        if z.names.contains(where: { $0.hasSuffix(".bdom") }) { n.lose("converted text") }
        n.lose("pictures", z.names.filter { $0.hasPrefix("objects/") && !$0.hasSuffix("/") }.count)
        return n.pages.isEmpty ? nil : n
    }
    private static func declared(_ s: String) -> [String: String] {
        var o: [String: String] = [:]
        for p in s.split(separator: ";") { let q = p.split(separator: ":", maxSplits: 1); if q.count == 2 { o[q[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = q[1].trimmingCharacters(in: .whitespacesAndNewlines) } }
        return o
    }
    private static func rules(_ s: String) -> [String: [String: String]] {
        var o: [String: [String: String]] = [:]
        for r in s.replacingOccurrences(of: "/\\*[\\s\\S]*?\\*/", with: "", options: .regularExpression).split(separator: "}") {
            let q = r.split(separator: "{", maxSplits: 1); guard q.count == 2 else { continue }
            for n in q[0].split(separator: ",") { o[n.trimmingCharacters(in: .whitespacesAndNewlines), default: [:]].merge(declared(String(q[1]))) { $1 } }
        }
        return o
    }
    private static func strokes(_ b: [UInt8], _ css: [String: [String: String]], _ note: inout FNote) -> [FInk] {
        guard b.starts(with: Array("BINK\0".utf8)) else { note.lose("pages of ink"); return [] }
        var c = Bytes(b); c.p = 5
        func str(_ lim: Int) -> String? { c.u32().flatMap { $0 <= lim ? c.text($0) : nil } }
        func head() -> (Int, Double, Double)? {
            guard c.skip(9), let n = c.u32(), n <= 64 else { return nil }
            for _ in 0..<n { guard str(64) != nil, c.skip(4), let u = c.u32(), u < 2, u == 0 || str(64) != nil else { return nil } }
            guard let l = c.u32(), l <= 4096, c.skip(l), let px = c.u32(), let py = c.u32(), c.skip(5), let k = c.u32(), k <= 200_000 else { return nil }
            func unit(_ p: Int) -> Double { (100...1_000_000).contains(p) ? Double(p) / 2 : 500 }
            return (k, unit(px), unit(py))
        }
        guard let (count, ux, uy) = head() else { note.lose("pages of ink"); return [] }
        var lines: [Line] = [], whole = true
        loop: for k in 0..<count {
            guard let f = c.u32() else { whole = false; break }
            func ok(_ p: [(Double, Double)]) -> Bool { p.allSatisfy { abs($0.0) < 1e5 && abs($0.1) < 1e5 } }
            switch f {
            case 0xffffffff: continue
            case 0x80000000:
                guard c.skip(8), let x = c.f32(), let y = c.f32(), c.skip(6), let n = c.u32(), n > 0, n * 5 <= c.left, let raw = c.take(n * 5) else { whole = false; break loop }
                func d(_ i: Int) -> Double { Double(Int16(truncatingIfNeeded: Int(raw[i]) | Int(raw[i + 1]) << 8)) }
                var p: [(Double, Double)] = [], sx = 0.0, sy = 0.0; p.reserveCapacity(n)
                for i in 0..<n { sx += d(i * 2); sy += d(n * 2 + i * 2); p.append((x + sx / ux, y + sy / uy)) }
                if ok(p) { lines.append(Line(n: k, pts: p, force: Array(raw[(n * 4)...]))) } else { note.lose("strokes") }
            case 0:
                guard c.skip(12), let n = c.u32(), n > 0, n * 16 <= c.left else { whole = false; break loop }
                var p: [(Double, Double)] = []
                for _ in 0..<n { if let x = c.f32(), let y = c.f32() { p.append((x, y)) } }
                _ = c.skip(n * 8)
                if ok(p) { lines.append(Line(n: k, pts: p, force: [])) } else { note.lose("strokes") }
            default: whole = false; break loop
            }
        }
        if !whole { note.lose("strokes") }
        // which strokes wear which style
        var wear: [(String, Int, Int, String)] = []
        if whole, c.skip(4), let n = c.u32(), n <= 100_000, c.skip(1) {
            for i in 0..<n {
                guard i == 0 || c.skip(12), let name = str(4096), let g = c.u32(), g <= 10_000 else { break }
                var sp: [(Int, Int)] = []
                for _ in 0..<g { guard c.skip(4), let a = c.u32(), c.skip(4), let z = c.u32() else { break }; sp.append((min(a, z), max(a, z))) }
                guard let t = str(1 << 20) else { break }
                wear += sp.map { (name, $0.0, $0.1, t) }
            }
        }
        var on: [Int: [(String, String)]] = [:], work = 0
        for (name, a, z, t) in wear {
            guard let i = lines.firstIndex(where: { $0.n >= a }) else { continue }
            for l in lines[i...] { if l.n > z { break }; on[l.n, default: []].append((name, t)); work += 1 }
            if work > 3_000_000 { break }
        }
        let base = (css["ink"] ?? [:]).merging(css["stroke"] ?? [:]) { $1 }
        func number(_ s: String?) -> Double? { s.flatMap { $0.range(of: "[-+]?[0-9]*\\.?[0-9]+", options: .regularExpression).flatMap { r in Double(s![r]) } } }
        return lines.map { l in
            let tags = on[l.n] ?? []
            var own: [String: String] = [:]
            for t in tags where t.0 != ".STYLE" { own.merge(css["." + t.0] ?? [:]) { $1 } }
            for t in tags where t.0 == ".STYLE" { own.merge(declared(t.1.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n")))) { $1 } }
            let all = base.merging(own) { $1 }, brush = (all["-myscript-pen-brush"] ?? "").lowercased()
            let hl = brush.contains("highlighter") || tags.contains { $0.0 == "HIGHLIGHT_STROKES" || $0.0.lowercased().hasPrefix("highlighter") }
            let named = tags.lazy.compactMap { t -> Double? in let p = t.0.split(separator: "-"); return p.count == 2 && (p[0] == "pen" || p[0] == "brush") ? Double(p[1]).map { $0 / 100 } : nil }.first
            let w = number((hl ? own : all)["-myscript-pen-width"]).flatMap { $0 > 0 && $0 <= 100 ? $0 : nil } ?? named ?? (hl ? 5 : 0.625)
            let soft = max(0, min(2, number(all["-myscript-pen-pressure-sensitivity"]) ?? (hl ? 0 : 0.8)))
            let col = all["color"].flatMap { s in s.range(of: "#[0-9a-fA-F]{3,8}", options: .regularExpression).flatMap { FColor(String(s[$0])) } } ?? .black
            let live = l.force.count == l.pts.count && l.pts.count > 1 && soft > 0 && Int(l.force.max()!) - Int(l.force.min()!) > 1
            var k = FInk(color: col, hl: hl)
            for (i, p) in l.pts.enumerated() {
                var t = w
                if live { let f: Double = Double(l.force[i]) / 255 - 0.29; t = (named ?? w) * min(3, max(0.2, 1 + soft * 2.43 * f)) }
                k.pts += [p.0, p.1, t]
            }
            return k
        }
    }
}
