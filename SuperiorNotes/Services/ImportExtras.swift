import UIKit
import PDFKit

/// What a PDF carries besides its pages: other apps' ink and highlights become your own editable strokes, sticky
/// notes become comments, its table of contents becomes bookmarks, and its links stay tappable.
enum PDFExtras {
    /// Fills `nb` (just made from `doc`) with the PDF's annotations, outline and links.
    static func apply(_ nb: inout Notebook, doc: PDFDocument) {
        var byPDF: [Int: Int] = [:]
        for (i, p) in nb.pages.enumerated() { if let k = p.pdf { byPDF[k] = i } }
        for k in 0..<doc.pageCount {
            guard let pg = doc.page(at: k), let i = byPDF[k], pg.rotation % 360 == 0 else { continue }
            let box = pg.bounds(for: .cropBox)
            guard box.width > 0 else { continue }
            let s = Double(Ink.PW) / Double(box.width)
            func pt(_ p: CGPoint) -> (Double, Double) { (Double(p.x - box.minX) * s, Double(box.maxY - p.y) * s) }
            for a in pg.annotations {
                let t = (a.type ?? "").lowercased()
                let col = (a.color.cgColor.alpha > 0 ? a.color : .black).hexString
                switch t {
                case "ink":
                    let w = max(0.6, Double(a.border?.lineWidth ?? 1) * s)
                    for path in a.paths ?? [] {
                        var pts: [Double] = []
                        path.cgPath.applyWithBlock { el in
                            let e = el.pointee
                            let n: Int
                            switch e.type { case .moveToPoint, .addLineToPoint: n = 1; case .addQuadCurveToPoint: n = 2; case .addCurveToPoint: n = 3; default: n = 0 }
                            if n > 0 {
                                let p = e.points[n - 1]
                                let q = pt(CGPoint(x: p.x + a.bounds.minX, y: p.y + a.bounds.minY))
                                pts += [q.0, q.1, 0.5]
                            }
                        }
                        guard pts.count >= 6 else { continue }
                        var st = Stroke(); st.tool = "pen"; st.color = col; st.w = w; st.pts = pts
                        nb.pages[i].strokes.append(st)
                    }
                case "highlight", "underline", "strikeout", "squiggly":
                    let q = (a.quadrilateralPoints ?? []).map { $0.cgPointValue }
                    var j = 0
                    while j + 3 < q.count {
                        let ps = q[j..<j + 4].map { CGPoint(x: $0.x + a.bounds.minX, y: $0.y + a.bounds.minY) }
                        j += 4
                        let xs = ps.map(\.x), ys = ps.map(\.y)
                        let top = pt(CGPoint(x: xs.min()!, y: ys.max()!)), bot = pt(CGPoint(x: xs.max()!, y: ys.min()!))
                        let h = bot.1 - top.1
                        var st = Stroke(); st.color = col; st.cap = "flat"
                        if t == "highlight" {
                            st.tool = "hl"; st.w = max(4, h)
                            let y = (top.1 + bot.1) / 2
                            st.pts = [top.0, y, 0.5, bot.0, y, 0.5]
                        } else {
                            st.tool = "pen"; st.w = max(0.8, h * 0.08)
                            let y = t == "strikeout" ? (top.1 + bot.1) / 2 : bot.1
                            st.pts = [top.0, y, 0.5, bot.0, y, 0.5]
                        }
                        nb.pages[i].strokes.append(st)
                    }
                case "text", "freetext":
                    let text = (a.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let tl = pt(CGPoint(x: a.bounds.minX, y: a.bounds.maxY))
                    if t == "freetext" {
                        var o = PageObject(kind: "text", x: tl.0, y: tl.1, w: Double(a.bounds.width) * s, h: Double(a.bounds.height) * s, text: text,
                                           size: Double(a.font?.pointSize ?? 12) * s, color: (a.fontColor ?? .black).hexString)
                        o.autoW = false
                        nb.pages[i].images.append(o)
                    } else {
                        nb.comments.append(Comment(page: i, y: tl.1, text: text))
                    }
                case "link":
                    let tl = pt(CGPoint(x: a.bounds.minX, y: a.bounds.maxY))
                    var target: String?
                    if let u = a.url { target = u.absoluteString }
                    else if let d = a.destination, let p = d.page { let k2 = doc.index(for: p); if let j = byPDF[k2] { target = "page:\(j + 1)" } }
                    else if let act = a.action as? PDFActionURL, let u = act.url { target = u.absoluteString }
                    else if let act = a.action as? PDFActionGoTo, let p = act.destination.page { let k2 = doc.index(for: p); if let j = byPDF[k2] { target = "page:\(j + 1)" } }
                    guard let target else { continue }
                    var o = PageObject(kind: "link", x: tl.0, y: tl.1, w: Double(a.bounds.width) * s, h: Double(a.bounds.height) * s)
                    o.link = target
                    nb.pages[i].images.append(o)
                case "square", "circle", "line":
                    let r = a.bounds.insetBy(dx: (a.border?.lineWidth ?? 1) / 2, dy: (a.border?.lineWidth ?? 1) / 2)
                    let a0 = pt(CGPoint(x: r.minX, y: r.maxY)), b0 = pt(CGPoint(x: r.maxX, y: r.minY))
                    var st = Stroke(); st.tool = "pen"; st.color = col; st.w = max(0.6, Double(a.border?.lineWidth ?? 1) * s)
                    if t == "line", a.startPoint != a.endPoint {
                        let p1 = pt(CGPoint(x: a.startPoint.x + a.bounds.minX, y: a.startPoint.y + a.bounds.minY))
                        let p2 = pt(CGPoint(x: a.endPoint.x + a.bounds.minX, y: a.endPoint.y + a.bounds.minY))
                        st.pts = [p1.0, p1.1, 0.5, p2.0, p2.1, 0.5]
                    } else if t == "circle" {
                        let cx = (a0.0 + b0.0) / 2, cy = (a0.1 + b0.1) / 2, rx = (b0.0 - a0.0) / 2, ry = (b0.1 - a0.1) / 2
                        st.pts = (0...48).flatMap { k -> [Double] in let th = Double(k) / 48 * 2 * .pi; return [cx + rx * cos(th), cy + ry * sin(th), 0.5] }
                    } else {
                        st.pts = [a0.0, a0.1, 0.5, b0.0, a0.1, 0.5, b0.0, b0.1, 0.5, a0.0, b0.1, 0.5, a0.0, a0.1, 0.5]
                    }
                    nb.pages[i].strokes.append(st)
                default: break
                }
            }
        }
        // the PDF's table of contents → bookmarks
        if nb.index.isEmpty, let root = doc.outlineRoot {
            func walk(_ o: PDFOutline, depth: Int) {
                for c in 0..<o.numberOfChildren {
                    guard let ch = o.child(at: c) else { continue }
                    if let d = ch.destination, let p = d.page, let label = ch.label, !label.isEmpty, let i = byPDF[doc.index(for: p)] {
                        let box = p.bounds(for: .cropBox)
                        let s = Double(Ink.PW) / Double(max(box.width, 1))
                        let y = d.point.y.isFinite && d.point.y < 1e6 ? max(0, Double(box.maxY - d.point.y) * s) : 0
                        nb.index.append(IndexEntry(page: i, y: min(y, nb.pages[i].height - 10), label: String(repeating: "  ", count: min(depth, 3)) + label))
                    }
                    if depth < 3 { walk(ch, depth: depth + 1) }
                }
            }
            walk(root, depth: 0)
            if nb.index.count > 400 { nb.index = Array(nb.index.prefix(400)) }
        }
    }
}

/// What a Word or PowerPoint file knows that its pages don't show: slide titles and headings become bookmarks,
/// speaker notes become comments.
enum OfficeExtras {
    static func apply(_ pkg: URL, original: URL) {
        let e = original.pathExtension.lowercased()
        guard ["pptx", "pptm", "ppsx", "docx", "docm"].contains(e) else { return }
        let access = original.startAccessingSecurityScopedResource()
        defer { if access { original.stopAccessingSecurityScopedResource() } }
        guard let z = ZipFile(url: original) else { return }
        var nb = NotebookFile.load(pkg)
        if e.hasPrefix("pp") { slides(z, &nb) } else { headings(z, &nb, pkg: pkg) }
        _ = NotebookFile.save(nb, at: pkg)
    }

