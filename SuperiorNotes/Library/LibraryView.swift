import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var settings: AppSettings
    @State private var sidebarSelection: URL?
    @State private var path: [URL] = []
    @State private var open: OpenNotebook?
    @State private var showSettings = false

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $sidebarSelection, showSettings: $showSettings)
        } detail: {
            NavigationStack(path: $path) {
                FolderView(dir: sidebarSelection ?? store.root, open: openNotebook)
                    .navigationDestination(for: URL.self) { FolderView(dir: $0, open: openNotebook) }
            }
        }
        .onChange(of: sidebarSelection) { path = [] }
        .onReceive(NotificationCenter.default.publisher(for: .pushFolder)) { n in
            if let u = n.object as? URL { path.append(u) }
        }
        .fullScreenCover(item: $open) { o in
            EditorView(doc: o.doc)
                .environmentObject(store)
                .environmentObject(settings)
                .preferredColorScheme(settings.colorScheme)
        }
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(settings) }
        .onOpenURL { url in
            if url.pathExtension == NotebookDocument.ext { openNotebook(url) }
            else if url.pathExtension.lowercased() == "pdf", let u = store.importPDF(url, in: store.root) { openNotebook(u) }
        }
    }

    private func openNotebook(_ url: URL) {
        if let d = try? NotebookDocument(url: url) { open = OpenNotebook(doc: d) }
    }
}

private struct Sidebar: View {
    @EnvironmentObject var store: LibraryStore
    @Binding var selection: URL?
    @Binding var showSettings: Bool

    var body: some View {
        let folders = store.items(in: store.root, sortByName: true).filter { $0.kind == .folder || $0.kind == .group }
        List(selection: $selection) {
            Label("All notes", systemImage: "square.grid.2x2").tag(store.root as URL?)
            Section("Folders") {
                ForEach(folders) { f in
                    Label { Text(f.name) } icon: {
                        Image(systemName: f.folderMeta?.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? (f.kind == .group ? "square.stack.3d.up.fill" : "folder.fill"))
                            .foregroundStyle(FolderPalette.color(f.folderMeta?.color))
                    }
                    .tag(f.url as URL?)
                }
            }
        }
        .id(store.revision)
        .navigationTitle("Superior Notes")
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
            }
        }
    }
}

