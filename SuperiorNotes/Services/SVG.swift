import UIKit

/// SVG in and out for whiteboards: ink, shapes, sticky notes and text become SVG; an SVG's lines, curves and
/// shapes come in as shapes you can edit (outline colour, width and fill kept).
enum SVG {
    // MARK: export
    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    static func n(_ v: Double) -> String { let r = (v * 100).rounded() / 100; return r == r.rounded() ? String(Int(r)) : String(r) }
    /// The page's items inside `box` (page units) as an SVG document.
    static func make(_ p: Page, box b: [Double], pkg: URL, strokes ids: Set<String>? = nil, objects oids: Set<String>? = nil) -> String {
        let pad = 10.0, x0 = b[0] - pad, y0 = b[1] - pad, w = b[2] - b[0] + pad * 2, h = b[3] - b[1] + pad * 2
        var o = "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" viewBox=\"\(n(x0)) \(n(y0)) \(n(w)) \(n(h))\" width=\"\(n(w * 1.5))\" height=\"\(n(h * 1.5))\">\n"
        let objs = p.images.filter { oids?.contains($0.id) ?? true }
        for m in objs where m.kind == "image" {
            guard let bl = m.blob, let img = ImageCache.get(pkg, bl), let d = img.jpegData(compressionQuality: 0.85) else { continue }
            o += "<image x=\"\(n(m.x))\" y=\"\(n(m.y))\" width=\"\(n(m.w))\" height=\"\(n(m.h))\" xlink:href=\"data:image/jpeg;base64,\(d.base64EncodedString())\"/>\n"
        }
        for m in objs where m.kind == "text" && m.fill != nil {
            o += "<rect x=\"\(n(m.x))\" y=\"\(n(m.y))\" width=\"\(n(m.w))\" height=\"\(n(m.h))\" rx=\"\(n(min(8, m.w * 0.04)))\" fill=\"\(m.fill!)\"/>\n"
        }
        for s in p.strokes where (ids?.contains(s.id) ?? true) && s.tool != "laser" && s.tool != "tape" && s.pts.count >= 3 {
            if Plots.isPart(s), s.count < 2 { continue }       // (a curve with nothing inside its graph)
            o += graphUnder(s)
            defer { o += graphOver(s) }
            let P = s.pts
            var d = "", first = true, i = 0
            while i + 2 < P.count {
                d += (first || (s.shape == true && P[i + 2] < 0) ? "M" : "L") + "\(n(P[i])) \(n(P[i + 1])) "
                first = false; i += 3
            }
            let col = s.color, wd = s.shape == true ? s.w : Double(StrokeDraw.pw(s, StrokeDraw.avgP(s)))
            let op = s.tool == "hl" ? " stroke-opacity=\"0.38\"" : (s.op ?? 1) < 0.99 ? " stroke-opacity=\"\(n(s.op ?? 1))\"" : ""
            let dash = s.dash == "dash" ? " stroke-dasharray=\"\(n(wd * 3)) \(n(wd * 2))\"" : s.dash == "dot" ? " stroke-dasharray=\"0.1 \(n(wd * 2))\"" : ""
            if s.kind == "fill" { o += "<path d=\"\(d.trimmingCharacters(in: .whitespaces)) Z\" fill=\"\(s.color)\" fill-opacity=\"0.28\"/>\n"; continue }
            let fill = s.fl.map { "fill=\"\($0.prefix(7))\"" + (Hex.alpha($0) < 1 ? " fill-opacity=\"\(n(Hex.alpha($0)))\"" : "") } ?? "fill=\"none\""
            o += "<path d=\"\(d.trimmingCharacters(in: .whitespaces))\" \(fill) stroke=\"\(col)\" stroke-width=\"\(n(wd))\" stroke-linecap=\"\(s.cap == "flat" ? "butt" : "round")\" stroke-linejoin=\"round\"\(op)\(dash)/>\n"
        }
        for m in objs where m.kind == "text" {
            let pd = m.pad ?? 0, size = m.size ?? 18
            let lines = (m.text ?? "").components(separatedBy: "\n")
            for (k, l) in lines.enumerated() where !l.isEmpty {
                o += "<text x=\"\(n(m.x + pd))\" y=\"\(n(m.y + pd + size * (Double(k) * 1.25 + 1)))\" font-family=\"-apple-system, Helvetica, sans-serif\" font-size=\"\(n(size))\" fill=\"\(m.color ?? "#1d1d1f")\"\(m.bold == true ? " font-weight=\"bold\"" : "")>\(esc(l))</text>\n"
            }
        }
        return o + "</svg>\n"
    }

