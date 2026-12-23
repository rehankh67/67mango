import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    let folder: String?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var importing = false
    @State private var importGN = false      // the same picker, choosing GoodNotes files instead of PDFs
    @State private var mergeImport = false   // Import as one notebook
    @State private var pdfTarget: String?    // …or adding a PDF's pages to this notebook
    @State private var scanning = false
    @State private var shooting = false
    @State private var linking = false
    @State private var linkText = ""
    @ObservedObject var ai = AICache.shared
    @State private var showStore = false
    @State private var hits: [SearchHit] = []

    @AppStorage("lib.tree") private var tree = false
    var body: some View {
        // the header stays across the full width; the explorer opens under it, beside the notebooks,
        // so opening it never squeezes the search, Select or Write buttons
        GeometryReader { geo in
            let pad = max(16, geo.size.width * 0.03)
            // the header floats: notebooks scroll up under it (with Apple's soft edge), like the tab bar in a notebook
            HStack(alignment: .top, spacing: 0) {
                    if tree {
                        FileTree()
                            .padding(12)
                            .frame(width: 280)
                            .glassRect(UIK.panel)
                            .padding(.leading, pad).padding(.top, 14).padding(.bottom, 16)
                            .transition(Motion.slide(.leading))
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !lib.tabs.isEmpty && !ui.picking { openRow }
                            grid
                            if !lib.query.trimmingCharacters(in: .whitespaces).isEmpty { hitList.padding(.top, 28) }
                        }
                        .padding(.horizontal, pad)
                        .padding(.bottom, 80)
                        .frame(maxWidth: 1280)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
            }
            .safeAreaBar(edge: .top) {
                header(width: geo.size.width)
                    .padding(.top, 26).padding(.horizontal, pad)
                    .frame(maxWidth: 1280).frame(maxWidth: .infinity)
            }
            .overlay(alignment: .top) {
                if ui.updatingShared {
                    ProgressView().progressViewStyle(.linear).tint(.accentColor).frame(maxWidth: 260)
                        .padding(.top, 6).transition(.opacity).accessibilityLabel("Checking shared folders")
                }
            }
            // opening a shared folder (or Shared with me) checks it for new notebooks
            .task(id: folder) {
                guard let f = folder else { return }
                if ShareStore.shared.recs.values.contains(where: { $0.kind == "f" && $0.item == f }) { await CollabShare.refreshFolders(only: f) }
                else if lib.items[f]?.name == "Shared with me" && lib.items[f]?.parent == nil { await CollabShare.refreshFolders() }
            }
            .animation(.easeOut(duration: 0.2), value: ui.updatingShared)
            .overlay(alignment: .bottom) { if ui.picking { pickBar.padding(.bottom, 24).transition(.move(edge: .bottom).combined(with: .opacity)) } }
            // Add PDF pages (from a notebook's menu): the one picker below, aimed at that notebook
            .onChange(of: ui.pdfInto) { _, x in if let x { ui.pdfInto = nil; pdfTarget = x; importGN = false; importing = true } }
            .animation(.snappy(duration: 0.22), value: ui.picking)
        }
        .animation(Motion.panel, value: tree)
        .onAppear { lib.cleanTrash() }
        .onChange(of: folder) { ui.picking = false; ui.picked = [] }
        // renaming something that isn't on screen here (e.g. from Starred): use the dialog
        .onChange(of: ui.renaming) { _, r in if let r, !list.contains(where: { $0.id == r }) { ui.renaming = nil; ui.renameText = lib.items[r].flatMap { Brain.suggestion($0) ?? $0.name } ?? ""; ui.renameAsk = r } }
        // one picker for both (two fileImporters on one view fight each other)
        .fileImporter(isPresented: $importing, allowedContentTypes: importGN ? GoodNotesImport.types : Convert.types, allowsMultipleSelection: true) { r in
            // into the folder that's on screen when the picker closes
            if importGN { importGN = false; if case .success(let urls) = r, !urls.isEmpty { GoodNotesImport.run(urls, into: lib.currentFolder) }; return }
            if let id = pdfTarget {
                pdfTarget = nil
                guard case .success(let urls) = r, let it = lib.items[id] else { return }
                if let e = Tools.editor(id) { Task { for u in urls { await ImportAny.pages(u, into: e, after: e.nb.pages.count - 1) } }; return }
                ui.say("Adding pages…")
                Task { @MainActor in
                    var ok = true
                    for u in urls {
                        guard let pdf = try? await Convert.pdf(u) else { ok = false; continue }
                        ok = await PDFMerge.appendToFile(pdf, item: it) && ok
                        try? FileManager.default.removeItem(at: pdf)
                    }
                    ui.say(ok ? "Pages added to \(it.name)" : "Some files couldn't be added"); lib.scan()
                }
                return
            }
            if case .success(let urls) = r { ImportAny.run(urls, into: lib.currentFolder, merge: mergeImport); mergeImport = false }
        }
        .task(id: lib.query) {
            let q = lib.query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(140))
            let docs = lib.allDocs.filter { !Locks.blocked($0.id) }      // locked notebooks stay out of search
            let r = await Search.find(q, docs: docs)
            if !Task.isCancelled { hits = r }        // an older search never replaces a newer one's results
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
                            .appButton()
                            .contextMenu { Button("Close", systemImage: "xmark") { lib.closeTab(id) } }
                        }
                    }
                }
            }
        }
        .padding(.bottom, 18)
    }

    var bar: some View { Rectangle().fill(pal.line).frame(width: 1, height: 20) }
    func headIcon(_ sym: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: sym).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.primary)
                .frame(width: 44, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    // MARK: header: crumbs, search, sort, settings, new
    func header(width: CGFloat) -> some View {
        // narrower (explorer open, side by side with another app): labels become icons so nothing crowds
        let compact = width < 900
        return HStack(spacing: 10) {
            // the folder explorer (its own icon: the notebook's side-window button uses a sidebar)
            Button { tree.toggle() } label: {
                Image(systemName: "list.triangle").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                    .foregroundStyle(tree ? Color.accentColor : Color.primary)
            }
            .appButton(circle: true).accessibilityLabel(tree ? "Hide folder explorer" : "Show folder explorer")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    crumb("Library", id: nil, last: folder == nil)
                    ForEach(lib.path(folder)) { c in
                        Text("›").font(.system(size: 30, weight: .regular)).foregroundStyle(Color.secondary)
                        crumb(c.name, id: c.id, last: c.id == folder)
                    }
                }
            }
            .frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Color.secondary)
                TextField("Search", text: $lib.query).font(.system(size: 16)).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !lib.query.isEmpty { Button { lib.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondary) }.buttonStyle(.plain) }
            }
            .padding(.horizontal, 12).frame(width: compact ? min(180, width * 0.24) : min(240, width * 0.3), height: 40)
            .glass(Capsule())
            // one toolbar capsule: each control its own clear spot, nothing blends into its neighbour
            HStack(spacing: 0) {
                Menu {
                    Picker("Sort", selection: $set.t.sort) { Label("Recent", systemImage: "clock").tag("recent"); Label("Name", systemImage: "textformat").tag("name") }
                    Toggle(isOn: $set.t.starOnly) { Label("Starred only", systemImage: "star") }
                    if !ai.allTags.isEmpty {
                        Picker(selection: $ui.topic) {
                            Text("All topics").tag(String?.none)
                            ForEach(ai.allTags, id: \.self) { Text($0).tag(String?.some($0)) }
                        } label: { Label("Topic", systemImage: "tag") }
                        .pickerStyle(.menu)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: set.t.starOnly ? "star.fill" : "arrow.up.arrow.down").font(.system(size: 14, weight: .semibold)).foregroundStyle(set.t.starOnly ? .yellow : Color.primary)
                        if !compact { Text(ui.topic.map { "#" + $0 } ?? (set.t.sort == "name" ? "Name" : "Recent")).font(.system(size: 15, weight: .medium)).lineLimit(1) }
                    }
                    .foregroundStyle(ui.topic != nil ? Color.accentColor : Color.primary).padding(.horizontal, compact ? 12 : 14).frame(height: 40).contentShape(Rectangle())
                    .accessibilityLabel("Sort and filter")
                }
                .buttonStyle(.plain)
                bar
                Button { withAnimation(.snappy) { ui.picking.toggle(); if !ui.picking { ui.picked = [] } } } label: {
                    Text(ui.picking ? "Done" : "Select").font(.system(size: 15, weight: .semibold)).foregroundStyle(ui.picking ? Color.accentColor : Color.primary)
                        .padding(.horizontal, 14).frame(height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                bar
                ReportButton(size: 40)
                headIcon("puzzlepiece.extension", "Add-ons") { showStore = true }
                if !compact { headIcon("folder", "Show in Files") { lib.showInFiles(folder) } }
                Button { ui.modal = .settings } label: {
                    Ic(name: "gear", size: 19).frame(width: 44, height: 40).contentShape(Rectangle()).accessibilityLabel("Settings")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)
            .glass(Capsule())
            .sheet(isPresented: $showStore) { AddonStore().presentationSizing(.page) }
            // straight into a fresh notebook with your usual paper and size
            Button { quickWrite() } label: {
                Group {
                    if compact { Image(systemName: "square.and.pencil").frame(width: 30, height: 30) }
                    else { Label("Write", systemImage: "square.and.pencil").padding(.horizontal, 6).frame(height: 30) }
                }
                .font(.system(size: 16, weight: .semibold))
            }
            .appButton(prominent: true)
            .accessibilityLabel("New notebook now")
            Menu {
                Button("New notebook", systemImage: Icon.sf("notebook")) { ui.modal = .newNotebook(parent: folder) }
                Button("New whiteboard", systemImage: "rectangle.on.rectangle.angled") { if let id = lib.newBoard("Untitled whiteboard", in: folder) { lib.openDoc(id) } }
                Button("Scan document", systemImage: "doc.viewfinder") { scanning = true }
                Button("Take photo", systemImage: "camera") { shooting = true }
                Divider()
                Button("New group", systemImage: Icon.sf("group")) { ui.modal = .folder(type: .group, parent: folder, edit: nil) }
                Button("New folder", systemImage: Icon.sf("folder")) { ui.modal = .folder(type: .folder, parent: folder, edit: nil) }
                Divider()
                Button("Import files", systemImage: "square.and.arrow.down") { importGN = false; pdfTarget = nil; mergeImport = false; importing = true }
                Button("Import as one notebook", systemImage: "square.stack.3d.down.right") { importGN = false; pdfTarget = nil; mergeImport = true; importing = true }
                Button("Import from link", systemImage: "arrow.down.doc") {
                    linkText = UIPasteboard.general.url?.absoluteString ?? UIPasteboard.general.string.flatMap { $0.hasPrefix("http") ? $0 : nil } ?? ""
                    linking = true
                }
                Button("Add link", systemImage: Icon.sf("link")) { ui.modal = .link(parent: folder) }
                if compact { Divider(); Button("Show in Files", systemImage: "folder") { lib.showInFiles(folder) } }
            } label: {
                Image(systemName: "plus").font(.system(size: 19, weight: .semibold)).frame(width: 30, height: 30).accessibilityLabel("New")
            }
            .appButton(circle: true)
        }
        .padding(.bottom, 26)
        .alert("Import from link", isPresented: $linking) {
            TextField("https://…", text: $linkText).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Cancel", role: .cancel) {}
            Button("Import") { Importer.link(linkText, folder: lib.currentFolder, open: true) }
        } message: { Text("A link to a PDF or picture. Google Drive, Dropbox and OneDrive share links work too.") }
        .fullScreenCover(isPresented: $scanning) {
            ScannerView { imgs in
                scanning = false
                if let u = Capture.pdf(imgs, name: "Scan \(Capture.stamp())"), let id = lib.importPDF(u, in: lib.currentFolder) { lib.openDoc(id) }
            }.ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $shooting) {
            CameraView { img in
                shooting = false
                if let img, let u = Capture.pdf([img], name: "Photo \(Capture.stamp())"), let id = lib.importPDF(u, in: lib.currentFolder) { lib.openDoc(id) }
            }.ignoresSafeArea()
        }
    }

    // MARK: starred, recently deleted, selection
    var starredRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Starred", systemImage: "star.fill").font(.system(size: 13, weight: .bold)).kerning(0.5).foregroundStyle(.yellow)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(lib.starredItems) { it in
                        Button { lib.openAny(it.id) } label: {
                            HStack(spacing: 10) {
                                Ic(name: it.type == .folder ? "folder" : it.type.rawValue, size: 18)
                                    .foregroundStyle(it.type == .folder ? Color(hex: Folder.hex(it.color)) : it.type == .group ? Color(hex: lib.groupColor(it)) : Color.primary)
                                Text(it.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).foregroundStyle(Color.primary)
                            }
                            .padding(.horizontal, 14).frame(height: 44)
                            .glass(Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { ItemMenu(item: it) }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.bottom, 22)
    }

    @ViewBuilder var trashLink: some View {
        let n = lib.trashed().count
        if n > 0 {
            Button { ui.modal = .trash } label: {
                Label("Recently Deleted · \(n)", systemImage: "trash").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.secondary)
                    .padding(.horizontal, 14).frame(height: 40).glass(Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
        }
    }

    /// Actions for the picked items.
    var pickBar: some View {
        let ids = Array(ui.picked)
        let all = list.map(\.id)
        let allStarred = !ids.isEmpty && ids.allSatisfy { lib.isStarred($0) }
        return GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button(ui.picked.count == all.count && !all.isEmpty ? "None" : "All") {
                    ui.picked = ui.picked.count == all.count ? [] : Set(all)
                }
                .font(.system(size: 15, weight: .semibold)).padding(.horizontal, 16).frame(height: 48)
                .buttonStyle(.plain).foregroundStyle(Color.primary)
                .surface(in: Capsule())
                HStack(spacing: 0) {
                    Text(ids.isEmpty ? "Pick items" : "\(ids.count) picked").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 14).foregroundStyle(Color.primary)
                    act(allStarred ? "star.slash" : "star", allStarred ? "Unstar" : "Star") {
                        for id in ids where lib.isStarred(id) == allStarred { lib.toggleStar(id) }
                    }
                    act("folder", "Move") { ui.modal = .moveMany(ids) }
                    act("rectangle.stack.badge.plus", "Group") {
                        ui.groupPick = Set(ids.filter { lib.items[$0]?.type != .folder && lib.items[$0]?.type != .group })
                        ui.modal = .folder(type: .group, parent: folder, edit: nil)
                    }
                    act("plus.square.on.square", "Duplicate") { for id in ids { lib.duplicate(id) }; ui.picked = [] }
                    act("trash", "Delete", red: true) { lib.trashWithUndo(ids); ui.picked = []; ui.picking = false }
                }
                .padding(.horizontal, 6)
                .surface(in: Capsule())
                .disabled(ids.isEmpty)
            }
        }
    }
    func act(_ sf: String, _ l: String, red: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            VStack(spacing: 2) {
                Image(systemName: sf).font(.system(size: 17, weight: .semibold))
                Text(l).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(red ? Color.red : Color.primary)
            .frame(width: 64, height: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func quickWrite() {
        let name = "Notes " + Date().formatted(.dateTime.month(.abbreviated).day())
        if let id = lib.newNotebook(name, in: folder, paper: nil, size: set.t.lastSize) { lib.openDoc(id) }
    }

    func crumb(_ s: String, id: String?, last: Bool) -> some View {
        Button { lib.go(.library(id)) } label: {
            Text(s).font(.system(size: 30, weight: .bold)).kerning(-0.6).foregroundStyle(last ? Color.primary : Color.secondary).padding(.horizontal, 6).padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        // drop on a folder name up the path to move things there
        .dropDestination(for: String.self) { payload, _ in
            guard !last else { return false }
            let ids = payload.flatMap { $0.split(separator: "\n").map(String.init) }.filter { lib.items[$0] != nil }
            for i in ids { lib.move(i, to: id) }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            ui.picked = []; ui.picking = false
            return !ids.isEmpty
        }
    }

    // MARK: grid
    var list: [Item] {
        let q = lib.query.trimmingCharacters(in: .whitespaces).lowercased()
        let base = q.isEmpty ? lib.kids(folder) : lib.items.values.filter { $0.name.lowercased().contains(q) }
        var l = lib.sorted(Array(base), by: set.t.sort)
        if set.t.starOnly { l = l.filter { lib.isStarred($0.id) } }
        if let tg = ui.topic { l = (q.isEmpty ? Array(lib.items.values) : l).filter { ai.info[$0.id]?.tags.contains(tg) == true }; l = lib.sorted(l, by: set.t.sort) }
        // "#topic" in the search box
        if q.hasPrefix("#"), q.count > 1 { let tg = String(q.dropFirst()); l = lib.sorted(lib.items.values.filter { ai.info[$0.id]?.tags.contains { $0.hasPrefix(tg) } == true }, by: set.t.sort) }
        // starred things first, otherwise in the chosen order
        return l.filter { lib.isStarred($0.id) } + l.filter { !lib.isStarred($0.id) }
    }

    @ViewBuilder var grid: some View {
        let l = list
        if l.isEmpty {
            if lib.query.trimmingCharacters(in: .whitespaces).isEmpty {
                VStack(spacing: 6) {
                    Text(folder == nil ? "No notes" : "Empty folder").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.primary)
                    HStack(spacing: 10) {
                        Button("New notebook") { ui.modal = .newNotebook(parent: folder) }.appButton(prominent: true)
                        Button("New group") { ui.modal = .folder(type: .group, parent: folder, edit: nil) }.appButton()
                    }
                    .padding(.top, 14)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 60)
            } else if hits.isEmpty {
                VStack(spacing: 6) {
                    Text("No results").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.primary)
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
                    Text("IN NOTES").font(.system(size: 13, weight: .bold)).kerning(0.65).foregroundStyle(Color.secondary)
                    Text(hits.count >= 300 ? "300+" : "\(hits.count)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary.opacity(0.7))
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
    @ObservedObject private var shares = ShareStore.shared   // the shared badge appears as soon as a share starts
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

    @State private var draft = ""
    @State private var naming = false
    @FocusState private var typing: Bool
    var picked: Bool { ui.picked.contains(item.id) }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                if ui.picking { if picked { ui.picked.remove(item.id) } else { ui.picked.insert(item.id) } }
                else { lib.openAny(item.id) }
            } label: {
                VStack(spacing: 0) {
                    thumb.scaleEffect(1.25, anchor: .bottom).frame(height: 188, alignment: .bottom).frame(maxWidth: .infinity)
                        .opacity(ui.picking && !picked ? 0.55 : 1)
                    if ui.renaming != item.id {
                        // a small star before the name for starred things (takes no extra room)
                        ((lib.isStarred(item.id) ? Text(Image(systemName: "star.fill")).foregroundColor(.yellow) + Text(" ") : Text(""))
                         + (shares.isShared(item.id) ? Text(Image(systemName: "person.2.fill")).foregroundColor(.accentColor) + Text(" ") : Text(""))
                         + Text(item.name).foregroundColor(Color.primary))
                            .font(.system(size: 15, weight: .semibold)).lineSpacing(1).multilineTextAlignment(.center).lineLimit(2).padding(.top, 10)
                        TileDescription(id: item.id)
                    } else { Color.clear.frame(height: 30).padding(.top, 10) }
                }
                .padding(.vertical, 6).padding(.horizontal, 4)
                // picked: a soft highlight behind the whole tile (no dots)
                .background(ui.picking && picked ? AnyShapeStyle(Color.accentColor.opacity(0.22)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(ui.picking && picked ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(HitStyle())
            .overlay(alignment: .bottom) {
                // rename right on the tile
                if ui.renaming == item.id {
                    HStack(spacing: 2) {
                        TextField("Name", text: $draft).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
                            .focused($typing).submitLabel(.done)
                        if item.isDoc && !Settings.shared.t.aiOff {
                            Button {
                                naming = true
                                Task { if let n = await Brain.generate(item) { draft = n }; naming = false; typing = true }
                            } label: {
                                Group { if naming { ProgressView().controlSize(.small) } else { Image(systemName: "sparkles") } }
                                    .font(.system(size: 14, weight: .semibold)).frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain).foregroundStyle(Color.accentColor).disabled(naming)
                            .accessibilityLabel("Generate a name")
                        }
                    }
                        .padding(.horizontal, 10).frame(height: 34)
                        .fieldBG()
                        .padding(.bottom, 4)
                        .onAppear { draft = item.name; typing = true }
                        .onSubmit(commitRename)
                        // (a beat later, so tapping Generate doesn't count as leaving the field)
                        .onChange(of: typing) { _, f in if !f { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if !typing && !naming { commitRename() } } } }
                }
            }
            .contextMenu { if !ui.picking { ItemMenu(item: item) } }
            // dragging a picked item takes everything picked along
            .draggable(ui.picking && picked ? ui.picked.sorted().joined(separator: "\n") : item.id)
            .dropDestination(for: String.self) { payload, _ in
                let ids = payload.flatMap { $0.split(separator: "\n").map(String.init) }.filter { $0 != item.id && lib.items[$0] != nil }
                guard !ids.isEmpty else { return false }
                if item.type == .folder || item.type == .group {
                    for i in ids { lib.move(i, to: item.id) }
                } else {
                    // notebook onto notebook: make a group of them, like folders on the Home Screen
                    let docs = ids.filter { lib.items[$0]?.isDoc == true }
                    guard !docs.isEmpty else { return false }
                    let gid = lib.newFolder("New group", in: item.parent, meta: FolderMeta(type: "group", color: "blue", symbol: nil, paper: nil))
                    lib.move(item.id, to: gid)
                    for i in docs { lib.move(i, to: gid) }
                    ui.renaming = nil
                }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                ui.picked = []; ui.picking = false
                return true
            }
            HStack(spacing: 2) {
                Text(sub).font(.system(size: 13)).foregroundStyle(Color.secondary).lineLimit(1).frame(maxWidth: 130)
                Menu { ItemMenu(item: item) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.secondary).frame(width: 32, height: 28)
                }
                .buttonStyle(.plain)
            }
        }
    }

    func commitRename() {
        guard ui.renaming == item.id else { return }
        let n = draft.trimmingCharacters(in: .whitespaces)
        ui.renaming = nil
        if !n.isEmpty && n != item.name { _ = lib.rename(item.id, to: n) }
    }

    @ViewBuilder var thumb: some View {
        switch item.type {
        case .folder: FolderArt(color: item.color, symbol: item.symbol)
        case .group: GroupArt(group: item)
        case .notebook: DocThumb(item: item).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 1, y: 1).shadow(color: .black.opacity(0.28), radius: 12, y: 10)
        case .pdf: DocThumb(item: item).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text("PDF").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(Color(hex: "#e5372c"), in: RoundedRectangle(cornerRadius: 4)).padding(6)
            }
            .shadow(color: .black.opacity(0.3), radius: 1, y: 1).shadow(color: .black.opacity(0.28), radius: 12, y: 10)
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

/// Primary and destructive buttons are solid; every other button is the app's glass.
private struct PillFill: ViewModifier {
    let color: Color?
    func body(content: Content) -> some View {
        if let color { content.background(color, in: Capsule()) } else { content.surface(in: Capsule()) }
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
            .foregroundStyle(primary || danger ? .white : Color.primary)
            .padding(.horizontal, small ? 14 : 18).frame(minHeight: small ? 38 : 44)
            .modifier(PillFill(color: danger ? pal.danger : primary ? Color.accentColor : nil))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// The ··· menu for a library item (same entries as the prototype).
struct ItemMenu: View {
    let item: Item
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @ObservedObject private var locks = Locks.shared
    var body: some View {
        if Locks.blocked(item.id) {
            // locked: only what doesn't need its content (copies and exports would need it unlocked first)
            Button("Unlock", systemImage: "faceid") { Task { if await Locks.shared.unlock(item.id) { lib.openAny(item.id) } } }
            if Settings.shared.t.locked.contains(item.id) { Button("Remove lock", systemImage: "lock.open") { Task { await Locks.shared.removeLock(item.id) } } }
            Button("Rename", systemImage: Icon.sf("rename")) { ui.renaming = item.id }
            Button("Move to…", systemImage: Icon.sf("move")) { ui.modal = .move(item.id) }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { lib.trashWithUndo([item.id]) }
        } else { full }
    }
    @ViewBuilder var full: some View {
        AIMenu(item: item)
        Button("Open", systemImage: "arrow.up.forward.app") { lib.openAny(item.id) }
        if item.isDoc && !lib.tabs.isEmpty { Button("Open in side window", systemImage: "sidebar.right") { lib.openSplit(item.id) } }
        Button(lib.isStarred(item.id) ? "Unstar" : "Star", systemImage: lib.isStarred(item.id) ? "star.slash" : "star") { lib.toggleStar(item.id) }
        Button("Rename", systemImage: Icon.sf("rename")) { ui.renaming = item.id }
        Button("Select", systemImage: "checkmark.circle") { ui.picking = true; ui.picked = [item.id] }
        if item.type == .folder || item.type == .group {
            Button("Customize…", systemImage: Icon.sf("palette")) { ui.modal = .folder(type: item.type, parent: item.parent, edit: item.id) }
            Button("Export as .zip", systemImage: "doc.zipper") { ZipExport.share(root: item.id) }
        }
        if item.type == .notebook || item.type == .pdf {
            Button("Add PDF pages…", systemImage: "doc.badge.plus") { ui.pdfInto = item.id }
            Button("Print or export…", systemImage: Icon.sf("share")) { ui.modal = .export(item.id, page: nil) }
        }
        if item.type == .notebook {
            Button("Name with AI", systemImage: Icon.sf("spark")) { Task { await Naming.name(item.id) } }
        }
        if item.type == .notebook || item.type == .folder {
            Button(ShareStore.shared.isShared(item.id) ? "Sharing…" : "Share…", systemImage: "person.2") { ui.shareItem = item.id }
        }
        Button("Show in Files", systemImage: "folder") { lib.showInFiles(item.id) }
        Button("Duplicate", systemImage: Icon.sf("dup")) { lib.duplicate(item.id) }
        if item.type != .link {
            if Settings.shared.t.locked.contains(item.id) { Button("Remove lock", systemImage: "lock.open") { Task { await Locks.shared.removeLock(item.id) } } }
            else if !Locks.isLocked(item.id) { Button("Lock with Face ID", systemImage: "lock") { Task { await Locks.shared.lock(item.id) } } }
        }
        if item.type == .notebook || item.type == .pdf { Button("Versions…", systemImage: "clock.badge.checkmark") { ui.modal = .versions(item.id) } }
        Button("Move to…", systemImage: Icon.sf("move")) { ui.modal = .move(item.id) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { lib.trashWithUndo([item.id]) }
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
                        Text("\(hit.kind)\(hit.page.map { " · page \($0 + 1)" } ?? "") · \(hit.where)").font(.system(size: 12)).foregroundStyle(Color.secondary)
                    }
                    Text(hit.snippet).font(.system(size: 14)).opacity(0.85).lineSpacing(2).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .fieldBG()
        }
        .buttonStyle(.plain)
    }
}

/// A page to scroll to once a document opens (from search, the index or bookmarks).
@MainActor enum Jump { static var pending: (String, Int, Double?)? }

/// What Apple Intelligence knows about a notebook, at the top of its long-press menu: the summary, a suggested
/// name for default-named notebooks ("Notes Dec 1"), and its topics.
struct AIMenu: View {
    let item: Item
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @ObservedObject var ai = AICache.shared
    var body: some View {
        let names = Brain.names(item)
        if !Locks.blocked(item.id), let a = ai.info[item.id], !(a.summary.isEmpty && a.title.isEmpty) {
            Section(a.summary.isEmpty ? a.title : a.summary) {
                if !names.isEmpty {
                    Menu {
                        ForEach(names, id: \.self) { n in Button(n) { _ = lib.rename(item.id, to: n) } }
                        Divider()
                        Button("Type a name…", systemImage: "pencil") { ui.renameText = names.first ?? item.name; ui.renameAsk = item.id }
                        Button("Generate a new name", systemImage: "sparkles") { Task { if let n = await Brain.generate(item, fresh: true) { ui.renameText = n; ui.renameAsk = item.id } } }
                    } label: { Label("Rename", systemImage: "sparkles") }
                }
                if !a.tags.isEmpty {
                    Menu {
                        ForEach(a.tags, id: \.self) { tg in
                            Button("#" + tg) { ui.topic = tg; lib.query = ""; lib.go(.library(nil)) }
                        }
                    } label: { Label(a.tags.map { "#" + $0 }.joined(separator: " "), systemImage: "tag") }
                }
            }
        } else {
            Button("Rename…", systemImage: "pencil") { ui.renameText = item.name; ui.renameAsk = item.id }
            if item.isDoc && !Settings.shared.t.aiOff { Button("Generate a name", systemImage: "sparkles") { Task { if let n = await Brain.generate(item) { ui.renameText = n; ui.renameAsk = item.id } } } }
        }
    }
}

/// One or two lines from Apple Intelligence under a notebook's name.
struct TileDescription: View {
    let id: String
    @ObservedObject var ai = AICache.shared
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    var body: some View {
        if set.t.aiDescribe, !Locks.blocked(id), let d = ai.info[id]?.summary, !d.isEmpty {
            Text(d).font(.system(size: 11)).foregroundStyle(Color.secondary).multilineTextAlignment(.center).lineLimit(2).padding(.top, 2)
        }
    }
}
