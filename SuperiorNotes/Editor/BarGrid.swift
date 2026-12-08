import SwiftUI

/// A bar's place on the screen grid, in cells. Counted from the right (r) or bottom (b) edge when it sits in that
/// half of the screen, so it stays put when the screen changes size (rotation, split view).
struct GridRect: Codable, Equatable, Hashable {
    var x: Int, y: Int, w: Int, h: Int
    var r = false, b = false
}

/// Lays buttons into cells, row by row.
struct CellGrid: Layout {
    var cols: Int
    var cell: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = max(1, (subviews.count + max(1, cols) - 1) / max(1, cols))
        return CGSize(width: CGFloat(cols) * cell - 4, height: CGFloat(rows) * cell - 4)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let n = max(1, cols)
        for (i, v) in subviews.enumerated() {
            let c = i % n, r = i / n
            let center = CGPoint(x: b.minX - 2 + (CGFloat(c) + 0.5) * cell, y: b.minY - 2 + (CGFloat(r) + 0.5) * cell)
            v.place(at: center, anchor: .center, proposal: ProposedViewSize(width: cell - 2, height: cell - 2))
        }
    }
}

/// "+N": the buttons that didn't fit in a bar's cells.
struct MoreCell: View {
    let rest: [AnyView]
    var arrow: Edge = .leading
    @State private var open = false
    @Environment(\.pal) var pal
    var body: some View {
        Button { open = true } label: {
            Text("+\(rest.count)").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.accentColor).frame(width: BarGrid.cell - 2, height: BarGrid.cell - 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(rest.count) more")
        .popover(isPresented: $open, arrowEdge: arrow) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(BarGrid.cell - 4), spacing: 0), count: min(5, rest.count)), spacing: 0) {
                ForEach(rest.indices, id: \.self) { rest[$0].frame(width: BarGrid.cell - 4, height: BarGrid.cell - 4) }
            }
            .padding(8)
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// Every bar on one screen grid: the two toolbars, add-on toolbars and the AI panel can go anywhere and take any
/// size in whole cells; the page number and the battery are fixed. Hold a bar to start arranging: drag it (the
/// dashed box shows where it lands — green fits, red is blocked and it goes back) or drag its corner to resize.
/// Nothing ever moves on its own.
struct BarGrid: View {
    let docID: String
    static let cell: CGFloat = 54
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @EnvironmentObject var lib: Library
    @ObservedObject var adds = Addons.shared
    @Environment(\.pal) var pal
    @State private var dragID: String?
    @State private var off: CGSize = .zero
    @State private var resizing = false
    @State private var target: GridRect?
    @State private var ok = false
    @State private var tick = 0
    @State private var editing: String?          // the toolbar whose buttons are being changed (arrange mode)

    struct M { let cols: Int, rows: Int, ox: CGFloat, oy: CGFloat }
    func metrics(_ s: CGSize) -> M {
        let c = max(6, Int((s.width - 8) / Self.cell)), r = max(6, Int((s.height - 8) / Self.cell))
        return M(cols: c, rows: r, ox: (s.width - CGFloat(c) * Self.cell) / 2, oy: (s.height - CGFloat(r) * Self.cell) / 2)
    }
    /// the notebook the bars work on (the side you last touched, in split view)
    var editor: EditorController? {
        let _ = ui.focusTick, _ = tick
        let main = Tools.editor(docID)
        if lib.split != nil || ui.peek, let e = ui.editor, e !== main, !e.gone, ui.editors.contains(e) { return e }
        return main
    }
    var ids: [String] {
        var l = ["status"]
        if set.t.energy || set.t.fullScreen { l.append("hud") }
        // every toolbar; an empty one only while arranging (so you can fill it or delete it)
        l += set.t.barList.filter { !$0.items.isEmpty || ui.arranging }.map(\.id)
        l += adds.list.filter { $0.on && $0.toolbar == true && !($0.buttons ?? []).isEmpty }.map { "addon:" + $0.id }
        l.append("ai")
        return l
    }
    func fixed(_ id: String) -> Bool { id == "status" || id == "hud" }

