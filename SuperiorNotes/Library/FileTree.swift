import SwiftUI

/// Everything in the library as one expandable tree, so getting somewhere deep is one tap instead of
/// a folder at a time. Used as a sidebar in the library and as a tab in a notebook's index.
struct FileTree: View {
    var current: String? = nil          // the open notebook, highlighted
    var onOpen: ((Item) -> Void)? = nil  // a notebook was tapped (default: open it)
    @EnvironmentObject var lib: Library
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
            } label: {
                HStack(spacing: 7) {
                    Ic(name: it.type == .group ? (it.symbol ?? "group") : it.type.rawValue, size: 14)
                        .foregroundStyle(it.type == .group ? Color(hex: lib.groupColor(it)) : (folder ? Color.accentColor : Color.secondary))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(it.name).font(.system(size: 14, weight: on || folder ? .semibold : .regular)).lineLimit(1)
                        if let path, !path.isEmpty { Text(path).font(.system(size: 11)).foregroundStyle(Color.secondary).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    if it.type == .group {
                        let open = lib.kids(it.id).filter { lib.tabs.contains($0.id) }.count
                        if open > 0 { Image(systemName: "rectangle.stack").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(hex: lib.groupColor(it))).accessibilityLabel("\(open) open") }
                    }
                    if folder { Text("\(lib.kids(it.id).count)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Color.secondary) }
                }
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(depth) * 16).padding(.trailing, 6)
        .background(on ? Color.accentColor.opacity(0.12) : over == it.id ? Color.accentColor.opacity(0.2) : it.type == .group ? Color(hex: lib.groupColor(it)).opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))
        .contextMenu {
            if it.type == .group {
                Button("Open its tabs", systemImage: "rectangle.stack") { lib.openGroup(it.id) }
                Button("New notebook in it", systemImage: Icon.sf("notebook")) { UIState.shared.modal = .newNotebook(parent: it.id) }
                Button("Add link", systemImage: Icon.sf("link")) { UIState.shared.modal = .link(parent: it.id) }
                Divider()
            }
            ItemMenu(item: it)
        }
        // drag anything (here, or a card from the library) onto a folder or group to put it there
        .draggable(it.id)
        .dropDestination(for: String.self) { payload, _ in
            guard folder else { return false }
            let ids = payload.flatMap { $0.split(separator: "\n").map(String.init) }.filter { $0 != it.id && lib.items[$0] != nil && !it.id.hasPrefix($0 + "/") }
            guard !ids.isEmpty else { return false }
            withAnimation(Motion.tree) { for i in ids { lib.move(i, to: it.id) } }
            if !opened.contains(it.id) { toggle(it.id) }
            return true
        } isTargeted: { t in if t { over = it.id } else if over == it.id { over = nil } }
    }
}
