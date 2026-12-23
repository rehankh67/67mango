import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// An open document tab: the canvas with the floating rail, options panel, page pill and selection bar.
struct DocHost: View {
    let item: Item
    var showsRail = true                   // the right side of split view uses the left side's rail
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @StateObject private var ed: EditorController
    @ObservedObject private var adds = Addons.shared
    @ObservedObject private var locks = Locks.shared
    @State private var opened = Date()

    init(item: Item, showsRail: Bool = true, peek: Bool = false) {
        self.item = item
        self.showsRail = showsRail
        // made once, by SwiftUI, the first time this tab appears. (It used to be made on every rebuild of the
        // view — each time reading and decoding the whole notebook from disk, then throwing it away.)
        _ed = StateObject(wrappedValue: {
            let e = EditorController(item: item); e.hasRail = showsRail; e.inPeek = peek
            if peek { e.viewOnly = !UserDefaults.standard.bool(forKey: "peek.write") }
            return e
        }())
    }
    /// The editor the rail works on: the side last touched (split view), otherwise this one.
    var railTarget: EditorController {
        let _ = ui.focusTick
        if lib.split != nil || ui.peek, let e = ui.editor, e !== ed, !e.gone, ui.editors.contains(e) { return e }
        return ed
    }

    var body: some View {
        Group {
            if item.type == .link { LinkView(item: item) }
            else if Locks.blocked(item.id) { LockedView(id: item.id, compact: !showsRail) }
            else { editor }
        }
    }

    /// Room beside the magnifier for the toolbars: it never covers them.
    func magInsets(_ size: CGSize, origin: CGPoint, h: CGFloat) -> EdgeInsets {
        var l: CGFloat = 10, r: CGFloat = 10, b: CGFloat = 10
        let local = ui.barFrames.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        for f in local where f.width > f.height && f.midY > size.height / 2 { b = max(b, size.height - f.minY + 8) }   // a bar along the bottom
        for f in local where f.width <= f.height && f.maxY > size.height - h - b - 10 {
            if f.midX < size.width / 2 { l = max(l, f.maxX + 8) } else { r = max(r, size.width - f.minX + 8) }
        }
        // the side window: the magnifier stays beside it, over the notebook only
        if ui.peek, ui.peekWidth > 0 { r = max(r, ui.peekWidth + 12) }
        return EdgeInsets(top: 0, leading: l, bottom: b, trailing: r)
    }

    var selKey: String {
        guard let s = ed.sel else { return "" }
        // cheap on every redraw, even with thousands of strokes selected (Select all on a full page)
        return "\(s.page):\(s.strokes.count):\(s.objects.count):\(s.strokes.hashValue ^ s.objects.hashValue)"
    }
    var menuKey: String { "\(ed.sel != nil)|\(ed.shp?.id ?? "")|\(ed.eqOpen)|\(ed.textDraft?.id ?? "")|\(ed.cropping ?? "")|\(ed.cmOpens.count)" }

    var editor: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                CanvasHost(ctrl: ed).ignoresSafeArea(edges: .bottom)
                if ed.framing { FrameBar(ed: ed).frame(maxHeight: .infinity, alignment: .bottom).transition(.move(edge: .bottom)) }
                if let ce = ed.cellEdit { CellBar(ed: ed, e: ce).padding(.top, 70).frame(maxHeight: .infinity, alignment: .top).transition(.move(edge: .top).combined(with: .opacity)) }
                if ed.magOn {
                    let h = max(230, geo.size.height * 0.36)
                    MagPanel(ed: ed, height: h, insets: magInsets(geo.size, origin: geo.frame(in: .global).origin, h: h))
                        .frame(maxHeight: .infinity, alignment: .bottom).transition(.move(edge: .bottom))
                }
                if let q = ed.quick {
                    Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { ed.quick = nil }
                    QuickMenu(ed: ed)
                        .modifier(QuickPlace(at: q, size: geo.size, origin: geo.frame(in: .global).origin))
                        .transition(.opacity)
                }
                // open comments: cards down the margin beside their markers, never on top of each other
                ForEach(marginCards(geo.size), id: \.id) { m in
                    // they step aside while the page moves and come back beside their markers when it stops
                    OnView(pulse: ed.vp) { moving, _ in
                        CommentPop(ed: ed, id: m.id).fixedSize(horizontal: false, vertical: true).modifier(StepAside(hidden: moving))
                    }.id(m.id)
                        .alignmentGuide(.leading) { _ in -m.x }
                        .alignmentGuide(.top) { _ in -m.y }
                }
                if let r = ed.selRect, ed.sel != nil {
                    if let id = ed.cropping, let o = ed.selPicture, o.id == id {
                        OnView(pulse: ed.vp) { _, _ in CropOverlay(ed: ed, obj: o, rect: r.insetBy(dx: 8, dy: 8), size: geo.size) }.id(id)
                    } else {
                        OnView(pulse: ed.vp) { moving, tick in
                            SelBar(ed: ed).modifier(StickyPlace(key: selKey, rect: r, size: geo.size, tick: tick))
                                .modifier(StepAside(hidden: moving))
                        }.transition(.opacity.combined(with: .scale(0.96)))
                    }
                }
                if let r = ed.shpRect, let sh = ed.shp, !["axes", "plot", "pts"].contains(ed.shpStroke?.kind ?? "") {
                    OnView(pulse: ed.vp) { moving, tick in
                        ShapeBar(ed: ed).modifier(StickyPlace(key: sh.id, rect: r, size: geo.size, tick: tick))
                            .modifier(StepAside(hidden: moving))
                    }.transition(.opacity.combined(with: .scale(0.96)))
                }
                if let r = ed.textRect, let d = ed.textDraft {
                    OnView(pulse: ed.vp) { moving, tick in
                        TextBar(ed: ed).modifier(StickyPlace(key: d.id, rect: r, size: geo.size, tick: tick))
                            .modifier(StepAside(hidden: moving))
                    }.transition(.opacity.combined(with: .scale(0.96)))
                }
                // graphs: the settings card sits on top of the graph; a curve's card and the points card dock under it
                if ed.shp != nil, let kind = ed.shpStroke?.kind, ["axes", "plot", "pts"].contains(kind), let gr = ed.graphRect ?? ed.shpRect {
                    OnView(pulse: ed.vp) { moving, tick in
                        Group {
                            if kind == "axes" {
                                AxisPanel(ed: ed).modifier(StickyPlace(key: (ed.shp?.id ?? "") + "a", rect: gr, size: geo.size, tick: tick))
                            } else {
                                Group { if kind == "pts" { FitPanel(ed: ed) } else { CurvePanel(ed: ed) } }
                                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in ed.canvas?.roomBelowGraph(h) }
                                    .modifier(DockPlace(rect: gr, size: geo.size))
                            }
                        }
                        .modifier(StepAside(hidden: moving))
                    }
                    .transition(.opacity.combined(with: .scale(0.97)))
                }
                if ed.presenting != nil {
                    PresentBar(ed: ed).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 24 + ui.tabBottom)
                }
                // a shared notebook catching up: a thin bar under the top bar
                if let c = ed.collab { SyncLine(c: c).padding(.top, ui.tabTop + 2) }
                // sound: recording it, or playing it back
                if ed.audioOpen {
                    AudioBar(ed: ed, player: ed.player).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 24 + ui.tabBottom).transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if let u = ed.units {
                    UnitCard(ed: ed, text: u.text).id(u.id).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, (ed.audioOpen ? 88 : 24) + ui.tabBottom).transition(.move(edge: .bottom).combined(with: .opacity))
                }
                // a copied picture: share it, save it, or put it on the page
                if let cp = ed.copied {
                    CopiedCard(ed: ed, pic: cp)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 24 + ui.tabBottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .id(cp.id)
                }
            }
            .coordinateSpace(.named("doc"))
            // menus appear and disappear with a quick fade, not a pop
            .animation(.easeOut(duration: 0.16), value: menuKey)
        }
        .onAppear {
            // the side window doesn't take over undo/redo and the toolbar just by opening
            if !ed.inPeek || ui.editor == nil { ui.editor = ed }; ui.editors.add(ed)
            ed.attachCollab()
            if let j = Jump.pending, j.0 == item.id { Jump.pending = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ed.canvas?.jump(page: j.1, y: j.2) } }
            // otherwise pick up on the page you left off on
            else { let p = LastPage.get(item.url); if p > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { if ed.curPage == 0 { ed.canvas?.jump(page: p, y: nil) } } } }
            // live pictures and tables catch up with their files
            if !ed.inPeek { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { ed.refreshLive() } }
        }
        .onDisappear { ed.close(); if ui.editor === ed { ui.editor = nil }; Awake.shared.closed(); let id = item.id; DispatchQueue.main.asyncAfter(deadline: .now() + 1) { AutoExport.one(id) } }
        .onAppear { Awake.shared.opened(); opened = Date(); _ = Counters.since }
        .onDisappear { Counters.add("openSeconds", Date().timeIntervalSince(opened)) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in Counters.add("openSeconds", Date().timeIntervalSince(opened)); opened = Date() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in opened = Date() }
        .onChange(of: set.t.awakeMode) { Awake.shared.update() }
        .onChange(of: set.t.pageNums) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.railPos) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.railPos2) { ed.canvas?.layoutPages() }
        .onChange(of: ui.barFrames) { ed.canvas?.layoutPages() }
        .onChange(of: ui.tabTop + ui.tabBottom) { ed.canvas?.layoutPages() }
        .onChange(of: ed.fly == "ai") { ed.canvas?.layoutPages() }
        .onDisappear { ui.rightPanel = 0; ed.detachCollab(); ed.player.stop() }
        .onAppear { if Recorder.shared.recording(ed.itemID) { ed.audioOpen = true } }
        .onChange(of: set.t.cols) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.freePan) { ed.canvas?.centerContent() }
        .onChange(of: ed.cmOpens.isEmpty) { ed.canvas?.refreshPins() }
        // one panel on the right at a time: opening the AI window or the index closes the side window, and back
        .onChange(of: ed.fly) { _, f in
            guard ed.hasRail, f == "ai" || f == "index", ui.peek else { return }
            withAnimation(Motion.panel) { ui.peek = false }
        }
        .onChange(of: ui.peek) { _, p in
            guard ed.hasRail, p, ed.fly == "ai" || ed.fly == "index" else { return }
            withAnimation(Motion.panel) { ed.fly = nil }
        }
        .onChange(of: ed.fly) { old, new in
            ed.canvas?.refreshMarks()
            if (old == "ai") != (new == "ai") { withAnimation(.snappy) { ed.canvas?.layoutPages() } }
        }
        .sheet(isPresented: Binding(get: { ed.linking }, set: { ed.linking = $0 })) {
            LinkPicker(ed: ed) { ed.linking = false }.environmentObject(Library.shared).presentationSizing(.form)
        }
        // Insert PDF: first the PDFs already in your library (search them), or Files
        .sheet(isPresented: Binding(get: { ed.pdfAsk != nil }, set: { if !$0 { ed.pdfAsk = nil } })) {
            PDFChooser(exclude: ed.itemID, pick: { it in
                let at = ed.pdfAsk ?? ed.curPage; ed.pdfAsk = nil
                ed.insertPDF(it.url.appendingPathComponent("source.pdf"), after: at)
            }, files: {
                let at = ed.pdfAsk ?? ed.curPage; ed.pdfAsk = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { ed.pdfAt = at }      // once the sheet has gone
            }, cancel: { ed.pdfAsk = nil })
            .environmentObject(Library.shared)
            .presentationSizing(.form)
        }
        // …from Files: its pages go after that page
        .fileImporter(isPresented: Binding(get: { ed.pdfAt != nil }, set: { if !$0 { if let a = ed.pdfAt { ed.pdfLast = a }; ed.pdfAt = nil } }), allowedContentTypes: Convert.types) { r in
            let at = ed.pdfAt ?? ed.pdfLast ?? ed.curPage
            ed.pdfAt = nil
            if case .success(let u) = r {
                if Convert.kind(u) == .pdf { ed.insertPDF(u, after: at) } else { Task { await ImportAny.pages(u, into: ed, after: at) } }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in ed.saveNow() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in ed.backgrounded(); AutoExport.one(item.id) }
    }

    @ViewBuilder var graphPanel: some View {
        if ed.shpStroke?.kind == "axes" { AxisPanel(ed: ed) }
        else if ed.shpStroke?.kind == "plot" { CurvePanel(ed: ed) }
    }

    struct Card { let id: String; let x: CGFloat; let y: CGFloat }
    /// Where each open comment card goes: right of the page if there's room, else along the right edge; stacked by marker height.
    func marginCards(_ size: CGSize) -> [Card] {
        let pins = ed.cmPins.filter { ed.cmOpens.contains($0.id) }.sorted { $0.pt.y < $1.pt.y }
        let w: CGFloat = 300, h: CGFloat = 236, gap: CGFloat = 10
        var out: [Card] = [], bottom: CGFloat = -1e9
        for p in pins {
            // beside the marker: to its right if there's room, otherwise to its left (over the page edge)
            let x = p.pt.x + 30 + w <= size.width - 12 ? p.pt.x + 30 : max(12, p.pt.x - w - 16)
            let y = max(p.pt.y - 22, bottom + gap)
            out.append(Card(id: p.id, x: x, y: y)); bottom = y + h
        }
        return out
    }

    var railParts: [Int] { (set.t.railList.firstIndex(of: "|").map { $0 < set.t.railList.count - 1 } ?? false) ? [0, 1] : [0] }
    var addonBars: [Addon] { adds.list.filter { $0.on && $0.toolbar == true && !($0.buttons ?? []).isEmpty } }
    var statusBar: some View {
        HStack(spacing: 8) {
            if let id = adds.drawMode, let a = adds.list.first(where: { $0.id == id }) {
                Button { Addons.shared.press(a) } label: {
                    HStack(spacing: 6) {
                        AddonIcon(symbol: a.symbol).foregroundStyle(.green)
                        Text("\(a.name) drawing").foregroundStyle(Color.primary)
                        Text("Done").fontWeight(.bold).foregroundStyle(Color.accentColor)
                    }
                    .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6).glass(Capsule())
                }
                .buttonStyle(.plain)
            }
            TimerSlot(s: ed.study)
            pill
        }
        .fixedSize()
    }
    var pill: some View {
        Button { withAnimation(Motion.panel) { ed.fly = ed.fly == "index" ? nil : "index" } } label: {
            OnDoc(pulse: ed.pulse) { Text("\(ed.curPage + 1) / \(ed.nb.pages.count)\(abs(ed.zoom - 1) > 0.01 ? " · \(Int((ed.zoom * 100).rounded()))%" : "")") }
                .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Color.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .glass(Capsule())
        }
        .buttonStyle(.plain)
    }

}