struct FolderView: View {
    let dir: URL
    let open: (URL) -> Void
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.openURL) private var openURL
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var sheet: LibrarySheet?
    @State private var importing = false
    @State private var renameItem: LibraryItem?
    @State private var renameText = ""
    @State private var deleteItem: LibraryItem?

    private var isRoot: Bool { dir.standardizedFileURL == store.root.standardizedFileURL }
    private var title: String { isRoot ? "All notes" : dir.lastPathComponent }

    var body: some View {
        let items = store.items(in: dir, sortByName: settings.sortByName)
        ScrollView {
            if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                SearchResults(query: query, hits: hits, open: open)
            } else if items.isEmpty {
                ContentUnavailableView {
                    Label("Empty", systemImage: "square.and.pencil")
                } description: {
                    EmptyView()
                } actions: {
                    Button("New notebook") { sheet = .notebook }.buttonStyle(.glassProminent)
                }
                .padding(.top, 120)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 220), spacing: 26)], alignment: .leading, spacing: 30) {
                    ForEach(items) { it in
                        ItemCard(item: it)
                            .onTapGesture { tap(it) }
                            .contextMenu { menu(for: it) }
                            .draggable(it.url)
                            .dropDestination(for: URL.self) { urls, _ in
                                guard it.kind == .folder || it.kind == .group else { return false }
                                for u in urls where u != it.url { store.move(u, to: it.url) }
                                return true
                            }
                    }
                }
                .padding(24)
            }
        }
        .id(store.revision)
        .navigationTitle(title)
        .searchable(text: $query, prompt: "Search notes, handwriting, PDFs")
        .task(id: query) {
            let q = query
            guard q.count >= 2 else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            let nbs = store.allNotebooks()
            hits = await Task.detached { LibrarySearch.run(q, notebooks: nbs) }.value
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Picker("Sort", selection: $settings.sortByName) {
                        Text("Recent").tag(false); Text("Name").tag(true)
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                Menu {
                    Button("Notebook", systemImage: "book.closed") { sheet = .notebook }
                    Button("Import PDF", systemImage: "doc.badge.plus") { importing = true }
                    Divider()
                    Button("Folder", systemImage: "folder.badge.plus") { sheet = .folder(nil, group: false) }
                    Button("Group", systemImage: "square.stack.3d.up") { sheet = .folder(nil, group: true) }
                    Button("Link", systemImage: "link") { sheet = .link }
                } label: { Image(systemName: "plus") }
                .buttonStyle(.glassProminent)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            var last: URL?
            for u in urls { last = store.importPDF(u, in: dir) }
            if urls.count == 1, let last { open(last) }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .notebook: NewNotebookSheet(dir: dir, open: open)
            case .folder(let existing, let group): FolderSheet(dir: dir, existing: existing, startAsGroup: group)
            case .link: NewLinkSheet(dir: dir)
            case .move(let item): MoveSheet(item: item)
            }
        }
        .alert("Rename", isPresented: Binding(get: { renameItem != nil }, set: { if !$0 { renameItem = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renameItem = nil }
            Button("Rename") { if let r = renameItem { store.rename(r, to: renameText) }; renameItem = nil }
        }
        .confirmationDialog("Delete \(deleteItem?.name ?? "")?", isPresented: Binding(get: { deleteItem != nil }, set: { if !$0 { deleteItem = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let d = deleteItem {
                    store.delete(d.url)
                    if d.kind == .notebook { store.delete(d.url.deletingPathExtension().appendingPathExtension("pdf")) }
                }
                deleteItem = nil
            }
        }
    }

    private func tap(_ it: LibraryItem) {
        switch it.kind {
        case .notebook: open(it.url)
        case .folder, .group: store.touch(); pathPush(it.url)
        case .link: if let l = store.link(at: it.url), let u = URL(string: l.url) { openURL(u) }
        case .loosePDF: if let u = store.importPDF(it.url, in: dir) { store.delete(it.url); open(u) }
        }
    }

    private func pathPush(_ u: URL) { NotificationCenter.default.post(name: .pushFolder, object: u) }

    @ViewBuilder
    private func menu(for it: LibraryItem) -> some View {
        if it.kind == .folder || it.kind == .group {
            Button("Customize…", systemImage: "paintpalette") { sheet = .folder(it, group: it.kind == .group) }
        }
        Button("Rename", systemImage: "pencil") { renameText = it.name; renameItem = it }
        Button("Move to…", systemImage: "folder") { sheet = .move(it) }
        if it.kind != .link { Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicate(it.url) } }
        if it.kind == .notebook {
            Button("Share PDF", systemImage: "square.and.arrow.up") {
                if let d = try? NotebookDocument(url: it.url) {
                    let u = Exporter.writeTemp(d)
                    presentShare([u])
                }
            }
            Button("Print", systemImage: "printer") { if let d = try? NotebookDocument(url: it.url) { Exporter.print(d) } }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { deleteItem = it }
    }
}

extension Notification.Name { static let pushFolder = Notification.Name("sn.pushFolder") }

@MainActor
func presentShare(_ items: [Any]) {
    guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
          var top = scene.keyWindow?.rootViewController else { return }
    while let p = top.presentedViewController { top = p }
    let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
    vc.popoverPresentationController?.sourceView = top.view
    vc.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
    vc.popoverPresentationController?.permittedArrowDirections = []
    top.present(vc, animated: true)
}

enum LibrarySheet: Identifiable {
    case notebook, link
    case folder(LibraryItem?, group: Bool)
    case move(LibraryItem)
    var id: String {
        switch self {
        case .notebook: return "nb"
        case .link: return "link"
        case .folder(let i, let g): return "folder\(i?.url.path ?? "")\(g)"
        case .move(let i): return "move\(i.url.path)"
        }
    }
}

// MARK: cards
struct ItemCard: View {
    let item: LibraryItem
    var body: some View {
        VStack(spacing: 10) {
            cover.frame(height: 200)
            VStack(spacing: 2) {
                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        switch item.kind {
        case .folder, .group: return "\(item.childCount) item\(item.childCount == 1 ? "" : "s")"
        case .link: return "Link"
        case .loosePDF: return "PDF"
        case .notebook: return item.modified.formatted(.relative(presentation: .named))
        }
    }

    @ViewBuilder private var cover: some View {
        let tint = FolderPalette.color(item.folderMeta?.color)
        switch item.kind {
        case .folder:
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(tint.gradient).frame(width: 170, height: 140)
                Image(systemName: item.folderMeta?.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? "folder.fill")
                    .font(.system(size: 44, weight: .semibold)).foregroundStyle(.white.opacity(0.92))
            }
            .glassEffect(.regular.tint(tint.opacity(0.35)), in: .rect(cornerRadius: 22))
        case .group:
            ZStack {
                ForEach(0..<3) { i in
                    RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .secondarySystemBackground))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(0.6), lineWidth: 1.5))
                        .frame(width: 128, height: 166)
                        .rotationEffect(.degrees(Double(i - 1) * 6))
                        .offset(x: CGFloat(i - 1) * 10)
                }
                Image(systemName: item.folderMeta?.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? "square.stack.3d.up.fill")
                    .font(.system(size: 34, weight: .semibold)).foregroundStyle(tint)
            }
        case .notebook:
            NotebookCover(url: item.url, modified: item.modified)
        case .link:
            RoundedRectangle(cornerRadius: 18).fill(Color(uiColor: .secondarySystemBackground))
                .frame(width: 150, height: 150)
                .overlay(Image(systemName: "link").font(.system(size: 40, weight: .semibold)).foregroundStyle(.blue))
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
        case .loosePDF:
            RoundedRectangle(cornerRadius: 10).fill(.white).frame(width: 140, height: 180)
                .overlay(Image(systemName: "doc.richtext").font(.system(size: 40)).foregroundStyle(.red))
                .shadow(color: .black.opacity(0.2), radius: 5, y: 3)
        }
    }
}

