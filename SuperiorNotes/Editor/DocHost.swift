import SwiftUI
import PhotosUI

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
    @State private var opened = Date()

    init(item: Item, showsRail: Bool = true, peek: Bool = false) {
        self.item = item
        self.showsRail = showsRail
        let e = EditorController(item: item); e.hasRail = showsRail; e.inPeek = peek
        if peek { e.viewOnly = !UserDefaults.standard.bool(forKey: "peek.write") }
        _ed = StateObject(wrappedValue: e)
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
            else { editor }
        }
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
                if let q = ed.quick {
                    Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { ed.quick = nil }
                    QuickMenu(ed: ed)
                        .modifier(QuickPlace(at: q, size: geo.size, origin: geo.frame(in: .global).origin))
                        .transition(.opacity)
                }
                // open comments: cards down the margin beside their markers, never on top of each other
                ForEach(marginCards(geo.size), id: \.id) { m in
                    CommentPop(ed: ed, id: m.id).id(m.id).fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.leading) { _ in -m.x }
                        .alignmentGuide(.top) { _ in -m.y }
                }
                if let r = ed.selRect, ed.sel != nil {
                    if let id = ed.cropping, let o = ed.selPicture, o.id == id {
                        CropOverlay(ed: ed, obj: o, rect: r.insetBy(dx: 8, dy: 8), size: geo.size).id(id)
                    } else {
                        SelBar(ed: ed).modifier(StickyPlace(key: selKey, rect: r, size: geo.size, tick: ed.viewTick))
                            .environment(\.colorScheme, .light)   // sits on the paper: dark icons on light glass
                            .modifier(StepAside(hidden: ed.moving)).transition(.opacity.combined(with: .scale(0.96)))
                    }
                }
                if let r = ed.shpRect, let sh = ed.shp {
                    ShapeBar(ed: ed).modifier(StickyPlace(key: sh.id, rect: r, size: geo.size, tick: ed.viewTick))
                            .environment(\.colorScheme, .light)   // sits on the paper: dark icons on light glass
                        .modifier(StepAside(hidden: ed.moving)).transition(.opacity.combined(with: .scale(0.96)))
                }
                if let r = ed.textRect, let d = ed.textDraft {
                    TextBar(ed: ed).modifier(StickyPlace(key: d.id, rect: r, size: geo.size, tick: ed.viewTick))
                            .environment(\.colorScheme, .light)   // sits on the paper: dark icons on light glass
                        .modifier(StepAside(hidden: ed.moving)).transition(.opacity.combined(with: .scale(0.96)))
                }
                if ed.eqOpen, ed.shp != nil {
                    Group {
                        if ed.shpStroke?.kind == "axes" { AxisPanel(ed: ed) }
                        else if ed.shpStroke?.kind == "plot" { CurvePanel(ed: ed) }
                    }
                    .modifier(SidePlace(rect: ed.shpRect ?? CGRect(x: geo.size.width / 2, y: geo.size.height / 2, width: 0, height: 0), size: geo.size,
                                        leftSide: set.t.hand != "left", railLeft: set.t.onSide("left"), railRight: set.t.onSide("right")))
                    .transition(.opacity.combined(with: .move(edge: set.t.hand != "left" ? .leading : .trailing)))
                }
            }
            .coordinateSpace(.named("doc"))
            // menus appear and disappear with a quick fade, not a pop
            .animation(.easeOut(duration: 0.16), value: menuKey)
        }
        .onAppear {
            // the side window doesn't take over undo/redo and the toolbar just by opening
            if !ed.inPeek || ui.editor == nil { ui.editor = ed }; ui.editors.add(ed)
            if let j = Jump.pending, j.0 == item.id { Jump.pending = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ed.canvas?.jump(page: j.1, y: j.2) } }
            // otherwise pick up on the page you left off on
            else { let p = LastPage.get(item.url); if p > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { if ed.curPage == 0 { ed.canvas?.jump(page: p, y: nil) } } } }
        }
        .onDisappear { ed.close(); if ui.editor === ed { ui.editor = nil }; Awake.shared.closed() }
        .onAppear { Awake.shared.opened(); opened = Date(); _ = Counters.since }
        .onDisappear { Counters.add("openSeconds", Date().timeIntervalSince(opened)) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in Counters.add("openSeconds", Date().timeIntervalSince(opened)); opened = Date() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in opened = Date() }
        .onChange(of: set.t.awakeMode) { Awake.shared.update() }
        .onChange(of: set.t.pageNums) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.railPos) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.railPos2) { ed.canvas?.layoutPages() }
        .onChange(of: ui.barFrames) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.aiWidth) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.aiSide) { ed.canvas?.layoutPages() }
        .onChange(of: ed.fly == "ai") { ed.canvas?.layoutPages() }
        .onDisappear { ui.rightPanel = 0 }
        .onChange(of: set.t.cols) { ed.canvas?.layoutPages() }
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
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in ed.flush() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in ed.backgrounded() }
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
                        Text("\(a.name) drawing").foregroundStyle(pal.ink)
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
                .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(pal.mut)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .glass(Capsule())
        }
        .buttonStyle(.plain)
    }

}

