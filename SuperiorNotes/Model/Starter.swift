import UIKit

// What a new notebook can start as: pages already laid out (homework, a lab report, a logbook…), a cover, and names that
// carry on a series. Groups start with a set of them.

enum Starter: String, CaseIterable, Identifiable {
    case blank, notes, homework, lab, log, week, todo, board
    var id: String { rawValue }
    var name: String { ["blank": "Blank", "notes": "Class notes", "homework": "Homework", "lab": "Lab report", "log": "Logbook", "week": "Week plan", "todo": "To do", "board": "Whiteboard"][rawValue]! }
    var icon: String { ["blank": "doc", "notes": "text.book.closed", "homework": "pencil.and.list.clipboard", "lab": "flask", "log": "calendar.badge.clock", "week": "calendar", "todo": "checklist", "board": "rectangle.on.rectangle.angled"][rawValue]! }
    var about: String {
        ["blank": "Empty pages", "notes": "A line for the topic and date on each page", "homework": "Your header, then a page for each problem", "lab": "Purpose, setup, data, calculations and conclusion, each in the index",
         "log": "Contents, then dated entries", "week": "Seven days to a page, starting this week", "todo": "Boxes to tick", "board": "One board with no edges"][rawValue]!
    }
    /// Pages it starts with unless you say otherwise; nil when its pages are set.
    var count: Int? { switch self { case .lab, .board: return nil; case .homework, .log: return 3; default: return 1 } }
    /// The paper that suits it best.
    var paper: String? { switch self { case .homework: return "eng"; case .week, .todo: return "blank"; default: return nil } }

