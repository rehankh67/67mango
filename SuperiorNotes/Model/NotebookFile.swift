import UIKit
import PDFKit

/// Reads and writes `.snote` packages: notebook.json, meta.json, thumb.png, source.pdf, images/.
enum NotebookFile {
    static func load(_ u: URL) -> Notebook {
        guard let d = try? Data(contentsOf: u.appendingPathComponent("notebook.json")), let nb = try? JSONDecoder.sn.decode(Notebook.self, from: d) else { return Notebook() }
        return nb
    }

    static func save(_ nb: Notebook, at u: URL) {
        let et = Energy.begin(); defer { Energy.end("Saving", et) }
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        if let d = try? JSONEncoder.sn.encode(nb) { try? d.write(to: u.appendingPathComponent("notebook.json"), options: .atomic) }
        let old = (try? Data(contentsOf: u.appendingPathComponent("meta.json"))).flatMap { try? JSONDecoder.sn.decode(DocMeta.self, from: $0) }
        let meta = DocMeta(pages: nb.pages.count, isPDF: nb.isPDF, created: old?.created ?? Date())
        if let d = try? JSONEncoder.sn.encode(meta) { try? d.write(to: u.appendingPathComponent("meta.json"), options: .atomic) }
    }

    static func create(at u: URL, _ nb: Notebook) throws {
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        save(nb, at: u)
    }

    static func createPDF(at u: URL, from src: URL, paper: String) throws {
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        let dest = u.appendingPathComponent("source.pdf")
        try FileManager.default.copyItem(at: src, to: dest)
        guard let doc = CGPDFDocument(dest as CFURL) else { throw CocoaError(.fileReadCorruptFile) }
        var nb = Notebook()
        nb.isPDF = true; nb.paper = paper; nb.named = true
        nb.pages = (0..<doc.numberOfPages).compactMap { i in
            guard let p = doc.page(at: i + 1) else { return nil }
            let s = PDFDraw.size(p)
            var pg = Page(); pg.pdf = i; pg.h = s.width > 0 ? Double(Ink.PW * s.height / s.width) : Double(Ink.PH)
            return pg
        }
        if nb.pages.isEmpty { nb.pages = [Page()] }
        save(nb, at: u)
        if let pk = PDFDocument(url: dest) {
            // one page at a time: a long PDF's pages (and their text) would otherwise all stay in memory
            let texts = (0..<pk.pageCount).map { i in autoreleasepool { pk.page(at: i)?.string ?? "" } }
            if let d = try? JSONEncoder.sn.encode(texts) { try? d.write(to: u.appendingPathComponent("text.json")) }
        }
    }

    static func pdf(_ u: URL) -> CGPDFDocument? {
        let p = u.appendingPathComponent("source.pdf")
        return FileManager.default.fileExists(atPath: p.path) ? CGPDFDocument(p as CFURL) : nil
    }

    static func image(_ u: URL, _ name: String) -> UIImage? { UIImage(contentsOfFile: u.appendingPathComponent("images").appendingPathComponent(name).path) }
    static func storeImage(_ u: URL, _ img0: UIImage) -> String? {
        // big photos are stored at a sensible size (keeps notebooks small and fast)
        let alpha: Bool = {
            guard let a = img0.cgImage?.alphaInfo else { return false }
            return ![.none, .noneSkipFirst, .noneSkipLast].contains(a)
        }()
        var img = img0
        let longest = max(img0.size.width * img0.scale, img0.size.height * img0.scale)
        if longest > 3000 {
            let k = 3000 / longest, size = CGSize(width: img0.size.width * img0.scale * k, height: img0.size.height * img0.scale * k)
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = !alpha
            img = UIGraphicsImageRenderer(size: size, format: f).image { _ in img0.draw(in: CGRect(origin: .zero, size: size)) }
        }
        let dir = u.appendingPathComponent("images")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // keep transparency: JPEG would turn see-through areas black
        let name = UID.make() + (alpha ? ".png" : ".jpg")
        guard let d = alpha ? img.pngData() : img.jpegData(compressionQuality: 0.88) else { return nil }
        guard (try? d.write(to: dir.appendingPathComponent(name))) != nil else { return nil }
        return name
    }

    static func thumbURL(_ u: URL) -> URL { u.appendingPathComponent("thumb.png") }

    /// Renders the first page into thumb.png for library cards.
    static func writeThumb(_ nb: Notebook, at u: URL) {
        let et = Energy.begin(); defer { Energy.end("Thumbnails", et) }
        guard !nb.pages.isEmpty else { return }
        // the page you were last on, so the library shows where you left off
        let p = nb.pages[min(max(0, LastPage.get(u)), nb.pages.count - 1)]
        let img = PageRenderer.image(page: p, nb: nb, pkg: u, width: 360)
        try? img.pngData()?.write(to: thumbURL(u), options: .atomic)
    }
}

enum PDFDraw {
    static func size(_ page: CGPDFPage) -> CGSize {
        let b = page.getBoxRect(.cropBox)
        return page.rotationAngle % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
    }
    /// Draws a PDF page filling `rect` in a top-left-origin context.
    static func draw(_ page: CGPDFPage, in rect: CGRect, ctx: CGContext) {
        let eff = size(page)
        guard eff.width > 0 else { return }
        let s = rect.width / eff.width
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: s, y: -s)
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: eff), rotate: 0, preserveAspectRatio: true))
        ctx.interpolationQuality = .high
        ctx.drawPDFPage(page)
        ctx.restoreGState()
    }
}

/// The page each notebook was last left on (by its path inside Documents, which survives app updates).
enum LastPage {
    static let key = "sn.lastPage"
    static func id(_ u: URL) -> String {
        let p = u.standardizedFileURL.path
        if let r = p.range(of: "/Documents/") { return String(p[r.upperBound...]) }
        return p
    }
    static func get(_ u: URL) -> Int { (UserDefaults.standard.dictionary(forKey: key)?[id(u)] as? Int) ?? 0 }
    static func set(_ u: URL, _ page: Int) {
        var d = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        if (d[id(u)] as? Int) == page { return }
        d[id(u)] = page; UserDefaults.standard.set(d, forKey: key)
    }
    static func move(_ from: URL, _ to: URL) {
        var d = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        if let v = d.removeValue(forKey: id(from)) { d[id(to)] = v; UserDefaults.standard.set(d, forKey: key) }
    }
}
