import XCTest
@testable import SuperiorNotes

/// Variables and functions in equations, ticks that set themselves, and the graph panel taking turns at the side.
@MainActor final class GraphPanelTests: XCTestCase {
    var dir: URL!
    var prefs: GraphPrefs!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("gp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        prefs = Settings.shared.t.graph; Settings.shared.t.graph = GraphPrefs()
    }
    override func tearDown() async throws { Settings.shared.t.graph = prefs; try? FileManager.default.removeItem(at: dir) }
    private func editor(_ fill: (inout Notebook) -> Void = { _ in }) -> EditorController {
        var nb = Notebook(); nb.pages = [Page(), Page()]; fill(&nb)
        let u = dir.appendingPathComponent("G\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "G", parent: nil, url: u, created: Date(), modified: Date()))
    }
    private func at(_ e: String, _ x: Double, _ d: [String: String]) -> Double { Plots.parse(e, defs: d)?(x) ?? .nan }
    /// A graph on the first page with curves typed on it.
    private func graph(_ es: [String], _ defs: [GraphDef] = []) -> EditorController {
        let ed = editor { $0.defs = defs.isEmpty ? nil : defs }
        ed.insertGraph()
        for e in es { ed.pickPart(0, ed.panelGraph!.axes); AxisPanel(ed: ed).addEquation(ed.shpStroke!.geo!, e) }
        return ed
    }
    private func curves(_ ed: EditorController) -> [Stroke] { ed.nb.pages[0].strokes.filter { $0.kind == "plot" } }

    // MARK: names
    func testNamesInEquations() {
        let d = ["a": "2", "b": "3a", "f()": "x^(2)+a", "g()": "f(x)+1", "v_0": "5"]
        XCTAssertEqual(at("ax+b", 3, d), 12); XCTAssertEqual(at("f(x+1)", 2, d), 11); XCTAssertEqual(at("2g(1)", 0, d), 8)
        XCTAssertEqual(at("a*sin(x)", 1, d), 2 * sin(1), accuracy: 1e-12); XCTAssertEqual(at("sin(ax)", 1, d), sin(2), accuracy: 1e-12); XCTAssertEqual(at("sin ax", 1, d), sin(2), accuracy: 1e-12)
        XCTAssertEqual(at("v_0x", 2, d), 10); XCTAssertEqual(at("a2", 0, d), 4); XCTAssertEqual(at("e^(x)a", 0, d), 2)
        XCTAssertNil(Plots.parse("kx", defs: d)); XCTAssertNil(Plots.parse("f+1", defs: d), "a function needs its brackets")
        XCTAssertNil(Plots.parse("p", defs: ["p": "q", "q": "p"]), "two that need each other don't hang"); XCTAssertNil(Plots.parse("p", defs: ["p": "x"]))
        XCTAssertEqual(GraphDefs.missing("a*x+k*cos(m)", d), ["k", "m"]); XCTAssertEqual(GraphDefs.names("sinh(x)+exp(x)pi"), [])
        XCTAssertEqual(GraphDefs.used("g(x)", d), ["g()": "f(x)+1", "f()": "x^(2)+a", "a": "2"])
        XCTAssertEqual(GraphDefs.clean("V_0"), "v_0"); for bad in ["x", "y", "e", "ab", "sin", "", "2"] { XCTAssertNil(GraphDefs.clean(bad), bad) }
    }
    func testKeypadKeepsNamesApart() {
        XCTAssertEqual(GraphDefs.join(["a", "sin(", "x", ")"], names: ["a"]), "a*sin(x)", "not asin")
        XCTAssertEqual(MathKeypad.tokens("a*sin(b*x)", names: ["a", "b"]), ["a", "sin(", "b", "x", ")"])
        XCTAssertEqual(MathKeypad.tokens("sinh(x)*2"), ["sinh(", "x", ")", "*", "2"])
        XCTAssertEqual(Plots.pretty("a*sin(b*x)+2*c"), "a sin(bx)+2c")
    }

    // MARK: sliders
    func testASliderMovesEveryCurveThatUsesIt() {
        let ed = graph(["a*x", "x"], [GraphDef(n: "a", e: "1")])
        let was = curves(ed), steps = ed.undoN
        ed.setDef("a", live: true) { $0.e = "2" }; ed.setDef("a", live: true) { $0.e = "-1" }; ed.finishDefs()
        XCTAssertEqual(ed.undoN, steps + 1, "a drag is one step")
        XCTAssertEqual(Plots.fn(curves(ed)[0].geo!)(3), -3); XCTAssertNotEqual(curves(ed)[0].pts, was[0].pts); XCTAssertEqual(curves(ed)[1].pts, was[1].pts)
        ed.undo()
        XCTAssertEqual(ed.defs, [GraphDef(n: "a", e: "1")]); XCTAssertEqual(curves(ed)[0].pts, was[0].pts)
        ed.redo()
        XCTAssertEqual(ed.defs.first?.e, "-1"); XCTAssertEqual(Plots.fn(curves(ed)[0].geo!)(3), -3)
    }
    func testANewLetterBecomesAVariable() {
        let ed = graph(["x"]), steps = ed.undoN
        var g = curves(ed)[0].geo!; g.tpl = "custom"; g.expr = "k*x"
        XCTAssertTrue(ed.reads("k*x", g))
        ed.pickPart(0, curves(ed)[0])
        ed.applyShape(ed.plotStroke(ed.shpStroke!, g, 0), commit: true)
        XCTAssertEqual(ed.defs, [GraphDef(n: "k", e: "1")]); XCTAssertEqual(ed.undoN, steps + 1)
        ed.undo(); XCTAssertTrue(ed.defs.isEmpty); XCTAssertEqual(curves(ed)[0].geo?.expr, "x")
    }
    func testVariablesAreKeptInTheNotebookAndInCopies() throws {
        let ed = graph(["f(x)"], [GraphDef(n: "a", e: "2"), GraphDef(n: "f", e: "a*x", fn: true)])
        let d = try JSONEncoder.sn.encode(ed.nb), nb = try JSONDecoder.sn.decode(Notebook.self, from: d)
        XCTAssertEqual(nb.defs?.count, 2)
        let c = nb.pages[0].strokes.first { $0.kind == "plot" }!
        XCTAssertEqual(Plots.fn(c.geo!)(3), 6, "a curve draws the same without its notebook")
        // pasted into another notebook it brings its names along
        let other = editor { $0.pages[0].strokes = nb.pages[0].strokes }
        other.gatherDefs(); XCTAssertEqual(Set(other.defs.map(\.n)), ["a", "f"])
    }
    func testRenamingAndRemoving() {
        let ed = graph(["a*x"], [GraphDef(n: "a", e: "2"), GraphDef(n: "b", e: "3*a"), GraphDef(n: "c", e: "1")])
        ed.removeDef("a"); XCTAssertEqual(ed.defs.count, 3, "one that's in use stays"); ed.removeDef("c"); XCTAssertEqual(ed.defs.count, 2)
        ed.renameDef("a", to: "b"); XCTAssertEqual(ed.defs.first?.n, "a"); ed.renameDef("a", to: "m")
        XCTAssertEqual(ed.defs.map(\.n), ["m", "b"]); XCTAssertEqual(ed.defs[1].e, "3*m"); XCTAssertEqual(curves(ed)[0].geo?.expr, "m*x"); XCTAssertEqual(Plots.fn(curves(ed)[0].geo!)(2), 4)
        ed.undo(); XCTAssertEqual(curves(ed)[0].geo?.expr, "a*x"); XCTAssertEqual(ed.defs.first?.n, "a")
    }
    func testHiddenCurves() {
        let ed = graph(["x"]), id = curves(ed)[0].id
        ed.hideCurve(0, id); XCTAssertLessThan(curves(ed)[0].count, 2); XCTAssertNil(curves(ed)[0].geo?.la)
        ed.hideCurve(0, id); XCTAssertGreaterThan(curves(ed)[0].count, 2); XCTAssertEqual(curves(ed)[0].geo?.expr, "x")
    }

    // MARK: ticks
    private func box(_ r: Double, side: Double) -> ShapeGeo {
        var A = ShapeGeo(); A.ox = 100; A.xe = 100 + side; A.oy = 100 + side; A.ye = 100; A.xmin = 0; A.xmax = r; A.ymin = 0; A.ymax = r; A.gid = "g"; A.labels = true; A.auto = true; return A
    }
    func testTicksSuitTheSizeAndWhatIsDrawn() {
        XCTAssertEqual(Shapes.autoSteps(box(10, side: 400)).xstep, 1); XCTAssertEqual(Shapes.autoSteps(box(10, side: 200)).xstep, 2); XCTAssertEqual(Shapes.autoSteps(box(10, side: 90)).xstep, 5)
        for r in [0.02, 1, 7, 60, 365, 1000, 40000] as [Double] {
            for side in [80.0, 200, 400, 700] {
                let g = Shapes.autoSteps(box(r, side: side)), n = r / g.xstep!, m = r / g.ystep!
                XCTAssertGreaterThanOrEqual(n, 1.99, "\(r) in \(side)"); XCTAssertLessThan(n, side / 18 + 1); XCTAssertGreaterThanOrEqual(m, 1.99); XCTAssertLessThan(m, side / 18 + 1)
            }
        }
        // a curve that crosses at 2.5 and 7.5 gets ticks there
        var c = ShapeGeo(); c.tpl = "custom"; c.expr = "(x-2.5)(x-7.5)"; c.gid = "g"
        let g = Shapes.autoSteps(box(10, side: 220), curves: [c])
        XCTAssertEqual((2.5 / g.xstep!).truncatingRemainder(dividingBy: 1), 0, accuracy: 1e-9)
    }
    func testTicksFollowTheGraphUnlessSetByHand() {
        let ed = graph(["x"])
        XCTAssertEqual(ed.panelGraph?.axes.geo?.auto, true)
        ed.pickPart(0, ed.panelGraph!.axes)
        let p = AxisPanel(ed: ed)
        p.edit(true) { $0.xmin = 0; $0.xmax = 1000 }
        let st = ed.panelGraph!.axes.geo!.xstep!
        XCTAssertTrue((50...500).contains(st), "\(st)")
        p.step { $0.xstep = 250 }
        XCTAssertNil(ed.panelGraph?.axes.geo?.auto); XCTAssertEqual(ed.panelGraph?.axes.geo?.xstep, 250)
        ed.pickPart(0, ed.panelGraph!.axes); AxisPanel(ed: ed).addEquation(ed.shpStroke!.geo!, "x/2")
        XCTAssertEqual(ed.panelGraph?.axes.geo?.xstep, 250)
        // old graphs keep the steps they have
        XCTAssertFalse(Plots.graphChanged([], [{ var s = Stroke(); s.kind = "axes"; s.geo = ShapeGeo(); return s }()]))
    }

    // MARK: one thing at the side
    func testOneThingAtTheSide() {
        let ed = editor()
        ed.graphSide = true; XCTAssertTrue(ed.sideOpen)
        ed.fly = "index"; XCTAssertFalse(ed.graphSide)
        ed.graphSide = true; XCTAssertNil(ed.fly)
        ed.fly = "tool"; XCTAssertTrue(ed.graphSide, "the pen's options open over the page, not at the side")
        ed.fly = nil; XCTAssertTrue(ed.graphSide, "writing doesn't close it")
    }
}