    /// A graph's grid, or its rings and spokes.
    private static func graphUnder(_ s: Stroke) -> String {
        guard s.kind == "axes", var g = s.geo, g.polar == true || g.grid == true else { return "" }
        Shapes.normAxes(&g)
        let u = g.u ?? 1
        var d = ""
        if g.polar == true {
            let l = Shapes.polarLines(g)
            for b in l.rings { let rx = (b[2] - b[0]) / 2, ry = (b[3] - b[1]) / 2, y = (b[1] + b[3]) / 2; d += "M\(n(b[0])) \(n(y)) A\(n(rx)) \(n(ry)) 0 1 0 \(n(b[2])) \(n(y)) A\(n(rx)) \(n(ry)) 0 1 0 \(n(b[0])) \(n(y)) " }
            for q in l.spokes { d += "M\(n(q[0])) \(n(q[1])) L\(n(q[2])) \(n(q[3])) " }
        } else { for q in Shapes.gridLines(g) { d += "M\(n(q[0])) \(n(q[1])) L\(n(q[2])) \(n(q[3])) " } }
        guard !d.isEmpty else { return "" }
        return "<path d=\"\(d.trimmingCharacters(in: .whitespaces))\" fill=\"none\" stroke=\"\(s.color)\" stroke-width=\"\(n(0.8 / u))\" stroke-opacity=\"0.25\"/>\n"
    }
    /// The numbers and names on a graph's axes; a curve's equation and marked points.
    private static func graphOver(_ s: Stroke) -> String {
        guard let g = s.geo else { return "" }
        func text(_ t: String, _ x: Double, _ y: Double, _ size: Double, _ it: Bool) -> String {
            "<text x=\"\(n(x))\" y=\"\(n(y + size * 0.95))\" font-family=\"-apple-system, Helvetica, sans-serif\" font-size=\"\(n(size))\" fill=\"\(s.color)\"\(it ? " font-style=\"italic\"" : "")>\(esc(t))</text>\n"
        }
        func size(_ t: String, _ z: Double, _ it: Bool) -> (w: Double, h: Double) {
            let q = (t as NSString).size(withAttributes: [.font: it ? UIFont.italicSystemFont(ofSize: CGFloat(z)) : UIFont.systemFont(ofSize: CGFloat(z))]); return (Double(q.width), Double(q.height))
        }
        let u = g.u ?? 1
        var o = ""
        if s.kind == "axes", Shapes.hasLabels(g) { for l in Shapes.labels(g, measure: size) { o += text(l.text, l.x, l.y, l.size, l.italic) } }
        guard s.kind == "plot" else { return o }
        if let kp = g.kp {
            var i = 0
            while i + 3 < kp.count {
                o += "<circle cx=\"\(n(kp[i]))\" cy=\"\(n(kp[i + 1]))\" r=\"\(n(2.6 / u))\" fill=\"\(s.color)\"/>\n"
                o += text("(\(Plots.num(kp[i + 2])), \(Plots.num(kp[i + 3])))", kp[i] + 4 / u, kp[i + 1] - 15 / u, 10 / u, false); i += 4
            }
        }
        if let la = g.la, la.count >= 2 { let t = Plots.label(g), z = size(t, 12 / u, true), at = Plots.labelSpot(la, w: z.w, h: z.h, u: u); o += text(t, at.x, at.y, 12 / u, true) }
        return o
    }

    // MARK: import
    struct Shape { var pts: [Double]; var stroke: String; var width: Double; var fill: String? }
    /// The drawable parts of an SVG: each as page-unit points (pressure -1 starts a new piece), fitted into `into`.
    static func parse(_ data: Data, into r: CGRect) -> [Shape] {
        let p = Parser(); let x = XMLParser(data: data); x.delegate = p; x.parse()
        var shapes = p.shapes
        // fit everything into the target box, keeping its proportions
        let all = shapes.flatMap { s in stride(from: 0, to: s.pts.count - 2, by: 3).map { (s.pts[$0], s.pts[$0 + 1]) } }
        guard let minX = all.map(\.0).min(), let maxX = all.map(\.0).max(), let minY = all.map(\.1).min(), let maxY = all.map(\.1).max() else { return [] }
        let sw = max(maxX - minX, 1e-6), sh = max(maxY - minY, 1e-6)
        let k = min(Double(r.width) / sw, Double(r.height) / sh)
        let ox = Double(r.midX) - sw * k / 2 - minX * k, oy = Double(r.midY) - sh * k / 2 - minY * k
        for i in shapes.indices {
            var q = shapes[i].pts; var j = 0
            while j + 2 < q.count { q[j] = q[j] * k + ox; q[j + 1] = q[j + 1] * k + oy; j += 3 }
            shapes[i].pts = q; shapes[i].width = max(0.5, shapes[i].width * k)
        }
        return shapes
    }

    final class Parser: NSObject, XMLParserDelegate {
        var shapes: [Shape] = []
        var styles: [[String: String]] = [[:]]
        var tx: [(Double, Double, Double, Double)] = [(1, 1, 0, 0)]      // scale x, scale y, translate x, translate y
        func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            var st = styles.last ?? [:]
            for (k, v) in a where ["stroke", "fill", "stroke-width"].contains(k) { st[k] = v }
            if let s = a["style"] { for part in s.split(separator: ";") { let kv = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }; if kv.count == 2 { st[kv[0]] = kv[1] } } }
            var t = tx.last ?? (1, 1, 0, 0)
            if let tr = a["transform"] { t = SVG.transform(tr, t) }
            if el == "g" || el == "svg" { styles.append(st); tx.append(t); return }
            var pts: [Double] = []
            func f(_ k: String) -> Double { Double((a[k] ?? "0").replacingOccurrences(of: "px", with: "")) ?? 0 }
            switch el {
            case "path": pts = SVG.path(a["d"] ?? "")
            case "line": pts = [f("x1"), f("y1"), -1, f("x2"), f("y2"), 0.5]
            case "rect":
                let x = f("x"), y = f("y"), w = f("width"), h = f("height")
                pts = [x, y, -1, x + w, y, 0.5, x + w, y + h, 0.5, x, y + h, 0.5, x, y, 0.5]
            case "circle", "ellipse":
                let cx = f("cx"), cy = f("cy"), rx = el == "circle" ? f("r") : f("rx"), ry = el == "circle" ? f("r") : f("ry")
                for k in 0...48 { let a = Double(k) / 48 * 2 * .pi; pts += [cx + rx * cos(a), cy + ry * sin(a), k == 0 ? -1 : 0.5] }
            case "polyline", "polygon":
                let v = SVG.numbers(a["points"] ?? "")
                var j = 0
                while j + 1 < v.count { pts += [v[j], v[j + 1], j == 0 ? -1 : 0.5]; j += 2 }
                if el == "polygon", v.count >= 2 { pts += [v[0], v[1], 0.5] }
            default: return
            }
            guard pts.count >= 6 else { return }
            var j = 0
            while j + 2 < pts.count { pts[j] = pts[j] * t.0 + t.2; pts[j + 1] = pts[j + 1] * t.1 + t.3; j += 3 }
            let stroke = SVG.color(st["stroke"]), fill = SVG.color(st["fill"] ?? (el == "line" || el == "polyline" ? "none" : "#000000"))
            let w = (Double((st["stroke-width"] ?? "1").replacingOccurrences(of: "px", with: "")) ?? 1) * abs(t.0)
            // an outline only when it has one; a shape that's only filled gets a thin outline in its fill colour
            shapes.append(Shape(pts: pts, stroke: stroke ?? fill ?? "#1d1d1f", width: stroke == nil ? 0.6 : w, fill: fill))
        }
        func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
            if el == "g" || el == "svg" { if styles.count > 1 { styles.removeLast() }; if tx.count > 1 { tx.removeLast() } }
        }
    }
    static func numbers(_ s: String) -> [Double] {
        var out: [Double] = [], cur = ""
        func flush() { if let v = Double(cur) { out.append(v) }; cur = "" }
        for ch in s {
            if ch == "-" && !cur.isEmpty && !cur.hasSuffix("e") { flush(); cur = "-" }
            else if ch.isNumber || ch == "." || ch == "e" || ch == "-" {
                if ch == "." && cur.contains(".") && !cur.contains("e") { flush() }
                cur.append(ch)
            } else { flush() }
        }
        flush()
        return out
    }
    static func color(_ v: String?) -> String? {
        guard let v = v?.trimmingCharacters(in: .whitespaces).lowercased(), !v.isEmpty, v != "none", v != "transparent" else { return nil }
        if v.hasPrefix("#") { return v.count == 4 ? "#" + v.dropFirst().map { "\($0)\($0)" }.joined() : String(v.prefix(7)) }
        if v.hasPrefix("rgb") {
            let c = numbers(v); guard c.count >= 3 else { return nil }
            return String(format: "#%02x%02x%02x", Int(min(255, max(0, c[0]))), Int(min(255, max(0, c[1]))), Int(min(255, max(0, c[2]))))
        }
        let named = ["black": "#000000", "white": "#ffffff", "red": "#ff0000", "green": "#008000", "blue": "#0000ff", "gray": "#808080", "grey": "#808080",
                     "orange": "#ffa500", "yellow": "#ffff00", "purple": "#800080", "currentcolor": "#1d1d1f"]
        return named[v]
    }
    static func transform(_ s: String, _ t0: (Double, Double, Double, Double)) -> (Double, Double, Double, Double) {
        var t = t0
        let scan = s.replacingOccurrences(of: ")", with: ")|").split(separator: "|")
        for part in scan {
            let v = numbers(String(part.drop { $0 != "(" }))
            if part.contains("translate") { let dx = v.first ?? 0, dy = v.count > 1 ? v[1] : 0; t = (t.0, t.1, t.2 + dx * t.0, t.3 + dy * t.1) }
            else if part.contains("scale") { let sx = v.first ?? 1, sy = v.count > 1 ? v[1] : sx; t = (t.0 * sx, t.1 * sy, t.2, t.3) }
            else if part.contains("matrix"), v.count == 6 { t = (t.0 * v[0], t.1 * v[3], t.2 + v[4] * t.0, t.3 + v[5] * t.1) }
        }
        return t
    }
    /// A path's outline as points: lines, cubic and quadratic curves (flattened), arcs (as straight lines).
    static func path(_ d: String) -> [Double] {
        var out: [Double] = []
        var toks: [Any] = [], cur = ""
        func flush() { if !cur.isEmpty { toks += numbers(cur).map { $0 as Any }; cur = "" } }
        for ch in d { if "MmLlHhVvCcSsQqTtAaZz".contains(ch) { flush(); toks.append(ch) } else { cur.append(ch) } }
        flush()
        var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0, lcx = 0.0, lcy = 0.0, cmd: Character = "M", i = 0
        func num() -> Double? { guard i < toks.count, let v = toks[i] as? Double else { return nil }; i += 1; return v }
        // a command cut short: skip a stray number, but never the next command letter
        func bail() { if i < toks.count, !(toks[i] is Character) { i += 1 } }
        func put(_ px: Double, _ py: Double, move: Bool = false) { out += [px, py, move ? -1 : 0.5]; x = px; y = py }
        func cubic(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ x3: Double, _ y3: Double) {
            let x0 = x, y0 = y
            for k in 1...12 { let t = Double(k) / 12, u = 1 - t
                put(u * u * u * x0 + 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t * x3, u * u * u * y0 + 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t * y3) }
            lcx = x2; lcy = y2
        }
        while i < toks.count {
            if let c = toks[i] as? Character { cmd = c; i += 1; if c == "Z" || c == "z" { put(sx, sy); continue } }
            let rel = cmd.isLowercase
            switch cmd.uppercased().first! {
            case "M":
                guard let a = num(), let b = num() else { bail(); continue }
                put(rel ? x + a : a, rel ? y + b : b, move: true); sx = x; sy = y
                cmd = rel ? "l" : "L"
            case "L": guard let a = num(), let b = num() else { bail(); continue }; put(rel ? x + a : a, rel ? y + b : b)
            case "H": guard let a = num() else { bail(); continue }; put(rel ? x + a : a, y)
            case "V": guard let a = num() else { bail(); continue }; put(x, rel ? y + a : a)
            case "C":
                guard let a = num(), let b = num(), let c = num(), let e = num(), let f = num(), let g = num() else { bail(); continue }
                let ox = rel ? x : 0, oy = rel ? y : 0
                cubic(ox + a, oy + b, ox + c, oy + e, ox + f, oy + g)
            case "S":
                guard let c = num(), let e = num(), let f = num(), let g = num() else { bail(); continue }
                let ox = rel ? x : 0, oy = rel ? y : 0
                cubic(2 * x - lcx, 2 * y - lcy, ox + c, oy + e, ox + f, oy + g)
            case "Q", "T":
                let isQ = cmd.uppercased() == "Q"
                let ox = rel ? x : 0, oy = rel ? y : 0
                var qx = 2 * x - lcx, qy = 2 * y - lcy
                if isQ { guard let a = num(), let b = num() else { bail(); continue }; qx = ox + a; qy = oy + b }
                guard let f = num(), let g = num() else { bail(); continue }
                let x0 = x, y0 = y, ex = ox + f, ey = oy + g
                for k in 1...10 { let t = Double(k) / 10, u = 1 - t; put(u * u * x0 + 2 * u * t * qx + t * t * ex, u * u * y0 + 2 * u * t * qy + t * t * ey) }
                lcx = qx; lcy = qy
            case "A":
                guard num() != nil, num() != nil, num() != nil, num() != nil, num() != nil, let f = num(), let g = num() else { bail(); continue }
                put(rel ? x + f : f, rel ? y + g : g)
            default: i += 1
            }
            if !"CcSsQqTt".contains(cmd) { lcx = x; lcy = y }
        }
        if !out.isEmpty { out[2] = -1 }
        return out
    }
}

