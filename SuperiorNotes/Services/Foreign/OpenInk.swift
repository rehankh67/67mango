import Foundation

/// Xournal++ (.xopp, .xoj): XML, usually gzipped, sometimes a zip with the PDF inside.
enum XournalRead {
    static func read(_ root: XNode, pdf: (String) -> Data?, pdfSizes: (Data) -> [(Double, Double)]) -> FNote? {
        guard root.name == "xournal" || root.name == "MrWriter" else { return nil }
        var note = FNote(), sizes: [(Double, Double)] = [], file: String?
        func nums(_ s: String) -> [Double] { s.split { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }.compactMap { Double($0) } }
        for p in root.all("page") {
            var page = FPage(); page.w = Double(p.attr("width") ?? "") ?? 612; page.h = Double(p.attr("height") ?? "") ?? 792
            guard page.w > 10, page.h > 10, page.w < 1e5, page.h < 1e5 else { continue }
            if let b = p.all("background").first {
                if b.attr("type") == "pdf" {
                    if let f = b.attr("filename"), file == nil, let d = pdf(f) { let s = pdfSizes(d); if !s.isEmpty { file = f; sizes = s; note.pdfs[f] = d } }
                    let n = (Int((b.attr("pageno") ?? "1").filter(\.isNumber)) ?? 1) - 1
                    if let f = file, n >= 0, n < sizes.count { page.pdf = (f, n) } else { note.lose("PDF pages") }
                } else if b.attr("type") == "solid" { page.paper = ["lined": "lined", "ruled": "lined", "graph": "grid", "dotted": "dots", "isodotted": "dots"][b.attr("style") ?? ""] ?? "blank" }
            }
            for s in p.all("stroke") {
                let xy = nums(s.text), w = nums(s.attr("width") ?? "1.41"), n = xy.count / 2
                guard n > 0, xy.allSatisfy(Foreign.ok) else { continue }
                let tool = s.attr("tool") ?? "pen"
                if tool == "eraser" { continue }
                var k = FInk(); k.hl = tool == "highlighter"; k.color = FColor(s.attr("color") ?? "black") ?? .black
                let w0 = w.first ?? 1.41
                for i in 0..<n { let wi = w.count > 1 ? w[min(w.count - 1, i + 1)] : w0; k.pts += [xy[i * 2], xy[i * 2 + 1], wi] }
                k.dash = (s.attr("style") ?? "plain").hasPrefix("dash") ? "dash" : s.attr("style") == "dot" ? "dot" : nil
                if let f = Double(s.attr("fill") ?? ""), f > 0 { var c = k.color; c.a = f / 255; k.fill = c; k.closed = true }
                page.ink.append(k)
            }
            for t in p.all("text") where !t.text.isEmpty {
                let sz = Double(t.attr("size") ?? "") ?? 12, l = t.text.components(separatedBy: "\n"), f = (t.attr("font") ?? "").lowercased()
                page.texts.append(FText(x: Double(t.attr("x") ?? "") ?? 0, y: Double(t.attr("y") ?? "") ?? 0, w: Double(l.map(\.count).max() ?? 1) * sz * 0.62 + 12, h: Double(l.count) * sz * 1.35,
                                        runs: [FRun(text: t.text, bold: f.contains("bold"), italic: f.contains("italic") || f.contains("oblique"), size: sz, color: FColor(t.attr("color") ?? ""))]))
            }
            for im in p.all("image") + p.all("teximage") {
                func v(_ k: String) -> Double { Double(im.attr(k) ?? "") ?? 0 }
                guard let d = Data(base64Encoded: im.text, options: .ignoreUnknownCharacters), v("right") > v("left"), v("bottom") > v("top") else { note.lose("pictures"); continue }
                page.pics.append(FPic(x: v("left"), y: v("top"), w: v("right") - v("left"), h: v("bottom") - v("top"), data: d))
            }
            note.pages.append(page)
        }
        return note.pages.isEmpty ? nil : note
    }
}