    // MARK: rects
    /// split view keeps its own arrangement (starting from the normal one)
    func key(_ id: String) -> String { lib.split != nil ? "split:" + id : id }
    func stored(_ id: String, _ m: M) -> GridRect {
        if let r = set.t.bars[key(id)] ?? set.t.bars[id] { return r }
        switch id {
        case "status": return GridRect(x: 0, y: 0, w: 4, h: 1, r: true)
        case "hud": return GridRect(x: 0, y: 0, w: set.t.energy ? 6 : 4, h: 1, r: true, b: true)
        case "rail0": return GridRect(x: 0, y: 1, w: 1, h: min(m.rows - 2, 11))
        case "rail1": return GridRect(x: 1, y: 1, w: 1, h: 5)
        case "ai": return GridRect(x: 0, y: 1, w: 6, h: max(4, m.rows - 3), r: true)
        case let r where r.hasPrefix("rail"): return GridRect(x: 2, y: 1, w: 1, h: 5)
        default:
            let n = (adds.list.first { "addon:" + $0.id == id }?.buttons?.count ?? 5) + 1
            let w = min(n, m.cols - 8)
            return GridRect(x: (m.cols - w) / 2, y: 0, w: w, h: 1, b: true)
        }
    }
    /// column, row, width, height on this screen, kept inside it
    func abs(_ g: GridRect, _ m: M) -> GridRect {
        let w = min(g.w, m.cols), h = min(g.h, m.rows)
        var c = g.r ? m.cols - g.x - w : g.x, r = g.b ? m.rows - g.y - h : g.y
        c = min(max(0, c), m.cols - w); r = min(max(0, r), m.rows - h)
        return GridRect(x: c, y: r, w: w, h: h)
    }
    func frame(_ a: GridRect, _ m: M) -> CGRect {
        CGRect(x: m.ox + CGFloat(a.x) * Self.cell + 2, y: m.oy + CGFloat(a.y) * Self.cell + 2, width: CGFloat(a.w) * Self.cell - 4, height: CGFloat(a.h) * Self.cell - 4)
    }
    func fits(_ id: String, _ a: GridRect, _ m: M) -> Bool {
        guard a.x >= 0, a.y >= 0, a.w >= 1, a.h >= 1, a.x + a.w <= m.cols, a.y + a.h <= m.rows else { return false }
        for o in ids where o != id {
            let b = abs(stored(o, m), m)
            if a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h { return false }
        }
        return true
    }
    func arrow(_ a: GridRect, _ m: M) -> Edge {
        if a.h >= a.w { return a.x + a.w / 2 < m.cols / 2 ? .leading : .trailing }
        return a.y + a.h / 2 < m.rows / 2 ? .top : .bottom
    }

