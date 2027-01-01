import SwiftUI

/// Points on a graph and curve fits through them: the points card's actions.
extension EditorController {
    /// The open graph's id (from its axes, a curve on it, or its points).
    var openGid: String? { shpStroke?.geo?.gid }
    /// The points set of the open graph (one per graph).
    func pointsStroke(_ i: Int, gid: String) -> Stroke? { nb.pages[safe: i]?.strokes.first { $0.kind == "pts" && $0.geo?.gid == gid } }
    /// The curves on a graph of the open page.
    func curves(_ gid: String?) -> [Stroke] {
        guard let gid, let sh = shp, sh.page < nb.pages.count else { return [] }
        return nb.pages[sh.page].strokes.filter { $0.kind == "plot" && $0.geo?.gid == gid }
    }
    /// The fit drawn through a points set.
    func fitCurve(_ i: Int, src: String) -> Stroke? { nb.pages[safe: i]?.strokes.first { $0.kind == "plot" && $0.geo?.src == src && $0.geo?.fit != nil } }

    /// Opens the points card for the open graph, making its (empty) points set if it has none yet.
    func openFit() {
        guard let sh = shp, let gid = openGid, sh.page < nb.pages.count else { return }
        finishShape()
        if let p = pointsStroke(sh.page, gid: gid) { shp = ShapeSel(page: sh.page, id: p.id); eqOpen = true; canvas?.refreshShape(); return }
        let before = snap(sh.page)
        var p = Stroke(); p.tool = "pen"; p.color = "#1d1d1f"; p.w = 1.6 / unit(sh.page); p.kind = "pts"; p.shape = true; p.closed = false
        var g = ShapeGeo(); g.gid = gid; g.data = []; p.geo = g
        if let A = axesByID(sh.page, gid)?.geo { p = Plots.placePoints(p, on: A, fit: nil) } else { p.pts = [0, 0, -1] }
        nb.pages[sh.page].strokes.append(p)
        shapeBefore = before          // one Undo step with the first point added (none if the card closes empty)
        canvas?.refresh(sh.page)
        shp = ShapeSel(page: sh.page, id: p.id); eqOpen = true
        canvas?.refreshShape()
    }
    /// The open points set's x, y pairs.
    var fitData: [Double] { shpStroke?.kind == "pts" ? shpStroke?.geo?.data ?? [] : [] }

    /// New points (one Undo step); fits and residuals follow.
    func setPoints(_ d: [Double], label: String = "Points edited") {
        guard var p = shpStroke, p.kind == "pts", var g = p.geo else { return }
        g.data = d.allSatisfy({ $0.isFinite }) ? d : d.filter { $0.isFinite }
        if g.data!.count % 2 == 1 { g.data!.removeLast() }
        p.geo = g
        applyShape(p, commit: true, label: label)
    }
    /// Another row in the table: a tick further along than the last point, or the middle of the graph for the first.
    func addRow() {
        let d = fitData
        guard let sh = shp, var A = axesByID(sh.page, openGid)?.geo else { return }
        Shapes.normAxes(&A)
        if d.count >= 2 { addPoint(d[d.count - 2] + Shapes.xStep(A), d[d.count - 1]); return }
        addPoint(Plots.nearTick((A.xmin! + A.xmax!) / 2, Shapes.xStep(A)), Plots.nearTick((A.ymin! + A.ymax!) / 2, A.ystep ?? 1))
    }
    func addPoint(_ x: Double, _ y: Double) { setPoints(fitData + [x, y], label: "Point added") }
    func editPoint(_ k: Int, x: Double? = nil, y: Double? = nil) {
        var d = fitData
        guard k * 2 + 1 < d.count else { return }
        if let x { d[k * 2] = x }; if let y { d[k * 2 + 1] = y }
        setPoints(d)
    }
    func removePoint(_ k: Int) {
        var d = fitData
        guard k * 2 + 1 < d.count else { return }
        d.removeSubrange(k * 2...k * 2 + 1)
        setPoints(d, label: "Point removed")
    }

