import UIKit
import Vision
import CryptoKit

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

struct OCRLine: Codable {
    var text: String
    var box: [Double]
    var alts: [String]? = nil        // every other guess from every engine (search matches these too)
    var src: String? = nil
    /// All the words this line might say.
    var words: Set<String> { Set(([text] + (alts ?? [])).flatMap(Words.split)) }
}
struct PageOCR: Codable { var sig: String; var lines: [OCRLine]; var v: Int? = nil; var cloud: Bool? = nil }

/// Free on-device handwriting index (Apple Vision). Re-reads only pages whose ink changed.
enum OCR {
    static func sig(_ p: Page) -> String { let s = p.strokes.filter { $0.ai == nil }; return "\(s.count):\(s.reduce(0) { $0 + $1.pts.count }):\(p.images.filter { $0.ai == nil }.count)" }
    /// The page as you wrote it (Claude's floating marks aren't read into your index until you keep them).
    static func own(_ p: Page) -> Page { var q = p; q.strokes.removeAll { $0.ai != nil }; q.images.removeAll { $0.ai != nil }; return q }
    static func load(_ u: URL) -> [String: PageOCR] {
        (try? Data(contentsOf: u.appendingPathComponent("ocr.json"))).flatMap { try? JSONDecoder().decode([String: PageOCR].self, from: $0) } ?? [:]
    }
    static func unread(_ u: URL, _ nb: Notebook) -> Int {
        let idx = load(u)
        return nb.pages.filter { stale($0, idx) }.count
    }
    static let version = 6      // bump to re-read every page (6: per-page contents)
    static func stale(_ p: Page, _ idx: [String: PageOCR]) -> Bool { p.strokes.contains { $0.ai == nil } && (idx[p.id]?.sig != sig(p) || idx[p.id]?.v != version) }
    /// `final`: you're done with the notebook (closed it) — the only time the AI service is asked to
    /// double-check the reading. While writing, only the free on-device reader runs.
    static func index(_ u: URL, final: Bool = false) async { await IndexQueue.shared.run(u, final: final) }
    /// Reads every changed page of one notebook (called through IndexQueue, so only one runs at a time).
    static func indexNow(_ u: URL, final: Bool = false) async {
        guard await Settings.shared.t.localOcr, !Vault.isSealed(u) else { return }     // a locked notebook isn't read for search
        let nb = NotebookFile.load(u)
        var idx = load(u)
        var changed = false
        let cloud = await MainActor.run(body: { final && Settings.shared.t.cloudRead && AI.ready && !Power.low && !Power.aiOff })
        for p0 in nb.pages {
            let p = own(p0)
            if stale(p0, idx) {
                var lines = await Fixer.fix(await HW.read(p, nb: nb, pkg: u))
                if cloud { lines = await CloudRead.check(p, nb: nb, pkg: u, lines) }
                idx[p.id] = PageOCR(sig: sig(p), lines: lines, v: version, cloud: cloud)
                changed = true
            } else if cloud, let o = idx[p.id], o.cloud != true, !o.lines.isEmpty {
                // read on the iPad while you wrote; the AI double-checks it now that you're done
                idx[p.id] = PageOCR(sig: o.sig, lines: await CloudRead.check(p, nb: nb, pkg: u, o.lines), v: o.v, cloud: true)
                changed = true
            }
        }
        let ids = Set(nb.pages.map(\.id))
        let kept = idx.filter { ids.contains($0.key) }
        if kept.count != idx.count { changed = true }
        guard changed else { return }
        if !Vault.isSealed(u), let d = try? JSONEncoder().encode(kept) { try? d.write(to: u.appendingPathComponent("ocr.json"), options: .atomic) }     // a locked notebook keeps no plain-text index
        await MainActor.run { NotificationCenter.default.post(name: .snIndexed, object: u) }
    }
    /// Forgets every handwriting index and reads all notebooks again, in the background.
    @MainActor static func rebuildAll() {
        let urls = Library.shared.items.values.filter { $0.type == .notebook || $0.type == .pdf }.map(\.url)
        Task.detached(priority: .utility) {
            for u in urls {
                try? FileManager.default.removeItem(at: u.appendingPathComponent("ocr.json"))
                try? FileManager.default.removeItem(at: u.appendingPathComponent("ai.json"))
                await OCR.index(u, final: true)
            }
        }
    }
    /// While the iPad is charging: catch up every notebook with pages not read yet.
    @MainActor static func catchUp() {
        guard Settings.shared.t.localOcr else { return }
        let urls = Library.shared.items.values.filter { $0.type == .notebook || $0.type == .pdf }.map(\.url)
        Task.detached(priority: .background) {
            for u in urls {
                let st = await MainActor.run { UIDevice.current.batteryState }
                guard st == .charging || st == .full else { return }
                // read since it last changed: nothing to do (it used to open every notebook to find that out)
                if let o = u.appendingPathComponent("ocr.json").changedAt, let m = u.appendingPathComponent(NotebookFile.mainName).changedAt, o > m { continue }
                let nb = NotebookFile.load(u), idx = OCR.load(u)
                if nb.pages.contains(where: { OCR.stale($0, idx) }) { await OCR.index(u, final: true) }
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

/// One notebook read at a time, in the background.
actor IndexQueue {
    static let shared = IndexQueue()
    private var busy = false
    private var waiting: [URL] = []
    private var finals: Set<URL> = []
    private var thought: [URL: Date] = [:]
    func run(_ u: URL, final: Bool = false) async {
        if final { finals.insert(u) }
        if busy { if !waiting.contains(u) { waiting.append(u) }; return }
        busy = true
        await one(u)
        while !waiting.isEmpty { await one(waiting.removeFirst()) }
        busy = false
    }
    /// Titles, summaries and tags (which may call the AI service) at most every few minutes while you
    /// write, and once when you close the notebook; never in Low Power Mode.
    private func one(_ u: URL) async {
        let f = finals.remove(u) != nil
        await OCR.indexNow(u, final: f)
        // smart features: never with AI off or in Low Power Mode; in Lighter mode only once you close the notebook
        if Power.aiOff || Power.low || (Power.lite && !f) { return }
        if f || Date().timeIntervalSince(thought[u] ?? .distantPast) > 300 { thought[u] = Date(); await Brain.run(u) }
    }
}

extension Notification.Name { static let snIndexed = Notification.Name("snIndexed") }

/// What search needs from a notebook besides its handwriting: typed text, bookmarks, comments, AI answers. Worked out
/// when the notebook is saved and kept in a small file of its own, so searching doesn't read every notebook's ink
/// (a library of a few dozen notebooks took seconds for every pause in your typing). Never written for a locked one.
struct SearchText: Codable {
    struct Bit: Codable { var page: Int; var y: Double?; var text: String; var kind: String }
    var at: Double                       // the notebook file's date it was made from
    var pages: [String]                  // page ids, in order
    var pdf: [Int: Int]                  // PDF page → page
    var bits: [Bit]
    var chat: [String]

    init(_ nb: Notebook, at: Double) {
        self.at = at
        pages = nb.pages.map(\.id)
        pdf = [:]; bits = []
        for (i, p) in nb.pages.enumerated() {
            if let k = p.pdf, pdf[k] == nil { pdf[k] = i }
            for o in p.images where o.kind == "text" { if let t = o.text, !t.isEmpty { bits.append(Bit(page: i, y: o.y, text: t, kind: "Typed text")) } }
        }
        bits += nb.index.map { Bit(page: $0.page, y: $0.y, text: $0.label, kind: $0.kind == "bookmark" ? "Bookmark" : "Index") }
        bits += nb.comments.filter { !$0.text.isEmpty }.map { Bit(page: $0.page, y: $0.y, text: $0.text, kind: "Comment") }
        chat = nb.chat.filter { $0.role == "assistant" }.map(\.text)
        bits += (nb.audio ?? []).compactMap { a in a.text.map { Bit(page: 0, y: nil, text: $0, kind: "Recording") } }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var mem: [String: SearchText] = [:]
    nonisolated(unsafe) private static var ink: [String: (at: Double, lines: [Ink])] = [:]
    struct Ink { let page: String; let y: Double; let text: String; let low: String; let words: Set<String> }
    private static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("search", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static func file(_ u: URL) -> URL {
        let h = SHA256.hash(data: Data(LastPage.id(u).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(h + ".json")
    }
    private static func stamp(_ f: URL) -> Double {
        f.changedAt?.timeIntervalSinceReferenceDate ?? 0
    }
    /// After a save (in the background).
    static func saved(_ nb: Notebook, at u: URL) {
        guard !Vault.isSealed(u) else { return }
        put(SearchText(nb, at: stamp(u.appendingPathComponent(NotebookFile.mainName))), u)
    }
    private static func put(_ t: SearchText, _ u: URL) {
        lock.lock(); mem[u.standardizedFileURL.path] = t; lock.unlock()
        if let d = try? JSONEncoder().encode(t) { try? d.write(to: file(u), options: .atomic) }
    }
    static func forget(_ u: URL) {
        lock.lock(); mem[u.standardizedFileURL.path] = nil; ink[u.standardizedFileURL.path] = nil; lock.unlock()
        try? FileManager.default.removeItem(at: file(u))
    }
    static func purge() { lock.lock(); mem = [:]; ink = [:]; lock.unlock() }
    static func get(_ u: URL) -> SearchText {
        let now = stamp(u.appendingPathComponent(NotebookFile.mainName)), sealed = Vault.isSealed(u)
        if !sealed {
            lock.lock(); let m = mem[u.standardizedFileURL.path]; lock.unlock()
            if let m, m.at == now { return m }
            if let d = try? Data(contentsOf: file(u)), let t = try? JSONDecoder().decode(SearchText.self, from: d), t.at == now {
                lock.lock(); mem[u.standardizedFileURL.path] = t; lock.unlock()
                return t
            }
        }
        let t = autoreleasepool { SearchText(NotebookFile.load(u), at: now) }
        if !sealed { put(t, u) }
        return t
    }
    /// The handwriting read on each page, with every word it might be (worked out once, not for every search).
    static func lines(_ u: URL) -> [Ink] {
        let now = stamp(u.appendingPathComponent("ocr.json")), k = u.standardizedFileURL.path
        guard now > 0 else { return [] }
        lock.lock(); let m = ink[k]; lock.unlock()
        if let m, m.at == now { return m.lines }
        let l = OCR.load(u).flatMap { id, p in p.lines.map { Ink(page: id, y: $0.box.count > 1 ? $0.box[1] : 0, text: $0.text, low: $0.text.lowercased(), words: $0.words) } }
        lock.lock(); ink[k] = (now, l); lock.unlock()
        return l
    }
}

enum Search {
    /// Off the main thread; stops as soon as a newer search replaces it.
    nonisolated static func find(_ q: String, docs: [Item]) async -> [SearchHit] { run(q, docs: docs) }
    static func run(_ q: String, docs: [Item]) -> [SearchHit] {
        let n = q.lowercased(), qw = Words.split(n)
        var out: [SearchHit] = []
        for it in docs {
            if Task.isCancelled { return [] }
            let u = it.url, t = SearchText.get(u)
            let wh = it.id.split(separator: "/").dropLast().joined(separator: " › ")
            let w = wh.isEmpty ? "Library" : wh
            func add(_ page: Int?, _ y: Double?, _ kind: String, _ s: String) {
                out.append(SearchHit(doc: it.id, name: it.name, type: it.type.rawValue, page: page, y: y, kind: kind, snippet: snip(s, n), where: w))
            }
            let pid = Dictionary(t.pages.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            for l in SearchText.lines(u) where l.low.contains(n) || (!qw.isEmpty && Words.matches(qw, in: l.words)) { add(pid[l.page], l.y, "Handwriting", l.text) }
            if let d = Vault.read(u.appendingPathComponent("text.json"), in: u), let texts = try? JSONDecoder().decode([String].self, from: d) {
                // (a PDF page taken out of the notebook keeps its text in the file: it isn't a result)
                for (i, x) in texts.enumerated() where x.lowercased().contains(n) { if let p = t.pdf[i] ?? (t.pdf.isEmpty && i < t.pages.count ? i : nil) { add(p, nil, "PDF text", x) } }
            }
            for b in t.bits where b.kind == "Typed text" && b.text.lowercased().contains(n) { add(b.page, b.y, b.kind, b.text) }
            if let a = Brain.load(u) {
                let hay = ([a.title, a.summary] + a.tags).joined(separator: " ")
                if hay.lowercased().contains(n) || (!qw.isEmpty && Words.matches(qw, in: Set(Words.split(hay)))) { add(nil, nil, "Summary", a.summary.isEmpty ? a.title : a.summary) }
                for (k, pg) in a.pages {
                    let h = pg.title + " " + (pg.drawing ?? "")
                    if h.lowercased().contains(n) || (!qw.isEmpty && Words.matches(qw, in: Set(Words.split(h)))) { add(pid[k], nil, pg.drawing == nil ? "Page title" : "Drawing", pg.drawing ?? pg.title) }
                }
            }
            for b in t.bits where b.kind != "Typed text" && b.text.lowercased().contains(n) { add(b.page, b.y, b.kind, b.text) }
            for m in t.chat where m.lowercased().contains(n) { add(nil, nil, "AI", m) }
            if out.count >= 300 { break }
        }
        // one result per page: several matching lines, its title and its drawing note all point at the same place
        var seen = Set<String>()
        return out.filter { h in
            let g = ["Handwriting", "Page title", "Drawing"].contains(h.kind) ? "page" : h.kind
            return seen.insert("\(h.doc)|\(h.page ?? -1)|\(g)").inserted
        }
    }
    static func snip(_ t: String, _ n: String) -> String {
        let flat = t.replacingOccurrences(of: "\n", with: " ")
        // (searched in the text itself: some letters change length in lower case, and a place found there could be past the end here)
        guard let r = flat.range(of: n, options: .caseInsensitive) else { return String(flat.prefix(140)) }
        let lo = flat.index(r.lowerBound, offsetBy: -min(60, flat.distance(from: flat.startIndex, to: r.lowerBound)))
        let hi = flat.index(r.upperBound, offsetBy: min(80, flat.distance(from: r.upperBound, to: flat.endIndex)))
        return (lo > flat.startIndex ? "…" : "") + flat[lo..<hi] + (hi < flat.endIndex ? "…" : "")
    }
}
