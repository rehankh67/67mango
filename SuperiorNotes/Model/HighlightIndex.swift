import Foundation

// Highlighter categories and the index entries they make.
// A category is a SmartRule (a colour and a name). A highlight filed under one carries the category's key (`Stroke.ix`),
// and its index entry carries the highlight's id (`IndexEntry.sid`). The entry follows the highlight: moved, erased,
// undone, pasted or copied with its page, the index changes with it (`followHighlights`).

extension SmartRule {
    /// What ties highlights and entries to this category, whatever it's called or coloured later. Categories from before
    /// they had ids are known by the colour they were made with.
    var key: String { id ?? "c" + color.lowercased() }
    /// Its name; a category with no name yet still works.
    var name: String { let t = label.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? "Highlight" : t }

    /// Gives every category a lasting id of its own (before changing colours, order or number).
    static func settle(_ l: inout [SmartRule]) {
        var seen = Set<String>()
        for k in l.indices {
            let want = l[k].key
            l[k].id = seen.contains(want) ? UID.make() : want
            seen.insert(l[k].id ?? want)
        }
    }
    /// A colour no category has yet: the one asked for if it's free, else the first free one.
    static func freeColor(_ l: [SmartRule], from: [String], want: String? = nil) -> String? {
        let used = Set(l.map { $0.color.lowercased() })
        return ([want].compactMap { $0 } + from).first { !used.contains($0.lowercased()) }
    }
}

extension ToolState {
    /// The highlighter's colours: the standard ones, then any a category or a preset has, then your own. Each once.
    func hlSwatches(_ also: [SmartRule] = []) -> [String] {
        var seen = Set<String>()
        let used: [String] = also.map(\.color) + smart.map(\.color) + presets.hl.map(\.color)
        let all: [String] = Ink.hlColors + used + chl + [hl.color]
        return all.filter { seen.insert($0.lowercased()).inserted }
    }
}

extension IndexEntry {
    /// "Answer 3" as its name and number.
    var parts: (name: String, n: Int?) {
        guard let r = label.range(of: " ", options: .backwards), let n = Int(label[r.upperBound...]) else { return (label, nil) }
        return (String(label[..<r.lowerBound]), n)
    }
    /// What the index groups it under: a category's name, "bookmark" or "manual".
    var group: String { kind == "smart" ? parts.name : kind }
    /// For lists outside the app (a PDF's bookmarks): the category and the words under it when they're known.
    var title: String {
        guard kind == "smart", let t = text, !t.isEmpty else { return label }
        return parts.name + ": " + String(t.prefix(80))
    }
    /// "Answer 4" after "Answer 3", also when one in between was removed.
    static func next(_ name: String, in l: [IndexEntry], kind: String) -> String {
        var top = 0
        for e in l where e.kind == kind { let p = e.parts; if p.name == name, let n = p.n { top = max(top, n) } }
        return "\(name) \(top + 1)"
    }
}

extension Notebook {
    /// Index entries follow the highlights on these pages. `rules`: the categories in use (for a highlight whose colour
    /// changed); `known`: every category there is, for names; `gone`: entries taken out with their highlight, which come
    /// back the same when it does; `read`: the words of a PDF page under a highlight. True when the index changed.
    @discardableResult
    mutating func followHighlights(_ on: Set<Int>, rules: [SmartRule], known: [SmartRule], gone: inout [String: IndexEntry], read: (Int, Stroke) -> String?) -> Bool {
        var at: [String: (page: Int, k: Int)] = [:]
        for i in on where pages.indices.contains(i) {
            for k in pages[i].strokes.indices where pages[i].strokes[k].tool == "hl" { at[pages[i].strokes[k].id] = (i, k) }
        }
        let had = index
        guard !at.isEmpty || had.contains(where: { $0.sid != nil }) else { return false }
        func name(_ cat: String) -> String? {
            known.first { $0.key == cat }?.name ?? had.first { $0.cat == cat }?.parts.name
        }
        var out: [IndexEntry] = [], filed = Set<String>(), unnamed: [(Int, String)] = []
        for e0 in had {
            guard e0.kind == "smart", let sid = e0.sid else { out.append(e0); continue }
            guard let p = at[sid] else {
                if on.contains(e0.page) { gone[sid] = e0 } else { out.append(e0) }      // (else: on a page that didn't change)
                continue
            }
            let s = pages[p.page].strokes[p.k]
            var e = e0, ix = s.ix
            // recoloured by something that leaves the category alone: the new colour decides
            if let c = ix, c == e.cat, s.color.lowercased() != (e.color ?? s.color).lowercased() {
                ix = rules.first { $0.color.lowercased() == s.color.lowercased() }?.key
                pages[p.page].strokes[p.k].ix = ix
            }
            guard let cat = ix else { gone[sid] = e0; continue }
            guard filed.insert(sid).inserted else { continue }
            let b = Geo.bb(s)
            if e.page != p.page || !Self.near(e.box, b, 0.05) {
                e.page = p.page; e.y = b[1]; e.box = b
                e.text = pages[p.page].pdf.flatMap { read($0, s) }
            }
            e.color = s.color
            if e.cat != cat {
                e.cat = cat; e.sym = known.first { $0.key == cat }?.sym
                unnamed.append((out.count, name(cat) ?? "Highlight")); e.label = ""
            }
            out.append(e)
        }
        // filed highlights with no entry yet: just drawn, pasted, on a copied page, or back after Undo
        let new = at.filter { !filed.contains($0.key) }.sorted { ($0.value.page, $0.value.k) < ($1.value.page, $1.value.k) }
        for (sid, p) in new {
            guard let cat = pages[p.page].strokes[p.k].ix, cat != "-", pages[p.page].strokes[p.k].cm == nil, let n = name(cat) else { continue }
            let s = pages[p.page].strokes[p.k], b = Geo.bb(s)
            let was = gone.removeValue(forKey: sid)
            let same: Bool = was?.cat == cat && was?.parts.name == n && !out.contains(where: { $0.label == was?.label })
            if !same { unnamed.append((out.count, n)) }
            var e = IndexEntry(id: was?.id ?? "h" + sid, page: p.page, y: b[1], label: "", kind: "smart")
            if same, let l = was?.label { e.label = l }
            e.box = b; e.color = s.color; e.sid = sid; e.cat = cat
            e.sym = known.first { $0.key == cat }?.sym
            e.text = pages[p.page].pdf.flatMap { read($0, s) }
            out.append(e)
        }
        for (k, n) in unnamed { out[k].label = IndexEntry.next(n, in: out, kind: "smart") }
        guard out != had else { return false }
        index = out
        return true
    }

