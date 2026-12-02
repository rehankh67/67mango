import UIKit
import Vision
import MLKitCommon
import MLKitDigitalInkRecognition

/// Handwriting recognition. Tested on a real page of your writing (Tools/hwr-eval):
/// Google ML Kit reads the strokes themselves (best text), Apple Vision reads the page twice — the whole page,
/// and each line redrawn on its own with a thin pen — and every guess is kept for search.
/// Together they found every word on the test page.
enum HW {
    // MARK: Google model (downloaded once, ~20 MB)
    // copies of the settings for background threads (Settings lives on the main thread)
    static var lang = "en-US"
    static var engine = "both"
    @MainActor static func sync() { lang = Settings.shared.t.hwLang; engine = Settings.shared.t.hwEngine }
    static func model() -> DigitalInkRecognitionModel? {
        DigitalInkRecognitionModelIdentifier(forLanguageTag: lang).map { DigitalInkRecognitionModel(modelIdentifier: $0) }
    }
    static func googleReady() -> Bool { model().map { ModelManager.modelManager().isModelDownloaded($0) } ?? false }
    /// Starts the download if Google recognition is on and the model isn't there yet.
    @MainActor static func prepare() {
        sync()
        let t = Settings.shared.t
        guard t.localOcr, t.hwEngine == "both", let m = model(), !ModelManager.modelManager().isModelDownloaded(m) else { return }
        _ = ModelManager.modelManager().download(m, conditions: ModelDownloadConditions(allowsCellularAccess: true, allowsBackgroundDownloading: true))
    }
    @MainActor static func removeModel() {
        guard let m = model() else { return }
        ModelManager.modelManager().deleteDownloadedModel(m) { _ in }
    }
    private static var recognizers: [String: DigitalInkRecognizer] = [:]
    private static let lock = NSLock()
    static func recognizer() -> DigitalInkRecognizer? {
        guard let m = model(), ModelManager.modelManager().isModelDownloaded(m) else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let r = recognizers[lang] { return r }
        let r = DigitalInkRecognizer.digitalInkRecognizer(options: DigitalInkRecognizerOptions(model: m))
        recognizers[lang] = r
        return r
    }

    // MARK: lines of writing on a page
    struct Line { var ids: [Int]; var box: [Double] }
    /// Groups the pen and pencil strokes into lines of writing (shapes, highlighter and big drawings are left out).
    static func lines(_ p: Page) -> [Line] {
        var items: [(Int, [Double])] = []
        for (i, s) in p.strokes.enumerated() where (s.tool == "pen" || s.tool == "pencil") && s.kind == nil && s.shape != true && !s.pts.isEmpty {
            let b = Geo.ptsBox(s.pts)
            if b[3] - b[1] > 140 || b[2] - b[0] > 500 { continue }       // big drawings aren't writing
            items.append((i, b))
        }
        items.sort { ($0.1[1] + $0.1[3]) < ($1.1[1] + $1.1[3]) }
        var out: [Line] = []
        for (i, b) in items {
            let h = max(6, b[3] - b[1])
            var best = -1, bestOv = 0.0
            for (k, L) in out.enumerated() {
                let lh = max(6, L.box[3] - L.box[1])
                let ov = min(b[3], L.box[3]) - max(b[1], L.box[1])
                let gap = max(L.box[0] - b[2], b[0] - L.box[2], 0)
                if ov >= 0.45 * min(h, lh) && gap <= 3 * max(lh, 22) && ov > bestOv { best = k; bestOv = ov }
            }
            if best >= 0 {
                out[best].ids.append(i)
                let L = out[best].box
                out[best].box = [min(L[0], b[0]), min(L[1], b[1]), max(L[2], b[2]), max(L[3], b[3])]
            } else { out.append(Line(ids: [i], box: b)) }
        }
        for k in out.indices { out[k].ids.sort() }            // the order you wrote them
        return out.sorted { abs($0.box[1] - $1.box[1]) > 12 ? $0.box[1] < $1.box[1] : $0.box[0] < $1.box[0] }
    }

    // MARK: Google: the strokes
    static func google(_ p: Page, _ L: Line, before: String) async -> [String] {
        guard let r = recognizer() else { return [] }
        let et = Energy.begin(); defer { Energy.end("Handwriting: Google", et) }
        var t = 0
        let ink = MLKitDigitalInkRecognition.Ink(strokes: L.ids.map { i in
            t += 150
            let P = p.strokes[i].pts
            var pts: [StrokePoint] = []
            var j = 0
            while j + 1 < P.count { t += 8; pts.append(StrokePoint(x: Float(P[j]), y: Float(P[j + 1]), t: t)); j += 3 }
            return MLKitDigitalInkRecognition.Stroke(points: pts)
        })
        let ctx = DigitalInkRecognitionContext(preContext: String(before.suffix(20)),
                                               writingArea: WritingArea(width: Float(max(1, L.box[2] - L.box[0])), height: Float(max(1, L.box[3] - L.box[1]))))
        return await withCheckedContinuation { c in
            r.recognize(ink: ink, context: ctx) { res, _ in c.resume(returning: res?.candidates.prefix(5).map(\.text) ?? []) }
        }
    }