/// The graph panels' spot: on the side away from your writing hand, just past the toolbars on that side (they
/// used to sit under them, looking cut off), below the tab bar, and never past the screen's edges.
struct SidePlace: ViewModifier {
    let size: CGSize
    let origin: CGPoint
    let top: CGFloat
    let leftSide: Bool
    let bars: [CGRect]
    func body(content: Content) -> some View {
        func cl(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(v, max(lo, hi))) }
        let local = bars.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        let leftEdge = local.filter { $0.midX < size.width / 2 }.map(\.maxX).max().map { $0 + 12 } ?? 16
        let rightEdge = local.filter { $0.midX >= size.width / 2 }.map(\.minX).min().map { size.width - $0 + 12 } ?? 16
        return content
            .alignmentGuide(.leading) { d in leftSide ? -cl(leftEdge, 8, size.width - d.width - 8) : -cl(size.width - d.width - rightEdge, 8, size.width - d.width - 8) }
            .alignmentGuide(.top) { d in -cl(top, 8, size.height - d.height - 8) }   // one fixed spot: never follows the graph
    }
}

/// Puts a panel right beside a shape on the page (right if it fits, else left), kept on screen.
struct NearPlace: ViewModifier {
    let rect: CGRect
    let size: CGSize
    func body(content: Content) -> some View {
        func cl(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(v, max(lo, hi))) }
        return content.fixedSize()
            .alignmentGuide(.leading) { d in
                let gap: CGFloat = 16
                if rect.maxX + gap + d.width < size.width - 12 { return -(rect.maxX + gap) }
                if rect.minX - gap - d.width > 82 { return -(rect.minX - gap - d.width) }
                return -cl(rect.maxX - d.width, 82, size.width - d.width - 12)
            }
            .alignmentGuide(.top) { d in -cl(rect.minY, 12, size.height - d.height - 12) }
    }
}

/// Fades a menu out while the page or an item is moving (and makes it untouchable), then back.
struct StepAside: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content.opacity(hidden ? 0 : 1).allowsHitTesting(!hidden)
            .animation(.easeOut(duration: hidden ? 0.1 : 0.18), value: hidden)
    }
}

/// Like SelPlace, but stays where it first appeared while you work on the item (moving, resizing, changing a graph);
/// it only re-anchors for a different item or after you scroll or zoom.
struct StickyPlace: ViewModifier {
    let key: String
    let rect: CGRect
    let size: CGSize
    let tick: Int
    @State private var anchor: CGRect?
    @State private var at: String = ""
    func body(content: Content) -> some View {
        content.modifier(SelPlace(rect: anchor ?? rect, size: size))
            .onAppear { anchor = rect; at = "\(key)|\(tick)" }
            .onChange(of: "\(key)|\(tick)") { _, n in if n != at { anchor = rect; at = n } }
    }
}

/// Under a graph (its curve or points card): centred on it, just below its bottom edge; never off screen.
struct DockPlace: ViewModifier {
    let rect: CGRect
    let size: CGSize
    func body(content: Content) -> some View {
        content.fixedSize()
            .alignmentGuide(.leading) { d in -max(8, min(rect.midX - d.width / 2, size.width - d.width - 8)) }
            .alignmentGuide(.top) { d in -max(8, min(rect.maxY + 12, size.height - d.height - 8)) }
    }
}

/// The picture just copied, for a few seconds: share it (the system share sheet), save it to Photos, put it on
/// the page, or take it without the paper behind it.
struct CopiedCard: View {
    @ObservedObject var ed: EditorController
    let pic: EditorController.CopiedPic
    @EnvironmentObject var ui: UIState
    @State private var touched = false
    var body: some View {
        HStack(spacing: 14) {
            Image(uiImage: pic.image).resizable().scaledToFit().frame(width: 120, height: 84)
                .background(pic.transparent ? AnyShapeStyle(Color.gray.opacity(0.15)) : AnyShapeStyle(Color.white), in: RoundedRectangle(cornerRadius: 10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.12)))
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Picture copied").font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { withAnimation { ed.copied = nil } } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary).frame(width: 28, height: 28).background(Color.primary.opacity(0.08), in: Circle()) }
                        .buttonStyle(.plain).accessibilityLabel("Close")
                }
                HStack(spacing: 8) {
                    Button { touched = true; ui.share = ShareItems(items: [pic.image]) } label: { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(.borderedProminent)
                    Button { touched = true; UIImageWriteToSavedPhotosAlbum(pic.image, nil, nil, nil); UIState.shared.say("Saved to Photos") } label: { Label("Save", systemImage: "photo") }.buttonStyle(.bordered)
                    Button { ed.copiedToPage() } label: { Label("Add to page", systemImage: "plus.rectangle.on.rectangle") }.buttonStyle(.bordered)
                    if pic.clear != nil {
                        Toggle("Clear", isOn: Binding(get: { pic.transparent }, set: { touched = true; ed.copiedTransparent($0) })).toggleStyle(.button).buttonStyle(.bordered)
                    }
                }
                .font(.subheadline).controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 560)
        .surface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .task {
            // closes by itself unless you've used it
            try? await Task.sleep(for: .seconds(6))
            if !touched, ed.copied?.id == pic.id { withAnimation { ed.copied = nil } }
        }
    }
}

struct SelPlace: ViewModifier {
    let rect: CGRect
    let size: CGSize
    func body(content: Content) -> some View {
        // above the selection (below if no room), always fully on screen — never pushes or clips
        content.fixedSize()
            .alignmentGuide(.leading) { d in -max(8, min(rect.midX - d.width / 2, size.width - d.width - 8)) }
            .alignmentGuide(.top) { d in let top = rect.minY - d.height - 10; return -(top < 8 ? min(rect.maxY + 10, size.height - d.height - 8) : top) }
    }
}

// MARK: - rail

/// Brush comparisons that ignore a preset's name (a brush picked from a preset carries its name along).
enum BrushMatch {
    static func pen(_ a: PenCfg, _ b: PenCfg) -> Bool {
        a.color.lowercased() == b.color.lowercased() && abs(a.w - b.w) < 0.05 && a.dash == b.dash && a.sens == b.sens && a.smooth == b.smooth && a.op == b.op && a.taper == b.taper
    }
    static func hl(_ a: HLCfg, _ b: HLCfg) -> Bool {
        a.color.lowercased() == b.color.lowercased() && abs(a.w - b.w) < 0.05 && a.cap == b.cap && (a.cm == true) == (b.cm == true) && a.sym == b.sym
    }
    static let maxPresets = 12
}

/// One toolbar: its buttons laid into its grid cells, the brush presets wherever "presets" sits in it.
struct Rail: View {
    @ObservedObject var ed: EditorController
    var barID = "rail0"
    var cols = 1, rows = 8                            // its size on the screen grid
    var arrow: Edge = .leading                         // which way its panels open
    var vertical: Bool { rows >= cols }

    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var picking = false
    @State private var lastTap: (k: String, at: Date, from: String)?   // for double-tap: which tool, when, what was on before
    private func oneShotOK(_ k: String) -> Bool { ToolState.isInk(k) || k == "eraser" || k == "tape" }
    @State private var heldAt: Date?          // when a hold opened the eraser's options (its release isn't a tap)
    @State private var adding = false
    @State private var filePick = false
    @State private var filePlace: URL?
    @State private var scanning = false
    @State private var shooting = false
    @State private var photo: PhotosPickerItem?
    @State private var editing: String?       // the preset being edited ("pen:2"), in a popover on its button

    var t: ToolState { self.set.t }
    var inkTool: Bool { ToolState.isInk(t.tool) }
    /// One toolbar presents the Add picture menu for the whole editor: the first one with buttons.
    var presents: Bool { self.set.t.barList.first { !$0.items.isEmpty }?.id == barID }