    var body: some View {
        GeometryReader { g in
            let m = metrics(g.size)
            ZStack(alignment: .topLeading) {
                if ui.arranging { gridLines(m).allowsHitTesting(false) }
                if let e = editor {
                    ForEach(ids, id: \.self) { id in bar(id, e, m) }
                }
                if let t = target, dragID != nil {
                    let f = frame(t, m)
                    RoundedRectangle(cornerRadius: 18).fill((ok ? Color.green : Color.red).opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(ok ? Color.green : Color.red, style: StrokeStyle(lineWidth: 2, dash: [7, 5])))
                        .frame(width: f.width, height: f.height).offset(x: f.minX, y: f.minY).allowsHitTesting(false)
                }
                if ui.arranging {
                    HStack(spacing: 10) {
                        Button { addToolbar(m) } label: {
                            Label("New toolbar", systemImage: "plus").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 10)
                        }
                        .buttonStyle(.glass)
                        Button { ui.modal = .toolbar } label: {
                            Label("Pencil ring", systemImage: "circle.dashed").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 14).padding(.vertical, 10)
                        }
                        .buttonStyle(.glass)
                        Button { withAnimation(.snappy) { ui.arranging = false; editing = nil } } label: {
                            Label("Done", systemImage: "checkmark").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 16).padding(.vertical, 10)
                        }
                        .buttonStyle(.glassProminent)
                    }
                    .frame(maxWidth: .infinity).padding(.top, m.oy + Self.cell + 6)
                }
            }
            .onAppear { publish(g, m) }
            .onChange(of: frameKey(m, g.size)) { publish(g, m) }
        }
        // wait briefly for the notebook to open (a link or a closed tab never gets an editor: stop after 3 s)
        .task(id: docID) { var n = 0; while editor == nil && n < 25 { try? await Task.sleep(nanoseconds: 120_000_000); tick += 1; n += 1 } }
    }

    func gridLines(_ m: M) -> some View {
        Path { p in
            for c in 0...m.cols { let x = m.ox + CGFloat(c) * Self.cell; p.move(to: CGPoint(x: x, y: m.oy)); p.addLine(to: CGPoint(x: x, y: m.oy + CGFloat(m.rows) * Self.cell)) }
            for r in 0...m.rows { let y = m.oy + CGFloat(r) * Self.cell; p.move(to: CGPoint(x: m.ox, y: y)); p.addLine(to: CGPoint(x: m.ox + CGFloat(m.cols) * Self.cell, y: y)) }
        }
        .stroke(Color.accentColor.opacity(0.22), lineWidth: 1)
    }

    @ViewBuilder func bar(_ id: String, _ e: EditorController, _ m: M) -> some View {
        let a = abs(stored(id, m), m), f = frame(a, m), moving = dragID == id
        let w = f.width, h = f.height
        content(id, e, a, m)
            .frame(width: w, height: h, alignment: id == "hud" ? .bottomTrailing : id == "status" ? .trailing : .center)
            .offset(y: id == "hud" ? min(m.oy, 10) + 2 : 0)     // the clock sits low in its corner
            .allowsHitTesting(!ui.arranging)
            .overlay { if ui.arranging && !fixed(id) { arrangeOverlay(id, m) } }
            .offset(x: f.minX + (moving && !resizing ? off.width : 0), y: f.minY + (moving && !resizing ? off.height : 0))
            .scaleEffect(moving ? 1.02 : 1)
            .zIndex(moving ? 10 : 0)
            // (not on the AI/index box: listening for a hold there swallowed taps on its segmented controls;
            // it's still arranged in arrange mode, which holding any toolbar starts)
            .simultaneousGesture(holdToArrange(id, m), including: fixed(id) || id == "ai" || ui.arranging ? .none : .all)
    }

    @ViewBuilder func content(_ id: String, _ e: EditorController, _ a: GridRect, _ m: M) -> some View {
        switch id {
        case "status": StatusPill(ed: e)
        case "hud": EnergyHUD(detail: set.t.energy, clock: set.t.fullScreen).lineLimit(1).fixedSize()
        case "ai": AISlot(ed: e, onRight: a.x + a.w / 2 >= m.cols / 2, width: a.w, maxWidth: max(4, m.cols - 3)) { w in widen(id, w, m) }
        case let r where r.hasPrefix("rail"): Rail(ed: e, barID: r, cols: a.w, rows: a.h, arrow: arrow(a, m))
        default:
            if let ad = adds.list.first(where: { "addon:" + $0.id == id }) { AddonBar(a: ad, cols: a.w, rows: a.h, arrow: arrow(a, m), resize: { w, h in setSize(id, w, h, m) }) }
        }
    }

    /// While arranging: drag the bar to move it, drag the corner to resize it.
    func arrangeOverlay(_ id: String, _ m: M) -> some View {
        Color.white.opacity(0.001)
            .overlay(RoundedRectangle(cornerRadius: UIK.bar).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { v in move(id, v.translation, m, resize: false) }.onEnded { _ in end(id, m) })
            // a toolbar's buttons: tap the badge to add, remove, reorder or move them, or delete the toolbar
            .overlay(alignment: .topLeading) {
                if id.hasPrefix("rail") {
                    Button { editing = id } label: {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 30, height: 30).background(Color.accentColor, in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Change this toolbar")
                    .popover(isPresented: Binding(get: { editing == id }, set: { if !$0, editing == id { editing = nil } }), arrowEdge: arrow(abs(stored(id, m), m), m)) {
                        ToolbarEditor(barID: id) { editing = nil }
                            .environmentObject(Settings.shared).environmentObject(UIState.shared)
                            .presentationCompactAdaptation(.popover)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                // the white corner, like resizing a widget
                CornerMark().stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .frame(width: 22, height: 22).padding(3)
                    .frame(width: 56, height: 56, alignment: .bottomTrailing).contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { v in move(id, v.translation, m, resize: true) }.onEnded { _ in end(id, m) })
                    .accessibilityLabel("Resize")
            }
    }
    /// Hold a bar (outside arranging): arranging starts and that bar follows your finger.
    func holdToArrange(_ id: String, _ m: M) -> some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { v in
                guard case .second(true, let d) = v else { return }
                if !ui.arranging { withAnimation(.snappy(duration: 0.2)) { ui.arranging = true } }
                if let d { move(id, d.translation, m, resize: false) }
            }
            .onEnded { _ in end(id, m) }
    }
    func move(_ id: String, _ t: CGSize, _ m: M, resize: Bool) {
        if dragID != id { dragID = id; resizing = resize }
        off = t
        let a = abs(stored(id, m), m)
        var n = a
        if resize {
            n.w = max(1, Int(((CGFloat(a.w) * Self.cell + t.width) / Self.cell).rounded()))
            n.h = max(1, Int(((CGFloat(a.h) * Self.cell + t.height) / Self.cell).rounded()))
        } else {
            n.x = a.x + Int((t.width / Self.cell).rounded()); n.y = a.y + Int((t.height / Self.cell).rounded())
        }
        if n != target { target = n; ok = fits(id, n, m) }
    }
    func end(_ id: String, _ m: M) {
        if let n = target, dragID == id, ok, n != abs(stored(id, m), m) {
            // remember it from the nearer side, so it stays put on other screen sizes
            let r = n.x + n.w / 2 >= m.cols / 2, b = n.y + n.h / 2 >= m.rows / 2
            set.t.bars[key(id)] = GridRect(x: r ? m.cols - n.x - n.w : n.x, y: b ? m.rows - n.y - n.h : n.y, w: n.w, h: n.h, r: r, b: b)
        }
        withAnimation(.snappy(duration: 0.22)) { dragID = nil; off = .zero; target = nil; resizing = false }
    }

    /// A new, empty toolbar in the first free spot (a column 5 cells tall, then a row 5 wide), ready to fill.
    func addToolbar(_ m: M) {
        var list = set.t.barList
        var n = 0; while list.contains(where: { $0.id == "rail\(n)" }) { n += 1 }
        let id = "rail\(n)"
        var spot: GridRect?
        search: for (w, h) in [(1, 5), (5, 1), (1, 3), (3, 1), (1, 1)] {
            for x in 0...max(0, m.cols - w) { for y in 1...max(1, m.rows - h) {
                let g = GridRect(x: x, y: y, w: w, h: h)
                if fits(id, g, m) { spot = g; break search }
            } }
        }
        guard let g = spot else { ui.say("No room for another toolbar — make one smaller first"); return }
        let r = g.x + g.w / 2 >= m.cols / 2, b = g.y + g.h / 2 >= m.rows / 2
        set.t.bars[key(id)] = GridRect(x: r ? m.cols - g.x - g.w : g.x, y: b ? m.rows - g.y - g.h : g.y, w: g.w, h: g.h, r: r, b: b)
        list.append(Toolbar(id: id, items: []))
        set.t.toolbars = list
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { editing = id }
    }

    /// Condense or expand a bar in place (it keeps its corner; if the new size doesn't fit there, it says so).
    /// Changes a bar's width from its inner edge, keeping the edge it sits against (the AI/index box's handle).
    func widen(_ id: String, _ w: Int, _ m: M) {
        let cur = abs(stored(id, m), m)
        var n = cur; n.w = w
        let right = cur.x + cur.w / 2 >= m.cols / 2
        if right { n.x = cur.x + cur.w - w }
        guard n.x >= 0, n.x + n.w <= m.cols, fits(id, n, m) else { return }
        set.t.bars[key(id)] = GridRect(x: right ? m.cols - n.x - n.w : n.x, y: cur.y + cur.h / 2 >= m.rows / 2 ? m.rows - n.y - n.h : n.y, w: n.w, h: n.h, r: right, b: cur.y + cur.h / 2 >= m.rows / 2)
    }

    func setSize(_ id: String, _ w0: Int, _ h0: Int, _ m: M) {
        let cur = abs(stored(id, m), m)
        var w = w0, h = h0
        if w == 1 && h == 1 { set.t.bars["full:" + key(id)] = GridRect(x: 0, y: 0, w: cur.w, h: cur.h) }      // remember its size before condensing
        else if let f = set.t.bars["full:" + key(id)] { w = f.w; h = f.h }                                      // and go back to it
        var n = cur; n.w = w; n.h = h
        // grow away from the edge it sits against
        if n.x + n.w > m.cols || (n.x + n.w / 2 >= m.cols / 2 && cur.w == 1) { n.x = max(0, cur.x + cur.w - n.w) }
        if n.y + n.h > m.rows || (n.y + n.h / 2 >= m.rows / 2 && cur.h == 1) { n.y = max(0, cur.y + cur.h - n.h) }
        if !fits(id, n, m) { n.x = max(0, min(n.x, m.cols - w)) }
        guard fits(id, n, m) else { ui.say("No room for that here — hold the toolbar to move it first"); return }
        let r = n.x + n.w / 2 >= m.cols / 2, b = n.y + n.h / 2 >= m.rows / 2
        withAnimation(.snappy(duration: 0.22)) { set.t.bars[key(id)] = GridRect(x: r ? m.cols - n.x - n.w : n.x, y: b ? m.rows - n.y - n.h : n.y, w: n.w, h: n.h, r: r, b: b) }
    }

    // MARK: the page keeps clear of the bars
    func frameKey(_ m: M, _ s: CGSize) -> String {
        let open = ui.aiOpen
        return ids.filter { !fixed($0) && ($0 != "ai" || open) }.map { "\($0):\(abs(stored($0, m), m))" }.joined() + "\(s)"
    }
    func publish(_ g: GeometryProxy, _ m: M) {
        let o = g.frame(in: .global).origin, open = ui.aiOpen
        let _ = open
        let fs = ids.filter { !fixed($0) && $0 != "ai" }.map { frame(abs(stored($0, m), m), m).offsetBy(dx: o.x, dy: o.y) }
        if fs != ui.barFrames { ui.barFrames = fs }
    }
}

