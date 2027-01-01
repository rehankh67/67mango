import Foundation

/// What you usually write with, worked out from your notes: the pens, highlighters and markers you use most (up to four of
/// each), your usual paper and page size. Looked for after an import, and on request in Settings → Library. Everything stays
/// on the iPad, and nothing changes until you pick what to keep.
struct Habits: Codable, Equatable {
    /// One way of writing: how many strokes it has and how long they are together.
    struct Mark: Codable, Equatable {
        var color: String, w: Double, style: String, op: Double? = nil      // style: solid | dash | dot, or a tip: round | flat
        var n = 1, len = 0.0
    }
    var pen: [Mark] = [], hl: [Mark] = [], mk: [Mark] = []
    var papers: [String: Int] = [:], sizes: [String: Int] = [:]
    static let most = 4

    var isEmpty: Bool { pen.isEmpty && hl.isEmpty && mk.isEmpty }

    // MARK: counting
    /// Adds a notebook's pages. Marks almost the same (a colour a shade off, a width a hair off) count as one.
    mutating func add(_ nb: Notebook) {
        guard !nb.isBoard else { return }
        var seen: [String: [String: Mark]] = ["pen": [:], "hl": [:], "marker": [:]]
        for p in nb.pages {
            let u = max(1, p.bs ?? 1)
            if p.pdf == nil { let q = p.paper ?? nb.paper; if !q.hasPrefix("cover:"), !q.hasPrefix("bg:") { papers[q, default: 0] += 1 } }
            if let s = Self.size(p) { sizes[s, default: 0] += 1 }
            for s in p.strokes where seen[s.tool] != nil && s.kind == nil && s.ai == nil && s.cm == nil && s.grp?.hasPrefix("ad-") != true && s.pts.count >= 6 {
                let pen = s.tool == "pen", w = s.w * u
                guard w.isFinite, w > 0.2, w < 80, let c = Self.hex(s.color) else { continue }
                let b = Geo.ptsBox(s.pts), len = min(4000, max(1, (b[2] - b[0] + b[3] - b[1]) * u))
                let st = pen ? (s.dash == "dash" || s.dash == "dot" ? s.dash! : "solid") : (s.cap == "flat" ? "flat" : "round")
                let wr = pen ? (w * 5).rounded() / 5 : w.rounded(), op = pen ? s.op.flatMap { $0 < 0.95 ? ($0 * 10).rounded() / 10 : nil } : nil
                let k = "\(c)|\(wr)|\(st)|\(op ?? 1)"
                seen[s.tool]![k, default: Mark(color: c, w: wr, style: st, op: op, n: 0, len: 0)].n += 1
                seen[s.tool]![k]!.len += len
            }
        }
        pen = Self.join(pen + Array(seen["pen"]!.values)); hl = Self.join(hl + Array(seen["hl"]!.values)); mk = Self.join(mk + Array(seen["marker"]!.values))
    }
    mutating func add(_ h: Habits) {
        pen = Self.join(pen + h.pen); hl = Self.join(hl + h.hl); mk = Self.join(mk + h.mk)
        papers.merge(h.papers) { $0 + $1 }; sizes.merge(h.sizes) { $0 + $1 }
    }
    private static func hex(_ c: String) -> String? {
        guard c.hasPrefix("#"), c.count >= 7, c.dropFirst().prefix(6).allSatisfy(\.isHexDigit) else { return nil }
        return String(c.prefix(7)).lowercased()
    }
    private static func size(_ p: Page) -> String? {
        PaperSize.all.first { $0.booklet == p.booklet && abs($0.h - p.height) < $0.h * 0.015 }?.id
    }
    /// The biggest first, each taking in what's nearly the same.
    static func join(_ l: [Mark]) -> [Mark] {
        var out: [Mark] = []
        for m in l.sorted(by: { ($0.len, $0.n, $1.color) > ($1.len, $1.n, $0.color) }) {
            if let k = out.firstIndex(where: { near($0, m) }) { out[k].n += m.n; out[k].len += m.len } else { out.append(m) }
        }
        return Array(out.sorted { $0.len > $1.len }.prefix(60))
    }
    static func near(_ a: Mark, _ b: Mark) -> Bool {
        guard a.style == b.style, abs((a.op ?? 1) - (b.op ?? 1)) < 0.16 else { return false }
        let r = max(a.w, b.w) / min(a.w, b.w)
        guard r < 1.28 || abs(a.w - b.w) < 0.35 else { return false }
        let x = Hex.rgb(a.color), y = Hex.rgb(b.color)
        return abs(x.0 - y.0) + abs(x.1 - y.1) + abs(x.2 - y.2) < 60
    }