    var body: some View {
        let items = (set.t.barList.first { $0.id == barID }?.items ?? []).filter { !t.aiOff || $0 != "ai" }
        cells(items, all: t.railList)
        .photosPicker(isPresented: $picking, selection: $photo, matching: .images)
        .onChange(of: ed.askPicture) { _, a in if a && presents { ed.askPicture = false; adding = true } }
        .confirmationDialog("Add a picture", isPresented: $adding) {
            if UIPasteboard.general.hasImages {
                Button("Paste picture") { if let img = UIPasteboard.general.image { ed.addImage(img.normalizedUp()) } }
            }
            // open the next screen once this menu has finished closing: presenting while it closes
            // is silently dropped by iOS sometimes (the "tapped Photo library and nothing happened" bug)
            Button("Photo library") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { picking = true } }
            Button("Take photo") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { shooting = true } }
            Button("Scan document") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { scanning = true } }
            Button("From a file…") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { filePick = true } }
        }
        .background {
            // its own view: two file pickers on one view fight each other
            Color.clear
                .fileImporter(isPresented: $filePick, allowedContentTypes: Convert.types) { r in
                    if case .success(let u) = r { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { filePlace = u } }
                }
                .sheet(item: Binding(get: { filePlace.map(IdURL.init) }, set: { filePlace = $0?.url })) { x in FilePlaceSheet(url: x.url, ed: ed) }
        }
        .fullScreenCover(isPresented: $scanning) {
            ScannerView { imgs in
                scanning = false
                // first scan on this page, the rest each on a new page after it
                for (n, img) in imgs.enumerated() {
                    if n > 0 { ed.addPage(after: ed.cp); ed.curPage = min(ed.cp + 1, ed.nb.pages.count - 1) }
                    ed.addImage(img)
                }
            }.ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $shooting) {
            CameraView { img in shooting = false; if let img { ed.addImage(img) } }.ignoresSafeArea()
        }
        .onChange(of: photo) {
            guard let p = photo else { return }
            Task {
                if let d = try? await p.loadTransferable(type: Data.self), let img = await Task.detached(priority: .userInitiated, operation: { UIImage.downsampled(d) }).value {
                    ed.addImage(img)
                } else {
                    UIState.shared.say("That photo couldn't be loaded. If it's in iCloud, wait a moment and try again.")
                }
                photo = nil
            }
        }
    }

    /// Its buttons laid into its grid cells; what doesn't fit goes behind "+N".
    func cells(_ list: [String], all items: [String]) -> some View {
        var views: [AnyView] = []
        for k in list {
            if k == "presets" { views += presetViews } else { views.append(AnyView(item(k, items))) }
        }
        let cap = max(1, cols * rows)
        let shown: [AnyView] = views.count > cap ? Array(views.prefix(cap - 1)) + [AnyView(MoreCell(rest: Array(views.dropFirst(cap - 1)), arrow: arrow))] : views
        return CellGrid(cols: cols, cell: BarGrid.cell) { ForEach(shown.indices, id: \.self) { shown[$0] } }
            .frame(width: CGFloat(cols) * BarGrid.cell - 4, height: CGFloat(rows) * BarGrid.cell - 4)
            .glassRect(UIK.bar)
            .contentShape(RoundedRectangle(cornerRadius: UIK.bar))
            .accessibilityHint("Hold to move, resize or change this toolbar")
    }

    /// The presets of the pen or highlighter in use (with the eraser, select or text: of the last ink tool;
    /// tapping one switches back). Tap a preset to use it, tap it again to edit it, hold it for more.
    var presetViews: [AnyView] {
        var v: [AnyView] = []
        let kind = inkTool ? t.tool : (ToolState.isInk(ed.prevTool) ? ed.prevTool : "pen")
        let live = inkTool
        if kind != "pen" {
            // highlighter or marker (same settings shape)
            let list = t[keyPath: ToolState.hlList(kind)], cur = t[keyPath: ToolState.hlCur(kind)], isHL = kind == "hl"
            let noun = isHL ? "Highlighter preset" : "Marker preset"
            if live, !list.contains(where: { BrushMatch.hl($0, cur) }) { v.append(AnyView(current { save(kind) })) }
            for (i, p) in list.enumerated() {
                let on = live && BrushMatch.hl(p, cur)
                v.append(AnyView(InkPreset(color: p.color, w: isHL ? p.w : p.w * 0.6, hl: isHL, dash: "solid", flat: p.cap == "flat", cm: isHL && p.cm == true, on: on, badge: isHL ? HLRole.badge(p, ed) : nil) { tapPreset(kind, i, on) }
                    .contextMenu { presetMenu(kind, i, name: p.name ?? "\(noun) \(i + 1)", count: list.count) }
                    // hold and drag to move it along the toolbar
                    .onDrag { PresetDrag.provider(kind, i) }
                    .onDrop(of: [.plainText], delegate: PresetDrop(kind: kind, to: i))
                    .popover(isPresented: editBinding("\(kind):\(i)"), arrowEdge: arrow) { PresetEditor(kind: kind, index: i) { editing = nil }.environmentObject(Settings.shared).presentationCompactAdaptation(.popover).popSurface() }
                    .accessibilityLabel(p.name ?? "\(noun) \(i + 1)")))
            }
        } else {
            if live, !t.presets.pen.contains(where: { BrushMatch.pen($0, t.pen) }) { v.append(AnyView(current { save("pen") })) }
            for (i, p) in t.presets.pen.enumerated() {
                let on = live && BrushMatch.pen(p, t.pen)
                v.append(AnyView(InkPreset(color: p.color, w: p.w, hl: false, dash: p.dash, flat: false, cm: false, on: on) { tapPreset("pen", i, on) }
                    .contextMenu { presetMenu("pen", i, name: p.name ?? "Pen preset \(i + 1)", count: t.presets.pen.count) }
                    // hold and drag to move it along the toolbar
                    .onDrag { PresetDrag.provider("pen", i) }
                    .onDrop(of: [.plainText], delegate: PresetDrop(kind: "pen", to: i))
                    .popover(isPresented: editBinding("pen:\(i)"), arrowEdge: arrow) { PresetEditor(kind: "pen", index: i) { editing = nil }.environmentObject(Settings.shared).presentationCompactAdaptation(.popover).popSurface() }
                    .accessibilityLabel(p.name ?? "Pen preset \(i + 1)")))
            }
        }
        return v
    }
    func editBinding(_ key: String) -> Binding<Bool> { Binding(get: { editing == key }, set: { if !$0, editing == key { editing = nil } }) }
    func use(_ k: String) { if t.tool != k { ed.prevTool = t.tool; set.t.tool = k } }
    func tapPreset(_ kind: String, _ i: Int, _ on: Bool) {
        if on { ed.fly = nil; editing = "\(kind):\(i)"; return }          // tapping the preset in use edits it
        if kind != "pen" { let l = set.t[keyPath: ToolState.hlList(kind)]; guard i < l.count else { return }; set.t[keyPath: ToolState.hlCur(kind)] = l[i] }
        else { guard i < set.t.presets.pen.count else { return }; set.t.pen = set.t.presets.pen[i] }
        use(kind)
    }
    func save(_ kind: String) {
        if kind != "pen" { Presets.saveCurrent(kind) }
        else { var p = t.pen; p.name = nil; set.t.presets.pen.append(p); if set.t.presets.pen.count > BrushMatch.maxPresets { set.t.presets.pen.removeFirst() } }
    }
    @ViewBuilder func presetMenu(_ kind: String, _ i: Int, name: String, count: Int) -> some View {
        Text(name)
        Button("Edit…", systemImage: "slider.horizontal.3") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { editing = "\(kind):\(i)" } }
        Button("Update to current brush", systemImage: "arrow.triangle.2.circlepath") { Presets.update(kind, i) }
        if count > 1 {
            ControlGroup {
                Button("Earlier", systemImage: "arrow.left") { Presets.move(kind, i, by: -1) }.disabled(i == 0)
                Button("Later", systemImage: "arrow.right") { Presets.move(kind, i, by: 1) }.disabled(i >= count - 1)
            }
            Button("Arrange presets…", systemImage: "list.bullet") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { use(kind); ed.presetsEdit = true; ed.fly = "tool" }
            }
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { Presets.delete(kind, i) }
    }
    /// The brush in use when it isn't saved: its swatch with a small +. Tap to save it as a preset.
    func current(_ save: @escaping () -> Void) -> some View {
        RailButton(on: true) {
            optionsGlyph.overlay(alignment: .bottomTrailing) {
                Image(systemName: "plus.circle.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white, Color.accentColor).offset(x: 7, y: 7)
            }
        } action: { save() }
        .accessibilityLabel("Save brush as preset")
    }

    @ViewBuilder func item(_ k: String, _ items: [String]) -> some View {
        switch k {
        case "pen", "hl", "marker", "eraser", "lasso", "text", "image", "tape", "laser":
            RailButton(on: t.tool == k) { Ic(name: k, size: 21) } action: { toolTap(k) }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in if k == "eraser" { heldAt = Date(); if t.tool != "eraser" { ed.prevTool = t.tool }; set.t.tool = "eraser"; ed.fly = "tool" } }, including: k == "eraser" ? .all : .none)
                .accessibilityLabel(RailItem.label(k))
                .modifier(FlyPopover(ed: ed, kinds: ["tool"], active: t.tool == k && k != "image" && k != "laser", edge: arrow))
        case "undo":
            RailButton(on: false) { Ic(name: "undo", size: 21) } action: { ed.undo() }
                .disabled(!ed.canUndo).opacity(ed.canUndo ? 1 : 0.3)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in ed.fly = "hist" })
                .accessibilityLabel("Undo")
                .modifier(FlyPopover(ed: ed, kinds: ["hist"], active: !items.contains("history"), edge: arrow))
        case "redo":
            RailButton(on: false) { Ic(name: "redo", size: 21) } action: { ed.redo() }
                .disabled(!ed.canRedo).opacity(ed.canRedo ? 1 : 0.3)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in ed.fly = "hist" })
                .accessibilityLabel("Redo")
        case "ai":
            RailButton(on: ed.fly == "ai") {
                Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 19, weight: .medium))
                    .overlay(alignment: .topTrailing) { if ed.aiUnread > 0 { Circle().fill(Color.accentColor).frame(width: 8, height: 8).offset(x: 4, y: -3) } }   // a reply is waiting
            } action: { withAnimation(Motion.panel) { ed.fly = ed.fly == "ai" ? nil : "ai" } }
            .accessibilityLabel(ed.aiUnread > 0 ? "AI, new reply" : "AI")
        case "history":
            RailButton(on: ed.fly == "hist") { Ic(name: "history", size: 21) } action: { ed.fly = ed.fly == "hist" ? nil : "hist" }
                .accessibilityLabel("History")
                .modifier(FlyPopover(ed: ed, kinds: ["hist"], active: true, edge: arrow))
        case "index":
            RailButton(on: ed.fly == "index") { Ic(name: "index", size: 21) } action: { withAnimation(Motion.panel) { ed.fly = ed.fly == "index" ? nil : "index" } }
                .accessibilityLabel("Index")
        case "clip":
            RailButton(on: ed.fly == "clip") { Ic(name: "clip", size: 21) } action: { ed.fly = ed.fly == "clip" ? nil : "clip" }
                .accessibilityLabel("Clipboard")
                .modifier(FlyPopover(ed: ed, kinds: ["clip"], active: true, edge: arrow))
        case "addons":
            RailButton(on: ed.fly == "addons") { Image(systemName: "puzzlepiece.extension").font(.system(size: 18)) } action: { ed.fly = ed.fly == "addons" ? nil : "addons" }
                .accessibilityLabel("Add-ons")
                .modifier(FlyPopover(ed: ed, kinds: ["addons"], active: true, edge: arrow))
        case "magnifier":
            RailButton(on: ed.magOn) { Image(systemName: "plus.magnifyingglass").font(.system(size: 18)) } action: { withAnimation(.snappy) { if ed.magOn && ed.magHidden { ed.hideMag(false) } else { ed.toggleMag() } } }
                .accessibilityLabel("Magnifier")
        case "ruler":
            RailButton(on: ed.rulerOn) { Image(systemName: "ruler").font(.system(size: 18)) } action: { ed.rulerOn.toggle() }.accessibilityLabel("Ruler")
        case "record":
            RecordButton(ed: ed)
        case "units":
            RailButton(on: ed.units != nil) { Image(systemName: "function").font(.system(size: 18)) } action: { if ed.units != nil { withAnimation(.snappy) { ed.units = nil } } else { ed.openUnits() } }.accessibilityLabel("Units calculator")
        case "timer":
            RailButton(on: false) { Image(systemName: "timer").font(.system(size: 18)) } action: {
                if ed.study.shown { ed.study.shown = false } else { ed.study.shown = true; if !ed.study.running { ed.study.toggle() } }
            }.accessibilityLabel("Timer")
        case "addpage":
            RailButton(on: false) { Image(systemName: "doc.badge.plus").font(.system(size: 18)) } action: { ed.addPage(after: ed.curPage) }.accessibilityLabel("Add page")
        case "peek":
            RailButton(on: ui.peek) { Image(systemName: "sidebar.right").font(.system(size: 18)) } action: { withAnimation(Motion.panel) { ui.peek.toggle() } }.accessibilityLabel("Side window")
        case "export":
            RailButton(on: false) { Image(systemName: "square.and.arrow.up").font(.system(size: 18)) } action: { ed.flush(); ui.modal = .export(ed.itemID, page: nil) }.accessibilityLabel("Export")
        case "more":
            let others = Set(["clip", "addons"]).subtracting(items)
            moreMenu.accessibilityLabel("More")
                .modifier(FlyPopover(ed: ed, kinds: others, active: !others.isEmpty, edge: arrow))
        default: EmptyView()
        }
    }

    func toolTap(_ k: String) {
        if k == "image" { ed.askPicture = true; return }
        // holding the eraser just opened its options: the release right after isn't a tap. Only right
        // after — a flag that waited for the release swallowed the next real tap when the release didn't come.
        if let h = heldAt { heldAt = nil; if Date().timeIntervalSince(h) < 1.5 { return } }
        // double-tap (setting): the tool is on for one stroke, then back to the one before the first tap
        let now = Date(), first = lastTap
        lastTap = (k, now, t.tool)
        if t.tapTwice, oneShotOK(k), let f = first, f.k == k, now.timeIntervalSince(f.at) < 0.35, f.from != k, t.tool == k {
            ed.oneShot = f.from; ed.fly = nil; lastTap = nil; return
        }
        if ed.oneShot != nil && k != t.tool { ed.oneShot = nil }      // picked another tool by hand: no going back
        // tapping the eraser in use opens its options like every tool; going back to the pen instead is a setting
        if k == "eraser" && t.tool == "eraser" && t.eraserAgain == "back" { set.t.tool = ToolState.isInk(ed.prevTool) ? ed.prevTool : "pen"; ed.fly = nil; return }
        if t.tool == k { ed.fly = ed.fly == "tool" ? nil : "tool"; return }
        ed.prevTool = t.tool
        set.t.tool = k
        if k != "lasso" { ed.clearSel() }
        ed.fly = nil
    }

    @ViewBuilder var optionsGlyph: some View {
        if t.tool == "lasso" || t.tool == "eraser" || t.tool == "text" { Ic(name: "sliders", size: 21) }
        else {
            let hl = t.tool == "hl" || t.tool == "marker"
            let hc = t[keyPath: ToolState.hlCur(t.tool)]
            let w = hl ? hc.w : t.pen.w
            let col = hl ? hc.color : t.pen.color
            let d = CGFloat(Geo.clamp((w * (t.tool == "hl" ? 0.55 : t.tool == "marker" ? 1.2 : 1.6)).rounded(), 8, 26))
            RoundedRectangle(cornerRadius: hl && hc.cap == "flat" ? 2 : d / 2).fill(Color(hex: col)).frame(width: d, height: d)
                .overlay(RoundedRectangle(cornerRadius: hl && hc.cap == "flat" ? 2 : d / 2).stroke(Color.white.opacity(0.5), lineWidth: 1.5).padding(-0.75))
        }
    }

    var moreMenu: some View {
        let i = ed.curPage
        let pg = i < ed.nb.pages.count ? ed.nb.pages[i] : Page()
        return Menu {
            Button("Index", systemImage: Icon.sf("index")) { withAnimation(Motion.panel) { ed.fly = "index" } }
            Button("Clipboard", systemImage: Icon.sf("clip")) { ed.fly = "clip" }
            // one way in to add-ons: the panel has all their buttons
            if !t.railList.contains("addons") { Button("Add-ons", systemImage: "puzzlepiece.extension") { ed.fly = "addons" } }
            Button("History", systemImage: Icon.sf("history")) { ed.fly = "hist" }
            Button("Versions", systemImage: "clock.badge.checkmark") { ed.saveNow(); ui.modal = .versions(ed.itemID) }
            Button(ed.isShared ? "Sharing…" : "Share…", systemImage: "person.2") { ui.shareItem = ed.itemID }
            Button("Reveal step by step", systemImage: "rectangle.bottomhalf.filled") { ed.startReveal() }
            if ed.nb.isBoard { Button("Export pages", systemImage: "rectangle.portrait.on.rectangle.portrait") { ed.framing = true; if (ed.nb.frames ?? []).isEmpty { ed.addFrame() } else { ed.canvas?.showFrames() } } }
            Button(ed.magOn ? "Close magnifier" : "Magnifier", systemImage: "plus.magnifyingglass") { withAnimation(.snappy) { ed.toggleMag() } }
            Button(ed.rulerOn ? "Put the ruler away" : "Ruler", systemImage: "ruler") { ed.rulerOn.toggle() }
            Button("Units calculator", systemImage: "function") { ed.openUnits() }
            Button(Recorder.shared.item != nil ? "Stop recording" : "Record sound", systemImage: "mic") { Task { await Recorder.shared.start(ed) } }
            if !(ed.nb.audio ?? []).isEmpty { Button("Recordings", systemImage: "waveform") { withAnimation(.snappy) { ed.audioOpen = true } } }
            if !Locks.isLocked(ed.itemID) { Button("Lock with Face ID", systemImage: "lock") { Task { await Locks.shared.lock(ed.itemID) } } }
            Button("Timer", systemImage: "timer") { ed.study.shown = true; if !ed.study.running { ed.study.toggle() } }
            Button("Edit toolbars", systemImage: "slider.horizontal.3") { ed.fly = nil; withAnimation(.snappy) { ui.arranging = true } }
            Button(t.cols == 2 ? "One page at a time" : "Two pages side by side", systemImage: t.cols == 2 ? "rectangle.portrait" : "rectangle.split.2x1") { ed.setCols() }
            Divider()
            Menu("Page \(i + 1)…", systemImage: Icon.sf("paper")) {
                Button("Add page after \(i + 1)", systemImage: "plus") { ed.addPage(after: i) }
                Button("Insert PDF after \(i + 1)…", systemImage: "doc.richtext") { ed.pdfAsk = i }
                Button("Duplicate page \(i + 1)", systemImage: Icon.sf("dup")) { ed.dupPage(i) }
                if ed.nb.pages.count > 1, i < ed.nb.pages.count {
                    let pid = ed.nb.pages[i].id
                    Menu("Move page \(i + 1)", systemImage: "arrow.up.arrow.down") {
                        if i > 0 { Button("Up one", systemImage: "arrow.up") { ed.movePages([pid], before: i - 1) } }
                        if i < ed.nb.pages.count - 1 { Button("Down one", systemImage: "arrow.down") { ed.movePages([pid], before: i + 2) } }
                        Button("To start", systemImage: "arrow.up.to.line") { ed.movePages([pid], before: 0) }
                        Button("To end", systemImage: "arrow.down.to.line") { ed.movePages([pid], before: ed.nb.pages.count) }
                    }
                }
                Button("All pages…", systemImage: "square.grid.2x2") { withAnimation(Motion.panel) { ed.fly = "index" } }
                if pg.pdf == nil {
                    Menu("Paper for page \(i + 1)", systemImage: Icon.sf("paper")) {
                        ForEach(Ink.papers, id: \.0) { p in Button(p.1) { ed.setPaper(p.0, page: i) } }
                    }
                }
                Divider()
                Button("Delete page \(i + 1)", systemImage: "trash", role: .destructive) { ed.deletePage(i) }.disabled(ed.nb.pages.count < 2)
            }
            Button("Bookmark this spot", systemImage: Icon.sf("bookmark")) {
                let c = ed.canvas?.visibleCenter(page: i)
                ed.addBookmark(page: i, y: max(0, (c?.y ?? 0) - 200))
            }
            Button("Print page \(i + 1)", systemImage: Icon.sf("print")) {
                ed.flush(); Exporter.print(Exporter.pdf(ed.nb, pkg: ed.pkg, pages: [i], o: ExportOptions.load()), name: ed.itemID)
            }
            Button("Print or export…", systemImage: Icon.sf("share")) { ed.flush(); ui.modal = .export(ed.itemID, page: i) }
            Divider()
            Button("Notebook settings", systemImage: "gearshape") { ui.modal = .notebookSettings(ed.itemID) }
        } label: {
            Ic(name: "more", size: 21).foregroundStyle(Color.primary).frame(width: BarGrid.cell - 2, height: BarGrid.cell - 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The microphone on a toolbar: red while it records.
struct RecordButton: View {
    @ObservedObject var ed: EditorController
    @ObservedObject private var rec = Recorder.shared
    var body: some View {
        RailButton(on: ed.audioOpen) { Image(systemName: rec.item != nil ? "stop.circle.fill" : "mic").font(.system(size: 18)).foregroundStyle(rec.item != nil ? Color.red : Color.primary) }
            action: { if rec.item != nil || (ed.nb.audio ?? []).isEmpty { Task { await rec.start(ed) } } else { withAnimation(.snappy) { ed.audioOpen.toggle() }; if !ed.audioOpen { ed.player.stop() } } }
            .accessibilityLabel(rec.item != nil ? "Stop recording" : "Record sound")
    }
}

/// Changes to the saved presets, kept in one place (the toolbar, its options panel and the editor all use them).
extension Presets {
    @MainActor static func update(_ kind: String, _ i: Int) {
        let s = Settings.shared
        if kind != "pen" { let L = ToolState.hlList(kind); guard i < s.t[keyPath: L].count else { return }; var p = s.t[keyPath: ToolState.hlCur(kind)]; p.name = s.t[keyPath: L][i].name; s.t[keyPath: L][i] = p }
        else { guard i < s.t.presets.pen.count else { return }; var p = s.t.pen; p.name = s.t.presets.pen[i].name; s.t.presets.pen[i] = p }
    }
    @MainActor static func delete(_ kind: String, _ i: Int) {
        let s = Settings.shared
        if kind != "pen" { let L = ToolState.hlList(kind); if i < s.t[keyPath: L].count { s.t[keyPath: L].remove(at: i) } }
        else { if i < s.t.presets.pen.count { s.t.presets.pen.remove(at: i) } }
    }
    /// Drag one preset onto another: it takes that one's place.
    /// Saves the brush you're using as a new preset (at the end of the row).
    @MainActor static func saveCurrent(_ kind: String) {
        let s = Settings.shared
        if kind != "pen" {
            let L = ToolState.hlList(kind), cur = s.t[keyPath: ToolState.hlCur(kind)]
            guard !s.t[keyPath: L].contains(where: { BrushMatch.hl($0, cur) }) else { return }
            var p = cur; p.name = nil; s.t[keyPath: L].append(p)
            if s.t[keyPath: L].count > BrushMatch.maxPresets { s.t[keyPath: L].removeFirst() }
        } else {
            guard !s.t.presets.pen.contains(where: { BrushMatch.pen($0, s.t.pen) }) else { return }
            var p = s.t.pen; p.name = nil; s.t.presets.pen.append(p)
            if s.t.presets.pen.count > BrushMatch.maxPresets { s.t.presets.pen.removeFirst() }
        }
        UIState.shared.say("Preset saved")
    }
    @MainActor static func move(_ kind: String, from i: Int, to j: Int) {
        let s = Settings.shared
        func go<T>(_ l: inout [T]) { guard i != j, i < l.count, j < l.count else { return }; let x = l.remove(at: i); l.insert(x, at: j) }
        withAnimation(.snappy(duration: 0.2)) { if kind == "hl" { go(&s.t.presets.hl) } else if kind == "marker" { go(&s.t.presets.mk) } else { go(&s.t.presets.pen) } }
    }
    @MainActor static func move(_ kind: String, _ i: Int, by d: Int) {
        let s = Settings.shared, j = i + d
        if kind != "pen" { let L = ToolState.hlList(kind); guard i < s.t[keyPath: L].count, j >= 0, j < s.t[keyPath: L].count else { return }; s.t[keyPath: L].swapAt(i, j) }
        else { guard i < s.t.presets.pen.count, j >= 0, j < s.t.presets.pen.count else { return }; s.t.presets.pen.swapAt(i, j) }
    }
}

/// Dragging presets to reorder them (in the toolbar and in the brush options).
enum PresetDrag {
    static let prefix = "sn-preset:"
    nonisolated(unsafe) static var started = Date.distantPast
    static func provider(_ kind: String, _ i: Int) -> NSItemProvider { started = Date(); return NSItemProvider(object: "\(prefix)\(kind):\(i)" as NSString) }
}
struct PresetDrop: DropDelegate {
    let kind: String
    let to: Int
    func validateDrop(info: DropInfo) -> Bool { Date().timeIntervalSince(PresetDrag.started) < 120 && info.hasItemsConforming(to: [.plainText]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        guard let p = info.itemProviders(for: [.plainText]).first else { return false }
        let pre = PresetDrag.prefix, kind = self.kind, to = self.to
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, s.hasPrefix(pre) else { return }
            let bits = s.dropFirst(pre.count).split(separator: ":")
            guard bits.count == 2, String(bits[0]) == kind, let from = Int(bits[1]) else { return }
            Task { @MainActor in Presets.move(kind, from: from, to: to) }
        }
        return true
    }
}

/// Edits one preset right where it sits: name, colour, size and style. If that preset is the brush in use,
/// the brush changes with it.
struct PresetEditor: View {
    let kind: String
    let index: Int
    var done: () -> Void = {}
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    // laid out like the brush's own panel: what the ink looks like | how it behaves
    func h4(_ s: String, first: Bool = false) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).padding(.bottom, 10).padding(.top, first ? 0 : 14)
    }
    func slider(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double, curve: Double = 1, sample: BrushSample.Kind? = nil) -> some View {
        ToolSlider(label: label, value: v, lo: r.lowerBound, hi: r.upperBound, step: step, curve: curve, sample: sample).padding(.bottom, 12)
    }
    var body: some View {
        let hl = kind != "pen", L = ToolState.hlList(kind), mk = kind == "marker"
        let ok = hl ? index < set.t[keyPath: L].count : index < set.t.presets.pen.count
        HStack(alignment: .top, spacing: 22) {
            if ok {
                VStack(alignment: .leading, spacing: 0) {
                    h4("Name", first: true)
                    TextField(mk ? "Marker preset \(index + 1)" : hl ? "Highlighter preset \(index + 1)" : "Pen preset \(index + 1)", text: Binding(get: { (hl ? set.t[keyPath: L][safe: index]?.name : set.t.presets.pen[safe: index]?.name) ?? "" },
                                                                                                       set: { v in let n = v.isEmpty ? nil : v; if hl { edit(hl: { $0.name = n }) } else { edit(pen: { $0.name = n }) } }))
                        .font(.system(size: 15, weight: .semibold)).padding(.horizontal, 12).frame(height: 38).fieldBG(capsule: true)
                    h4("Colour")
                    let cur = hl ? set.t[keyPath: L][index].color : set.t.presets.pen[index].color
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 2) {
                        ForEach(kind == "hl" ? Ink.hlColors + set.t.chl : Ink.penColors + set.t.cpen, id: \.self) { c in
                            Button { if hl { edit(hl: { $0.color = c }) } else { edit(pen: { $0.color = c }) } } label: {
                                Swatch(hex: c, on: c.lowercased() == cur.lowercased(), size: 20).frame(maxWidth: .infinity).frame(height: 30)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 10)
                    if mk {
                        let p = set.t[keyPath: L][index]
                        slider("Size", Binding(get: { set.t[keyPath: L][safe: index]?.w ?? 8 }, set: { v in edit(hl: { $0.w = v }) }), 3...30, 0.5, curve: 1.6, sample: .marker(p.color, chisel: p.cap == "flat"))
                        Seg(options: [("round", "Round tip"), ("flat", "Chisel tip")], value: Binding(get: { set.t[keyPath: L][safe: index]?.cap ?? "round" }, set: { v in edit(hl: { $0.cap = v }) }))
                    } else if hl {
                        let p = set.t.presets.hl[index]
                        slider("Size", Binding(get: { set.t.presets.hl[safe: index]?.w ?? 22 }, set: { v in edit(hl: { $0.w = v }) }), 6...48, 1, curve: 1.6, sample: .hl(p.color, flat: p.cap == "flat"))
                        Seg(options: [("round", "Round tip"), ("flat", "Flat tip")], value: Binding(get: { set.t.presets.hl[safe: index]?.cap ?? "round" }, set: { v in edit(hl: { $0.cap = v }) }))
                    } else {
                        let p = set.t.presets.pen[index]
                        slider("Size", Binding(get: { set.t.presets.pen[safe: index]?.w ?? 2.2 }, set: { v in edit(pen: { $0.w = v }) }), 0.6...16, 0.1, curve: 2.2,
                               sample: .pen(p.color, dash: p.dash, op: p.op ?? 1, sens: p.sens ?? 1, taper: p.taper == true))
                        HStack(spacing: 2) {
                            ForEach(["solid", "dash", "dot"], id: \.self) { d in
                                Button { edit(pen: { $0.dash = d }) } label: {
                                    DashSample(dash: d).frame(width: 46, height: 10).frame(maxWidth: .infinity).frame(height: 36)
                                        .background(p.dash == d ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.clear), in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                        .padding(3).fieldBG(capsule: true)
                    }
                }
                .frame(width: 252)
                VStack(alignment: .leading, spacing: 0) {
                    if !hl {
                        h4("Brush", first: true)
                        slider("Pressure", Binding(get: { set.t.presets.pen[safe: index]?.sens ?? 1 }, set: { v in edit(pen: { $0.sens = abs(v - 1) < 0.01 ? nil : v }) }), 0...1, 0.05)
                        slider("Smoothing", Binding(get: { set.t.presets.pen[safe: index]?.smooth ?? 0 }, set: { v in edit(pen: { $0.smooth = v < 0.01 ? nil : v }) }), 0...1, 0.05)
                        slider("Opacity", Binding(get: { set.t.presets.pen[safe: index]?.op ?? 1 }, set: { v in edit(pen: { $0.op = v > 0.99 ? nil : v }) }), 0.1...1, 0.05)
                        Toggle("Tapered ends", isOn: Binding(get: { set.t.presets.pen[safe: index]?.taper == true }, set: { v in edit(pen: { $0.taper = v ? true : nil }) })).padding(.bottom, 12)
                    } else {
                        h4("Preset", first: true)
                        Label("Changes here also change the brush, if it's the one you're using.", systemImage: "info.circle")
                            .font(.system(size: 13)).foregroundStyle(Color.secondary).padding(.bottom, 12)
                    }
                    // tap outside to close: no Done button
                    Button("Delete preset", role: .destructive) { done(); Presets.delete(kind, index) }.buttonStyle(.bordered)
                }
                .frame(width: 252)
            }
        }
        .padding(16)
    }
    func edit(pen f: (inout PenCfg) -> Void) {
        guard index < set.t.presets.pen.count else { return }
        let old = set.t.presets.pen[index]; var n = old; f(&n)
        set.t.presets.pen[index] = n
        if set.t.tool == "pen", BrushMatch.pen(set.t.pen, old) { set.t.pen = n }
    }
    func edit(hl f: (inout HLCfg) -> Void) {
        let L = ToolState.hlList(kind), C = ToolState.hlCur(kind)
        guard index < set.t[keyPath: L].count else { return }
        let old = set.t[keyPath: L][index]; var n = old; f(&n)
        set.t[keyPath: L][index] = n
        if set.t.tool == kind, BrushMatch.hl(set.t[keyPath: C], old) { set.t[keyPath: C] = n }
    }
}

extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

/// Records where a rail button sits so the panel it opens can appear beside it.
struct RailFrame: ViewModifier {
    let ed: EditorController
    let key: String
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("doc")) } action: { ed.railFrames[key] = $0 }
    }
}

struct RailButton<L: View>: View {
    let on: Bool
    @ViewBuilder let label: L
    let action: () -> Void
    @Environment(\.pal) var pal
    var body: some View {
        Button(action: action) {
            label.foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 46, height: 42)
                // a capsule, concentric with the bar's round ends (a rounded square poked out past them)
                .background(on ? Color.accentColor.opacity(0.18) : .clear, in: Capsule())
                // the whole cell is the button (the icon alone left dead gaps the Pencil kept landing in)
                .frame(width: BarGrid.cell - 2, height: BarGrid.cell - 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// What a highlighter does besides highlight: nothing, open a comment, or add an index entry — with a symbol.
enum HLRole {
    static let symbols = ["star.fill", "flag.fill", "questionmark", "exclamationmark", "checkmark", "xmark", "lightbulb.fill", "bookmark.fill", "pin.fill", "bolt.fill",
                          "heart.fill", "target", "sparkles", "flame.fill", "eye.fill", "hand.raised.fill", "exclamationmark.triangle.fill", "number", "function",
                          "book.fill", "pencil", "clock.fill", "circle.fill", "square.fill"]
    @MainActor static func role(_ p: HLCfg, _ ed: EditorController) -> String { p.cm == true ? "comment" : ed.smartRule(p.color) != nil ? "index" : "none" }
    @MainActor static func badge(_ p: HLCfg, _ ed: EditorController) -> String? {
        switch role(p, ed) {
        case "comment": return p.sym ?? "text.bubble.fill"
        case "index": return p.sym ?? ed.smartRule(p.color)?.sym ?? "list.bullet"
        default: return nil
        }
    }
}

struct HLRoleEditor: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    var body: some View {
        let t = set.t, role = HLRole.role(t.hl, ed)
        VStack(alignment: .leading, spacing: 10) {
            Text("Also").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary)
            Picker("Also", selection: Binding(get: { role }, set: { setRole($0) })) {
                Text("Nothing").tag("none"); Text("Comment").tag("comment"); Text("Index").tag("index")
            }
            .pickerStyle(.segmented)
            if role == "index", let i = set.t.smart.firstIndex(where: { $0.color.lowercased() == t.hl.color.lowercased() }) {
                TextField("Name in index", text: Binding(get: { set.t.smart[i].label }, set: { set.t.smart[i].label = $0 }))
                    .padding(.horizontal, 12).frame(height: 36)
                    .fieldBG(capsule: true)
            }
            if role != "none" {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 6) {
                    ForEach(HLRole.symbols, id: \.self) { sy in
                        let on = (HLRole.badge(t.hl, ed) ?? "") == sy
                        Button { setSym(sy) } label: {
                            Image(systemName: sy).font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 36)
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
    func setRole(_ r: String) {
        let c = set.t.hl.color
        set.t.hl.cm = r == "comment" ? true : nil
        if r == "index" {
            set.t.smartOn = true
            if !set.t.smart.contains(where: { $0.color.lowercased() == c.lowercased() }) { set.t.smart.append(SmartRule(color: c, label: "Highlight", sym: set.t.hl.sym)) }
        } else { set.t.smart.removeAll { $0.color.lowercased() == c.lowercased() } }
    }
    func setSym(_ sy: String) {
        set.t.hl.sym = sy
        if let i = set.t.smart.firstIndex(where: { $0.color.lowercased() == set.t.hl.color.lowercased() }) { set.t.smart[i].sym = sy }
    }
}

/// The prototype's preset button: a coloured disc with a bar showing width and line style.
struct InkPreset: View {
    let color: String, w: Double, hl: Bool, dash: String, flat: Bool, cm: Bool, on: Bool
    var badge: String? = nil              // what this highlighter does (comment / index), as its symbol
    let action: () -> Void
    @Environment(\.pal) var pal
    var body: some View {
        let dark = Hex.lum(color) < 0.55
        let bc = dark ? Color.white : Color(hex: "#1d1d1f")
        let h = CGFloat(Geo.clamp(hl ? w * 0.16 : w * 0.75, 1.5, 8))
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: flat ? 8 : 14, style: .continuous).fill(Color(hex: color)).frame(width: 28, height: 28)
                    .overlay(RoundedRectangle(cornerRadius: flat ? 8 : 14, style: .continuous).stroke(Color.white.opacity(0.3), lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: (flat ? 8 : 14) + 4, style: .continuous).stroke(on ? Color.accentColor : .clear, lineWidth: 2).padding(-4))
                if !hl && dash != "solid" {
                    HStack(spacing: dash == "dash" ? 3 : 3) { ForEach(0..<(dash == "dash" ? 2 : 3), id: \.self) { _ in Rectangle().fill(bc).frame(width: dash == "dash" ? 4 : 2, height: h) } }.frame(width: 16)
                } else {
                    RoundedRectangle(cornerRadius: 2).fill(bc).frame(width: 16, height: h)
                }
                if let b = badge ?? (cm ? "text.bubble.fill" : nil) {
                    Image(systemName: b).font(.system(size: 9, weight: .bold)).foregroundStyle(Color(hex: "#1d1d1f"))
                        .frame(width: 17, height: 17).background(.white, in: Circle()).overlay(Circle().stroke(Color.black.opacity(0.2), lineWidth: 0.5))
                        .offset(x: 14, y: -13)
                }
            }
            .frame(width: 44, height: 38)
            .frame(width: BarGrid.cell - 2, height: BarGrid.cell - 2)     // the whole cell taps it
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - options panel ("fly")

struct FlyPanel: View {
    @ObservedObject var ed: EditorController
    let kind: String
    @State var editingPresets = false
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch kind {
                case "index": IndexFly(ed: ed)
                case "clip": ClipFly(ed: ed)
                case "addons": AddonFly(ed: ed)
                case "hist": HistFly(ed: ed)
                default: toolFly
                }
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    func h4(_ s: String, first: Bool = false) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).padding(.bottom, 10).padding(.top, first ? 0 : 14)
    }

    func slider(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double, curve: Double = 1, sample: BrushSample.Kind? = nil) -> some View {
        ToolSlider(label: label, value: v, lo: r.lowerBound, hi: r.upperBound, step: step, curve: curve, sample: sample).padding(.bottom, 12)
    }

    func colorGrid(_ cols: [String], _ sel: String, add: Bool, pick: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 2) {
            ForEach(cols, id: \.self) { c in
                Button { pick(c) } label: { Swatch(hex: c, on: c.lowercased() == sel.lowercased(), size: 20).frame(maxWidth: .infinity).frame(height: 30) }.buttonStyle(.plain)
            }
            if add {
                ColorPicker("", selection: Binding(get: { Color(hex: sel) }, set: { c in
                    // the wheel reports every colour it passes through: keep one custom swatch per pick, not dozens
                    let hex = UIColor(c).hexString, hl = set.t.tool == "hl", mk = set.t.tool == "marker"
                    var list = hl ? set.t.chl : set.t.cpen
                    if let last = CustomColor.last, last.hl == hl, Date().timeIntervalSince(last.t) < 2, let k = list.firstIndex(of: last.hex) { list[k] = hex }
                    else if !list.contains(hex) { list.append(hex) }
                    if list.count > 24 { list.removeFirst(list.count - 24) }
                    CustomColor.last = (hex, hl, Date())
                    if hl { set.t.chl = list; set.t.hl.color = hex } else if mk { set.t.cpen = list; set.t.mk.color = hex } else { set.t.cpen = list; set.t.pen.color = hex }
                }), supportsOpacity: false).labelsHidden().frame(maxWidth: .infinity).frame(height: 30)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 10)
    }

    /// The same switch in every brush's menu: scribbling over ink with this brush erases it.
    func scribbleToggle(_ k: String) -> some View {
        Toggle(isOn: Binding(get: { set.t.scribble && set.t.scribbleTools.contains(k) },
                             set: { on in
                                 var ts = set.t.scribbleTools.filter { $0 != k }; if on { ts.append(k); set.t.scribble = true }
                                 set.t.scribbleTools = ts }) ) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Scribble to erase")
                Text(k == "pen" ? "Scribble over ink to erase it" : k == "hl" ? "Scribble over a highlight to erase it" : "Scribble over marker to erase it")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder var toolFly: some View {
        let t = set.t
        switch t.tool {
        case "pen", "hl":
            let hl = t.tool == "hl"
            // two columns: what the ink looks like | how the brush behaves + presets
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 0) {
                    h4("Colour", first: true)
                    colorGrid(hl ? Ink.hlColors + t.chl : Ink.penColors + t.cpen, hl ? t.hl.color : t.pen.color, add: true) { c in if hl { set.t.hl.color = c } else { set.t.pen.color = c } }
                    if hl {
                        slider("Size", $set.t.hl.w, 6...48, 1, curve: 1.6, sample: .hl(t.hl.color, flat: t.hl.cap == "flat"))
                        Seg(options: [("round", "Round tip"), ("flat", "Flat tip")], value: $set.t.hl.cap)
                    } else {
                        slider("Size", $set.t.pen.w, 0.6...16, 0.1, curve: 2.2, sample: .pen(t.pen.color, dash: t.pen.dash, op: t.pen.op ?? 1, sens: t.pen.sens ?? 1, taper: t.pen.taper == true))
                        HStack(spacing: 2) {
                            ForEach(["solid", "dash", "dot"], id: \.self) { d in
                                Button { set.t.pen.dash = d } label: {
                                    DashSample(dash: d).frame(width: 46, height: 10).frame(maxWidth: .infinity).frame(height: 36)
                                        .background(t.pen.dash == d ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.clear), in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                        .padding(3).fieldBG(capsule: true)
                    }
                }
                .frame(width: 252)
                VStack(alignment: .leading, spacing: 0) {
                    if hl {
                        HLRoleEditor(ed: ed).padding(.bottom, 14)
                    } else {
                        h4("Brush", first: true)
                        slider("Pressure", Binding(get: { set.t.pen.sens ?? 1 }, set: { set.t.pen.sens = abs($0 - 1) < 0.01 ? nil : $0 }), 0...1, 0.05)
                        slider("Smoothing", Binding(get: { set.t.pen.smooth ?? 0 }, set: { set.t.pen.smooth = $0 < 0.01 ? nil : $0 }), 0...1, 0.05)
                        slider("Opacity", Binding(get: { set.t.pen.op ?? 1 }, set: { set.t.pen.op = $0 > 0.99 ? nil : $0 }), 0.1...1, 0.05)
                        Toggle("Tapered ends", isOn: Binding(get: { set.t.pen.taper == true }, set: { set.t.pen.taper = $0 ? true : nil })).padding(.bottom, 4)
                    }
                    scribbleToggle(hl ? "hl" : "pen")
                    presetsEditor
                }
                .frame(width: 252)
            }
        case "marker":
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 0) {
                    h4("Colour", first: true)
                    colorGrid(Ink.penColors + t.cpen, t.mk.color, add: true) { c in set.t.mk.color = c }
                    slider("Size", $set.t.mk.w, 3...30, 0.5, curve: 1.6, sample: .marker(t.mk.color, chisel: t.mk.cap == "flat"))
                    Seg(options: [("round", "Round tip"), ("flat", "Chisel tip")], value: $set.t.mk.cap)
                }
                .frame(width: 252)
                VStack(alignment: .leading, spacing: 0) {
                    h4("Marker", first: true)
                    // where it goes, so nobody is surprised when an export comes out without it
                    Label(t.exportMarker ? "In exports (only what's on the page)" : "Not in exports", systemImage: "info.circle")
                        .font(.system(size: 13)).foregroundStyle(Color.secondary).padding(.bottom, 8)
                    Toggle("Include in exports", isOn: $set.t.exportMarker).padding(.bottom, 4)
                    scribbleToggle("marker")
                    presetsEditor
                }
                .frame(width: 252)
            }
        case "tape":
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 0) {
                    h4("Colour", first: true)
                    colorGrid(Ink.penColors + t.cpen, t.tp.color, add: true) { c in set.t.tp.color = c }
                    slider("Size", $set.t.tp.w, 6...60, 1)
                    Seg(options: [("flat", "Square ends"), ("round", "Round ends")], value: $set.t.tp.cap)
                }
                .frame(width: 252)
                VStack(alignment: .leading, spacing: 0) {
                    h4("Pattern", first: true)
                    Seg(options: [("solid", "Solid"), ("stripes", "Stripes"), ("dots", "Dots"), ("grid", "Grid")], value: $set.t.tpPat).padding(.bottom, 12)
                    h4("Studying")
                    Toggle("Cover answer highlights", isOn: $set.t.tpHide).padding(.bottom, 10)
                    HStack(spacing: 8) {
                        Button("Show all") { ed.showAllTape(true) }.appButton()
                        Button("Cover all") { ed.showAllTape(false) }.appButton()
                    }
                    .padding(.bottom, 8)
                    Button("Reveal step by step", systemImage: "rectangle.bottomhalf.filled") { ed.fly = nil; ed.startReveal() }.appButton().padding(.bottom, 10)
                    Label("Tap tape to see under it. Not in exports.", systemImage: "info.circle")
                        .font(.system(size: 13)).foregroundStyle(Color.secondary)
                }
                .frame(width: 252)
            }
            .onChange(of: set.t.tpHide) { _, _ in ed.tapeOpen = []; ed.refreshTape() }
        case "text":
            h4("Font", first: true)
            Picker("Font", selection: $set.t.text.font) { ForEach(TextStyle.fonts, id: \.0) { k, l in Text(l).tag(k) } }
                .pickerStyle(.menu).padding(.bottom, 8)
            h4("Colour")
            colorGrid(Ink.penColors + t.cpen, t.text.color, add: false) { set.t.text.color = $0 }
            slider("Size", $set.t.text.size, 8...72, 1)
            Toggle("Snap to grid", isOn: $set.t.text.grid).padding(.bottom, 12)
        case "eraser":
            h4("Eraser", first: true)
            Seg(options: [("stroke", "Stroke"), ("precision", "Precision")], value: $set.t.er.mode).padding(.bottom, 12)
            slider("Size", $set.t.er.r, 3...60, 1, sample: .eraser)
            Toggle("Back to my tool after erasing", isOn: Binding(get: { set.t.er.back == true }, set: { set.t.er.back = $0 ? true : nil })).padding(.top, 8)
        case "lasso":
            h4("Select", first: true)
            Seg(options: [("stroke", "Stroke"), ("precision", "Precision")], value: $set.t.sel).padding(.bottom, 12)
            h4("When resizing")
            Seg(options: [("keep", "Keep line width"), ("scale", "Scale line width")], value: $set.t.wmode).padding(.bottom, 12)
        default: EmptyView()
        }
    }

    /// The presets of this tool: tap to use, × to delete; save the brush as a new one, or update the one in use.
    /// The highlighter's or the marker's presets and current brush, whichever is in use.
    var hlL: WritableKeyPath<ToolState, [HLCfg]> { ToolState.hlList(set.t.tool) }
    var hlC: WritableKeyPath<ToolState, HLCfg> { ToolState.hlCur(set.t.tool) }

    @ViewBuilder var presetsEditor: some View {
        let hl = set.t.tool == "hl" || set.t.tool == "marker"
        let count = hl ? set.t[keyPath: hlL].count : set.t.presets.pen.count
        presetsHeader(count)
        if editingPresets && count > 0 { presetList(hl, count) }
        else if count > 0 { presetSwatches(hl) }
        Color.clear.frame(height: 0).onAppear { if ed.presetsEdit { ed.presetsEdit = false; editingPresets = true } }
        if !editingPresets { presetSave(hl) }
    }

    func presetsHeader(_ count: Int) -> some View {
        HStack {
            h4("Presets")
            Spacer()
            if count > 0 {
                Button(editingPresets ? "Done" : "Edit") { withAnimation(.snappy(duration: 0.2)) { editingPresets.toggle() } }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accentColor).buttonStyle(.plain)
            }
        }
    }

    /// A real list: drag the handles to reorder, swipe or tap − to delete, tap a name to rename.
    func presetList(_ hl: Bool, _ count: Int) -> some View {
        List {
            ForEach(0..<count, id: \.self) { i in presetRow(hl, i) }
                .onMove { from, to in presetMove(hl, from, to) }
                .onDelete { at in presetDelete(hl, at) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .frame(height: min(CGFloat(count) * 52, 320))
        .padding(.bottom, 10)
    }

    func presetRow(_ hl: Bool, _ i: Int) -> some View {
        HStack(spacing: 10) {
            presetSwatch(hl, i, on: false) {}.allowsHitTesting(false)
            TextField("Preset \(i + 1)", text: presetName(hl, i)).font(.system(size: 15))
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder func presetSwatch(_ hl: Bool, _ i: Int, on: Bool, _ tap: @escaping () -> Void) -> some View {
        if hl, let p = set.t[keyPath: hlL][safe: i] {
            let isHL = set.t.tool == "hl"
            InkPreset(color: p.color, w: isHL ? p.w : p.w * 0.6, hl: isHL, dash: "solid", flat: p.cap == "flat", cm: isHL && p.cm == true, on: on, badge: isHL ? HLRole.badge(p, ed) : nil, action: tap)
        } else if !hl, let p = set.t.presets.pen[safe: i] {
            InkPreset(color: p.color, w: p.w, hl: false, dash: p.dash, flat: false, cm: false, on: on, action: tap)
        }
    }

    func presetName(_ hl: Bool, _ i: Int) -> Binding<String> {
        Binding(
            get: { (hl ? self.set.t[keyPath: self.hlL][safe: i]?.name : self.set.t.presets.pen[safe: i]?.name) ?? "" },
            set: { v in
                let n: String? = v.trimmingCharacters(in: .whitespaces).isEmpty ? nil : v
                if hl { if i < self.set.t[keyPath: self.hlL].count { self.set.t[keyPath: self.hlL][i].name = n } }
                else if i < self.set.t.presets.pen.count { self.set.t.presets.pen[i].name = n }
            })
    }
    func presetMove(_ hl: Bool, _ from: IndexSet, _ to: Int) {
        if hl { set.t[keyPath: hlL].move(fromOffsets: from, toOffset: to) } else { set.t.presets.pen.move(fromOffsets: from, toOffset: to) }
    }
    func presetDelete(_ hl: Bool, _ at: IndexSet) {
        if hl { set.t[keyPath: hlL].remove(atOffsets: at) } else { set.t.presets.pen.remove(atOffsets: at) }
        let left = hl ? set.t[keyPath: hlL].count : set.t.presets.pen.count
        if left == 0 { editingPresets = false }
    }

    func presetSwatches(_ hl: Bool) -> some View {
        let n = hl ? set.t[keyPath: hlL].count : set.t.presets.pen.count
        return FlowRow {
            ForEach(0..<n, id: \.self) { i in
                presetSwatch(hl, i, on: presetOn(hl, i)) { presetUse(hl, i) }
            }
        }
        .padding(.bottom, 10)
    }
    func presetOn(_ hl: Bool, _ i: Int) -> Bool {
        if hl { guard let p = set.t[keyPath: hlL][safe: i] else { return false }; return BrushMatch.hl(p, set.t[keyPath: hlC]) }
        guard let p = set.t.presets.pen[safe: i] else { return false }; return BrushMatch.pen(p, set.t.pen)
    }
    func presetUse(_ hl: Bool, _ i: Int) {
        if hl { if let p = set.t[keyPath: hlL][safe: i] { set.t[keyPath: hlC] = p } }
        else if let p = set.t.presets.pen[safe: i] { set.t.pen = p }
    }

    @ViewBuilder func presetSave(_ hl: Bool) -> some View {
        let kind = hl ? set.t.tool : "pen"
        let exists = hl ? set.t[keyPath: hlL].contains { BrushMatch.hl($0, self.set.t[keyPath: self.hlC]) } : set.t.presets.pen.contains { BrushMatch.pen($0, self.set.t.pen) }
        // the brush started from a preset and was changed since: offer to update that preset
        let from: Int? = hl ? set.t[keyPath: hlL].firstIndex { $0.name != nil && $0.name == self.set.t[keyPath: self.hlC].name } : set.t.presets.pen.firstIndex { $0.name != nil && $0.name == self.set.t.pen.name }
        HStack(spacing: 8) {
            Button { Presets.saveCurrent(kind) } label: {
                Label(exists ? "Saved" : "Save this brush", systemImage: exists ? "checkmark" : "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(exists)
            if !exists, let i = from {
                Button { Presets.update(kind, i) } label: { Label("Update", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        }
    }

    func removeX(_ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.secondary).frame(width: 28, height: 28) }.buttonStyle(.plain)
    }
}

struct DashSample: View {
    let dash: String
    var body: some View {
        Canvas { ctx, size in
            var p = Path(); p.move(to: CGPoint(x: 4, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width - 4, y: size.height / 2))
            let d: [CGFloat] = dash == "dash" ? [8, 6] : dash == "dot" ? [0.1, 7] : []
            ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: d))
        }
    }
}

/// Wrapping row for preset lists.
struct FlowRow: Layout {
    var spacing: CGFloat = 4
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rh: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > w && x > 0 { x = 0; y += rh + spacing; rh = 0 }; x += z.width + spacing; rh = max(rh, z.height) }
        return CGSize(width: w, height: y + rh)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, rh: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > b.maxX && x > b.minX { x = b.minX; y += rh + spacing; rh = 0 }; s.place(at: CGPoint(x: x, y: y), proposal: .unspecified); x += z.width + spacing; rh = max(rh, z.height) }
    }
}

// MARK: - selection bar

struct SelBar: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var styling = false
    var hasInk: Bool { ed.sel?.strokes.isEmpty == false || ed.sel?.objects.isEmpty == false }
    var hasText: Bool { ed.sel?.tx?.isEmpty == false }

    /// A short row of icons in one glass group; everything else lives in the system More menu.
    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    if ed.sel?.area == true {
                        icon("doc.on.doc", "Copy as picture") { ed.copyArea(); ed.clearSel() }
                        icon("photo.badge.plus", "Add as a picture") { ed.areaToPicture() }
                        icon("square.and.arrow.up", "Share") { if let im = ed.areaImage() { ui.share = ShareItems(items: [im]) } }
                        icon("xmark", "Done") { ed.clearSel() }
                    }
                    if hasInk {
                        icon("doc.on.doc", "Copy") { ed.copy() }
                        icon("scissors", "Cut") { ed.cut() }
                        icon("plus.square.on.square", "Duplicate") { ed.dup() }
                        if ed.selPicture != nil { icon("crop", "Crop") { ed.cropping = ed.selPicture?.id } }
                        icon("paintpalette", "Style") { styling.toggle() }
                            .popover(isPresented: $styling, arrowEdge: .bottom) {
                                SelStyle(ed: ed).frame(width: 290).presentationCompactAdaptation(.popover).popSurface()
                                    .environmentObject(set).environment(\.pal, pal)
                            }
                    }
                    if ed.sel?.area != true || hasText { more }
                }
                .padding(.horizontal, 4)
                .surface(in: Capsule())

                if ed.sel?.area != true {
                Button(role: .destructive) { ed.delSel() } label: {
                    Image(systemName: "trash").font(.system(size: 16, weight: .semibold)).foregroundStyle(.red).frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .surface(in: Circle())
                .accessibilityLabel("Delete")
                }
            }
        }
    }

    var more: some View {
        Menu {
            if hasText {
                Button("Copy PDF text", systemImage: "doc.on.doc") { ed.copySelText() }
                Button("Highlight text", systemImage: "highlighter") { ed.highlightSelText() }
            }
            if hasInk && ed.sel?.strokes.isEmpty == false && set.t.localOcr {
                Button("Copy as text", systemImage: "character.cursor.ibeam") { ed.copySelAsText() }
                Button("Convert to text", systemImage: "textformat") { ed.convertSelToText() }
                Divider()
            }
            if hasInk {
                Button("Work out with units", systemImage: "function") { ed.openUnits() }
                if ed.selLink != nil { Button("Remove link", systemImage: "link") { ed.unlinkSel() } }
                Button(ed.selLink != nil ? "Change link…" : "Link to a page…", systemImage: "link.badge.plus") { ed.linking = true }
                if let s = ed.sel, s.strokes.isEmpty, s.objects.count == 1, let oid = s.objects.first, let o = ed.nb.pages[safe: s.page]?.images.first(where: { $0.id == oid }), o.fill != nil {
                    Button(o.votes?[Me.id] != nil ? "Take back my vote" : "Vote for this", systemImage: "hand.thumbsup") { ed.toggleVote(s.page, oid) }
                }
                Menu("Arrange", systemImage: "rectangle.3.group") {
                    if let s = ed.sel, s.strokes.count + s.objects.count >= 2 {
                        Section("Align") {
                            Button("Left", systemImage: "align.horizontal.left") { ed.alignSel("left") }
                            Button("Centre", systemImage: "align.horizontal.center") { ed.alignSel("center") }
                            Button("Right", systemImage: "align.horizontal.right") { ed.alignSel("right") }
                            Button("Top", systemImage: "align.vertical.top") { ed.alignSel("top") }
                            Button("Middle", systemImage: "align.vertical.center") { ed.alignSel("middle") }
                            Button("Bottom", systemImage: "align.vertical.bottom") { ed.alignSel("bottom") }
                        }
                        Section {
                            Button("Space evenly across", systemImage: "distribute.horizontal.center") { ed.distributeSel(horizontal: true) }
                            Button("Space evenly down", systemImage: "distribute.vertical.center") { ed.distributeSel(horizontal: false) }
                        }
                    }
                    Section {
                        if let s = ed.sel, s.strokes.count + s.objects.count == 2 { Button("Connect with an arrow", systemImage: "arrow.right") { ed.connectSelection() } }
                        if ed.selGrouped { Button("Ungroup", systemImage: "square.dashed") { ed.ungroupSel() } }
                        else if let s = ed.sel, s.strokes.count + s.objects.count >= 2 { Button("Group", systemImage: "square.on.square.dashed") { ed.groupSel() } }
                        Button("Lock", systemImage: "lock") { ed.lockSel() }
                    }
                }
                if ed.nb.isBoard { Button("Export SVG", systemImage: "square.and.arrow.up") { ed.exportSVG() } }
                Button("Copy picture of this area", systemImage: "photo.on.rectangle") { ed.copyArea() }
                Button("Save as snippet", systemImage: "square.and.arrow.down") { if let c = ed.copy(quiet: true) { ui.pendingClip = c; ui.modal = .snippet(existing: nil) } }
                Button("Comment", systemImage: "text.bubble") { if let s = ed.sel { let box = s.box, p = s.page; ed.clearSel(); ed.cmNew(p, box, "#c9a3ff", sid: nil) } }
                Button("Add to index", systemImage: "list.bullet.indent") { ed.addSelToIndex() }
                if !set.t.aiOff { Button("Ask AI", systemImage: "sparkle") { ed.askAboutSelection() } }
                Divider()
                Button("Share image", systemImage: "square.and.arrow.up") { if let s = ed.sel, let im = ed.selImage(ink: true, page: s.page) { ui.share = ShareItems(items: [im]) } }
                if let s = ed.sel, ed.nb.pages[safe: s.page]?.images.contains(where: { s.objects.contains($0.id) && $0.src != nil }) == true {
                    Button("Update from file", systemImage: "arrow.clockwise") { ed.refreshLive(force: true, only: s.objects) }
                }
                Button("Copy as image", systemImage: "photo.on.rectangle") { ed.copySelImage() }
                Button("Copy everything here as a picture", systemImage: "camera.viewfinder") { ed.copyArea() }

                Divider()
                Toggle(isOn: Binding(get: { set.t.wmode == "scale" }, set: { set.t.wmode = $0 ? "scale" : "keep" })) { Label("Scale line width with size", systemImage: "arrow.up.left.and.arrow.down.right") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.primary).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("More")
    }

    func icon(_ sf: String, _ label: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: sf).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.primary).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Colour and line width for whatever is selected.
struct SelStyle: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    @State private var scale = 1.0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Colour").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 8), spacing: 6) {
                ForEach(Ink.penColors + set.t.cpen, id: \.self) { c in
                    Button { ed.restyleSel(color: c, scale: nil) } label: { Swatch(hex: c, on: false, size: 28) }.buttonStyle(.plain)
                }
            }
            Text("Line width").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack {
                Image(systemName: "minus").foregroundStyle(.secondary)
                SafeSlider(value: scale, lo: 0.25, hi: 4, curve: 1.6, live: { scale = $0 }, done: { v in ed.restyleSel(color: nil, scale: v); scale = 1 })
                Image(systemName: "plus").foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }
}

