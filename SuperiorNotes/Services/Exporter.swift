import UIKit
import PDFKit

struct ExportOptions: Codable, Equatable {
    var paper = true, orig = true, hl = true, ink = true, media = true, marks = true
    var q = "hi"
    var fmt = "pdf"             // pdf | images | text | docx | pptx | cards
    var annot = false           // PDF: ink as annotations other apps can edit
    var list = false            // PDF: comments and bookmarks listed at the end
    var jpeg = false, long = false    // pictures
    var md = true               // text: Markdown (or plain)
    var docPics = true          // Word: a picture of each page too
    var splitBk: Bool? = nil    // PDF: booklet pages as two normal pages each (otherwise one double-width page)
    static func load() -> ExportOptions { (UserDefaults.standard.data(forKey: "sn.exp").flatMap { try? JSONDecoder().decode(ExportOptions.self, from: $0) }) ?? ExportOptions() }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "sn.exp") } }
}

enum Exporter {
    static func unnamed(_ n: String) -> Bool { n.trimmingCharacters(in: .whitespaces).range(of: #"^untitled( notebook| pdf)?( \d+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil }
    static func fsafe(_ n: String) -> String {
        let s = n.replacingOccurrences(of: #"[\\/:*?"<>|\u0000-\u001f]+"#, with: "-", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "Untitled" : String(s.prefix(120))
    }
    @MainActor static func exportName(_ it: Item, _ lib: Library) -> String {
        let p = it.parent.flatMap { lib.items[$0] }
        if unnamed(it.name) || Brain.isDefault(it.name), let s = AICache.shared.info[it.id]?.title, !s.isEmpty { return Brain.clean(s) }
        if unnamed(it.name) { return "\(p.map { $0.name + " " } ?? "")\(Date().formatted(.dateTime.month(.abbreviated).day()))" }
        if let p, p.type == .group, it.name == "My work" { return p.name }
        return it.name
    }

    static func textLayer(_ lines: [OCRLine], _ cg: CGContext) {
        cg.saveGState()
        cg.setTextDrawingMode(.invisible)
        for l in lines where l.box.count == 4 && !l.text.isEmpty {
            let w = l.box[2] - l.box[0], h = l.box[3] - l.box[1]
            guard w > 2, h > 2 else { continue }
            let f = UIFont.systemFont(ofSize: max(4, h * 0.8))
            let s = NSAttributedString(string: l.text, attributes: [.font: f, .foregroundColor: UIColor.clear])
            let tw = max(1, s.size().width)
            cg.saveGState()
            cg.translateBy(x: l.box[0], y: l.box[1])
            cg.scaleBy(x: w / tw, y: 1)
            s.draw(at: .zero)
            cg.restoreGState()
        }
        cg.restoreGState()
    }

    /// Vector PDF: original PDF pages stay vector, ink is drawn as paths on top.
    /// A PDF of some pages, in memory (one page to print, a few pages for the AI). For whole notebooks
    /// use `pdfFile`, which writes page by page and never holds the document in memory.
    static func pdf(_ nb: Notebook, pkg: URL, pages: [Int], o: ExportOptions) -> Data {
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let data = r.pdfData { ctx in render(nb, pkg: pkg, pages: pages, o: o, ctx) }
        guard o.marks, !splits(nb, pages, o), let doc = PDFDocument(data: data), outline(doc, nb, pkg: pkg, pages: pages) else { return data }
        return doc.dataRepresentation() ?? data
    }

    /// A PDF written straight to a file, one page at a time.
    @discardableResult
    static func pdfFile(_ nb: Notebook, pkg: URL, pages: [Int], o: ExportOptions, to url: URL) -> Bool {
        let fm = FileManager.default
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? fm.removeItem(at: tmp) }
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        guard (try? r.writePDF(to: tmp) { ctx in render(nb, pkg: pkg, pages: pages, o: o, ctx) }) != nil else { return false }
        // bookmarks need the PDF opened again and rewritten: only when there are any
        if o.marks, !splits(nb, pages, o), !nb.index.isEmpty || !(Brain.load(pkg)?.outline ?? []).isEmpty, let doc = PDFDocument(url: tmp), outline(doc, nb, pkg: pkg, pages: pages) {
            let t2 = tmp.appendingPathExtension("o")
            defer { try? fm.removeItem(at: t2) }
            if doc.write(to: t2) { return place(t2, at: url) }
        }
        return place(tmp, at: url)
    }
    private static func place(_ made: URL, at url: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { return (try? fm.replaceItemAt(url, withItemAt: made)) != nil }
        return (try? fm.moveItem(at: made, to: url)) != nil
    }

    /// Booklet pages exported as two pages each (bookmarks would point at the wrong pages, so they're left out then).
    static func splits(_ nb: Notebook, _ pages: [Int], _ o: ExportOptions) -> Bool {
        o.splitBk == true && pages.contains { $0 < nb.pages.count && nb.pages[$0].booklet }
    }
    /// PDF width of a page: a booklet page is two Letter-width pages side by side (or one, for each half when split).
    static func pdfWidth(_ p: Page, half: Bool) -> CGFloat { p.booklet && !half ? 1224 : 612 }

    private static func render(_ nb: Notebook, pkg: URL, pages: [Int], o: ExportOptions, _ ctx: UIGraphicsPDFRendererContext) {
        // (any notebook can hold PDF pages: one that didn't start as a PDF exported them blank)
        let src = pages.contains(where: { nb.pages[safe: $0]?.pdf != nil }) ? NotebookFile.pdf(pkg) : nil
        let ocr = o.ink ? OCR.load(pkg) : [:]
        for i in pages where i < nb.pages.count {
          let p = nb.pages[i]
          let sides: [Int?] = p.booklet && o.splitBk == true ? [0, 1] : [nil]
          for side in sides {
            autoreleasepool {
                let H = CGFloat(p.height)
                // a booklet half is 400 units wide on a 612-point page; everything else maps 800 units to its width
                let pw = pdfWidth(p, half: side != nil), scale: CGFloat = side != nil ? pw / Page.fold : pw / Ink.PW
                ctx.beginPage(withBounds: CGRect(x: 0, y: 0, width: pw, height: H * scale), pageInfo: [:])
                let cg = ctx.cgContext
                cg.saveGState(); cg.scaleBy(x: scale, y: scale)
                if let side {
                    cg.translateBy(x: -CGFloat(side) * Page.fold, y: 0)
                    cg.clip(to: CGRect(x: CGFloat(side) * Page.fold, y: 0, width: Page.fold, height: H))
                }
                if let pi = p.pdf, let src, let pp = src.page(at: pi + 1) {
                    cg.setFillColor(UIColor.white.cgColor); cg.fill(CGRect(x: 0, y: 0, width: Ink.PW, height: H))
                    if o.orig { PDFDraw.draw(pp, in: CGRect(x: 0, y: 0, width: Ink.PW, height: H), ctx: cg) }
                } else if o.paper {
                    if p.booklet { PageRenderer.drawBooklet(p.paper ?? nb.paper, ctx: cg, H: H, k: scale * 2, fold: false) }
                    else { Paper.draw(p.paper ?? nb.paper, ctx: cg, H: H, k: scale * 2, unit: CGFloat(p.bs ?? 1)) }
                }
                if o.media { ObjectDraw.draw(p.images.filter { $0.ai == nil }, pkg: pkg, ctx: cg) }
                // Claude's marks you haven't kept aren't part of the page; the marker only if you asked for it (and then
                // only what's on the page: the PDF page is the page)
                let mk = MarkerExport.on
                let st = p.strokes.filter { $0.ai == nil && $0.tool != "tape" && ($0.tool != "marker" || mk) && (($0.tool == "hl" && o.hl) || ($0.tool != "hl" && o.ink)) }
                StrokeDraw.drawInk(st, ctx: cg, k: scale * 2)
                // the recognized handwriting as invisible text, so Files, Spotlight and any PDF app can search it
                if let lines = ocr[p.id]?.lines, !lines.isEmpty { textLayer(lines, cg) }
                cg.restoreGState()
            }
          }
        }
    }

    /// A whiteboard's frames, each as a PDF page of its paper size.
    static func boardPDF(_ nb: Notebook, pkg: URL) -> Data {
        // board by board, in the order the frames were placed on each
        let frames = (nb.frames ?? []).enumerated().sorted { ($0.element.page ?? 0, $0.offset) < ($1.element.page ?? 0, $1.offset) }.map(\.element)
        let first: (w: Double, h: Double) = frames.first?.paper ?? (w: 612, h: 792)
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: first.w, height: first.h)).pdfData { ctx in
            for f in frames {
                guard let p = nb.pages[safe: f.page ?? 0] else { continue }
                autoreleasepool {
                    let pw = CGFloat(f.paper.w), ph = CGFloat(f.paper.h), s = pw / CGFloat(f.w)
                    ctx.beginPage(withBounds: CGRect(x: 0, y: 0, width: pw, height: ph), pageInfo: [:])
                    let cg = ctx.cgContext
                    cg.saveGState()
                    cg.clip(to: CGRect(x: 0, y: 0, width: pw, height: ph))
                    cg.scaleBy(x: s, y: s); cg.translateBy(x: -CGFloat(f.x), y: -CGFloat(f.y))
                    Paper.draw(p.paper ?? nb.paper, ctx: cg, H: CGFloat(p.height), k: s * 2, unit: CGFloat(p.bs ?? 1))
                    ObjectDraw.draw(p.images.filter { $0.ai == nil }, pkg: pkg, ctx: cg)
                    let mk = MarkerExport.on
                    StrokeDraw.drawInk(p.strokes.filter { $0.ai == nil && $0.tool != "tape" && ($0.tool != "marker" || mk) }, ctx: cg, k: s * 2)
                    cg.restoreGState()
                }
            }
        }
    }

