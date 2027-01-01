import UIKit
import Vision
#if canImport(MLKitDigitalInkRecognition)
import MLKitCommon
import MLKitDigitalInkRecognition
#endif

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
    #if canImport(MLKitCommon)
    static let modelDownloaded = Notification.Name.mlkitModelDownloadDidSucceed
    #else
    static let modelDownloaded = Notification.Name("sn.noGoogleModel")
    #endif
    #if canImport(MLKitDigitalInkRecognition)
    static func model() -> DigitalInkRecognitionModel? {
        DigitalInkRecognitionModelIdentifier(forLanguageTag: lang).map { DigitalInkRecognitionModel(modelIdentifier: $0) }
    }
    static func googleReady() -> Bool { model().map { ModelManager.modelManager().isModelDownloaded($0) } ?? false }
    /// Starts the download if Google recognition is on and the model isn't there yet.
    @MainActor static func prepare() {
        sync()
        let t = Settings.shared.t
        guard t.localOcr, t.hwEngine == "both", let m = model(), !ModelManager.modelManager().isModelDownloaded(m) else { return }
        _ = ModelManager.modelManager().download(m, conditions: ModelDownloadConditions(allowsCellularAccess: true, allowsBackgroundDownloading: false))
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
    #else
    // simulator test builds leave Google's recognizer out (it has no Apple-silicon simulator build);
    // Apple reads the handwriting on its own there
    static func googleReady() -> Bool { false }
    @MainActor static func prepare() { sync() }
    @MainActor static func removeModel() {}
    #endif

    // MARK: lines of writing on a page
    struct Line { var ids: [Int]; var box: [Double] }
    /// Groups pen and pencil strokes into lines of writing. Letters set the line (by their middles, so ascenders and
    /// descenders don't split it); dots, crosses and dashes then join the nearest line instead of becoming lines
    /// of their own; a big sideways gap starts a new line (two columns side by side).
    static func lines(_ p: Page) -> [Line] { lines(p.strokes.enumerated().compactMap { i, s in
        (s.tool == "pen" || s.tool == "pencil") && s.kind == nil && s.shape != true && !s.pts.isEmpty ? (i, Geo.ptsBox(s.pts)) : nil
    }) }
    static func lines(_ all: [(Int, [Double])]) -> [Line] {
        let items = all.filter { $0.1[3] - $0.1[1] <= 140 && $0.1[2] - $0.1[0] <= 500 }   // big drawings aren't writing
        guard !items.isEmpty else { return [] }
        func med(_ a: [Double]) -> Double { let s = a.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
        let hs = items.map { $0.1[3] - $0.1[1] }.filter { $0 >= 4 }
        let H = hs.isEmpty ? 20 : med(hs)
        struct Band { var ids: [(Int, [Double])]; var y0: Double; var y1: Double; var c: Double; var h: Double; var cs: [Double] }
        var bands: [Band] = []
        let big = items.filter { $0.1[3] - $0.1[1] >= 0.5 * H }.sorted { ($0.1[1] + $0.1[3]) < ($1.1[1] + $1.1[3]) }
        let small = items.filter { $0.1[3] - $0.1[1] < 0.5 * H }
        for (i, b) in big {
            let c = (b[1] + b[3]) / 2, h = b[3] - b[1]
            var best = -1
            var bestD = Double.infinity
            for (k, B) in bands.enumerated() {
                // a slanted line drifts: use the middle of this line's strokes close by on the left/right
                let near = B.ids.filter { $0.1[0] <= b[2] + 4 * H && $0.1[2] >= b[0] - 4 * H }.map { ($0.1[1] + $0.1[3]) / 2 }
                let lc = near.isEmpty ? B.c : med(near)
                let ny0 = B.ids.filter { $0.1[0] <= b[2] + 4 * H && $0.1[2] >= b[0] - 4 * H }.map { $0.1[1] }.min() ?? B.y0
                let ny1 = B.ids.filter { $0.1[0] <= b[2] + 4 * H && $0.1[2] >= b[0] - 4 * H }.map { $0.1[3] }.max() ?? B.y1
                let ov = min(b[3], ny1) - max(b[1], ny0)
                let d = abs(c - lc)
                if ov >= 0.35 * min(h, B.h) && d <= 0.8 * max(H, min(h, B.h)) && d < bestD { best = k; bestD = d }
            }
            if best < 0 { bands.append(Band(ids: [(i, b)], y0: b[1], y1: b[3], c: c, h: h, cs: [c])) }
            else {
                bands[best].ids.append((i, b)); bands[best].cs.append(c); bands[best].c = med(bands[best].cs)
                bands[best].y0 = min(bands[best].y0, b[1]); bands[best].y1 = max(bands[best].y1, b[3])
                bands[best].h = med(bands[best].ids.map { $0.1[3] - $0.1[1] })
            }
        }
        for (i, b) in small {
            let c = (b[1] + b[3]) / 2
            let near = bands.indices.filter { bands[$0].y0 - 0.6 * H <= c && c <= bands[$0].y1 + 0.6 * H }
            if let k = near.min(by: { abs(bands[$0].c - c) < abs(bands[$1].c - c) }) { bands[k].ids.append((i, b)) }
            else { bands.append(Band(ids: [(i, b)], y0: b[1], y1: b[3], c: c, h: max(1, b[3] - b[1]), cs: [c])) }
        }
        var out: [Line] = []
        for B in bands {
            let mem = B.ids.sorted { $0.1[0] < $1.1[0] }
            var cur = [mem[0]], x1 = mem[0].1[2]
            func flush() {
                let bb = [cur.map { $0.1[0] }.min()!, cur.map { $0.1[1] }.min()!, cur.map { $0.1[2] }.max()!, cur.map { $0.1[3] }.max()!]
                out.append(Line(ids: cur.map(\.0).sorted(), box: bb))     // in the order you wrote them
            }
            for t in mem.dropFirst() {
                if t.1[0] - x1 > 6 * H { flush(); cur = [t] } else { cur.append(t) }
                x1 = max(x1, t.1[2])
            }
            flush()
        }
        return out.sorted { abs($0.box[1] - $1.box[1]) > 0.5 * H ? $0.box[1] < $1.box[1] : $0.box[0] < $1.box[0] }
    }

    // MARK: Google: the strokes
    static func google(_ p: Page, _ L: Line, before: String) async -> [String] {
        #if canImport(MLKitDigitalInkRecognition)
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
        #else
        return []
        #endif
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
    // Lines already read, by their exact ink. Writing one new line used to re-read every line on the
    // page (a page picture plus two recognisers per line, 60+ passes on a full page) at every pause;
    // now only lines whose ink changed are read again.
    private static var done: [Int: OCRLine] = [:]
    private static let doneLock = NSLock()
    static func lineKey(_ p: Page, _ L: Line) -> Int {
        var h = Hasher()
        h.combine(lang); h.combine(engine)
        for i in L.ids { h.combine(p.strokes[i].id); h.combine(p.strokes[i].pts.count) }
        h.combine(Int(L.box[0])); h.combine(Int(L.box[1]))
        return h.finalize()
    }

    static func read(_ p: Page, nb: Notebook, pkg: URL) async -> [OCRLine] {
        let both = engine == "both"
        let ls = lines(p)
        let keys = ls.map { lineKey(p, $0) }
        doneLock.lock(); let known = keys.map { done[$0] }; doneLock.unlock()
        // the whole-page picture is only needed for new lines, or writing inside pictures
        let allKnown = !known.contains { $0 == nil }
        var page = allKnown && p.images.isEmpty ? [] : applePage(p, nb: nb, pkg: pkg)
        var used = Set<Int>()
        var out: [OCRLine] = []
        var before = ""
        for (n, L) in ls.enumerated() {
            if let k = known[n] {
                // unchanged line: keep its reading, and keep Apple's page lines on it from counting as extras
                for (j, o) in page.enumerated() {
                    let ov = min(o.box[3], L.box[3]) - max(o.box[1], L.box[1])
                    if ov > 0.4 * min(o.box[3] - o.box[1], L.box[3] - L.box[1]) && min(o.box[2], L.box[2]) > max(o.box[0], L.box[0]) { used.insert(j) }
                }
                out.append(k); before += " " + k.text
                continue
            }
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
            let line = OCRLine(text: text, box: L.box, alts: alts, src: g.isEmpty ? "apple" : "google+apple")
            out.append(line)
            before += " " + text
            doneLock.lock(); if done.count > 4000 { done.removeAll() }; done[keys[n]] = line; doneLock.unlock()
        }
        // anything Apple read that isn't on a line of strokes (writing inside pictures, odd layouts)
        page = page.enumerated().filter { !used.contains($0.offset) }.map(\.element)
        // lines, arrows and underlines come back as "—", "___" or "->"; drawings as "lllllll" or "2111777777": not words
        return out.filter { !noise($0.text) } + page.filter { !noise($0.text) && $0.text.count >= 4 }
    }
    static func noise(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.contains(where: { $0.isLetter || $0.isNumber }) else { return true }
        if s.range(of: #"(.)\1{3,}"#, options: .regularExpression) != nil { return true }       // the same character 4+ times
        let alnum = s.filter { $0.isLetter || $0.isNumber }.count
        if Double(alnum) / Double(max(1, s.count)) < 0.4 { return true }
        return false
    }
}

/// Words for matching: lowercased letters and digits.
enum Words {
    static func split(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    static func close(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let allowed = a.count >= 5 ? 1 : 0
        guard allowed > 0, abs(a.count - b.count) <= allowed else { return false }
        return distance(a, b) <= allowed
    }
    /// Letters to change, add or drop to turn one word into the other.
    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }; if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return prev[y.count]
    }
    /// Every query word appears (allowing one slip in longer words) somewhere in the candidates.
    static func matches(_ q: [String], in cands: Set<String>) -> Bool {
        q.allSatisfy { w in cands.contains(w) || cands.contains { $0.hasPrefix(w) && w.count >= 3 } || cands.contains { close(w, $0) } }
    }
}
