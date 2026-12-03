import SwiftUI
import UIKit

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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(lib.items[ed.itemID]?.name ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(ed.nb.pages.count) pages").font(.system(size: 12, weight: .medium)).foregroundStyle(pal.mut)
                Button { withAnimation(.easeOut(duration: 0.2)) { ed.fly = nil } } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Close index")
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(pal.mut)
                TextField(everywhere ? "Search everything" : "Search this notebook", text: $q)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(pal.mut) }.buttonStyle(.plain) }
            }
            .font(.system(size: 15)).padding(.horizontal, 12).frame(height: 36)
            .background(pal.field, in: Capsule())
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
                    Text("Files").tag("files")
                }
                .pickerStyle(.segmented)
                switch tab {
                case "pages": pages
                case "files": FileTree(current: ed.itemID) { it in ed.fly = nil; lib.openAny(it.id) }
                default: ScrollView { IndexFly(ed: ed).padding(.horizontal, 2) }.scrollBounceBehavior(.basedOnSize)
                }
            }
        }
        .padding(12)
        .task(id: "\(q)|\(everywhere)") { await find() }
    }

    // MARK: pages + scrubber
    var pages: some View {
        HStack(alignment: .top, spacing: 6) {
            ScrollViewReader { sp in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(ed.nb.pages.enumerated()), id: \.element.id) { j, p in
                            Button { ed.canvas?.jump(page: j, y: nil) } label: {
                                VStack(spacing: 4) {
                                    PageThumb(pkg: ed.pkg, nb: ed.nb, page: p, rev: ed.rev)
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(j == ed.curPage ? pal.acc : Color.black.opacity(0.12), lineWidth: j == ed.curPage ? 2.5 : 1))
                                    Text("\(j + 1)").font(.system(size: 12, weight: j == ed.curPage ? .bold : .medium)).monospacedDigit()
                                        .foregroundStyle(j == ed.curPage ? pal.acc : pal.mut)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(j)
                        }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 4)
                }
                .onAppear { sp.scrollTo(ed.curPage, anchor: .center) }
                .onChange(of: scrub) { _, s in if let s { sp.scrollTo(s, anchor: .center) } }
            }
            Scrubber(count: ed.nb.pages.count, current: ed.curPage, scrub: $scrub) { j in ed.canvas?.jump(page: j, y: nil) }
        }
    }

    // MARK: search
    var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if searching && hits.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(20) }
                else if hits.isEmpty { Text("Nothing found").font(.system(size: 13)).foregroundStyle(pal.mut).padding(10) }
                ForEach(hits.prefix(120)) { h in
                    Button { open(h) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(h.snippet).font(.system(size: 14, weight: .semibold)).lineLimit(2).foregroundStyle(pal.ink)
                            Text((everywhere ? h.name + " · " : "") + (h.page.map { "Page \($0 + 1)" } ?? h.kind) + (h.page != nil ? " · " + h.kind : ""))
                                .font(.system(size: 12)).foregroundStyle(pal.mut).lineLimit(1)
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
        ed.flush()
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
                Capsule().fill(pal.acc).frame(width: 10, height: 28).position(x: g.size.width / 2, y: at)
                if let s = scrub {
                    Text("\(s + 1)").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 26).background(pal.acc, in: Capsule())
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
    static let cache = NSCache<NSString, UIImage>()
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
            let r = await Task.detached(priority: .utility) { PageRenderer.image(page: p, nb: n, pkg: u, width: 220) }.value
            PageThumb.cache.setObject(r, forKey: k as NSString)
            img = r
        }
    }
}

/// A slim tab on the screen edge with an arrow: tap it or pull it inward to slide the AI panel out.
/// A dot shows when the AI has sent a reply you haven't seen.
struct EdgeTab: View {
    let left: Bool
    let unread: Int
    let open: () -> Void
    @State private var pull: CGFloat = 0
    var body: some View {
        ZStack {
            UnevenRoundedRectangle(topLeadingRadius: left ? 0 : 10, bottomLeadingRadius: left ? 0 : 10, bottomTrailingRadius: left ? 10 : 0, topTrailingRadius: left ? 10 : 0, style: .continuous)
                .fill(.regularMaterial)
                .overlay(UnevenRoundedRectangle(topLeadingRadius: left ? 0 : 10, bottomLeadingRadius: left ? 0 : 10, bottomTrailingRadius: left ? 10 : 0, topTrailingRadius: left ? 10 : 0, style: .continuous)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
            Image(systemName: left ? "chevron.compact.right" : "chevron.compact.left")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
            if unread > 0 { Circle().fill(Color.accentColor).frame(width: 8, height: 8).offset(y: -22) }
        }
        .frame(width: 18 + pull, height: 64)
        .shadow(color: .black.opacity(0.12), radius: 4, x: left ? 1 : -1)
        .offset(x: left ? 0 : -pull)
        .frame(width: 22, alignment: left ? .leading : .trailing)
        .contentShape(Rectangle().inset(by: -10))
        .onTapGesture(perform: open)
        .gesture(DragGesture(minimumDistance: 4).onChanged { v in
            pull = max(0, min(30, left ? v.translation.width : -v.translation.width))
        }.onEnded { v in
            let d = left ? v.translation.width : -v.translation.width
            withAnimation(.easeOut(duration: 0.18)) { pull = 0 }
            if d > 24 { open() }
        })
        .accessibilityElement().accessibilityLabel(unread > 0 ? "Open AI panel, new reply" : "Open AI panel").accessibilityAddTraits(.isButton)
        .accessibilityAction(perform: open)
    }
}