// MARK: - index, clipboard, history

struct IndexFly: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    @State private var filter = "all"
    @State private var q = ""
    @State private var ocr: [String: PageOCR] = [:]
    @State private var ai: AINote?
    struct Found: Identifiable { let id = UUID(); let page: Int; let box: [Double]?; let y: Double?; let text: String; let kind: String }
    func load() { ocr = OCR.load(ed.pkg); ai = Brain.load(ed.pkg) }
    var found: [Found] {
        let n = q.lowercased().trimmingCharacters(in: .whitespaces)
        guard n.count >= 2 else { return [] }
        let qw = Words.split(n)
        var out: [Found] = []
        for (i, p) in ed.nb.pages.enumerated() {
            for l in ocr[p.id]?.lines ?? [] where l.text.lowercased().contains(n) || (!qw.isEmpty && Words.matches(qw, in: l.words)) {
                out.append(Found(page: i, box: l.box, y: l.box[1], text: l.text, kind: "Handwriting"))
            }
            for o in p.images where o.kind == "text" && (o.text ?? "").lowercased().contains(n) {
                out.append(Found(page: i, box: [o.x, o.y, o.x + o.w, o.y + o.h], y: o.y, text: o.text ?? "", kind: "Typed"))
            }
            if let pg = ai?.pages[p.id], (pg.title + " " + (pg.drawing ?? "")).lowercased().contains(n) {
                out.append(Found(page: i, box: nil, y: nil, text: pg.drawing ?? pg.title, kind: pg.drawing == nil ? "Page title" : "Drawing"))
            }
        }
        // one row per page (the first match); the page's other matches are counted on it
        var seen = Set<Int>(), first: [Found] = []
        for f in out where seen.insert(f.page).inserted { first.append(f) }
        return first
    }
    func more(_ page: Int) -> Int { max(0, allCount[page, default: 1] - 1) }
    var allCount: [Int: Int] {
        let n = q.lowercased().trimmingCharacters(in: .whitespaces), qw = Words.split(n)
        var c: [Int: Int] = [:]
        for (i, p) in ed.nb.pages.enumerated() {
            c[i] = (ocr[p.id]?.lines ?? []).filter { $0.text.lowercased().contains(n) || (!qw.isEmpty && Words.matches(qw, in: $0.words)) }.count
        }
        return c
    }
    func title(_ j: Int) -> String? {
        let p = ed.nb.pages[j]
        if let t = ai?.pages[p.id]?.title, !t.isEmpty { return t }
        return ocr[p.id]?.lines.first { $0.text.contains { $0.isLetter || $0.isNumber } }?.text
    }
    /// What to show next to a page number: its title, or why there isn't one yet.
    func label(_ j: Int) -> (String, Bool) {
        if let t = title(j) { return (t, true) }
        let p = ed.nb.pages[j]
        if p.strokes.isEmpty && p.images.isEmpty && p.pdf == nil { return ("Blank", false) }
        if p.pdf != nil && p.strokes.isEmpty { return ("PDF page", false) }
        if OCR.stale(p, ocr) { return ("Reading…", false) }
        return ("Drawing", false)
    }
    var body: some View {
        OnDoc(pulse: ed.pulse) {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.secondary)
                TextField("Find in notebook", text: $q).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondary) }.buttonStyle(.plain) }
            }
            .font(.system(size: 15))
            .padding(.horizontal, 12).frame(height: 38)
            .fieldBG(capsule: true)
            .padding(.bottom, 12)
            if !q.isEmpty {
                let f = found
                if f.isEmpty { Text("Not found").font(.system(size: 13)).foregroundStyle(Color.secondary).padding(.bottom, 10) }
                ForEach(f.prefix(60)) { h in
                    Button {
                        if let b = h.box { ed.canvas?.show(page: h.page, box: b) } else { ed.canvas?.jump(page: h.page, y: h.y) }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(h.text).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                            Text("Page \(h.page + 1)" + (more(h.page) > 0 ? " · \(more(h.page) + 1) matches" : "")).font(.system(size: 12)).foregroundStyle(Color.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 7).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } else {
                indexBody
            }
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: .snIndexed)) { n in if (n.object as? URL)?.standardizedFileURL == ed.pkg.standardizedFileURL { load() } }
        }
    }
    @ViewBuilder var indexBody: some View {
        let kinds = ["all"] + Array(Set(ed.nb.index.map { $0.kind == "smart" ? ($0.label.components(separatedBy: " ").dropLast().joined(separator: " ")) : $0.kind })).sorted()
        let list = ed.nb.index.filter { e in filter == "all" || (e.kind == "smart" ? e.label.hasPrefix(filter) : e.kind == filter) }.sorted { ($0.page, $0.y) < ($1.page, $1.y) }
        VStack(alignment: .leading, spacing: 0) {
            Text("Index").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).padding(.bottom, 10)
            if kinds.count > 2 {
                FlowRow {
                    ForEach(kinds, id: \.self) { k in
                        Button { filter = k } label: {
                            Text(k == "all" ? "All" : k == "bookmark" ? "Bookmarks" : k == "manual" ? "Added" : k).font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 11).frame(height: 30).foregroundStyle(filter == k ? .white : Color.primary)
                                .background(filter == k ? Color.accentColor : pal.field, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 10)
            }
            if list.isEmpty { Text("None yet").font(.system(size: 13)).foregroundStyle(Color.secondary).padding(.bottom, 10) }
            ForEach(list) { e in
                HStack(spacing: 2) {
                    Button { ed.canvas?.jump(page: e.page, y: e.y); ed.fly = nil } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                if let c = e.color {
                                    if let sy = e.sym { Image(systemName: sy).font(.system(size: 11, weight: .bold)).foregroundStyle(Color(hex: c)).frame(width: 14) }
                                    else { RoundedRectangle(cornerRadius: 3).fill(Color(hex: c)).frame(width: 10, height: 10) }
                                }
                                Text(e.label).font(.system(size: 14, weight: .semibold))
                            }
                            Text("Page \(e.page + 1)").font(.system(size: 12)).foregroundStyle(Color.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { ed.nb.index.removeAll { $0.id == e.id }; ed.changed() } label: { Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(Color.secondary).frame(width: 28, height: 28) }.buttonStyle(.plain)
                }
            }
            if !ed.nb.comments.isEmpty {
                Text("Comments").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).padding(.top, 14).padding(.bottom, 6)
                ForEach(ed.nb.comments.sorted { ($0.page, $0.y) < ($1.page, $1.y) }) { c in
                    Button { ed.fly = nil; ed.canvas?.jump(page: c.page, y: c.y - 80); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { ed.cmOpen = c.id } } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(Color(hex: c.color)).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.text.isEmpty ? (c.ink.isEmpty ? "Empty comment" : "Handwritten comment") : c.text).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                                Text("Page \(c.page + 1)").font(.system(size: 12)).foregroundStyle(Color.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if let o = ai?.outline, !o.isEmpty {
                Text("Contents").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).padding(.top, 14).padding(.bottom, 6)
                ForEach(o, id: \.self) { h in
                    Button { if let b = h.box { ed.canvas?.show(page: h.page, box: b) } else { ed.canvas?.jump(page: h.page, y: max(0, h.y - 60)) } } label: {
                        HStack(spacing: 8) {
                            Text(h.title).font(.system(size: h.level == 1 ? 15 : 14, weight: h.level == 1 ? .semibold : .regular))
                                .foregroundStyle(h.level == 3 ? Color.secondary : Color.primary).lineLimit(1)
                            Spacer(minLength: 6)
                            Text("\(h.page + 1)").font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.secondary)
                        }
                        .padding(.leading, CGFloat(h.level - 1) * 16).padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Text("Pages").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).padding(.top, 14).padding(.bottom, 10)
            if let a = ai, !a.summary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !a.title.isEmpty { Text(a.title).font(.system(size: 14, weight: .semibold)) }
                    Text(a.summary).font(.system(size: 13)).foregroundStyle(Color.secondary)
                    if !a.tags.isEmpty { Text(a.tags.map { "#" + $0 }.joined(separator: "  ")).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accentColor) }
                }
                .padding(.bottom, 10)
            }
            if (0..<ed.nb.pages.count).contains(where: { title($0) != nil }) {
                ForEach(0..<ed.nb.pages.count, id: \.self) { j in
                    Button { ed.canvas?.jump(page: j, y: nil) } label: {
                        HStack(spacing: 10) {
                            Text("\(j + 1)").font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 28, height: 28)
                                .foregroundStyle(j == ed.curPage ? .white : Color.primary)
                                .background(j == ed.curPage ? Color.accentColor : pal.field, in: RoundedRectangle(cornerRadius: 8))
                            let lb = label(j)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(lb.0).font(.system(size: 14)).lineLimit(1).foregroundStyle(lb.1 ? Color.primary : Color.secondary)
                                if Settings.shared.t.aiDescribe, let d = ai?.pages[ed.nb.pages[j].id]?.summary, !d.isEmpty {
                                    Text(d).font(.system(size: 12)).foregroundStyle(Color.secondary).lineLimit(2)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .contextMenu {
                        let lines = ocr[ed.nb.pages[j].id]?.lines ?? []
                        if lines.isEmpty { Text("Nothing read on this page yet") }
                        else {
                            Section("Read from your handwriting") { ForEach(Array(lines.prefix(12).enumerated()), id: \.offset) { Text($0.element.text) } }
                            Button("Copy text", systemImage: "doc.on.doc") { UIPasteboard.general.string = lines.map(\.text).joined(separator: "\n") }
                        }
                    }
                }
            } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 4)], spacing: 4) {
                ForEach(0..<ed.nb.pages.count, id: \.self) { j in
                    Button { ed.canvas?.jump(page: j, y: nil) } label: {
                        Text("\(j + 1)").font(.system(size: 14, weight: .semibold)).monospacedDigit().frame(maxWidth: .infinity).frame(height: 38)
                            .foregroundStyle(j == ed.curPage ? .white : Color.primary)
                            .background(j == ed.curPage ? Color.accentColor : pal.field, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
            }
            }
        }
    }
}

