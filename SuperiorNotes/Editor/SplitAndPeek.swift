import SwiftUI
import UniformTypeIdentifiers

/// Read-only pages of a notebook or PDF: used for the right half when the same notebook is open twice,
/// and for the quick-view panel. Follows live edits when that notebook is open in an editor.
struct RefView: View {
    let item: Item
    var compact = false
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var nb: Notebook?
    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1

    var liveEditor: EditorController? { ui.editors.allObjects.first { $0.itemID == item.id && !$0.gone } }

    @ObservedObject private var locks = Locks.shared
    var body: some View {
        if Locks.blocked(item.id) { LockedView(id: item.id, compact: true) } else { pages }
    }
    var pages: some View {
        GeometryReader { geo in
            let w = max(120, (geo.size.width - 24) * scale)
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 14) {
                    if let nb {
                        ForEach(Array(nb.pages.enumerated()), id: \.element.id) { i, p in
                            RefPage(page: p, nb: nb, pkg: item.url, width: w, n: i + 1)
                        }
                    }
                }
                .padding(12)
            }
            .simultaneousGesture(MagnifyGesture().onChanged { v in scale = min(3, max(0.6, base * v.magnification)) }.onEnded { _ in base = scale })
        }
        .onAppear(perform: reload)
        .onChange(of: item.id) { reload() }
        // follows edits made in the open notebook (told when it saves; no polling)
        .onReceive(NotificationCenter.default.publisher(for: .snDocSaved)) { n in
            if (n.object as? String) == item.id, let e = liveEditor, e.rev != lastRev { lastRev = e.rev; nb = e.nb }
        }
    }
    @State private var lastRev = -1
    func reload() { nb = liveEditor?.nb ?? NotebookFile.load(item.url) }
}

/// One page, rendered off the main thread and redrawn when its ink changes.
struct RefPage: View {
    let page: Page
    let nb: Notebook
    let pkg: URL
    let width: CGFloat
    let n: Int
    @State private var img: UIImage?
    var sig: String { "\(page.id):\(page.strokes.count):\(page.strokes.last?.pts.count ?? 0):\(page.images.count):\(page.paper ?? nb.paper):\(Int(width / 200))" }
    var body: some View {
        let h = width * CGFloat(page.height) / Ink.PW
        ZStack(alignment: .bottomTrailing) {
            Group { if let img { Image(uiImage: img).resizable() } else { Color.white } }
                .frame(width: width, height: max(h, 10))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
            Text("\(n)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.gray).padding(6)
        }
        // drawn when it scrolls into view, let go when it scrolls out (a long PDF kept every page it had shown,
        // about 20 MB each, and that's what ran an 8 GB iPad out of memory), and at most ~1400 px wide
        .task(id: sig) {
            let p = page, b = nb, u = pkg, px = min(Power.lite ? 1000 : 1400, width * 2)
            img = await Task.detached(priority: .userInitiated) { PageRenderer.image(page: p, nb: b, pkg: u, width: px) }.value
        }
        .onDisappear { img = nil }
    }
}

/// The right half of split screen.
struct SplitPane: View {
    let left: String
    let right: String
    @EnvironmentObject var lib: Library
    @Environment(\.pal) var pal
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let it = lib.items[right] {
                if right == left {
                    // same notebook on both sides: a second view you can write in
                    if let e = Tools.editor(left) { MirrorHost(ctrl: e).ignoresSafeArea(edges: .bottom).background(DeskBackground()) }
                    else { RefView(item: it).background(DeskBackground()) }
                }
                else { DocHost(item: it, showsRail: false).id("R:" + right) }
            }
            Button { withAnimation(.snappy) { lib.split = nil } } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34)
            }
            .appButton(circle: true)
            .accessibilityLabel("Close right side")
            .padding(.top, 14).padding(.leading, 14)
        }
    }
}

/// What the quick view shows.
enum PeekSource: Equatable {
    case doc(String)
    case file(URL)
    case web(URL)
    case video(URL)
}

