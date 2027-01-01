import UIKit
import WebKit
import PDFKit
import UniformTypeIdentifiers

/// Turns any document the iPad can read into a PDF, on the iPad: Word, PowerPoint, Excel (and the iWork and
/// OpenDocument files WebKit can show), RTF, plain text, Markdown, CSV and web pages. PDFs and pictures pass through.
enum Convert {
    enum Kind: Equatable { case pdf, image, office, slides, sheet, rtf, text, markdown, csv, html, zip, goodnotes, foreign, unknown }
    enum Fail: LocalizedError {
        case unreadable(String), empty(String), password(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let n): return "\(n) couldn't be opened"
            case .password(let n): return "\(n) has a password. Save a copy without it, then import that"
            case .empty(let n): return "\(n) came out empty: this iPad can't read that kind of file here. Export it as PDF from its app first"
            }
        }
    }

    static let docExts = ["doc", "docx", "docm", "dot", "dotx", "pages", "odt"]
    static let slideExts = ["ppt", "pptx", "pptm", "pps", "ppsx", "key", "odp"]
    static let sheetExts = ["xls", "xlsx", "xlsm", "numbers", "ods"]

    static func kind(_ u: URL) -> Kind {
        let e = u.pathExtension.lowercased()
        switch e {
        case "pdf": return .pdf
        case "zip": return .zip
        case "goodnotes": return .goodnotes
        case "rtf", "rtfd": return .rtf
        case "txt", "text", "log": return .text
        case "md", "markdown", "mdown": return .markdown
        case "csv", "tsv": return .csv
        case "html", "htm", "webarchive": return .html
        default: break
        }
        if ForeignKind.exts.contains(e) { return .foreign }
        if docExts.contains(e) { return .office }
        if slideExts.contains(e) { return .slides }
        if sheetExts.contains(e) { return .sheet }
        if let t = UTType(filenameExtension: e), t.conforms(to: .image) { return .image }
        return .unknown
    }

    /// Everything the import pickers accept.
    /// Built once: every UTType lookup asks the system over IPC, and SwiftUI reads this each time a view with a
    /// file picker redraws (it was half the main thread's time while writing on the 2018 iPad Pro).
    static let types: [UTType] = {
        var t: [UTType] = [.pdf, .image, .rtf, .rtfd, .plainText, .commaSeparatedText, .tabSeparatedText, .html, .zip, .webArchive]
        for e in docExts + slideExts + sheetExts + ["md", "markdown", "goodnotes"] + ForeignKind.exts { if let x = UTType(filenameExtension: e) { t.append(x) } }
        for id in ["org.openxmlformats.wordprocessingml.document", "org.openxmlformats.presentationml.presentation", "org.openxmlformats.spreadsheetml.sheet",
                   "com.microsoft.word.doc", "com.microsoft.powerpoint.ppt", "com.microsoft.excel.xls", "com.apple.iwork.pages.sffpages",
                   "com.apple.iwork.keynote.sffkey", "com.apple.iwork.numbers.sffnumbers", "net.daringfireball.markdown", "com.goodnotesapp.goodnotes.v5"] {
            if let x = UTType(id) { t.append(x) }
        }
        return Array(Set(t))
    }()
    static let backupTypes: [UTType] = [UTType(filenameExtension: "snbackup") ?? .data, .zip, .data]
    /// Files that can be a live table.
    static func isTable(_ u: URL) -> Bool { ["xlsx", "xlsm", "csv", "tsv"].contains(u.pathExtension.lowercased()) }

    /// A PDF of the file (a temporary copy; the caller moves or deletes it). Pictures become one page each.
    @MainActor static func pdf(_ src: URL) async throws -> URL {
        let name = src.deletingPathExtension().lastPathComponent
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("conv-\(UUID().uuidString)").appendingPathExtension("pdf")
        let access = src.startAccessingSecurityScopedResource()
        defer { if access { src.stopAccessingSecurityScopedResource() } }
        // a private copy: Files hands out access that can lapse while WebKit reads
        let local = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: local) }
        let copy = local.appendingPathComponent(src.lastPathComponent)
        try FileManager.default.copyItem(at: src, to: copy)

        let data: Data
        switch kind(src) {
        case .pdf:
            if let d = PDFDocument(url: copy), d.isLocked { throw Fail.password(name) }
            try FileManager.default.copyItem(at: copy, to: out); return out
        case .image:
            guard let d = try? Data(contentsOf: copy), let img = UIImage.downsampled(d), let u = Capture.pdf([img], name: name) else { throw Fail.unreadable(name) }
            return u
        case .rtf, .text:
            let s: NSAttributedString
            if kind(src) == .rtf { s = try NSAttributedString(url: copy, options: [:], documentAttributes: nil) }
            else {
                let raw = (try? String(contentsOf: copy, encoding: .utf8)) ?? (try? String(contentsOf: copy, encoding: .isoLatin1)) ?? ""
                s = NSAttributedString(string: raw, attributes: [.font: UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)])
            }
            data = paginate(UISimpleTextPrintFormatter(attributedText: s))
        case .markdown:
            let raw = (try? String(contentsOf: copy, encoding: .utf8)) ?? ""
            data = try await Web.pdf(html: Markdown.html(raw, title: name), base: local)
        case .csv:
            let raw = (try? String(contentsOf: copy, encoding: .utf8)) ?? (try? String(contentsOf: copy, encoding: .isoLatin1)) ?? ""
            let t = SheetData.csv(raw, name: name, tabs: src.pathExtension.lowercased() == "tsv")
            data = try await Web.pdf(html: t.html, base: local, landscape: t.cols > 6)
        case .html:
            data = try await Web.pdf(file: copy, base: local, slides: false)
        case .slides:
            data = try await Web.pdf(file: copy, base: local, slides: true)
        case .office, .sheet:
            data = try await Web.pdf(file: copy, base: local, slides: false, landscape: kind(src) == .sheet)
        default:
            throw Fail.unreadable(name)
        }
        guard let doc = PDFDocument(data: data), doc.pageCount > 0, !blank(doc) else {
            // iWork files carry a preview of themselves: better than nothing
            if let prev = iWorkPreview(copy) { try prev.write(to: out); return out }
            throw Fail.empty(name)
        }
        try data.write(to: out)
        return out
    }

    /// Text paginated onto Letter pages with half-inch margins.
    static func paginate(_ f: UIPrintFormatter, landscape: Bool = false) -> Data {
        let r = UIPrintPageRenderer()
        r.addPrintFormatter(f, startingAtPageAt: 0)
        let paper = landscape ? CGRect(x: 0, y: 0, width: 792, height: 612) : CGRect(x: 0, y: 0, width: 612, height: 792)
        r.setValue(paper, forKey: "paperRect")
        r.setValue(paper.insetBy(dx: 36, dy: 36), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        r.prepare(forDrawingPages: NSRange(location: 0, length: max(1, r.numberOfPages)))
        for i in 0..<max(1, r.numberOfPages) { UIGraphicsBeginPDFPage(); r.drawPage(at: i, in: UIGraphicsGetPDFContextBounds()) }
        UIGraphicsEndPDFContext()
        return data as Data
    }

    /// Every page has nothing on it: the file wasn't understood.
    static func blank(_ doc: PDFDocument) -> Bool {
        if (doc.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count > 0 { return false }
        // no text: look at the first page's pixels (slides and scans are pictures)
        guard let p = doc.page(at: 0) else { return true }
        let img = p.thumbnail(of: CGSize(width: 60, height: 60), for: .mediaBox)
        return VideoModel.blank(img)
    }

    /// The preview a Pages, Keynote or Numbers file keeps inside it (a PDF in older files, a picture in newer).
    static func iWorkPreview(_ u: URL) -> Data? {
        guard ["pages", "key", "numbers"].contains(u.pathExtension.lowercased()) else { return nil }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
        func get(_ n: String) -> Data? {
            if isDir.boolValue { return try? Data(contentsOf: u.appendingPathComponent(n)) }
            return ZipFile(url: u)?.read(n)
        }
        if let p = get("QuickLook/Preview.pdf") ?? get("preview.pdf") { return p }
        if let j = get("preview.jpg") ?? get("QuickLook/Thumbnail.jpg"), let img = UIImage(data: j), let u = Capture.pdf([img], name: "preview") { return try? Data(contentsOf: u) }
        return nil
    }
}

/// An off-screen web view that lays a document out and prints it to PDF. Office files are shown by WebKit itself.
@MainActor final class Web: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private var done: CheckedContinuation<Void, Error>?
    private var holder: UIView?

    private init(width: CGFloat, persistent: Bool = false) {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = persistent ? .default() : .nonPersistent()
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 1000), configuration: cfg)
        super.init()
        web.navigationDelegate = self
        // in a window (invisible) so it lays out like a shown page
        if let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            let h = UIView(frame: CGRect(x: -width - 50, y: 0, width: width, height: 1000))
            h.alpha = 0.01; h.isUserInteractionEnabled = false; h.clipsToBounds = true
            h.addSubview(web); w.addSubview(h); holder = h
        }
    }
    deinit { }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { done?.resume(); done = nil }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { done?.resume(throwing: e); done = nil }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { done?.resume(throwing: e); done = nil }

    private func wait(_ load: () -> Void) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in done = k; load() }
        // WebKit converts Office files after the page "finishes": wait until something is there
        for _ in 0..<40 {
            let n = (try? await web.evaluateJavaScript("(document.body ? document.body.innerText.length + document.images.length * 50 + document.querySelectorAll('svg,canvas,img').length * 50 : 0)") as? Int) ?? 0
            if n > 0 { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        try await Task.sleep(for: .milliseconds(400))
    }
    private func finish() { web.stopLoading(); web.removeFromSuperview(); holder?.removeFromSuperview() }

    static func pdf(file: URL, base: URL, slides: Bool, landscape: Bool = false) async throws -> Data {
        let w = Web(width: slides ? 1024 : landscape ? 1000 : 816)
        defer { w.finish() }
        try await w.wait { w.web.loadFileURL(file, allowingReadAccessTo: base) }
        if slides, let d = try await w.slidePDF() { return d }
        return Convert.paginate(w.web.viewPrintFormatter(), landscape: landscape)
    }
    static func pdf(html: String, base: URL, landscape: Bool = false) async throws -> Data {
        let w = Web(width: landscape ? 1000 : 816)
        defer { w.finish() }
        try await w.wait { w.web.loadHTMLString(html, baseURL: base) }
        return Convert.paginate(w.web.viewPrintFormatter(), landscape: landscape)
    }
    /// A web page from the internet as PDF pages (with the side window's sign-ins).
    static func pdf(url: URL) async throws -> Data {
        let w = Web(width: 900, persistent: true)
        defer { w.finish() }
        try await w.wait { w.web.load(URLRequest(url: url)) }
        try await Task.sleep(for: .milliseconds(800))       // pages that fill themselves in after loading
        return Convert.paginate(w.web.viewPrintFormatter())
    }
    /// A web page (already signed in, in its own web view) as PDF pages.
    static func pdf(of web: WKWebView) -> Data { Convert.paginate(web.viewPrintFormatter()) }

    /// Slides: WebKit shows them one under another. Finds them (same-size boxes, wider than tall), takes the whole
    /// page as one tall PDF page and cuts it into one PDF page per slide, still vector.
    private func slidePDF() async throws -> Data? {
        let js = """
        (function(){
          const W = document.documentElement.scrollWidth;
          let best = [];
          const all = document.body.querySelectorAll('*');
          const groups = new Map();
          for (const el of all) {
            const r = el.getBoundingClientRect();
            if (r.width < W * 0.5 || r.height < 120) continue;
            const a = r.width / r.height; if (a < 1.1 || a > 2.2) continue;
            const k = Math.round(r.width) + 'x' + Math.round(r.height) + '@' + (el.parentElement ? el.parentElement.tagName : '');
            const list = groups.get(k) || []; list.push([r.left + window.scrollX, r.top + window.scrollY, r.width, r.height]); groups.set(k, list);
          }
          for (const v of groups.values()) {
            // nested boxes of the same size: keep the outer ones (no overlaps)
            const keep = []; for (const r of v) { if (!keep.some(k => Math.abs(k[1] - r[1]) < 2)) keep.push(r) }
            if (keep.length > best.length) best = keep;
          }
          best.sort((a, b) => a[1] - b[1]);
          return JSON.stringify({w: W, h: document.documentElement.scrollHeight, s: best});
        })()
        """
        guard let s = try? await web.evaluateJavaScript(js) as? String, let d = s.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let W = o["w"] as? Double, let H = o["h"] as? Double, let rs = o["s"] as? [[Double]], !rs.isEmpty else { return nil }
        // make the view as tall as the page so the PDF holds all of it
        web.frame.size.height = CGFloat(H)
        holder?.frame.size.height = CGFloat(H)
        try await Task.sleep(for: .milliseconds(200))
        let cfg = WKPDFConfiguration()
        cfg.rect = CGRect(x: 0, y: 0, width: W, height: H)
        let tall = try await web.pdf(configuration: cfg)
        guard let doc = CGPDFDocument(CGDataProvider(data: tall as CFData)!), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.mediaBox)
        let k = box.width / CGFloat(W)
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData) else { return nil }
        var first = CGRect(x: 0, y: 0, width: rs[0][2] * k, height: rs[0][3] * k)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &first, nil) else { return nil }
        // the tall page may have been split into several PDF pages: work in "whole document" units
        let pages = (1...doc.numberOfPages).compactMap { doc.page(at: $0) }
        let heights = pages.map { $0.getBoxRect(.mediaBox).height }
        for r in rs {
            var mb = CGRect(x: 0, y: 0, width: r[2] * k, height: r[3] * k)
            ctx.beginPage(mediaBox: &mb)
            var top = 0.0 as CGFloat
            for (j, p) in pages.enumerated() {
                let ph = heights[j]
                let y0 = CGFloat(r[1]) * k, y1 = y0 + CGFloat(r[3]) * k
                if top + ph > y0 && top < y1 {
                    ctx.saveGState()
                    ctx.clip(to: mb)
                    // PDF y goes up: this page's top sits at (slide top − page top) above the slide's top edge
                    ctx.translateBy(x: -CGFloat(r[0]) * k, y: mb.height - (ph - (y0 - top)))
                    ctx.drawPDFPage(p)
                    ctx.restoreGState()
                }
                top += ph
            }
            ctx.endPage()
        }
        ctx.closePDF()
        return out as Data
    }
}