    /// The contents (AI outline) and index as PDF bookmarks. False when there's nothing to add.
    private static func outline(_ doc: PDFDocument, _ nb: Notebook, pkg: URL, pages: [Int]) -> Bool {
        func scale(_ page: Int) -> CGFloat { pdfWidth(nb.pages[page], half: false) / Ink.PW }
        let aiOutline = Brain.load(pkg)?.outline ?? []
        guard !nb.index.isEmpty || !aiOutline.isEmpty else { return false }
        let root = PDFOutline()
        // contents first, nested by level
        var parents: [Int: PDFOutline] = [0: root]
        for h in aiOutline {
            guard nb.pages.indices.contains(h.page), let j = pages.firstIndex(of: h.page), let pg = doc.page(at: j) else { continue }
            let ol = PDFOutline(); ol.label = h.title
            ol.destination = PDFDestination(page: pg, at: CGPoint(x: 0, y: pg.bounds(for: .mediaBox).height - CGFloat(h.y) * scale(h.page)))
            let parent = parents[h.level - 1] ?? parents[0]!
            parent.insertChild(ol, at: parent.numberOfChildren)
            parents[h.level] = ol
        }
        for e in nb.index.sorted(by: { ($0.page, $0.y) < ($1.page, $1.y) }) {
            guard nb.pages.indices.contains(e.page), let j = pages.firstIndex(of: e.page), let pg = doc.page(at: j) else { continue }
            let ol = PDFOutline(); ol.label = e.title
            let h = pg.bounds(for: .mediaBox).height
            ol.destination = PDFDestination(page: pg, at: CGPoint(x: 0, y: h - CGFloat(e.y) * scale(e.page)))
            root.insertChild(ol, at: root.numberOfChildren)
        }
        doc.outlineRoot = root
        return true
    }

