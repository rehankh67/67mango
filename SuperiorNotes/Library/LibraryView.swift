import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let folder: String?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var importing = false
    @State private var scanning = false
    @State private var shooting = false
    @State private var hits: [SearchHit] = []

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(width: geo.size.width)
                    if !lib.tabs.isEmpty { openRow }
                    grid
                    if !lib.query.trimmingCharacters(in: .whitespaces).isEmpty { hitList.padding(.top, 28) }
                }
                .padding(.top, 26)
                .padding(.horizontal, max(16, geo.size.width * 0.03))
                .padding(.bottom, 80)
                .frame(maxWidth: 1280)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { for u in urls { _ = lib.importPDF(u, in: folder) } }
        }
        .task(id: lib.query) {
            let q = lib.query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(140))
            let docs = lib.allDocs
            hits = await Task.detached { Search.run(q, docs: docs) }.value
        }
    }

    /// Open notebooks (the tab bar only shows inside a notebook).
    var openRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(lib.tabs, id: \.self) { id in
                        if let it = lib.items[id] {
                            Button { lib.go(.doc(id)) } label: {
                                Label(it.name, systemImage: it.type == .pdf ? "doc.richtext" : "book.closed").lineLimit(1)
                            }
                            .buttonStyle(.glass)
                            .contextMenu { Button("Close", systemImage: "xmark") { lib.closeTab(id) } }
                        }
                    }
                }
            }
        }
        .padding(.bottom, 18)
    }

    // MARK: header: crumbs, search, sort, settings, new
    func header(width: CGFloat) -> some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    crumb("Library", id: nil, last: folder == nil)
                    ForEach(lib.path(folder)) { c in
                        Text("›").font(.system(size: 30, weight: .regular)).foregroundStyle(pal.mut)
                        crumb(c.name, id: c.id, last: c.id == folder)
                    }
                }
            }
            .frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
            // search, sort and settings share one glass group so they blend like system controls
            GlassEffectContainer(spacing: 10) { HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(pal.mut)
                TextField("Search", text: $lib.query).font(.system(size: 16)).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !lib.query.isEmpty { Button { lib.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(pal.mut) }.buttonStyle(.plain) }
            }
            .padding(.horizontal, 12).frame(width: min(240, width * 0.34), height: 40)
            .glassRect(12)
            Menu {
                Picker("Sort", selection: $set.t.sort) { Text("Recent").tag("recent"); Text("Name").tag("name") }
            } label: {
                HStack(spacing: 6) { Text(set.t.sort == "name" ? "Name" : "Recent").font(.system(size: 15)); Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)) }
                    .foregroundStyle(pal.ink).padding(.horizontal, 12).frame(height: 40).glassRect(12, interactive: true)
            }
            .buttonStyle(.plain)
            Button { ui.modal = .settings } label: {
                Ic(name: "gear", size: 20).frame(width: 40, height: 40).glassRect(12, interactive: true).accessibilityLabel("Settings")
            }
            .buttonStyle(.plain)
            } }
            // straight into a fresh notebook with your usual paper and size
            Button { quickWrite() } label: {
                Label("Write", systemImage: "square.and.pencil").font(.system(size: 16, weight: .semibold)).padding(.horizontal, 6).frame(height: 30)
            }
            .buttonStyle(.glassProminent)
            .accessibilityLabel("New notebook now")
            Menu {
                Button("New notebook", systemImage: Icon.sf("notebook")) { ui.modal = .newNotebook(parent: folder) }
                Button("Scan document", systemImage: "doc.viewfinder") { scanning = true }
                Button("Take photo", systemImage: "camera") { shooting = true }
                Divider()
                Button("New group", systemImage: Icon.sf("group")) { ui.modal = .folder(type: .group, parent: folder, edit: nil) }
                Button("New folder", systemImage: Icon.sf("folder")) { ui.modal = .folder(type: .folder, parent: folder, edit: nil) }
                Divider()
                Button("Import PDF", systemImage: Icon.sf("pdf")) { importing = true }
                Button("Add link", systemImage: Icon.sf("link")) { ui.modal = .link(parent: folder) }
            } label: {
                Image(systemName: "plus").font(.system(size: 19, weight: .semibold)).frame(width: 30, height: 30).accessibilityLabel("New")
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
        }
        .padding(.bottom, 26)
        .fullScreenCover(isPresented: $scanning) {
            ScannerView { imgs in
                scanning = false
                if let u = Capture.pdf(imgs, name: "Scan \(Capture.stamp())"), let id = lib.importPDF(u, in: folder) { lib.openDoc(id) }
            }.ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $shooting) {
            CameraView { img in
                shooting = false
                if let img, let u = Capture.pdf([img], name: "Photo \(Capture.stamp())"), let id = lib.importPDF(u, in: folder) { lib.openDoc(id) }
            }.ignoresSafeArea()
        }
    }

    func quickWrite() {
        let name = "Notes " + Date().formatted(.dateTime.month(.abbreviated).day())
        if let id = lib.newNotebook(name, in: folder, paper: nil, size: set.t.lastSize) { lib.openDoc(id) }
    }

    func crumb(_ s: String, id: String?, last: Bool) -> some View {
        Button { lib.go(.library(id)) } label: {
            Text(s).font(.system(size: 30, weight: .bold)).kerning(-0.6).foregroundStyle(last ? pal.ink : pal.mut).padding(.horizontal, 6).padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    // MARK: grid
    var list: [Item] {
        let q = lib.query.trimmingCharacters(in: .whitespaces).lowercased()
        let base = q.isEmpty ? lib.kids(folder) : lib.items.values.filter { $0.name.lowercased().contains(q) }
        return lib.sorted(Array(base), by: set.t.sort)
    }

    @ViewBuilder var grid: some View {
        let l = list
        if l.isEmpty {
            if lib.query.trimmingCharacters(in: .whitespaces).isEmpty {
                VStack(spacing: 6) {
                    Text(folder == nil ? "No notes" : "Empty folder").font(.system(size: 22, weight: .bold)).foregroundStyle(pal.ink)
                    HStack(spacing: 10) {
                        Button("New notebook") { ui.modal = .newNotebook(parent: folder) }.buttonStyle(.glassProminent)
                        Button("New group") { ui.modal = .folder(type: .group, parent: folder, edit: nil) }.buttonStyle(.glass)
                    }
                    .padding(.top, 14)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 60)
            } else if hits.isEmpty {
                VStack(spacing: 6) {
                    Text("No results").font(.system(size: 22, weight: .bold)).foregroundStyle(pal.ink)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 60)
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 22)], spacing: 34) {
                ForEach(l) { it in Card(item: it, searching: !lib.query.isEmpty) }
            }
        }
    }

    @ViewBuilder var hitList: some View {
        if !hits.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("IN NOTES").font(.system(size: 13, weight: .bold)).kerning(0.65).foregroundStyle(pal.mut)
                    Text(hits.count >= 300 ? "300+" : "\(hits.count)").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut.opacity(0.7))
                }
                .padding(.leading, 4).padding(.bottom, 6)
                ForEach(hits.prefix(150)) { h in HitRow(hit: h) }
            }
        }
    }
}