struct ClipFly: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var store = SnippetStore.shared
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var filter = "all"
    var body: some View {
        OnDoc(pulse: ed.pulse) {
        let colls = store.collections
        let f = colls.contains(filter) ? filter : "all"
        let shown = store.all.filter { f == "all" || $0.coll == f }
        VStack(alignment: .leading, spacing: 0) {
            h("Recent copies")
            if EditorController.clips.isEmpty { none }
            grid {
                ForEach(Array(EditorController.clips.enumerated()), id: \.offset) { _, c in
                    tile(c.image, c.t.ago) { ed.paste(c); ed.fly = nil }
                        .contextMenu { Button("Save as snippet…", systemImage: "square.and.arrow.down") { ui.pendingClip = c; ui.modal = .snippet(existing: nil) } }
                }
            }
            h("Saved snippets").padding(.top, 14)
            if colls.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(["all"] + colls, id: \.self) { c in chip(c == "all" ? "All" : c, f == c) { filter = c } } }
                }.padding(.bottom, 8)
            }
            if shown.isEmpty { none }
            grid {
                ForEach(shown) { s in
                    tile(store.thumb(s), s.name) { ed.paste(store.clip(s)); ed.fly = nil }
                        .contextMenu {
                            Button("Rename or move…", systemImage: "pencil") { ui.modal = .snippet(existing: s.id) }
                            Button("Delete", systemImage: "trash", role: .destructive) { store.delete(s.id) }
                        }
                }
            }
        }
        .id(ed.pulse.rev)
        }
    }
    var none: some View { Text("None yet").font(.system(size: 13)).foregroundStyle(Color.secondary).padding(.bottom, 4) }
    func h(_ s: String) -> some View { Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).padding(.bottom, 10) }
    func grid<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6, content: c)
    }
    func chip(_ l: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(on ? .white : Color.primary).background(on ? Color.accentColor : pal.field, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
    func tile(_ im: UIImage?, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 4) {
                Group { if let im { Image(uiImage: im).resizable().scaledToFit() } else { Color.white } }
                    .frame(height: 54).frame(maxWidth: .infinity).background(Color.white, in: RoundedRectangle(cornerRadius: 7))
                Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .padding(6).fieldBG().contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }
}

struct HistFly: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    @State private var open: Set<Int> = []

    /// Runs of the same kind of edit made close together become one row.
    struct Run { let first: Int; let last: Int; let label: String; let t: Date }
    func runs(_ ops: [UndoOp]) -> [Run] {
        var out: [Run] = []
        for (j, op) in ops.enumerated() {
            if let r = out.last, r.label == op.label, op.t.timeIntervalSince(ops[r.last].t) < 90 {
                out[out.count - 1] = Run(first: r.first, last: j, label: r.label, t: op.t)
            } else { out.append(Run(first: j, last: j, label: op.label, t: op.t)) }
        }
        return out
    }

    var body: some View {
        OnDoc(pulse: ed.pulse) {
        VStack(alignment: .leading, spacing: 2) {
            Text("History").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).padding(.bottom, 8)
            if ed.undoS.isEmpty && ed.redoS.isEmpty { Text("None yet").font(.system(size: 13)).foregroundStyle(Color.secondary) }
            if !ed.redoS.isEmpty {
                row(ed.redoS.count == 1 ? ed.redoS[0].label : "\(ed.redoS.count) undone", ed.redoS.last?.t ?? Date(), n: 1, cur: false, fut: true)
                    .onTapGesture { for _ in 0..<ed.redoS.count { ed.redo() } }
            }
            let rs = runs(ed.undoS)
            ForEach(Array(rs.enumerated().reversed()), id: \.offset) { k, r in
                let isCur = r.last == ed.undoS.count - 1
                row(r.label, r.t, n: r.last - r.first + 1, cur: isCur, fut: false, expanded: open.contains(k)) {
                    if open.contains(k) { open.remove(k) } else { open.insert(k) }
                }
                .onTapGesture { while ed.undoS.count > r.last + 1 { ed.undo() } }
                if open.contains(k) && r.last > r.first {
                    ForEach((r.first..<r.last).reversed(), id: \.self) { j in
                        row(ed.undoS[j].label, ed.undoS[j].t, n: 1, cur: false, fut: false).padding(.leading, 18)
                            .onTapGesture { while ed.undoS.count > j + 1 { ed.undo() } }
                    }
                }
            }
        }
        .id(ed.undoN * 1000 + ed.redoN)
        }
    }
    func row(_ label: String, _ t: Date, n: Int, cur: Bool, fut: Bool, expanded: Bool = false, toggle: (() -> Void)? = nil) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(n > 1 ? "\(label) ×\(n)" : label).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.primary)
                Text(t.formatted(date: .omitted, time: .shortened)).font(.system(size: 12)).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
            if n > 1, let toggle {
                Button(action: toggle) {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(Color.secondary).frame(width: 32, height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(cur ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 11))
        .opacity(fut ? 0.45 : 1)
        .contentShape(Rectangle())
    }
}