/// Page number (tap: fit the page), the study timer, and the add-on drawing pill — fixed at the top right.
struct StatusPill: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var adds = Addons.shared
    @Environment(\.pal) var pal
    var body: some View {
        HStack(spacing: 8) {
            if let id = adds.drawMode, let a = adds.list.first(where: { $0.id == id }) {
                Button { Addons.shared.press(a) } label: {
                    HStack(spacing: 6) { AddonIcon(symbol: a.symbol).foregroundStyle(.green); Text("Done").fontWeight(.bold).foregroundStyle(Color.accentColor) }
                        .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6).glass(Capsule())
                }
                .buttonStyle(.plain)
            }
            TimerSlot(s: ed.study)
            // the page counter opens the index (pages, contents, search); hold it to reset the zoom
            Button { withAnimation(Motion.panel) { ed.fly = ed.fly == "index" ? nil : "index" } } label: {
                OnDoc(pulse: ed.pulse) { Text("\(ed.curPage + 1) / \(ed.nb.pages.count)\(Swift.abs(ed.zoom - 1) > 0.01 ? " · \(Int((ed.zoom * 100).rounded()))%" : "")") }
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(ed.fly == "index" ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 6).glass(Capsule())
            }
            .buttonStyle(.plain)
            .contextMenu { if Swift.abs(ed.zoom - 1) > 0.01 { Button("Reset zoom to 100%", systemImage: "arrow.down.right.and.arrow.up.left") { ed.canvas?.resetZoom() } } }
            .accessibilityLabel("Page \(ed.curPage + 1). Open the index")
        }
        .fixedSize()
    }
}


