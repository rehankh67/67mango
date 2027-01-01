import SwiftUI
import UniformTypeIdentifiers

/// Dragging tabs: hold a tab and drag it. Drop it on another tab to put it there (and in that tab's group, or out
/// of its group), on a group's name to put it in that group, on the side-window button or the right of the page
/// to open it in the side window, or anywhere else on the page to close it.
enum TabDrag {
    static let prefix = "sn-tab:"
    nonisolated(unsafe) static var started = Date.distantPast
    static func provider(_ id: String) -> NSItemProvider { started = Date(); return NSItemProvider(object: (prefix + id) as NSString) }
    static var recent: Bool { Date().timeIntervalSince(started) < 120 }
    /// Reads the dropped tab's id (ignores any other text dropped here) and acts on it.
    static func read(_ info: DropInfo, _ act: @escaping @MainActor (String) -> Void) -> Bool {
        info.readText { s in if s.hasPrefix(prefix) { act(String(s.dropFirst(prefix.count))) } }
    }
}

extension DropInfo {
    /// Hands the dropped text over on the main thread. False when no text was dropped.
    func readText(_ act: @escaping @MainActor (String) -> Void) -> Bool {
        guard let p = itemProviders(for: [.plainText]).first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String else { return }
            Task { @MainActor in act(s) }
        }
        return true
    }
}

/// What a dropped tab does.
@MainActor
enum TabActions {
    /// The dragged notebook moved into (or out of) a group: its id changes, the tab follows.
    static func move(_ id: String, to pid: String?, lib: Library) -> String {
        lib.move(id, to: pid) ?? id
    }
    static func group(of id: String, _ lib: Library) -> Item? {
        lib.items[id]?.parent.flatMap { lib.items[$0] }.flatMap { $0.type == .group ? $0 : nil }
    }
    /// Puts the dragged tab just before `target`, in the same group as it.
    static func drop(_ dragged: String, on target: String, lib: Library) {
        guard dragged != target, lib.items[dragged] != nil, lib.items[target] != nil else { return }
        var id = dragged
        let tg = group(of: target, lib), dg = group(of: dragged, lib)
        if let tg, dg?.id != tg.id { id = move(dragged, to: tg.id, lib: lib) }
        else if tg == nil, let dg { id = move(dragged, to: dg.parent, lib: lib) }
        var tabs = lib.tabs
        tabs.removeAll { $0 == id }
        if let i = tabs.firstIndex(of: target) { tabs.insert(id, at: i) } else { tabs.append(id) }
        lib.tabs = tabs
    }
    /// Into a group (after its other tabs).
    static func drop(_ dragged: String, into g: Item, lib: Library) {
        guard lib.items[dragged] != nil else { return }
        let id = group(of: dragged, lib)?.id == g.id ? dragged : move(dragged, to: g.id, lib: lib)
        var tabs = lib.tabs
        tabs.removeAll { $0 == id }
        if let i = tabs.lastIndex(where: { lib.items[$0]?.parent == g.id }) { tabs.insert(id, at: i + 1) } else { tabs.append(id) }
        lib.tabs = tabs
    }
    /// Closes every tab in the group at once (Undo puts them back where they were).
    static func closeGroup(_ g: Item, active: String?, lib: Library) {
        let before = lib.tabs
        let mine = Set(lib.kids(g.id).map(\.id))
        guard before.contains(where: mine.contains) else { return }
        let wasActive = active.flatMap { mine.contains($0) ? $0 : nil }
        lib.tabs.removeAll { mine.contains($0) }
        if let sp = lib.split, mine.contains(sp) { lib.split = nil }
        if wasActive != nil { if let next = lib.tabs.last { lib.go(.doc(next)) } else { lib.go(.library(lib.lastFolder)) } }
        UIState.shared.say("Closed \(g.name)", action: ("Undo", {
            lib.tabs = before.filter { lib.items[$0] != nil }
            if let a = wasActive { lib.go(.doc(a)) }
        }))
    }
    static func side(_ id: String, lib: Library) {
        // the notebook on the main screen can't also be written on in the side window: show another tab here
        if case .doc(let cur) = lib.view, cur == id, let other = lib.tabs.first(where: { $0 != id }) { lib.go(.doc(other)) }
        lib.openSplit(id)
    }
    static func close(_ id: String, lib: Library) {
        guard let i = lib.tabs.firstIndex(of: id) else { return }
        let wasOpen: Bool = { if case .doc(let cur) = lib.view { return cur == id }; return false }()
        let name = lib.items[id]?.name ?? "Tab"
        lib.closeTab(id)
        UIState.shared.say("Closed \(name)", action: ("Undo", {
            if !lib.tabs.contains(id) { lib.tabs.insert(id, at: min(i, lib.tabs.count)) }
            if wasOpen { lib.go(.doc(id)) }
        }))
    }
}