/// A saved link in a group: opens the page, shows the note.
struct LinkView: View {
    let item: Item
    @Environment(\.pal) var pal
    var body: some View {
        VStack(spacing: 18) {
            LinkArt()
            Text(item.name).font(.system(size: 22, weight: .bold))
            if let n = item.note { Text(n).foregroundStyle(Color.secondary).multilineTextAlignment(.center).frame(maxWidth: 480) }
            if let s = item.link, let u = URL(string: s) {
                Link(destination: u) { Label(u.host() ?? s, systemImage: "safari").font(.system(size: 16, weight: .semibold)) }.appButton(prominent: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum CustomColor { static var last: (hex: String, hl: Bool, t: Date)? }

/// A tool-size slider: the thumb and number move smoothly; the setting is written once on release.
/// A sample of the brush at the size being set: a short wave for inks, a circle for the eraser.
struct BrushSample: View {
    enum Kind: Equatable { case pen(String, dash: String, op: Double, sens: Double = 1, taper: Bool = false), hl(String, flat: Bool), marker(String, chisel: Bool), pencil(String = "HB", tip: String = "sharp"), eraser }
    let kind: Kind
    let width: Double
    @Environment(\.displayScale) var scale
    var ink: String {
        switch kind { case .pen(let c, _, _, _, _), .hl(let c, _), .marker(let c, _): return c; case .pencil(let g, _): return Graphite.grades[g]?.c ?? "#55575c"; case .eraser: return "#8e8e93" }
    }
    /// White or very light ink is drawn on a dark card so you can see it.
    var light: Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hex: ink).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.78
    }
    var body: some View {
        Canvas { ctx, size in
            let w = CGFloat(width), midY = size.height / 2
            if case .eraser = kind {
                let r = min(w, size.height / 2 - 2)
                let c = CGRect(x: size.width / 2 - r, y: midY - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: c), with: .color(.gray.opacity(0.25)))
                ctx.stroke(Path(ellipseIn: c), with: .color(.gray), lineWidth: 1.5)
                return
            }
            // a gentle S, pressed lightly at the ends and harder in the middle — like a real stroke
            var s = Stroke()
            let x0: Double = 26, x1 = Double(size.width) - 26, amp = max(0, min(12, Double(size.height) / 2 - Double(w) - 2))
            var pts: [Double] = []
            for i in 0...90 {
                let f = Double(i) / 90
                pts += [x0 + (x1 - x0) * f, Double(midY) - sin(f * .pi * 2) * amp, 0.18 + 0.82 * pow(sin(f * .pi), 0.7)]
            }
            switch kind {
            case .pen(let c, let dash, let op, let sens, let taper):
                s.tool = "pen"; s.color = c; s.w = width; s.ps = sens
                if dash != "solid" { s.dash = dash }
                if op < 0.99 { s.op = op }
                s.pts = Geo.finishPen(pts, smooth: 0, taper: taper)
            case .hl(let c, let flat):
                s.tool = "hl"; s.color = c; s.w = width; s.cap = flat ? "flat" : "round"; s.pts = pts
            case .marker(let c, let chisel):
                // a fixed id: the texture comes from it, so the sample doesn't change pattern while you drag
                s.tool = "marker"; s.id = "brush-sample"; s.color = c; s.w = width; s.cap = chisel ? "flat" : "round"; s.pts = pts
            case .pencil(let g, let tip):
                s.tool = "pencil"; s.grade = g; s.tip = tip; s.w = width; s.seed = 7; s.color = ink; s.pts = pts
            case .eraser: break
            }
            ctx.withCGContext { cg in
                if s.tool == "hl" { cg.setAlpha(StrokeDraw.HLA) }
                StrokeDraw.draw(s, ctx: cg, k: scale)
            }
        }
        .background(light ? Color(hex: "#2c2c2e") : Color(hex: "#fbfaf6"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(nil, value: width)
    }
}

struct ToolSlider: View {
    let label: String
    @Binding var value: Double
    let lo: Double, hi: Double, step: Double
    var curve: Double = 1
    var sample: BrushSample.Kind? = nil       // live preview of the size while you drag
    @Environment(\.pal) var pal
    @State private var live: Double?
    var body: some View {
        let v = live ?? value
        VStack(spacing: 6) {
            if let sample { BrushSample(kind: sample, width: v).frame(height: 58).frame(maxWidth: .infinity) }
            HStack {
                Text(label).font(.system(size: 14, weight: .semibold)); Spacer()
                Text(step < 1 ? String(format: "%.1f", v) : "\(Int(v.isFinite ? v : 0))").font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Color.secondary)
            }
            SafeSlider(value: value, lo: lo, hi: hi, step: step, curve: curve, live: { live = $0 }, done: { value = $0; live = nil }).tint(Color.accentColor)
        }
    }
}

/// Shows a tool panel as a system popover anchored to the button that opened it (Liquid Glass comes from the system).
struct FlyPopover: ViewModifier {
    @ObservedObject var ed: EditorController
    let kinds: Set<String>
    let active: Bool
    let edge: Edge
    @Environment(\.pal) var pal
    @EnvironmentObject var set: Settings
    func body(content: Content) -> some View {
        content.popover(isPresented: Binding(
            get: { active && ed.fly != "index" && ed.fly.map { kinds.contains($0) } == true },   // the index is its own side panel
            set: { if !$0, let f = ed.fly, kinds.contains(f) { ed.fly = nil } }
        ), arrowEdge: edge) {
            FlyPanel(ed: ed, kind: ed.fly ?? kinds.first!)
                .frame(width: ed.fly == "tool" ? (ToolState.isInk(set.t.tool) || set.t.tool == "tape" ? 548 : 290) : 330)
                .frame(maxHeight: 660)
                .presentationCompactAdaptation(.popover).popSurface()
                .environmentObject(Settings.shared).environmentObject(UIState.shared).environmentObject(Library.shared)
                .environment(\.pal, pal)
        }
    }
}
extension Edge { var opposite: Edge { switch self { case .leading: return .trailing; case .trailing: return .leading; case .top: return .bottom; case .bottom: return .top } } }

/// The add-ons palette: every add-on's buttons as a grid of symbols, one tap each.
struct AddonFly: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var adds = Addons.shared
    @State private var showStore = false
    @Environment(\.pal) var pal
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let on = adds.list.filter(\.on)
            if on.isEmpty { Text("No add-ons turned on.").font(.system(size: 13)).foregroundStyle(Color.secondary) }
            Button { showStore = true } label: { Label("Get more add-ons", systemImage: "puzzlepiece.extension") }.font(.system(size: 13, weight: .semibold))
                .sheet(isPresented: $showStore) { AddonStore().presentationSizing(.page) }
            ForEach(on) { a in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        AddonIcon(symbol: a.symbol).foregroundStyle(Color.accentColor)
                        Text(a.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary)
                        Spacer()
                        if let bs = a.buttons, !bs.isEmpty {
                            // pin it: as its own toolbar on the page
                            Button { var x = a; x.toolbar = !(a.toolbar == true); adds.save(x) } label: {
                                Label(a.toolbar == true ? "On page" : "Pin as toolbar", systemImage: a.toolbar == true ? "pin.fill" : "pin")
                            }
                            .font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(a.toolbar == true ? .green : .accentColor).controlSize(.small)
                        }
                        if a.button && a.watchesStrokes {
                            let active = adds.drawMode == a.id
                            Button(active ? "Drawing on" : "Draw mode") { Addons.shared.press(a) }
                                .font(.system(size: 12, weight: .semibold)).buttonStyle(.bordered).tint(active ? .green : .accentColor).controlSize(.small)
                        }
                    }
                    if let bs = a.buttons, !bs.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 6)], spacing: 6) {
                            ForEach(bs, id: \.self) { b in
                                Button { Addons.shared.press(a, b.function) } label: {
                                    VStack(spacing: 4) {
                                        AddonIcon(symbol: b.symbol).font(.system(size: 18)).frame(height: 22)
                                        Text(b.name).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                                    }
                                    .foregroundStyle(Color.primary).frame(maxWidth: .infinity).frame(height: 56)
                                    .fieldBG()
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    let key = "addon:\(a.id):\(b.function)"
                                    if Settings.shared.t.quickList.contains(key) {
                                        Button("Remove from the Pencil ring", systemImage: "minus.circle") { Settings.shared.t.quickItems = Settings.shared.t.quickList.filter { $0 != key } }
                                    } else {
                                        Button("Add to the Pencil ring", systemImage: "plus.circle") { Settings.shared.t.quickItems = Settings.shared.t.quickList + [key] }
                                    }
                                }
                            }
                        }
                        Text("Hold a button to add it to the Pencil ring.").font(.system(size: 11)).foregroundStyle(Color.secondary)
                    }
                }
            }
        }
        .frame(width: 320)
    }
}