/// Quick view: slides in from the right (tab bar button or swipe from the edge). Shows a notebook,
/// a PDF or picture from Files, or a website. Remembers what it showed.
struct PeekLayer: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @AppStorage("peek.web") private var lastURL = "https://www.google.com"
    @State private var src: PeekSource?
    @State private var importing = false
    @State private var address = ""
    @State private var webAsk = false
    @State private var asVideo = false

    // What the side window offers, most useful first: what belongs with the notebook you're in (its group's
    // assignment PDF, links, other notebooks), your other open tabs, then what you used recently. The notebook
    // already on the main screen isn't offered (it would only show read-only).
    var activeItem: Item? { activeID.flatMap { lib.items[$0] } }
    var group: Item? { activeItem?.parent.flatMap { lib.items[$0] }.flatMap { $0.type == .group ? $0 : nil } }
    var mates: [Item] {
        guard let g = group else { return [] }
        return lib.kids(g.id).filter { $0.id != activeID && [.notebook, .pdf, .link].contains($0.type) }
            .sorted { ($0.type == .pdf ? 0 : $0.type == .link ? 2 : 1, $0.name) < ($1.type == .pdf ? 0 : $1.type == .link ? 2 : 1, $1.name) }
    }
    var otherTabs: [Item] {
        let m = Set(mates.map(\.id))
        return lib.tabs.compactMap { lib.items[$0] }.filter { $0.id != activeID && !m.contains($0.id) && ($0.type == .notebook || $0.type == .pdf) }
    }
    var recent: [Item] {
        let skip = Set(mates.map(\.id) + otherTabs.map(\.id) + [activeID ?? ""])
        return Array(lib.items.values.filter { ($0.type == .notebook || $0.type == .pdf) && !skip.contains($0.id) }.sorted { $0.modified > $1.modified }.prefix(8))
    }
    var docs: [Item] { mates.filter { $0.type != .link } + otherTabs + recent }
    /// The course folder the notebook is in (above its group, if it's in one).
    var folder: Item? {
        guard var p = activeItem?.parent.flatMap({ lib.items[$0] }) else { return nil }
        if p.type == .group, let up = p.parent.flatMap({ lib.items[$0] }) { p = up }
        return p.type == .group ? nil : p
    }
    var folderMates: [Item] {
        guard let f = folder else { return [] }
        let skip = Set(mates.map(\.id) + otherTabs.map(\.id) + [activeID ?? ""])
        return Array(lib.kids(f.id).filter { ($0.type == .notebook || $0.type == .pdf) && !skip.contains($0.id) }.sorted { $0.modified > $1.modified }.prefix(8))
    }
    /// The menu's lists, taken when the side window opens or the main notebook changes, so they don't reshuffle
    /// every time something saves (they were sorted by last change, and the open menu jumped around while writing).
    struct Offer: Equatable { var group = ""; var mates: [String] = []; var tabs: [String] = []; var folder = ""; var inFolder: [String] = []; var recent: [String] = [] }
    @State private var offer = Offer()
    func takeOffer() {
        let f = folderMates, skip = Set(f.map(\.id))
        offer = Offer(group: group?.name ?? "", mates: mates.map(\.id), tabs: otherTabs.map(\.id), folder: folder?.name ?? "",
                      inFolder: f.map(\.id), recent: recent.filter { !skip.contains($0.id) }.prefix(6).map(\.id))
    }
    func items(_ ids: [String]) -> [Item] { ids.compactMap { lib.items[$0] } }
    var shownID: String? { if case .doc(let id) = src { return id }; return nil }
    func show(_ it: Item) {
        if it.type == .link { if let l = it.link, let u = URL(string: l) { src = .web(u) } }
        else { src = .doc(it.id) }
    }
    @ViewBuilder func pick(_ it: Item) -> some View {
        Button { show(it) } label: {
            if shownID == it.id { Label(it.name, systemImage: "checkmark") } else { Label(it.name, systemImage: Icon.sf(it.type.rawValue)) }
        }
    }
    /// The side notebook goes to the main screen and the main one comes over here. Both are saved first, so
    /// neither new view opens an older copy.
    func swapSides() {
        guard let side = shownID, let main = activeID, side != main else { return }
        Tools.editor(side)?.flush(); Tools.editor(main)?.flush()
        src = .doc(main)
        lib.openAny(side)
    }
    func openInMain() {
        guard let side = shownID else { return }
        Tools.editor(side)?.flush()
        withAnimation(Motion.panel) { ui.peek = false }
        lib.openAny(side)
    }
    var title: String {
        switch src {
        case .doc(let id): return lib.items[id]?.name ?? "Notebook"
        case .file(let u): return u.deletingPathExtension().lastPathComponent
        case .web(let u): return u.host() ?? "Website"
        case .video(let u): return u.host() ?? "Video"
        case nil: return "Quick view"
        }
    }

    @AppStorage("peek.w") private var savedW: Double = 0
    @AppStorage("peek.write") private var writes = false
    @State private var dragW: CGFloat?
    @State private var pageOver = false

    func width(_ full: CGFloat) -> CGFloat {
        let w = dragW ?? (savedW > 0 ? CGFloat(savedW) : full * 0.46)
        return min(max(w, 340), full * 0.8)
    }
    var peekDoc: String? { if case .doc(let id) = src, id != activeID, id != lib.split, lib.items[id]?.type != .link { return id }; return nil }

    var body: some View {
        GeometryReader { geo in
        HStack(spacing: 0) {
            Spacer(minLength: 0)
                .onChange(of: ui.peek ? width(geo.size.width) : 0, initial: true) { _, w in ui.peekWidth = w }
            if ui.peek {
                HStack(spacing: 0) {
                    // drag the edge to make it wider or narrower
                    Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 4, height: 44)
                        .frame(width: 14).frame(maxHeight: .infinity).contentShape(Rectangle())
                        .gesture(DragGesture(coordinateSpace: .global)
                            .onChanged { g in dragW = geo.size.width - g.location.x - 6 }
                            .onEnded { _ in if let d = dragW { savedW = Double(min(max(d, 340), geo.size.width * 0.8)) }; dragW = nil })
                        .accessibilityLabel("Resize quick view")
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Menu {
                                if !offer.mates.isEmpty { Section(offer.group) { ForEach(items(offer.mates)) { pick($0) } } }
                                if !offer.tabs.isEmpty { Section("Open tabs") { ForEach(items(offer.tabs)) { pick($0) } } }
                                if !offer.inFolder.isEmpty { Section(offer.folder) { ForEach(items(offer.inFolder)) { pick($0) } } }
                                if !offer.recent.isEmpty { Section("Recent") { ForEach(items(offer.recent)) { pick($0) } } }
                                Section {
                                    Button("From Files…", systemImage: "folder") { importing = true }
                                    Button("Website…", systemImage: "safari") { address = lastURL; asVideo = false; webAsk = true }
                                    Button("Video…", systemImage: "play.rectangle") { address = ""; asVideo = true; webAsk = true }
                                }
                                if let id = shownID, id != activeID, lib.items[id]?.type != .link {
                                    Section {
                                        if activeID != nil { Button("Swap with main screen", systemImage: "arrow.left.arrow.right") { swapSides() } }
                                        Button("Open on main screen", systemImage: "arrow.up.left.and.arrow.down.right") { openInMain() }
                                    }
                                }
                            } label: {
                                Label(title, systemImage: "chevron.down").labelStyle(TrailingIcon()).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    .padding(.horizontal, 10).frame(height: 30)
                            }
                            .appButton()
                            Spacer(minLength: 0)
                            if let id = peekDoc {
                                Button {
                                    writes.toggle()
                                    Tools.editor(id).map { e in if e.inPeek { e.viewOnly = !writes } }
                                } label: {
                                    Image(systemName: writes ? "pencil" : "pencil.slash").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 30)
                                }
                                .appButton(circle: true)
                                .accessibilityLabel(writes ? "Writing on — tap to only read" : "Reading only — tap to write")
                            }
                            Button { withAnimation(Motion.panel) { ui.peek = false } } label: {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                            }
                            .appButton(circle: true).accessibilityLabel("Close quick view")
                        }
                        Group {
                            switch src {
                            case .doc(let id):
                                if let it = lib.items[id] {
                                    // a notebook already open on screen is shown read-only (one editor per notebook); anything else can be written on
                                    if id == activeID || id == lib.split || it.type == .link { RefView(item: it, compact: true).id(id) }
                                    else { DocHost(item: it, showsRail: false, peek: true).id("P:" + id).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                                }
                            case .file(let u): FileRef(url: u).id(u)
                            case .web(let u): WebRef(url: u, asVideo: { src = .video($0) }).id(u).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            case .video(let u): VideoRef(url: u).id(u)
                            case nil:
                                ContentUnavailableView {
                                    Label("Nothing open", systemImage: "rectangle.righthalf.inset.filled")
                                } actions: {
                                    if let d = mates.first ?? otherTabs.first ?? recent.first { Button("Open \(d.name)") { show(d) }.appButton() }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.vertical, 5).padding(.trailing, 5)
                }
                .frame(width: width(geo.size.width))
                .frame(maxHeight: .infinity)
                // pages dragged out of the index: copied into the notebook shown here
                .overlay { if pageOver { RoundedRectangle(cornerRadius: UIK.panel).strokeBorder(Color.accentColor, lineWidth: 3).allowsHitTesting(false) } }
                .onDrop(of: [.plainText], delegate: PageDrop(over: $pageOver) { _ in
                    if let id = shownID, let src = PageDrag.pkg { PageTransfer.copy(PageDrag.pages, from: src, to: id) }
                })
                // a content pane, not a control: solid, not glass (Apple keeps glass for the controls that float
                // over content), so its own bars and buttons are never glass on glass
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: UIK.panel, style: .continuous))
                .padding(.vertical, 4).padding(.trailing, 4)
                .gesture(DragGesture(minimumDistance: 30).onEnded { g in
                    if g.translation.width > 80 && abs(g.translation.height) < 60 { withAnimation(Motion.panel) { ui.peek = false } }
                })
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        }
        .animation(Motion.panel, value: ui.peek)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image]) { r in
            guard case .success(let u) = r else { return }
            // keep a private copy so it still opens later
            let acc = u.startAccessingSecurityScopedResource(); defer { if acc { u.stopAccessingSecurityScopedResource() } }
            let d = FileManager.default.temporaryDirectory.appendingPathComponent("peek", isDirectory: true)
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            let dst = d.appendingPathComponent(u.lastPathComponent)
            try? FileManager.default.removeItem(at: dst)
            if (try? FileManager.default.copyItem(at: u, to: dst)) != nil { src = .file(dst) }
        }
        .alert(asVideo ? "Video" : "Website", isPresented: $webAsk) {
            TextField("Address", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Open") {
                var a = address.trimmingCharacters(in: .whitespaces)
                if !a.contains("://") { a = a.contains(".") && !a.contains(" ") ? "https://" + a : "https://www.google.com/search?q=" + (a.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? a) }
                if let u = URL(string: a) { if asVideo { src = .video(u) } else { lastURL = a; src = .web(u) } }
            }
        }
        .onAppear {
            takeOffer()
            if lib.split != nil { lib.split = nil }    // split view is retired; the side window does this now
            if let u = ui.peekVideo { src = .video(u); ui.peekVideo = nil }
            else if let u = ui.peekWeb { src = .web(u); ui.peekWeb = nil }
            else if let p = ui.peekOpen { src = .doc(p); ui.peekOpen = nil }
            // nothing chosen yet: the group's assignment (its PDF) if you're in a group, else your last other tab
            else if src == nil, let d = mates.first(where: { $0.type == .pdf }) ?? mates.first ?? otherTabs.first ?? recent.first { show(d) }
        }
        .onChange(of: activeID) { _, _ in takeOffer() }
        .onChange(of: lib.tabs) { _, _ in takeOffer() }
        .onChange(of: ui.peek) { _, on in if on { takeOffer() } }
        .onChange(of: ui.peekOpen) { _, p in if let p { src = .doc(p); ui.peekOpen = nil } }
        // the notebook shown here was renamed or moved: it stays (the window went empty)
        .onReceive(NotificationCenter.default.publisher(for: .snMoved)) { n in
            guard let a = n.userInfo?["from"] as? String, let b = n.userInfo?["to"] as? String, let id = shownID, id == a || id.hasPrefix(a + "/") else { return }
            src = .doc(b + String(id.dropFirst(a.count)))
        }
        .onChange(of: ui.peekVideo) { _, u in if let u { src = .video(u); ui.peekVideo = nil } }
        .onChange(of: ui.peekWeb) { _, u in if let u { src = .web(u); ui.peekWeb = nil } }
    }
    var activeID: String? { if case .doc(let id) = lib.view { return id }; return nil }
}

struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 6) { configuration.title; configuration.icon.font(.caption.weight(.bold)) } }
}

import PDFKit
import WebKit

/// A PDF or picture from Files.
struct FileRef: View {
    let url: URL
    var body: some View {
        if url.pathExtension.lowercased() == "pdf" { PDFRef(url: url) }
        else if let img = UIImage(contentsOfFile: url.path) {
            ScrollView([.vertical]) { Image(uiImage: img).resizable().scaledToFit() }
        } else { ContentUnavailableView("Can't open this file", systemImage: "doc.questionmark") }
    }
}
struct PDFRef: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView(); v.autoScales = true; v.displayMode = .singlePageContinuous; v.backgroundColor = .clear
        v.document = PDFDocument(url: url); return v
    }
    func updateUIView(_ v: PDFView, context: Context) {}
}
/// A website, with back / forward.
struct WebRef: View {
    let url: URL
    var asVideo: ((URL) -> Void)? = nil
    @State private var web = WKWebView()
    var body: some View {
        VStack(spacing: 6) {
            WebBox(web: web, url: url)
            HStack(spacing: 6) {
                Button { web.goBack() } label: { Image(systemName: "chevron.backward").frame(width: 30, height: 30) }.appButton(circle: true)
                Button { web.goForward() } label: { Image(systemName: "chevron.forward").frame(width: 30, height: 30) }.appButton(circle: true)
                Spacer()
                if let v = asVideo {
                    Button("Video", systemImage: "play.rectangle") { v(web.url ?? url) }.appButton().font(.subheadline)
                }
                Menu {
                    Button("Save page as a notebook", systemImage: "square.and.arrow.down") { save(asPages: false) }
                    Button("Add page to this notebook", systemImage: "doc.badge.plus") { save(asPages: true) }
                } label: { Image(systemName: "square.and.arrow.down").frame(width: 30, height: 30) }
                .appButton(circle: true).accessibilityLabel("Save page")
                Button { web.reload() } label: { Image(systemName: "arrow.clockwise").frame(width: 30, height: 30) }.appButton(circle: true)
            }
        }
    }
}
extension WebRef {
    /// The page as it looks now (signed in, scrolled content and all) as PDF pages.
    func save(asPages: Bool) {
        let data = Web.pdf(of: web)
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("web-\(UUID().uuidString).pdf")
        guard (try? data.write(to: f)) != nil else { UIState.shared.say("Couldn't save the page"); return }
        let name = (web.title ?? "").isEmpty ? (web.url?.host() ?? "Web page") : web.title!
        if asPages, let ed = UIState.shared.editor {
            ed.insertPDF(f, after: ed.cp)
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { try? FileManager.default.removeItem(at: f) }
        } else {
            let lib = Library.shared
            if let id = lib.importPDF(f, in: lib.currentFolder, name: name) { UIState.shared.say("Saved \(lib.items[id]?.name ?? name)") }
            try? FileManager.default.removeItem(at: f)
        }
    }
}
struct WebBox: UIViewRepresentable {
    let web: WKWebView
    let url: URL
    func makeUIView(context: Context) -> WKWebView { web.allowsBackForwardNavigationGestures = true; web.load(URLRequest(url: url)); return web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
