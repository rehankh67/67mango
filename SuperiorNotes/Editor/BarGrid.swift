import SwiftUI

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
    var face: AnyView?                 // shown instead of "+N", with the number in its corner
    @State private var open = false
    @Environment(\.pal) var pal
    var body: some View {
        Button { open = true } label: {
            Group {
                if let face {
                    face.overlay(alignment: .bottomTrailing) {
                        Text("+\(rest.count - 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 4).frame(minWidth: 18, minHeight: 15)
                            .background(Color.accentColor, in: Capsule()).offset(x: 2, y: 0)
                    }
                } else { Text("+\(rest.count)").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.accentColor) }
            }
            .frame(width: BarGrid.cell - 2, height: BarGrid.cell - 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(rest.count) more")
        .popover(isPresented: $open, arrowEdge: arrow) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(BarGrid.cell - 4), spacing: 0), count: min(5, rest.count)), spacing: 0) {
                ForEach(rest.indices, id: \.self) { rest[$0].frame(width: BarGrid.cell - 4, height: BarGrid.cell - 4) }
            }
            .padding(8)
            .presentationCompactAdaptation(.popover).popSurface()
        }
    }
}

/// Every bar on one screen grid: the toolbars, add-on toolbars and the AI panel can go anywhere and take any size in
/// whole cells; the page number and the battery are fixed. Hold a toolbar to start arranging (see Arrange.swift).
/// Nothing ever moves on its own.
struct BarGrid: View {
    let docID: String
    static var cell: CGFloat { ToolState.cell }      // 54, or the button size you chose
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @EnvironmentObject var lib: Library
    @ObservedObject var adds = Addons.shared
    @Environment(\.pal) var pal
    static let space = "bars"
    /// What's being dragged while arranging.
    enum Lift: Equatable { case button(String), bar(String), corner(String) }
    enum Drop: Equatable { case bar(String, Int), tray, new(GridRect) }
    @State private var lift: Lift?
    @State private var off: CGSize = .zero
    @State private var finger: CGPoint = .zero
    @State private var target: GridRect?         // where the bar lands, or its new size
    @State private var drop: Drop?               // where the button lands
    @State private var tray: CGRect = .zero
    @State private var steps: [Step] = []        // arranging, step by step, for Undo
    @State private var tick = 0
    @GestureState private var live = false       // a drag is under way (resets itself if the touch is cancelled)
    struct Step { var bars: [String: GridRect]; var toolbars: [Toolbar]?; var railItems: [String]?; var tall: [Toolbar]? }

