import UIKit
import PencilKit

enum Exporter {
    /// Builds a PDF. Original PDF pages stay vector; ink is rendered sharply on top.
    @MainActor
    static func pdf(_ doc: NotebookDocument, pages: [Int]? = nil, paper: Bool = true) -> Data {
        let frames = doc.frames
        let chosen = (pages ?? Array(frames.indices)).filter { $0 < frames.count }
        let pw: CGFloat = 612
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pw, height: 792))
        return r.pdfData { ctx in
            for i in chosen {
                let f = frames[i]
                let s = pw / DocGeometry.width
                let bounds = CGRect(x: 0, y: 0, width: pw, height: f.rect.height * s)
                ctx.beginPage(withBounds: bounds, pageInfo: [:])
                let cg = ctx.cgContext
                cg.saveGState()
                cg.scaleBy(x: s, y: s)
                cg.translateBy(x: 0, y: -f.rect.minY)
                if paper || f.info.pdfIndex != nil { doc.drawPageBackground(f, ctx: cg) }
                cg.restoreGState()
                var ink: UIImage?
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent { ink = doc.drawing.image(from: f.rect, scale: 4) }
                ink?.draw(in: bounds)
            }
        }
    }

    @MainActor
    static func writeTemp(_ doc: NotebookDocument, pages: [Int]? = nil) -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(doc.title).appendingPathExtension("pdf")
        try? pdf(doc, pages: pages).write(to: u, options: .atomic)
        return u
    }

    /// Keeps "Name.pdf" next to the notebook in Files, so it's ready to upload anywhere.
    @MainActor
    static func writeSiblingCopy(_ doc: NotebookDocument) {
        guard AppSettings.shared.keepPDFCopies else { return }
        let u = doc.url.deletingPathExtension().appendingPathExtension("pdf")
        try? pdf(doc).write(to: u, options: .atomic)
    }

    @MainActor
    static func print(_ doc: NotebookDocument, pages: [Int]? = nil) {
        let pc = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = doc.title
        info.outputType = .general
        pc.printInfo = info
        pc.printingItem = pdf(doc, pages: pages)
        pc.present(animated: true, completionHandler: nil)
    }
}