/// Excalidraw scenes (.excalidraw), and the ones Obsidian keeps inside a note (.md), compressed or not.
enum ExcalidrawRead {
    static func obsidian(_ s: String) -> FNote? {
        guard let r = s.range(of: "```(compressed-)?json", options: .regularExpression), let e = s.range(of: "```", range: r.upperBound..<s.endIndex) else { return nil }
        let body = String(s[r.upperBound..<e.lowerBound])
        let json = s[r].contains("compressed") ? LZString.fromBase64(body.filter { !$0.isWhitespace }) : body
        return json.flatMap { read(Data($0.utf8)) }
    }
    static func read(_ d: Data) -> FNote? {
        guard let j = Foreign.json(d) as? [String: Any], let els = j["elements"] as? [[String: Any]] else { return nil }
        let files = j["files"] as? [String: [String: Any]] ?? [:]
        var note = FNote(), frames: [(id: String, name: String, x: Double, y: Double, w: Double, h: Double)] = []
        var items: [String?: ([FInk], [FPic], [FText])] = [:]
        func n(_ e: [String: Any], _ k: String) -> Double { Foreign.num(e[k]) ?? 0 }
        for e in els where (e["isDeleted"] as? Bool) != true {
            let type = e["type"] as? String ?? "", x = n(e, "x"), y = n(e, "y"), w = n(e, "width"), h = n(e, "height"), turn = n(e, "angle"), sw = max(0.5, n(e, "strokeWidth"))
            let alpha = (Foreign.num(e["opacity"]) ?? 100) / 100
            if type == "frame" || type == "magicframe" { frames.append((e["id"] as? String ?? "", e["name"] as? String ?? "", x, y, w, h)); continue }
            var got = items[e["frameId"] as? String] ?? ([], [], [])
            var k = FInk(); k.color = FColor(e["strokeColor"] as? String ?? "") ?? .black; k.color.a *= alpha
            if let f = FColor(e["backgroundColor"] as? String ?? "") { k.fill = f; k.fill?.a *= alpha }
            k.dash = ["dashed": "dash", "dotted": "dot"][e["strokeStyle"] as? String ?? ""]
            let cx = x + w / 2, cy = y + h / 2
            func add(_ p: [Double], closed: Bool = false) { var q = k; q.pts = Foreign.turned(p, about: cx, cy, turn); q.closed = closed; if !closed { q.fill = nil }; got.0.append(q) }
            let pts = (e["points"] as? [Any] ?? []).compactMap { p -> (Double, Double)? in guard let a = p as? [Any], a.count >= 2, let px = Foreign.num(a[0]), let py = Foreign.num(a[1]) else { return nil }; return (x + px, y + py) }
            switch type {
            case "freedraw":
                guard !pts.isEmpty else { continue }
                let ps = (e["pressures"] as? [Any] ?? []).map { Foreign.num($0) ?? 0.5 }, even = (e["simulatePressure"] as? Bool) != false || ps.count < pts.count
                k.hl = alpha < 0.6
                add(pts.enumerated().flatMap { [$1.0, $1.1, even ? sw * 2.4 : Foreign.freehand(sw * 4.25, 0.6, ps[$0])] })
            case "line", "arrow":
                guard pts.count > 1 else { continue }
                var p = pts
                if e["roundness"] as? [String: Any] != nil, pts.count > 2 { p = smooth(pts) }
                let closed = type == "line" && hypot(pts[0].0 - pts[pts.count - 1].0, pts[0].1 - pts[pts.count - 1].1) < 1
                add(Foreign.lines(p, sw), closed: closed)
                if type == "arrow" {
                    func head(_ tip: (Double, Double), _ from: (Double, Double)) {
                        let a = atan2(tip.1 - from.1, tip.0 - from.0), l = min(20 + sw * 2, hypot(tip.0 - from.0, tip.1 - from.1) * 0.5)
                        add(Foreign.lines([(tip.0 - l * cos(a - 0.4), tip.1 - l * sin(a - 0.4)), tip, (tip.0 - l * cos(a + 0.4), tip.1 - l * sin(a + 0.4))], sw))
                    }
                    if !(e["endArrowhead"] is NSNull), e["endArrowhead"] != nil { head(p[p.count - 1], p[max(0, p.count - 2)]) }
                    if !(e["startArrowhead"] is NSNull), e["startArrowhead"] != nil { head(p[0], p[1]) }
                }
            case "rectangle": add(Foreign.lines([(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x, y)], sw), closed: true)
            case "diamond": add(Foreign.lines([(cx, y), (x + w, cy), (cx, y + h), (x, cy), (cx, y)], sw), closed: true)
            case "ellipse": add(Foreign.ellipse(cx, cy, w / 2, h / 2, sw), closed: true)
            case "text":
                let t = e["text"] as? String ?? ""; guard !t.isEmpty else { continue }
                got.2.append(FText(x: x, y: y, w: w + 8, h: h, runs: [FRun(text: t, size: Foreign.num(e["fontSize"]) ?? 20, color: k.color)], align: e["textAlign"] as? String ?? "left"))
            case "image":
                guard let f = files[e["fileId"] as? String ?? ""]?["dataURL"] as? String, let d = Foreign.dataURL(f), w > 0, h > 0 else { note.lose("pictures"); continue }
                got.1.append(FPic(x: x, y: y, w: w, h: h, data: d, turn: turn * 180 / .pi))
            default: note.lose("objects"); continue
            }
            items[e["frameId"] as? String] = got
        }
        // each frame is a page; what's outside them comes after
        for f in frames.sorted(by: { abs($0.y - $1.y) > 40 ? $0.y < $1.y : $0.x < $1.x }) where f.w > 10 && f.h > 10 {
            var p = FPage(); p.w = f.w * 0.75; p.h = f.h * 0.75
            if let g = items.removeValue(forKey: f.id) {
                p.ink = g.0.map { s in var s = s; for i in stride(from: 0, to: s.pts.count - 2, by: 3) { s.pts[i] = (s.pts[i] - f.x) * 0.75; s.pts[i + 1] = (s.pts[i + 1] - f.y) * 0.75; s.pts[i + 2] *= 0.75 }; return s }
                p.pics = g.1.map { var q = $0; q.x = (q.x - f.x) * 0.75; q.y = (q.y - f.y) * 0.75; q.w *= 0.75; q.h *= 0.75; return q }
                p.texts = g.2.map { var q = $0; q.x = (q.x - f.x) * 0.75; q.y = (q.y - f.y) * 0.75; q.w *= 0.75; q.h *= 0.75; for i in q.runs.indices { q.runs[i].size = q.runs[i].size.map { $0 * 0.75 } }; return q }
            }
            note.pages.append(p)
        }
        let rest = items.values.reduce(into: ([FInk](), [FPic](), [FText]())) { $0.0 += $1.0; $0.1 += $1.1; $0.2 += $1.2 }
        if !(rest.0.isEmpty && rest.1.isEmpty && rest.2.isEmpty) || note.pages.isEmpty { note.pages += Foreign.paged(rest.0, rest.1, rest.2, scale: 0.75) }
        return note
    }
    /// A soft curve through points.
    static func smooth(_ p: [(Double, Double)]) -> [(Double, Double)] {
        var out = [p[0]]
        for i in 0..<p.count - 1 {
            let a = p[max(0, i - 1)], b = p[i], c = p[i + 1], d = p[min(p.count - 1, i + 2)]
            for s in 1...12 {
                let t = Double(s) / 12, t2 = t * t, t3 = t2 * t
                func f(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double { 0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (3 * b - a - 3 * c + d) * t3) }
                out.append((f(a.0, b.0, c.0, d.0), f(a.1, b.1, c.1, d.1)))
            }
        }
        return out
    }
}

