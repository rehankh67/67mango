import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The index: every page as a thumbnail with a scrubber down the side, the notebook's index and
/// comments, and search across this notebook or everything. Opened by the Index button.
struct Navigator: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var lib: Library
    @Environment(\.pal) var pal
    @State private var tab = "pages"
    @State private var q = ""
    @State private var everywhere = false
    @State private var hits: [SearchHit] = []
    @State private var searching = false
    @State private var scrub: Int?
    @State private var selecting = false
    @State private var chosen = Set<String>()       // pages picked in Select
    @State private var dropOn: String?              // a dragged page will land before this one

    var body: some View {
        OnDoc(pulse: ed.pulse) { content }
    }
    var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(lib.items[ed.itemID]?.name ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(ed.nb.pages.count) pages").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondary)
                Button { withAnimation(Motion.panel) { ed.fly = nil } } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                }
                .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Close index")
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.secondary)
                TextField(everywhere ? "Search everything" : "Search this notebook", text: $q)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondary) }.buttonStyle(.plain) }
            }
            .font(.system(size: 15)).padding(.horizontal, 12).frame(height: 36)
            .fieldBG(capsule: true)
            Picker("Where", selection: $everywhere) {
                Text("This notebook").tag(false)
                Text("Everything").tag(true)
            }
            .pickerStyle(.segmented)
            if !q.trimmingCharacters(in: .whitespaces).isEmpty {
                results
            } else {
                Picker("Show", selection: $tab) {
                    Text("Pages").tag("pages")
                    Text("Index").tag("index")
                }
                .pickerStyle(.segmented)
                if tab == "pages" { pages } else { ScrollView { IndexFly(ed: ed).padding(.horizontal, 2) }.scrollBounceBehavior(.basedOnSize) }
            }
        }
        .padding(12)
        .task(id: "\(q)|\(everywhere)") { await find() }
    }

    // MARK: pages + scrubber
    /// Every page: tap to go there, drag one onto another to move it there, hold for more. Select picks several
    /// to move, duplicate, change or delete together. Add a page or a PDF at the bottom.
    var pages: some View {
        VStack(spacing: 8) {
            pageBar
            HStack(alignment: .top, spacing: 6) {
                ScrollViewReader { sp in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(Array(ed.nb.pages.enumerated()), id: \.element.id) { j, p in thumb(j, p).id(j) }
                            // drop here: to the end
                            Color.clear.frame(height: 28)
                                .overlay(alignment: .top) { if dropOn == "end" { Capsule().fill(Color.accentColor).frame(height: 3) } }
                                .onDrop(of: [.plainText], delegate: PageDrop(over: Binding(get: { dropOn == "end" }, set: { dropOn = $0 ? "end" : (dropOn == "end" ? nil : dropOn) })) { id in dropPage(id, before: ed.nb.pages.count) })
                        }
                        .padding(.horizontal, 6).padding(.vertical, 4)
                    }
                    .scrollIndicators(.hidden)         // the scrubber beside it is the scroll bar
                    .onAppear { sp.scrollTo(ed.curPage, anchor: .center) }
                    .onChange(of: scrub) { _, s in if let s { sp.scrollTo(s, anchor: .center) } }
                }
                Scrubber(count: ed.nb.pages.count, current: ed.curPage, scrub: $scrub) { j in ed.canvas?.jump(page: j, y: nil) }
            }
        }
    }

    /// Select / the selection's actions, and adding pages.
    var pageBar: some View {
        HStack(spacing: 8) {
            if selecting {
                Button(chosen.count == ed.nb.pages.count ? "None" : "All") {
                    chosen = chosen.count == ed.nb.pages.count ? [] : Set(ed.nb.pages.map(\.id))
                }
                .font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 4)
                Menu {
                    Button("Move to start", systemImage: "arrow.up.to.line") { ed.movePages(chosen, before: 0) }
                    Button("Move to end", systemImage: "arrow.down.to.line") { ed.movePages(chosen, before: ed.nb.pages.count) }
                    Button("Duplicate", systemImage: Icon.sf("dup")) { ed.duplicatePages(chosen) }
                    if ed.nb.pages.contains(where: { chosen.contains($0.id) && $0.pdf == nil }) {
                        Menu("Paper", systemImage: Icon.sf("paper")) { ForEach(Ink.papers, id: \.0) { pp in Button(pp.1) { ed.setPaper(pp.0, pages: chosen) } } }
                    }
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) { let c = chosen; chosen = []; ed.deletePages(c) }
                } label: {
                    Text(chosen.isEmpty ? "Choose pages" : "\(chosen.count) chosen").font(.system(size: 14, weight: .semibold))
                }
                .disabled(chosen.isEmpty)
                Button("Done") { selecting = false; chosen = [] }.font(.system(size: 14, weight: .bold))
            } else {
                Button { ed.addPage(after: ed.curPage) } label: { Label("Page", systemImage: "plus") }
                    .font(.system(size: 14, weight: .semibold)).accessibilityLabel("Add a page after this one")
                Button { ed.pdfAt = ed.curPage } label: { Label("PDF", systemImage: "doc.badge.plus") }
                    .font(.system(size: 14, weight: .semibold)).accessibilityLabel("Insert a PDF after this page")
                Spacer(minLength: 4)
                Button("Select") { selecting = true; chosen = [] }.font(.system(size: 14, weight: .semibold))
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 4)
    }

    func thumb(_ j: Int, _ p: Page) -> some View {
        let on = selecting ? chosen.contains(p.id) : j == ed.curPage
        return Button {
            if selecting { if chosen.contains(p.id) { chosen.remove(p.id) } else { chosen.insert(p.id) } }
            else { ed.canvas?.jump(page: j, y: nil) }
        } label: {
            VStack(spacing: 4) {
                PageThumb(pkg: ed.pkg, nb: ed.nb, page: p, rev: ed.rev)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Color.accentColor : Color.black.opacity(0.12), lineWidth: on ? 2.5 : 1))
                    .overlay(alignment: .topTrailing) {
                        if selecting {
                            Image(systemName: chosen.contains(p.id) ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
                                .foregroundStyle(chosen.contains(p.id) ? Color.accentColor : Color.secondary).background(Circle().fill(.white).padding(2)).padding(6)
                        }
                    }
                Text("\(j + 1)").font(.system(size: 12, weight: j == ed.curPage ? .bold : .medium)).monospacedDigit()
                    .foregroundStyle(j == ed.curPage ? Color.accentColor : Color.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { if dropOn == p.id { Capsule().fill(Color.accentColor).frame(height: 3).offset(y: -6) } }
        .onDrag { PageDrag.provider(p.id) }
        .onDrop(of: [.plainText], delegate: PageDrop(over: Binding(get: { dropOn == p.id }, set: { dropOn = $0 ? p.id : (dropOn == p.id ? nil : dropOn) })) { id in dropPage(id, before: j) })
        .contextMenu { if !selecting { pageMenu(j, p) } }
    }

    @ViewBuilder func pageMenu(_ j: Int, _ p: Page) -> some View {
        Text("Page \(j + 1)")
        Button("New page before", systemImage: "arrow.up.doc") { ed.addPage(after: j - 1) }
        Button("New page after", systemImage: "arrow.down.doc") { ed.addPage(after: j) }
        Button("Insert PDF after…", systemImage: "doc.badge.plus") { ed.pdfAt = j }
        Button("Duplicate", systemImage: Icon.sf("dup")) { ed.dupPage(j) }
        Menu("Move", systemImage: "arrow.up.arrow.down") {
            if j > 0 { Button("Up one", systemImage: "arrow.up") { ed.movePages([p.id], before: j - 1) } }
            if j < ed.nb.pages.count - 1 { Button("Down one", systemImage: "arrow.down") { ed.movePages([p.id], before: j + 2) } }
            Button("To start", systemImage: "arrow.up.to.line") { ed.movePages([p.id], before: 0) }
            Button("To end", systemImage: "arrow.down.to.line") { ed.movePages([p.id], before: ed.nb.pages.count) }
        }
        if p.pdf == nil {
            Menu("Paper", systemImage: Icon.sf("paper")) { ForEach(Ink.papers, id: \.0) { pp in Button(pp.1) { ed.setPaper(pp.0, page: j) } } }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { ed.deletePages([p.id]) }.disabled(ed.nb.pages.count < 2)
    }

    /// A page dropped before page `j`: with Select on and it chosen, all the chosen pages move together.
    func dropPage(_ id: String, before j: Int) {
        dropOn = nil
        let ids: Set<String> = selecting && chosen.contains(id) ? chosen : [id]
        withAnimation(.snappy) { ed.movePages(ids, before: j) }
    }

    // MARK: search
    var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if searching && hits.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(20) }
                else if hits.isEmpty { Text("Nothing found").font(.system(size: 13)).foregroundStyle(Color.secondary).padding(10) }
                ForEach(hits.prefix(120)) { h in
                    Button { open(h) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(h.snippet).font(.system(size: 14, weight: .semibold)).lineLimit(2).foregroundStyle(Color.primary)
                            Text((everywhere ? h.name + " · " : "") + (h.page.map { "Page \($0 + 1)" } ?? h.kind) + (h.page != nil ? " · " + h.kind : ""))
                                .font(.system(size: 12)).foregroundStyle(Color.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 7).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    func find() async {
        let n = q.trimmingCharacters(in: .whitespaces)
        guard n.count >= 2 else { hits = []; return }
        searching = true
        try? await Task.sleep(nanoseconds: 220_000_000)     // wait for typing to pause
        if Task.isCancelled { return }
        // (no save first: that blocked the screen on every keystroke; search reads what's saved, at most a few seconds old)
        let docs = everywhere ? lib.allDocs : lib.items[ed.itemID].map { [$0] } ?? []
        let r = await Task.detached(priority: .userInitiated) { Search.run(n, docs: docs) }.value
        if Task.isCancelled { return }
        hits = r; searching = false
    }

    func open(_ h: SearchHit) {
        if h.doc == ed.itemID {
            if let p = h.page { ed.canvas?.jump(page: p, y: h.y.map { max(0, $0 - 60) }) }
        } else {
            if let p = h.page { Jump.pending = (h.doc, p, h.y) }
            ed.fly = nil
            lib.openDoc(h.doc)
        }
    }
}

/// A thin track: drag along it to fly through the pages, with the page number in a bubble.
struct Scrubber: View {
    let count: Int
    let current: Int
    @Binding var scrub: Int?
    let go: (Int) -> Void
    @Environment(\.pal) var pal
    var body: some View {
        GeometryReader { g in
            let h = g.size.height, n = max(count, 1)
            let at = CGFloat(scrub ?? current) / CGFloat(max(n - 1, 1)) * (h - 28) + 14
            ZStack(alignment: .top) {
                Capsule().fill(pal.field).frame(width: 6).frame(maxHeight: .infinity)
                Capsule().fill(Color.accentColor).frame(width: 10, height: 28).position(x: g.size.width / 2, y: at)
                if let s = scrub {
                    Text("\(s + 1)").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 26).background(Color.accentColor, in: Capsule())
                        .fixedSize().position(x: -24, y: at)
                }
            }
            .frame(width: g.size.width)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let j = min(n - 1, max(0, Int(((v.location.y - 14) / max(h - 28, 1) * CGFloat(n - 1)).rounded())))
                if j != scrub { scrub = j; go(j) }
            }.onEnded { _ in scrub = nil })
        }
        .frame(width: 22)
        .accessibilityElement().accessibilityLabel("Page scrubber").accessibilityValue("Page \(current + 1) of \(count)")
        .accessibilityAdjustableAction { d in
            let j = d == .increment ? min(count - 1, current + 1) : max(0, current - 1); go(j)
        }
    }
}

