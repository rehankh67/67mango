import UIKit
import PDFKit

/// More ways out: pictures, text and Markdown, Word, PowerPoint, flashcards, PDFs whose ink other apps can edit,
/// a list of comments and bookmarks, and password-protected PDFs.
enum ExportKit {
    // MARK: what's written on a page, in reading order
    struct Block { var y: Double; var text: String; var kind: Kind; var level = 1 }
    enum Kind { case heading, text, typed, comment, table }

    /// The page's words top to bottom: bookmarks as headings, handwriting (as read), typed text, the PDF's own
    /// text, tables, and comments.
    static func blocks(_ nb: Notebook, page i: Int, ocr: [String: PageOCR], pdfText: [String]) -> [Block] {
        guard i < nb.pages.count else { return [] }
        let p = nb.pages[i]
        var out: [Block] = []
        for e in nb.index where e.page == i { out.append(Block(y: down(p, e.box?.first, e.y) - 0.5, text: e.label.trimmingCharacters(in: .whitespaces), kind: .heading, level: e.label.hasPrefix("  ") ? 2 : 1)) }
        // handwriting lines, joined into paragraphs when they follow each other closely
        let lines = (ocr[p.id]?.lines ?? []).filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.box.count >= 4 }
            .map { l -> OCRLine in var l = l; l.box[3] = down(p, l.box[0], l.box[3]); l.box[1] = down(p, l.box[0], l.box[1]); return l }
            .sorted { $0.box[1] < $1.box[1] }
        var para: [OCRLine] = []
        func flush() { if let f = para.first { out.append(Block(y: f.box[1], text: para.map(\.text).joined(separator: " "), kind: .text)); para = [] } }
        for l in lines {
            if let last = para.last, l.box.count >= 4, last.box.count >= 4, l.box[1] - last.box[3] > (last.box[3] - last.box[1]) * 1.2 { flush() }
            para.append(l)
        }
        flush()
        for o in p.images where o.ai == nil {
            if o.kind == "text", let t = o.text, !t.isEmpty { out.append(Block(y: down(p, o.x, o.y), text: t, kind: .typed)) }
            if o.kind == "sheet", let s = o.sheet { out.append(Block(y: down(p, o.x, o.y), text: markdownTable(s), kind: .table)) }
        }
        if let k = p.pdf, k < pdfText.count {
            let t = pdfText[k].trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(Block(y: -1, text: t, kind: .typed)) }
        }
        for c in nb.comments where c.page == i && !c.text.isEmpty { out.append(Block(y: down(p, c.box?.first, c.y) + 0.1, text: c.text, kind: .comment)) }
        return out.sorted { $0.y < $1.y }
    }
    /// How far down something is in reading order: a booklet's right page comes after all of its left one (the two were
    /// read across, line by line).
    static func down(_ p: Page, _ x: Double?, _ y: Double) -> Double { p.booklet && (x ?? 0) >= Page.fold ? y + p.height : y }
    static func markdownTable(_ s: SheetData) -> String {
        guard s.rows > 0 else { return "" }
        let n = s.cols
        func row(_ r: [SheetCell]) -> String { "| " + (0..<n).map { $0 < r.count ? r[$0].v.replacingOccurrences(of: "|", with: "\\|") : "" }.joined(separator: " | ") + " |" }
        var lines = [row(s.cells[0]), "|" + String(repeating: " --- |", count: n)]
        for r in s.cells.dropFirst() { lines.append(row(r)) }
        return lines.joined(separator: "\n")
    }
    static func pdfText(_ pkg: URL) -> [String] {
        (Vault.read(pkg.appendingPathComponent("text.json"), in: pkg)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }

    /// The notebook as Markdown or plain text.
    static func text(_ nb: Notebook, pkg: URL, pages: [Int], title: String, markdown: Bool) -> String {
        let ocr = OCR.load(pkg), pt = pdfText(pkg)
        var out: [String] = [markdown ? "# \(title)" : title, ""]
        for i in pages {
            let bs = blocks(nb, page: i, ocr: ocr, pdfText: pt)
            if pages.count > 1 { out.append(markdown ? "---\n*Page \(i + 1)*" : "— Page \(i + 1) —"); out.append("") }
            for b in bs {
                switch b.kind {
                case .heading: out.append(markdown ? String(repeating: "#", count: b.level + 1) + " " + b.text : b.text.uppercased())
                case .comment: out.append(markdown ? "> 💬 " + b.text.replacingOccurrences(of: "\n", with: "\n> ") : "[Comment] " + b.text)
                case .table: out.append(markdown ? b.text : b.text.replacingOccurrences(of: "|", with: " ").replacingOccurrences(of: "---", with: ""))
                default: out.append(b.text)
                }
                out.append("")
            }
        }
        return out.joined(separator: "\n")
    }

    // MARK: pictures
    /// Each page as a picture (what the PDF export would show), or all of them as one tall picture.
    static func images(_ pdf: Data, jpeg: Bool, long: Bool, width: CGFloat = 1700) -> [Data] {
        guard let doc = PDFDocument(data: pdf) else { return [] }
        let pics: [UIImage] = (0..<doc.pageCount).compactMap { k in
            guard let p = doc.page(at: k) else { return nil }
            let b = p.bounds(for: .mediaBox)
            return p.thumbnail(of: CGSize(width: width, height: width * b.height / max(b.width, 1)), for: .mediaBox)
        }
        func enc(_ i: UIImage) -> Data? { jpeg ? i.jpegData(compressionQuality: 0.9) : i.pngData() }
        guard long, pics.count > 1 else { return pics.compactMap(enc) }
        // one tall picture (capped so it stays openable)
        let gap: CGFloat = 16, w = width
        var h = pics.reduce(0) { $0 + $1.size.height } + gap * CGFloat(pics.count - 1)
        let k = h > 30000 ? 30000 / h : 1
        h *= k
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: CGSize(width: w * k, height: h), format: fmt).image { ctx in
            UIColor(white: 0.9, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: w * k, height: h))
            var y: CGFloat = 0
            for p in pics { p.draw(in: CGRect(x: 0, y: y, width: w * k, height: p.size.height * k)); y += (p.size.height + gap) * k }
        }
        return [enc(img)].compactMap { $0 }
    }

    // MARK: PDF extras
    /// A PDF without ink, with every stroke added back as an ink annotation: other PDF apps can move, recolour or
    /// erase your writing.
    static func editablePDF(_ nb: Notebook, pkg: URL, pages: [Int], o: ExportOptions) -> Data {
        var bare = o; bare.ink = false; bare.hl = false
        let base = Exporter.pdf(nb, pkg: pkg, pages: pages, o: bare)
        guard let doc = PDFDocument(data: base) else { return base }
        for (k, i, side) in sheets(nb, pages, o) {
            guard let pg = doc.page(at: k) else { continue }
            let H = pg.bounds(for: .mediaBox).height
            // a booklet page is twice as wide, or each half is a page of its own
            let s: CGFloat = side != nil ? 612 / CGFloat(Page.fold) : Exporter.pdfWidth(nb.pages[i], half: false) / Ink.PW
            let x0 = CGFloat(side ?? 0) * CGFloat(Page.fold)
            for st in nb.pages[i].strokes where st.ai == nil && st.tool != "tape" && st.tool != "marker" && st.pts.count >= 3 && ((st.tool == "hl" && o.hl) || (st.tool != "hl" && o.ink)) {
                var xs: [CGFloat] = [], ys: [CGFloat] = []
                // highlights without the Pencil's jitter (as drawn in the app): the raw points came out jagged
                let P = st.tool == "hl" && st.pts.count >= 6 ? Geo.cleanHL(st.pts, w: st.w) : st.pts
                var j = 0
                while j + 2 < P.count { xs.append((CGFloat(P[j]) - x0) * s); ys.append(H - CGFloat(P[j + 1]) * s); j += 3 }
                if xs.count == 1 { xs.append(xs[0] + 0.1); ys.append(ys[0]) }       // a dot (on an i, a full stop)
                guard xs.count >= 2 else { continue }
                let pad = CGFloat(st.w) * s + 2
                if side != nil, xs.max()! + pad < 0 || xs.min()! - pad > 612 { continue }       // it's on the other half
                let r = CGRect(x: xs.min()! - pad, y: ys.min()! - pad, width: xs.max()! - xs.min()! + 2 * pad, height: ys.max()! - ys.min()! + 2 * pad)
                let a = PDFAnnotation(bounds: r, forType: .ink, withProperties: nil)
                let path = UIBezierPath()
                path.move(to: CGPoint(x: xs[0] - r.minX, y: ys[0] - r.minY))
                for q in 1..<xs.count { path.addLine(to: CGPoint(x: xs[q] - r.minX, y: ys[q] - r.minY)) }
                path.lineJoinStyle = .round; path.lineCapStyle = st.tool == "hl" && st.cap == "flat" ? .butt : .round
                a.add(path)
                let b = PDFBorder(); b.lineWidth = max(0.5, CGFloat(st.w) * s); a.border = b
                a.color = UIColor(hex: st.color).withAlphaComponent(st.tool == "hl" ? 0.4 : 1)
                pg.addAnnotation(a)
            }
        }
        return doc.dataRepresentation() ?? base
    }
    /// The PDF's pages in order: which page of the notebook each one is, and which half when booklet pages are split.
    static func sheets(_ nb: Notebook, _ pages: [Int], _ o: ExportOptions) -> [(k: Int, page: Int, side: Int?)] {
        var out: [(k: Int, page: Int, side: Int?)] = []
        for i in pages where i < nb.pages.count {
            let sides: [Int?] = nb.pages[i].booklet && o.splitBk == true ? [0, 1] : [nil]
            for side in sides { out.append((k: out.count, page: i, side: side)) }
        }
        return out
    }
    /// Pages at the end listing every comment and bookmark with its page.
    static func appendList(_ pdf: Data, nb: Notebook, pages: [Int], o: ExportOptions = ExportOptions()) -> Data {
        let marks = nb.index.filter { pages.contains($0.page) }.sorted { ($0.page, $0.y) < ($1.page, $1.y) }
        let notes = nb.comments.filter { pages.contains($0.page) && !$0.text.isEmpty }.sorted { ($0.page, $0.y) < ($1.page, $1.y) }
        guard !marks.isEmpty || !notes.isEmpty, let doc = PDFDocument(data: pdf) else { return pdf }
        let s = NSMutableAttributedString()
        let h: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 18)]
        let b: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12)]
        let g: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.gray]
        let order = sheets(nb, pages, o)
        func page(_ p: Int) -> Int { (order.first { $0.page == p }?.k ?? 0) + 1 }
        if !marks.isEmpty {
            s.append(NSAttributedString(string: "Bookmarks\n\n", attributes: h))
            for m in marks { s.append(NSAttributedString(string: m.title.trimmingCharacters(in: .whitespaces), attributes: b)); s.append(NSAttributedString(string: "   page \(page(m.page))\n", attributes: g)) }
            s.append(NSAttributedString(string: "\n", attributes: b))
        }
        if !notes.isEmpty {
            s.append(NSAttributedString(string: "Comments\n\n", attributes: h))
            for c in notes { s.append(NSAttributedString(string: "Page \(page(c.page))\n", attributes: g)); s.append(NSAttributedString(string: c.text + "\n\n", attributes: b)) }
        }
        guard let extra = PDFDocument(data: Convert.paginate(UISimpleTextPrintFormatter(attributedText: s))) else { return pdf }
        for k in 0..<extra.pageCount { if let p = extra.page(at: k) { doc.insert(p, at: doc.pageCount) } }
        return doc.dataRepresentation() ?? pdf
    }
    /// The PDF locked with a password (to open it and to change it).
    static func protect(_ pdf: Data, password: String) -> Data {
        guard !password.isEmpty, let doc = PDFDocument(data: pdf) else { return pdf }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("pw-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: u) }
        guard doc.write(to: u, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password]) else { return pdf }
        return (try? Data(contentsOf: u)) ?? pdf
    }

    // MARK: flashcards
    /// Cards for Anki or Quizlet (tab between front and back, one card a line): bookmarks and index entries with
    /// the writing under them, and comment highlights with their comment.
    static func flashcards(_ nb: Notebook, pkg: URL, pages: [Int]) -> String {
        let ocr = OCR.load(pkg)
        var cards: [(String, String)] = []
        func words(_ i: Int, _ y0: Double, _ y1: Double, box: [Double]? = nil) -> String {
            guard i < nb.pages.count else { return "" }
            return (ocr[nb.pages[i].id]?.lines ?? []).filter { l in
                guard l.box.count >= 4 else { return false }
                if let b = box, b.count == 4 { return l.box[0] < b[2] && l.box[2] > b[0] && l.box[1] < b[3] && l.box[3] > b[1] }
                return l.box[1] >= y0 - 4 && l.box[1] < y1
            }.sorted { $0.box[1] < $1.box[1] }.map(\.text).joined(separator: " ")
        }
        for i in pages {
            let marks = nb.index.filter { $0.page == i }.sorted { $0.y < $1.y }
            for (k, m) in marks.enumerated() {
                let next = k + 1 < marks.count ? marks[k + 1].y : nb.pages[i].height
                let back = m.box != nil ? words(i, 0, 0, box: m.box) : words(i, m.y + 2, min(next, m.y + 260))
                if !back.isEmpty { cards.append((m.label.trimmingCharacters(in: .whitespaces), back)) }
            }
            for c in nb.comments where c.page == i && !c.text.isEmpty {
                let front = c.box != nil ? words(i, 0, 0, box: c.box) : words(i, c.y - 10, c.y + 30)
                if !front.isEmpty { cards.append((front, c.text)) }
            }
        }
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: "<br>") }
        return cards.map { clean($0.0) + "\t" + clean($0.1) }.joined(separator: "\n")
    }

    // MARK: Word
    static let rel = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">%@</Relationships>"
    static func r(_ id: String, _ t: String, _ target: String) -> String {
        "<Relationship Id=\"\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/\(t)\" Target=\"\(target)\"/>"
    }
    static func rels(_ s: String) -> Data { Data(rel.replacingOccurrences(of: "%@", with: s).utf8) }

    /// A Word document: headings from bookmarks, your words as paragraphs, and (if asked) a picture of each page.
    static func docx(_ nb: Notebook, pkg: URL, pages: [Int], title: String, pictures: [Data]?, to url: URL) -> Bool {
        guard let z = ZipWriter(url) else { return false }
        let ocr = OCR.load(pkg), pt = pdfText(pkg)
        func para(_ t: String, _ style: String? = nil) -> String {
            let st = style.map { "<w:pPr><w:pStyle w:val=\"\($0)\"/></w:pPr>" } ?? ""
            let runs = t.components(separatedBy: "\n").map { "<w:t xml:space=\"preserve\">\($0.xml)</w:t>" }.joined(separator: "<w:br/>")
            return "<w:p>\(st)<w:r>\(runs)</w:r></w:p>"
        }
        func pic(_ rid: String, _ n: Int, _ cx: Int, _ cy: Int) -> String {
            "<w:p><w:r><w:drawing><wp:inline distT=\"0\" distB=\"0\" distL=\"0\" distR=\"0\"><wp:extent cx=\"\(cx)\" cy=\"\(cy)\"/><wp:docPr id=\"\(n)\" name=\"Page \(n)\"/><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:nvPicPr><pic:cNvPr id=\"\(n)\" name=\"Page \(n)\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"\(rid)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(cx)\" cy=\"\(cy)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>"
        }
        func table(_ s: SheetData) -> String {
            var t = "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/><w:tblW w:w=\"0\" w:type=\"auto\"/><w:tblBorders><w:top w:val=\"single\" w:sz=\"4\"/><w:left w:val=\"single\" w:sz=\"4\"/><w:bottom w:val=\"single\" w:sz=\"4\"/><w:right w:val=\"single\" w:sz=\"4\"/><w:insideH w:val=\"single\" w:sz=\"4\"/><w:insideV w:val=\"single\" w:sz=\"4\"/></w:tblBorders></w:tblPr><w:tblGrid>"
            for _ in 0..<s.cols { t += "<w:gridCol/>" }
            t += "</w:tblGrid>"
            for (ri, row) in s.cells.enumerated() {
                t += "<w:tr>"
                for c in 0..<s.cols {
                    let v = c < row.count ? row[c].v : ""
                    let bold = (s.header && ri == 0) || (c < row.count && row[c].b == true)
                    t += "<w:tc><w:p><w:r>\(bold ? "<w:rPr><w:b/></w:rPr>" : "")<w:t xml:space=\"preserve\">\(v.xml)</w:t></w:r></w:p></w:tc>"
                }
                t += "</w:tr>"
            }
            return t + "</w:tbl>" + para("")
        }
        var body = para(title, "Title"), docRels = r("rId1", "styles", "styles.xml")
        for (n, i) in pages.enumerated() {
            if n > 0 { body += "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>" }
            if pages.count > 1 { body += para("Page \(i + 1)", "Heading1") }
            for b in blocks(nb, page: i, ocr: ocr, pdfText: pt) {
                switch b.kind {
                case .heading: body += para(b.text, b.level == 1 ? "Heading2" : "Heading2")
                case .comment: body += para("💬 " + b.text, "Quote")
                case .table:
                    if let o = nb.pages[i].images.first(where: { $0.kind == "sheet" && abs(down(nb.pages[i], $0.x, $0.y) - b.y) < 0.01 }), let s = o.sheet { body += table(s) }
                default: body += para(b.text)
                }
            }
            if let pics = pictures, n < pics.count {
                let rid = "rId\(100 + n)", name = "page\(n + 1).jpeg"
                z.add("word/media/\(name)", pics[n], compress: false)
                docRels += r(rid, "image", "media/\(name)")
                let img = UIImage(data: pics[n]), ar = img.map { $0.size.height / max($0.size.width, 1) } ?? 1.29
                let cx = 6_400_800, cy = Int(Double(cx) * Double(ar))
                body += pic(rid, n + 1, cx, min(cy, 8_500_000))
            }
        }
        let W = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:wp=\"http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:pic=\"http://schemas.openxmlformats.org/drawingml/2006/picture\""
        z.add("[Content_Types].xml", Data("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Default Extension=\"jpeg\" ContentType=\"image/jpeg\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/><Override PartName=\"/word/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml\"/></Types>".utf8))
        z.add("_rels/.rels", rels(r("rId1", "officeDocument", "word/document.xml")))
        z.add("word/document.xml", Data("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<w:document \(W)><w:body>\(body)<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1080\" w:right=\"1080\" w:bottom=\"1080\" w:left=\"1080\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>".utf8))
        z.add("word/_rels/document.xml.rels", rels(docRels))
        z.add("word/styles.xml", Data(styles.utf8))
        return z.close()
    }
    static let styles = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Helvetica" w:hAnsi="Helvetica" w:cs="Helvetica"/><w:sz w:val="22"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="120"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style><w:style w:type="paragraph" w:styleId="Title"><w:name w:val="Title"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:after="240"/></w:pPr><w:rPr><w:b/><w:sz w:val="44"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:before="240" w:after="120"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:sz w:val="32"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:pPr><w:keepNext/><w:spacing w:before="200" w:after="80"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:sz w:val="26"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:pPr><w:ind w:left="360"/></w:pPr><w:rPr><w:i/><w:color w:val="555555"/></w:rPr></w:style></w:styles>
    """

    // MARK: PowerPoint
    /// One slide per page, each slide the page's own shape, comments as speaker notes are left out (kept simple).
    static func pptx(pictures: [Data], aspect: Double, to url: URL) -> Bool {
        guard let z = ZipWriter(url), !pictures.isEmpty else { return false }
        let cx = 7_772_400, cy = Int(Double(cx) * aspect)
        let NS = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
        let tree = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        var ct = head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Default Extension=\"jpeg\" ContentType=\"image/jpeg\"/><Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/><Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/><Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/><Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>"
        for i in pictures.indices { ct += "<Override PartName=\"/ppt/slides/slide\(i + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" }
        ct += "</Types>"
        z.add("[Content_Types].xml", Data(ct.utf8))
        z.add("_rels/.rels", rels(r("rId1", "officeDocument", "ppt/presentation.xml")))
        let ids = pictures.indices.map { "<p:sldId id=\"\(256 + $0)\" r:id=\"rId\($0 + 3)\"/>" }.joined()
        z.add("ppt/presentation.xml", Data((head + "<p:presentation \(NS)><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:sldIdLst>\(ids)</p:sldIdLst><p:sldSz cx=\"\(cx)\" cy=\"\(cy)\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>").utf8))
        z.add("ppt/_rels/presentation.xml.rels", rels(r("rId1", "slideMaster", "slideMasters/slideMaster1.xml") + r("rId2", "theme", "theme/theme1.xml") + pictures.indices.map { r("rId\($0 + 3)", "slide", "slides/slide\($0 + 1).xml") }.joined()))
        z.add("ppt/slideMasters/slideMaster1.xml", Data((head + "<p:sldMaster \(NS)><p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg><p:spTree>\(tree)</p:spTree></p:cSld><p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/><p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst></p:sldMaster>").utf8))
        z.add("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels(r("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml") + r("rId2", "theme", "../theme/theme1.xml")))
        z.add("ppt/slideLayouts/slideLayout1.xml", Data((head + "<p:sldLayout \(NS) type=\"blank\" preserve=\"1\"><p:cSld name=\"Blank\"><p:spTree>\(tree)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>").utf8))
        z.add("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels(r("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")))
        z.add("ppt/theme/theme1.xml", Data(theme.utf8))
        for (i, p) in pictures.enumerated() {
            let sl = head + "<p:sld \(NS)><p:cSld><p:spTree>\(tree)<p:pic><p:nvPicPr><p:cNvPr id=\"2\" name=\"Page\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"rId2\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(cx)\" cy=\"\(cy)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>"
            z.add("ppt/slides/slide\(i + 1).xml", Data(sl.utf8))
            z.add("ppt/slides/_rels/slide\(i + 1).xml.rels", rels(r("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml") + r("rId2", "image", "../media/page\(i + 1).jpeg")))
            z.add("ppt/media/page\(i + 1).jpeg", p, compress: false)
        }
        return z.close()
    }
    static let theme = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Superior"><a:themeElements><a:clrScheme name="Superior"><a:dk1><a:srgbClr val="000000"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="1F1F1F"/></a:dk2><a:lt2><a:srgbClr val="EEEEEE"/></a:lt2><a:accent1><a:srgbClr val="0A84FF"/></a:accent1><a:accent2><a:srgbClr val="FF9F0A"/></a:accent2><a:accent3><a:srgbClr val="30D158"/></a:accent3><a:accent4><a:srgbClr val="FF375F"/></a:accent4><a:accent5><a:srgbClr val="BF5AF2"/></a:accent5><a:accent6><a:srgbClr val="64D2FF"/></a:accent6><a:hlink><a:srgbClr val="0A84FF"/></a:hlink><a:folHlink><a:srgbClr val="BF5AF2"/></a:folHlink></a:clrScheme><a:fontScheme name="Superior"><a:majorFont><a:latin typeface="Helvetica"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont><a:minorFont><a:latin typeface="Helvetica"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme><a:fmtScheme name="Superior"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="12700"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>
    """
}

