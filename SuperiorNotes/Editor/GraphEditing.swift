import SwiftUI

/// The notebook's variables and functions, the ticks that set themselves, and the graph panel at the side.
extension EditorController {
    // MARK: names in equations
    var defs: [GraphDef] { nb.defs ?? [] }
    /// A curve with what the names in its equation stand for: the notebook's own, or the ones it came with (pasted from
    /// another notebook, or shared).
    func withDefs(_ g: ShapeGeo) -> ShapeGeo {
        guard g.tpl == nil || g.tpl == "custom", let e = g.expr else { if g.defs == nil { return g }; var n = g; n.defs = nil; return n }
        let all = (g.defs ?? [:]).merging(GraphDefs.map(defs)) { _, mine in mine }
        let u = GraphDefs.used(e, GraphDefs.filled(e, all))
        guard u != (g.defs ?? [:]) else { return g }
        var n = g; n.defs = u.isEmpty ? nil : u; return n
    }
    /// Names used by the curves here that the notebook doesn't have yet become its variables (a new one in a typed
    /// equation, or the ones a pasted curve came with). Part of the step that's being made.
    func adoptDefs(from g: ShapeGeo) {
        guard let d = g.defs, !d.isEmpty else { return }
        let have = Set(defs.map(\.n))
        let new = d.filter { !have.contains($0.key.replacingOccurrences(of: "()", with: "")) }.sorted { $0.key < $1.key }
            .map { k, e in GraphDef(n: k.replacingOccurrences(of: "()", with: ""), e: e, fn: k.hasSuffix("()") ? true : nil) }
        guard !new.isEmpty else { return }
        if defsWas == nil { defsWas = .some(nb.defs) }
        nb.defs = defs + new
    }

    /// What names stand for while `g` is being edited.
    func defMap(_ g: ShapeGeo) -> [String: String] { (g.defs ?? [:]).merging(GraphDefs.map(defs)) { _, mine in mine } }
    /// An equation as it would read now: names that are new count as 1.
    func reads(_ e: String, _ g: ShapeGeo) -> Bool { Plots.parse(e, deg: g.deg == true && g.polar != true, defs: GraphDefs.filled(e, defMap(g))) != nil }
    /// The panel opens: curves that came with names of their own (pasted, shared) bring them into the list.
    func gatherDefs() {
        for p in nb.pages { for s in p.strokes where s.kind == "plot" && s.geo?.defs != nil { adoptDefs(from: s.geo!) } }
        if defsWas != nil { defsWas = nil; metaPending = true; changed() }
    }

    /// Changes the variables, and every curve that uses them. `live`: a slider is moving (the page you're on follows; one
    /// Undo step once it stops).
    func setDefs(live: Bool, _ label: String, _ f: (inout [GraphDef]) -> Void) {
        if defDrag == nil { finishShape(); defDrag = (nb.defs, [:]) }
        var l = defs; f(&l)
        nb.defs = l.isEmpty ? nil : l
        let near = live ? Array(max(0, curPage - 1)...min(nb.pages.count - 1, curPage + 1)) : Array(nb.pages.indices)
        for i in near {
            let out = replot(nb.pages[i].strokes)
            guard !out.changed.isEmpty else { continue }
            if defDrag?.pages[i] == nil { defDrag?.pages[i] = snap(i) }
            nb.pages[i].strokes = out.all
            if live { canvas?.showLiveShape(i, out.all.filter { out.changed.contains($0.id) }) }
        }
        objectWillChange.send()
        if !live { finishDefs(label) }
    }
    /// A slider let go (or Undo pressed while it moved): one step.
    func finishDefs(_ label: String = "Variable changed") {
        guard let d = defDrag else { return }
        defDrag = nil
        // (pages a live change left for now)
        var pages = d.pages
        for i in nb.pages.indices {
            let out = replot(nb.pages[i].strokes)
            guard !out.changed.isEmpty else { continue }
            if pages[i] == nil { pages[i] = snap(i) }
            nb.pages[i].strokes = out.all
        }
        for i in pages.keys { canvas?.endLiveShape(i) }
        guard d.defs != nb.defs || !pages.isEmpty else { return }
        defsWas = .some(d.defs)
        push(pages.values.sorted { $0.0 < $1.0 }, label)
        for i in pages.keys { canvas?.refresh(i) }
        canvas?.refreshShape()
    }
    /// The curves whose names mean something else now, drawn again, with the shading that leans on them.
    private func replot(_ ss: [Stroke]) -> (all: [Stroke], changed: Set<String>) {
        var changed = Set<String>(), gids = Set<String>()
        guard ss.contains(where: { $0.kind == "plot" && $0.geo?.defs != nil }) else { return (ss, changed) }
        var out = ss
        for (k, s) in ss.enumerated() where s.kind == "plot" && s.geo?.defs != nil {
            let g = withDefs(s.geo!)
            guard g != s.geo, let A = ss.first(where: { $0.kind == "axes" && $0.geo?.gid == g.gid })?.geo else { continue }
            var n = s; n.geo = g
            out[k] = Plots.place(n, on: A)
            changed.insert(s.id); if let id = g.gid { gids.insert(id) }
        }
        for id in gids where out.contains(where: { $0.kind == "fill" && $0.geo?.gid == id }) {
            out = Plots.refill(out, gid: id)
            changed.formUnion(out.filter { $0.kind == "fill" && $0.geo?.gid == id }.map(\.id))
        }
        return (out, changed)
    }