struct FlyPlace: ViewModifier {
    let size: CGSize
    let kind: String
    let anchor: CGRect
    @EnvironmentObject var set: Settings
    /// the toolbar this panel opened from: the writing toolbar for pen/brush settings, the other one for the rest
    var edge: String { self.set.t.dockPos(kind == "tool" || kind == "pre" ? "rail0" : "rail1").edge }
    /// Opens right beside the button that opened it, on the page side of its toolbar, kept on screen.
    func body(content: Content) -> some View {
        let w: CGFloat = kind == "tool" ? 262 : 300
        let a = anchor == .zero ? CGRect(x: 12, y: 80, width: 60, height: 44) : anchor
        func cl(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(v, max(lo, hi))) }
        return content.frame(width: w).frame(maxHeight: size.height - 24, alignment: .top).fixedSize(horizontal: false, vertical: true)
            .alignmentGuide(.leading) { d in
                switch edge {
                case "right": return -cl(a.minX - 12 - d.width, 12, size.width - d.width - 12)
                case "top", "bottom": return -cl(a.midX - d.width / 2, 12, size.width - d.width - 12)
                default: return -cl(a.maxX + 12, 12, size.width - d.width - 12)
                }
            }
            .alignmentGuide(.top) { d in
                switch edge {
                case "top": return -cl(a.maxY + 12, 12, size.height - d.height - 12)
                case "bottom": return -cl(a.minY - 12 - d.height, 12, size.height - d.height - 12)
                default: return -cl(a.minY - 8, 12, size.height - d.height - 12)
                }
            }
    }
}

struct SidePlace: ViewModifier {
    let rect: CGRect
    let size: CGSize
    let leftSide: Bool
    let railLeft: Bool, railRight: Bool
    func body(content: Content) -> some View {
        func cl(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(v, max(lo, hi))) }
        return content.fixedSize()
            .alignmentGuide(.leading) { d in leftSide ? -(railLeft ? 84 : 16) : -(size.width - d.width - (railRight ? 84 : 16)) }
            .alignmentGuide(.top) { d in -cl(72, 12, size.height - d.height - 12) }   // one fixed spot: never follows the graph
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

struct Rail: View {
    @ObservedObject var ed: EditorController
    var part = 0
    var cols = 1, rows = 8                            // its size on the screen grid
    var arrow: Edge = .leading                         // which way its panels open
    var vertical: Bool { rows >= cols }

    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var picking = false
    @State private var heldTool = false       // a hold just opened a tool's options: the release isn't a tap
    @State private var adding = false
    @State private var scanning = false
    @State private var shooting = false
    @State private var photo: PhotosPickerItem?

    var t: ToolState { self.set.t }
    var inkTool: Bool { ["pen", "hl", "pencil"].contains(t.tool) }

    var body: some View {
        // writing tools in one piece of glass, everything else in a second one: a real gap between them
        let items = t.railList
        let cut = items.firstIndex(of: "|")
        let head = cut.map { Array(items[..<$0]) } ?? items
        let tail = cut.map { Array(items[($0 + 1)...]) } ?? []
        cells(part == 0 ? head : tail, all: items)
        .photosPicker(isPresented: $picking, selection: $photo, matching: .images)
        // one menu for the whole editor: the writing toolbar presents it, whichever button asked
        .onChange(of: ed.askPicture) { _, a in if a && part == 0 { ed.askPicture = false; adding = true } }
        .confirmationDialog("Add a picture", isPresented: $adding) {
            if UIPasteboard.general.hasImages {
                Button("Paste picture") { if let img = UIPasteboard.general.image { ed.addImage(img.normalizedUp()) } }
            }
            // open the next screen once this menu has finished closing: presenting while it closes
            // is silently dropped by iOS sometimes (the "tapped Photo library and nothing happened" bug)
            Button("Photo library") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { picking = true } }
            Button("Take photo") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { shooting = true } }
            Button("Scan document") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { scanning = true } }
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

