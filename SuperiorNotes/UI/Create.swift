import SwiftUI

/// A choice shown as a picture with a word under it; the picked one has a blue edge.
struct PickTile<P: View>: View {
    let label: String
    let on: Bool
    var wide: CGFloat = 84
    let act: () -> Void
    @ViewBuilder let picture: P
    var body: some View {
        Button(action: act) {
            VStack(spacing: 6) {
                picture
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(on ? Color.accentColor : .clear, lineWidth: 2.5).padding(-3))
                Text(label).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(on ? Color.accentColor : Color.primary)
            }
            .frame(width: wide).padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}
struct IconTile: View {
    let label: String, icon: String
    let on: Bool
    let act: () -> Void
    var body: some View {
        PickTile(label: label, on: on, act: act) {
            Image(systemName: icon).font(.system(size: 22, weight: .medium)).foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 72, height: 56).background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }
}
/// A row of choices that runs to the card's edges and scrolls sideways.
struct TileRow<C: View>: View {
    @ViewBuilder let content: C
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(alignment: .top, spacing: 8) { content } }
            .contentMargins(.horizontal, 14, for: .scrollContent).listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }
}

/// Folder colours, and the wheel for any other.
struct FolderColors: View {
    @Binding var color: String
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Folder.colors, id: \.0) { c in
                Button { color = c.0 } label: { Swatch(hex: c.1, on: Folder.hex(color).lowercased() == c.1).frame(maxWidth: .infinity) }.buttonStyle(.plain).accessibilityLabel(c.0.capitalized)
            }
            ColorPicker("Any colour", selection: Binding(get: { Color(hex: Folder.hex(color)) }, set: { color = UIColor($0).hexString }), supportsOpacity: false).labelsHidden().frame(maxWidth: .infinity)
        }
    }
}

struct NewNotebookDialog: View {
    let parent: String?
    /// Set before opening it: the notebook to start from.
    @MainActor static var from: String?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var name = ""
    @State private var start: Starter = .blank
    @State private var copy: String?            // starts as a copy of this notebook
    @State private var paper = "eng"
    @State private var size = "letter"
    @State private var count = 1
    @State private var place: String?
    @State private var cover = "none"
    @State private var color = "blue"
    @State private var shot: UIImage?
    @State private var ideas: [String] = []