/// The text compression Obsidian's Excalidraw uses (lz-string, base64 form).
enum LZString {
    static func fromBase64(_ s: String) -> String? {
        var val: [UInt8] = []
        let abc = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=".utf8)
        var map = [Int](repeating: -1, count: 256); for (i, c) in abc.enumerated() { map[Int(c)] = i }
        for c in s.utf8 { let v = map[Int(c)]; if v < 0 { return nil }; val.append(UInt8(v)) }
        guard !val.isEmpty else { return nil }
        var i = 0, pos = 32, cur = Int(val[0])
        i = 1
        func bits(_ n: Int) -> Int {
            var r = 0
            for k in 0..<n { let b = cur & pos; pos >>= 1; if pos == 0 { pos = 32; cur = i < val.count ? Int(val[i]) : 0; i += 1 }; if b > 0 { r |= 1 << k } }
            return r
        }
        var dict: [[UInt16]] = [[], [], []], enlarge = 4, n = 3, out: [UInt16] = []
        let c0: UInt16
        switch bits(2) { case 0: c0 = UInt16(bits(8)); case 1: c0 = UInt16(bits(16)); default: return "" }
        dict.append([c0]); var w = [c0]; out.append(c0)
        while i <= val.count + 1 {
            var c = bits(n)
            if c == 0 || c == 1 { dict.append([UInt16(bits(c == 0 ? 8 : 16))]); c = dict.count - 1; enlarge -= 1 }
            else if c == 2 { return String(decoding: out, as: UTF16.self) }
            if enlarge == 0 { enlarge = 1 << n; n += 1 }
            let e: [UInt16]
            if c < dict.count { e = dict[c] } else if c == dict.count { e = w + [w[0]] } else { return nil }
            out += e
            dict.append(w + [e[0]]); enlarge -= 1
            w = e
            if enlarge == 0 { enlarge = 1 << n; n += 1 }
        }
        return nil
    }
}