    /// The pages, as a notebook that isn't saved yet.
    func make(name: String, paper: String, h: Double, booklet: Bool, count n: Int, cover: String?, date: Date = Date()) -> Notebook {
        var nb = Notebook()
        nb.paper = paper
        if self == .board { nb.board = true; nb.paper = "dots"; nb.named = name != "Untitled whiteboard"; nb.pages = [Page.board("Board 1")]; return nb }
        if booklet { nb.pageBk = true }
        if h != Double(Ink.PH) { nb.pageH = h }
        nb.pages = []
        func day(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated).day().year()) }
        func page(_ label: String? = nil, paper: String? = nil, _ build: (inout Page) -> Void = { _ in }) {
            var p = nb.newPage(); p.paper = paper
            if booklet, !p.isCover {
                // layouts are drawn for one whole page: this one goes on the booklet's left page
                var l = Page(), r = Page()
                l.h = p.height * 2; r.h = l.h; build(&l)
                if let j = EditorController.joinBooklet(l, r) { p.strokes = j.strokes; p.images = j.images }
            } else { build(&p) }
            nb.pages.append(p)
            if let label { nb.index.append(IndexEntry(page: nb.pages.count - 1, y: 20, label: label)) }
        }
        if let cover { page(paper: cover) { p in if let t = Self.title(name, h: p.height) { p.images = [t] } } }
        let n = max(1, min(200, n)), eng = paper == "eng"
        // the line at the top: engineering paper has boxes for it, other paper gets its own
        func head(_ p: inout Page, _ a: String, _ b: String, _ c: String) {
            if eng { p.images += [Self.text(a, 92, 14, 186, 14), Self.text(b, 292, 14, 196, 14), Self.text(c, 504, 14, 230, 14)] }
            else { p.images += [Self.text(a, 96, 34, 300, 15), Self.text(b, 410, 34, 180, 15), Self.text(c, 600, 34, 170, 15)]; p.strokes.append(Self.line(40, 66, 760, 66)) }
        }
        let top = eng ? 62.0 : 84.0, left = eng ? 92.0 : 96.0
        switch self {
        case .blank, .board: for _ in 0..<n { page() }
        case .notes: for k in 0..<n { page(k == 0 ? day(date) : nil) { head(&$0, "Topic:", "", k == 0 ? day(date) : "Date:") } }
        case .homework:
            for k in 1...n { page("Problem \(k)") { head(&$0, name, "Due:", "Page \(k) of \(n)"); $0.images.append(Self.text("Problem \(k)", left, top, 300, 20, bold: true)) } }
        case .lab:
            for (t, sub) in [("Purpose", "What you're finding out, and what you expect"), ("Setup", "Equipment, a sketch, the steps"), ("Data", "Readings with their units"), ("Calculations", "One worked in full, then the rest in a table"), ("Conclusion", "The answer, how sure you are, and why it's off")] {
                page(t, paper: t == "Data" ? "grid" : nil) { head(&$0, name, "", day(date)); $0.images += [Self.text(t, left, top, 400, 22, bold: true), Self.text(sub, left, top + 30, 560, 13, color: "#8e8e93")] }
            }
        case .log:
            page("Contents") { p in
                head(&p, name, "", "")
                p.images.append(Self.text("Contents", left, top, 300, 22, bold: true))
            }
            for k in 1...n {
                page("Entry \(k)") { p in
                    head(&p, "Entry \(k)", "", k == 1 ? day(date) : "Date:")
                    let room = (p.height - top - 40) / 4
                    for (i, t) in ["Goal", "What I did", "What I found", "Next"].enumerated() { p.images.append(Self.text(t, left, top + [0, 0.7, 2.1, 3.3][i] * room, 300, 16, bold: true)) }
                }
            }
        case .week:
            var cal = Calendar.current; cal.firstWeekday = 2
            let first = cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
            for k in 0..<n {
                let mon = cal.date(byAdding: .day, value: 7 * k, to: first) ?? first
                page("Week of " + mon.formatted(.dateTime.month(.abbreviated).day())) { p in
                    p.images.append(Self.text("Week of " + mon.formatted(.dateTime.month(.wide).day()), 48, 30, 500, 24, bold: true))
                    let y0 = 84.0, step = (p.height - y0 - 24) / 7
                    for d in 0..<7 {
                        let on = cal.date(byAdding: .day, value: d, to: mon) ?? mon, y = y0 + Double(d) * step
                        p.strokes.append(Self.line(48, y, 752, y))
                        p.images += [Self.text(on.formatted(.dateTime.weekday(.wide)), 48, y + 8, 130, 15, bold: true), Self.text(on.formatted(.dateTime.month(.abbreviated).day()), 48, y + 28, 130, 13, color: "#8e8e93")]
                    }
                }
            }
        case .todo:
            for _ in 0..<n {
                page { p in
                    p.images.append(Self.text("To do", 48, 30, 400, 24, bold: true))
                    var y = 92.0
                    while y < p.height - 40 { p.strokes += Self.box(50, y, 20); p.strokes.append(Self.line(84, y + 24, 752, y + 24, "#d1d1d6")); y += 44 }
                }
            }
        }
        return nb
    }

    static func text(_ t: String, _ x: Double, _ y: Double, _ w: Double, _ size: Double, bold: Bool = false, color: String = "#1d1d1f") -> PageObject {
        var o = PageObject(kind: "text", x: x, y: y, w: w, h: size * 1.4, text: t, size: size, color: color)
        o.bold = bold ? true : nil; o.h = TextStyle.height(o); return o
    }
    static func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ c: String = "#c7c7cc") -> Stroke {
        var s = Stroke(); s.color = c; s.w = 1; s.ps = 0; s.pts = [x0, y0, 0.72, x1, y1, 0.72]; return s
    }
    static func box(_ x: Double, _ y: Double, _ a: Double) -> [Stroke] {
        var s = line(x, y, x + a, y, "#8e8e93"); s.w = 1.4
        s.pts = [x, y, 0.72, x + a, y, 0.72, x + a, y + a, 0.72, x, y + a, 0.72, x, y, 0.72]; return [s]
    }

    // MARK: covers
    /// A cover is the first page on a paper of its own: "cover:band:#3d8eef".
    static let covers: [(String, String)] = [("plain", "Plain"), ("band", "Label"), ("spine", "Spine"), ("lines", "Lines"), ("dots", "Dots")]
    static func cover(_ style: String, _ hex: String) -> String { "cover:\(style):\(hex)" }
    static let coverText = "cover-name"
    static func title(_ name: String, h: Double) -> PageObject? {
        let t = name.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return nil }
        var o = text(t, 120, h * 0.26, 560, t.count > 24 ? 40 : 54, bold: true, color: "#ffffff")
        o.id = coverText; o.align = "center"; o.h = TextStyle.height(o); o.y = h * 0.33 - o.h / 2
        return o
    }
    /// The notebook was renamed: a cover that still has its old name follows.
    static func renamed(_ nb: inout Notebook, from old: String, to new: String) -> Bool {
        guard nb.pages.first?.paper?.hasPrefix("cover:") == true, let k = nb.pages[0].images.firstIndex(where: { $0.id == coverText && $0.text == old }), let t = title(new, h: nb.pages[0].height) else { return false }
        nb.pages[0].images[k] = t; return true
    }

    // MARK: names
    /// Names that carry on what's there: after "HW 3" comes "HW 4". The newest series first.
    static func next(after names: [String], most: Int = 3) -> [String] {
        var best: [String: (n: Int, wide: Int, at: Int)] = [:]
        for (i, s) in names.enumerated() {
            guard let r = s.range(of: "[0-9]+$", options: .regularExpression), let n = Int(s[r]), n < 100_000, !(1900...2100).contains(n) else { continue }
            let stem = String(s[..<r.lowerBound]); guard stem.contains(where: \.isLetter) else { continue }
            let old = best[stem]
            best[stem] = (max(n, old?.n ?? 0), max(s[r].hasPrefix("0") ? s[r].count : 0, old?.wide ?? 0), min(i, old?.at ?? i))
        }
        let months = Set((Calendar.current.shortMonthSymbols + Calendar.current.monthSymbols).map { $0.lowercased() })
        return best.filter { k, _ in !months.contains(k.split(separator: " ").last.map { $0.lowercased() } ?? "") }.sorted { $0.value.at < $1.value.at }.prefix(most).map { k, v in
            let d = String(v.n + 1); return k + String(repeating: "0", count: max(0, v.wide - d.count)) + d
        }
    }
}

