import UIKit
import Vision

struct SearchHit: Identifiable, Hashable {
    let id = UUID()
    let doc: String
    let name: String
    let type: String
    let page: Int?
    let y: Double?
    let kind: String
    let snippet: String
    let `where`: String
}

struct OCRLine: Codable { var text: String; var box: [Double] }
struct PageOCR: Codable { var sig: String; var lines: [OCRLine] }

/// Free on-device handwriting index (Apple Vision). Re-reads only pages whose ink changed.
enum OCR {
    static func sig(_ p: Page) -> String { "\(p.strokes.count):\(p.strokes.reduce(0) { $0 + $1.pts.count }):\(p.images.count)" }
    static func load(_ u: URL) -> [String: PageOCR] {
        (try? Data(contentsOf: u.appendingPathComponent("ocr.json"))).flatMap { try? JSONDecoder().decode([String: PageOCR].self, from: $0) } ?? [:]
    }
    static func unread(_ u: URL, _ nb: Notebook) -> Int {
        let idx = load(u)
        return nb.pages.filter { !$0.strokes.isEmpty && idx[$0.id]?.sig != sig($0) }.count
    }
    static func index(_ u: URL) async {
        guard await Settings.shared.t.localOcr else { return }
        let nb = NotebookFile.load(u)
        var idx = load(u)
        for p in nb.pages where !p.strokes.isEmpty && idx[p.id]?.sig != sig(p) {
            let et = Energy.begin()
            let img = PageRenderer.image(page: p, nb: nb, pkg: u, width: 1600, background: false)
            guard let cg = img.cgImage else { Energy.end("Handwriting search index", et); continue }
            idx[p.id] = PageOCR(sig: sig(p), lines: recognize(cg, scale: 1600 / Ink.PW))
            Energy.end("Handwriting search index", et)
        }
        let ids = Set(nb.pages.map(\.id))
        idx = idx.filter { ids.contains($0.key) }
        if let d = try? JSONEncoder().encode(idx) { try? d.write(to: u.appendingPathComponent("ocr.json"), options: .atomic) }
    }
    /// Forgets every handwriting index and reads all notebooks again, in the background.
    @MainActor static func rebuildAll() {
        let urls = Library.shared.items.values.filter { $0.type == .notebook || $0.type == .pdf }.map(\.url)
        Task.detached(priority: .utility) {
            for u in urls {
                try? FileManager.default.removeItem(at: u.appendingPathComponent("ocr.json"))
                await OCR.index(u)
            }
        }
    }
    static func recognize(_ img: CGImage, scale: CGFloat) -> [OCRLine] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
        let W = Double(img.width), H = Double(img.height), s = Double(scale)
        return (req.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first?.string, !t.isEmpty else { return nil }
            let b = o.boundingBox
            return OCRLine(text: t, box: [b.minX * W / s, (1 - b.maxY) * H / s, b.maxX * W / s, (1 - b.minY) * H / s])
        }
    }
}

enum Search {
    static func run(_ q: String, docs: [Item]) -> [SearchHit] {
        let n = q.lowercased()
        var out: [SearchHit] = []
        for it in docs {
            let u = it.url, nb = NotebookFile.load(u)
            let wh = it.id.split(separator: "/").dropLast().joined(separator: " › ")
            let w = wh.isEmpty ? "Library" : wh
            func add(_ page: Int?, _ y: Double?, _ kind: String, _ s: String) {
                out.append(SearchHit(doc: it.id, name: it.name, type: it.type.rawValue, page: page, y: y, kind: kind, snippet: snip(s, n), where: w))
            }
            let pid = Dictionary(nb.pages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            for (k, p) in OCR.load(u) { for l in p.lines where l.text.lowercased().contains(n) { add(pid[k], l.box[1], "Handwriting", l.text) } }
            if let d = try? Data(contentsOf: u.appendingPathComponent("text.json")), let texts = try? JSONDecoder().decode([String].self, from: d) {
                for (i, t) in texts.enumerated() where t.lowercased().contains(n) { add(nb.pages.firstIndex { $0.pdf == i } ?? i, nil, "PDF text", t) }
            }
            for (i, p) in nb.pages.enumerated() { for o in p.images where o.kind == "text" && (o.text ?? "").lowercased().contains(n) { add(i, o.y, "Typed text", o.text ?? "") } }
            for e in nb.index where e.label.lowercased().contains(n) { add(e.page, e.y, e.kind == "bookmark" ? "Bookmark" : "Index", e.label) }
            for c in nb.comments where c.text.lowercased().contains(n) { add(c.page, c.y, "Comment", c.text) }
            for m in nb.chat where m.role == "assistant" && m.text.lowercased().contains(n) { add(nil, nil, "Claude", m.text) }
            if out.count >= 300 { break }
        }
        return out
    }
    static func snip(_ t: String, _ n: String) -> String {
        let flat = t.replacingOccurrences(of: "\n", with: " ")
        guard let r = flat.lowercased().range(of: n) else { return String(flat.prefix(140)) }
        let lo = flat.index(r.lowerBound, offsetBy: -min(60, flat.distance(from: flat.startIndex, to: r.lowerBound)))
        let hi = flat.index(r.upperBound, offsetBy: min(80, flat.distance(from: r.upperBound, to: flat.endIndex)))
        return (lo > flat.startIndex ? "…" : "") + flat[lo..<hi] + (hi < flat.endIndex ? "…" : "")
    }
}