    @MainActor static func print(_ data: Data, name: String) {
        let pc = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil); info.jobName = name; info.outputType = .general
        pc.printInfo = info; pc.printingItem = data
        pc.present(animated: true, completionHandler: nil)
    }

    /// Keeps "Name.pdf" next to the notebook in Files so it's ready to upload anywhere.
    static func writeSibling(_ nb: Notebook, pkg: URL) {
        let et = Energy.begin(); defer { Energy.end("PDF copy in Files", et) }
        // closed, then renamed, deleted or locked before this got here: no copy (it was left behind in Files at the old name)
        func stale() -> Bool { !FileManager.default.fileExists(atPath: pkg.path) || Vault.isSealed(pkg) }
        if stale() { return }
        let u = pkg.pdfCopy, read = readings(pkg)       // (taken first: what's read while it's drawn isn't in it)
        if !patch(nb, pkg: pkg, u) { pdfFile(nb, pkg: pkg, pages: Array(nb.pages.indices), o: ExportOptions(), to: u) }
        if stale() { try? FileManager.default.removeItem(at: u); return }       // …or while it was being made
        guard let at = u.changedAt else { return }
        lastLock.lock(); last = [u.path: (at, nb, read)]; lastLock.unlock()
    }
    /// The notebook as it was when its PDF copy was last made (only the newest one: its ink is shared with the editor's).
    nonisolated(unsafe) private static var last: [String: (at: Date, nb: Notebook, read: [String: String])] = [:]
    /// Which ink each page's handwriting was read from.
    private static func readings(_ pkg: URL) -> [String: String] { OCR.load(pkg).mapValues { "\($0.sig)/\($0.lines.count)" } }
    private static let lastLock = NSLock()
    static func forgetLast() { lastLock.lock(); last = [:]; lastLock.unlock() }
    /// Redoes only the pages that changed since the copy that's there. False: make it all again (a page was added or moved,
    /// a lot changed, or the file isn't the one made last).
    static func patch(_ nb: Notebook, pkg: URL, _ u: URL) -> Bool {
        lastLock.lock(); let l = last[u.path]; lastLock.unlock()
        let o = ExportOptions(), all = Array(nb.pages.indices)
        guard let l, u.changedAt == l.at, nb.pages.count >= 4, l.nb.paper == nb.paper, l.nb.pages.map(\.id) == nb.pages.map(\.id), l.nb.index == nb.index, !splits(nb, all, o) else { return false }
        let read = readings(pkg)
        let changed = all.filter { l.nb.pages[$0] != nb.pages[$0] || l.read[nb.pages[$0].id] != read[nb.pages[$0].id] }
        if changed.isEmpty { return true }
        guard changed.count * 3 <= nb.pages.count, let doc = PDFDocument(url: u), doc.pageCount == nb.pages.count, !doc.isEncrypted else { return false }
        let d = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { ctx in render(nb, pkg: pkg, pages: changed, o: o, ctx) }
        guard let part = PDFDocument(data: d), part.pageCount == changed.count else { return false }
        for (k, i) in changed.enumerated() {
            guard let p = part.page(at: k)?.copy() as? PDFPage else { return false }
            doc.removePage(at: i); doc.insert(p, at: i)
        }
        if o.marks { _ = outline(doc, nb, pkg: pkg, pages: all) }      // bookmarks point at the new pages
        let tmp = u.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard doc.write(to: tmp) else { return false }
        return (try? FileManager.default.replaceItemAt(u, withItemAt: tmp)) != nil
    }
}