    /// Its buttons (and the brush presets after the tools) laid into its grid cells; what doesn't fit goes behind "+N".
    func cells(_ list: [String], all items: [String]) -> some View {
        var views: [AnyView] = []
        let lastTool = list.lastIndex { RailItem.tools.contains($0) }
        for (n, k) in list.enumerated() where k != "|" {
            views.append(AnyView(item(k, items)))
            if n == lastTool { views += presetViews }
        }
        let cap = max(1, cols * rows)
        let shown: [AnyView] = views.count > cap ? Array(views.prefix(cap - 1)) + [AnyView(MoreCell(rest: Array(views.dropFirst(cap - 1)), arrow: arrow))] : views
        return CellGrid(cols: cols, cell: BarGrid.cell) { ForEach(shown.indices, id: \.self) { shown[$0] } }
            .frame(width: CGFloat(cols) * BarGrid.cell - 4, height: CGFloat(rows) * BarGrid.cell - 4)
            .glassRect(18)
            .contentShape(RoundedRectangle(cornerRadius: 18))
            .accessibilityHint("Hold to move or resize")
    }
    var presetViews: [AnyView] {
        var v: [AnyView] = []
        // the presets of the tool in use — or, with the eraser/select/text, of the last ink tool (tapping one switches back)
        let kind = inkTool ? t.tool : (["pen", "pencil", "hl"].contains(ed.prevTool) ? ed.prevTool : "pen")
        func use(_ k: String) { if t.tool != k { ed.prevTool = t.tool; set.t.tool = k } }
        let live = inkTool
        switch kind {
        case "pencil":
            if live, !t.presets.pencil.contains(where: { pencilMatch($0) }) { v.append(AnyView(current { set.t.presets.pencil.append(t.pencil); trim() })) }
            for (i, p) in t.presets.pencil.enumerated() {
                v.append(AnyView(PencilPreset(p: p, on: live && pencilMatch(p)) { set.t.pencil = p; use("pencil") }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.pencil.count { set.t.presets.pencil[i] = t.pencil } }, delete: { if i < set.t.presets.pencil.count { set.t.presets.pencil.remove(at: i) } }) }))
            }
        case "hl":
            if live, !t.presets.hl.contains(where: { hlMatch($0) }) { v.append(AnyView(current { set.t.presets.hl.append(t.hl); trim() })) }
            for (i, p) in t.presets.hl.enumerated() {
                v.append(AnyView(InkPreset(color: p.color, w: p.w, hl: true, dash: "solid", flat: p.cap == "flat", cm: p.cm == true, on: live && hlMatch(p), badge: HLRole.badge(p, ed)) { set.t.hl = p; use("hl") }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.hl.count { set.t.presets.hl[i] = t.hl } }, delete: { if i < set.t.presets.hl.count { set.t.presets.hl.remove(at: i) } }) }))
            }
        default:
            if live, !t.presets.pen.contains(where: { penMatch($0) }) { v.append(AnyView(current { set.t.presets.pen.append(t.pen); trim() })) }
            for (i, p) in t.presets.pen.enumerated() {
                v.append(AnyView(InkPreset(color: p.color, w: p.w, hl: false, dash: p.dash, flat: false, cm: false, on: live && penMatch(p)) { set.t.pen = p; use("pen") }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.pen.count { set.t.presets.pen[i] = t.pen } }, delete: { if i < set.t.presets.pen.count { set.t.presets.pen.remove(at: i) } }) }))
            }
        }
        return v
    }

    @ViewBuilder func item(_ k: String, _ items: [String]) -> some View {
        switch k {
        case "pen", "pencil", "hl", "eraser", "lasso", "text", "image":
            RailButton(on: t.tool == k) { Ic(name: k, size: 21) } action: { toolTap(k) }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in if k == "eraser" { heldTool = true; if t.tool != "eraser" { ed.prevTool = t.tool }; set.t.tool = "eraser"; ed.fly = "tool" } }, including: k == "eraser" ? .all : .none)
                .accessibilityLabel(RailItem.label(k))
                .modifier(FlyPopover(ed: ed, kinds: ["tool"], active: t.tool == k && k != "image", edge: arrowEdge))
        case "|": sep
        case "undo":
            RailButton(on: false) { Ic(name: "undo", size: 21) } action: { ed.undo() }
                .disabled(!ed.canUndo).opacity(ed.canUndo ? 1 : 0.3)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in ed.fly = "hist" })
                .accessibilityLabel("Undo")
                .modifier(FlyPopover(ed: ed, kinds: ["hist"], active: !items.contains("history"), edge: arrowEdge))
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
                .modifier(FlyPopover(ed: ed, kinds: ["hist"], active: true, edge: arrowEdge))
        case "index":
            RailButton(on: ed.fly == "index") { Ic(name: "index", size: 21) } action: { withAnimation(Motion.panel) { ed.fly = ed.fly == "index" ? nil : "index" } }
                .accessibilityLabel("Index")
                .modifier(FlyPopover(ed: ed, kinds: ["index"], active: true, edge: arrowEdge))
        case "clip":
            RailButton(on: ed.fly == "clip") { Ic(name: "clip", size: 21) } action: { ed.fly = ed.fly == "clip" ? nil : "clip" }
                .accessibilityLabel("Clipboard")
                .modifier(FlyPopover(ed: ed, kinds: ["clip"], active: true, edge: arrowEdge))
        case "addons":
            RailButton(on: ed.fly == "addons") { Image(systemName: "puzzlepiece.extension").font(.system(size: 18)) } action: { ed.fly = ed.fly == "addons" ? nil : "addons" }
                .accessibilityLabel("Add-ons")
                .modifier(FlyPopover(ed: ed, kinds: ["addons"], active: true, edge: arrowEdge))
        case "timer":
            RailButton(on: false) { Image(systemName: "timer").font(.system(size: 18)) } action: {
                if ed.study.shown { ed.study.shown = false } else { ed.study.shown = true; if !ed.study.running { ed.study.toggle() } }
            }.accessibilityLabel("Timer")
        case "addpage":
            RailButton(on: false) { Image(systemName: "doc.badge.plus").font(.system(size: 18)) } action: { ed.addPage(after: ed.curPage) }.accessibilityLabel("Add page")
        case "peek":
            RailButton(on: ui.peek) { Image(systemName: "sidebar.right").font(.system(size: 18)) } action: { withAnimation(Motion.panel) { ui.peek.toggle() } }.accessibilityLabel("Quick view")
        case "export":
            RailButton(on: false) { Image(systemName: "square.and.arrow.up").font(.system(size: 18)) } action: { ed.flush(); ui.modal = .export(ed.itemID, page: nil) }.accessibilityLabel("Export")
        case "more":
            let others = Set(["index", "clip", "addons"]).subtracting(items)
            moreMenu.accessibilityLabel("More")
                .modifier(FlyPopover(ed: ed, kinds: others, active: !others.isEmpty, edge: arrowEdge))
        default: EmptyView()
        }
    }

    /// Hold and drag to move the toolbar to another edge.
    /// Hold the toolbar's glass (anywhere between buttons, or a beat longer on a button) and drag it to another edge.
    var arrowEdge: Edge { arrow }

    func toolTap(_ k: String) {
        if k == "image" { ed.askPicture = true; return }
        // holding the eraser opened its options; letting go must not also count as a tap (that switched
        // straight back to the pen and closed the options, so the eraser couldn't be changed)
        if heldTool { heldTool = false; return }
        // the eraser can be a toggle: tap again to go back to what you were writing with (hold for its options)
        if k == "eraser" && t.tool == "eraser" && t.eraserTap == "back" { set.t.tool = ["pen", "pencil", "hl"].contains(ed.prevTool) ? ed.prevTool : "pen"; ed.fly = nil; return }
        if t.tool == k { ed.fly = ed.fly == "tool" ? nil : "tool"; return }
        ed.prevTool = t.tool
        set.t.tool = k
        if k != "lasso" { ed.clearSel() }
        ed.fly = nil
    }

    var sep: some View {
        Rectangle().fill(pal.line).frame(width: vertical ? 28 : 1, height: vertical ? 1 : 28).padding(vertical ? .vertical : .horizontal, 5)
    }

    var collapseToggle: some View {
        let shut = t.railColl["pre"] == true
        return Button { set.t.railColl["pre"] = !shut } label: {
            let l = Rectangle().fill(pal.line).frame(width: vertical ? 12 : 1, height: vertical ? 1 : 12)
            let ch = Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(vertical ? (shut ? -90 : 0) : (shut ? 0 : -90)))
            Group {
                if vertical { HStack(spacing: 4) { l; ch; l } } else { VStack(spacing: 4) { l; ch; l } }
            }
            .foregroundStyle(pal.mut)
            .frame(width: vertical ? 46 : 18, height: vertical ? 18 : 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Presets: tap to use, hold for Update / Delete. When the brush doesn't match a preset, it shows on top
    /// as the current (unsaved) brush with a +, tap to save it.
    @ViewBuilder var presets: some View {
        switch t.tool {
        case "pencil":
            if !t.presets.pencil.contains(where: { pencilMatch($0) }) { current { set.t.presets.pencil.append(t.pencil); trim() } }
            ForEach(Array(t.presets.pencil.enumerated()), id: \.offset) { i, p in
                PencilPreset(p: p, on: pencilMatch(p)) { set.t.pencil = p }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.pencil.count { set.t.presets.pencil[i] = t.pencil } }, delete: { if i < set.t.presets.pencil.count { set.t.presets.pencil.remove(at: i) } }) }
            }
        case "hl":
            if !t.presets.hl.contains(where: { hlMatch($0) }) { current { set.t.presets.hl.append(t.hl); trim() } }
            ForEach(Array(t.presets.hl.enumerated()), id: \.offset) { i, p in
                InkPreset(color: p.color, w: p.w, hl: true, dash: "solid", flat: p.cap == "flat", cm: p.cm == true, on: hlMatch(p), badge: HLRole.badge(p, ed)) { set.t.hl = p }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.hl.count { set.t.presets.hl[i] = t.hl } }, delete: { if i < set.t.presets.hl.count { set.t.presets.hl.remove(at: i) } }) }
            }
        default:
            if !t.presets.pen.contains(where: { penMatch($0) }) { current { set.t.presets.pen.append(t.pen); trim() } }
            ForEach(Array(t.presets.pen.enumerated()), id: \.offset) { i, p in
                InkPreset(color: p.color, w: p.w, hl: false, dash: p.dash, flat: false, cm: false, on: penMatch(p)) { set.t.pen = p }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.pen.count { set.t.presets.pen[i] = t.pen } }, delete: { if i < set.t.presets.pen.count { set.t.presets.pen.remove(at: i) } }) }
            }
        }
    }
    func pencilMatch(_ p: PencilCfg) -> Bool { p.grade == t.pencil.grade && abs(p.w - t.pencil.w) < 0.05 && p.tip == t.pencil.tip }
    func hlMatch(_ p: HLCfg) -> Bool { p.color.lowercased() == t.hl.color.lowercased() && abs(p.w - t.hl.w) < 0.05 && p.cap == t.hl.cap && (p.cm == true) == (t.hl.cm == true) && p.sym == t.hl.sym }
    func penMatch(_ p: PenCfg) -> Bool { p.color.lowercased() == t.pen.color.lowercased() && abs(p.w - t.pen.w) < 0.05 && p.dash == t.pen.dash && p.sens == t.pen.sens && p.smooth == t.pen.smooth && p.op == t.pen.op && p.taper == t.pen.taper }
    func trim() {
        if set.t.presets.pen.count > 10 { set.t.presets.pen.removeFirst() }
        if set.t.presets.hl.count > 10 { set.t.presets.hl.removeFirst() }
        if set.t.presets.pencil.count > 10 { set.t.presets.pencil.removeFirst() }
    }
    @ViewBuilder func presetMenu(update: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        Button("Update to current brush", systemImage: "arrow.triangle.2.circlepath") { update() }
        Button("Delete", systemImage: "trash", role: .destructive) { delete() }
    }
    /// The brush in use when it isn't saved: its swatch with a small +.
    func current(_ save: @escaping () -> Void) -> some View {
        RailButton(on: true) {
            optionsGlyph.overlay(alignment: .bottomTrailing) {
                Image(systemName: "plus.circle.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white, pal.acc).offset(x: 7, y: 7)
            }
        } action: { save() }
        .accessibilityLabel("Save brush as preset")
    }

    @ViewBuilder var optionsGlyph: some View {
        if t.tool == "lasso" || t.tool == "eraser" || t.tool == "text" { Ic(name: "sliders", size: 21) }
        else {
            let hl = t.tool == "hl"
            let w = t.tool == "hl" ? t.hl.w : t.tool == "pencil" ? t.pencil.w : t.pen.w
            let col = t.tool == "hl" ? t.hl.color : t.tool == "pencil" ? (Graphite.grades[t.pencil.grade]?.c ?? "#55575c") : t.pen.color
            let d = CGFloat(Geo.clamp((w * (hl ? 0.55 : 1.6)).rounded(), 8, 26))
            RoundedRectangle(cornerRadius: hl && t.hl.cap == "flat" ? 2 : d / 2).fill(Color(hex: col)).frame(width: d, height: d)
                .overlay(RoundedRectangle(cornerRadius: hl && t.hl.cap == "flat" ? 2 : d / 2).stroke(Color.white.opacity(0.5), lineWidth: 1.5).padding(-0.75))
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
            Button("Timer", systemImage: "timer") { ed.study.shown = true; if !ed.study.running { ed.study.toggle() } }
            Button("Customize Toolbar…", systemImage: "slider.horizontal.3") { ui.modal = .toolbar }
            Button(t.cols == 2 ? "One page at a time" : "Two pages side by side", systemImage: t.cols == 2 ? "rectangle.portrait" : "rectangle.split.2x1") { ed.setCols() }
            Divider()
            Menu("Page \(i + 1)…", systemImage: Icon.sf("paper")) {
                Button("Add page after \(i + 1)", systemImage: "plus") { ed.addPage(after: i) }
                Button("Duplicate page \(i + 1)", systemImage: Icon.sf("dup")) { ed.dupPage(i) }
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
            Ic(name: "more", size: 21).foregroundStyle(pal.ink).frame(width: 46, height: 42).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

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
            label.foregroundStyle(on ? pal.acc : pal.ink)
                .frame(width: 46, height: 42)
                .background(on ? pal.accS : .clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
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
            Text("Also").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut)
            Picker("Also", selection: Binding(get: { role }, set: { setRole($0) })) {
                Text("Nothing").tag("none"); Text("Comment").tag("comment"); Text("Index").tag("index")
            }
            .pickerStyle(.segmented)
            if role == "index", let i = set.t.smart.firstIndex(where: { $0.color.lowercased() == t.hl.color.lowercased() }) {
                TextField("Name in index", text: Binding(get: { set.t.smart[i].label }, set: { set.t.smart[i].label = $0 }))
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(.fill.tertiary, in: Capsule())
            }
            if role != "none" {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 6) {
                    ForEach(HLRole.symbols, id: \.self) { sy in
                        let on = (HLRole.badge(t.hl, ed) ?? "") == sy
                        Button { setSym(sy) } label: {
                            Image(systemName: sy).font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 36)
                                .foregroundStyle(on ? Color.white : pal.ink)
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
                    .overlay(RoundedRectangle(cornerRadius: (flat ? 8 : 14) + 4, style: .continuous).stroke(on ? pal.acc : .clear, lineWidth: 2).padding(-4))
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PencilPreset: View {
    let p: PencilCfg
    let on: Bool
    let action: () -> Void
    @Environment(\.pal) var pal
    var body: some View {
        let G = Graphite.grades[p.grade] ?? Graphite.grades["HB"]!
        Button(action: action) {
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    Circle().fill(Color(hex: "#fffdf6")).frame(width: 28, height: 28)
                        .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 1))
                        .overlay(Circle().stroke(on ? pal.acc : .clear, lineWidth: 2).padding(-4))
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: G.c)).opacity(Double(G.a)).frame(width: 16, height: CGFloat(Geo.clamp(p.w * 1.3, 1.5, 7)))
                }
                .frame(width: 44, height: 38)
                Text(p.grade).font(.system(size: 9, weight: .heavy)).foregroundStyle(pal.mut).offset(x: -2, y: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - options panel ("fly")

struct FlyPanel: View {
    @ObservedObject var ed: EditorController
    let kind: String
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
        Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.bottom, 10).padding(.top, first ? 0 : 14)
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
                    let hex = UIColor(c).hexString, hl = set.t.tool == "hl"
                    var list = hl ? set.t.chl : set.t.cpen
                    if let last = CustomColor.last, last.hl == hl, Date().timeIntervalSince(last.t) < 2, let k = list.firstIndex(of: last.hex) { list[k] = hex }
                    else if !list.contains(hex) { list.append(hex) }
                    if list.count > 24 { list.removeFirst(list.count - 24) }
                    CustomColor.last = (hex, hl, Date())
                    if hl { set.t.chl = list; set.t.hl.color = hex } else { set.t.cpen = list; set.t.pen.color = hex }
                }), supportsOpacity: false).labelsHidden().frame(maxWidth: .infinity).frame(height: 30)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 10)
    }

    @ViewBuilder var toolFly: some View {
        let t = set.t
        switch t.tool {
        case "pencil":
            h4("Graphite", first: true)
            HStack(spacing: 2) {
                ForEach(Graphite.order, id: \.self) { g in
                    Button { set.t.pencil.grade = g } label: {
                        Text(g).font(.system(size: 13, weight: .bold)).frame(maxWidth: .infinity).frame(height: 34)
                            .background(t.pencil.grade == g ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.clear), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            .padding(3).glassEffect(Glass.sn(interactive: true), in: Capsule()).padding(.bottom, 12)
            slider("Size", $set.t.pencil.w, 0.6...6, 0.1, curve: 2, sample: .pencil(t.pencil.grade, tip: t.pencil.tip))
            Seg(options: [("sharp", "Sharp tip"), ("blunt", "Blunt tip")], value: $set.t.pencil.tip).padding(.bottom, 12)
            presetsEditor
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
                        .padding(3).glassEffect(Glass.sn(interactive: true), in: Capsule())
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
                        Toggle("Tapered ends", isOn: Binding(get: { set.t.pen.taper == true }, set: { set.t.pen.taper = $0 ? true : nil })).padding(.bottom, 12)
                    }
                    presetsEditor
                }
                .frame(width: 252)
            }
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
        case "lasso":
            h4("Select", first: true)
            Seg(options: [("stroke", "Stroke"), ("precision", "Precision")], value: $set.t.sel).padding(.bottom, 12)
            h4("When resizing")
            Seg(options: [("keep", "Keep line width"), ("scale", "Scale line width")], value: $set.t.wmode).padding(.bottom, 12)
        default: EmptyView()
        }
    }

    @ViewBuilder var presetsEditor: some View {
        let t = set.t
        h4("Presets")
        FlowRow {
            switch t.tool {
            case "pencil":
                ForEach(Array(t.presets.pencil.enumerated()), id: \.offset) { i, p in
                    HStack(spacing: -6) {
                        PencilPreset(p: p, on: p == t.pencil) { set.t.pencil = p }
                        removeX { if i < set.t.presets.pencil.count { set.t.presets.pencil.remove(at: i) } }
                    }
                }
            case "hl":
                ForEach(Array(t.presets.hl.enumerated()), id: \.offset) { i, p in
                    HStack(spacing: -6) {
                        InkPreset(color: p.color, w: p.w, hl: true, dash: "solid", flat: p.cap == "flat", cm: p.cm == true, on: p == t.hl, badge: HLRole.badge(p, ed)) { set.t.hl = p }
                        removeX { if i < set.t.presets.hl.count { set.t.presets.hl.remove(at: i) } }
                    }
                }
            default:
                ForEach(Array(t.presets.pen.enumerated()), id: \.offset) { i, p in
                    HStack(spacing: -6) {
                        InkPreset(color: p.color, w: p.w, hl: false, dash: p.dash, flat: false, cm: false, on: p == t.pen) { set.t.pen = p }
                        removeX { if i < set.t.presets.pen.count { set.t.presets.pen.remove(at: i) } }
                    }
                }
            }
        }
        .padding(.bottom, 10)
        let exists = t.tool == "pencil" ? t.presets.pencil.contains(t.pencil) : t.tool == "hl" ? t.presets.hl.contains(t.hl) : t.presets.pen.contains(t.pen)
        Button {
            switch t.tool {
            case "pencil": set.t.presets.pencil.append(t.pencil); if set.t.presets.pencil.count > 8 { set.t.presets.pencil.removeFirst() }
            case "hl": set.t.presets.hl.append(t.hl); if set.t.presets.hl.count > 8 { set.t.presets.hl.removeFirst() }
            default: set.t.presets.pen.append(t.pen); if set.t.presets.pen.count > 8 { set.t.presets.pen.removeFirst() }
            }
            UIState.shared.say("Preset saved")
        } label: { Label("Save as preset", systemImage: "plus").frame(maxWidth: .infinity) }
        .buttonStyle(.glass).controlSize(.regular)
        .disabled(exists).opacity(exists ? 0.45 : 1)
    }

    func removeX(_ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(pal.mut).frame(width: 28, height: 28) }.buttonStyle(.plain)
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
                    if hasText && !hasInk {
                        icon("doc.on.doc", "Copy text") { ed.copySelText() }
                        icon("highlighter", "Highlight") { ed.highlightSelText() }
                    }
                    if hasInk {
                        icon("doc.on.doc", "Copy") { ed.copy() }
                        icon("scissors", "Cut") { ed.cut() }
                        icon("plus.square.on.square", "Duplicate") { ed.dup() }
                        if ed.selPicture != nil { icon("crop", "Crop") { ed.cropping = ed.selPicture?.id } }
                        icon("paintpalette", "Style") { styling.toggle() }
                            .popover(isPresented: $styling, arrowEdge: .bottom) {
                                SelStyle(ed: ed).frame(width: 290).presentationCompactAdaptation(.popover)
                                    .environmentObject(set).environment(\.pal, pal)
                            }
                    }
                    if ed.sel?.area != true { more }
                }
                .padding(.horizontal, 4)
                .glassEffect(Glass.sn(), in: Capsule())

                if ed.sel?.area != true {
                Button(role: .destructive) { ed.delSel() } label: {
                    Image(systemName: "trash").font(.system(size: 16, weight: .semibold)).foregroundStyle(.red).frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(Glass.sn(interactive: true), in: Circle())
                .accessibilityLabel("Delete")
                }
            }
        }
    }

    var more: some View {
        Menu {
            if hasText {
                Button("Copy text", systemImage: "doc.on.doc") { ed.copySelText() }
                Button("Highlight text", systemImage: "highlighter") { ed.highlightSelText() }
            }
            if hasInk && ed.sel?.strokes.isEmpty == false && set.t.localOcr {
                Button("Copy as text", systemImage: "character.cursor.ibeam") { ed.copySelAsText() }
                Button("Convert to text", systemImage: "textformat") { ed.convertSelToText() }
                Divider()
            }
            if hasInk {
                Button("Save as snippet", systemImage: "square.and.arrow.down") { if let c = ed.copy(quiet: true) { ui.pendingClip = c; ui.modal = .snippet(existing: nil) } }
                Button("Comment", systemImage: "text.bubble") { if let s = ed.sel { let box = s.box, p = s.page; ed.clearSel(); ed.cmNew(p, box, "#c9a3ff", sid: nil) } }
                Button("Add to index", systemImage: "list.bullet.indent") { ed.addSelToIndex() }
                if !set.t.aiOff { Button("Ask AI", systemImage: "sparkle") { ed.askAboutSelection() } }
                Divider()
                Button("Share image", systemImage: "square.and.arrow.up") { if let s = ed.sel, let im = ed.selImage(ink: true, page: s.page) { ui.share = ShareItems(items: [im]) } }
                Button("Copy as image", systemImage: "photo.on.rectangle") { if let s = ed.sel { UIPasteboard.general.image = ed.selImage(ink: true, page: s.page); ui.say("Image copied") } }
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
                Image(systemName: "magnifyingglass").foregroundStyle(pal.mut)
                TextField("Find in notebook", text: $q).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(pal.mut) }.buttonStyle(.plain) }
            }
            .font(.system(size: 15))
            .padding(.horizontal, 12).frame(height: 38)
            .background(pal.field, in: Capsule())
            .padding(.bottom, 12)
            if !q.isEmpty {
                let f = found
                if f.isEmpty { Text("Not found").font(.system(size: 13)).foregroundStyle(pal.mut).padding(.bottom, 10) }
                ForEach(f.prefix(60)) { h in
                    Button {
                        if let b = h.box { ed.canvas?.show(page: h.page, box: b) } else { ed.canvas?.jump(page: h.page, y: h.y) }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(h.text).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                            Text("Page \(h.page + 1)" + (more(h.page) > 0 ? " · \(more(h.page) + 1) matches" : "")).font(.system(size: 12)).foregroundStyle(pal.mut)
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
            Text("Index").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.bottom, 10)
            if kinds.count > 2 {
                FlowRow {
                    ForEach(kinds, id: \.self) { k in
                        Button { filter = k } label: {
                            Text(k == "all" ? "All" : k == "bookmark" ? "Bookmarks" : k == "manual" ? "Added" : k).font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 11).frame(height: 30).foregroundStyle(filter == k ? .white : pal.ink)
                                .background(filter == k ? pal.acc : pal.field, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 10)
            }
            if list.isEmpty { Text("None yet").font(.system(size: 13)).foregroundStyle(pal.mut).padding(.bottom, 10) }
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
                            Text("Page \(e.page + 1)").font(.system(size: 12)).foregroundStyle(pal.mut)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { ed.nb.index.removeAll { $0.id == e.id }; ed.changed() } label: { Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(pal.mut).frame(width: 28, height: 28) }.buttonStyle(.plain)
                }
            }
            if !ed.nb.comments.isEmpty {
                Text("Comments").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.top, 14).padding(.bottom, 6)
                ForEach(ed.nb.comments.sorted { ($0.page, $0.y) < ($1.page, $1.y) }) { c in
                    Button { ed.fly = nil; ed.canvas?.jump(page: c.page, y: c.y - 80); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { ed.cmOpen = c.id } } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(Color(hex: c.color)).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.text.isEmpty ? (c.ink.isEmpty ? "Empty comment" : "Handwritten comment") : c.text).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                                Text("Page \(c.page + 1)").font(.system(size: 12)).foregroundStyle(pal.mut)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if let o = ai?.outline, !o.isEmpty {
                Text("Contents").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.top, 14).padding(.bottom, 6)
                ForEach(o, id: \.self) { h in
                    Button { if let b = h.box { ed.canvas?.show(page: h.page, box: b) } else { ed.canvas?.jump(page: h.page, y: max(0, h.y - 60)) } } label: {
                        HStack(spacing: 8) {
                            Text(h.title).font(.system(size: h.level == 1 ? 15 : 14, weight: h.level == 1 ? .semibold : .regular))
                                .foregroundStyle(h.level == 3 ? pal.mut : pal.ink).lineLimit(1)
                            Spacer(minLength: 6)
                            Text("\(h.page + 1)").font(.system(size: 12)).monospacedDigit().foregroundStyle(pal.mut)
                        }
                        .padding(.leading, CGFloat(h.level - 1) * 16).padding(.vertical, 5).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Text("Pages").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.top, 14).padding(.bottom, 10)
            if let a = ai, !a.summary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !a.title.isEmpty { Text(a.title).font(.system(size: 14, weight: .semibold)) }
                    Text(a.summary).font(.system(size: 13)).foregroundStyle(pal.mut)
                    if !a.tags.isEmpty { Text(a.tags.map { "#" + $0 }.joined(separator: "  ")).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accentColor) }
                }
                .padding(.bottom, 10)
            }
            if (0..<ed.nb.pages.count).contains(where: { title($0) != nil }) {
                ForEach(0..<ed.nb.pages.count, id: \.self) { j in
                    Button { ed.canvas?.jump(page: j, y: nil) } label: {
                        HStack(spacing: 10) {
                            Text("\(j + 1)").font(.system(size: 13, weight: .semibold)).monospacedDigit().frame(width: 28, height: 28)
                                .foregroundStyle(j == ed.curPage ? .white : pal.ink)
                                .background(j == ed.curPage ? pal.acc : pal.field, in: RoundedRectangle(cornerRadius: 8))
                            let lb = label(j)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(lb.0).font(.system(size: 14)).lineLimit(1).foregroundStyle(lb.1 ? pal.ink : pal.mut)
                                if Settings.shared.t.aiDescribe, let d = ai?.pages[ed.nb.pages[j].id]?.summary, !d.isEmpty {
                                    Text(d).font(.system(size: 12)).foregroundStyle(pal.mut).lineLimit(2)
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
                            .foregroundStyle(j == ed.curPage ? .white : pal.ink)
                            .background(j == ed.curPage ? pal.acc : pal.field, in: RoundedRectangle(cornerRadius: 10))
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
    var none: some View { Text("None yet").font(.system(size: 13)).foregroundStyle(pal.mut).padding(.bottom, 4) }
    func h(_ s: String) -> some View { Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.bottom, 10) }
    func grid<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6, content: c)
    }
    func chip(_ l: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(on ? .white : pal.ink).background(on ? pal.acc : pal.field, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
    func tile(_ im: UIImage?, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 4) {
                Group { if let im { Image(uiImage: im).resizable().scaledToFit() } else { Color.white } }
                    .frame(height: 54).frame(maxWidth: .infinity).background(Color.white, in: RoundedRectangle(cornerRadius: 7))
                Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .padding(6).background(pal.field, in: RoundedRectangle(cornerRadius: 12)).contentShape(RoundedRectangle(cornerRadius: 12))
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
            Text("History").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.bottom, 8)
            if ed.undoS.isEmpty && ed.redoS.isEmpty { Text("None yet").font(.system(size: 13)).foregroundStyle(pal.mut) }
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
                Text(n > 1 ? "\(label) ×\(n)" : label).font(.system(size: 14, weight: .semibold)).foregroundStyle(pal.ink)
                Text(t.formatted(date: .omitted, time: .shortened)).font(.system(size: 12)).foregroundStyle(pal.mut)
            }
            Spacer(minLength: 0)
            if n > 1, let toggle {
                Button(action: toggle) {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(pal.mut).frame(width: 32, height: 32).contentShape(Rectangle())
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
            if let n = item.note { Text(n).foregroundStyle(pal.mut).multilineTextAlignment(.center).frame(maxWidth: 480) }
            if let s = item.link, let u = URL(string: s) {
                Link(destination: u) { Label(u.host() ?? s, systemImage: "safari").font(.system(size: 16, weight: .semibold)) }.buttonStyle(.glassProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum CustomColor { static var last: (hex: String, hl: Bool, t: Date)? }

/// A tool-size slider: the thumb and number move smoothly; the setting is written once on release.
/// A sample of the brush at the size being set: a short wave for inks, a circle for the eraser.
struct BrushSample: View {
    enum Kind: Equatable { case pen(String, dash: String, op: Double, sens: Double = 1, taper: Bool = false), hl(String, flat: Bool), pencil(String = "HB", tip: String = "sharp"), eraser }
    let kind: Kind
    let width: Double
    @Environment(\.displayScale) var scale
    var ink: String {
        switch kind { case .pen(let c, _, _, _, _), .hl(let c, _): return c; case .pencil(let g, _): return Graphite.grades[g]?.c ?? "#55575c"; case .eraser: return "#8e8e93" }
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
                Text(step < 1 ? String(format: "%.1f", v) : "\(Int(v.isFinite ? v : 0))").font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(pal.mut)
            }
            SafeSlider(value: value, lo: lo, hi: hi, step: step, curve: curve, live: { live = $0 }, done: { value = $0; live = nil }).tint(pal.acc)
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
                .frame(width: ed.fly == "tool" ? (["pen", "hl"].contains(set.t.tool) ? 548 : 290) : 330)
                .frame(maxHeight: 660)
                .presentationCompactAdaptation(.popover)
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
            if on.isEmpty { Text("No add-ons turned on.").font(.system(size: 13)).foregroundStyle(pal.mut) }
            Button { showStore = true } label: { Label("Get more add-ons", systemImage: "puzzlepiece.extension") }.font(.system(size: 13, weight: .semibold))
                .sheet(isPresented: $showStore) { AddonStore().presentationSizing(.page) }
            ForEach(on) { a in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        AddonIcon(symbol: a.symbol).foregroundStyle(Color.accentColor)
                        Text(a.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut)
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
                                    .foregroundStyle(pal.ink).frame(maxWidth: .infinity).frame(height: 56)
                                    .background(pal.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                        Text("Hold a button to add it to the Pencil ring.").font(.system(size: 11)).foregroundStyle(pal.mut)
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
            Button { ed.quick = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(pal.mut).frame(width: 34, height: 34) }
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
        if k.hasPrefix("addon:") { let b = k.split(separator: ":"); return b.count == 3 && Addons.shared.list.contains { $0.id == String(b[1]) && $0.on } }
        return true
    }
    func on(_ k: String) -> Bool {
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)), n < set.t.presets.pen.count { let p = set.t.presets.pen[n]; return set.t.tool == "pen" && p.color == set.t.pen.color && abs(p.w - set.t.pen.w) < 0.05 }
        return ["pen", "pencil", "hl", "eraser", "lasso", "text"].contains(k) && set.t.tool == k
    }
    @ViewBuilder func face(_ k: String) -> some View {
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)), n < set.t.presets.pen.count {
            let p = set.t.presets.pen[n]
            Circle().fill(Color(hex: p.color)).frame(width: max(10, min(24, p.w * 5)), height: max(10, min(24, p.w * 5)))
        } else if k.hasPrefix("hp"), let n = Int(k.dropFirst(2)), n < set.t.presets.hl.count {
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: set.t.presets.hl[n].color).opacity(0.6)).frame(width: 22, height: 11)
        } else if k.hasPrefix("addon:") {
            let b = k.split(separator: ":").map(String.init)
            let a = Addons.shared.list.first { $0.id == b[1] }
            AddonIcon(symbol: (a?.buttons ?? []).first { $0.function == b[2] }?.symbol ?? a?.symbol ?? "puzzlepiece").font(.system(size: 17, weight: .medium)).foregroundStyle(pal.ink)
        } else if ["ai", "image", "addpage"].contains(k) {
            Image(systemName: k == "ai" ? "bubble.left.and.text.bubble.right" : k == "image" ? "photo" : "doc.badge.plus").font(.system(size: 17, weight: .medium)).foregroundStyle(pal.ink)
        } else {
            Ic(name: k, size: 20).foregroundStyle(pal.ink)
        }
    }
    func run(_ k: String) {
        ed.quick = nil
        func tool(_ x: String) { if set.t.tool != x { ed.prevTool = set.t.tool; set.t.tool = x } }
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)), n < set.t.presets.pen.count { set.t.pen = set.t.presets.pen[n]; tool("pen"); return }
        if k.hasPrefix("hp"), let n = Int(k.dropFirst(2)), n < set.t.presets.hl.count { set.t.hl = set.t.presets.hl[n]; tool("hl"); return }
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
        return Button { Addons.shared.press(a, b.function) } label: {
            AddonIcon(symbol: b.symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(on ? pal.acc : pal.ink)
                .frame(width: 44, height: 44).background(on ? pal.accS : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(b.name)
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
            AddonIcon(symbol: a.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(pal.ink).frame(width: 44, height: 44).contentShape(Rectangle())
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
            .glassRect(18)
            .contentShape(RoundedRectangle(cornerRadius: 18))
    }
}


/// The AI panel docked on its side; drag its inner edge to make it wider or narrower.
struct AIPanelHost: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @State private var dw: CGFloat = 0
    var body: some View {
        let left = set.t.aiSide == "left"
        let w = min(640, max(300, CGFloat(set.t.aiWidth) + dw))
        TutorPanel(ed: ed)
            .frame(width: w)
            .frame(maxHeight: .infinity)
            .overlay(alignment: left ? .trailing : .leading) {
                Capsule().fill(Color.secondary.opacity(0.45)).frame(width: 5, height: 46).padding(.horizontal, 3)
                    .frame(width: 22, height: 120).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 2)
                        .onChanged { dw = left ? $0.translation.width : -$0.translation.width }
                        .onEnded { _ in set.t.aiWidth = Double(w); dw = 0 })
                    .accessibilityLabel("Resize")
            }
    }
}