/// Squeeze or double-tap the Pencil (Settings → Gestures): a ring of glass buttons around the pencil tip —
/// tools, presets, actions and add-on buttons, in the order you set (Toolbars → Quick ring).
struct QuickMenu: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var shown = false
    var items: [String] { self.set.t.quickList.filter { valid($0) } }
    var body: some View {
        let list = items, n = list.count
        let R: CGFloat = n <= 8 ? 78 : n <= 12 ? 96 : 112
        ZStack {
            // the centre: close
            Button { ed.quick = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.secondary).frame(width: 34, height: 34) }
                .buttonStyle(.plain).glass(Circle())
            ForEach(Array(list.enumerated()), id: \.offset) { i, k in
                let ang = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(max(n, 1))
                Button { run(k) } label: { face(k).frame(width: 46, height: 46).contentShape(Circle()) }
                    .buttonStyle(.plain)
                    .glass(Circle())
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: on(k) ? 2 : 0))
                    .accessibilityLabel(QuickItem.label(k))
                    .offset(x: shown ? CGFloat(cos(ang)) * R : 0, y: shown ? CGFloat(sin(ang)) * R : 0)
                    .scaleEffect(shown ? 1 : 0.4)
                    .opacity(shown ? 1 : 0)
            }
        }
        .frame(width: R * 2 + 56, height: R * 2 + 56)
        .onAppear { withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) { shown = true } }
    }
    func valid(_ k: String) -> Bool {
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)) { return n < set.t.presets.pen.count }
        if k.hasPrefix("hp"), let n = Int(k.dropFirst(2)) { return n < set.t.presets.hl.count }
        if k.hasPrefix("mp"), let n = Int(k.dropFirst(2)) { return n < set.t.presets.mk.count }
        if k.hasPrefix("addon:") { let b = k.split(separator: ":"); return b.count == 3 && Addons.shared.list.contains { $0.id == String(b[1]) && $0.on } }
        return true
    }
    func on(_ k: String) -> Bool {
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)), n < set.t.presets.pen.count { let p = set.t.presets.pen[n]; return set.t.tool == "pen" && p.color == set.t.pen.color && abs(p.w - set.t.pen.w) < 0.05 }
        return ["pen", "pencil", "hl", "marker", "eraser", "lasso", "text"].contains(k) && set.t.tool == k
    }
    func face(_ k: String) -> some View { QuickFace(k: k) }
    func run(_ k: String) {
        ed.quick = nil
        func tool(_ x: String) { if set.t.tool != x { ed.prevTool = set.t.tool; set.t.tool = x } }
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)), n < set.t.presets.pen.count { set.t.pen = set.t.presets.pen[n]; tool("pen"); return }
        if k.hasPrefix("hp"), let n = Int(k.dropFirst(2)), n < set.t.presets.hl.count { set.t.hl = set.t.presets.hl[n]; tool("hl"); return }
        if k.hasPrefix("mp"), let n = Int(k.dropFirst(2)), n < set.t.presets.mk.count { set.t.mk = set.t.presets.mk[n]; tool("marker"); return }
        if k.hasPrefix("addon:") {
            let b = k.split(separator: ":").map(String.init)
            if b.count == 3, let a = Addons.shared.list.first(where: { $0.id == b[1] }) { Addons.shared.press(a, b[2]) }
            return
        }
        switch k {
        case "undo": ed.undo()
        case "redo": ed.redo()
        case "ai": withAnimation(Motion.panel) { ed.fly = "ai" }
        case "addpage": ed.addPage(after: ed.cp)
        case "image": ed.askPicture = true     // the Add picture menu (paste is one of its choices), not a silent paste of an old clipboard
        default: tool(k)
        }
    }
}