/// tldraw files (.tldr).
enum TldrawRead {
    static let colours = ["black": "#1d1d1d", "grey": "#9fa8b2", "light-violet": "#e085f4", "violet": "#ae3ec9", "blue": "#4465e9", "light-blue": "#4ba1f1", "yellow": "#f1ac4b", "orange": "#e16919", "green": "#099268", "light-green": "#4cb05e", "light-red": "#f87777", "red": "#e03131", "white": "#ffffff"]
    static func read(_ d: Data) -> FNote? {
        guard let j = Foreign.json(d) as? [String: Any], let recs = j["records"] as? [[String: Any]] else { return nil }
        var note = FNote(), shapes: [String: [String: Any]] = [:], assets: [String: Data] = [:], pages: [(String, String)] = []
        for r in recs {
            let id = r["id"] as? String ?? ""
            switch r["typeName"] as? String {
            case "shape": shapes[id] = r
            case "page": pages.append((r["index"] as? String ?? "", id))
            case "asset": if let s = (r["props"] as? [String: Any])?["src"] as? String { assets[id] = Foreign.dataURL(s) }
            default: break
            }
        }
        func n(_ m: [String: Any]?, _ k: String) -> Double { Foreign.num(m?[k]) ?? 0 }
        /// Where a shape is on its page, through the groups it's in.
        func place(_ s: [String: Any], _ depth: Int = 0) -> (page: String, x: Double, y: Double, t: Double) {
            let x = n(s, "x"), y = n(s, "y"), t = n(s, "rotation"), pid = s["parentId"] as? String ?? ""
            guard let p = shapes[pid], depth < 30 else { return (pid, x, y, t) }
            let q = place(p, depth + 1)
            return (q.page, q.x + x * cos(q.t) - y * sin(q.t), q.y + x * sin(q.t) + y * cos(q.t), q.t + t)
        }
        func words(_ p: [String: Any]) -> String {
            if let t = p["text"] as? String { return t }
            func walk(_ v: Any?) -> String {
                guard let m = v as? [String: Any] else { return "" }
                if let t = m["text"] as? String { return t }
                let kids: [String] = (m["content"] as? [Any] ?? []).map { walk($0) }
                return kids.joined(separator: m["type"] as? String == "doc" ? "\n" : "")
            }
            return walk(p["richText"])
        }
        for (_, pid) in pages.sorted(by: { $0.0 < $1.0 }) {
            var ink: [FInk] = [], pics: [FPic] = [], texts: [FText] = []
            for s in shapes.values.sorted(by: { ($0["index"] as? String ?? "") < ($1["index"] as? String ?? "") }) {
                let at = place(s); guard at.page == pid else { continue }
                let p = s["props"] as? [String: Any] ?? [:], type = s["type"] as? String ?? ""
                let sw = (["s": 2.0, "m": 3.5, "l": 5, "xl": 10][p["size"] as? String ?? "m"] ?? 3.5) * (Foreign.num(p["scale"]) ?? 1)
                var k = FInk(); k.color = FColor(colours[p["color"] as? String ?? "black"] ?? "#1d1d1d") ?? .black; k.color.a = Foreign.num(s["opacity"]) ?? 1
                k.dash = ["dashed": "dash", "dotted": "dot"][p["dash"] as? String ?? ""]
                func g(_ x: Double, _ y: Double) -> (Double, Double) { (at.x + x * cos(at.t) - y * sin(at.t), at.y + x * sin(at.t) + y * cos(at.t)) }
                func add(_ l: [(Double, Double)], _ w: [Double]? = nil, closed: Bool = false) {
                    var q = k; q.pts = l.enumerated().flatMap { i, c -> [Double] in let r = g(c.0, c.1); return [r.0, r.1, w?[i] ?? sw] }
                    q.closed = closed; if closed, let f = p["fill"] as? String, f != "none" { q.fill = k.color; q.fill?.a = f == "solid" || f == "fill" ? 0.35 : 0.18 }
                    ink.append(q)
                }
                let w = n(p, "w"), h = n(p, "h") + n(p, "growY")
                switch type {
                case "draw", "highlight":
                    var l: [(Double, Double)] = [], ws: [Double] = []
                    for sg in p["segments"] as? [[String: Any]] ?? [] {
                        for q in sg["points"] as? [[String: Any]] ?? [] { l.append((n(q, "x"), n(q, "y"))); ws.append(p["isPen"] as? Bool == true ? Foreign.freehand(sw * 1.3, 0.6, Foreign.num(q["z"]) ?? 0.5) : sw) }
                        if let b = (sg["path"] as? String).flatMap({ Data(base64Encoded: $0) }) { let r = packed(b); l += r.map { ($0.0, $0.1) }; ws += r.map { p["isPen"] as? Bool == true ? Foreign.freehand(sw * 1.3, 0.6, $0.2) : sw } }
                    }
                    guard !l.isEmpty else { note.lose("strokes"); continue }
                    if type == "highlight" { k.hl = true; ws = ws.map { _ in sw * 6 } }
                    add(l, ws, closed: p["isClosed"] as? Bool == true)
                case "geo":
                    let o: [(Double, Double)]
                    switch p["geo"] as? String ?? "rectangle" {
                    case "ellipse", "oval", "cloud": o = (0...60).map { let a = Double($0) / 60 * 2 * .pi; return (w / 2 + w / 2 * cos(a), h / 2 + h / 2 * sin(a)) }
                    case "triangle": o = [(w / 2, 0), (w, h), (0, h), (w / 2, 0)]
                    case "diamond", "rhombus": o = [(w / 2, 0), (w, h / 2), (w / 2, h), (0, h / 2), (w / 2, 0)]
                    default: o = [(0, 0), (w, 0), (w, h), (0, h), (0, 0)]
                    }
                    add(o, closed: true)
                case "line":
                    let pts = ((p["points"] as? [String: [String: Any]])?.values.sorted { ($0["index"] as? String ?? "") < ($1["index"] as? String ?? "") } ?? []).map { (n($0, "x"), n($0, "y")) }
                    if pts.count > 1 { add(p["spline"] as? String == "cubic" && pts.count > 2 ? ExcalidrawRead.smooth(pts) : pts) }
                case "arrow":
                    let a = p["start"] as? [String: Any], b = p["end"] as? [String: Any], A = (n(a, "x"), n(a, "y")), B = (n(b, "x"), n(b, "y"))
                    add([A, B]); let t = atan2(B.1 - A.1, B.0 - A.0), l = min(8 + sw * 4, hypot(B.0 - A.0, B.1 - A.1) / 2)
                    add([(B.0 - l * cos(t - 0.45), B.1 - l * sin(t - 0.45)), B, (B.0 - l * cos(t + 0.45), B.1 - l * sin(t + 0.45))])
                case "image": if let d = assets[p["assetId"] as? String ?? ""], w > 0, h > 0 { let c = g(w / 2, h / 2); pics.append(FPic(x: c.0 - w / 2, y: c.1 - h / 2, w: w, h: h, data: d, turn: at.t * 180 / .pi)) } else { note.lose("pictures") }
                case "text", "note", "group", "frame": break
                default: note.lose("objects")
                }
                let t = words(p)
                if !t.isEmpty, type != "frame" {
                    let fs = (["s": 18.0, "m": 24, "l": 36, "xl": 44][p["size"] as? String ?? "m"] ?? 24) * (Foreign.num(p["scale"]) ?? 1), bw = type == "note" ? 200 : w > 10 ? w : 300
                    let c = g(type == "geo" ? 8 : 0, type == "geo" ? max(0, h / 2 - fs * 0.7) : 0)
                    texts.append(FText(x: c.0, y: c.1, w: bw - (type == "geo" ? 16 : 0), h: fs * 1.4, runs: [FRun(text: t, size: fs, color: k.color)], align: type == "geo" || type == "note" ? "center" : "left"))
                }
            }
            if !(ink.isEmpty && pics.isEmpty && texts.isEmpty) { note.pages += Foreign.paged(ink, pics, texts, scale: 0.75) }
        }
        if note.pages.isEmpty { note.pages = [FPage()] }
        return note
    }
    /// Newer files pack points: the first as three floats, then steps as half-size floats.
    static func packed(_ d: Data) -> [(Double, Double, Double)] {
        var b = Bytes(d), out: [(Double, Double, Double)] = []
        guard var x = b.f32(), var y = b.f32(), var z = b.f32() else { return [] }
        out.append((x, y, z))
        func half(_ v: Int) -> Double { let s = v & 0x8000 != 0 ? -1.0 : 1, e = v >> 10 & 31, f = Double(v & 1023) / 1024; return e == 0 ? s * f * pow(2, -14) : e == 31 ? .nan : s * (1 + f) * pow(2, Double(e - 15)) }
        while let a = b.u16(), let c = b.u16(), let e = b.u16() { x += half(a); y += half(c); z += half(e); guard Foreign.ok(x), Foreign.ok(y) else { break }; out.append((x, y, min(1, max(0, z)))) }
        return out
    }
}

