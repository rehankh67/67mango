import PDFKit

/// A word of a PDF page's text, in page units (800 wide, top-left origin).
struct TextWord: Equatable {
    var s: String
    var x0: Double, y0: Double, x1: Double, y1: Double
}

/// Word boxes for imported PDF pages, built once per page in the background.
enum PDFText {
    private static var cache: [String: [TextWord]] = [:]
    private static var pending = Set<String>()
    private static var order: [String] = []          // oldest first; only the last 60 pages are kept
    private static let lock = NSLock()
    private static let q = DispatchQueue(label: "pdftext", qos: .utility)

    static func key(_ pkg: URL, _ p: Int) -> String { pkg.path + "#\(p)" }
    static func clear() { lock.lock(); cache.removeAll(); order.removeAll(); doc = nil; lock.unlock() }
    /// The notebook's PDF changed (pages added): read it afresh.
    static func forget(_ pkg: URL) {
        lock.lock()
        let pre = pkg.path + "#"
        for k in cache.keys where k.hasPrefix(pre) { cache[k] = nil }
        order.removeAll { $0.hasPrefix(pre) }
        if doc?.0 == pkg.path { doc = nil }
        lock.unlock()
    }
    /// One open PDF at a time (opening the file again for every page made reading a long PDF slow and heavy).
    private static var doc: (String, PDFDocument)?
    private static func document(_ pkg: URL) -> PDFDocument? {
        lock.lock(); defer { lock.unlock() }
        if let d = doc, d.0 == pkg.path { return d.1 }
        guard let d = PDFDocument(url: pkg.appendingPathComponent("source.pdf")) else { return nil }
        doc = (pkg.path, d); return d
    }

    /// Cached words, or nil while they're being worked out (`ready` is called on the main queue when done).
    static func words(pkg: URL, pdfPage p: Int, ready: (() -> Void)? = nil) -> [TextWord]? {
        let k = key(pkg, p)
        lock.lock(); let hit = cache[k], busy = pending.contains(k); if hit == nil && !busy { pending.insert(k) }; lock.unlock()
        if let hit { return hit }
        if !busy {
            q.async {
                let w = build(pkg, p)
                lock.lock(); cache[k] = w; pending.remove(k); order.append(k)
                while order.count > 60 { cache[order.removeFirst()] = nil }
                lock.unlock()
                if let ready { DispatchQueue.main.async(execute: ready) }
            }
        }
        return nil
    }

    private static func build(_ pkg: URL, _ p: Int) -> [TextWord] {
        guard let doc = document(pkg), p >= 0, p < doc.pageCount, let page = doc.page(at: p) else { return [] }
        let str = (page.string ?? "") as NSString
        guard str.length > 0, str.length < 200_000 else { return [] }
        let T = page.transform(for: .cropBox)
        let box = page.bounds(for: .cropBox)
        let eff = (page.rotation % 180 == 0) ? box.size : CGSize(width: box.height, height: box.width)
        guard eff.width > 0 else { return [] }
        let s = Double(Ink.PW) / Double(eff.width)
        func conv(_ r: CGRect) -> (Double, Double, Double, Double) {
            let q = r.applying(T)
            return (Double(q.minX) * s, Double(eff.height - q.maxY) * s, Double(q.maxX) * s, Double(eff.height - q.minY) * s)
        }
        var out: [TextWord] = []
        var cur = "", b: (Double, Double, Double, Double)?
        func flush() { if let bb = b, !cur.isEmpty, bb.2 > bb.0 { out.append(TextWord(s: cur, x0: bb.0, y0: bb.1, x1: bb.2, y1: bb.3)) }; cur = ""; b = nil }
        for i in 0..<str.length {
            let ch = str.character(at: i)
            if let u = Unicode.Scalar(ch), CharacterSet.whitespacesAndNewlines.contains(u) { flush(); continue }
            let r = page.characterBounds(at: i)
            guard r.width > 0 || r.height > 0, r.minX.isFinite else { continue }
            let c = conv(r)
            if let bb = b {
                // a jump to another line ends the word
                if abs((c.1 + c.3) / 2 - (bb.1 + bb.3) / 2) > max(bb.3 - bb.1, c.3 - c.1) * 0.6 || c.0 < bb.0 - 2 { flush() }
            }
            cur.append(Character(Unicode.Scalar(ch) ?? " "))
            if let bb = b { b = (min(bb.0, c.0), min(bb.1, c.1), max(bb.2, c.2), max(bb.3, c.3)) } else { b = c }
        }
        flush()
        return out
    }