    struct M { let cols: Int, rows: Int, ox: CGFloat, oy: CGFloat; var tall: Bool { rows > cols } }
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
        l += set.t.barList.filter { !$0.items.isEmpty }.map(\.id)
        l += adds.list.filter { $0.on && $0.toolbar == true && !($0.buttons ?? []).isEmpty }.map { "addon:" + $0.id }
        l.append("ai")
        return l
    }
    func fixed(_ id: String) -> Bool { id == "status" || id == "hud" }

    // MARK: rects
    /// Portrait and split view keep their own arrangement (starting from the normal one).
    func key(_ id: String, _ m: M) -> String { (lib.split != nil ? "split:" : m.tall ? "tall:" : "") + id }
    func stored(_ id: String, _ m: M) -> GridRect {
        if let r = set.t.bars[key(id, m)] ?? set.t.bars[id] { return r }
        switch id {
        case "status": return GridRect(x: 0, y: 0, w: 4, h: 1, r: true)
        case "hud": return GridRect(x: 0, y: 0, w: set.t.energy ? 6 : 4, h: 1, r: true, b: true)
        case "rail0": return GridRect(x: 0, y: 1, w: 1, h: min(m.rows - 2, 13))
        case "rail1": return GridRect(x: 1, y: 1, w: 1, h: 5)
        case "ai": return GridRect(x: 0, y: 1, w: 6, h: max(4, m.rows - 3), r: true)
        case let r where r.hasPrefix("rail"): return GridRect(x: 2, y: 1, w: 1, h: 5)
        default:
            let n = (adds.list.first { "addon:" + $0.id == id }?.barButtons.count ?? 5) + 1
            let w = min(n, m.cols - 8)
            return GridRect(x: (m.cols - w) / 2, y: 0, w: w, h: 1, b: true)
        }
    }
    /// Where a bar is on this screen. Bars laid out on a wider or taller screen that would sit on each other here
    /// (the iPad turned, a smaller iPad) move to the nearest free place, the fixed ones first.
    func place(_ id: String, _ m: M) -> GridRect {
        var put: [GridRect] = []
        for o in ids {
            var a = abs(stored(o, m), m)
            if !fixed(o), !BarPlan.free(a, cols: m.cols, rows: m.rows, taken: put) { a = BarPlan.squeezed(a, cols: m.cols, rows: m.rows, taken: put) }
            if o == id { return a }
            put.append(a)
        }
        return abs(stored(id, m), m)
    }
    /// column, row, width, height on this screen, kept inside it (too long for it: in two rows)
    func abs(_ g: GridRect, _ m: M) -> GridRect {
        var w = min(g.w, m.cols), h = min(g.h, m.rows)
        if g.w > m.cols, g.h < 3 { h = min(m.rows, (g.w * g.h + m.cols - 1) / m.cols); w = m.cols }
        if g.h > m.rows, g.w < 3 { w = min(m.cols, (g.w * g.h + m.rows - 1) / m.rows); h = m.rows }
        var c = g.r ? m.cols - g.x - w : g.x, r = g.b ? m.rows - g.y - h : g.y
        c = min(max(0, c), m.cols - w); r = min(max(0, r), m.rows - h)
        return GridRect(x: c, y: r, w: w, h: h)
    }
    func frame(_ a: GridRect, _ m: M) -> CGRect {
        CGRect(x: m.ox + CGFloat(a.x) * Self.cell + 2, y: m.oy + CGFloat(a.y) * Self.cell + 2, width: CGFloat(a.w) * Self.cell - 4, height: CGFloat(a.h) * Self.cell - 4)
    }
    /// The cells every other bar takes.
    func taken(_ id: String, _ m: M) -> [GridRect] { ids.filter { $0 != id }.map { place($0, m) } }
    func fits(_ id: String, _ a: GridRect, _ m: M) -> Bool { BarPlan.free(a, cols: m.cols, rows: m.rows, taken: taken(id, m)) }
    /// Remembers a bar's place, from the nearer sides so it stays put on other screen sizes.
    func keep(_ id: String, _ a: GridRect, _ m: M) { set.t.bars[key(id, m)] = BarPlan.anchored(a, cols: m.cols, rows: m.rows) }
    func items(_ id: String) -> [String] { (set.t.barList.first { $0.id == id }?.items ?? []).filter { !set.t.aiOff || $0 != "ai" } }
    func slots(_ items: [String], _ a: GridRect) -> Int { items.contains("presets") ? set.t.presetSlots(others: items.count - 1, cells: a.w * a.h) : 0 }
    func arrow(_ a: GridRect, _ m: M) -> Edge {
        if a.h >= a.w { return a.x + a.w / 2 < m.cols / 2 ? .leading : .trailing }
        return a.y + a.h / 2 < m.rows / 2 ? .top : .bottom
    }

    var body: some View {
        GeometryReader { g in
            let m = metrics(g.size), _ = ToolState.turned(m.tall)
            // every bar is one glass material, drawn together, so they all look the same over any page
            // (spacing 0: bars never melt into each other, they only share the look)
            GlassEffectContainer(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if ui.arranging {
                    Color.white.opacity(0.001).contentShape(Rectangle()).onTapGesture {}      // the page waits while you arrange
                    gridLines(m).allowsHitTesting(false)
                }
                if let e = editor {
                    ForEach(ids, id: \.self) { id in bar(id, e, m) }
                }
                if let t = target ?? newSpot {
                    let f = frame(t, m)
                    RoundedRectangle(cornerRadius: UIK.bar).fill(Color.accentColor.opacity(0.12))
                        .overlay(RoundedRectangle(cornerRadius: UIK.bar).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5])))
                        .frame(width: f.width, height: f.height).offset(x: f.minX, y: f.minY).allowsHitTesting(false)
                }
                if ui.arranging {
                    ArrangeTray(pick: { pick($0, m) }, add: { add($0, m) }, over: drop == .tray, lifted: button, canUndo: !steps.isEmpty,
                                own: Binding(get: { set.t.tallBars != nil }, set: { on in step(); withAnimation(.snappy) { set.t.tallBars = on ? set.t.barList : nil } }),
                                undo: { undo() }, reset: { resetBars() }, done: { withAnimation(.snappy) { ui.arranging = false } }, placed: { tray = $0 })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // out of the way while something is carried over the screen
                        .opacity(lift == nil || drop == .tray ? 1 : button != nil ? 0.45 : 0.2)
                        .animation(.easeOut(duration: 0.15), value: lift == nil || drop == .tray)
                        .transition(.opacity)
                }
                if let k = button { BarChip(k: k).scaleEffect(1.15).position(x: finger.x, y: finger.y).zIndex(20).allowsHitTesting(false) }
            }
            .coordinateSpace(.named(Self.space))
            }
            // a touch the system took away changes nothing
            .onChange(of: live) { _, l in if !l { DispatchQueue.main.async { if !live, lift != nil { settle() } } } }
            .onChange(of: ui.arranging) { _, a in settle(); steps = []; if a, let e = editor { if e.fly != nil { e.fly = nil }; if e.graphSide { e.graphSide = false } } }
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

    /// The button under the finger, and the cell a new toolbar would start in.
    var button: String? { if case .button(let k) = lift { return k }; return nil }
    var newSpot: GridRect? { if case .new(let r) = drop { return r }; return nil }

    @ViewBuilder func bar(_ id: String, _ e: EditorController, _ m: M) -> some View {
        let a = place(id, m), sized = lift == .corner(id) ? target ?? a : a, f = frame(sized, m), moving = lift == .bar(id)
        Group {
            // arranging: a toolbar shows its buttons as icons you can pick up and move
            if ui.arranging, id.hasPrefix("rail") {
                let l = items(id)
                ArrangeBar(items: l, slots: slots(l, sized), cols: sized.w, rows: sized.h, lifted: button, gap: gap(id),
                           pick: { pick($0, m) }, remove: { take($0, m) }, showAll: { fitAll(id, m) })
            } else { content(id, e, a, m).allowsHitTesting(!ui.arranging) }
        }
            .frame(width: f.width, height: f.height, alignment: id == "hud" ? .bottomTrailing : id == "status" ? .trailing : .center)
            .offset(y: id == "hud" ? min(m.oy, 10) + 2 : 0)     // the clock sits low in its corner
            .overlay { if ui.arranging && !fixed(id) { handles(id, sized, m) } }
            // the lift is scaled around the bar itself, before it's moved into place: scaled after the offset it grew
            // around the screen's corner, so a bar on the right jumped ~25 pt off the finger and drifted while dragged
            .scaleEffect(moving ? 1.02 : 1)
            .offset(x: f.minX + (moving ? off.width : 0), y: f.minY + (moving ? off.height : 0))
            .zIndex(moving ? 10 : 0)
            // (not on the AI/index box: listening for a hold there swallowed taps on its segmented controls)
            .gesture(HoldToArrange(skip: { p in ui.arranging || fixed(id) || id == "ai" || holds(id, a, p) }, changed: { t in
                if !ui.arranging { withAnimation(.snappy(duration: 0.2)) { ui.arranging = true }; UIImpactFeedbackGenerator(style: .medium).impactOccurred(); return }
                carry(id, t, m)
            }, ended: { ok in if lift == .bar(id) { land(ok, m) } }))
    }
    /// Whether the button under a hold has a hold of its own (so arranging stays out of it).
    func holds(_ id: String, _ a: GridRect, _ p: CGPoint) -> Bool {
        guard id.hasPrefix("rail") else { return false }
        let l = items(id), cells = BarPlan.cells(l, slots: slots(l, a))
        let i = Int(max(0, p.y) / Self.cell) * a.w + min(a.w - 1, Int(max(0, p.x) / Self.cell))
        guard i < cells.count else { return false }
        return ["undo", "redo", "eraser", "presets"].contains(cells[i])
    }
    func gap(_ id: String) -> Int? { if case .bar(let b, let i) = drop, b == id { return i }; return nil }

    @ViewBuilder func content(_ id: String, _ e: EditorController, _ a: GridRect, _ m: M) -> some View {
        switch id {
        case "status": StatusPill(ed: e)
        case "hud": EnergyHUD(detail: set.t.energy, clock: set.t.fullScreen).lineLimit(1).fixedSize()
        case "ai": AISlot(ed: e, onRight: a.x + a.w / 2 >= m.cols / 2, width: a.w, maxWidth: max(4, m.cols - 3)) { w in widen(id, w, m) }
        case let r where r.hasPrefix("rail"): Rail(ed: e, barID: r, cols: a.w, rows: a.h, arrow: arrow(a, m), tall: m.tall)
        default:
            if let ad = adds.list.first(where: { "addon:" + $0.id == id }) { AddonBar(a: ad, cols: a.w, rows: a.h, arrow: arrow(a, m), resize: { w, h in setSize(id, w, h, m) }) }
        }
    }

    /// While arranging: an outline, the handle that moves the bar, and the corner that resizes it. Both sit on the side
    /// with room: the corner points into the page, so a bar on the right grows to the left.
    func handles(_ id: String, _ a: GridRect, _ m: M) -> some View {
        let left = 2 * a.x + a.w > m.cols, up = a.y > 1 && a.y + a.h == m.rows
        let all = taken(id, m), rail = id.hasPrefix("rail")
        func open(_ r: GridRect) -> Bool { BarPlan.free(r, cols: m.cols, rows: m.rows, taken: all) }
        let above = GridRect(x: a.x, y: a.y - 1, w: a.w, h: 1), below = GridRect(x: a.x, y: a.y + a.h, w: a.w, h: 1)
        let before = GridRect(x: a.x - 1, y: a.y, w: 1, h: a.h), after = GridRect(x: a.x + a.w, y: a.y, w: 1, h: a.h)
        let side: Alignment = open(above) ? .top : open(below) ? .bottom : open(before) ? .leading : open(after) ? .trailing : .top
        let out: CGFloat = 22
        return ZStack(alignment: Alignment(horizontal: left ? .leading : .trailing, vertical: up ? .top : .bottom)) {
            RoundedRectangle(cornerRadius: UIK.bar).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5).allowsHitTesting(false)
            CornerMark().stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .scaleEffect(x: left ? -1 : 1, y: up ? -1 : 1)
                .shadow(color: .black.opacity(0.35), radius: 2)
                .frame(width: 20, height: 20)
                .frame(width: 40, height: 40).contentShape(Rectangle())
                .offset(x: left ? -12 : 12, y: up ? -12 : 12)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($live) { _, l, _ in l = true }
                    .onChanged { v in
                        guard lift == nil || lift == .corner(id) else { return }
                        lift = .corner(id)
                        let now = place(id, m), t = v.translation
                        func cells(_ d: CGFloat) -> Int { Int((d / Self.cell).rounded()) }
                        let n = BarPlan.resized(now, dw: cells(left ? -t.width : t.width), dh: cells(up ? -t.height : t.height), left: left, up: up, cols: m.cols, rows: m.rows, taken: all)
                        if n != target { target = n }
                    }
                    .onEnded { _ in if lift == .corner(id) { land(true, m) } })
                .accessibilityLabel("Resize")
        }
        .overlay(alignment: side) {
            BarHandle(gesture: AnyGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .updating($live) { _, l, _ in l = true }
                .onChanged { v in carry(id, v.translation, m) }
                .onEnded { _ in if lift == .bar(id) { land(true, m) } }),
                      turn: a.w == a.h ? nil : { turn(id, m) }, showAll: rail ? { fitAll(id, m) } : nil,
                      drop: rail && set.t.barList.count > 1 ? { away(id) } : nil)
                .offset(x: side == .leading ? -out - 12 : side == .trailing ? out + 12 : 0, y: side == .top ? -out - 4 : side == .bottom ? out + 4 : 0)
        }
    }

    // MARK: dragging

    /// A bar under the finger: it lands in the nearest free place.
    func carry(_ id: String, _ t: CGSize, _ m: M) {
        guard lift == nil || lift == .bar(id) else { return }
        if lift == nil { lift = .bar(id); buzz() }
        off = t
        var want = place(id, m)
        want.x += Int((t.width / Self.cell).rounded()); want.y += Int((t.height / Self.cell).rounded())
        let n = BarPlan.nearest(want, cols: m.cols, rows: m.rows, taken: taken(id, m))
        if n != target { target = n }
    }
    /// A button under the finger, from a toolbar or the panel.
    func pick(_ k: String, _ m: M) -> AnyGesture<DragGesture.Value> {
        AnyGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .updating($live) { _, l, _ in l = true }
            .onChanged { v in
                guard lift == nil || lift == .button(k) else { return }
                if lift == nil { lift = .button(k); buzz() }
                finger = v.location
                let d = spot(k, v.location, m)
                if d != drop { drop = d }
            }
            .onEnded { _ in if lift == .button(k) { land(true, m) } })
    }
    func spot(_ k: String, _ p: CGPoint, _ m: M) -> Drop? {
        let on = set.t.barList.contains { $0.items.contains(k) }
        for b in set.t.barList where !b.items.isEmpty {
            let a = place(b.id, m), f = frame(a, m)
            guard f.insetBy(dx: -8, dy: -8).contains(p) else { continue }
            let l = items(b.id)
            return .bar(b.id, BarPlan.gap(x: Double((p.x - f.minX) / Self.cell), y: Double((p.y - f.minY) / Self.cell), cols: a.w, rows: a.h, items: l, slots: slots(l, a)))
        }
        if tray.contains(p) { return on ? .tray : nil }
        let c = cellAt(p, m)
        return BarPlan.nearest(GridRect(x: c.0, y: c.1, w: 1, h: 1), cols: m.cols, rows: m.rows, taken: taken("", m)).map { .new($0) }
    }
    func buzz() { if set.t.haptics { UISelectionFeedbackGenerator().selectionChanged() } }
    func cellAt(_ p: CGPoint, _ m: M) -> (Int, Int) {
        (min(max(0, Int((p.x - m.ox) / Self.cell)), m.cols - 1), min(max(0, Int((p.y - m.oy) / Self.cell)), m.rows - 1))
    }
    /// The finger lifted: whatever was carried goes where it was shown.
    func land(_ ok: Bool, _ m: M) {
        if ok {
            switch lift {
            case .bar(let id), .corner(let id):
                if let n = target, n != place(id, m) { withAnimation(.snappy(duration: 0.22)) { step(); keep(id, n, m) } }
            case .button(let k):
                switch drop {
                case .bar(let id, let i):
                    // counted among the buttons shown (AI is hidden when it's off)
                    let shown = items(id), all = set.t.barList.first { $0.id == id }?.items ?? []
                    let at = i < shown.count ? all.firstIndex(of: shown[i]) ?? all.count : all.count
                    change(m) { BarEdit.place(k, in: id, at: at, $0) }
                case .tray: take(k, m)
                case .new(let r):
                    let made = BarEdit.new(k, set.t.barList)
                    change(m) { _ in made.list }
                    keep(made.id, r, m)
                    if k == "presets" { fitAll(made.id, m, undoable: false) }
                case nil: break
                }
            case nil: break
            }
        }
        settle()
    }
    func settle() {
        guard lift != nil || target != nil || drop != nil || off != .zero else { return }
        withAnimation(.snappy(duration: 0.22)) { lift = nil; target = nil; drop = nil; off = .zero }
    }

    // MARK: changes

    func step() { steps.append(Step(bars: set.t.bars, toolbars: set.t.toolbars, railItems: set.t.railItems, tall: set.t.tallBars)); if steps.count > 50 { steps.removeFirst() } }
    func undo() {
        guard let s = steps.popLast() else { return }
        withAnimation(.snappy) { var t = set.t; t.bars = s.bars; t.toolbars = s.toolbars; t.railItems = s.railItems; t.tallBars = s.tall; set.t = t }
    }
    /// Cells a toolbar's buttons take as it is now.
    func used(_ l: [String], _ a: GridRect) -> Int { BarPlan.cells(l, slots: slots(l, a)).count }
    /// Moves buttons between toolbars, then each toolbar that changed grows or shrinks to hold what it has (one you left
    /// roomier than it needed stays that way).
    func change(_ m: M, _ f: ([Toolbar]) -> [Toolbar]?) {
        let old = set.t.barList
        guard let new = f(old), new != old else { return }
        step()
        var t = set.t; t.setBars(new)
        for b in old where !new.contains(where: { $0.id == b.id }) { t.forgetPlace(b.id) }
        struct Was { let a: GridRect, cells: Int, room: Int, items: [String] }
        var before: [String: Was] = [:]
        for b in old {
            let a = place(b.id, m), l = items(b.id)
            before[b.id] = Was(a: a, cells: used(l, a), room: slots(l, a), items: b.items)
        }
        withAnimation(.snappy(duration: 0.2)) {
            set.t = t
            for b in new {
                guard let was = before[b.id], was.items != b.items else { continue }
                let l = items(b.id), a = was.a
                // the presets keep the room they had here; new here, they get what they need
                let room = was.room > 0 ? was.room : set.t.presetSlots(others: 0, cells: 99)
                let need = l.contains("presets") ? l.count - 1 + room : l.count
                let all = a.w * a.h, side = min(a.w, a.h)
                guard need > all || (need < was.cells && all - was.cells < side) else { continue }
                keep(b.id, BarPlan.fitted(a, need: need, cols: m.cols, rows: m.rows, taken: taken(b.id, m)), m)
            }
        }
    }
    func take(_ k: String, _ m: M) {
        guard k != "more" else { ui.say("More stays: it opens what isn't on a toolbar"); return }
        change(m) { BarEdit.remove(k, $0) }
    }
    /// Tapped in the panel: onto the end of the first toolbar with room for it (or the first one).
    func add(_ k: String, _ m: M) {
        let list = set.t.barList
        let roomy = list.first { b in
            let a = place(b.id, m), l = items(b.id), need = used(l, a) + 1
            return need <= a.w * a.h || BarPlan.fitted(a, need: need, cols: m.cols, rows: m.rows, taken: taken(b.id, m)) != a
        }
        guard let b = roomy ?? list.first else { return }
        change(m) { BarEdit.place(k, in: b.id, at: b.items.count, $0) }
    }
    func away(_ id: String) {
        guard let new = BarEdit.drop(id, set.t.barList) else { return }
        step()
        withAnimation(.snappy) { var t = set.t; t.setBars(new); t.forgetPlace(id); set.t = t }
    }
    /// Lying down ↔ standing up.
    func turn(_ id: String, _ m: M) {
        let a = place(id, m)
        var want = a; want.w = min(a.h, m.cols); want.h = min(a.w, m.rows)
        guard let n = BarPlan.nearest(want, cols: m.cols, rows: m.rows, taken: taken(id, m)) else { ui.say("No room to turn it"); return }
        step()
        withAnimation(.snappy) { keep(id, n, m) }
    }
    /// The size that shows every button, if there's room.
    func fitAll(_ id: String, _ m: M, undoable: Bool = true) {
        let a = place(id, m), l = items(id)
        let need = l.contains("presets") ? l.count - 1 + set.t.presetSlots(others: 0, cells: 99) : l.count
        let n = BarPlan.fitted(a, need: need, cols: m.cols, rows: m.rows, taken: taken(id, m))
        if n.w * n.h < need { ui.say("No room here. Move it somewhere with more space") }
        guard n != a else { return }
        if undoable { step() }
        withAnimation(.snappy(duration: 0.22)) { keep(id, n, m) }
    }
    func resetBars() {
        step()
        withAnimation(.snappy) {
            var t = set.t
            for k in t.bars.keys where k.contains("rail") || k.hasPrefix("full:") { t.bars[k] = nil }
            t.toolbars = nil; t.railItems = nil; t.tallBars = nil; set.t = t
        }
    }

    /// Changes a bar's width from its inner edge, keeping the edge it sits against (the AI/index box's handle).
    func widen(_ id: String, _ w: Int, _ m: M) {
        let cur = place(id, m)
        var n = cur; n.w = w
        let right = cur.x + cur.w / 2 >= m.cols / 2
        if right { n.x = cur.x + cur.w - w }
        guard n.x >= 0, n.x + n.w <= m.cols, fits(id, n, m) else { return }
        keep(id, n, m)
    }

    /// Condense or expand a bar in place (it keeps its corner; if the new size doesn't fit there, it says so).
    func setSize(_ id: String, _ w0: Int, _ h0: Int, _ m: M) {
        let cur = place(id, m)
        var w = w0, h = h0
        if w == 1 && h == 1 { set.t.bars["full:" + key(id, m)] = GridRect(x: 0, y: 0, w: cur.w, h: cur.h) }      // remember its size before condensing
        else if let f = set.t.bars["full:" + key(id, m)] { w = f.w; h = f.h }                                      // and go back to it
        var n = cur; n.w = w; n.h = h
        // grow away from the edge it sits against
        if n.x + n.w > m.cols || (n.x + n.w / 2 >= m.cols / 2 && cur.w == 1) { n.x = max(0, cur.x + cur.w - n.w) }
        if n.y + n.h > m.rows || (n.y + n.h / 2 >= m.rows / 2 && cur.h == 1) { n.y = max(0, cur.y + cur.h - n.h) }
        if !fits(id, n, m) { n.x = max(0, min(n.x, m.cols - w)) }
        guard fits(id, n, m) else { ui.say("No room here. Hold the toolbar to move it first"); return }
        withAnimation(.snappy(duration: 0.22)) { keep(id, n, m) }
    }

    // MARK: the page keeps clear of the bars
    func frameKey(_ m: M, _ s: CGSize) -> String {
        let open = ui.aiOpen
        return ids.filter { !fixed($0) && ($0 != "ai" || open) }.map { "\($0):\(place($0, m))" }.joined() + "\(s)"
    }
    func publish(_ g: GeometryProxy, _ m: M) {
        let o = g.frame(in: .global).origin, open = ui.aiOpen
        let _ = open
        let fs = ids.filter { !fixed($0) && $0 != "ai" }.map { frame(place($0, m), m).offsetBy(dx: o.x, dy: o.y) }
        if fs != ui.barFrames { ui.barFrames = fs }
    }
}

