import XCTest
@testable import SuperiorNotes

/// Curve fits, the points card, graph labels and the new shape bar actions.
@MainActor
final class FitTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("fit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    func editor(_ fill: (inout Notebook) -> Void) -> EditorController {
        var nb = Notebook(); nb.pages = [Page()]
        fill(&nb)
        let u = dir.appendingPathComponent("F\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "F", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func axes(_ x0: Double = 0, _ x1: Double = 10, _ y0: Double = 0, _ y1: Double = 10) -> Stroke {
        var A = ShapeGeo(); A.ox = 100; A.xe = 500; A.oy = 500; A.ye = 100
        A.xmin = x0; A.xmax = x1; A.ymin = y0; A.ymax = y1; A.xstep = 1; A.ystep = 1; A.gid = "g"
        var s = Stroke(); s.kind = "axes"; s.shape = true; s.geo = A; s.pts = Shapes.genAxes(A, 0.5); return s
    }
    func eval(_ e: String, _ x: Double) -> Double { Plots.parse(e)?(x) ?? .nan }

    func testLinearAndPolynomialFits() {
        let xs = [1.0, 2, 3, 4, 5], ys = xs.map { 2 * $0 - 1 }
        let r = Fits.fit("lin", xs, ys)!
        XCTAssertEqual(r.r2, 1, accuracy: 1e-9)
        XCTAssertEqual(eval(r.expr, 10), 19, accuracy: 1e-6, r.expr)
        let qy = xs.map { 0.5 * $0 * $0 - 3 * $0 + 2 }
        let q = Fits.fit("quad", xs, qy)!
        XCTAssertEqual(q.r2, 1, accuracy: 1e-9)
        XCTAssertEqual(eval(q.expr, 6), 0.5 * 36 - 18 + 2, accuracy: 1e-4, q.expr)
        let cy = xs.map { $0 * $0 * $0 - $0 }
        XCTAssertEqual(eval(Fits.fit("cubic", xs, cy)!.expr, 2.5), 2.5 * 2.5 * 2.5 - 2.5, accuracy: 1e-3)
        XCTAssertNil(Fits.fit("quad", [1, 2], [1, 2]), "three points needed for a parabola")
    }
    func testCurvedFits() {
        let xs = stride(from: 0.5, through: 6, by: 0.5).map { $0 }
        let e = Fits.fit("exp", xs, xs.map { 3 * exp(0.4 * $0) })!
        XCTAssertGreaterThan(e.r2, 0.9999); XCTAssertEqual(eval(e.expr, 2), 3 * exp(0.8), accuracy: 0.02, e.expr)
        let p = Fits.fit("pow", xs, xs.map { 2 * pow($0, 1.5) })!
        XCTAssertGreaterThan(p.r2, 0.9999); XCTAssertEqual(eval(p.expr, 4), 16, accuracy: 0.05, p.expr)
        let l = Fits.fit("log", xs, xs.map { 1 + 2 * log($0) })!
        XCTAssertGreaterThan(l.r2, 0.9999)
        XCTAssertNil(Fits.fit("exp", [1, 2, 3], [1, -2, 3]), "exponential needs positive y")
        let sx = stride(from: 0.0, through: 12, by: 0.3).map { $0 }
        let s = Fits.fit("sin", sx, sx.map { 2 * sin(1.5 * $0 + 0.3) + 4 })!
        XCTAssertGreaterThan(s.r2, 0.995, s.expr)
        XCTAssertEqual(eval(s.expr, 1), 2 * sin(1.8) + 4, accuracy: 0.15, s.expr)
    }
    func testBestFitAndNumbers() {
        let xs = [0.0, 1, 2, 3, 4, 5, 6], ys = xs.map { $0 * $0 + 1 + (Int($0) % 2 == 0 ? 0.01 : -0.01) }
        XCTAssertEqual(Fits.fit("best", xs, ys)?.kind, "quad")
        XCTAssertEqual(Fits.num(0.000123456), "0.0001235")
        XCTAssertEqual(Fits.num(1234.5678), "1235")
        XCTAssertEqual(Fits.num(-2.5), "-2.5")
        XCTAssertEqual(Fits.polyExpr([1, -3, 0.5]), "0.5*x^(2)-3*x+1")
        XCTAssertEqual(Fits.polyExpr([-2, 1]), "x-2")
        let pts = Fits.points(fromText: "x,y\n1,2\n3\t4\n5 6\nbad\n")
        XCTAssertEqual(pts.count, 3); XCTAssertEqual(pts[2].0, 5); XCTAssertEqual(pts[2].1, 6)
    }
    func testPointsCardFitsAndFollows() {
        let ed = editor { $0.pages[0].strokes = [self.axes()] }
        ed.shp = ShapeSel(page: 0, id: ed.nb.pages[0].strokes[0].id)
        ed.openFit()
        XCTAssertEqual(ed.shpStroke?.kind, "pts")
        for (x, y) in [(1.0, 2.1), (2.0, 3.9), (3.0, 6.0), (4.0, 8.1)] { ed.addPoint(x, y) }
        XCTAssertEqual(ed.fitData.count, 8)
        ed.setFit("lin")
        let c = ed.openFitCurve!
        XCTAssertGreaterThan(c.geo?.r2 ?? 0, 0.99)
        XCTAssertEqual(c.geo?.x0 ?? 0, 1, accuracy: 1e-9); XCTAssertEqual(c.geo?.x1 ?? 0, 4, accuracy: 1e-9)    // over the points
        XCTAssertEqual(ed.predict(5) ?? 0, 10, accuracy: 0.3)
        // moving a point refits
        let r0 = ed.openFitCurve?.geo?.r2 ?? 0
        ed.editPoint(3, y: 9.5)
        XCTAssertLessThan(ed.openFitCurve?.geo?.r2 ?? 1, r0 - 0.01)
        // extend, then residuals
        ed.fitCurveSet { $0.ext = true }
        XCTAssertEqual(ed.openFitCurve?.geo?.x1 ?? 0, 10, accuracy: 1e-9)
        ed.residuals(true)
        XCTAssertEqual(ed.shpStroke?.geo?.kp?.count, 16, "a dashed line per point")
        // points off the graph: it offers to grow
        ed.importPoints("12,30\n", replace: false)
        XCTAssertTrue(ed.fitResize)
        ed.resizeToPoints()
        let A = ed.nb.pages[0].strokes.first { $0.kind == "axes" }!.geo!
        XCTAssertGreaterThanOrEqual(A.xmax!, 12); XCTAssertGreaterThanOrEqual(A.ymax!, 30)
        XCTAssertEqual(A.ox!, 100, accuracy: 1e-9); XCTAssertEqual(A.xe!, 500, accuracy: 1e-9)    // same size on the page
        // keep: an ordinary curve that no longer follows the points
        ed.keepFit()
        XCTAssertNil(ed.shpStroke?.geo?.fit); XCTAssertEqual(ed.shpStroke?.kind, "plot")
        // undo walks back
        ed.undo(); XCTAssertNotNil(ed.nb.pages[0].strokes.first { $0.kind == "plot" }?.geo?.fit)
    }
    func testPencilTapAddsPointOnlyOnItsGraph() {
        let ed = editor { $0.pages[0].strokes = [self.axes()] }
        ed.shp = ShapeSel(page: 0, id: ed.nb.pages[0].strokes[0].id)
        ed.openFit()
        var tap = Stroke(); tap.pts = [300, 300, 0.5, 300.5, 300.4, 0.5]
        XCTAssertTrue(ed.fitDot(0, tap))
        XCTAssertEqual(ed.fitData[0], 5, accuracy: 1e-9); XCTAssertEqual(ed.fitData[1], 5, accuracy: 1e-9)
        var writing = Stroke(); writing.pts = [200, 200, 0.5, 260, 230, 0.5, 300, 210, 0.5]
        XCTAssertFalse(ed.fitDot(0, writing), "writing isn't a tap")
        var outside = Stroke(); outside.pts = [700, 700, 0.5]
        XCTAssertFalse(ed.fitDot(0, outside))
    }
    func testLabelsRideTheLineAndPinAtTheEdge() {
        let A = axes().geo!
        var g = ShapeGeo(); g.tpl = "custom"; g.expr = "x^(2)"; g.gid = "g"; g.eqLabel = true
        var c = Stroke(); c.kind = "plot"; c.geo = g; c.pts = [0, 0, 0.5]
        let up = Plots.place(c, on: A)
        XCTAssertEqual(up.geo?.la?.count, 3)
        XCTAssertEqual(up.geo?.la?[2], 1, "leaves through the top")
        XCTAssertEqual(up.geo?.la?[1] ?? 0, 100, accuracy: 0.5)
        g.expr = "x/2"; c.geo = g
        let flat = Plots.place(c, on: A)
        XCTAssertEqual(flat.geo?.la?[2], 0)
        XCTAssertEqual(flat.geo?.la?[0] ?? 0, 500, accuracy: 0.5, "at its right-hand end")
    }
    func testShapeBarCopyDuplicateArrange() {
        let ed = editor { nb in
            var c = Stroke(); c.kind = "plot"; var g = ShapeGeo(); g.tpl = "custom"; g.expr = "x"; g.gid = "g"; c.geo = g; c.pts = [0, 0, 0.5]
            var e = Stroke(); e.kind = "ellipse"; e.shape = true; var eg = ShapeGeo(); eg.cx = 600; eg.cy = 600; eg.rx = 30; eg.ry = 20; e.geo = eg; e.pts = [570, 600, 0.5, 630, 600, 0.5]
            nb.pages[0].strokes = [self.axes(), c, e]
        }
        let ax = ed.nb.pages[0].strokes[0]
        ed.shp = ShapeSel(page: 0, id: ax.id)
        XCTAssertEqual(ed.shapeClip?.ss.count, 2, "a graph copies with its curves")
        ed.shapeDuplicate()
        let axes = ed.nb.pages[0].strokes.filter { $0.kind == "axes" }
        XCTAssertEqual(axes.count, 2)
        XCTAssertNotEqual(axes[0].geo?.gid, axes[1].geo?.gid, "the copy is its own graph")
        XCTAssertEqual(ed.nb.pages[0].strokes.filter { $0.kind == "plot" }.count, 2)
        let el = ed.nb.pages[0].strokes.first { $0.kind == "ellipse" }!
        ed.clearSel(); ed.shp = ShapeSel(page: 0, id: el.id)
        ed.shapeArrange(front: false)
        XCTAssertEqual(ed.nb.pages[0].strokes.first?.id, el.id)
        ed.shapeRestyle(color: "#ff0000", width: 5, dash: "dash")
        let e2 = ed.nb.pages[0].strokes.first { $0.id == el.id }!
        XCTAssertEqual(e2.color, "#ff0000"); XCTAssertEqual(e2.w, 5); XCTAssertEqual(e2.dash, "dash")
    }
}