/// Rnote (.rnote): gzipped JSON, one endless page.
enum RnoteRead {
    static func read(_ d: Data) -> FNote? {
        guard let j = Foreign.json(d) as? [String: Any], let data = j["data"] as? [String: Any] else { return nil }
        let engine = data["engine_snapshot"] as? [String: Any], snap = (data["store_snapshot"] ?? engine?["store_snapshot"] ?? engine) as? [String: Any] ?? data
        let doc = (data["document"] ?? engine?["document"]) as? [String: Any], conf = doc?["config"] as? [String: Any] ?? doc, fmt = conf?["format"] as? [String: Any]
        guard let comps = snap["stroke_components"] as? [[String: Any]] else { return nil }
        let scale = 72 / (Foreign.num(fmt?["dpi"]) ?? 96)
        func pos(_ v: Any?) -> (Double, Double)? { guard let a = v as? [Any], a.count >= 2, let x = Foreign.num(a[0]), let y = Foreign.num(a[1]) else { return nil }; return (x, y) }
        func el(_ v: Any?) -> (Double, Double, Double)? { guard let m = v as? [String: Any], let p = pos(m["pos"]) else { return nil }; return (p.0, p.1, Foreign.num(m["pressure"]) ?? 0.5) }
        func colour(_ v: Any?) -> FColor? { guard let m = v as? [String: Any], let r = Foreign.num(m["r"]), let g = Foreign.num(m["g"]), let b = Foreign.num(m["b"]) else { return nil }; return FColor(r, g, b, Foreign.num(m["a"]) ?? 1) }
        var note = FNote(), ink: [FInk] = [], texts: [FText] = [], pics: [FPic] = []
        for c in comps {
            guard let v = c["value"] as? [String: Any], let (kind, body) = v.first, let m = body as? [String: Any] else { continue }
            func style(_ m: [String: Any]) -> (Double, FColor, Bool, FColor?) { let s = (m["style"] as? [String: Any])?.values.first as? [String: Any]; return (Foreign.num(s?["stroke_width"]) ?? 2, colour(s?["stroke_color"]) ?? .black, s?["pressure_curve"] as? String == "const", colour(s?["fill_color"])) }
            // older files keep the path as a list that starts with a dot
            let list = m["path"] as? [[String: Any]], first = (list?.first?.values.first as? [String: Any]).flatMap { $0["element"] ?? $0["start"] }
            let path = m["path"] as? [String: Any] ?? list.map { ["start": first as Any, "segments": Array($0.dropFirst())] }
            if kind == "brushstroke", let path, let st = el(path["start"]) {
                let (w, col, even, _) = style(m)
                func wd(_ p: Double) -> Double { even ? w : max(0.3, w * p * 2 * 0.75) }
                var a = [(x: st.0, y: st.1, w: wd(st.2))], h: [(Double, Double, Double, Double)] = []
                for s in path["segments"] as? [[String: Any]] ?? [] {
                    guard let g = s.values.first as? [String: Any], let e = el(g["end"]) else { continue }
                    let p = a[a.count - 1]
                    if let c1 = pos(g["cp1"]), let c2 = pos(g["cp2"]) { h.append((c1.0, c1.1, c2.0, c2.1)) }
                    else if let q = pos(g["cp"]) { h.append((p.x + 2 / 3 * (q.0 - p.x), p.y + 2 / 3 * (q.1 - p.y), e.0 + 2 / 3 * (q.0 - e.0), e.1 + 2 / 3 * (q.1 - e.1))) }
                    else { h.append((p.x, p.y, e.0, e.1)) }
                    a.append((x: e.0, y: e.1, w: wd(e.2)))
                }
                var k = FInk(); k.color = col; k.hl = col.a < 0.6; k.pts = Foreign.flatten(a, h); ink.append(k)
            } else if kind == "shapestroke", let sh = m["shape"] as? [String: Any], let (name, g0) = sh.first, let g = g0 as? [String: Any] {
                let (w, col, _, fill) = style(m)
                var k = FInk(); k.color = col
                func affine(_ v: Any?) -> [Double] { ((v as? [String: Any])?["affine"] as? [Any] ?? []).compactMap { Foreign.num($0) } }
                if let a = pos(g["start"]), let b = pos(g["end"]) {
                    var c: (Double, Double, Double, Double)?
                    if let p = pos(g["cp1"]), let q = pos(g["cp2"]) { c = (p.0, p.1, q.0, q.1) } else if let p = pos(g["cp"]) { c = (a.0 + 2 / 3 * (p.0 - a.0), a.1 + 2 / 3 * (p.1 - a.1), b.0 + 2 / 3 * (p.0 - b.0), b.1 + 2 / 3 * (p.1 - b.1)) }
                    k.pts = c.map { Foreign.flatten([(a.0, a.1, w), (b.0, b.1, w)], [$0]) } ?? Foreign.lines([a, b] + (name == "arrow" ? NotabilityRead.arrow(a, b, w) : []), w)
                }
                else if let t = Optional(affine(g["transform"])), t.count >= 8 {
                    func at(_ x: Double, _ y: Double) -> (Double, Double) { (t[0] * x + t[3] * y + t[6], t[1] * x + t[4] * y + t[7]) }
                    if name == "rect", let he = pos((g["cuboid"] as? [String: Any])?["half_extents"]) { k.pts = Foreign.lines([at(-he.0, -he.1), at(he.0, -he.1), at(he.0, he.1), at(-he.0, he.1), at(-he.0, -he.1)], w) }
                    else if let r = pos(g["radii"]) { k.pts = Foreign.lines((0...60).map { let a = Double($0) / 60 * 2 * .pi; return at(r.0 * cos(a), r.1 * sin(a)) }, w) }
                    k.closed = true; k.fill = fill.flatMap { $0.a > 0 ? $0 : nil }
                }
                if k.pts.isEmpty { note.lose("shapes") } else { ink.append(k) }
            } else if kind == "textstroke", let t = m["text"] as? String, !t.isEmpty {
                let a = ((m["transform"] as? [String: Any])?["affine"] as? [Any] ?? []).compactMap { Foreign.num($0) }, s = m["text_style"] as? [String: Any]
                let fs = Foreign.num(s?["font_size"]) ?? 32, l = t.components(separatedBy: "\n")
                texts.append(FText(x: a.count > 7 ? a[6] : 0, y: a.count > 7 ? a[7] : 0, w: Foreign.num(s?["max_width"]) ?? Double(l.map(\.count).max() ?? 1) * fs * 0.6 + 10, h: Double(l.count) * fs * 1.3, runs: [FRun(text: t, size: fs, color: colour(s?["color"]))]))
            } else if kind == "bitmapimage", let im = m["image"] as? [String: Any], let s = im["data"] as? String, let raw = Data(base64Encoded: s), let pw = Foreign.num(im["pixel_width"]), let ph = Foreign.num(im["pixel_height"]), let png = Foreign.png([UInt8](raw), Int(pw), Int(ph)),
                      let r = m["rectangle"] as? [String: Any], let he = pos((r["cuboid"] as? [String: Any])?["half_extents"]) {
                let t = ((r["transform"] as? [String: Any])?["affine"] as? [Any] ?? []).compactMap { Foreign.num($0) }
                guard t.count > 7 else { note.lose("pictures"); continue }
                let w = 2 * he.0 * hypot(t[0], t[1]), h = 2 * he.1 * hypot(t[3], t[4])
                pics.append(FPic(x: t[6] - w / 2, y: t[7] - h / 2, w: w, h: h, data: png, turn: atan2(t[1], t[0]) * 180 / .pi))
            } else { note.lose("pictures") }
        }
        note.pages = Foreign.paged(ink, pics, texts, scale: scale)
        let pat = ((conf?["background"] as? [String: Any])?["pattern"] as? String) ?? ""
        for i in note.pages.indices { note.pages[i].paper = pat.contains("dot") ? "dots" : pat.contains("grid") ? "grid" : pat.contains("line") ? "lined" : "blank" }
        return note
    }
}

