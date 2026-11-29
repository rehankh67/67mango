import UIKit
import PencilKit
import PDFKit

/// A notebook on disk: a `.snote` package holding notebook.json, drawing.data and (for PDFs) source.pdf.
final class NotebookDocument {
    var url: URL
    var meta: NotebookMeta
    var drawing: PKDrawing
    let cgPDF: CGPDFDocument?
    private let pdfLock = NSLock()

    static let ext = "snote"

    init(url: URL) throws {
        self.url = url
        let data = try Data(contentsOf: url.appendingPathComponent("notebook.json"))
        meta = try JSONDecoder.sn.decode(NotebookMeta.self, from: data)
        if let d = try? Data(contentsOf: url.appendingPathComponent("drawing.data")), let dr = try? PKDrawing(data: d) {
            drawing = dr
        } else {
            drawing = PKDrawing()
        }
        let pdfURL = url.appendingPathComponent("source.pdf")
        cgPDF = FileManager.default.fileExists(atPath: pdfURL.path) ? CGPDFDocument(pdfURL as CFURL) : nil
    }

    var title: String { url.deletingPathExtension().lastPathComponent }
    var isPDF: Bool { cgPDF != nil }

    var frames: [PageFrame] { NotebookDocument.frames(for: meta.pages) }
    var totalHeight: CGFloat { (frames.last?.rect.maxY ?? DocGeometry.letterHeight) }

    static func frames(for pages: [PageInfo]) -> [PageFrame] {
        var y: CGFloat = 0
        var out: [PageFrame] = []
        for (i, p) in pages.enumerated() {
            out.append(PageFrame(index: i, rect: CGRect(x: 0, y: y, width: DocGeometry.width, height: p.height), info: p))
            y += p.height + DocGeometry.gap
        }
        return out
    }

    func paper(for page: PageInfo) -> PaperKind { page.paper ?? meta.paper }

    // MARK: saving
    func save() {
        meta.modified = Date()
        let fm = FileManager.default
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        if let d = try? JSONEncoder.sn.encode(meta) { try? d.write(to: url.appendingPathComponent("notebook.json"), options: .atomic) }
        try? drawing.dataRepresentation().write(to: url.appendingPathComponent("drawing.data"), options: .atomic)
    }

    // MARK: drawing pages (thread safe enough for CATiledLayer)
    func drawPageBackground(_ f: PageFrame, ctx: CGContext) {
        if let idx = f.info.pdfIndex, let pdf = cgPDF, let page = pdf.page(at: idx + 1) {
            ctx.saveGState()
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(f.rect)
            pdfLock.lock()
            NotebookDocument.drawPDF(page, in: f.rect, ctx: ctx)
            pdfLock.unlock()
            ctx.restoreGState()
        } else {
            PaperRenderer.draw(paper(for: f.info), in: f.rect, ctx: ctx)
        }
    }