/// One thing a new group (or folder) starts with.
struct StartItem: Identifiable, Equatable {
    var id = UID.make()
    var name: String
    var kind: Starter = .blank
    var group = false                   // a folder can start with groups too
    /// Ready-made sets.
    static let groupSets: [(String, String, [StartItem])] = [
        ("One notebook", "doc", [StartItem(name: "My work")]),
        ("Class", "graduationcap", [StartItem(name: "Notes", kind: .notes), StartItem(name: "Homework 1", kind: .homework), StartItem(name: "Labs", kind: .lab)]),
        ("Project", "hammer", [StartItem(name: "Logbook", kind: .log), StartItem(name: "Sketches", kind: .board), StartItem(name: "To do", kind: .todo)]),
        ("Exam", "checkmark.seal", [StartItem(name: "Study notes", kind: .notes), StartItem(name: "Practice", kind: .homework), StartItem(name: "Equation sheet")]),
        ("Empty", "circle.dashed", [])]
    static let folderSets: [(String, String, [StartItem])] = [
        ("Empty", "circle.dashed", []),
        ("Term", "calendar", (1...4).map { StartItem(name: "Class \($0)", group: true) }),
        ("Class", "graduationcap", [StartItem(name: "Notes", kind: .notes), StartItem(name: "Homework", group: true), StartItem(name: "Labs", group: true), StartItem(name: "Exams", group: true)])]
}