/// Drop target for a dragged tab.
struct TabDrop: DropDelegate {
    var over: Binding<Bool>? = nil
    let act: @MainActor (String) -> Void
    var pages: (@MainActor ([String]) -> Void)? = nil     // pages dragged out of the index land here too
    func validateDrop(info: DropInfo) -> Bool { (TabDrag.recent || (pages != nil && PageDrag.recent)) && info.hasItemsConforming(to: [.plainText]) }
    func dropEntered(info: DropInfo) { over?.wrappedValue = true }
    func dropExited(info: DropInfo) { over?.wrappedValue = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: pages != nil && PageDrag.recent ? .copy : .move) }
    func performDrop(info: DropInfo) -> Bool {
        over?.wrappedValue = false
        let pre = TabDrag.prefix, act = self.act, pages = self.pages
        return info.readText { s in
            if s.hasPrefix(pre) { act(String(s.dropFirst(pre.count))) }
            else if let pages { let ids = PageDrag.ids(s); if !ids.isEmpty { pages(ids) } }
        }
    }
}

/// The page under a dragged tab: left of the line closes it, right of it opens it in the side window.
struct DocTabDrop: DropDelegate {
    @Binding var zone: String?
    let width: CGFloat
    let lib: Library
    func which(_ info: DropInfo) -> String { info.location.x > width * 0.62 ? "side" : "close" }
    func validateDrop(info: DropInfo) -> Bool { TabDrag.recent && info.hasItemsConforming(to: [.plainText]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { let z = which(info); if zone != z { zone = z }; return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { zone = nil }
    func performDrop(info: DropInfo) -> Bool {
        let z = which(info); zone = nil
        return TabDrag.read(info) { id in if z == "side" { TabActions.side(id, lib: lib) } else { TabActions.close(id, lib: lib) } }
    }
}

/// What a dragged tab will do where it is over the page.
struct DocDropZones: View {
    let zone: String?
    var body: some View {
        if let zone {
            GeometryReader { g in
                HStack(spacing: 12) {
                    pane("Close tab", "xmark", on: zone == "close").frame(width: max(0, g.size.width * 0.62 - 22))
                    pane("Side window", "sidebar.right", on: zone == "side")
                }
                .padding(16).padding(.top, 60)
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
    func pane(_ t: String, _ sf: String, on: Bool) -> some View {
        RoundedRectangle(cornerRadius: UIK.panel, style: .continuous)
            .fill(on ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
            .overlay(RoundedRectangle(cornerRadius: UIK.panel, style: .continuous).strokeBorder(on ? Color.accentColor : Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
            .overlay(Label(t, systemImage: sf).font(.system(size: 17, weight: .semibold)).foregroundStyle(on ? Color.accentColor : Color.secondary))
    }
}

/// The glass tab bar: library button, open documents, and group clusters with a coloured label.
struct TabBar: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal

    private var active: String? { if case .doc(let id) = lib.view { return id }; return nil }
    /// Where a notebook made from the tab bar goes: with the one you're in, else the folder you were last in.
    /// (One at the top of the library has no folder: the new one goes to the top too, not to the folder visited last.)
    private var newHome: String? { if let a = active.flatMap({ lib.items[$0] }) { return a.parent }; return lib.lastFolder }
    @Namespace private var hl     // one highlight that slides from tab to tab
    @State private var sideOver = false

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button { lib.go(.library(lib.lastFolder)) } label: {
                    Image(systemName: "square.grid.2x2").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                }
                .appButton(circle: true).accessibilityLabel("Library")

                ScrollViewReader { sp in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) {
                            ForEach(clusters(), id: \.key) { c in
                                if let g = c.group { GroupCluster(group: g, members: c.items, active: active, hl: hl) }
                                else if let it = c.items.first { DocTab(item: it, on: it.id == active || it.id == lib.split, hl: hl) }
                            }
                            // a new notebook beside the one you're in (hold for a whiteboard or the full options)
                            Menu {
                                Button("New notebook…", systemImage: Icon.sf("notebook")) { ui.modal = .newNotebook(parent: newHome) }
                                Button("New whiteboard", systemImage: "rectangle.on.rectangle.angled") { if let id = lib.newBoard("Untitled whiteboard", in: newHome) { lib.openDoc(id) } }
                            } label: {
                                Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.secondary).frame(width: 36, height: 40)
                            } primaryAction: {
                                let name = "Notes " + Date().formatted(.dateTime.month(.abbreviated).day())
                                if let id = lib.newNotebook(name, in: newHome, paper: nil, size: Settings.shared.t.lastSize) { lib.openDoc(id) }
                            }
                            .accessibilityLabel("New notebook")
                        }
                        .padding(.vertical, 4)
                        .animation(Motion.panel, value: active)
                    }
                    // tabs scroll inside the capsule's rounded ends instead of poking out of a square box
                    // room past the first and last tab so they never sit flush against the capsule's ends
                    .contentMargins(.leading, 16, for: .scrollContent)
                    .contentMargins(.trailing, 16, for: .scrollContent)
                    // tabs fade out toward the ends instead of being cut off mid-word by the capsule's edge
                    .mask {
                        HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 18)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 18)
                        }
                    }
                    .scrollClipDisabled(false)
                    .onChange(of: active) { if let a = active { withAnimation(.snappy) { sp.scrollTo(a, anchor: .center) } } }
                    .onAppear { if let a = active { sp.scrollTo(a, anchor: .center) } }
                }
                .frame(height: 48)
                .clipShape(Capsule())
                .contentShape(Capsule())
                .surface(in: Capsule())

                ReportButton(size: 44).glass(Circle())
                Button { withAnimation(Motion.panel) { ui.peek.toggle() } } label: {
                    Image(systemName: "sidebar.right").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                        .foregroundStyle(ui.peek || sideOver ? Color.accentColor : .primary)
                }
                .appButton(circle: true).accessibilityLabel("Side window")
                .scaleEffect(sideOver ? 1.15 : 1).animation(.snappy, value: sideOver)
                .onDrop(of: [.plainText], delegate: TabDrop(over: $sideOver) { id in TabActions.side(id, lib: lib) })
            }
        }
    }

    struct Cluster { let key: String; let group: Item?; let items: [Item] }
    private func clusters() -> [Cluster] {
        let docs = lib.tabs.compactMap { lib.items[$0] }
        var done = Set<String>(), out: [Cluster] = []
        for it in docs where !done.contains(it.id) {
            if let p = it.parent.flatMap({ lib.items[$0] }), p.type == .group {
                let mem = docs.filter { $0.parent == p.id }
                mem.forEach { done.insert($0.id) }
                out.append(Cluster(key: "g" + p.id, group: p, items: mem))
            } else { done.insert(it.id); out.append(Cluster(key: it.id, group: nil, items: [it])) }
        }
        return out
    }
}