/// What one Pencil ring item looks like (the ring and its editor).
struct QuickFace: View {
    let k: String
    @EnvironmentObject var set: Settings
    var body: some View {
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)), n < Settings.shared.t.presets.pen.count {
            let p = Settings.shared.t.presets.pen[n]
            if p.dash == "dash" || p.dash == "dot" {
                let d = p.dash
                // dashed and dotted pens show their line, so they're told apart from the solid one
                // whole dashes or dots, spaced evenly and centred (a dash pattern cut off at one end looked lopsided)
                let lw = max(2.5, min(5, p.w * 1.2)), n = d == "dot" ? 4 : 3, W: CGFloat = 26
                let seg: CGFloat = d == "dot" ? 0 : (W - lw - CGFloat(n - 1) * lw * 1.4) / CGFloat(n)
                let step = (W - lw - seg) / CGFloat(n - 1)
                Path { q in
                    for j in 0..<n { let x = lw / 2 + CGFloat(j) * step; q.move(to: CGPoint(x: x, y: 11)); q.addLine(to: CGPoint(x: x + max(seg, 0.01), y: 11)) }
                }
                .stroke(Color(hex: p.color), style: StrokeStyle(lineWidth: lw, lineCap: .round))
                .frame(width: W, height: 22)
            } else {
                Circle().fill(Color(hex: p.color)).frame(width: max(10, min(24, p.w * 5)), height: max(10, min(24, p.w * 5)))
            }
        } else if k.hasPrefix("hp"), let n = Int(k.dropFirst(2)), n < Settings.shared.t.presets.hl.count {
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: Settings.shared.t.presets.hl[n].color).opacity(0.6)).frame(width: 22, height: 11)
        } else if k.hasPrefix("mp"), let n = Int(k.dropFirst(2)), n < Settings.shared.t.presets.mk.count {
            let p = Settings.shared.t.presets.mk[n]
            // solid, a chisel shows as a slanted bar
            RoundedRectangle(cornerRadius: p.cap == "flat" ? 1.5 : 5).fill(Color(hex: p.color)).frame(width: 22, height: max(6, min(12, p.w * 0.8)))
                .rotationEffect(.degrees(p.cap == "flat" ? -40 : 0))
        } else if k.hasPrefix("addon:") {
            let b = k.split(separator: ":").map(String.init)
            let a = Addons.shared.list.first { $0.id == b[1] }
            AddonIcon(symbol: (a?.buttons ?? []).first { $0.function == b[2] }?.symbol ?? a?.symbol ?? "puzzlepiece").font(.system(size: 17, weight: .medium)).foregroundStyle(Color.primary)
        } else if ["ai", "image", "addpage"].contains(k) {
            Image(systemName: k == "ai" ? "bubble.left.and.text.bubble.right" : k == "image" ? "photo" : "doc.badge.plus").font(.system(size: 17, weight: .medium)).foregroundStyle(Color.primary)
        } else {
            Ic(name: k, size: 20).foregroundStyle(Color.primary)
        }
    }
}

/// Centres the ring on the pencil tip, kept on screen.
struct QuickPlace: ViewModifier {
    let at: CGPoint, size: CGSize, origin: CGPoint
    func body(content: Content) -> some View {
        content
            .alignmentGuide(.leading) { d in -min(max(4, at.x - origin.x - d.width / 2), size.width - d.width - 4) }
            .alignmentGuide(.top) { d in -min(max(4, at.y - origin.y - d.height / 2), size.height - d.height - 4) }
    }
}


/// An add-on's buttons as a toolbar on the grid. Its first tile is a menu (condense to one tile, hide); condensed,
/// the one tile opens all its buttons. A part button that's waiting for a tap on the page stays lit.
struct AddonBar: View {
    let a: Addon
    var cols = 6, rows = 1
    var arrow: Edge = .bottom
    var resize: ((Int, Int) -> Void)? = nil
    @ObservedObject var adds = Addons.shared
    @Environment(\.pal) var pal
    func cell(_ b: Addon.Button) -> some View {
        let on = adds.pending?.addon == a.id && adds.pending?.function == b.function
        // the same button as the main toolbars: size, highlight and colours
        return RailButton(on: on) { AddonIcon(symbol: b.symbol).font(.system(size: 17, weight: .medium)) } action: { Addons.shared.press(a, b.function) }
        .accessibilityLabel(b.name)
        .contextMenu {
            Text(b.name)
            let key = "addon:\(a.id):\(b.function)"
            if !Settings.shared.t.quickList.contains(key) { Button("Add to the Pencil ring", systemImage: "plus.circle") { Settings.shared.t.quickItems = Settings.shared.t.quickList + [key] } }
        }
    }
    var menu: some View {
        Menu {
            if cols * rows == 1 {
                ForEach(a.buttons ?? [], id: \.function) { b in
                    Button { Addons.shared.press(a, b.function) } label: { Label { Text(b.name) } icon: { if let im = AddonIcon.uiImage(b.symbol) { Image(uiImage: im) } } }
                }
                Divider()
                Button("Show all its buttons", systemImage: "rectangle.expand.vertical") { resize?(min(10, (a.buttons ?? []).count + 1), 1) }
            } else {
                Button("Condense to one tile", systemImage: "square.on.square") { resize?(1, 1) }
            }
            Button("Hide this toolbar", systemImage: "pin.slash") { var x = a; x.toolbar = false; Addons.shared.save(x) }
        } label: {
            AddonIcon(symbol: a.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.primary).frame(width: BarGrid.cell - 2, height: BarGrid.cell - 2).contentShape(Rectangle())
        }
        .accessibilityLabel(a.name)
    }
    var body: some View {
        var views: [AnyView] = [AnyView(menu)]
        if cols * rows > 1 { for b in a.buttons ?? [] { views.append(AnyView(cell(b))) } }
        let cap = max(1, cols * rows)
        let shown: [AnyView] = views.count > cap ? Array(views.prefix(cap - 1)) + [AnyView(MoreCell(rest: Array(views.dropFirst(cap - 1)), arrow: arrow))] : views
        return CellGrid(cols: cols, cell: BarGrid.cell) { ForEach(shown.indices, id: \.self) { shown[$0] } }
            .frame(width: CGFloat(cols) * BarGrid.cell - 4, height: CGFloat(rows) * BarGrid.cell - 4)
            .glassRect(UIK.bar)
            .contentShape(RoundedRectangle(cornerRadius: UIK.bar))
    }
}


/// The magnifier's writing panel along the bottom: the page around the box, big. Write in it and the ink lands in
/// the box; scroll or pinch it to move or size the box. It's a second live view of the notebook (the same one
/// split view uses), so everything you can do on the page works here too.
struct MagPanel: View {
    @ObservedObject var ed: EditorController
    let height: CGFloat
    let insets: EdgeInsets
    @State private var drag: CGFloat = 0
    var body: some View {
        ZStack(alignment: .bottom) {
            // kept alive while tucked away, so it comes back instantly where it was
            VStack(spacing: 6) {
                // a header like the side window's: what it is, moving the box, and hide / close
                HStack(spacing: 6) {
                    Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 36, height: 5)
                        .frame(width: 50, height: 30).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 4)
                            .onChanged { g in drag = max(0, g.translation.height) }
                            .onEnded { g in withAnimation(.snappy) { if g.translation.height > 50 { ed.hideMag(true) }; drag = 0 } })
                        .accessibilityLabel("Drag down to hide")
                    Label("Magnifier", systemImage: "plus.magnifyingglass").font(.subheadline.weight(.semibold)).labelStyle(.titleAndIcon)
                    Spacer(minLength: 8)
                    Group {
                        Button { ed.magStep(-1) } label: { Image(systemName: "arrow.left") }.accessibilityLabel("Back along the line")
                        Button { ed.magStep(1) } label: { Image(systemName: "arrow.right") }.accessibilityLabel("On along the line")
                        Button { ed.magNewLine() } label: { Image(systemName: "return") }.accessibilityLabel("Next line")
                        Button { ed.magAuto.toggle() } label: { Image(systemName: ed.magAuto ? "arrow.right.circle.fill" : "arrow.right.circle") }
                            .accessibilityLabel(ed.magAuto ? "Follows your writing" : "Stays put")
                            .foregroundStyle(ed.magAuto ? Color.accentColor : Color.primary)
                    }
                    .font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 30)
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    Divider().frame(height: 22)
                    Button { withAnimation(.snappy) { ed.hideMag(true) } } label: { Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30) }
                        .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Hide magnifier")
                    Button { withAnimation(.snappy) { ed.toggleMag() } } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30) }
                        .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Close magnifier")
                }
                MirrorHost(ctrl: ed)
                    .background(DeskBackground())
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(8)
            .frame(height: height)
            .surface(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .offset(y: ed.magHidden ? height + insets.bottom + 20 : drag)
            .allowsHitTesting(!ed.magHidden)
            if ed.magHidden {
                Button { withAnimation(.snappy) { ed.hideMag(false) } } label: {
                    Label("Magnifier", systemImage: "chevron.up").font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
                }
                .appButton().transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(insets)
    }
}


/// Placing a whiteboard's export pages: add, size and turn them, then export them as one PDF.
struct FrameBar: View {
    @ObservedObject var ed: EditorController
    var sel: BoardFrame? { ed.nb.frames?.first { $0.id == ed.frameSel } }
    var body: some View {
        HStack(spacing: 10) {
            Button("Page", systemImage: "plus") { ed.addFrame() }.buttonStyle(.bordered)
            if var f = sel {
                Picker("Paper", selection: Binding(get: { f.size }, set: { f.size = $0; if $0 == "slide" { f.land = true }; ed.updateFrame(f) })) {
                    Text("Letter").tag("letter"); Text("A4").tag("a4"); Text("Slide").tag("slide")
                }
                .pickerStyle(.menu)
                Button { f.land.toggle(); ed.updateFrame(f) } label: { Image(systemName: f.land ? "rectangle" : "rectangle.portrait") }
                    .buttonStyle(.bordered).accessibilityLabel("Turn")
                Button(role: .destructive) { ed.deleteFrame(f.id) } label: { Image(systemName: "trash") }.buttonStyle(.bordered).accessibilityLabel("Remove page")
            }
            Spacer(minLength: 12)
            Text("\(ed.nb.frames?.count ?? 0) page\((ed.nb.frames?.count ?? 0) == 1 ? "" : "s")").font(.subheadline).foregroundStyle(.secondary)
            Button("Export PDF", systemImage: "square.and.arrow.up") { ed.exportFrames() }.buttonStyle(.borderedProminent)
            Button("Done") { ed.framing = false; ed.frameSel = nil; ed.canvas?.showFrames() }.buttonStyle(.bordered)
        }
        .padding(.horizontal, 16).frame(height: 60)
        .surface(in: Capsule())
        .padding(.horizontal, 16).padding(.bottom, 14)
    }
}