/// The white rounded corner shown on a bar while arranging (drag it to resize).
struct CornerMark: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 10))
        p.addQuadCurve(to: CGPoint(x: r.maxX - 10, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        return p
    }
}

/// The AI panel's place on the grid: the panel when it's open, a dashed outline while arranging.
struct AISlot: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var ui: UIState
    var onRight = true
    var width = 6
    var maxWidth = 12
    var resize: (Int) -> Void = { _ in }
    @State private var startW: Int?
    var body: some View {
        Group {
            // the AI window and the index share this reserved box, so neither covers the clock or page number;
            // each slides in from its edge
            // each slides in from the edge the box sits against (wherever you've arranged it), never the far side
            if ed.fly == "ai" { TutorPanel(ed: ed).transition(Motion.slide(onRight ? .trailing : .leading)) }
            else if ed.fly == "index" {
                Navigator(ed: ed)
                    .glassRect(UIK.panel)
                    .transition(Motion.slide(onRight ? .trailing : .leading))
            }
            else if ui.arranging {
                RoundedRectangle(cornerRadius: 18).strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .overlay(Text("AI and index").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary))
            } else { Color.clear.allowsHitTesting(false) }
        }
        // a grip on the inner edge: drag it to make the AI window or the index wider or narrower
        .overlay(alignment: onRight ? .leading : .trailing) {
            if ed.fly == "ai" || ed.fly == "index" {
                Capsule().fill(Color.secondary.opacity(0.55)).frame(width: 5, height: 46)
                    .frame(width: 22).frame(maxHeight: .infinity).contentShape(Rectangle())
                    .offset(x: onRight ? -11 : 11)
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .onChanged { v in
                            let s = startW ?? width; if startW == nil { startW = width }
                            let d = Int(((onRight ? -v.translation.width : v.translation.width) / BarGrid.cell).rounded())
                            let w = min(maxWidth, max(4, s + d))
                            if w != width { resize(w) }
                        }
                        .onEnded { _ in startW = nil })
                    .accessibilityLabel("Resize panel")
                    .accessibilityAdjustableAction { dir in resize(min(maxWidth, max(4, width + (dir == .increment ? 1 : -1)))) }
            }
        }
        .animation(Motion.panel, value: ed.fly == "ai" || ed.fly == "index")
        .onAppear { let o = ed.fly == "ai" || ed.fly == "index"; if ui.aiOpen != o { ui.aiOpen = o } }
        .onChange(of: ed.fly) { _, f in let o = f == "ai" || f == "index"; if ui.aiOpen != o { ui.aiOpen = o }; if f == "ai" { ed.aiUnread = 0 } }
    }
}