/// Enough Markdown for notes: headings, lists, quotes, code, bold/italic, links, tables, rules.
enum Markdown {
    static func inline(_ s: String) -> String {
        var t = s.xml
        let rules: [(String, String)] = [
            (#"`([^`]+)`"#, "<code>$1</code>"),
            (#"\*\*([^*]+)\*\*"#, "<b>$1</b>"), (#"__([^_]+)__"#, "<b>$1</b>"),
            (#"\*([^*]+)\*"#, "<i>$1</i>"), (#"(?<![A-Za-z0-9])_([^_]+)_(?![A-Za-z0-9])"#, "<i>$1</i>"),
            (#"~~([^~]+)~~"#, "<s>$1</s>"),
            (#"!\[([^\]]*)\]\(([^)\s]+)[^)]*\)"#, "<img alt=\"$1\" src=\"$2\">"),
            (#"\[([^\]]+)\]\(([^)\s]+)[^)]*\)"#, "<a href=\"$2\">$1</a>"),
        ]
        for (p, r) in rules { t = t.replacingOccurrences(of: p, with: r, options: .regularExpression) }
        return t
    }
    static func html(_ md: String, title: String) -> String {
        var out: [String] = []
        var list: String? = nil, code = false, para: [String] = [], table: [[String]] = []
        func flushPara() { if !para.isEmpty { out.append("<p>" + para.map(inline).joined(separator: " ") + "</p>"); para = [] } }
        func flushList() { if let l = list { out.append("</\(l)>"); list = nil } }
        func flushTable() {
            guard !table.isEmpty else { return }
            var h = "<table>"
            for (i, r) in table.enumerated() { h += "<tr>" + r.map { i == 0 ? "<th>\(inline($0))</th>" : "<td>\(inline($0))</td>" }.joined() + "</tr>" }
            out.append(h + "</table>"); table = []
        }
        for raw in md.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { flushPara(); flushList(); flushTable(); out.append(code ? "</pre>" : "<pre>"); code.toggle(); continue }
            if code { out.append(raw.xml); continue }
            if line.hasPrefix("|") {
                flushPara(); flushList()
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ $0.range(of: #"^:?-{2,}:?$"#, options: .regularExpression) != nil }) { continue }
                table.append(cells); continue
            } else { flushTable() }
            if line.isEmpty { flushPara(); flushList(); continue }
            if let m = line.range(of: #"^#{1,6}\s"#, options: .regularExpression) {
                flushPara(); flushList()
                let n = line[m].filter { $0 == "#" }.count
                out.append("<h\(n)>\(inline(String(line[m.upperBound...])))</h\(n)>"); continue
            }
            if line.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil { flushPara(); flushList(); out.append("<hr>"); continue }
            if line.hasPrefix(">") { flushPara(); flushList(); out.append("<blockquote>\(inline(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))</blockquote>"); continue }
            if let m = line.range(of: #"^([-*+]|\d+[.)])\s"#, options: .regularExpression) {
                flushPara()
                let kind = line[m].first!.isNumber ? "ol" : "ul"
                if list != kind { flushList(); out.append("<\(kind)>"); list = kind }
                var item = String(line[m.upperBound...])
                if item.hasPrefix("[ ] ") { item = "☐ " + item.dropFirst(4) } else if item.lowercased().hasPrefix("[x] ") { item = "☑ " + item.dropFirst(4) }
                out.append("<li>\(inline(item))</li>"); continue
            }
            flushList(); para.append(line)
        }
        flushPara(); flushList(); flushTable(); if code { out.append("</pre>") }
        return page(out.joined(separator: "\n"), title: title)
    }
    static func page(_ body: String, title: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>\(title.xml)</title>
        <style>
        body{font:15px/1.5 -apple-system,Helvetica,sans-serif;color:#1d1d1f;margin:0;padding:0}
        h1{font-size:26px;margin:.6em 0 .3em}h2{font-size:21px;margin:.8em 0 .3em}h3{font-size:17px;margin:.8em 0 .2em}
        pre{background:#f4f4f6;padding:10px;border-radius:6px;white-space:pre-wrap;font:12px Menlo,monospace}
        code{background:#f4f4f6;padding:1px 4px;border-radius:4px;font:13px Menlo,monospace}
        blockquote{border-left:3px solid #ccc;margin:.5em 0;padding-left:12px;color:#555}
        table{border-collapse:collapse;margin:.6em 0;font-size:13px}td,th{border:1px solid #ccc;padding:4px 8px;text-align:left;vertical-align:top}th{background:#f4f4f6}
        img{max-width:100%}hr{border:0;border-top:1px solid #ccc}
        </style></head><body>\(body)</body></html>
        """
    }
}