    // MARK: Apple: one line redrawn on its own, thin pen
    static func appleLine(_ p: Page, _ L: Line) -> [String] {
        let et = Energy.begin(); defer { Energy.end("Handwriting: Apple", et) }
        let k: CGFloat = 2, pad = 12.0
        let x0 = L.box[0] - pad, y0 = L.box[1] - pad
        let w = Int((L.box[2] - L.box[0] + pad * 2) * k), h = Int((L.box[3] - L.box[1] + pad * 2) * k)
        guard w > 8, h > 8, w < 8000, h < 4000,
              let cx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        cx.setFillColor(gray: 1, alpha: 1); cx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        cx.translateBy(x: 0, y: CGFloat(h)); cx.scaleBy(x: k, y: -k); cx.translateBy(x: -x0, y: -y0)
        cx.setStrokeColor(gray: 0, alpha: 1); cx.setFillColor(gray: 0, alpha: 1)
        cx.setLineWidth(1.2); cx.setLineCap(.round); cx.setLineJoin(.round)
        for i in L.ids {
            let P = p.strokes[i].pts
            if P.count < 6 { if P.count >= 2 { cx.fillEllipse(in: CGRect(x: P[0] - 0.9, y: P[1] - 0.9, width: 1.8, height: 1.8)) }; continue }
            cx.move(to: CGPoint(x: P[0], y: P[1]))
            var j = 3
            while j + 1 < P.count { cx.addLine(to: CGPoint(x: P[j], y: P[j + 1])); j += 3 }
            cx.strokePath()
        }
        guard let img = cx.makeImage() else { return [] }
        let obs = vision(img)
        guard !obs.isEmpty else { return [] }
        let tops = obs.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
        var c: [String] = [tops.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")]
        for o in tops { c += o.topCandidates(10).map(\.string) }
        return c
    }

    // MARK: Apple: the whole page
    static func vision(_ img: CGImage) -> [VNRecognizedTextObservation] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.recognitionLanguages = [lang]
        try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
        return req.results ?? []
    }
    static func applePage(_ p: Page, nb: Notebook, pkg: URL) -> [OCRLine] {
        let et = Energy.begin(); defer { Energy.end("Handwriting: Apple", et) }
        let img = PageRenderer.image(page: p, nb: nb, pkg: pkg, width: 1600, background: false)
        guard let cg = img.cgImage else { return [] }
        let W = Double(cg.width), H = Double(cg.height), s = 1600 / Double(Ink.PW)
        return vision(cg).compactMap { o in
            guard let t = o.topCandidates(1).first?.string, !t.isEmpty else { return nil }
            let b = o.boundingBox
            return OCRLine(text: t, box: [b.minX * W / s, (1 - b.maxY) * H / s, b.maxX * W / s, (1 - b.minY) * H / s],
                           alts: o.topCandidates(10).map(\.string), src: "apple")
        }
    }

    // MARK: one page, all engines
    static func read(_ p: Page, nb: Notebook, pkg: URL) async -> [OCRLine] {
        let both = engine == "both"
        var page = applePage(p, nb: nb, pkg: pkg)
        var used = Set<Int>()
        var out: [OCRLine] = []
        var before = ""
        for L in lines(p) {
            let g = both ? await google(p, L, before: before) : []
            let a = appleLine(p, L)
            // Apple's whole-page lines that sit on this line of writing
            var pg: [String] = []
            for (k, o) in page.enumerated() {
                let ov = min(o.box[3], L.box[3]) - max(o.box[1], L.box[1])
                let hx = min(o.box[2], L.box[2]) - max(o.box[0], L.box[0])
                if ov > 0.4 * min(o.box[3] - o.box[1], L.box[3] - L.box[1]) && hx > 0 { pg.append(o.text); pg += o.alts ?? []; used.insert(k) }
            }
            func real(_ c: [String]) -> String? { c.first { $0.contains { $0.isLetter || $0.isNumber } } }
            let text = real(g) ?? real(a) ?? real(pg) ?? ""
            guard !text.isEmpty else { continue }
            var seen = Set<String>(), alts: [String] = []
            for c in g + a + pg where !c.isEmpty && seen.insert(c.lowercased()).inserted { alts.append(c) }
            out.append(OCRLine(text: text, box: L.box, alts: alts, src: g.isEmpty ? "apple" : "google+apple"))
            before += " " + text
        }
        // anything Apple read that isn't on a line of strokes (writing inside pictures, odd layouts)
        page = page.enumerated().filter { !used.contains($0.offset) }.map(\.element)
        // lines, arrows and underlines come back as "—", "___" or "->": not words
        return (out + page).filter { $0.text.contains { $0.isLetter || $0.isNumber } }
    }
}

/// Words for matching: lowercased letters and digits.
enum Words {
    static func split(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    static func close(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let allowed = a.count >= 5 ? 1 : 0
        guard allowed > 0, abs(a.count - b.count) <= allowed else { return false }
        let x = Array(a), y = Array(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return prev[y.count] <= allowed
    }
    /// Every query word appears (allowing one slip in longer words) somewhere in the candidates.
    static func matches(_ q: [String], in cands: Set<String>) -> Bool {
        q.allSatisfy { w in cands.contains(w) || cands.contains { $0.hasPrefix(w) && w.count >= 3 } || cands.contains { close(w, $0) } }
    }
}