/// InkML (.inkml): W3C's ink, which Word, PowerPoint and many pen apps write.
enum InkMLRead {
    static func read(_ root: XNode) -> FNote? {
        guard root.name.hasSuffix("ink") else { return nil }
        var brushes: [String: (w: Double, c: FColor, hl: Bool)] = [:]
        for b in root.all("brush") {
            var w = 1.5, c = FColor.black, hl = false
            for p in b.all("brushProperty") {
                let v = p.attr("value") ?? ""
                switch p.attr("name") {
                case "width": if let x = Double(v) { w = x * (["cm": 72 / 2.54, "mm": 7.2 / 2.54, "in": 72][p.attr("units") ?? "cm"] ?? 1) }
                case "color": c = FColor(v) ?? c
                case "transparency": if let t = Double(v) { c.a = 1 - t / 255 }
                case "rasterOp": hl = v == "maskPen"
                default: break
                }
            }
            brushes["#" + (b.attrs["xml:id"] ?? b.attr("id") ?? "")] = (w, c, hl)
        }
        // what each number of a point is, and how long a unit is
        let ch = root.all("traceFormat").first?.all("channel") ?? []
        let names = ch.map { $0.attr("name") ?? "" }, ix = names.firstIndex(of: "X") ?? 0, iy = names.firstIndex(of: "Y") ?? 1, fi = names.firstIndex(of: "F")
        let fmax = fi.flatMap { Double(ch[$0].attr("max") ?? "") } ?? 1
        var unit: Double? = ["cm": 72 / 2.54, "mm": 7.2 / 2.54, "in": 72, "himetric": 72 / 2540.0][(ix < ch.count ? ch[ix].attr("units") : nil) ?? ""]
        if let r = root.all("channelProperty").first(where: { $0.attr("channel") == "X" && $0.attr("name") == "resolution" }), let v = Double(r.attr("value") ?? ""), v > 0 { unit = (["1/cm": 72 / 2.54, "1/mm": 7.2 / 2.54, "1/in": 72][r.attr("units") ?? "1/cm"] ?? 1) / v }
        var all: [(pts: [[Double]], b: String)] = [], far = 0.0
        for t in root.all("trace") {
            var pts: [[Double]] = [], v: [Double] = [], dv: [Double] = [], mode: [Character] = []
            for p in t.text.split(separator: ",") {
                // numbers may run together ("10'5-3"): ' starts differences, " differences of differences, ! plain values
                var vals: [(Character?, Double)] = [], cur = "", pre: Character?
                func end() { if let x = Double(cur) { vals.append((pre, x)); pre = nil }; cur = "" }
                for c in p { if c.isNumber || c == "." || c == "e" || c == "E" { cur.append(c) } else if c == "-" || c == "+" { if cur.last == "e" || cur.last == "E" { cur.append(c) } else { end(); cur = String(c) } } else { end(); if "'\"!".contains(c) { pre = c } } }
                end()
                if v.isEmpty { v = vals.map { _ in 0 }; dv = v; mode = vals.map { _ in "!" } }
                for (i, x) in vals.enumerated() where i < v.count {
                    if let m = x.0 { mode[i] = m }
                    switch mode[i] { case "'": dv[i] = x.1; v[i] += x.1; case "\"": dv[i] += x.1; v[i] += dv[i]; default: v[i] = x.1 }
                }
                if v.count > max(ix, iy) { pts.append(v); far = max(far, abs(v[ix]), abs(v[iy])) }
            }
            if !pts.isEmpty { all.append((pts, t.attr("brushRef") ?? "")) }
        }
        let k = unit ?? (far > 6000 ? 72 / 2540.0 : 0.75)
        let ink = all.map { t -> FInk in
            let b: (w: Double, c: FColor, hl: Bool) = brushes[t.b] ?? brushes.values.first ?? (1.5, .black, false)
            var s = FInk(); s.color = b.c; s.hl = b.hl
            for p in t.pts {
                var w = b.w
                if let fi, fi < p.count { w = Foreign.freehand(b.w, 0.5, p[fi] / max(fmax, 1e-9)) }
                s.pts += [p[ix] * k, p[iy] * k, w]
            }
            return s
        }
        var n = FNote(); n.pages = Foreign.paged(ink, [], []); return ink.isEmpty ? nil : n
    }
}