    /// Words grouped into lines (top to bottom, left to right).
    static func lines(_ ws: [TextWord]) -> [(y0: Double, y1: Double, words: [TextWord])] {
        var L: [(cy: Double, y0: Double, y1: Double, words: [TextWord])] = []
        for w in ws.sorted(by: { ($0.y0 + $0.y1) < ($1.y0 + $1.y1) }) {
            let cy = (w.y0 + w.y1) / 2
            if let k = L.firstIndex(where: { abs($0.cy - cy) < (w.y1 - w.y0) * 0.5 }) {
                L[k].words.append(w); L[k].y0 = min(L[k].y0, w.y0); L[k].y1 = max(L[k].y1, w.y1)
            } else { L.append((cy, w.y0, w.y1, [w])) }
        }
        return L.map { ($0.y0, $0.y1, $0.words.sorted { $0.x0 < $1.x0 }) }
    }

    /// A flat highlighter stroke covering the given line segments [x0, x1, y0, y1].
    static func hlStroke(_ segs: [[Double]], base: Stroke) -> Stroke {
        var s = base
        let h = segs.map { $0[3] - $0[2] }.max() ?? 10
        var pts: [Double] = []
        for (k, g) in segs.enumerated() { let cy = (g[2] + g[3]) / 2; pts += [g[0] - 1, cy, k == 0 ? 0.5 : -1, g[1] + 1, cy, 0.5] }
        s.tool = "hl"; s.pts = pts; s.shape = true; s.cap = "flat"; s.w = h + 2
        s.kind = nil; s.geo = nil; s.raw = nil; s.orig = nil; s.dash = nil
        return s
    }

    /// Snaps a freehand highlight onto the words it passes over (prototype textSnap).
    static func snap(_ st: Stroke, _ words: [TextWord]) -> Stroke? {
        guard !words.isEmpty else { return nil }
        let P = st.pts
        var hit: [TextWord] = []
        var j = 0
        while j + 1 < P.count {
            let x = P[j], y = P[j + 1]
            for w in words where x >= w.x0 - 2 && x <= w.x1 + 2 && y >= w.y0 - 3 && y <= w.y1 + 3 && !hit.contains(w) { hit.append(w) }
            j += 3
        }
        guard !hit.isEmpty else { return nil }
        var segs: [[Double]] = []
        for L in lines(hit) {
            var sx0 = 1e9, sx1 = -1e9, k = 0
            while k + 1 < P.count { if P[k + 1] >= L.y0 - 3 && P[k + 1] <= L.y1 + 3 { sx0 = min(sx0, P[k]); sx1 = max(sx1, P[k]) }; k += 3 }
            // whole words on this line between where the highlight starts and ends
            let row = words.filter { abs(($0.y0 + $0.y1) / 2 - (L.y0 + L.y1) / 2) < ($0.y1 - $0.y0) * 0.5 && $0.x1 >= sx0 - 1 && $0.x0 <= sx1 + 1 }
            guard let a = row.map(\.x0).min(), let b = row.map(\.x1).max(), b > a else { continue }
            segs.append([a, b, L.y0, L.y1])
        }
        return segs.isEmpty ? nil : hlStroke(segs, base: st)
    }

    static func text(_ ws: [TextWord]) -> String { lines(ws).map { $0.words.map(\.s).joined(separator: " ") }.joined(separator: "\n") }
}