    /// Slide i's title and speaker notes, in show order.
    static func slideInfo(_ z: ZipFile) -> [(title: String, notes: String)] {
        guard let pres = z.xml("ppt/presentation.xml") else { return [] }
        let rels = z.xml("ppt/_rels/presentation.xml.rels")?.all("Relationship") ?? []
        var out: [(String, String)] = []
        for sid in pres.all("sldId") {
            guard let rid = sid.attrs["r:id"] ?? sid.attr("id"), let t = rels.first(where: { $0.attr("Id") == rid })?.attr("Target") else { continue }
            let path = t.hasPrefix("/") ? String(t.dropFirst()) : "ppt/" + t
            let slide = z.xml(path)
            var title = ""
            for sp in slide?.all("sp") ?? [] {
                let ph = sp.all("ph").first?.attr("type") ?? ""
                if ph == "title" || ph == "ctrTitle" { title = sp.all("t").map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines); break }
            }
            // notes: the slide's relationships name its notes slide
            let file = (path as NSString).lastPathComponent, dir = (path as NSString).deletingLastPathComponent
            var notes = ""
            if let nr = z.xml("\(dir)/_rels/\(file).rels")?.all("Relationship").first(where: { ($0.attr("Type") ?? "").hasSuffix("/notesSlide") })?.attr("Target") {
                let np = URL(fileURLWithPath: "/" + dir).appendingPathComponent(nr).standardized.path.dropFirst()
                for sp in z.xml(String(np))?.all("sp") ?? [] where sp.all("ph").first?.attr("type") == "body" {
                    notes = sp.all("p").map { $0.all("t").map(\.text).joined() }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            out.append((title, notes))
        }
        return out
    }
    static func slides(_ z: ZipFile, _ nb: inout Notebook) {
        let info = slideInfo(z)
        // only when the pages are the slides one for one
        guard !info.isEmpty, info.count == nb.pages.count else { return }
        for (i, s) in info.enumerated() {
            if !s.title.isEmpty { nb.index.append(IndexEntry(page: i, y: 0, label: s.title)) }
            if !s.notes.isEmpty { nb.comments.append(Comment(page: i, y: 20, text: s.notes)) }
        }
    }
    /// Word headings, found on the pages by their text.
    static func headings(_ z: ZipFile, _ nb: inout Notebook, pkg: URL) {
        guard let doc = z.xml("word/document.xml"), let pdf = NotebookFile.pdfKit(pkg) else { return }
        var heads: [(Int, String)] = []
        for p in doc.all("p") {
            let style = p.all("pStyle").first?.attr("val")?.lowercased() ?? ""
            let lvl: Int? = style == "title" ? 0 : style.hasPrefix("heading") ? Int(style.dropFirst(7)) : nil
            guard let l = lvl, l <= 3 else { continue }
            let t = p.all("t").map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { heads.append((l, t)) }
        }
        var from = 0
        for (l, t) in heads.prefix(200) {
            // the next place this text appears (headings are in order)
            guard let sel = pdf.findString(t, withOptions: [.caseInsensitive]).first(where: { s in s.pages.first.map { pdf.index(for: $0) >= from } ?? false }),
                  let pg = sel.pages.first else { continue }
            let k = pdf.index(for: pg)
            guard let i = nb.pages.firstIndex(where: { $0.pdf == k }) else { continue }
            from = k
            let box = pg.bounds(for: .cropBox), b = sel.bounds(for: pg)
            let y = Double(box.maxY - b.maxY) * Double(Ink.PW) / Double(max(box.width, 1))
            nb.index.append(IndexEntry(page: i, y: max(0, y - 6), label: String(repeating: "  ", count: max(0, l - 1)) + t))
        }
    }
}