struct Card: View {
    let item: Item
    var searching = false
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal

    var sub: String {
        if searching { return item.parent.map { lib.path($0).map(\.name).joined(separator: " › ") } ?? "Library" }
        switch item.type {
        case .folder, .group: return plural(lib.kids(item.id).count, "item")
        case .notebook: return plural(item.pages, "page")
        case .pdf: return item.created.ago
        case .link: return URL(string: item.link ?? "")?.host()?.replacingOccurrences(of: "www.", with: "") ?? (item.link ?? "")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button { lib.openAny(item.id) } label: {
                VStack(spacing: 0) {
                    thumb.scaleEffect(1.25, anchor: .bottom).frame(height: 188, alignment: .bottom).frame(maxWidth: .infinity)
                    Text(item.name).font(.system(size: 15, weight: .semibold)).lineSpacing(1).multilineTextAlignment(.center).lineLimit(2).padding(.top, 10).foregroundStyle(pal.ink)
                }
                .padding(.vertical, 6).padding(.horizontal, 4)
                .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(HitStyle())
            .contextMenu { ItemMenu(item: item) }
            .draggable(item.id)
            .dropDestination(for: String.self) { ids, _ in
                guard item.type == .folder || item.type == .group else { return false }
                for i in ids where i != item.id { lib.move(i, to: item.id) }
                return true
            }
            HStack(spacing: 2) {
                Text(sub).font(.system(size: 13)).foregroundStyle(pal.mut).lineLimit(1).frame(maxWidth: 130)
                Menu { ItemMenu(item: item) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(pal.mut).frame(width: 32, height: 28)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder var thumb: some View {
        switch item.type {
        case .folder: FolderArt(color: item.color, symbol: item.symbol)
        case .group: GroupArt(group: item)
        case .notebook: DocThumb(item: item).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 1, y: 1).shadow(color: .black.opacity(0.28), radius: 12, y: 10)
        case .pdf: PDFArt()
        case .link: LinkArt()
        }
    }
}

struct HitStyle: ButtonStyle {
    @Environment(\.pal) var pal
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

struct PillButton: ButtonStyle {
    var primary = false
    var danger = false
    var small = false
    @Environment(\.pal) var pal
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 14 : 16, weight: .semibold))
            .foregroundStyle(primary || danger ? .white : pal.ink)
            .padding(.horizontal, small ? 14 : 18).frame(minHeight: small ? 38 : 44)
            .background(danger ? pal.danger : primary ? pal.acc : pal.glass2, in: RoundedRectangle(cornerRadius: small ? 12 : 14, style: .continuous))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// The ··· menu for a library item (same entries as the prototype).
struct ItemMenu: View {
    let item: Item
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    var body: some View {
        Button("Open", systemImage: "arrow.up.forward.app") { lib.openAny(item.id) }
        Button("Rename", systemImage: Icon.sf("rename")) { ui.modal = .rename(item.id) }
        if item.type == .folder || item.type == .group {
            Button("Customize…", systemImage: Icon.sf("palette")) { ui.modal = .folder(type: item.type, parent: item.parent, edit: item.id) }
            Button("Export as .zip", systemImage: "doc.zipper") { ZipExport.share(root: item.id) }
        }
        if item.type == .notebook || item.type == .pdf {
            Button("Print or export…", systemImage: Icon.sf("share")) { ui.modal = .export(item.id, page: nil) }
        }
        if item.type == .notebook {
            Button("Name with Claude", systemImage: Icon.sf("spark")) { Task { await Naming.name(item.id) } }
        }
        Button("Duplicate", systemImage: Icon.sf("dup")) { lib.duplicate(item.id) }
        Button("Move to…", systemImage: Icon.sf("move")) { ui.modal = .move(item.id) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { ui.modal = .delete(item.id) }
    }
}

struct HitRow: View {
    let hit: SearchHit
    @EnvironmentObject var lib: Library
    @Environment(\.pal) var pal
    var body: some View {
        Button {
            lib.openDoc(hit.doc)
            if let p = hit.page { Jump.pending = (hit.doc, p, hit.y) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Ic(name: hit.type, size: 17).frame(width: 32, height: 32).background(Color.gray.opacity(0.18), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(hit.name).font(.system(size: 15, weight: .bold))
                        Text("\(hit.kind)\(hit.page.map { " · page \($0 + 1)" } ?? "") · \(hit.where)").font(.system(size: 12)).foregroundStyle(pal.mut)
                    }
                    Text(hit.snippet).font(.system(size: 14)).opacity(0.85).lineSpacing(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(pal.line, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// A page to scroll to once a document opens (from search, the index or bookmarks).
@MainActor enum Jump { static var pending: (String, Int, Double?)? }