/// A copy of every notebook kept as a PDF in a folder you pick (Files, iCloud Drive, a USB drive…), mirroring your
/// library's folders. Updated when you close a notebook or leave the app; locked notebooks are never copied.
enum AutoExport {
    static let key = "sn.autoExportFolder"
    static var folder: URL? {
        guard let s = UserDefaults.standard.string(forKey: key) else { return nil }
        return EditorController.resolve(s)
    }
    static var name: String? { folder?.lastPathComponent }
    static func set(_ u: URL?) {
        if let u, let b = EditorController.bookmark(u) { UserDefaults.standard.set(b, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }
    /// Copies notebook `id` out if it changed since its last copy.
    @MainActor static func one(_ id: String) {
        guard let dest = folder, let it = Library.shared.items[id], it.type == .notebook || it.type == .pdf, !Locks.blocked(id), !Locks.isLocked(id) else { return }
        let rel = relPath(id)
        let pkg = it.url
        Task.detached(priority: .utility) {
            let a = dest.startAccessingSecurityScopedResource(); defer { if a { dest.stopAccessingSecurityScopedResource() } }
            let out = dest.appendingPathComponent(rel).appendingPathExtension("pdf")
            let src = (try? pkg.appendingPathComponent("notebook.json").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
            let have = (try? out.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            guard src > have else { return }
            try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            let nb = NotebookFile.load(pkg)
            autoreleasepool { _ = Exporter.pdfFile(nb, pkg: pkg, pages: Array(nb.pages.indices), o: ExportOptions(), to: out) }
        }
    }
    /// These are locked now: the readable copies made of them go.
    @MainActor static func forget(_ ids: [String]) {
        guard let dest = folder else { return }
        let rels = ids.map(relPath)
        Task.detached(priority: .utility) {
            let a = dest.startAccessingSecurityScopedResource(); defer { if a { dest.stopAccessingSecurityScopedResource() } }
            for r in rels { try? FileManager.default.removeItem(at: dest.appendingPathComponent(r).appendingPathExtension("pdf")) }
        }
    }
    /// Every notebook (the first time, or to catch up).
    @MainActor static func all() {
        for it in Library.shared.items.values where it.type == .notebook || it.type == .pdf { one(it.id) }
    }
    @MainActor static func relPath(_ id: String) -> String {
        let lib = Library.shared
        var parts: [String] = [], cur: String? = id
        while let c = cur, let it = lib.items[c] { parts.insert(ZipExport.safe(it.name), at: 0); cur = it.parent }
        return parts.joined(separator: "/")
    }
}

/// Everything (notebooks with their versions, pictures and PDFs, folders, settings) in one .snbackup file, and back.
enum Backup {
    /// Open notebooks save first, so what was just written is in the backup.
    @MainActor static func flushOpen() { for e in UIState.shared.editors.allObjects where !e.gone { e.saveNow() } }
    /// The settings, without the connector's key (whoever has it can read and change your notebooks).
    @MainActor static func settingsData() -> Data {
        var t = Settings.shared.t; t.remoteKey = ""
        return (try? JSONEncoder().encode(t)) ?? Data()
    }
    private static func files(_ root: URL, keys: [URLResourceKey] = [], _ f: (URL, String) -> Bool) {
        let base = root.standardizedFileURL.path
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey] + keys, options: [])
        while let u = e?.nextObject() as? URL {
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let rel = String(u.standardizedFileURL.path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if rel.hasPrefix(".Trash") || rel.hasPrefix("Inbox/") || u.pathExtension == "snbackup" { continue }     // (a backup inside a backup doubles every night)
            if !f(u, rel) { return }
        }
    }
    static func size(_ root: URL) -> Int64 {
        var n: Int64 = 0
        files(root, keys: [.fileSizeKey]) { u, _ in n += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0); return true }
        return n
    }
    /// When anything in the library last changed.
    static func changed(_ root: URL) -> Date {
        var d = Date.distantPast
        files(root, keys: [.contentModificationDateKey]) { u, _ in d = max(d, (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast); return true }
        return d
    }
    /// Everything into one file. Each file is read whole between saves, so a save half-way through can't mix in.
    /// Files the last backup couldn't read (left out without a word before).
    nonisolated(unsafe) static var missed: [String] = []
    static func write(to out: URL, root: URL, settings: Data) -> Bool {
        try? FileManager.default.removeItem(at: out)
        missed = []
        guard let z = ZipWriter(out) else { return false }
        z.add("settings.json", settings)
        files(root) { f, rel in
            if Task.isCancelled || z.failed { return false }
            autoreleasepool { NotebookFile.queue.sync { if !z.addFile("library/" + rel, from: f), !z.failed, FileManager.default.fileExists(atPath: f.path) { missed.append(rel) } } }
            return true
        }
        return z.close() && !Task.isCancelled
    }
    @MainActor static func make() {
        let root = Library.shared.root, settings = settingsData()
        flushOpen()
        UIState.shared.say("Making a backup…")
        Task.detached(priority: .userInitiated) {
            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("Superior Notes backup \(df.string(from: Date())).snbackup")
            let ok = write(to: out, root: root, settings: settings)
            await MainActor.run {
                if ok { UIState.shared.share = ShareItems(items: [out]); if let m = missed.first { UIState.shared.say("\(missed.count == 1 ? "One file" : "\(missed.count) files") couldn't be read and isn't in this backup: \(m)") } } else { UIState.shared.say("Couldn't make the backup. This iPad may be out of space.") }
            }
        }
    }
    @MainActor static func askRestore(_ u: URL) { UIState.shared.restoreAsk = u }
    /// Puts a backup's notebooks into a new "Restored" folder (nothing you have is replaced). Locked notebooks stay
    /// locked.
    @MainActor static func restore(_ u: URL) {
        let lib = Library.shared
        let df = DateFormatter(); df.dateFormat = "MMM d"
        let dest = lib.unique("Restored \(df.string(from: Date()))", ext: nil, in: lib.root)
        UIState.shared.say("Restoring…")
        Task.detached(priority: .userInitiated) {
            let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: u, options: .alwaysMapped), let es = Zip.entries(d) else {
                await MainActor.run { UIState.shared.say("That backup couldn't be opened") }; return
            }
            var n = 0, bad = 0
            for e in es where e.name.hasPrefix("library/") && !e.name.hasSuffix("/") {
                let rel = String(e.name.dropFirst("library/".count))
                    guard !rel.split(separator: "/").contains("..") else { continue }       // (a name can end with a dot: "Lab 1..snote")
                let f = dest.appendingPathComponent(rel)
                try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                if autoreleasepool(invoking: { Zip.extract(d, e, to: f) }) { if f.lastPathComponent == "notebook.json" { n += 1 } }
                else { bad += 1; try? FileManager.default.removeItem(at: f) }       // (half a file would open as a damaged notebook)
            }
            let count = n, missing = bad
            await MainActor.run {
                lib.scan()
                // encrypted notebooks in the backup are locked here too
                let sealed = lib.items.values.filter { $0.url.path.hasPrefix(dest.path + "/") && FileManager.default.fileExists(atPath: $0.url.appendingPathComponent(".sealed").path) }
                for it in sealed where !Settings.shared.t.locked.contains(it.id) { Settings.shared.t.locked.append(it.id) }
                lib.scan()
                UIState.shared.say("Restored \(count) notebook\(count == 1 ? "" : "s") into \(dest.lastPathComponent)" + (missing == 0 ? "" : ". \(plural(missing, "file")) couldn't be restored: free up space and restore it again"))
            }
        }
    }
}