    /// The points card is open and this spot is on its graph.
    func fitting(_ i: Int, _ x: Double, _ y: Double) -> Bool {
        guard eqOpen, let sh = shp, sh.page == i, let p = shpStroke, p.kind == "pts", var g = axesByID(i, p.geo?.gid)?.geo else { return false }
        Shapes.normAxes(&g)
        let b = Shapes.box("axes", g)
        return x >= b[0] && x <= b[2] && y >= b[1] && y <= b[3]
    }
    /// A tap (Pencil or finger) on the open points set's graph drops a point there (graph units, snapped to half a tick when
    /// close). True when the tap was used.
    func fitDot(_ i: Int, _ s: Stroke) -> Bool {
        guard eqOpen, let sh = shp, sh.page == i, let p = shpStroke, p.kind == "pts", let gid = p.geo?.gid,
              let A0 = axesByID(i, gid)?.geo, s.pts.count >= 3 else { return false }
        let b = Geo.ptsBox(s.pts)
        guard b[2] - b[0] < 6 / max(1, unit(i)), b[3] - b[1] < 6 / max(1, unit(i)) else { return false }      // a tap, not writing
        var A = A0; Shapes.normAxes(&A)
        let m = Shapes.AxMap(g: A), cx = (b[0] + b[2]) / 2, cy = (b[1] + b[3]) / 2
        guard m.sx != 0, m.sy != 0 else { return false }
        var X = A.xmin! + (cx - A.ox!) / m.sx, Y = A.ymin! + (cy - A.oy!) / m.sy
        guard X >= A.xmin!, X <= A.xmax!, Y >= A.ymin!, Y <= A.ymax! else { return false }
        X = Plots.nearTick(X, Shapes.xStep(A)); Y = Plots.nearTick(Y, A.ystep ?? 1)
        addPoint(X, Y)
        return true
    }

    /// The fit for the open points set: changes the fit, or adds a fitted curve the first time.
    func setFit(_ kind: String) {
        guard let sh = shp, let p = shpStroke, p.kind == "pts", let gid = p.geo?.gid, let A = axesByID(sh.page, gid)?.geo else { return }
        finishShape()
        let i = sh.page, before = snap(i)
        if let c = fitCurve(i, src: p.id), let k = nb.pages[i].strokes.firstIndex(where: { $0.id == c.id }) {
            nb.pages[i].strokes[k].geo?.fit = kind
        } else {
            var c = Stroke(); c.tool = "pen"; c.color = "#007aff"; c.w = max(1.6, t.pen.w) / unit(i); c.kind = "plot"; c.shape = true; c.closed = false; c.orig = "plot"
            var g = ShapeGeo(); g.tpl = "custom"; g.expr = "x"; g.gid = gid; g.fit = kind; g.src = p.id
            t.graph.applyCurve(&g)
            c.geo = g; c.pts = [0, 0, 0.5]
            c = Plots.place(c, on: A)
            nb.pages[i].strokes.append(c)
        }
        nb.pages[i].strokes = Plots.refit(nb.pages[i].strokes, gid: gid)
        push(i, before, "Fit")
        canvas?.refresh(i); canvas?.refreshShape()
        objectWillChange.send()
    }
    var openFitCurve: Stroke? { guard let sh = shp, let p = shpStroke, p.kind == "pts" else { return nil }; return fitCurve(sh.page, src: p.id) }
    /// Changes the fitted curve's settings (equation shown, drawn past the points).
    func fitCurveSet(_ f: (inout ShapeGeo) -> Void) {
        guard let sh = shp, let c = openFitCurve, let k = nb.pages[sh.page].strokes.firstIndex(where: { $0.id == c.id }) else { return }
        finishShape()
        let before = snap(sh.page)
        var g = c.geo ?? ShapeGeo(); f(&g)
        nb.pages[sh.page].strokes[k].geo = g
        nb.pages[sh.page].strokes = Plots.refit(nb.pages[sh.page].strokes, gid: g.gid)
        push(sh.page, before, "Fit edited")
        canvas?.refresh(sh.page); objectWillChange.send()
    }
    func residuals(_ on: Bool) {
        guard var p = shpStroke, p.kind == "pts" else { return }
        p.geo?.res = on ? true : nil
        applyShape(p, commit: true, label: on ? "Residuals shown" : "Residuals hidden")
    }
    /// y for an x, on the fit.
    func predict(_ x: Double) -> Double? {
        guard let g = openFitCurve?.geo, g.r2 != nil else { return nil }
        let y = Plots.fn(g)(x)
        return y.isFinite ? y : nil
    }
    func copyFitEquation() {
        guard let g = openFitCurve?.geo else { return }
        UIPasteboard.general.string = "y = " + Plots.pretty(Plots.text(g))
        UIState.shared.say("Equation copied")
    }
    /// The fit becomes an ordinary curve: it stays as it is when the points change.
    func keepFit() {
        guard let sh = shp, let c = openFitCurve, c.geo?.r2 != nil, let k = nb.pages[sh.page].strokes.firstIndex(where: { $0.id == c.id }) else { return }
        finishShape()
        let before = snap(sh.page)
        nb.pages[sh.page].strokes[k].geo = c.geo.map(Plots.unfit)
        nb.pages[sh.page].strokes = Plots.refit(nb.pages[sh.page].strokes, gid: c.geo?.gid)       // (its residual lines go)
        push(sh.page, before, "Kept the curve")
        canvas?.refresh(sh.page)
        shp = ShapeSel(page: sh.page, id: c.id); eqOpen = true
        canvas?.refreshShape()
    }

