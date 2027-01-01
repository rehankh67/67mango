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
    @State private var chosen = Set<String>()       // pages picked (tap their circle, or Select in a page's menu)
    @State private var dropOn: String?              // a dragged page will land before this one
    @State private var arrange = false              // Move pages: drag pages straight away, the rest make room
    @State private var dragID: String?
    @State private var dragAt: CGPoint = .zero
    @State private var dragTarget = 0               // where it lands, among the other pages
    @State private var frames: [String: CGRect] = [:]
    @AppStorage("nav.cols") private var cols = 1    // thumbnails: one or two across
    @State private var ocr: [String: PageOCR] = [:]
    @State private var ai: AINote?

    var body: some View {
        OnDoc(pulse: ed.pulse) { content }
    }
    var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(lib.items[ed.itemID]?.name ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(ed.nb.pages.count) page\(ed.nb.pages.count == 1 ? "" : "s")").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondary)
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
    /// Every page. Tap to go there. Tap a page's circle to pick it (then tap more), and the actions for the picked
    /// pages show at the bottom. Hold a page for its menu; drag pages to move them — up or down the list, onto a
    /// tab or the side window to copy them into that notebook, or into another app as a PDF.
    var picking: Bool { !chosen.isEmpty }
    var pages: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Columns", selection: $cols) { Image(systemName: "rectangle.grid.1x2").tag(1); Image(systemName: "square.grid.2x2").tag(2) }
                    .pickerStyle(.segmented).frame(width: 96)
                Spacer(minLength: 4)
                Button { withAnimation(.snappy) { arrange.toggle(); dragID = nil } } label: {
                    Label(arrange ? "Done" : "Move", systemImage: arrange ? "checkmark" : "arrow.up.and.down.and.arrow.left.and.right")
                }
                .buttonStyle(.panel).fixedSize()
                .font(.system(size: 14, weight: .semibold))
                if !arrange { Menu {
                    Button("Blank page", systemImage: "doc.badge.plus") { ed.addPage(after: ed.nb.pages.count - 1) }
                    Button("PDF…", systemImage: "doc.richtext") { ed.pdfAsk = ed.nb.pages.count - 1 }
                } label: { Label("Add", systemImage: "plus") }
                .font(.system(size: 14, weight: .semibold)) }
            }
            .padding(.horizontal, 4)
            if arrange {
                Text(chosen.isEmpty ? "Drag a page to where it goes. Pick several first to move them together." : "Drag any picked page: all \(chosen.count) move together.")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }
            HStack(alignment: .top, spacing: 6) {
                ScrollViewReader { sp in
                    ScrollView {
                        if arrange {
                            arrangeGrid
                        } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: max(1, cols)), spacing: 6) {
                            ForEach(Array(ed.nb.pages.enumerated()), id: \.element.id) { j, p in
                                VStack(spacing: 0) {
                                    if j > 0 && cols == 1 { gap(j) }
                                    thumb(j, p).id(j)
                                }
                            }
                        }
                        }
                        // drop here: to the end
                        Color.clear.frame(height: 40)
                            .overlay(alignment: .top) { if dropOn == "end" { Capsule().fill(Color.accentColor).frame(height: 3) } }
                            .onDrop(of: [.plainText], delegate: PageDrop(over: Binding(get: { dropOn == "end" }, set: { dropOn = $0 ? "end" : (dropOn == "end" ? nil : dropOn) })) { ids in dropPages(ids, before: ed.nb.pages.count) })
                        .padding(.horizontal, 6)
                    }
                    .contentMargins(.horizontal, 6, for: .scrollContent)
                    .scrollIndicators(.hidden)         // the scrubber beside it is the scroll bar
                    .scrollDisabled(dragID != nil)
                    .onAppear { sp.scrollTo(ed.curPage, anchor: .center) }
                    .onChange(of: scrub) { _, s in if let s { sp.scrollTo(s, anchor: .center) } }
                }
                Scrubber(count: ed.nb.pages.count, current: ed.curPage, scrub: $scrub) { j in ed.canvas?.jump(page: j, y: nil) }
            }
            if picking { pickBar.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.snappy(duration: 0.2), value: picking)
        .onAppear { ocr = OCR.load(ed.pkg); ai = Brain.load(ed.pkg) }
        .onReceive(NotificationCenter.default.publisher(for: .snIndexed)) { n in if (n.object as? URL)?.standardizedFileURL == ed.pkg.standardizedFileURL { ocr = OCR.load(ed.pkg); ai = Brain.load(ed.pkg) } }
        // the picked pages that no longer exist (deleted, undone) drop out
        .onChange(of: ed.rev) { let ids = Set(ed.nb.pages.map(\.id)); if !chosen.isSubset(of: ids) { chosen = chosen.intersection(ids) } }
    }

    // MARK: Move pages
    /// The pages being moved (the picked ones when the dragged page is one of them).
    var moving: Set<String> { guard let d = dragID else { return [] }; return chosen.contains(d) ? chosen : [d] }
    /// The order shown while dragging: the moving pages lifted out and put back where the finger is.
    var arrangeOrder: [(Int, Page)] {
        let all = Array(ed.nb.pages.enumerated())
        guard dragID != nil else { return all }
        let mv = all.filter { moving.contains($0.element.id) }.map { ($0.offset, $0.element) }
        var rest = all.filter { !moving.contains($0.element.id) }.map { ($0.offset, $0.element) }
        rest.insert(contentsOf: mv, at: min(max(0, dragTarget), rest.count))
        return rest
    }
    var arrangeGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: max(2, cols + 1)), spacing: 10) {
            ForEach(arrangeOrder, id: \.1.id) { (j, p) in
                let lifted = moving.contains(p.id)
                VStack(spacing: 3) {
                    PageThumb(pkg: ed.pkg, nb: ed.nb, page: p, rev: ed.rev)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(lifted || chosen.contains(p.id) ? Color.accentColor : Color.black.opacity(0.12), lineWidth: lifted || chosen.contains(p.id) ? 2.5 : 1))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                                .padding(5).background(Circle().fill(.white)).padding(4)
                        }
                    Text("\(j + 1)").font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Color.secondary)
                }
                .scaleEffect(lifted ? 1.06 : 1).opacity(lifted && moving.count > 1 && p.id != dragID ? 0.6 : 1)
                .zIndex(lifted ? 1 : 0)
                .background(GeometryReader { g in Color.clear.preference(key: FramesKey.self, value: [p.id: g.frame(in: .named("arrange"))]) })
                .contentShape(Rectangle())
                .onTapGesture { if chosen.contains(p.id) { chosen.remove(p.id) } else { chosen.insert(p.id) } }
                .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("arrange"))
                    .onChanged { g in
                        if dragID == nil {
                            dragID = p.id
                            dragTarget = ed.nb.pages.prefix(j).filter { !moving.contains($0.id) }.count
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        dragAt = g.location
                        let t = target(g.location)
                        if t != dragTarget { withAnimation(.snappy(duration: 0.18)) { dragTarget = t } }
                    }
                    .onEnded { _ in
                        let ids = moving, t = dragTarget
                        // before which page (in the real list) the moving pages land
                        let rest = ed.nb.pages.enumerated().filter { !ids.contains($0.element.id) }
                        let before = t < rest.count ? rest[t].offset : ed.nb.pages.count
                        withAnimation(.snappy) { dragID = nil; ed.movePages(ids, before: before) }
                        if ids.count > 1 { chosen = [] }
                    })
            }
        }
        .coordinateSpace(name: "arrange")
        .onPreferenceChange(FramesKey.self) { frames = $0 }
        .padding(.vertical, 4)
    }
    /// How many of the other pages come before the finger (reading order: rows, then left to right).
    func target(_ pt: CGPoint) -> Int {
        let others = arrangeOrder.map(\.1).filter { !moving.contains($0.id) }
        var n = 0
        for p in others {
            guard let f = frames[p.id] else { continue }
            if f.maxY < pt.y || (f.minY <= pt.y && f.midX < pt.x) { n += 1 }
        }
        return n
    }

    /// Between two pages: + adds a page (or a PDF) right there.
    func gap(_ j: Int) -> some View {
        Menu {
            Button("Blank page here", systemImage: "doc.badge.plus") { ed.addPage(after: j - 1) }
            Button("PDF here…", systemImage: "doc.richtext") { ed.pdfAsk = j - 1 }
        } label: {
            HStack(spacing: 6) {
                Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
                Image(systemName: "plus.circle.fill").font(.system(size: 15)).foregroundStyle(Color.secondary.opacity(0.7))
                Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
            }
            .frame(height: 22).contentShape(Rectangle())
        }
        .accessibilityLabel("Add a page before page \(j + 1)")
    }

    /// What to do with the picked pages.
    var pickBar: some View {
        HStack(spacing: 4) {
            Button { chosen = [] } label: { Image(systemName: "xmark").frame(width: 30, height: 30) }.accessibilityLabel("Clear")
            Text("\(chosen.count)").font(.system(size: 14, weight: .bold)).monospacedDigit().frame(minWidth: 20)
            Spacer(minLength: 2)
            Menu {
                Button("To start", systemImage: "arrow.up.to.line") { ed.movePages(chosen, before: 0) }
                Button("To end", systemImage: "arrow.down.to.line") { ed.movePages(chosen, before: ed.nb.pages.count) }
            } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 34, height: 30) }.accessibilityLabel("Move")
            Button { ed.duplicatePages(chosen) } label: { Image(systemName: Icon.sf("dup")).frame(width: 34, height: 30) }.accessibilityLabel("Duplicate")
            Menu {
                ForEach(otherNotebooks) { it in Button(it.name, systemImage: Icon.sf(it.type.rawValue)) { PageTransfer.copy(picked.map(ed.nb.toGo), from: ed.pkg, to: it.id) } }
            } label: { Image(systemName: "doc.on.doc").frame(width: 34, height: 30) }.accessibilityLabel("Copy to another notebook")
            if ed.nb.pages.contains(where: { chosen.contains($0.id) && $0.pdf == nil }) {
                Menu { ForEach(Ink.papers, id: \.0) { pp in Button(pp.1) { ed.setPaper(pp.0, pages: chosen) } } } label: { Image(systemName: Icon.sf("paper")).frame(width: 34, height: 30) }.accessibilityLabel("Paper")
            }
            Button(role: .destructive) { let c = chosen; chosen = []; ed.deletePages(c) } label: { Image(systemName: "trash").frame(width: 34, height: 30) }
                .tint(.red).accessibilityLabel("Delete")
        }
        .font(.system(size: 15, weight: .semibold))
        .buttonStyle(.borderless)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .fieldBG()
    }
    var picked: [Page] { ed.nb.pages.filter { chosen.contains($0.id) } }
    /// Your open tabs first, then the rest by most recent.
    var otherNotebooks: [Item] {
        let tabs = lib.tabs.compactMap { lib.items[$0] }.filter { $0.id != ed.itemID && ($0.type == .notebook || $0.type == .pdf) }
        let t = Set(tabs.map(\.id))
        return tabs + lib.allDocs.filter { $0.id != ed.itemID && !t.contains($0.id) }.sorted { $0.modified > $1.modified }.prefix(12)
    }
    func title(_ p: Page) -> String? {
        if let t = ai?.pages[p.id]?.title, !t.isEmpty { return t }
        return ocr[p.id]?.lines.first { $0.text.contains { $0.isLetter } }?.text
    }

    func thumb(_ j: Int, _ p: Page) -> some View {
        let picked = chosen.contains(p.id), here = j == ed.curPage
        let marked = ed.nb.index.contains { $0.page == j && $0.kind == "bookmark" }
        return Button {
            if picking { if picked { chosen.remove(p.id) } else { chosen.insert(p.id) } }
            else { ed.hop(to: j, y: nil) }
        } label: {
            VStack(spacing: 3) {
                PageThumb(pkg: ed.pkg, nb: ed.nb, page: p, rev: ed.rev)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(picked || here ? Color.accentColor : Color.black.opacity(0.12), lineWidth: picked || here ? 2.5 : 1))
                    .overlay(alignment: .topLeading) {
                        if marked { Image(systemName: "bookmark.fill").font(.system(size: 13)).foregroundStyle(.orange).padding(6) }
                    }
                HStack(spacing: 4) {
                    Text("\(j + 1)").font(.system(size: 12, weight: here ? .bold : .medium)).monospacedDigit()
                        .foregroundStyle(here ? Color.accentColor : Color.secondary)
                    if let t = title(p) { Text(t).font(.system(size: 11)).foregroundStyle(Color.secondary).lineLimit(1) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // the pick circle: tap it to start picking pages
        .overlay(alignment: .topTrailing) {
            Button { if picked { chosen.remove(p.id) } else { chosen.insert(p.id) } } label: {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.system(size: 20, weight: .medium))
                    .foregroundStyle(picked ? Color.accentColor : Color.gray.opacity(0.6))
                    .background(Circle().fill(.white).padding(2))
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(picked ? "Unpick page \(j + 1)" : "Pick page \(j + 1)")
        }
        .overlay(alignment: .top) { if dropOn == p.id { Capsule().fill(Color.accentColor).frame(height: 3).offset(y: -5) } }
        .onDrag { dragProvider(p) }
        .onDrop(of: [.plainText], delegate: PageDrop(over: Binding(get: { dropOn == p.id }, set: { dropOn = $0 ? p.id : (dropOn == p.id ? nil : dropOn) })) { ids in dropPages(ids, before: j) })
        .contextMenu { pageMenu(j, p) }
    }

    /// Dragging a page (all the picked pages, if it's one of them): moved within the list, copied onto a tab or
    /// the side window, or dropped into another app as a PDF.
    func dragProvider(_ p: Page) -> NSItemProvider {
        let list = chosen.contains(p.id) ? picked : [p]
        let idx = ed.nb.pages.indices.filter { i in list.contains { $0.id == ed.nb.pages[i].id } }
        PageDrag.start(list.map(ed.nb.toGo), from: ed.pkg)
        let pr = NSItemProvider()
        let s = PageDrag.prefix + list.map(\.id).joined(separator: ",")
        pr.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .ownProcess) { done in done(Data(s.utf8), nil); return nil }
        let nb = ed.nb, pkg = ed.pkg
        pr.registerDataRepresentation(forTypeIdentifier: UTType.pdf.identifier, visibility: .all) { done in
            DispatchQueue.global(qos: .userInitiated).async { done(Exporter.pdf(nb, pkg: pkg, pages: idx, o: ExportOptions.load()), nil) }
            return nil
        }
        let name = lib.items[ed.itemID]?.name ?? "Pages"
        pr.suggestedName = idx.count == 1 ? "\(name) p\(idx[0] + 1)" : "\(name) pages"
        return pr
    }

    @ViewBuilder func pageMenu(_ j: Int, _ p: Page) -> some View {
        Text("Page \(j + 1)")
        Button(chosen.contains(p.id) ? "Unpick" : "Pick", systemImage: "checkmark.circle") { if chosen.contains(p.id) { chosen.remove(p.id) } else { chosen.insert(p.id) } }
        Button("New page before", systemImage: "arrow.up.doc") { ed.addPage(after: j - 1, like: j) }
        Button("New page after", systemImage: "arrow.down.doc") { ed.addPage(after: j) }
        Button("Insert PDF after…", systemImage: "doc.badge.plus") { ed.pdfAsk = j }
        Button("Duplicate", systemImage: Icon.sf("dup")) { ed.dupPage(j) }
        Menu("Copy to", systemImage: "doc.on.doc") {
            ForEach(otherNotebooks) { it in Button(it.name, systemImage: Icon.sf(it.type.rawValue)) { PageTransfer.copy([ed.nb.toGo(p)], from: ed.pkg, to: it.id) } }
        }
        Menu("Move", systemImage: "arrow.up.arrow.down") {
            if j > 0 { Button("Up one", systemImage: "arrow.up") { ed.movePages([p.id], before: j - 1) } }
            if j < ed.nb.pages.count - 1 { Button("Down one", systemImage: "arrow.down") { ed.movePages([p.id], before: j + 2) } }
            Button("To start", systemImage: "arrow.up.to.line") { ed.movePages([p.id], before: 0) }
            Button("To end", systemImage: "arrow.down.to.line") { ed.movePages([p.id], before: ed.nb.pages.count) }
        }
        if p.pdf == nil {
            Menu("Paper", systemImage: Icon.sf("paper")) { ForEach(Ink.papers, id: \.0) { pp in Button(pp.1) { ed.setPaper(pp.0, page: j) } } }
            if p.booklet, !p.isCover {
                Button("Split into 2 pages", systemImage: "rectangle.split.2x1") { ed.splitBooklet(j) }
            } else if j + 1 < ed.nb.pages.count, !ed.nb.pages[j + 1].booklet, ed.nb.pages[j + 1].pdf == nil, !p.isCover, !ed.nb.isBoard {
                Button("Make booklet with next", systemImage: "book.pages") { ed.joinBooklet(j) }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { ed.deletePages([p.id]) }.disabled(ed.nb.pages.count < 2)
    }

    /// Pages dropped before page `j` (from this notebook: moved; from another: copied in).
    func dropPages(_ ids: [String], before j: Int) {
        dropOn = nil
        let mine = Set(ed.nb.pages.map(\.id))
        if ids.allSatisfy({ mine.contains($0) }) { withAnimation(.snappy) { ed.movePages(Set(ids), before: j) } }
        else if let src = PageDrag.pkg { PageTransfer.copy(PageDrag.pages, from: src, to: ed.itemID, before: j) }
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
        let docs = everywhere ? lib.allDocs.filter { !Locks.blocked($0.id) } : lib.items[ed.itemID].map { [$0] } ?? []
        let r = await Search.find(n, docs: docs)
        if Task.isCancelled { return }
        hits = r; searching = false
    }

    func open(_ h: SearchHit) {
        if h.doc == ed.itemID {
            if let p = h.page { ed.hop(to: p, y: h.y.map { max(0, $0 - 60) }) }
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

/// Page thumbnails are drawn two at a time: opening the index used to draw every page at once, each with its
/// own bitmap and working memory (measured: a 40 MB spike).
enum ThumbQueue {
    static let q: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .utility; return q }()
    static func image(page: Page, nb: Notebook, pkg: URL, width: CGFloat) async -> UIImage {
        await withCheckedContinuation { c in q.addOperation { c.resume(returning: PageRenderer.image(page: page, nb: nb, pkg: pkg, width: width)) } }
    }
}

/// One page, drawn small off the main thread and remembered until its ink changes.
struct PageThumb: View {
    let pkg: URL
    let nb: Notebook
    let page: Page
    let rev: Int
    @State private var img: UIImage?
    @State private var px: CGFloat = 0           // drawn this many pixels wide: the size it's shown at, no bigger
    static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 120; c.totalCostLimit = 40 << 20; return c }()
    var key: String { "\(pkg.path)|\(page.id)|\(OCR.sig(page))|\(look)|\(Int(px))" }
    /// What the picture depends on besides how much ink there is: the paper and the page's shape (a new paper left the old
    /// picture in the list), and where things are and what colour (so did moving or recolouring them).
    private var look: Int {
        var h = Hasher()
        h.combine(page.paper ?? nb.paper); h.combine(page.h); h.combine(page.bs); h.combine(page.bk); h.combine(page.pdf)
        for s in page.strokes { h.combine(s.pts.prefix(2)); h.combine(s.pts.suffix(3)); h.combine(s.color); h.combine(s.w) }
        for o in page.images { h.combine(o.x); h.combine(o.y); h.combine(o.w); h.combine(o.h); h.combine(o.text); h.combine(o.color) }
        return h.finalize()
    }
    var body: some View {
        let aspect = CGFloat(page.height) / Ink.PW
        Group {
            if let img { Image(uiImage: img).resizable() } else { Rectangle().fill(Color.white.opacity(0.9)) }
        }
        .aspectRatio(1 / max(aspect, 0.1), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        // sized to the cell in steps of 64 px, so resizing the panel a little doesn't redraw them all
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            let s = UIScreen.main.scale * (Power.lite ? 0.75 : 1)
            let p = max(128, (w * s / 64).rounded(.up) * 64)
            if p != px { px = p }
        }
        .task(id: key) {
            guard px > 0 else { return }
            if let c = PageThumb.cache.object(forKey: key as NSString) { img = c; return }
            let k = key, p = page, n = nb, u = pkg
            let w: CGFloat = px
            let r = await ThumbQueue.image(page: p, nb: n, pkg: u, width: w)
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

/// Dragging pages out of the index. The pages themselves are kept here while the drag is on (a tab or the side
/// window copies them in); the drag carries only their ids, plus a PDF for other apps.
enum PageDrag {
    static let prefix = "sn-page:"
    nonisolated(unsafe) static var started = Date.distantPast
    nonisolated(unsafe) static var pages: [Page] = []
    nonisolated(unsafe) static var pkg: URL?
    static func start(_ ps: [Page], from u: URL) { pages = ps; pkg = u; started = Date() }
    static var recent: Bool { Date().timeIntervalSince(started) < 120 }
    /// The dragged page ids (empty for anything else dropped here).
    static func ids(_ s: String) -> [String] { s.hasPrefix(prefix) ? s.dropFirst(prefix.count).split(separator: ",").map(String.init) : [] }
}
struct PageDrop: DropDelegate {
    var over: Binding<Bool>
    let act: @MainActor ([String]) -> Void
    func validateDrop(info: DropInfo) -> Bool { PageDrag.recent && info.hasItemsConforming(to: [.plainText]) }
    func dropEntered(info: DropInfo) { over.wrappedValue = true }
    func dropExited(info: DropInfo) { over.wrappedValue = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        over.wrappedValue = false
        let act = self.act
        return info.readText { s in let ids = PageDrag.ids(s); if !ids.isEmpty { act(ids) } }
    }
}

private struct FramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}