/// Page number, the study timer, and the add-on drawing pill — fixed at the top right.
struct StatusPill: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var adds = Addons.shared
    @Environment(\.pal) var pal
    var body: some View {
        HStack(spacing: 8) {
            if let id = adds.drawMode, let a = adds.list.first(where: { $0.id == id }) {
                Button { Addons.shared.press(a) } label: {
                    HStack(spacing: 6) { AddonIcon(symbol: a.icon).foregroundStyle(.green); Text("Done").fontWeight(.bold).foregroundStyle(Color.accentColor) }
                        .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6).glass(Capsule())
                }
                .buttonStyle(.plain)
            }
            TimerSlot(s: ed.study)
            if ed.nb.isBoard { BoardAdd(ed: ed); BoardTabs(ed: ed) } else {
            PagePill(ed: ed)
            }
        }
        .fixedSize()
    }
}

/// A whiteboard's boards, like sheets in a spreadsheet: tap one to open it, + adds one, hold one for more.
/// Sits where a notebook's page counter is (top right), clear of the magnifier.
struct BoardTabs: View {
    @ObservedObject var ed: EditorController
    @State private var renaming: Int?
    @State private var name = ""
    var body: some View {
        let names = ed.boardNames
        HStack(spacing: 2) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, n in
                let on = i == ed.curPage
                Button { ed.showBoard(i) } label: {
                    Text(n).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .padding(.horizontal, 11).frame(height: 28)
                        .background(on ? Color.primary.opacity(0.1) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Rename", systemImage: "pencil") { name = n; renaming = i }
                    Button("Duplicate", systemImage: "plus.square.on.square") { ed.duplicateBoard(i) }
                    if i > 0 { Button("Move left", systemImage: "arrow.left") { ed.moveBoard(i, -1) } }
                    if i < names.count - 1 { Button("Move right", systemImage: "arrow.right") { ed.moveBoard(i, 1) } }
                    if names.count > 1 { Divider(); Button("Delete", systemImage: "trash", role: .destructive) { ed.deleteBoard(i) } }
                }
            }
            Button { ed.addBoard() } label: {
                Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accentColor)
                    .frame(width: 30, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("New board")
        }
        .padding(.horizontal, 3).padding(.vertical, 2)
        .glass(Capsule())
        .alert("Rename board", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") { if let i = renaming { ed.renameBoard(i, name) }; renaming = nil }
        }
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
            else if ed.graphSide {
                GraphPanel(ed: ed).glassRect(UIK.panel)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { x in if onRight, ed.sideX != x { ed.sideX = x } }
                    .onDisappear { ed.sideX = nil }
                    .transition(Motion.slide(onRight ? .trailing : .leading))
            }
            else if ui.arranging {
                RoundedRectangle(cornerRadius: 18).strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .overlay(Text("AI, index and graphs").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary))
            } else { Color.clear.allowsHitTesting(false) }
        }
        .overlay(alignment: onRight ? .trailing : .leading) {
            if !ed.sideOpen, ed.hasRail, !ui.peek, !ui.arranging, !ed.graphs(ed.curPage).isEmpty { GraphTab(ed: ed, onRight: onRight).offset(x: onRight ? 12 : -12).transition(.opacity) }
        }
        // a grip on the inner edge: drag it to make what's here wider or narrower
        .overlay(alignment: onRight ? .leading : .trailing) {
            if ed.sideOpen {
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
        .animation(Motion.panel, value: ed.sideOpen)
        .onAppear { if ui.aiOpen != ed.sideOpen { ui.aiOpen = ed.sideOpen } }
        .onChange(of: ed.sideOpen) { _, o in if ui.aiOpen != o { ui.aiOpen = o } }
        .onChange(of: ed.fly) { _, f in if f == "ai" { ed.aiUnread = 0 } }
    }
}

