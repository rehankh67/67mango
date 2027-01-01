import SwiftUI

/// Links from writing to a page of any notebook, and the units calculator: both start from a selection.
extension EditorController {
    /// "note:<library id>#<page id>"
    static func noteLink(_ id: String, page: String) -> String { "note:" + (id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id) + "#" + page }
    static func readLink(_ l: String) -> (id: String, page: String)? {
        guard l.hasPrefix("note:"), let h = l.lastIndex(of: "#") else { return nil }
        let id = String(l[l.index(l.startIndex, offsetBy: 5)..<h])
        return (id.removingPercentEncoding ?? id, String(l[l.index(after: h)...]))
    }
    /// The selection becomes a link: a tappable area with a blue line under it, grouped with the ink so they move together.
    func linkSel(to id: String, page: String) {
        guard let s = sel, s.page < nb.pages.count, s.box.allSatisfy(\.isFinite) else { return }
        let i = s.page, before = snap(i), g = selGroup(i, s) ?? UID.make()
        for k in nb.pages[i].strokes.indices where s.strokes.contains(nb.pages[i].strokes[k].id) { nb.pages[i].strokes[k].grp = g }
        for k in nb.pages[i].images.indices where s.objects.contains(nb.pages[i].images[k].id) { nb.pages[i].images[k].grp = g }
        nb.pages[i].images.removeAll { $0.grp == g && $0.kind == "link" }        // linked before: this replaces it
        var o = PageObject(kind: "link", x: s.box[0], y: s.box[1], w: s.box[2] - s.box[0], h: s.box[3] - s.box[1])
        o.link = Self.noteLink(id, page: page); o.grp = g
        nb.pages[i].images.append(o)
        push(i, before, "Linked")
        clearSel(); canvas?.refresh(i)
        UIState.shared.say("Linked. Tap it with a finger to go there.")
    }
    /// The one group the whole selection is already in.
    private func selGroup(_ i: Int, _ s: Selection) -> String? {
        let g = Set(nb.pages[i].strokes.filter { s.strokes.contains($0.id) }.map { $0.grp ?? "" } + nb.pages[i].images.filter { s.objects.contains($0.id) }.map { $0.grp ?? "" })
        return g.count == 1 ? g.first.flatMap { $0.isEmpty ? nil : $0 } : nil
    }
    var selLink: PageObject? {
        guard let s = sel else { return nil }
        return nb.pages[safe: s.page]?.images.first { s.objects.contains($0.id) && $0.link?.hasPrefix("note:") == true }
    }
    func unlinkSel() {
        guard let s = sel, let l = selLink else { return }
        let before = snap(s.page)
        nb.pages[s.page].images.removeAll { $0.id == l.id }
        push(s.page, before, "Link removed"); clearSel(); canvas?.refresh(s.page)
    }
    /// Opens what a note link points to. A notebook that was renamed or moved is found by the page itself (another one
    /// can have the same name); by its name only when that page is gone everywhere.
    func follow(_ l: String) {
        guard let t = Self.readLink(l) else { return }
        let lib = Library.shared
        if let p = nb.pages.firstIndex(where: { $0.id == t.page }) { hop(to: p, y: nil); return }
        if t.id == itemID { UIState.shared.say("That page was deleted"); return }
        if lib.items[t.id] != nil, Locks.blocked(t.id) { lib.openDoc(t.id); return }
        func name(_ id: String) -> Substring? { id.split(separator: "/").last }
        let docs = lib.allDocs.filter { ($0.type == .notebook || $0.type == .pdf) && $0.id != itemID && !Locks.blocked($0.id) }
        // where it was, then the same name, then everything else
        let order = docs.filter { $0.id == t.id } + docs.filter { $0.id != t.id && name($0.id) == name(t.id) } + docs.filter { $0.id != t.id && name($0.id) != name(t.id) }
        let from = lib.view
        Task { @MainActor in
            let hit = await Task.detached(priority: .userInitiated) { () -> (String, Int)? in
                for it in order { if let p = SearchText.get(it.url).pages.firstIndex(of: t.page) { return (it.id, p) } }
                return nil
            }.value
            guard !self.gone, lib.view == from else { return }       // (you went somewhere else meanwhile)
            if let (id, p) = hit { Jump.pending = (id, p, nil); lib.openDoc(id) }
            else if let it = lib.items[t.id] ?? docs.first(where: { name($0.id) == name(t.id) }) { lib.openDoc(it.id); UIState.shared.say("That page was deleted") }
            else { UIState.shared.say("That notebook isn't in your library any more") }
        }
    }

