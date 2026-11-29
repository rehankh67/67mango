import SwiftUI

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
    let tick = Timer.publish(every: 1.2, on: .main, in: .common).autoconnect()

    var liveEditor: EditorController? { ui.editors.allObjects.first { $0.itemID == item.id && !$0.gone } }

    var body: some View {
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
        .onReceive(tick) { _ in if let e = liveEditor, e.rev != lastRev { lastRev = e.rev; nb = e.nb } }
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
        .task(id: sig) {
            let p = page, b = nb, u = pkg, px = min(2000, width * 2)
            img = await Task.detached(priority: .userInitiated) { PageRenderer.image(page: p, nb: b, pkg: u, width: px) }.value
        }
    }
}

/// The right half of split screen.
struct SplitPane: View {
    let left: String
    let right: String
    @EnvironmentObject var lib: Library
    @Environment(\.pal) var pal
    var body: some View {
        ZStack(alignment: .top) {
            if let it = lib.items[right] {
                if right == left { RefView(item: it).background(DeskBackground()) }   // same notebook: a second view of it
                else { DocHost(item: it).id("R:" + right) }
            }
            HStack(spacing: 8) {
                Text(lib.items[right]?.name ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Button { lib.split = nil } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Close right side")
            }
            .padding(.leading, 12).padding(.trailing, 4).frame(height: 36).glassRect(14)
            .padding(.top, 8)
        }
    }
}

/// Quick view: a button on the right edge that slides in any page, or the Claude chat.
struct PeekLayer: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var open = false
    @State private var pick: String?

    var docs: [Item] {
        let tabs = lib.tabs.compactMap { lib.items[$0] }.filter { $0.type == .notebook || $0.type == .pdf }
        let rest = lib.items.values.filter { ($0.type == .notebook || $0.type == .pdf) && !lib.tabs.contains($0.id) }.sorted { $0.modified > $1.modified }
        return tabs + rest
    }

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            if open {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Menu {
                            ForEach(docs.prefix(40)) { d in Button(d.name) { pick = d.id } }
                        } label: {
                            HStack(spacing: 6) {
                                Text(pick.flatMap { lib.items[$0]?.name } ?? "Choose").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(pal.ink).padding(.horizontal, 12).frame(height: 36).glassRect(12, interactive: true)
                        }
                        Spacer()
                        Button { open = false; ui.editor?.fly = "ai" } label: { Label("Claude", systemImage: "sparkle").font(.system(size: 13, weight: .semibold)) }
                            .buttonStyle(.glass).controlSize(.small)
                        Button { open = false } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 36, height: 36).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Close quick view")
                    }
                    if let id = pick, let it = lib.items[id] { RefView(item: it, compact: true).id(id) }
                    else { Spacer() }
                }
                .padding(12)
                .frame(width: 420)
                .frame(maxHeight: .infinity)
                .glassRect(22)
                .padding(.vertical, 10).padding(.trailing, 10)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                Button { if pick == nil { pick = docs.first { $0.id != activeID }?.id }; open = true } label: {
                    Image(systemName: "sidebar.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(pal.ink)
                        .frame(width: 34, height: 64).glassRect(14, interactive: true)
                }
                .buttonStyle(.plain).accessibilityLabel("Quick view")
                .padding(.trailing, 6)
            }
        }
        .animation(.snappy(duration: 0.22), value: open)
    }
    var activeID: String? { if case .doc(let id) = lib.view { return id }; return nil }
}