/// The whole library (or one folder) as a .zip of PDFs, keeping the folder structure.
enum ZipExport {
    static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let t = s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "Untitled" : String(t.prefix(80))
    }
    /// Builds the zip off the main thread and returns its file URL.
    @MainActor static func share(root: String?) {
        UIState.shared.say("Exporting…")
        Task { @MainActor in
            if let u = await make(root: root) { UIState.shared.share = ShareItems(items: [u]) } else { UIState.shared.say("Couldn’t export") }
        }
    }
    @MainActor static func make(root: String?) async -> URL? {
        let lib = Library.shared
        let base = safe(root.flatMap { lib.items[$0]?.name } ?? "Superior Notes")
        for e in UIState.shared.editors.allObjects where !e.gone { e.flush() }      // what was just written is in it
        // snapshot the tree on the main actor
        struct Job { var path: String; var url: URL; var link: String?; var isDoc: Bool }
        var jobs: [Job] = [], dirs: [String] = []
        func walk(_ pid: String?, _ pre: String) {
            var used = Set<String>()
            func uniq(_ n: String) -> String { var x = n, j = 2; while used.contains(x.lowercased()) { x = "\(n) \(j)"; j += 1 }; used.insert(x.lowercased()); return x }
            for k in lib.sorted(lib.kids(pid), by: "name") {
                switch k.type {
                case .folder, .group: let p = pre + uniq(safe(k.name)) + "/"; dirs.append(p); walk(k.id, p)
                case .notebook, .pdf: if !Locks.blocked(k.id) { jobs.append(Job(path: pre + uniq(safe(k.name)) + ".pdf", url: k.url, link: nil, isDoc: true)) }
                case .link: jobs.append(Job(path: pre + uniq(safe(k.name)) + ".url", url: k.url, link: k.link, isDoc: false))
                }
            }
        }
        walk(root, "")
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString)", isDirectory: true)
            let top = tmp.appendingPathComponent(base, isDirectory: true)
            try? fm.createDirectory(at: top, withIntermediateDirectories: true)
            for d in dirs { try? fm.createDirectory(at: top.appendingPathComponent(d, isDirectory: true), withIntermediateDirectories: true) }
            for j in jobs {
                let dest = top.appendingPathComponent(j.path)
                if j.isDoc {
                    let nb = NotebookFile.loadSettled(j.url)
                    autoreleasepool { _ = Exporter.pdfFile(nb, pkg: j.url, pages: Array(nb.pages.indices), o: ExportOptions(), to: dest) }
                } else if let l = j.link {
                    try? "[InternetShortcut]\r\nURL=\(l)\r\n".write(to: dest, atomically: true, encoding: .utf8)
                }
            }
            // iOS zips a folder when it's read "for uploading"
            var out: URL?, err: NSError?
            NSFileCoordinator().coordinate(readingItemAt: top, options: .forUploading, error: &err) { zipped in
                let final = tmp.appendingPathComponent(base + ".zip")
                if (try? fm.copyItem(at: zipped, to: final)) != nil { out = final }
            }
            return out
        }.value
    }
}