    // MARK: units
    struct UnitCalc: Identifiable { let id = UUID(); var text: String; var page: Int; var x: Double; var y: Double }
    /// Opens the calculator, with the selected writing read into it.
    func openUnits() {
        guard let s = sel else {
            let c = canvas?.visibleCenter(page: cp)
            withAnimation(.snappy) { units = UnitCalc(text: "", page: cp, x: c?.x ?? 300, y: c?.y ?? 300) }; return
        }
        let u = unit(s.page)
        var at = UnitCalc(text: "", page: s.page, x: s.box[2] + 12 / u, y: s.box[1])
        if at.x > Double(Ink.PW) - 120 / u { at.x = s.box[0]; at.y = s.box[3] + 8 / u }
        let typed = selObjects.compactMap { $0.kind == "text" ? $0.text : nil }.joined(separator: " ")
        Task { @MainActor in
            at.text = typed.isEmpty ? (await readSel() ?? "").replacingOccurrences(of: "\n", with: " ") : typed
            withAnimation(.snappy) { units = at }
        }
    }
    func putUnits(_ t: String) {
        guard let c = units, c.page < nb.pages.count else { return }
        let before = snap(c.page), u = unit(c.page), size = 18 / u, W = Double(Ink.PW), w = min(W, max(120, Double(t.count) * 11) / u)
        // all of it on the page (a long answer beside the margin ran off the edge, one under the last line off the bottom)
        var o = PageObject(kind: "text", x: Geo.clamp(c.x, 0, W - w), y: c.y, w: w, h: size * 1.35, text: t, size: size, color: self.t.pen.color)
        o.h = ObjectDraw.textHeight(o); o.y = Geo.clamp(c.y, 0, max(0, nb.pages[c.page].height - o.h))
        nb.pages[c.page].images.append(o)
        push(c.page, before, "Added answer"); canvas?.refresh(c.page)
    }
}

/// Type or fix the sum, see the answer with its units.
struct UnitCard: View {
    @ObservedObject var ed: EditorController
    @State var text: String
    @State private var toUnit: String?
    @FocusState private var typing: Bool
    var sum: String { toUnit.map { text.components(separatedBy: " to ")[0] + " to " + $0 } ?? text }
    /// Units worth offering for this answer.
    static func offers(_ a: String) -> [String] {
        let l = [["Pa", "kPa", "MPa", "GPa", "psi", "ksi"], ["N", "kN", "lbf", "kip"], ["mm", "cm", "m", "in", "ft"], ["J", "kJ", "N·m", "ft-lb", "kcal"], ["W", "kW", "hp"], ["m/s", "km/h", "mph", "ft/s"],
                 ["mm²", "cm²", "m²", "in²"], ["mm³", "L", "m³", "in³"], ["g", "kg", "lb", "slug"], ["s", "min", "h"], ["rad/s", "rpm", "Hz"], ["K", "°C", "°F"]]
        let u = a.split(separator: " ").dropFirst().joined(separator: " ")
        return l.first { $0.contains(u) } ?? []
    }
    var body: some View {
        let r = Units.solve(sum)
        let plain = (try? Units.solve(text).get())?.main ?? ""
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("4.5 kN / 12 mm²", text: $text).font(.title3.monospacedDigit()).textFieldStyle(.plain).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($typing).padding(.horizontal, 12).padding(.vertical, 8).fieldBG()
                    .onChange(of: text) { toUnit = nil }
                Button { withAnimation(.snappy) { ed.units = nil } } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary).frame(width: 34, height: 34).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Close")
            }
            switch r {
            case .success(let a):
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("= " + a.main).font(.title2.weight(.semibold)).textSelection(.enabled)
                    Text(a.also.joined(separator: "   ")).font(.subheadline).foregroundStyle(.secondary)
                }
                if let n = a.note { Text(n).font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: 8) {
                    ForEach(Self.offers(plain), id: \.self) { u in Button(u) { toUnit = u }.buttonStyle(.bordered).tint(toUnit == u ? .accentColor : .secondary) }
                    Spacer(minLength: 12)
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = a.main; UIState.shared.say("Copied") }.buttonStyle(.bordered).labelStyle(.iconOnly)
                    Button("Add to page") { ed.putUnits("= " + a.main); withAnimation(.snappy) { ed.units = nil } }.buttonStyle(.borderedProminent)
                }
                .controlSize(.small)
            case .failure(let f):
                Text(text.isEmpty ? "Type a sum with its units" : f.why).font(.subheadline).foregroundStyle(text.isEmpty ? Color.secondary : Color.orange)
            }
        }
        .padding(14).frame(width: 540)
        .surface(in: RoundedRectangle(cornerRadius: UIK.panel, style: .continuous))
        .onAppear { if text.isEmpty { typing = true } }
    }
}