struct NotebookCover: View {
    let url: URL
    let modified: Date
    @State private var img: UIImage?
    var body: some View {
        Group {
            if let img {
                Image(uiImage: img).resizable().scaledToFit()
            } else {
                Color.white.aspectRatio(8.5 / 11, contentMode: .fit)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        .task(id: modified) {
            let u = url.appendingPathComponent("thumb.png")
            if let i = UIImage(contentsOfFile: u.path) { img = i; return }
            if let d = try? NotebookDocument(url: url) { d.writeThumbnail(); img = UIImage(contentsOfFile: u.path) }
        }
    }
}

// MARK: search
struct SearchResults: View {
    let query: String
    let hits: [SearchHit]
    let open: (URL) -> Void
    @EnvironmentObject var store: LibraryStore

    var body: some View {
        let q = query.lowercased()
        let names = store.allNotebooks().filter { $0.deletingPathExtension().lastPathComponent.lowercased().contains(q) }
        VStack(alignment: .leading, spacing: 4) {
            if !names.isEmpty {
                Text("Names").font(.headline).padding(.top, 8)
                ForEach(names, id: \.self) { u in
                    row(icon: "book.closed", title: u.deletingPathExtension().lastPathComponent, sub: folderName(u)) { open(u) }
                }
            }
            if !hits.isEmpty {
                Text("Inside notes").font(.headline).padding(.top, 14)
                ForEach(hits) { h in
                    row(icon: h.kind == "Handwriting" ? "pencil.and.scribble" : h.kind == "Claude" ? "sparkles" : "doc.text",
                        title: h.snippet,
                        sub: "\(h.notebook.deletingPathExtension().lastPathComponent)\(h.page.map { " · page \($0 + 1)" } ?? "") · \(h.kind)") { open(h.notebook) }
                }
            }
            if names.isEmpty && hits.isEmpty {
                ContentUnavailableView.search(text: query).padding(.top, 80)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func folderName(_ u: URL) -> String {
        let p = u.deletingLastPathComponent()
        return p.standardizedFileURL == store.root.standardizedFileURL ? "All notes" : p.lastPathComponent
    }

    private func row(icon: String, title: String, sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 28).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(2).foregroundStyle(.primary)
                    Text(sub).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, 8).padding(.horizontal, 12)
            .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}