    func addDef(fn: Bool = false) -> GraphDef {
        let n = GraphDefs.free(defs, fn: fn), d = fn ? GraphDef(n: n, e: "x^(2)", fn: true) : GraphDef(n: n, e: "1")
        setDefs(live: false, fn ? "Function added" : "Variable added") { $0.append(d) }
        return d
    }
    func setDef(_ n: String, live: Bool = false, _ f: (inout GraphDef) -> Void) {
        setDefs(live: live, "Variable changed") { l in if let k = l.firstIndex(where: { $0.n == n }) { f(&l[k]) } }
    }
    /// The curves using a name (straight or through another one).
    func uses(_ n: String) -> Int {
        nb.pages.reduce(0) { $0 + $1.strokes.filter { s in s.kind == "plot" && (s.geo?.defs?[n] != nil || s.geo?.defs?[n + "()"] != nil) }.count }
    }
    /// Removes one nothing uses. One that's in use stays (its curves would have nothing to go by).
    func removeDef(_ n: String) {
        let by = uses(n), other = defs.filter { $0.n != n && GraphDefs.names($0.e, known: [n]).contains(n) }
        guard by == 0, other.isEmpty else {
            UIState.shared.say(by > 0 ? "\(n) is used by \(by) equation\(by == 1 ? "" : "s")" : "\(n) is used by \(other[0].n)"); return
        }
        setDefs(live: false, "Variable deleted") { $0.removeAll { $0.n == n } }
    }
    /// Another name, in every equation that has the old one.
    func renameDef(_ n: String, to: String) {
        guard let new = GraphDefs.clean(to) else { UIState.shared.say("Use one letter, like a or v_0 (not x, y or e)"); return }
        guard new != n else { return }
        guard !defs.contains(where: { $0.n == new }) else { UIState.shared.say("There's already a \(new)"); return }
        let known: Set<String> = Set(defs.map(\.n))
        func swap(_ e: String) -> String {
            let t = MathKeypad.tokens(e, names: known).map { $0 == n ? new : $0 }
            return GraphDefs.join(t, names: known.union([new]))
        }
        finishShape()
        var pages: [(Int, [Stroke], [PageObject])] = []
        let was = nb.defs
        nb.defs = defs.map { d in var x = d; if x.n == n { x.n = new }; x.e = swap(x.e); return x }
        for i in nb.pages.indices where nb.pages[i].strokes.contains(where: { $0.kind == "plot" && ($0.geo?.defs?[n] ?? $0.geo?.defs?[n + "()"]) != nil }) {
            pages.append(snap(i))
            nb.pages[i].strokes = nb.pages[i].strokes.map { s in
                guard s.kind == "plot", var g = s.geo, (g.defs?[n] ?? g.defs?[n + "()"]) != nil else { return s }
                g.expr = swap(g.expr ?? ""); g.defs = nil
                return plotStroke(s, g, i)
            }
        }
        defsWas = .some(was)
        push(pages, "Renamed \(n)")
        for p in pages { canvas?.refresh(p.0) }
        objectWillChange.send()
    }