/// A whiteboard's + menu: sticky notes, templates, icons, frames, SVG, presenting, dates into Calendar.
struct BoardAdd: View {
    @ObservedObject var ed: EditorController
    @State private var svgIn = false
    static let icons = ["star.fill", "heart.fill", "checkmark.circle.fill", "xmark.circle.fill", "exclamationmark.triangle.fill", "lightbulb.fill",
                        "flag.fill", "bolt.fill", "person.fill", "person.2.fill", "calendar", "clock.fill", "envelope.fill", "phone.fill",
                        "house.fill", "cart.fill", "dollarsign.circle.fill", "chart.bar.fill", "gearshape.fill", "wrench.and.screwdriver.fill",
                        "arrow.right.circle.fill", "arrow.up.circle.fill", "questionmark.circle.fill", "pin.fill", "mappin.circle.fill", "airplane",
                        "car.fill", "book.fill", "graduationcap.fill", "trophy.fill", "target", "cloud.fill", "sun.max.fill", "moon.fill", "leaf.fill", "flame.fill"]
    var body: some View {
        Menu {
            Menu("Sticky note") {
                ForEach(EditorController.stickyColors, id: \.self) { c in
                    Button { ed.addSticky(c) } label: { Label(["#fff3a8": "Yellow", "#ffd6e0": "Pink", "#cdeefd": "Blue", "#d8f5d0": "Green", "#e8dcff": "Purple", "#ffe2c4": "Orange"][c] ?? "Note", systemImage: "note.text") }
                }
            }
            Menu("Template") {
                ForEach(EditorController.templates, id: \.0) { t in Button(t.1, systemImage: t.2) { ed.insertTemplate(t.0) } }
            }
            Menu("Icon") {
                ForEach(Self.icons, id: \.self) { n in Button(n.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " ").capitalized, systemImage: n) { ed.addIcon(n) } }
            }
            Divider()
            Button("Frame", systemImage: "rectangle.dashed") { ed.framing = true; ed.addFrame() }
            if ed.presentCount > 0 { Button("Present frames", systemImage: "play.rectangle") { ed.present(0) } }
            Divider()
            Button("Import SVG", systemImage: "square.and.arrow.down") { svgIn = true }
            Button("Export SVG", systemImage: "square.and.arrow.up") { ed.exportSVG() }
            Button("Add dates to Calendar", systemImage: "calendar.badge.plus") { Task { await ed.addDatesToCalendar() } }
            if ed.hasLocked(ed.curPage) { Button("Unlock everything", systemImage: "lock.open") { ed.unlockAll(ed.curPage) } }
        } label: {
            Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.accentColor)
                .frame(width: 34, height: 32).glass(Capsule())
        }
        .accessibilityLabel("Add to the board")
        .fileImporter(isPresented: $svgIn, allowedContentTypes: [.svg]) { r in if case .success(let u) = r { ed.importSVG(u) } }
    }
}

/// Presenting a whiteboard's frames: back, where you are, next, done.
struct PresentBar: View {
    @ObservedObject var ed: EditorController
    var body: some View {
        let k = ed.presenting ?? 0, n = ed.presentCount
        HStack(spacing: 14) {
            Button { ed.present(k - 1) } label: { Image(systemName: "chevron.left").frame(width: 40, height: 40) }.disabled(k == 0)
            Text("\(k + 1) / \(n)").font(.headline.monospacedDigit())
            Button { if k + 1 < n { ed.present(k + 1) } } label: { Image(systemName: "chevron.right").frame(width: 40, height: 40) }.disabled(k + 1 >= n)
            Button("Done") { ed.present(nil) }.font(.headline)
        }
        .padding(.horizontal, 16).frame(height: 52)
        .glass(Capsule())
    }
}
