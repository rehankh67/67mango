import UIKit
import Vision
import PencilKit

/// On-device handwriting recognition with Apple's Vision framework. Free and offline.
enum HandwritingIndex {
    static func signature(_ d: PKDrawing, in r: CGRect) -> String {
        var n = 0, pts = 0
        for s in d.strokes where r.intersects(s.renderBounds) { n += 1; pts += s.path.count }
        return "\(n):\(pts)"
    }

    static func load(_ notebook: URL) -> [String: PageOCR] {
        guard let d = try? Data(contentsOf: notebook.appendingPathComponent("ocr.json")) else { return [:] }
        return (try? JSONDecoder.sn.decode([String: PageOCR].self, from: d)) ?? [:]
    }

    /// Re-reads only the pages whose ink changed.
    @MainActor
    static func update(_ doc: NotebookDocument) async {
        guard AppSettings.shared.indexHandwriting else { return }
        var index = load(doc.url)
        var jobs: [(String, String, CGImage, CGFloat)] = []
        for f in doc.frames {
            let sig = signature(doc.drawing, in: f.rect)
            let key = f.info.id.uuidString
            if sig == "0:0" { index[key] = nil; continue }
            if index[key]?.signature == sig { continue }
            let w: CGFloat = 1600
            if let cg = doc.renderPage(f, width: w, inkOnly: true).cgImage { jobs.append((key, sig, cg, w / DocGeometry.width)) }
        }
        guard !jobs.isEmpty || true else { return }
        for (key, sig, img, scale) in jobs {
            let lines = await Task.detached(priority: .utility) { recognize(img, scale: scale) }.value
            index[key] = PageOCR(signature: sig, lines: lines)
        }
        let valid = Set(doc.meta.pages.map { $0.id.uuidString })
        index = index.filter { valid.contains($0.key) }
        if let d = try? JSONEncoder.sn.encode(index) { try? d.write(to: doc.url.appendingPathComponent("ocr.json"), options: .atomic) }
    }

    static func recognize(_ img: CGImage, scale: CGFloat) -> [OCRLine] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.recognitionLanguages = ["en-US"]
        let h = VNImageRequestHandler(cgImage: img, options: [:])
        try? h.perform([req])
        let W = CGFloat(img.width), H = CGFloat(img.height)
        return (req.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first?.string, !t.isEmpty else { return nil }
            let b = o.boundingBox
            let r = CGRect(x: b.minX * W / scale, y: (1 - b.maxY) * H / scale, width: b.width * W / scale, height: b.height * H / scale)
            return OCRLine(text: t, rect: r)
        }
    }
}

struct SearchHit: Identifiable, Hashable {
    let id = UUID()
    let notebook: URL
    let page: Int?
    let kind: String
    let snippet: String
}

enum LibrarySearch {
    static func run(_ q: String, notebooks: [URL]) -> [SearchHit] {
        let needle = q.lowercased()
        guard needle.count >= 2 else { return [] }
        var out: [SearchHit] = []
        for nb in notebooks {
            guard let d = try? Data(contentsOf: nb.appendingPathComponent("notebook.json")), let meta = try? JSONDecoder.sn.decode(NotebookMeta.self, from: d) else { continue }
            let pageIndex = Dictionary(uniqueKeysWithValues: meta.pages.enumerated().map { ($1.id.uuidString, $0) })
            for (key, p) in HandwritingIndex.load(nb) {
                for l in p.lines where l.text.lowercased().contains(needle) {
                    out.append(SearchHit(notebook: nb, page: pageIndex[key], kind: "Handwriting", snippet: l.text))
                }
            }
            if let td = try? Data(contentsOf: nb.appendingPathComponent("text.json")), let texts = try? JSONDecoder.sn.decode([String].self, from: td) {
                for (i, t) in texts.enumerated() {
                    guard let r = t.lowercased().range(of: needle) else { continue }
                    let lo = t.index(r.lowerBound, offsetBy: -min(50, t.distance(from: t.startIndex, to: r.lowerBound)))
                    let hi = t.index(r.upperBound, offsetBy: min(70, t.distance(from: r.upperBound, to: t.endIndex)))
                    let page = meta.pages.firstIndex { $0.pdfIndex == i } ?? i
                    out.append(SearchHit(notebook: nb, page: page, kind: "PDF text", snippet: String(t[lo..<hi]).replacingOccurrences(of: "\n", with: " ")))
                }
            }
            for m in meta.tutorChat where m.role == "assistant" && m.text.lowercased().contains(needle) {
                out.append(SearchHit(notebook: nb, page: nil, kind: "Claude", snippet: String(m.text.prefix(140))))
                break
            }
            if out.count > 300 { break }
        }
        return out
    }
}