    // MARK: ticks
    /// Graphs that set their own ticks get the ones that suit what's on them now. True when any changed.
    func retick(_ i: Int) -> Bool {
        var any = false
        let ss = nb.pages[i].strokes
        for (k, s) in ss.enumerated() where s.kind == "axes" {
            guard let g = s.geo, g.auto == true else { continue }
            let mine = ss.filter { $0.geo?.gid == g.gid && g.gid != nil }
            let n = Shapes.autoSteps(g, curves: mine.filter { $0.kind == "plot" }.compactMap(\.geo), points: mine.filter { $0.kind == "pts" }.flatMap { $0.geo?.data ?? [] })
            guard n.xstep != g.xstep || n.ystep != g.ystep else { continue }
            nb.pages[i].strokes[k] = Shapes.withGeo(s, n); any = true
        }
        return any
    }

    // MARK: the panel
    /// The graphs on a page, top to bottom.
    func graphs(_ i: Int) -> [Stroke] { (nb.pages[safe: i]?.strokes ?? []).filter { $0.kind == "axes" }.sorted { Geo.bb($0)[1] < Geo.bb($1)[1] } }
    /// The graph the panel shows: the open one, the last one it was on, or the first on this page.
    var panelGraph: (page: Int, axes: Stroke)? {
        if let sh = shp, let s = shpStroke, Plots.inGraph(s), let a = s.kind == "axes" ? s : axesByID(sh.page, s.geo?.gid) { return (sh.page, a) }
        if let g = graphAt, g.page == curPage, let a = axesByID(g.page, g.gid) { return (g.page, a) }
        return graphs(curPage).first.map { (curPage, $0) }
    }
    /// A tap on a graph opens the panel where there's room for both (and nothing else is at the side); otherwise its card
    /// shows beside it, with a button for the panel.
    func showGraph() {
        guard let w = canvas?.bounds.width else { return }
        if graphSide { canvas?.clearOfPanel(); return }
        guard hasRail, !inPeek, !UIState.shared.peek, !UIState.shared.arranging, fly == nil, w >= 1000 else { return }
        withAnimation(Motion.panel) { graphSide = true }
    }
    func openGraphPanel() {
        fly = nil
        withAnimation(Motion.panel) { UIState.shared.peek = false; graphSide = true }
    }
    func closeGraphPanel() { closeShape(); withAnimation(Motion.panel) { graphSide = false } }
    /// Opens a part of a graph from the panel.
    func pickPart(_ i: Int, _ s: Stroke) {
        finishShape()
        if sel != nil { clearSel() }
        shp = ShapeSel(page: i, id: s.id); eqOpen = true
        if let g = s.geo?.gid { graphAt = (i, g) }
        canvas?.refreshShape()
    }
    func hideCurve(_ i: Int, _ id: String) {
        finishShape()
        guard let k = nb.pages[safe: i]?.strokes.firstIndex(where: { $0.id == id }), let g0 = nb.pages[i].strokes[k].geo else { return }
        let before = snap(i), s = nb.pages[i].strokes[k]
        var g = g0; g.off = g.off == true ? nil : true
        nb.pages[i].strokes[k] = plotStroke(s, g, i)
        if let id = g.gid { nb.pages[i].strokes = Plots.refill(nb.pages[i].strokes, gid: id) }
        push(i, before, g.off == true ? "Curve hidden" : "Curve shown")
        canvas?.refresh(i); canvas?.refreshShape()
        objectWillChange.send()
    }
    /// A graph from the panel: under what's on the page, or in the middle when there's no room left.
    func insertGraph() {
        let i = curPage
        guard let p = nb.pages[safe: i] else { return }
        finishShape()
        let u = unit(i), W = Double(Ink.PW), wide = p.booklet ? Page.fold : W, side = min(400 / u, wide * 0.6)
        let b = Geo.bounds(p.strokes, p.images), low = p.strokes.isEmpty && p.images.isEmpty ? 60 / u : b[3] + 40 / u
        let y = low + side + 40 / u <= p.height ? low : max(20 / u, (p.height - side) / 2), x = (wide - side) / 2
        var g = ShapeGeo(); g.ox = x; g.xe = x + side; g.oy = y + side; g.ye = y
        g.xmin = -10; g.xmax = 10; g.ymin = -10; g.ymax = 10; g.xstep = 2; g.ystep = 2; g.arrows = true; g.labels = true; g.gid = UID.make()
        var s = Stroke(); s.tool = "pen"; s.color = "#1d1d1f"; s.w = 1.8 / u; s.pts = [x, y, 0.5, x + side, y + side, 0.5]
        let n = shapeFrom(s, "axes", g, page: i), before = snap(i)
        nb.pages[i].strokes.append(n)
        push(i, before, "Graph added")
        canvas?.refresh(i)
        pickPart(i, n)
    }
}