    /// Entries made before they were tied to their highlight: each finds its own again, by place and colour (or by size,
    /// when the highlight was moved since). One whose highlight is gone stays as it was.
    mutating func adoptHighlights(_ rules: [SmartRule]) {
        guard index.contains(where: { $0.kind == "smart" && $0.sid == nil }) else { return }
        var taken = Set(index.compactMap(\.sid))
        for byPlace in [true, false] {
            for k in index.indices where index[k].kind == "smart" && index[k].sid == nil {
                let e = index[k]
                guard pages.indices.contains(e.page), let box = e.box, box.count == 4 else { continue }
                let found = pages[e.page].strokes.indices.first { j in
                    let s = pages[e.page].strokes[j]
                    guard s.tool == "hl", !taken.contains(s.id), e.color == nil || e.color?.lowercased() == s.color.lowercased() else { return false }
                    let b = Geo.bb(s)
                    return byPlace ? Self.near(box, b, 2) : Self.near([0, 0, box[2] - box[0], box[3] - box[1]], [0, 0, b[2] - b[0], b[3] - b[1]], 2)
                }
                guard let j = found else { continue }
                let s = pages[e.page].strokes[j], n = e.parts.name
                // the category it was filed under: still there with this name, or one of its own under the old name
                let cat = s.ix ?? rules.first { $0.color.lowercased() == s.color.lowercased() && $0.name == n }?.key ?? "n" + n
                taken.insert(s.id)
                index[k].sid = s.id; index[k].cat = cat
                pages[e.page].strokes[j].ix = cat
            }
        }
    }

    /// A category got another name or symbol: its entries get it too. `only`: just these highlights' entries.
    @discardableResult
    mutating func renameCategories(_ rules: [SmartRule], only: Set<String>? = nil) -> Bool {
        let had = index
        for k in index.indices {
            guard index[k].kind == "smart", let cat = index[k].cat, let r = rules.first(where: { $0.key == cat }) else { continue }
            if let only, !only.contains(index[k].sid ?? "") { continue }
            if let sy = r.sym { index[k].sym = sy }
            let p = index[k].parts
            guard p.name != r.name else { continue }
            let same = p.n.map { "\(r.name) \($0)" }
            if let same, !index.contains(where: { $0.label == same }) { index[k].label = same }
            else { index[k].label = IndexEntry.next(r.name, in: index, kind: "smart") }
        }
        return index != had
    }

    /// Takes an entry (or a comment) out. Its highlight stays on the page, no longer filed.
    mutating func dropNote(_ id: String) -> Bool {
        if let k = index.firstIndex(where: { $0.id == id }) {
            let e = index.remove(at: k)
            if let sid = e.sid, pages.indices.contains(e.page), let j = pages[e.page].strokes.firstIndex(where: { $0.id == sid }) { pages[e.page].strokes[j].ix = nil }
            return true
        }
        guard let k = comments.firstIndex(where: { $0.id == id }) else { return false }
        comments.remove(at: k)
        return true
    }
    /// What others in a shared notebook get of the index: nothing that points at your private layer.
    var sharedIndex: [IndexEntry] {
        guard index.contains(where: { $0.sid != nil }) else { return index }
        var mine = Set<String>()
        for i in pages.indices { for s in pages[i].strokes where s.pv == true && s.tool == "hl" { mine.insert(s.id) } }
        return mine.isEmpty ? index : index.filter { !mine.contains($0.sid ?? "") }
    }