    var sz: PaperSize { PaperSize.all.first { $0.id == size } ?? PaperSize.all[0] }
    var board: Bool { start == .board && copy == nil }
    var shown: String { let n = name.trimmingCharacters(in: .whitespaces); return n.isEmpty ? (board ? "Untitled whiteboard" : "Untitled notebook") : n }
    var coverKind: String? { cover == "none" || board || copy != nil ? nil : Starter.cover(cover, Folder.hex(color)) }
    var templates: [Item] { return set.t.templates.compactMap { lib.items[$0] }.filter { !Locks.blocked($0.id) } }
    var places: [(id: String, name: String)] {
        lib.items.values.filter { $0.type == .folder || $0.type == .group }.map { ($0.id, lib.path($0.id).map(\.name).joined(separator: " › ")) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    var body: some View {
        CreateSheet(title: "New Notebook", action: "Create", name: $name, placeholder: shown, ideas: ideas, cancel: { ui.modal = nil }, done: create) {
            preview
        } content: {
            Section {
                TileRow {
                    ForEach(Starter.allCases) { k in IconTile(label: k.name, icon: k.icon, on: copy == nil && start == k) { pick(k) } }
                    ForEach(templates) { t in
                        PickTile(label: t.name, on: copy == t.id) { copy = t.id } picture: {
                            DocThumb(item: t, height: 56).frame(width: 72, height: 56).background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .contextMenu { Button("Remove from templates", systemImage: "trash", role: .destructive) { if copy == t.id { copy = nil }; lib.toggleTemplate(t.id) } }
                    }
                }
            } header: { Text("Start with") } footer: {
                Text(copy.flatMap { lib.items[$0] }.map { "A copy of \($0.name)" } ?? (start == .blank && templates.isEmpty ? "Hold any notebook in the library to use it as a template here" : start.about))
            }
            if !board && copy == nil {
                Section("Cover") {
                    TileRow {
                        PickTile(label: "None", on: cover == "none", wide: 64) { cover = "none" } picture: {
                            Image(systemName: "nosign").foregroundStyle(.secondary).frame(width: 46, height: 60).background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        ForEach(Starter.covers, id: \.0) { c in
                            PickTile(label: c.1, on: cover == c.0, wide: 64) { cover = c.0 } picture: {
                                PaperSwatch(kind: Starter.cover(c.0, Folder.hex(color))).id(color).frame(width: 46, height: 60).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                    if cover != "none" { FolderColors(color: $color) }
                }
                Section("Paper") { PaperPicker(paper: $paper).padding(.vertical, 4) }
            }
            Section {
                if !board && copy == nil {
                    Picker("Page size", selection: $size) { ForEach(PaperSize.all) { s in Text("\(s.name) · \(s.detail)").tag(s.id) } }.pickerStyle(.menu)
                    if start.count != nil {
                        Stepper(value: $count, in: 1...100) { HStack { Text(start == .homework ? "Problems" : start == .log ? "Entries" : start == .week ? "Weeks" : "Pages"); Spacer(); Text("\(count)").foregroundStyle(.secondary).monospacedDigit() } }
                    }
                }
                Picker("Put it in", selection: $place) {
                    Text("Library").tag(String?.none)
                    ForEach(places, id: \.id) { Text($0.name).tag(String?.some($0.id)) }
                }
                .pickerStyle(.menu)
            }
        }
        .onAppear {
            place = parent; paper = lib.folderPaper(parent) ?? set.t.lastPaper; size = set.t.lastSize
            color = parent.flatMap { lib.items[$0] }.map { lib.groupColor($0) } ?? "blue"
            if let f = Self.from { copy = f; Self.from = nil }
            suggest()
        }
        .onChange(of: place) { suggest() }
        .task(id: "\(shown)|\(start)|\(copy ?? "")|\(paper)|\(size)|\(cover)|\(color)|\(count)") { await draw() }
    }
    func pick(_ k: Starter) {
        copy = nil; start = k; count = k.count ?? 1
        if let p = k.paper, lib.folderPaper(place) == nil { paper = p }
    }
    /// The first page as it will be.
    var preview: some View {
        let r = CGFloat(board ? 600 : sz.h) / Ink.PW, tall = r > 1.26
        return Group {
            if let id = copy, let it = lib.items[id] { DocThumb(item: it, height: 116) }
            else if let shot { Image(uiImage: shot).resizable().frame(width: tall ? 116 / r : 92, height: tall ? 116 : 92 * r) }
            else { Color.white.frame(width: 90, height: 116) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)).shadow(color: .black.opacity(0.3), radius: 6, y: 3)
    }
    func draw() async {
        guard copy == nil else { return }
        try? await Task.sleep(for: .milliseconds(60)); if Task.isCancelled { return }
        let nb = start.make(name: shown, paper: paper, h: sz.h, booklet: sz.booklet, count: count, cover: coverKind)
        shot = PageRenderer.image(page: nb.pages[0], nb: nb, pkg: lib.root, width: 276)
    }
    func suggest() {
        let near = lib.items.values.filter { $0.parent == place && $0.isDoc }.sorted { $0.created > $1.created }.map(\.name)
        ideas = Starter.next(after: near, most: 2) + ["Notes " + Date().formatted(.dateTime.month(.abbreviated).day())]
    }
    func create() {
        if !board && copy == nil { if lib.folderPaper(place) == nil { set.t.lastPaper = paper }; set.t.lastSize = size }
        let id = copy.map { lib.newFrom($0, shown, in: place) } ?? lib.newNotebook(shown, in: place, start, paper: paper, size: sz, count: count, cover: coverKind)
        ui.modal = nil
        if let id { lib.openDoc(id) } else { ui.say("Couldn't make that notebook") }
    }
}

struct FolderDialog: View {
    let type: ItemType
    let parent: String?
    let edit: String?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var name = ""
    @State private var color = "blue"
    @State private var sym = "none"
    @State private var choose = "0"
    @State private var paper = "eng"
    @State private var picked: Set<String> = []
    @State private var starts: [StartItem] = []
    @State private var setName = ""
    @State private var covers = false
    @State private var link = ""
    @State private var allSymbols = false

    var isGroup: Bool { type == .group }
    var sets: [(String, String, [StartItem])] { isGroup ? StartItem.groupSets : StartItem.folderSets }
    /// What's already in this folder that could go into the new one.
    var candidates: [Item] {
        lib.items.values.filter { $0.parent == parent && $0.type != .folder && (!isGroup || $0.type != .group) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        CreateSheet(title: edit != nil ? "Customize" : isGroup ? "New Group" : "New Folder", action: edit != nil ? "Done" : "Create",
                    name: $name, placeholder: isGroup ? "Untitled group" : "Untitled folder", cancel: { ui.modal = nil }, done: save) {
            preview
        } content: {
            if edit == nil { inside }
            Section("Colour") { FolderColors(color: $color) }
            Section("Symbol") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                    ForEach(allSymbols ? Folder.symbols : Array(Folder.symbols.prefix(17)), id: \.self) { s in
                        Button { sym = s } label: { symbol(sym == s) { if s == "none" { Image(systemName: "nosign") } else { Ic(name: s, size: 18) } } }.buttonStyle(.plain).accessibilityLabel(s)
                    }
                    if !allSymbols { Button { withAnimation(.snappy) { allSymbols = true } } label: { symbol(false) { Image(systemName: "ellipsis") } }.buttonStyle(.plain).accessibilityLabel("More symbols") }
                }
                .padding(.vertical, 4)
            }
            Section("Paper for new notebooks") {
                Picker("Paper", selection: $choose) {
                    Text(parent != nil && lib.folderPaper(parent) != nil ? "Same as parent" : "Last used").tag("0")
                    Text("Choose").tag("1")
                }
                .pickerStyle(.segmented)
                if choose == "1" { PaperPicker(paper: $paper).padding(.vertical, 4) }
            }
        }
        .onAppear(perform: load)
    }
    func symbol<V: View>(_ on: Bool, @ViewBuilder _ v: () -> V) -> some View {
        v().frame(maxWidth: .infinity).frame(height: 40).foregroundStyle(on ? Color.white : Color.primary)
            .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// What it starts with.
    @ViewBuilder var inside: some View {
        Section {
            TileRow { ForEach(sets, id: \.0) { s in IconTile(label: s.0, icon: s.1, on: setName == s.0) { withAnimation(.snappy) { setName = s.0; starts = s.2.map { StartItem(name: $0.name, kind: $0.kind, group: $0.group) } } } } }
            ForEach($starts) { $s in
                HStack(spacing: 12) {
                    Menu {
                        if !isGroup { Button("Group", systemImage: Icon.sf("group")) { s.group = true } }
                        ForEach(Starter.allCases) { k in Button(k.name, systemImage: k.icon) { s.kind = k; s.group = false } }
                    } label: {
                        HStack(spacing: 4) { Image(systemName: s.group ? Icon.sf("group") : s.kind.icon).frame(width: 24); Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)) }
                            .foregroundStyle(Color.accentColor).frame(height: 36).contentShape(Rectangle())
                    }
                    .accessibilityLabel("What \(s.name) starts as")
                    TextField("Name", text: $s.name)
                    Button { withAnimation(.snappy) { starts.removeAll { $0.id == s.id }; setName = "" } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red).frame(width: 36, height: 36).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Remove \(s.name)")
                }
            }
            HStack(spacing: 18) {
                Button("Add notebook", systemImage: "plus") { withAnimation(.snappy) { starts.append(StartItem(name: Starter.next(after: starts.reversed().map(\.name), most: 1).first ?? "Notebook \(starts.count + 1)")); setName = "" } }
                if !isGroup { Button("Add group", systemImage: Icon.sf("group")) { withAnimation(.snappy) { starts.append(StartItem(name: "Group \(starts.filter(\.group).count + 1)", group: true)); setName = "" } } }
            }
            .buttonStyle(.borderless)
            if starts.contains(where: { !$0.group && $0.kind != .board }) { Toggle("Covers in this colour", isOn: $covers) }
        } header: { Text("Starts with") }
        if !candidates.isEmpty {
            Section {
                DisclosureGroup(isExpanded: Binding(get: { !picked.isEmpty || open }, set: { open = $0; if !$0 { picked = [] } })) {
                    ForEach(candidates) { it in
                        Button { if picked.contains(it.id) { picked.remove(it.id) } else { picked.insert(it.id); open = true } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: Icon.sf(it.type.rawValue)).frame(width: 24).foregroundStyle(.secondary)
                                Text(it.name).foregroundStyle(Color.primary)
                                Spacer()
                                Image(systemName: picked.contains(it.id) ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(picked.contains(it.id) ? Color.accentColor : Color.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } label: { HStack { Text("Move notebooks in"); Spacer(); if !picked.isEmpty { Text("\(picked.count)").foregroundStyle(.secondary) } } }
            }
        }
        if isGroup {
            Section { TextField("Its website (optional)", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() } footer: { Text("A class page or shared folder, kept as a tab in the group") }
        }
    }
    @State private var open = false

    func load() {
        if let e = edit, let it = lib.items[e] {
            name = it.name; sym = it.symbol ?? "none"
            color = it.color ?? (isGroup ? it.parent.flatMap { lib.items[$0]?.color } ?? "blue" : "blue")
            if let p = it.paper { choose = "1"; paper = p }
        } else {
            if isGroup { picked = ui.groupPick; ui.groupPick = [] }
            color = isGroup ? (parent.flatMap { lib.items[$0]?.color } ?? "blue") : "blue"
            paper = lib.folderPaper(parent) ?? set.t.lastPaper
            // picked notebooks are enough to start with; otherwise a group opens with one
            let s = isGroup && picked.isEmpty ? sets[0] : sets.first { $0.2.isEmpty } ?? sets[0]
            setName = s.0; starts = s.2
        }
        allSymbols = Folder.symbols.firstIndex(of: sym).map { $0 > 16 } ?? false
    }

    @ViewBuilder var preview: some View {
        if isGroup {
            let fake = Item(id: edit ?? "_new", type: .group, name: name, parent: parent, url: lib.root, created: Date(), modified: Date(), color: color, symbol: sym == "none" ? nil : sym)
            GroupArt(group: fake).scaleEffect(0.8)
        } else { FolderArt(color: color, symbol: sym).scaleEffect(0.8) }
    }

    func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        let nm = n.isEmpty ? (isGroup ? "Untitled group" : "Untitled folder") : n
        let m = FolderMeta(type: isGroup ? "group" : "folder", color: color, symbol: sym == "none" ? nil : sym, paper: choose == "1" ? paper : nil)
        ui.modal = nil
        if let e = edit {
            var id = e
            if let it = lib.items[e], nm != it.name, let nid = lib.rename(e, to: nm) { id = nid }
            lib.setMeta(id, m); return
        }
        let id = lib.newFolder(nm, in: parent, meta: m), here = candidates.map(\.id)
        // (picked from search, they can be in other folders: those come too)
        let moving = here.filter(picked.contains) + picked.subtracting(here).filter { lib.items[$0] != nil }.sorted()
        for s in starts {
            let t = s.name.trimmingCharacters(in: .whitespaces), what = t.isEmpty ? (s.group ? "Untitled group" : "Untitled notebook") : t
            if s.group { _ = lib.newFolder(what, in: id, meta: FolderMeta(type: "group", color: color)) }
            else { _ = lib.newNotebook(what, in: id, s.kind, paper: choose == "1" ? paper : s.kind.paper, cover: covers && s.kind != .board ? Starter.cover("band", Folder.hex(color)) : nil) }
        }
        for p in moving { lib.move(p, to: id) }
        var u = link.trimmingCharacters(in: .whitespaces)
        if isGroup, !u.isEmpty { if !u.contains("://") { u = "https://" + u }; _ = lib.newLink(URL(string: u)?.host() ?? "Website", url: u, note: nil, in: id) }
        ui.picked = []; ui.picking = false
        if isGroup, !(starts.isEmpty && moving.isEmpty) { lib.openGroup(id) }
    }
}