struct DocTab: View {
    let item: Item
    let on: Bool
    var hl: Namespace.ID? = nil
    @EnvironmentObject var lib: Library
    @Environment(\.pal) var pal
    @State private var over = false          // a dragged tab is over this one: it'll land here
    var body: some View {
        HStack(spacing: 0) {
            if over { Capsule().fill(Color.accentColor).frame(width: 3, height: 28).transition(.opacity) }
            Button { if !on { lib.openAny(item.id) } } label: {
                HStack(spacing: 7) {
                    Ic(name: item.type.rawValue, size: 15)
                    Text(item.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.tail).frame(maxWidth: ["short": 90, "long": 260][Settings.shared.t.tabName] ?? 160, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .padding(.leading, 14).padding(.trailing, 2).frame(height: 40)
            }
            .buttonStyle(.plain)
            Button { lib.closeTab(item.id) } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.secondary).frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .opacity(on ? 1 : 0)
            .disabled(!on)
            .padding(.trailing, 3)
        }
        .background {
            if on {
                // the open tab's highlight slides over from the last one instead of blinking off and on
                if let hl, item.id != lib.split { Capsule().fill(.fill.secondary).frame(height: 40).matchedGeometryEffect(id: "tab", in: hl) }
                else { Capsule().fill(.fill.secondary).frame(height: 40) }
            }
        }
        .contentShape(.contextMenuPreview, Capsule())
        .id(item.id)
        .contentShape(.dragPreview, Capsule())
        .onDrag { TabDrag.provider(item.id) }
        .onDrop(of: [.plainText], delegate: TabDrop(over: $over, act: { id in withAnimation(.snappy) { TabActions.drop(id, on: item.id, lib: lib) } },
                                                    pages: { _ in if let src = PageDrag.pkg { PageTransfer.copy(PageDrag.pages, from: src, to: item.id) } }))
        .animation(.snappy(duration: 0.15), value: over)
        .contextMenu {
            AIMenu(item: item)
            Button("Open in side window", systemImage: "sidebar.right") { TabActions.side(item.id, lib: lib) }
            // groups: the ones in your tabs, or out of the one it's in
            let mine = TabActions.group(of: item.id, lib)
            let groups = Array(Set(lib.tabs.compactMap { TabActions.group(of: $0, lib) }.map(\.id))).compactMap { lib.items[$0] }.filter { $0.id != mine?.id }.sorted { $0.name < $1.name }
            if !groups.isEmpty {
                Menu("Move to group", systemImage: Icon.sf("group")) {
                    ForEach(groups) { g in
                        Button { withAnimation(.snappy) { TabActions.drop(item.id, into: g, lib: lib) } } label: { Label { Text(g.name) } icon: { GroupDot(hex: lib.groupColor(g)) } }
                    }
                }
            }
            if let g = mine { Button("Take out of \(g.name)", systemImage: "rectangle.portrait.and.arrow.right") { _ = TabActions.move(item.id, to: g.parent, lib: lib) } }
            Button("Show in library", systemImage: "folder") { lib.go(.library(item.parent)) }
            Divider()
            Button("Close tab", systemImage: "xmark") { lib.closeTab(item.id) }
        }
    }
}

struct GroupCluster: View {
    let group: Item
    let members: [Item]
    let active: String?
    var hl: Namespace.ID? = nil
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var importing = false
    @State private var adding = false
    @State private var over = false
    @State private var overAll = false      // a tab dragged anywhere over the group (not just its name)
    @State private var panel = false

