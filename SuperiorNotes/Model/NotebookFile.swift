import UIKit
import PDFKit

/// Reads and writes `.snote` packages: notebook.json, meta.json, thumb.png, source.pdf, images/.
enum NotebookFile {
    static func load(_ u: URL) -> Notebook {
        guard let d = try? Data(contentsOf: u.appendingPathComponent("notebook.json")), let nb = try? JSONDecoder.sn.decode(Notebook.self, from: d) else { return Notebook() }
        return nb
    }

    static func save(_ nb: Notebook, at u: URL) {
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
            let texts = (0..<pk.pageCount).map { pk.page(at: $0)?.string ?? "" }
            if let d = try? JSONEncoder.sn.encode(texts) { try? d.write(to: u.appendingPathComponent("text.json")) }
        }
    }

    static func pdf(_ u: URL) -> CGPDFDocument? {
        let p = u.appendingPathComponent("source.pdf")
        return FileManager.default.fileExists(atPath: p.path) ? CGPDFDocument(p as CFURL) : nil
    }

    static func image(_ u: URL, _ name: String) -> UIImage? { UIImage(contentsOfFile: u.appendingPathComponent("images").appendingPathComponent(name).path) }
    static func storeImage(_ u: URL, _ img: UIImage) -> String? {
        let dir = u.appendingPathComponent("images")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = UID.make() + ".jpg"
        guard let d = img.jpegData(compressionQuality: 0.88) else { return nil }
        try? d.write(to: dir.appendingPathComponent(name))
        return name
    }

    static func thumbURL(_ u: URL) -> URL { u.appendingPathComponent("thumb.png") }

    /// Renders the first page into thumb.png for library cards.
    static func writeThumb(_ nb: Notebook, at u: URL) {
        guard let p = nb.pages.first else { return }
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