    static func effectiveSize(_ page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox)
        return page.rotationAngle % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    static func drawPDF(_ page: CGPDFPage, in rect: CGRect, ctx: CGContext) {
        let eff = effectiveSize(page)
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

    /// Renders one page (background + ink) to an image. Ink is drawn in light mode so colours match the paper.
    func renderPage(_ f: PageFrame, width: CGFloat, includeBackground: Bool = true, inkOnly: Bool = false) -> UIImage {
        let scale = width / DocGeometry.width
        let size = CGSize(width: width, height: f.rect.height * scale)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        var ink: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            ink = drawing.image(from: f.rect, scale: scale)
        }
        return UIGraphicsImageRenderer(size: size, format: fmt).image { rc in
            let ctx = rc.cgContext
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            if includeBackground && !inkOnly {
                ctx.saveGState()
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: 0, y: -f.rect.minY)
                drawPageBackground(f, ctx: ctx)
                ctx.restoreGState()
            }
            ink?.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    func writeThumbnail() {
        guard let f = frames.first else { return }
        let img = renderPage(f, width: 320)
        try? img.pngData()?.write(to: url.appendingPathComponent("thumb.png"), options: .atomic)
    }

    // MARK: page edits (strokes below the edit point shift with their pages)
    static func shifted(_ d: PKDrawing, from y: CGFloat, by dy: CGFloat) -> PKDrawing {
        var strokes = d.strokes
        for i in strokes.indices where strokes[i].renderBounds.midY >= y {
            strokes[i].transform = strokes[i].transform.concatenating(CGAffineTransform(translationX: 0, y: dy))
        }
        return PKDrawing(strokes: strokes)
    }

    func insertPage(at index: Int, paper: PaperKind?) {
        let fr = frames
        let y = index < fr.count ? fr[index].rect.minY : totalHeight + DocGeometry.gap
        let page = PageInfo(paper: paper == meta.paper ? nil : paper)
        drawing = NotebookDocument.shifted(drawing, from: y, by: page.height + DocGeometry.gap)
        shiftOverlays(from: y, by: page.height + DocGeometry.gap)
        meta.pages.insert(page, at: min(index, meta.pages.count))
    }

    func duplicatePage(_ index: Int) {
        let fr = frames
        guard index < fr.count else { return }
        let src = fr[index]
        let dy = src.rect.height + DocGeometry.gap
        let copies = drawing.strokes.filter { src.rect.contains(CGPoint(x: $0.renderBounds.midX, y: $0.renderBounds.midY)) }
        var d = NotebookDocument.shifted(drawing, from: src.rect.maxY + 1, by: dy)
        for var s in copies { s.transform = s.transform.concatenating(CGAffineTransform(translationX: 0, y: dy)); d.strokes.append(s) }
        drawing = d
        shiftOverlays(from: src.rect.maxY + 1, by: dy)
        var p = src.info; p.id = UUID()
        meta.pages.insert(p, at: index + 1)
    }

    func deletePage(_ index: Int) {
        let fr = frames
        guard fr.count > 1, index < fr.count else { return }
        let r = fr[index].rect
        let kept = drawing.strokes.filter { !r.insetBy(dx: -2, dy: -DocGeometry.gap / 2).contains(CGPoint(x: $0.renderBounds.midX, y: $0.renderBounds.midY)) }
        drawing = NotebookDocument.shifted(PKDrawing(strokes: kept), from: r.maxY, by: -(r.height + DocGeometry.gap))
        meta.pages.remove(at: index)
        meta.tutorMarks.removeAll { r.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }
        meta.comments.removeAll { r.contains($0.point) }
        shiftOverlays(from: r.maxY, by: -(r.height + DocGeometry.gap))
    }

    private func shiftOverlays(from y: CGFloat, by dy: CGFloat) {
        for i in meta.tutorMarks.indices where meta.tutorMarks[i].rect.midY >= y { meta.tutorMarks[i].rect.origin.y += dy }
        for i in meta.comments.indices where meta.comments[i].point.y >= y { meta.comments[i].point.y += dy }
    }

    func pageIndex(at y: CGFloat) -> Int {
        let fr = frames
        for f in fr where y < f.rect.maxY + DocGeometry.gap / 2 { return f.index }
        return max(0, fr.count - 1)
    }

    // MARK: creating
    static func create(at url: URL, paper: PaperKind) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let meta = NotebookMeta(paper: paper, pages: [PageInfo()])
        try JSONEncoder.sn.encode(meta).write(to: url.appendingPathComponent("notebook.json"), options: .atomic)
        try PKDrawing().dataRepresentation().write(to: url.appendingPathComponent("drawing.data"))
    }

    static func createFromPDF(at url: URL, pdf source: URL, paper: PaperKind) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let dest = url.appendingPathComponent("source.pdf")
        try FileManager.default.copyItem(at: source, to: dest)
        guard let doc = CGPDFDocument(dest as CFURL) else { throw CocoaError(.fileReadCorruptFile) }
        var pages: [PageInfo] = []
        for i in 0..<doc.numberOfPages {
            guard let p = doc.page(at: i + 1) else { continue }
            let eff = effectiveSize(p)
            pages.append(PageInfo(pdfIndex: i, height: eff.width > 0 ? DocGeometry.width * eff.height / eff.width : DocGeometry.letterHeight))
        }
        if pages.isEmpty { pages = [PageInfo()] }
        let meta = NotebookMeta(paper: paper, pages: pages)
        try JSONEncoder.sn.encode(meta).write(to: url.appendingPathComponent("notebook.json"), options: .atomic)
        try PKDrawing().dataRepresentation().write(to: url.appendingPathComponent("drawing.data"))
        if let pk = PDFDocument(url: dest) {
            var texts: [String] = []
            for i in 0..<pk.pageCount { texts.append(pk.page(at: i)?.string ?? "") }
            if let d = try? JSONEncoder.sn.encode(texts) { try? d.write(to: url.appendingPathComponent("text.json")) }
        }
    }
}