extension EditorController {
    /// The open board (or the selection, if there is one) as an SVG file to share.
    func exportSVG() {
        let i = sel?.page ?? curPage
        guard let p = nb.pages[safe: i] else { return }
        let ids = sel.map { $0.strokes }, oids = sel.map { $0.objects }
        let ss = p.strokes.filter { ids?.contains($0.id) ?? true }, os = p.images.filter { oids?.contains($0.id) ?? true }
        guard !(ss.isEmpty && os.isEmpty) else { UIState.shared.say("Nothing to export"); return }
        let b = Geo.bounds(ss, os)
        let svg = SVG.make(p, box: b, pkg: pkg, strokes: ids, objects: oids)
        let name = Exporter.fsafe(Library.shared.items[itemID]?.name ?? "Whiteboard")
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".svg")
        guard (try? svg.data(using: .utf8)?.write(to: u, options: .atomic)) != nil else { UIState.shared.say("Couldn't make the SVG"); return }
        Share.present([u])
    }
    /// An SVG's drawing as shapes on the open board, in the middle of the screen.
    func importSVG(_ url: URL) {
        let a = url.startAccessingSecurityScopedResource(); defer { if a { url.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: url) else { UIState.shared.say("Couldn't read that file"); return }
        let i = curPage, u = bu, (cx, cy) = boardCenter, w = 400 / u
        let shapes = SVG.parse(d, into: CGRect(x: cx - w / 2, y: cy - w / 2, width: w, height: w))
        guard !shapes.isEmpty, i < nb.pages.count else { UIState.shared.say("No drawing found in that SVG"); return }
        let before = snap(i)
        let made: [Stroke] = shapes.map { s in
            var st = Stroke(); st.tool = "pen"; st.color = s.stroke; st.w = s.width; st.pts = s.pts; st.shape = true; st.closed = false; st.fl = s.fill
            return st
        }
        nb.pages[i].strokes += made
        push(i, before, "Imported SVG")
        canvas?.refresh(i)
        tempLasso()
        select(i, Set(made.map(\.id)), [])
    }
}