    // MARK: importing points
    /// Points from text (pasted, or a CSV's contents). Returns how many were read.
    @discardableResult func importPoints(_ text: String, replace: Bool) -> Int {
        let ps = Fits.points(fromText: text)
        guard !ps.isEmpty else { UIState.shared.say("No points found"); return 0 }
        setPoints((replace ? [] : fitData) + ps.flatMap { [$0.0, $0.1] }, label: "Points imported")
        checkFitRoom()
        return ps.count
    }
    func importPoints(from url: URL) {
        let a = url.startAccessingSecurityScopedResource(); defer { if a { url.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: url), let t = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else {
            UIState.shared.say("Couldn't read that file"); return
        }
        let n = importPoints(t, replace: fitData.isEmpty)
        if n > 0 { fitImported = (url.lastPathComponent, n) }
    }
    /// When points run past the graph: the ranges that would fit them all (nice round numbers).
    func fitRoom() -> (xmin: Double, xmax: Double, ymin: Double, ymax: Double)? {
        guard let sh = shp, let gid = openGid, let A0 = axesByID(sh.page, gid)?.geo else { return nil }
        var A = A0; Shapes.normAxes(&A)
        let d = fitData
        guard d.count >= 2 else { return nil }
        let xs = stride(from: 0, to: d.count - 1, by: 2).map { d[$0] }, ys = stride(from: 1, to: d.count, by: 2).map { d[$0] }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
        guard x0 < A.xmin! || x1 > A.xmax! || y0 < A.ymin! || y1 > A.ymax! else { return nil }
        let x = Shapes.room(x0, x1, in: A.xmin!, A.xmax!), y = Shapes.room(y0, y1, in: A.ymin!, A.ymax!)
        return (x.0, x.1, y.0, y.1)
    }
    func checkFitRoom() { fitResize = fitRoom() != nil }
    /// Stretches the graph's ranges to hold every point (the graph keeps its size on the page).
    func resizeToPoints() {
        guard let sh = shp, let gid = openGid, let ax = axesByID(sh.page, gid), var g = ax.geo, let r = fitRoom() else { fitResize = false; return }
        Shapes.normAxes(&g)
        g.xmin = r.xmin; g.xmax = r.xmax; g.ymin = r.ymin; g.ymax = r.ymax
        g.xstep = Shapes.niceStep((r.xmax - r.xmin) / (g.pix == true ? .pi : 1)); g.ystep = Shapes.niceStep(r.ymax - r.ymin)
        fitResize = false
        applyShape(Shapes.withGeo(ax, g), commit: true, label: "Graph resized")
    }
}
