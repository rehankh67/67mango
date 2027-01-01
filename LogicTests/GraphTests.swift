import XCTest
@testable import SuperiorNotes

/// Graphs: reading equations, where curves are drawn, numbers on the axes, and a graph staying one thing through
/// undo, erasing, copying, booklets and whiteboards.
@MainActor
final class GraphTests: XCTestCase {
    var dir: URL!
    var prefs: GraphPrefs!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("graph-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        prefs = Settings.shared.t.graph; Settings.shared.t.graph = GraphPrefs()
    }
    override func tearDown() async throws { Settings.shared.t.graph = prefs; try? FileManager.default.removeItem(at: dir) }
    func editor(_ fill: (inout Notebook) -> Void) -> EditorController {
        var nb = Notebook(); nb.pages = [Page()]
        fill(&nb)
        let u = dir.appendingPathComponent("G\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "G", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func box(_ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, step: Double = 1) -> ShapeGeo {
        var A = ShapeGeo(); A.ox = 100; A.xe = 500; A.oy = 500; A.ye = 100
        A.xmin = x0; A.xmax = x1; A.ymin = y0; A.ymax = y1; A.xstep = step; A.ystep = step; A.gid = "g"; A.labels = true
        return A
    }
    func axes(_ A: ShapeGeo, id: String = "ax") -> Stroke { var s = Stroke(); s.id = id; s.kind = "axes"; s.shape = true; s.geo = A; s.pts = Shapes.genAxes(A, 0.5); return s }
    func geo(_ e: String) -> ShapeGeo { var g = ShapeGeo(); g.tpl = "custom"; g.expr = e; g.gid = "g"; return g }
    func curve(_ e: String, on A: ShapeGeo, id: String = "c") -> Stroke {
        var s = Stroke(); s.id = id; s.kind = "plot"; s.shape = true; s.w = 2; s.geo = geo(e); s.pts = [0, 0, 0.5]
        return Plots.place(s, on: A)
    }
    func graph(_ e: String = "x") -> EditorController { let A = box(0, 10, 0, 10); return editor { $0.pages[0].strokes = [self.axes(A), self.curve(e, on: A)] } }
    func stroke(_ ed: EditorController, _ id: String) -> Stroke? { ed.nb.pages[0].strokes.first { $0.id == id } }
    func at(_ e: String, _ x: Double, deg: Bool = false) -> Double { Plots.parse(e, deg: deg)?(x) ?? .nan }

    // MARK: equations
    func testEquationsReadAsWritten() {
        XCTAssertEqual(at("sin(x)^(2)", 2), pow(sin(2.0), 2), accuracy: 1e-12, "sin(x)² is (sin x)², not sin(x²)")
        XCTAssertEqual(at("sin^2(x)", 2), pow(sin(2.0), 2), accuracy: 1e-12)
        XCTAssertEqual(at("sin2x", 2), sin(4.0), accuracy: 1e-12)
        XCTAssertEqual(at("sin(x)cos(2x)", 1), sin(1.0) * cos(2.0), accuracy: 1e-12)
        XCTAssertEqual(at("sin⁻¹(x)", 1, deg: true), 90, accuracy: 1e-9)
        XCTAssertEqual(at("2|x-3|", 1), 4, accuracy: 1e-12)
        XCTAssertEqual(at("x^(1/3)", -8), -2, accuracy: 1e-12)
        XCTAssertEqual(at("-x^2", 3), -9, accuracy: 1e-12)
        XCTAssertEqual(at("y = 6 ÷ 2x", 2), 6, accuracy: 1e-12)
        for bad in ["sin", "|x", "1.2.3", "x^", "()", "2x+"] { XCTAssertNil(Plots.parse(bad), bad) }
    }
    func testEquationTextKeepsSmallNumbers() {
        var g = ShapeGeo(); g.tpl = "quad"; g.a = 0.004; g.b = -1; g.c = 0
        XCTAssertEqual(Plots.text(g), "0.004x² − x")
        XCTAssertEqual(at(Plots.typed(g), 10), Plots.fn(g)(10), accuracy: 1e-9, "the keypad gets the same curve")
        XCTAssertEqual(Plots.pretty("x^25+0.5*x^(2)"), "x^25+0.5x²")
        XCTAssertEqual(Plots.tidy(0.00043217), 0.0004322, accuracy: 1e-12)
    }
    func testCurvesReachTheirEndsAndBreakWhereTheyShould() {
        let half = Geo.ptsBox(Plots.gen(geo("sqrt(4-x^2)"), box(0, 7, 0, 5), 0.5))
        XCTAssertEqual(half[3], 500, accuracy: 0.5, "a half circle comes down to the axis")
        let ln = Geo.ptsBox(Plots.gen(geo("ln(x)"), box(0, 10, -10, 10), 0.5))
        XCTAssertEqual(ln[3], 500, accuracy: 0.5, "ln x runs off the bottom")
        let P = Plots.gen(geo("0.1/(x-0.013)"), box(-5, 5, -5, 5), 0.5), b = Geo.ptsBox(P)
        XCTAssertEqual(b[1], 100, accuracy: 0.5); XCTAssertEqual(b[3], 500, accuracy: 0.5)
        var i = 3
        while i < P.count { if P[i + 2] >= 0 { XCTAssertFalse((P[i + 1] - 300) * (P[i - 2] - 300) < -400, "no line through the asymptote") }; i += 3 }
        var g = geo("x"); g.x0 = 0; g.x1 = 3
        XCTAssertEqual(Plots.gen(g, box(5, 10, 0, 10), 0.5).count, 3, "a stretch the graph no longer shows isn't drawn beside it")
    }

    // MARK: axes
    func testTicksAndNumbers() {
        XCTAssertEqual(Shapes.fmtPi(0.1 * .pi), "π/10"); XCTAssertEqual(Shapes.fmtPi(0.2 * .pi), "π/5"); XCTAssertEqual(Shapes.fmtPi(-.pi), "-π")
        let m: (String, Double, Bool) -> (w: Double, h: Double) = { t, s, _ in (Double(t.count) * s * 0.6, s * 1.2) }
        XCTAssertTrue(Shapes.labels(box(5, 15, 2, 9), measure: m).map(\.text).contains("5"), "axes that don't start at 0 say where they start")
        for A in [box(0, 1000, 0, 1000), box(-10, 10, -10, 10), box(0, 0.01, 0, 0.002, step: 0.001), box(-3, 97, -0.5, 0.5, step: 0.1)] {
            let L = Shapes.labels(A, measure: m).map { l -> CGRect in let z = m(l.text, l.size, l.italic); return CGRect(x: l.x, y: l.y, width: z.w, height: z.h).insetBy(dx: 0.2, dy: 0.2) }
            XCTAssertGreaterThan(L.count, 4)
            for i in L.indices { for j in L.indices where j > i { XCTAssertFalse(L[i].intersects(L[j]), "numbers don't overlap") } }
            XCTAssertLessThan(Shapes.gridLines(A).count, 420); XCTAssertGreaterThan(Shapes.gridLines(A).count, 4, "0 to 1000 in ones used to have no ticks at all")
        }
        var A = box(0, 10, 0, 10, step: 100); Shapes.suitSteps(&A)
        XCTAssertEqual(A.xstep, 1, "a step left over from a bigger graph doesn't leave this one without ticks")
        A = box(0, 2 * .pi, 0, 5, step: 0.5); A.pix = true
        XCTAssertEqual(Shapes.axisGrid(A).gx, 100, accuracy: 1e-6, "snapping counts in π too")
    }
    func testHandlesNeverFlipOrCollapseTheGraph() {
        let s = axes(box(0, 10, 0, 10))
        let g = Shapes.moveHandle(s, "x", 20, 300, gr: nil)
        XCTAssertGreaterThanOrEqual(g.xe! - g.ox!, 24)
        XCTAssertGreaterThanOrEqual(Shapes.moveHandle(s, "y", 300, 900, gr: nil).oy! - Shapes.moveHandle(s, "y", 300, 900, gr: nil).ye!, 24)
    }
    func testTypedRangesAlwaysTake() {
        let ed = graph(), ap = AxisPanel(ed: ed)
        ed.shp = ShapeSel(page: 0, id: "ax"); ed.eqOpen = true
        ap.edit(true) { $0.xmin = 20 }                       // past the other end: it comes along
        XCTAssertEqual(stroke(ed, "ax")?.geo?.xmin, 20); XCTAssertEqual(stroke(ed, "ax")?.geo?.xmax, 30)
        ap.edit(true) { $0.xmin = 0 }
        ap.edit(true) { $0.xmax = 1000 }
        let A = stroke(ed, "ax")!.geo!
        XCTAssertEqual(A.xmax, 1000)
        XCTAssertEqual(A.oy! - A.ye!, 400, accuracy: 1, "a long x range doesn't squash the graph to a sliver")
        XCTAssertEqual(A.xstep!, 100, accuracy: 1e-9, "its ticks suit it")
        XCTAssertLessThanOrEqual(A.xe!, 800)
    }
    func testAddingAnEquationWhereYEqualsXIsntVisible() {
        let ed = editor { $0.pages[0].strokes = [self.axes(self.box(0, 10, 20, 30))] }
        ed.shp = ShapeSel(page: 0, id: "ax"); ed.eqOpen = true
        AxisPanel(ed: ed).addEquation(ed.shpStroke!.geo!)
        XCTAssertEqual(ed.shpStroke?.kind, "plot"); XCTAssertGreaterThan(ed.shpStroke?.count ?? 0, 1, "it used to do nothing")
    }

    // MARK: one graph, one thing
    func testDeletingAGraphTakesItsCurvesAndUndoBringsAllBack() {
        let ed = graph()
        ed.shp = ShapeSel(page: 0, id: "ax"); ed.shapeAction("del")
        XCTAssertTrue(ed.nb.pages[0].strokes.isEmpty)
        ed.undo()
        XCTAssertEqual(ed.nb.pages[0].strokes.map(\.id), ["ax", "c"])
    }
    func testSelectingAxesTakesTheWholeGraphAndErasedAxesLeaveInk() {
        let p = graph().nb.pages[0]
        XCTAssertEqual(EditorController.widen(p, ["ax"], []).0, ["ax", "c"])
        let left = Plots.settle([p.strokes[1]])
        XCTAssertEqual(left.count, 1); XCTAssertNil(left[0].kind, "a curve without its graph is plain ink"); XCTAssertEqual(left[0].pts, p.strokes[1].pts)
    }
    func testPrecisionEraserKeepsTheEquation() {
        let ed = graph()
        let bits = Geo.cutCircle(stroke(ed, "c")!, 300, 300, 20)
        let kept = Plots.keep(bits, of: stroke(ed, "c")!, on: stroke(ed, "ax")!.geo)
        XCTAssertEqual(kept.count, 2)
        XCTAssertTrue(kept.allSatisfy { $0.kind == "plot" && $0.geo?.expr == "x" })
        XCTAssertEqual(kept[0].geo?.x1 ?? 0, 5 - 20 / (40 * 2.0.squareRoot()), accuracy: 0.05); XCTAssertEqual(kept[1].geo?.x1 ?? 0, 10, accuracy: 0.01)
    }
    func testAnUnfinishedEquationIsOneUndoStep() {
        let ed = graph()
        ed.shp = ShapeSel(page: 0, id: "c"); ed.eqOpen = true
        let card = CurvePanel(ed: ed), n = ed.undoN
        card.startTyping(ed.shpStroke!.geo!)
        XCTAssertEqual(ed.undoN, n, "opening the keypad changes nothing")
        for e in ["2", "2*x", "2*x+1"] { card.preview(e) }
        ed.closeShape()                                     // tapped somewhere else
        XCTAssertEqual(ed.undoN, n + 1); XCTAssertNil(ed.shapeBefore)
        XCTAssertEqual(stroke(ed, "c")?.geo?.expr, "2*x+1")
        ed.undo(); XCTAssertEqual(stroke(ed, "c")?.geo?.expr, "x")
    }
    func testPointsCard() {
        let ed = graph()
        ed.shp = ShapeSel(page: 0, id: "ax"); ed.eqOpen = true
        let n = ed.undoN
        ed.openFit(); XCTAssertTrue(ed.fitting(0, 300, 300)); XCTAssertFalse(ed.fitting(0, 700, 700))
        ed.closeShape()
        XCTAssertEqual(ed.undoN, n, "opened and closed: no Undo step"); XCTAssertFalse(ed.nb.pages[0].strokes.contains { $0.kind == "pts" })
        ed.shp = ShapeSel(page: 0, id: "ax"); ed.openFit()
        for (x, y) in [(1.0, -1.0), (2, 2), (3, 5), (4, 8)] { ed.addPoint(x, y) }
        XCTAssertEqual(ed.undoN, n + 4)
        ed.setFit("exp")
        XCTAssertEqual(ed.openFitCurve?.count, 1, "no fit, no line (it used to draw y = x)")
        ed.setFit("lin"); ed.residuals(true)
        XCTAssertNotNil(ed.shpStroke?.geo?.kp)
        // typing over the fit makes it an ordinary curve instead of being put back at once
        let fit = ed.openFitCurve!.id
        ed.openShape(fit)
        CurvePanel(ed: ed).preview("x^2"); ed.closeShape()
        XCTAssertEqual(stroke(ed, fit)?.geo?.expr, "x^2"); XCTAssertNil(stroke(ed, fit)?.geo?.fit)
        XCTAssertNil(ed.nb.pages[0].strokes.first { $0.kind == "pts" }?.geo?.kp, "and the lines from the points to the old fit go")
    }
    func testCopiesOfAFitFollowTheirOwnPoints() {
        let ed = graph()
        ed.shp = ShapeSel(page: 0, id: "ax"); ed.openFit()
        for (x, y) in [(1.0, 1.0), (2, 2), (3, 3)] { ed.addPoint(x, y) }
        ed.setFit("lin")
        let c = Plots.copies(ed.nb.pages[0].strokes)
        let pts = c.first { $0.kind == "pts" }!, fit = c.first { $0.geo?.fit != nil }!
        XCTAssertEqual(fit.geo?.src, pts.id)
        XCTAssertNotEqual(pts.id, ed.shpStroke?.id)
    }
    func testFitsFarFromZeroAndWithManyWaves() {
        let yr = (0...20).map { 2000.0 + Double($0) }, y = yr.map { 0.3 * ($0 - 2010) * ($0 - 2010) + 2 * ($0 - 2000) + 5 }
        for k in ["quad", "cubic"] {
            let r = Fits.fit(k, yr, y)
            XCTAssertNotNil(r, k)
            XCTAssertEqual(at(r?.expr ?? "", 2010), 25, accuracy: 0.1, "the equation goes through the points: \(r?.expr ?? "")")
        }
        let x = (0...100).map { Double($0) * 0.1 }, s = Fits.fit("sin", x, x.map { 2 * sin(12.7 * $0) })
        XCTAssertGreaterThan(s?.r2 ?? 0, 0.999)
        let r = Shapes.room(2000, 2020, in: 0, 10)
        XCTAssertEqual(r.0, 2000); XCTAssertEqual(r.1, 2020)
    }

    // MARK: booklets and whiteboards
    func testGraphsAreSizedForTheirPage() {
        let A = box(0, 10, 0, 10), two = Plots.sized([axes(A), curve("x", on: A)], unit: 2)
        XCTAssertEqual(two[0].geo?.u, 2); XCTAssertEqual(two[1].geo?.u, 2)
        let m: (String, Double, Bool) -> (w: Double, h: Double) = { t, s, _ in (Double(t.count) * s * 0.6, s * 1.2) }
        XCTAssertEqual(Shapes.labels(two[0].geo!, measure: m).first?.size ?? 0, 5.5, accuracy: 1e-9, "numbers half the size on a booklet page")
        XCTAssertNil(Plots.sized(two, unit: 1)[0].geo?.u)
    }
    func testBookletSplitAndJoinKeepGraphsWhole() {
        var A = box(0, 10, 0, 10); A.ox = 150; A.xe = 390; A.oy = 400; A.ye = 200        // right up to the fold: its equation reaches over it
        var c = curve("x", on: A); c.geo?.eqLabel = true; c = Plots.place(c, on: A)
        var p = Page.booklet(1035); p.strokes = [axes(A), c]
        guard let (L, R) = EditorController.splitBooklet(p) else { return XCTFail("no split") }
        XCTAssertEqual(L.strokes.map(\.kind), ["axes", "plot"], "the graph isn't cut up at the fold"); XCTAssertTrue(R.strokes.isEmpty)
        // the same graph on both halves: two graphs, each with its own curve
        guard let J = EditorController.joinBooklet(L, L) else { return XCTFail("no join") }
        let gids = J.strokes.filter { $0.kind == "axes" }.compactMap { $0.geo?.gid }
        XCTAssertEqual(Set(gids).count, 2)
        for g in gids { XCTAssertEqual(J.strokes.filter { $0.kind == "plot" && $0.geo?.gid == g }.count, 1) }
    }
    func testOldGraphsStillLoad() throws {
        let old = #"{"ox":100,"oy":500,"xe":500,"ye":100,"xmin":0,"xmax":10,"ymin":0,"ymax":10,"xstep":1,"ystep":1,"gid":"g","labels":true}"#
        let g = try JSONDecoder().decode(ShapeGeo.self, from: Data(old.utf8))
        XCTAssertNil(g.u); XCTAssertEqual(g.xmax, 10)
    }
}
