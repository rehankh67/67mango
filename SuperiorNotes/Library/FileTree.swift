import SwiftUI

/// Everything in the library as one expandable tree, so getting somewhere deep is one tap instead of
/// a folder at a time. Used as a sidebar in the library and as a tab in a notebook's index.
struct FileTree: View {
    var current: String? = nil          // the open notebook, highlighted
    var onOpen: ((Item) -> Void)? = nil  // a notebook was tapped (default: open it)
    @EnvironmentObject var lib: Library
    @ObservedObject private var shares = ShareStore.shared
    @Environment(\.pal) var pal
    @AppStorage("tree.open") private var openRaw = ""
    @State private var filter = ""
    @State private var over: String?          // a dragged item is over this folder or group
    var opened: Set<String> { Set(openRaw.split(separator: "|").map(String.init)) }
    func toggle(_ id: String) { var s = opened; if s.contains(id) { s.remove(id) } else { s.insert(id) }; openRaw = s.sorted().joined(separator: "|") }

    func sorted(_ xs: [Item]) -> [Item] {
        xs.sorted { a, b in
            let fa = !a.isDoc, fb = !b.isDoc
            return fa != fb ? fa : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease").foregroundStyle(Color.secondary)
                TextField("Filter by name", text: $filter).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .font(.system(size: 14)).padding(.horizontal, 10).frame(height: 32).fieldBG(capsule: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
                    if f.isEmpty { ForEach(sorted(lib.kids(nil)), id: \.id) { row($0, depth: 0) } }
                    else {
                        ForEach(sorted(lib.items.values.filter { $0.name.lowercased().contains(f) }).prefix(80), id: \.id) { it in
                            line(it, depth: 0, path: it.id.split(separator: "/").dropLast().joined(separator: " › "))
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    func row(_ it: Item, depth: Int) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 0) {
            line(it, depth: depth, path: nil)
            if !it.isDoc && opened.contains(it.id) {
                ForEach(sorted(lib.kids(it.id)), id: \.id) { row($0, depth: depth + 1) }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }.clipped())
    }

    func rowFill(_ it: Item, on: Bool) -> Color {
        if on { return Color.accentColor.opacity(0.12) }
        if over == it.id { return Color.accentColor.opacity(0.2) }
        if it.type == .group { return Color(hex: lib.groupColor(it)).opacity(0.13) }
        return .clear
    }
    @ViewBuilder func rowMenu(_ it: Item) -> some View {
        if it.type == .group {
            Button("Open its tabs", systemImage: "rectangle.stack") { lib.openGroup(it.id) }
            Button("New notebook in it", systemImage: Icon.sf("notebook")) { UIState.shared.modal = .newNotebook(parent: it.id) }
            Button("Add link", systemImage: Icon.sf("link")) { UIState.shared.modal = .link(parent: it.id) }
            Divider()
        }
        ItemMenu(item: it)
    }
    func dropped(_ payload: [String], on it: Item) -> Bool {
        guard !it.isDoc else { return false }
        let ids = payload.flatMap { $0.split(separator: "\n").map(String.init) }.filter { $0 != it.id && lib.items[$0] != nil && !it.id.hasPrefix($0 + "/") }
        guard !ids.isEmpty else { return false }
        withAnimation(Motion.tree) { for i in ids { lib.move(i, to: it.id) } }
        if !opened.contains(it.id) { toggle(it.id) }
        return true
    }
    func target(_ id: String, _ t: Bool) { if t { over = id } else if over == id { over = nil } }

    func rowLabel(_ it: Item, folder: Bool, on: Bool, path: String?) -> some View {
        let tint: Color = it.type == .group ? Color(hex: lib.groupColor(it)) : (folder ? Color.accentColor : Color.secondary)
        let openN = it.type == .group ? lib.kids(it.id).filter { lib.tabs.contains($0.id) }.count : 0
        return HStack(spacing: 7) {
            Ic(name: it.type == .group ? (it.symbol ?? "group") : it.type.rawValue, size: 14).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(it.name).font(.system(size: 14, weight: on || folder ? .semibold : .regular)).lineLimit(1)
                if let path, !path.isEmpty { Text(path).font(.system(size: 11)).foregroundStyle(Color.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if shares.isShared(it.id) { Image(systemName: "person.2.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.accentColor).accessibilityLabel("Shared") }
            if openN > 0 { Image(systemName: "rectangle.stack").font(.system(size: 10, weight: .semibold)).foregroundStyle(tint).accessibilityLabel("\(openN) open") }
            if folder { Text("\(lib.kids(it.id).count)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Color.secondary) }
        }
        .foregroundStyle(on ? Color.accentColor : Color.primary)
        .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 32).contentShape(Rectangle())
    }

    func line(_ it: Item, depth: Int, path: String?) -> some View {
        let folder = !it.isDoc, open = opened.contains(it.id), on = it.id == current
        return HStack(spacing: 6) {
            if folder {
                Button { withAnimation(Motion.tree) { toggle(it.id) } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 22, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(open ? "Collapse \(it.name)" : "Expand \(it.name)")
            } else { Color.clear.frame(width: 22, height: 30) }
            Button {
                // a group opens as its tabs (the chevron shows what's in it); a folder opens in the library
                if it.type == .group { lib.openGroup(it.id) }
                else if folder { lib.go(.library(it.id)) }
                else if let onOpen { onOpen(it) } else { lib.openAny(it.id) }
            } label: { rowLabel(it, folder: folder, on: on, path: path) }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(depth) * 16).padding(.trailing, 6)
        .background(rowFill(it, on: on), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))
        .contextMenu { rowMenu(it) }
        // drag anything (here, or a card from the library) onto a folder or group to put it there
        .draggable(it.id)
        .dropDestination(for: String.self) { payload, _ in dropped(payload, on: it) } isTargeted: { t in target(it.id, t) }
    }
}
