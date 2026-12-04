import SwiftUI

/// The glass tab bar: library button, open documents, and group clusters with a coloured label.
struct TabBar: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal

    private var active: String? { if case .doc(let id) = lib.view { return id }; return nil }
    private var isLib: Bool { if case .library = lib.view { return true }; return false }
    @Namespace private var hl     // one highlight that slides from tab to tab

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button { lib.go(.library(lib.lastFolder)) } label: {
                    Image(systemName: "square.grid.2x2").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.glass(Glass.sn())).buttonBorderShape(.circle).accessibilityLabel("Library")

                ScrollViewReader { sp in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) {
                            ForEach(clusters(), id: \.key) { c in
                                if let g = c.group { GroupCluster(group: g, members: c.items, active: active, hl: hl) }
                                else if let it = c.items.first { DocTab(item: it, on: it.id == active || it.id == lib.split, hl: hl) }
                            }
                        }
                        .padding(.vertical, 4)
                        .animation(Motion.panel, value: active)
                    }
                    // tabs scroll inside the capsule's rounded ends instead of poking out of a square box
                    // room past the first and last tab so they never sit flush against the capsule's ends
                    .contentMargins(.leading, 10, for: .scrollContent)
                    .contentMargins(.trailing, 18, for: .scrollContent)
                    .scrollClipDisabled(false)
                    .onChange(of: active) { if let a = active { withAnimation(.snappy) { sp.scrollTo(a, anchor: .center) } } }
                    .onAppear { if let a = active { sp.scrollTo(a, anchor: .center) } }
                }
                .frame(height: 48)
                .clipShape(Capsule())
                .contentShape(Capsule())
                .glassEffect(Glass.sn(), in: Capsule())

                Button { withAnimation(Motion.panel) { ui.peek.toggle() } } label: {
                    Image(systemName: "sidebar.right").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                        .foregroundStyle(ui.peek ? Color.accentColor : .primary)
                }
                .buttonStyle(.glass(Glass.sn())).buttonBorderShape(.circle).accessibilityLabel("Quick view")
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
    var body: some View {
        HStack(spacing: 0) {
            Button { if !on { lib.openAny(item.id) } } label: {
                HStack(spacing: 7) {
                    Ic(name: item.type.rawValue, size: 15)
                    Text(item.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.tail).frame(maxWidth: 140, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .padding(.leading, 14).padding(.trailing, 2).frame(height: 40)
            }
            .buttonStyle(.plain)
            Button { lib.closeTab(item.id) } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(pal.mut).frame(width: 30, height: 30)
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
        .contextMenu {
            AIMenu(item: item)
            Button("Open in side window", systemImage: "sidebar.right") { lib.openSplit(item.id) }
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

    var body: some View {
        let gc = Color(hex: lib.groupColor(group))
        let col = lib.collapsed.contains(group.id)
        let shown = col ? members.filter { $0.id == active } : members
        HStack(spacing: 2) {
            Button {
                if col { lib.collapsed.remove(group.id) } else { lib.collapsed.insert(group.id) }
            } label: {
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
            .contextMenu { groupMenu }
            ForEach(shown) { DocTab(item: $0, on: $0.id == active || $0.id == lib.split, hl: hl) }
            if !col {
                Button { adding = true } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(gc.mix(with: .white, by: 0.28)).frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .confirmationDialog(group.name, isPresented: $adding) { groupMenu }
            }
        }
        .padding(2)
        .background(gc.opacity(0.22), in: Capsule())
        .contentShape(.contextMenuPreview, Capsule())
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { var last: String?; for u in urls { last = lib.importPDF(u, in: group.id) }; if let last { lib.openDoc(last) } }
        }
    }

    @ViewBuilder var groupMenu: some View {
        Button("New notebook", systemImage: Icon.sf("notebook")) { ui.modal = .newNotebook(parent: group.id) }
        Button("Import PDF", systemImage: Icon.sf("pdf")) { importing = true }
        Button("Add link", systemImage: Icon.sf("link")) { ui.modal = .link(parent: group.id) }
        Divider()
        Button("Customize…", systemImage: Icon.sf("palette")) { ui.modal = .folder(type: .group, parent: group.parent, edit: group.id) }
        Button("Close group tabs", systemImage: "xmark") {
            for m in lib.kids(group.id) { if let i = lib.tabs.firstIndex(of: m.id) { lib.tabs.remove(at: i) } }
            if let a = active, lib.items[a]?.parent == group.id { lib.go(.library(lib.lastFolder)) }
        }
    }
}