    // MARK: what stands out
    /// The ones used enough to call them yours: plenty of strokes, and a fair share of all of them.
    private static func top(_ l: [Mark], all: Int, each: Int) -> [Mark] {
        let n = l.reduce(0) { $0 + $1.n }, len = l.reduce(0) { $0 + $1.len }
        guard n >= all, len > 0 else { return [] }
        return Array(l.filter { $0.n >= each && $0.len / len >= 0.04 }.prefix(most))
    }
    var pens: [PenCfg] { Self.top(pen, all: 150, each: 30).map { PenCfg(color: $0.color, w: Geo.clamp($0.w, 0.6, 16), dash: $0.style, op: $0.op) } }
    var highlighters: [HLCfg] { Self.top(hl, all: 15, each: 5).map { HLCfg(color: $0.color, w: Geo.clamp($0.w, 6, 48), cap: $0.style) } }
    var markers: [HLCfg] { Self.top(mk, all: 15, each: 5).map { HLCfg(color: $0.color, w: Geo.clamp($0.w, 2, 60), cap: $0.style) } }
    /// The paper on most pages (at least ten, and more than half).
    var paper: String? { Self.usual(papers).flatMap { p in Ink.builtInPapers.contains { $0.0 == p } ? p : nil } }
    var pageSize: String? { Self.usual(sizes) }
    private static func usual(_ d: [String: Int]) -> String? {
        let n = d.values.reduce(0, +)
        guard n >= 10, let t = d.max(by: { $0.value < $1.value }), Double(t.value) / Double(n) > 0.55 else { return nil }
        return t.key
    }
    /// Leaves out what you have already.
    func new(_ t: ToolState) -> Found {
        Found(pens: pens.filter { p in !t.presets.pen.contains { Self.same($0, p) } },
              highlighters: highlighters.filter { h in !t.presets.hl.contains { $0.cm != true && Self.same($0, h) } },
              markers: markers.filter { m in !t.presets.mk.contains { Self.same($0, m) } },
              paper: paper == t.lastPaper ? nil : paper, size: pageSize == t.lastSize ? nil : pageSize)
    }
    private static func same(_ a: PenCfg, _ b: PenCfg) -> Bool { near(Mark(color: a.color, w: a.w, style: a.dash, op: a.op), Mark(color: b.color, w: b.w, style: b.dash, op: b.op)) }
    private static func same(_ a: HLCfg, _ b: HLCfg) -> Bool { near(Mark(color: a.color, w: a.w, style: a.cap), Mark(color: b.color, w: b.w, style: b.cap)) }

    struct Found: Equatable {
        var pens: [PenCfg] = [], highlighters: [HLCfg] = [], markers: [HLCfg] = [], paper: String? = nil, size: String? = nil
        var count: Int { pens.count + highlighters.count + markers.count }
        var isEmpty: Bool { count == 0 && paper == nil && size == nil }
    }

    // MARK: where it's kept
    private static let key = "sn.habits"
    static func load() -> Habits { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Habits.self, from: $0) } ?? Habits() }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) } }

    /// Reads notebooks (never on the main thread, newest first, up to eighty of them).
    static func read(_ urls: [URL], tick: (Int) -> Void = { _ in }) -> Habits {
        var h = Habits(), strokes = 0
        for (i, u) in urls.prefix(80).enumerated() {
            if Task.isCancelled || strokes > 400_000 { break }
            autoreleasepool { let nb = NotebookFile.load(u); strokes += nb.pages.reduce(0) { $0 + $1.strokes.count }; h.add(nb) }
            tick(i + 1)
        }
        return h
    }
    /// After an import: looks at what came in, adds it to what other imports showed, and says so when it has found something new.
    @MainActor static func imported(since had: Set<String>) {
        let lib = Library.shared
        let new = lib.allDocs.filter { !had.contains($0.id) && !Locks.blocked($0.id) }.map(\.url)
        guard !new.isEmpty else { return }
        Task.detached(priority: .utility) {
            var h = read(new)
            guard !h.isEmpty else { return }
            let was = load()
            h.add(was); h.save()
            let all = h
            // (after the import's own message)
            try? await Task.sleep(for: .seconds(2.6))
            await MainActor.run {
                let t = Settings.shared.t, f = all.new(t)
                guard f.count > 0, f != was.new(t) else { return }
                let what = [(f.pens.count, "pen"), (f.highlighters.count, "highlighter"), (f.markers.count, "marker")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
                UIState.shared.say("Found " + what.joined(separator: " and ") + " you use a lot", action: ("Look", { UIState.shared.modal = .habits(scan: false) }))
            }
        }
    }
}