    static func near(_ a: [Double]?, _ b: [Double], _ d: Double) -> Bool {
        guard let a, a.count == 4, b.count == 4 else { return false }
        return zip(a, b).allSatisfy { abs($0 - $1) <= d }
    }
}

/// Taking back a page step (pages added, moved, a board that grew) also puts bookmarks, entries and comments back where
/// they were, without losing what you added or wrote after that step.
enum NotesBack {
    /// `now`: as they are, `old`: before the step, `done`: right after it. `place` gives the first one the second one's
    /// place; `moved` renumbers the ones added since for the pages as they'll be.
    static func merged<T: Identifiable & Equatable>(_ now: [T], old: [T], done: [T], place: (T, T) -> T, moved: ([T]) -> [T]) -> [T] where T.ID == String {
        let n = Dictionary(now.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let d = Dictionary(done.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let o = Set(old.map(\.id))
        let back: [T] = old.compactMap { x in
            guard let y = n[x.id] else { return d[x.id] == nil ? x : nil }          // the step took it out, or you did since
            if let z = d[x.id], place(y, x) == place(z, x) { return x }             // not touched since
            return place(y, x)
        }
        return back + moved(now.filter { !o.contains($0.id) && d[$0.id] == nil })
    }
    static func place(_ a: IndexEntry, _ b: IndexEntry) -> IndexEntry { var x = a; x.page = b.page; x.y = b.y; x.box = b.box; return x }
    static func place(_ a: Comment, _ b: Comment) -> Comment { var x = a; x.page = b.page; x.y = b.y; x.box = b.box; return x }
}

/// The words under a highlight: the PDF's own, or the handwriting as it was read.
enum IndexText {
    /// A handwritten line's words, each about where it sits (the reader only gives the line's box).
    static func words(_ l: OCRLine) -> [TextWord] {
        guard l.box.count == 4, !l.text.isEmpty else { return [] }
        let n = Double(l.text.count), w = l.box[2] - l.box[0]
        var out: [TextWord] = [], at = 0
        for part in l.text.split(separator: " ", omittingEmptySubsequences: false) {
            let c = part.count
            if c > 0 {
                let x0 = l.box[0] + w * Double(at) / n, x1 = l.box[0] + w * Double(at + c) / n
                out.append(TextWord(s: String(part), x0: x0, y0: l.box[1], x1: x1, y1: l.box[3]))
            }
            at += c + 1
        }
        return out
    }
    static func under(_ s: Stroke, _ ws: [TextWord]) -> String? {
        joined(ws.filter { w in Geo.hits(s, (w.x0 + w.x1) / 2, (w.y0 + w.y1) / 2, max(s.w / 2, (w.y1 - w.y0) * 0.4)) })
    }
    static func inside(_ b: [Double], _ ws: [TextWord]) -> String? {
        guard b.count == 4 else { return nil }
        return joined(ws.filter { w in
            let x = (w.x0 + w.x1) / 2, y = (w.y0 + w.y1) / 2
            return x >= b[0] && x <= b[2] && y >= b[1] && y <= b[3]
        })
    }
    private static func joined(_ ws: [TextWord]) -> String? {
        let t = PDFText.text(ws).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : String(t.prefix(160))
    }
    /// What's under each highlight (and each thing added from a selection), by the entry's id.
    static func all(_ nb: Notebook, pkg: URL, ocr: [String: PageOCR]) -> [String: String] {
        var out: [String: String] = [:]
        for (i, l) in Dictionary(grouping: nb.index.filter { $0.kind != "bookmark" }, by: \.page) where nb.pages.indices.contains(i) {
            var typed: [TextWord] = []
            if let p = nb.pages[i].pdf { typed = PDFText.words(pkg: pkg, pdfPage: p) ?? [] }
            let written = (ocr[nb.pages[i].id]?.lines ?? []).flatMap(words)
            let sids = Set(l.compactMap(\.sid))
            var hl: [String: Stroke] = [:]
            for s in nb.pages[i].strokes where s.tool == "hl" && sids.contains(s.id) { hl[s.id] = s }
            for e in l {
                if let t = e.text, !t.isEmpty { out[e.id] = t; continue }
                let s = e.sid.flatMap { hl[$0] }
                func look(_ ws: [TextWord]) -> String? {
                    if let s { return under(s, ws) }
                    return e.box.flatMap { inside($0, ws) }
                }
                if let t = look(typed) ?? look(written) { out[e.id] = t }
            }
        }
        return out
    }
}