/// One page, drawn small off the main thread and remembered until its ink changes.
struct PageThumb: View {
    let pkg: URL
    let nb: Notebook
    let page: Page
    let rev: Int
    @State private var img: UIImage?
    static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 160; c.totalCostLimit = 120 << 20; return c }()
    var key: String { "\(pkg.path)|\(page.id)|\(OCR.sig(page))|\(page.strokes.count)|\(page.images.count)" }
    var body: some View {
        let aspect = CGFloat(page.height) / Ink.PW
        Group {
            if let img { Image(uiImage: img).resizable() } else { Rectangle().fill(Color.white.opacity(0.9)) }
        }
        .aspectRatio(1 / max(aspect, 0.1), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: key) {
            if let c = PageThumb.cache.object(forKey: key as NSString) { img = c; return }
            let k = key, p = page, n = nb, u = pkg
            let w: CGFloat = Power.lite ? 360 : 640
            let r = await Task.detached(priority: .utility) { PageRenderer.image(page: p, nb: n, pkg: u, width: w) }.value
            PageThumb.cache.setObject(r, forKey: k as NSString, cost: Int(r.size.width * r.size.height * r.scale * r.scale * 4))
            img = r
        }
    }
}

/// One feel for panels and sidebars: a soft spring, slow enough to follow, with no bounce.
enum Motion {
    // Lighter mode: short and simple, so slower iPads don't drop frames mid-animation
    static var panel: Animation { Power.lite ? .easeOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.92) }
    static var tree: Animation { Power.lite ? .easeOut(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.9) }
    static func slide(_ e: Edge) -> AnyTransition { .move(edge: e).combined(with: .opacity) }
}

/// Dragging pages in the index (same idea as dragging tabs).
enum PageDrag {
    static let prefix = "sn-page:"
    nonisolated(unsafe) static var started = Date.distantPast
    static func provider(_ id: String) -> NSItemProvider { started = Date(); return NSItemProvider(object: (prefix + id) as NSString) }
    static var recent: Bool { Date().timeIntervalSince(started) < 120 }
}
struct PageDrop: DropDelegate {
    var over: Binding<Bool>
    let act: @MainActor (String) -> Void
    func validateDrop(info: DropInfo) -> Bool { PageDrag.recent && info.hasItemsConforming(to: [.plainText]) }
    func dropEntered(info: DropInfo) { over.wrappedValue = true }
    func dropExited(info: DropInfo) { over.wrappedValue = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        over.wrappedValue = false
        guard let p = info.itemProviders(for: [.plainText]).first else { return false }
        let pre = PageDrag.prefix
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, s.hasPrefix(pre) else { return }
            let id = String(s.dropFirst(pre.count))
            Task { @MainActor in act(id) }
        }
        return true
    }
}