/// Pick a notebook, then one of its pages.
struct LinkPicker: View {
    @ObservedObject var ed: EditorController
    let done: () -> Void
    @EnvironmentObject var lib: Library
    @State private var q = ""
    var books: [Item] {
        let n = q.trimmingCharacters(in: .whitespaces).lowercased()
        return lib.items.values.filter { ($0.type == .notebook || $0.type == .pdf) && $0.id != ed.itemID && !Locks.blocked($0.id) && (n.isEmpty || $0.name.lowercased().contains(n)) }
            .sorted { $0.modified > $1.modified }
    }
    var body: some View {
        NavigationStack {
            List {
                NavigationLink { PageChoice(id: ed.itemID, name: "This notebook", pages: ed.nb.pages.map(\.id)) { p in ed.linkSel(to: ed.itemID, page: p); done() } } label: { Label("This notebook", systemImage: "book.closed") }
                Section("Library") {
                    ForEach(books) { it in
                        NavigationLink { PageChoice(id: it.id, name: it.name, pages: nil) { p in ed.linkSel(to: it.id, page: p); done() } } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.name).lineLimit(1)
                                let w = lib.path(it.parent).map(\.name).joined(separator: " › ")
                                if !w.isEmpty { Text(w).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                    }
                }
            }
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search notebooks")
            .navigationTitle("Link to").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: done) } }
        }
    }
    struct PageChoice: View {
        let id: String, name: String
        @State var pages: [String]?
        let pick: (String) -> Void
        @State private var titles: [String: String] = [:]
        var body: some View {
            List {
                ForEach(Array((pages ?? []).enumerated()), id: \.element) { i, p in
                    Button { pick(p) } label: { HStack { Text("Page \(i + 1)").foregroundStyle(Color.primary); Spacer(); Text(titles[p] ?? "").foregroundStyle(.secondary).lineLimit(1) } }
                }
            }
            .overlay { if pages == nil { ProgressView() } }
            .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
            .task {
                guard let u = Library.shared.items[id]?.url else { return }
                // the page's AI title, or its first line of writing
                let r = await Task.detached { () -> ([String], [String: String]) in
                    var t: [String: String] = [:]
                    for l in SearchText.lines(u).sorted(by: { $0.y < $1.y }) where t[l.page] == nil && l.text.count > 2 { t[l.page] = l.text }
                    for (k, p) in Brain.load(u)?.pages ?? [:] where !p.title.isEmpty { t[k] = p.title }
                    return (SearchText.get(u).pages, t)
                }.value
                if pages == nil { pages = r.0 }; titles = r.1
            }
        }
    }
}