/// Saber (.sba, .sbn2, .sbn): BSON (or JSON in old files), with pictures and PDFs beside it in the zip.
enum SaberRead {
    static func bson(_ d: Data) -> [String: Any]? {
        let b = [UInt8](d)
        func i32(_ p: Int) -> Int? { p + 4 <= b.count ? Int(Int32(bitPattern: (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[p + $1]) << (8 * UInt32($1)) })) : nil }
        func u64(_ p: Int) -> UInt64? { p + 8 <= b.count ? (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[p + $1]) << (8 * UInt64($1)) } : nil }
        func doc(_ at: Int, _ list: Bool, _ depth: Int) -> (Any, Int)? {
            guard let n = i32(at), n >= 5, at + n <= b.count, depth < 40 else { return nil }
            let end = at + n - 1; var p = at + 4, m: [String: Any] = [:], a: [Any] = []
            while p < end {
                let t = b[p]; p += 1
                guard let z = b[p..<end].firstIndex(of: 0) else { return nil }
                let key = list ? "" : String(decoding: b[p..<z], as: UTF8.self); p = z + 1
                var v: Any = NSNull()
                switch t {
                case 1: guard let x = u64(p) else { return nil }; v = Double(bitPattern: x); p += 8
                case 2, 13, 14: guard let l = i32(p), l >= 1, p + 4 + l <= end else { return nil }; v = String(decoding: b[p + 4..<p + 3 + l], as: UTF8.self); p += 4 + l
                case 3, 4: guard let (x, e) = doc(p, t == 4, depth + 1) else { return nil }; v = x; p = e
                case 5: guard let l = i32(p), l >= 0, p + 5 + l <= end else { return nil }; v = Data(b[p + 5..<p + 5 + l]); p += 5 + l
                case 7: p += 12
                case 8: guard p < end else { return nil }; v = b[p] != 0; p += 1
                case 9, 17, 18: guard let x = u64(p) else { return nil }; v = Int(Int64(bitPattern: x)); p += 8
                case 10: break
                case 16: guard let x = i32(p) else { return nil }; v = x; p += 4
                default: return nil
                }
                if list { a.append(v) } else { m[key] = v }
            }
            return (list ? a : m, at + n)
        }
        return doc(0, false, 0)?.0 as? [String: Any]
    }
    static func read(_ d: Data, asset: (Int) -> Data?, pdfSizes: (Data) -> [(Double, Double)]) -> FNote? {
        var root = bson(d)
        if root == nil { let j = Foreign.json(d); root = j as? [String: Any] ?? (j as? [Any]).map { ["s": $0] } }
        guard let root, root["z"] != nil || root["s"] != nil || root["v"] != nil else { return nil }
        let inline = root["a"] as? [Any], U = 0.595
        func n(_ v: Any?, _ d: Double) -> Double { Foreign.num(v) ?? d }
        func bytes(_ v: Any?) -> Data? { (v as? Data) ?? (v as? String).flatMap { Data(base64Encoded: $0) } ?? (v as? [Any]).map { Data($0.compactMap { Foreign.num($0).map { UInt8(max(0, min(255, $0))) } }) } }
        func file(_ m: [String: Any]) -> Data? { if let i = Foreign.num(m["a"]) { return inline.flatMap { Int(i) < $0.count && i >= 0 ? bytes($0[Int(i)]) : nil } ?? asset(Int(i)) }; return bytes(m["b"]) }
        var note = FNote(), sizes: [Int: [(Double, Double)]] = [:]
        let pat = root["p"] as? String ?? "", paper = ["lined": "lined", "college": "lined", "cornell": "lined", "staffs": "lined", "tablature": "lined", "grid": "grid", "dots": "dots"][pat] ?? "blank"
        let lh = n(root["l"], 40)
        func stroke(_ s: [String: Any], _ k: Double, _ p: inout FPage) {
            let tool = s["ty"] as? String ?? "fountainPen"
            guard !["Eraser", "LaserPointer", "Select", "TextEditingTool"].contains(tool) else { return }
            var i = FInk(); i.hl = tool == "Highlighter"; i.color = Foreign.argb(s["c"]) ?? .black
            let size = min(1000, max(0.1, n(s["s"], 10))), th = max(-1, min(1, n(s["t"], 0.5))), press = s["pe"] as? Bool != false
            let ox = n(s["ox"], 0), oy = n(s["oy"], 0)
            switch s["shape"] as? String {
            case "circle": i.pts = Foreign.ellipse(n(s["cx"], 0) * k, n(s["cy"], 0) * k, n(s["r"], 0) * k, n(s["r"], 0) * k, size * k); i.closed = true
            case "rect": let x = n(s["rl"], 0) * k, y = n(s["rt"], 0) * k, w = n(s["rw"], 0) * k, h = n(s["rh"], 0) * k; i.pts = Foreign.lines([(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x, y)], size * k); i.closed = true
            default:
                for q in s["p"] as? [Any] ?? [] {
                    var x = Double.nan, y = Double.nan, pr: Double?
                    if let d = q as? Data { var b = Bytes(d); x = b.f32() ?? .nan; y = b.f32() ?? .nan; pr = b.f32() } else if let m = q as? [String: Any] { x = n(m["x"], .nan); y = n(m["y"], .nan); pr = Foreign.num(m["p"]) }
                    guard Foreign.ok(x), Foreign.ok(y) else { continue }
                    let pw = press ? pr.map { Foreign.freehand(size, th, $0) } ?? size : size
                    i.pts += [(x + ox) * k, (y + oy) * k, pw * k]
                }
            }
            if !i.pts.isEmpty { p.ink.append(i) }
        }
        func picture(_ m: [String: Any], _ k: Double, _ p: inout FPage) { if let d = file(m), n(m["w"], 0) > 0, n(m["h"], 0) > 0 { p.pics.append(FPic(x: n(m["x"], 0) * k, y: n(m["y"], 0) * k, w: n(m["w"], 0) * k, h: n(m["h"], 0) * k, data: d)) } else { note.lose("pictures") } }
        let W = n(root["w"], 1000), H = n(root["h"], 1400)
        for z in root["z"] as? [Any] ?? [] {
            let m = z as? [String: Any] ?? (z as? [Any]).map { ["w": $0.first ?? W, "h": $0.last ?? H] } ?? [:]
            let w = max(1, n(m["w"], W)), h = max(1, n(m["h"], H))
            var p = FPage(), k = U; p.paper = paper
            if let bg = m["b"] as? [String: Any], let d = file(bg) {
                if Foreign.kind(d) == .pdf {
                    let id = Int(n(bg["a"], -1)), pg = Int(n(bg["pdfi"], 0))
                    if sizes[id] == nil { sizes[id] = pdfSizes(d) }
                    if let s = sizes[id], pg >= 0, pg < s.count { k = s[pg].0 / w; note.pdfs["\(id)"] = d; p.pdf = ("\(id)", pg) }
                } else { p.pics.append(FPic(x: 0, y: 0, w: w * k, h: h * k, data: d)) }
            }
            p.w = w * k; p.h = h * k
            for s in m["s"] as? [Any] ?? [] { if let s = s as? [String: Any] { stroke(s, k, &p) } }
            for s in m["i"] as? [Any] ?? [] { if let s = s as? [String: Any] { picture(s, k, &p) } }
            var runs = (m["q"] as? [Any] ?? []).compactMap { o -> FRun? in
                guard let o = o as? [String: Any], let t = o["insert"] as? String else { return nil }
                let a = o["attributes"] as? [String: Any]
                return FRun(text: t, bold: a?["bold"] as? Bool == true || a?["header"] != nil, italic: a?["italic"] as? Bool == true, underline: a?["underline"] as? Bool == true, size: lh * k * 0.72)
            }
            if !runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let l = runs.last, l.text.hasSuffix("\n") { runs[runs.count - 1].text.removeLast(); _ = l }
                p.texts.append(FText(x: lh * k * 0.5, y: lh * k * 1.2, w: p.w - lh * k, h: lh * k, runs: runs))
            }
            note.pages.append(p)
        }
        // old files: everything in one list, each thing saying its page
        for (key, pic) in [("s", false), ("i", true)] {
            for s in root[key] as? [Any] ?? [] {
                guard let s = s as? [String: Any] else { continue }
                let i = Int(n(s["i"], 0)); guard i >= 0, i < 2000 else { continue }
                while note.pages.count <= i { var p = FPage(); p.w = W * U; p.h = H * U; p.paper = paper; note.pages.append(p) }
                var p = note.pages[i]
                if pic { picture(s, U, &p) } else { stroke(s, U, &p) }
                note.pages[i] = p
            }
        }
        return note.pages.isEmpty ? nil : note
    }
}