    var body: some View {
        let gc = Color(hex: lib.groupColor(group))
        let col = lib.collapsed.contains(group.id)
        let shown = col ? members.filter { $0.id == active } : members
        HStack(spacing: 2) {
            // the group's name opens its panel: everything in it, add to it, change it
            Button { panel = true } label: {
                HStack(spacing: 5) {
                    Ic(name: group.symbol ?? "group", size: 14, weight: .bold)
                    Text(group.name).font(.system(size: 12, weight: .bold)).lineLimit(1).frame(maxWidth: 84, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    if col {
                        Text("\(members.count)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18).background(gc, in: Capsule())
                    }
                }
                .foregroundStyle(gc.mix(with: pal.dark ? .white : .black, by: pal.dark ? 0.28 : 0.25))
                .padding(.horizontal, 8).frame(height: 38)
            }
            .buttonStyle(.plain)
            .background(over ? Color.accentColor.opacity(0.25) : .clear, in: Capsule())
            .contentShape(.contextMenuPreview, Capsule())
            .onDrop(of: [.plainText], delegate: TabDrop(over: $over, act: { id in withAnimation(.snappy) { TabActions.drop(id, into: group, lib: lib) } },
                                                        pages: { _ in if let src = PageDrag.pkg, let first = members.first(where: { $0.type == .notebook }) { PageTransfer.copy(PageDrag.pages, from: src, to: first.id) } }))
            .contextMenu { groupMenu }
            .popover(isPresented: $panel, arrowEdge: .top) {
                GroupPanel(group: group, active: active, importPDF: { panel = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { importing = true } })
                    .environmentObject(lib).environmentObject(ui)
                    .presentationCompactAdaptation(.popover).popSurface()
            }
            ForEach(shown) { DocTab(item: $0, on: $0.id == active || $0.id == lib.split, hl: hl) }
            if !col {
                Button { adding = true } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(gc.mix(with: .white, by: 0.28)).frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .confirmationDialog(group.name, isPresented: $adding) { groupMenu }
            }
            // close the whole group in one tap (Undo brings its tabs back)
            Button { withAnimation(.snappy) { TabActions.closeGroup(group, active: active, lib: lib) } } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(gc.mix(with: pal.dark ? .white : .black, by: 0.3))
                    .frame(width: 22, height: 22).background(gc.opacity(0.3), in: Circle()).frame(width: 30, height: 34).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Close group \(group.name)")
        }
        .padding(2)
        .background(gc.opacity(overAll ? 0.42 : 0.22), in: Capsule())
        .overlay { if overAll { Capsule().strokeBorder(gc, lineWidth: 2) } }
        // drop a tab anywhere on the group to put it in (on one of its tabs: just before that tab)
        .onDrop(of: [.plainText], delegate: TabDrop(over: $overAll, act: { id in withAnimation(.snappy) { TabActions.drop(id, into: group, lib: lib) } }))
        .animation(.snappy(duration: 0.15), value: overAll)
        .contentShape(.contextMenuPreview, Capsule())
        .fileImporter(isPresented: $importing, allowedContentTypes: Convert.types, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { ImportAny.run(urls, into: group.id) }
        }
    }

    @ViewBuilder var groupMenu: some View {
        Button(lib.collapsed.contains(group.id) ? "Show its tabs" : "Fold its tabs", systemImage: lib.collapsed.contains(group.id) ? "rectangle.expand.vertical" : "rectangle.compress.vertical") {
            withAnimation(.snappy) { if lib.collapsed.contains(group.id) { lib.collapsed.remove(group.id) } else { lib.collapsed.insert(group.id) } }
        }
        Button("New notebook", systemImage: Icon.sf("notebook")) { ui.modal = .newNotebook(parent: group.id) }
        Button("Import files", systemImage: "square.and.arrow.down") { importing = true }
        Button("Add link", systemImage: Icon.sf("link")) { ui.modal = .link(parent: group.id) }
        Divider()
        Button("Customize…", systemImage: Icon.sf("palette")) { ui.modal = .folder(type: .group, parent: group.parent, edit: group.id) }
        Button("Close group", systemImage: "xmark") { withAnimation(.snappy) { TabActions.closeGroup(group, active: active, lib: lib) } }
    }
}


/// A group's colour as a dot that keeps its colour in menus (menus draw plain symbols in one colour).
struct GroupDot: View {
    let hex: String
    var body: some View {
        Image(uiImage: UIImage(systemName: "circle.fill")?.withTintColor(UIColor(hex: hex), renderingMode: .alwaysOriginal) ?? UIImage())
    }
}

/// A group at a glance: everything in it (open any, close its tab), add to it, and change it.
struct GroupPanel: View {
    /// Notebooks, then PDFs, then links, each by name ("HW 2" before "HW 10").
    static func listed(_ l: [Item]) -> [Item] {
        func rank(_ t: ItemType) -> Int { t == .notebook ? 0 : t == .pdf ? 1 : 2 }
        return l.filter(\.isDoc).sorted { a, b in rank(a.type) != rank(b.type) ? rank(a.type) < rank(b.type) : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }
    let group: Item
    let active: String?
    var importPDF: () -> Void = {}
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    var body: some View {
        let gc = Color(hex: lib.groupColor(group))
        let items = Self.listed(lib.kids(group.id))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Ic(name: group.symbol ?? "group", size: 16, weight: .bold).foregroundStyle(gc)
                Text(group.name).font(.system(size: 16, weight: .bold)).lineLimit(1)
                Spacer(minLength: 6)
                Button { ui.modal = .folder(type: .group, parent: group.parent, edit: group.id) } label: { Image(systemName: Icon.sf("palette")) }
                    .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Name and colour")
            }
            VStack(spacing: 2) {
                if items.isEmpty { Text("Nothing in it yet").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                ForEach(items) { it in
                    let open = lib.tabs.contains(it.id), here = it.id == active
                    HStack(spacing: 8) {
                        Button { lib.openAny(it.id) } label: {
                            HStack(spacing: 8) {
                                Ic(name: it.type.rawValue, size: 15).foregroundStyle(here ? Color.accentColor : .secondary)
                                Text(it.name).font(.system(size: 14, weight: here ? .semibold : .regular)).foregroundStyle(here ? Color.accentColor : Color.primary).lineLimit(1)
                                Spacer(minLength: 4)
                                if open && !here { Circle().fill(gc).frame(width: 6, height: 6).accessibilityLabel("Open in a tab") }
                            }
                            .frame(height: 36).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if open { Button { lib.closeTab(it.id) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 30, height: 30) }.buttonStyle(.plain).accessibilityLabel("Close its tab") }
                    }
                    .padding(.horizontal, 8)
                    .background(here ? gc.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: UIK.field))
                    .contextMenu { ItemMenu(item: it) }
                }
            }
            .fieldBG()
            HStack(spacing: 8) {
                Menu {
                    Button("New notebook", systemImage: Icon.sf("notebook")) { ui.modal = .newNotebook(parent: group.id) }
                    Button("Import PDF", systemImage: Icon.sf("pdf")) { importPDF() }
                    Button("Add link", systemImage: Icon.sf("link")) { ui.modal = .link(parent: group.id) }
                } label: { Label("Add", systemImage: "plus") }
                .buttonStyle(.bordered)
                Spacer(minLength: 4)
                Button("Open all") { lib.openGroup(group.id) }.buttonStyle(.bordered)
                if lib.kids(group.id).contains(where: { lib.tabs.contains($0.id) }) {
                    Button("Close all") { TabActions.closeGroup(group, active: active, lib: lib) }.buttonStyle(.bordered)
                }
                Button { lib.go(.library(group.parent)) } label: { Image(systemName: "folder") }.buttonStyle(.bordered).accessibilityLabel("Show in library")
            }
            .font(.system(size: 14, weight: .semibold))
        }
        .padding(14)
        .frame(width: 320)
    }
}
