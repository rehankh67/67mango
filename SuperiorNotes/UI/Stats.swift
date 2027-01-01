import SwiftUI

/// Little running counts the app keeps as you use it (kept on this iPad).
/// Settings → Diagnostics off: no timing numbers, no usage counts, nothing recorded in the background.
enum Diag { nonisolated(unsafe) static var off = false }

enum Counters {
    static func add(_ k: String, _ n: Double = 1) { guard !Diag.off else { return }; let d = UserDefaults.standard; d.set(d.double(forKey: "sn.c." + k) + n, forKey: "sn.c." + k) }
    static func get(_ k: String) -> Double { UserDefaults.standard.double(forKey: "sn.c." + k) }
    static var since: Date {
        if let d = UserDefaults.standard.object(forKey: "sn.c.since") as? Date { return d }
        UserDefaults.standard.set(Date(), forKey: "sn.c.since"); return Date()
    }
}

/// Settings → Stats: everything you've written, in numbers.
struct StatsView: View {
    struct S {
        var notebooks = 0, pdfs = 0, folders = 0, pages = 0, emptyPages = 0
        var strokes = 0, pen = 0, pencil = 0, hl = 0, shapes = 0, pictures = 0, textBoxes = 0
        var inkUnits = 0.0, points = 0
        var colors: [String: Int] = [:]
        var words = 0, unique = 0, top: [(String, Int)] = [], longest = ""
        var biggest: (String, Int) = ("", 0), oldest: (String, Date)? = nil, newest: (String, Date)? = nil
        var perMonth: [String: Int] = [:], weekday: [Int: Int] = [:]
        var tags: [(String, Int)] = []
    }
    @State private var s: S?
    var body: some View {
        if let s {
            let meters = s.inkUnits * 0.27 / 1000       // a page is 800 units across a 216 mm letter page
            Section("Your ink") {
                big("\(fmt(meters, meters < 10 ? 1 : 0)) m", "of ink written", fact(meters))
                stat("Strokes", s.strokes.formatted())
                stat("Pen · Highlighter", "\(s.pen.formatted()) · \(s.hl.formatted())")
                stat("Clean shapes", s.shapes.formatted())
                stat("Pen points sampled", s.points.formatted())
                if let c = s.colors.max(by: { $0.value < $1.value }) {
                    HStack { Text("Favourite colour"); Spacer(); Circle().fill(Color(hex: c.key)).frame(width: 18, height: 18); Text("\(Int(100 * Double(c.value) / Double(max(1, s.pen + s.pencil))))% of strokes").foregroundStyle(.secondary) }
                }
                if s.pages > 0 { stat("Ink per page", "\(fmt(meters * 100 / Double(s.pages), 0)) cm") }
            }
            Section("Library") {
                stat("Notebooks", s.notebooks.formatted())
                stat("PDFs", s.pdfs.formatted())
                stat("Folders", s.folders.formatted())
                stat("Pages", "\(s.pages.formatted())  (\(s.emptyPages) still blank)")
                stat("Pictures · Text boxes", "\(s.pictures) · \(s.textBoxes)")
                if s.biggest.1 > 0 { stat("Biggest", "\(s.biggest.0) — \(s.biggest.1) pages") }
                if let o = s.oldest { stat("Oldest", "\(o.0) — \(o.1.formatted(date: .abbreviated, time: .omitted))") }
                if let m = s.perMonth.max(by: { $0.value < $1.value }) { stat("Busiest month", "\(m.key) — \(m.value) notebooks") }
                if let w = s.weekday.max(by: { $0.value < $1.value }) { stat("Favourite day to start a notebook", Calendar.current.weekdaySymbols[(w.key - 1) % 7]) }
            }
            Section("Words") {
                big(s.words.formatted(), "words read from your handwriting", s.words > 0 ? "about \(max(1, s.words / 275)) page\(s.words / 275 == 1 ? "" : "s") of a printed book" : nil)
                stat("Different words", s.unique.formatted())
                if !s.longest.isEmpty { stat("Longest word", s.longest) }
                if !s.top.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("You write about")
                        FlowTags(tags: s.top.map { "\($0.0) ×\($0.1)" })
                    }
                }
                if !s.tags.isEmpty { VStack(alignment: .leading, spacing: 6) { Text("Top topics"); FlowTags(tags: s.tags.map { "#\($0.0)" }) } }
            }
            Section("Habits") {
                let h = Counters.get("openSeconds") / 3600
                stat("Time in notebooks", h < 1 ? "\(Int(h * 60)) min" : "\(fmt(h, 1)) h")
                stat("Scribble-erases", Int(Counters.get("scribble")).formatted())
                stat("Undos", Int(Counters.get("undo")).formatted())
                stat("Pages added", Int(Counters.get("pagesAdded")).formatted())
                stat("Counting since", Counters.since.formatted(date: .abbreviated, time: .omitted))
            }
            let l = Ledger.rows.values
            if !l.isEmpty {
                Section("AI") {
                    stat("Requests", l.reduce(0) { $0 + $1.calls }.formatted())
                    stat("Tokens", l.reduce(0) { $0 + $1.tokens }.formatted())
                    stat("Spent", String(format: "$%.2f", l.reduce(0) { $0 + $1.cost }))
                }
            }
        } else {
            Section { HStack { ProgressView(); Text("Counting your ink…").foregroundStyle(.secondary) } }
                .task { s = await Self.compute(Library.shared.items.values.filter { !Locks.blocked($0.id) }) }
        }
    }
    func fmt(_ v: Double, _ d: Int) -> String { String(format: "%.\(d)f", v) }
    func fact(_ m: Double) -> String? {
        guard m > 0.5 else { return nil }
        let things: [(Double, String)] = [(8848, "Mount Everests"), (828, "Burj Khalifas"), (330, "Eiffel Towers"), (91.4, "football fields"), (29, "blue whales"), (8.5, "school buses"), (1.8, "people lying head to toe")]
        let (len, name) = things.first { m / $0.0 >= 1 } ?? things.last!
        return "That's \(fmt(m / len, m / len < 10 ? 1 : 0)) \(name) end to end"
    }
    func stat(_ t: String, _ v: String) -> some View { HStack { Text(t); Spacer(); Text(v).foregroundStyle(.secondary).multilineTextAlignment(.trailing) } }
    func big(_ v: String, _ t: String, _ sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
            Text(t).foregroundStyle(.secondary)
            if let sub { Text(sub).font(.footnote).foregroundStyle(Color.accentColor) }
        }
        .padding(.vertical, 4)
    }

    static let stop: Set<String> = ["the", "and", "for", "are", "with", "that", "this", "from", "you", "your", "was", "but", "not", "have", "has", "its", "can", "all", "any", "one", "two", "use", "into", "then", "than", "when", "what", "where", "which", "will", "also", "each", "per", "our", "out", "off", "how", "who", "why", "they", "them", "their", "there", "these", "those", "been", "were", "would", "could", "should", "about", "over", "under", "more", "most", "some", "such", "only", "own", "same", "very", "just", "get", "got", "let", "like", "via"]
    static func compute(_ items: [Item]) async -> S {
        await Task.detached(priority: .userInitiated) {
            var s = S()
            var wc: [String: Int] = [:], tags: [String: Int] = [:]
            let mf = DateFormatter(); mf.dateFormat = "MMMM yyyy"
            for it in items {
                if it.type == .folder || it.type == .group { s.folders += 1; continue }
                guard it.type == .notebook || it.type == .pdf else { continue }
                if it.type == .pdf { s.pdfs += 1 } else { s.notebooks += 1 }
                s.perMonth[mf.string(from: it.created), default: 0] += 1
                s.weekday[Calendar.current.component(.weekday, from: it.created), default: 0] += 1
                if s.oldest == nil || it.created < s.oldest!.1 { s.oldest = (it.name, it.created) }
                let nb = NotebookFile.load(it.url)
                s.pages += nb.pages.count
                if nb.pages.count > s.biggest.1 { s.biggest = (it.name, nb.pages.count) }
                for p in nb.pages {
                    if p.strokes.isEmpty && p.images.isEmpty && p.pdf == nil { s.emptyPages += 1 }
                    for o in p.images { if o.kind == "text" { s.textBoxes += 1 } else { s.pictures += 1 } }
                    for st in p.strokes {
                        s.strokes += 1
                        if st.shape == true { s.shapes += 1 }
                        switch st.tool { case "hl": s.hl += 1; default: s.pen += 1 }
                        if st.tool != "hl" { s.colors[st.color.lowercased(), default: 0] += 1 }
                        let n = st.pts.count / 3
                        s.points += n
                        var d = 0.0
                        if n > 1 { for k in 1..<n { d += hypot(st.pts[k * 3] - st.pts[k * 3 - 3], st.pts[k * 3 + 1] - st.pts[k * 3 - 2]) } }
                        if st.tool != "hl" { s.inkUnits += d }
                    }
                }
                for page in OCR.load(it.url).values {
                    for l in page.lines {
                        for w in l.text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }) {
                            let w = String(w)
                            guard w.count >= 2 else { continue }
                            s.words += 1
                            wc[w, default: 0] += 1
                            if w.count > s.longest.count, w.count <= 18 { s.longest = w }
                        }
                    }
                }
                if let a = Brain.load(it.url) { for t in a.tags { tags[t, default: 0] += 1 } }
            }
            s.unique = wc.count
            s.top = wc.filter { $0.key.count >= 3 && !stop.contains($0.key) }.sorted { $0.value > $1.value }.prefix(10).map { ($0.key, $0.value) }
            s.tags = tags.sorted { $0.value > $1.value }.prefix(8).map { ($0.key, $0.value) }
            return s
        }.value
    }
}

struct FlowTags: View {
    let tags: [String]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(stride(from: 0, to: tags.count, by: 4)), id: \.self) { i in HStack(spacing: 6) { ForEach(tags[i..<min(i + 4, tags.count)], id: \.self) { chip($0) } } }
            }
        }
    }
    @ViewBuilder var chips: some View { ForEach(tags, id: \.self) { chip($0) } }
    func chip(_ t: String) -> some View { Text(t).font(.footnote.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 4).background(Color.accentColor.opacity(0.15), in: Capsule()) }
}
