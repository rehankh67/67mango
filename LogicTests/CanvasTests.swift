import XCTest
@testable import SuperiorNotes

/// Writing and editing on the page: selections, copies, erasing, typing and Undo in the middle of things.
@MainActor
final class CanvasTests: XCTestCase {
    var dir: URL!
    private var kept = ToolState()
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("cv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        kept = Settings.shared.t
        Settings.shared.t.er = EraserCfg()
        Settings.shared.t.tool = "pen"; Settings.shared.t.sel = "stroke"; Settings.shared.t.selSnap = false; Settings.shared.t.text.grid = false
    }
    override func tearDown() async throws { Settings.shared.t = kept; try? FileManager.default.removeItem(at: dir) }

    func editor(_ fill: (inout Notebook) -> Void) -> EditorController {
        var nb = Notebook(); nb.pages = [Page()]; fill(&nb)
        let u = dir.appendingPathComponent("V\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "V", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func line(_ pts: [(Double, Double)], w: Double = 2) -> Stroke { var s = Stroke(); s.w = w; s.pts = pts.flatMap { [$0.0, $0.1, 0.5] }; return s }
    func box(_ x: Double, _ y: Double, group: String? = nil) -> PageObject { var o = PageObject(kind: "image", x: x, y: y, w: 50, h: 50); o.grp = group; return o }
    /// A straight line between two points, as a shape.
    func shape(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Stroke {
        var g = ShapeGeo(); g.x0 = x0; g.y0 = y0; g.x1 = x1; g.y1 = y1
        return Shapes.make(line([(x0, y0), (x1, y1)]), "line", g)
    }

    // MARK: copies
    func testACopiedGroupIsItsOwnGroup() {
        let ed = editor { $0.pages[0].images = [self.box(100, 100, group: "g"), self.box(200, 100, group: "g")] }
        ed.select(0, [], [ed.nb.pages[0].images[0].id])
        XCTAssertEqual(ed.sel?.objects.count, 2)
        let first = ed.sel?.objects ?? []
        ed.dup()
        XCTAssertEqual(ed.nb.pages[0].images.count, 4)
        XCTAssertEqual(ed.sel?.objects.count, 2, "only the copy is picked up")
        XCTAssertTrue(first.isDisjoint(with: ed.sel?.objects ?? first))
    }
    func testArrowsOnCopiesJoinTheCopies() {
        let a = box(100, 100), b = box(400, 300)
        var arrow = shape(0, 0, 1, 1); arrow.geo?.from = a.id; arrow.geo?.to = b.id
        let c = Copies.of([arrow], [a, b])
        XCTAssertEqual(c.0[0].geo?.from, c.1[0].id); XCTAssertEqual(c.0[0].geo?.to, c.1[1].id)
        let alone = Copies.of([arrow], [a])
        XCTAssertNil(alone.0[0].geo?.from); XCTAssertNil(alone.0[0].geo?.to)
        // a duplicated page keeps its arrows once something on it changes
        let ed = editor { $0.pages[0].strokes = [arrow]; $0.pages[0].images = [a, b] }
        ed.dupPage(0)
        ed.commit(line([(10, 10), (40, 40)]), page: 1)
        XCTAssertEqual(ed.nb.pages[1].strokes.filter { $0.geo?.from != nil }.count, 1)
    }
    func testPastingOnAWhiteboardKeepsTheSizeOnScreen() {
        let ed = editor { $0.board = true; $0.pages[0].bs = 8; $0.pages[0].h = 600 }
        ed.paste(ClipData(ss: [line([(0, 0), (80, 0)], w: 2.4)], ims: [], image: nil), at: (0, 400, 300))
        let s = ed.nb.pages[0].strokes[0]
        XCTAssertEqual(s.pts[3] - s.pts[0], 10, accuracy: 1e-6); XCTAssertEqual(s.w, 0.3, accuracy: 1e-6)
    }

    // MARK: selections
    func testUndoDropsTheSelectionAndGivesTheToolBack() {
        let ed = editor { $0.pages[0].strokes = [self.line([(100, 100), (200, 100)])] }
        ed.paste(ClipData(ss: [line([(0, 0), (50, 0)])], ims: [], image: nil))
        XCTAssertEqual(Settings.shared.t.tool, "lasso")
        ed.undo()
        XCTAssertNil(ed.sel); XCTAssertEqual(Settings.shared.t.tool, "pen")
        ed.paste(ClipData(ss: [line([(0, 0), (50, 0)])], ims: [], image: nil))
        ed.delSel()
        XCTAssertEqual(Settings.shared.t.tool, "pen", "deleted: Select was only for this selection")
    }
    func testMovingToAnotherPageIsOneStep() {
        let s = line([(100, 900), (200, 900)])
        let ed = editor { $0.pages = [Page(), Page()]; $0.pages[0].strokes = [s] }
        ed.select(0, [s.id], [])
        guard let sel = ed.sel else { return XCTFail("nothing selected") }
        let from = ed.snap(0)
        ed.transformSel(dx: 0, dy: 300, scale: 1, from: sel, baseStrokes: [s], baseObjs: [], done: true, record: false)
        ed.moveSelection(to: 1, dx: 0, dy: -1057, from: from)
        XCTAssertEqual(ed.nb.pages[1].strokes.first?.pts[1] ?? 0, 143, accuracy: 1e-6)
        ed.undo()
        XCTAssertEqual(ed.nb.pages[0].strokes.first?.pts[1], 900); XCTAssertTrue(ed.nb.pages[1].strokes.isEmpty)
    }
    func testASelectionStaysInReachAndAResizeIsNotAMove() {
        let s = line([(103, 103), (200, 103)])
        let ed = editor { $0.pages[0].strokes = [s] }
        Settings.shared.t.selSnap = true
        ed.select(0, [s.id], [])
        guard let sel = ed.sel else { return XCTFail("nothing selected") }
        ed.transformSel(dx: 0, dy: 0, scale: 1, from: sel, baseStrokes: [s], baseObjs: [], done: true, resize: true)
        XCTAssertEqual(ed.nb.pages[0].strokes[0].pts, s.pts, "at its own size it isn't pulled to the grid")
        Settings.shared.t.selSnap = false
        ed.transformSel(dx: -900, dy: 0, scale: 1, from: sel, baseStrokes: [s], baseObjs: [], done: true)
        XCTAssertGreaterThan(ed.sel?.box[2] ?? 0, 10, "some of it stays on the page")
        var m = s; m.tool = "marker"
        XCTAssertEqual(EditorController.keptOn([100, 100, 200, 110], -900, 0, height: 1035, room: 24, strokes: [m], objs: []).0, -900, "marker may go beside it")
    }
    func testAligningGroupsKeepsThemTogether() {
        let ed = editor { $0.pages[0].images = [self.box(100, 100, group: "g"), self.box(200, 100, group: "g"), self.box(400, 300)] }
        ed.select(0, [], Set(ed.nb.pages[0].images.map(\.id))); ed.alignSel("left")
        XCTAssertEqual(ed.nb.pages[0].images.map(\.x), [100, 200, 100])
    }
    func testSelectedTextTakesAColour() {
        var o = PageObject(kind: "text", x: 100, y: 100, w: 200, h: 30, text: "hello", size: 18, color: "#1d1d1f")
        o.runs = [TextRun(loc: 0, len: 2, c: "#ff0000")]
        let ed = editor { $0.pages[0].images = [o] }
        ed.select(0, [], [o.id])
        XCTAssertTrue(ed.canStyleSel)
        ed.restyleSel(color: "#00aa00", scale: nil)
        XCTAssertEqual(ed.nb.pages[0].images[0].color, "#00aa00"); XCTAssertNil(ed.nb.pages[0].images[0].runs)
        let n = ed.undoS.count
        ed.restyleSel(color: nil, scale: 2)
        XCTAssertEqual(ed.undoS.count, n, "nothing changed, no step")
    }
    func testAResizedStickyKeepsItsMargin() {
        var o = PageObject(kind: "text", x: 0, y: 0, w: 100, h: 62, text: "x", size: 10); o.fill = "#fff3a8"; o.pad = 10
        XCTAssertEqual(Geo.xf(o, { ($0 * 2, $1 * 2) }, sc: 2).pad, 20)
    }

    // MARK: locked things
    func testLockedInkSurvivesScribblingAndThePreciseLasso() {
        var word = line(stride(from: 300.0, through: 360, by: 4).map { ($0, 410 + ($0.truncatingRemainder(dividingBy: 8) == 0 ? 8 : 0)) })
        let P = line((0..<13).flatMap { k -> [(Double, Double)] in
            let a: Double = k % 2 == 0 ? 290 : 372, b: Double = k % 2 == 0 ? 372 : 290, y = 398 + Double(k) * 3
            return (0..<12).map { (a + (b - a) * Double($0) / 12, y) }
        }).pts
        let free = editor { $0.pages[0].strokes = [word] }
        XCTAssertTrue(free.scribbleErase(P, page: 0), "unlocked, it goes")
        word.lk = true
        let ed = editor { $0.pages[0].strokes = [word] }
        XCTAssertFalse(ed.scribbleErase(P, page: 0)); XCTAssertEqual(ed.nb.pages[0].strokes.count, 1)
        Settings.shared.t.sel = "precision"
        ed.finishLasso([250, 300, 330, 300, 330, 500, 250, 500], page: 0)
        XCTAssertEqual(ed.nb.pages[0].strokes.map(\.id), [word.id], "not cut either")
    }
    func testLockedShapesDontOpen() {
        var s = shape(100, 100, 300, 100); s.lk = true
        let ed = editor { $0.pages[0].strokes = [s] }
        XCTAssertFalse(ed.selectAt(0, 200, 100)); XCTAssertNil(ed.shp)
        ed.unlockAll(0)
        XCTAssertTrue(ed.selectAt(0, 200, 100)); XCTAssertEqual(ed.shp?.id, s.id)
    }

    // MARK: erasing and shapes
    func testPreciseEraserLeavesNoLineBetweenTwoHighlightedLines() {
        var h = Stroke(); h.tool = "hl"; h.w = 10; h.shape = true
        h.pts = [100, 100, 0.5, 500, 100, 0.5, 100, 140, -1, 300, 140, 0.5]
        XCTAssertEqual(Geo.cutCircle(h, 300, 120, 8).first?.id, h.id, "nothing is drawn between the lines, so nothing is cut")
        let end = Geo.cutCircle(h, 500, 100, 10)
        XCTAssertEqual(end.map { $0.pts.count }, [6, 6])
        XCTAssertTrue(end.allSatisfy { s in stride(from: 2, to: s.pts.count, by: 3).allSatisfy { s.pts[$0] >= 0 } })
        XCTAssertEqual(end.first?.pts[3] ?? 0, 490, accuracy: 0.01)
    }
    func testDraggingOneEndOfALineLeavesTheOther() {
        let g = Shapes.moveHandle(shape(100, 100, 200, 100), "a", 100, 105, gr: nil)
        XCTAssertEqual(g.x1, 200); XCTAssertEqual(g.y1, 100)
        XCTAssertEqual(g.y0 ?? 0, 100, accuracy: 1e-6, "nearly level: it settles level")
    }
    func testSmallShapesAndScratchOutsOnAWhiteboard() {
        let P = line((0...10).map { (100 + Double($0), 100.0) }).pts
        XCTAssertEqual(Shapes.recognize(P, force: false, ctx: .init(gr: nil, paperGrid: nil, axes: nil, free: false, unit: 8), xshapes: false)?.0, "line")
        XCTAssertNil(Shapes.recognize(P, force: false, ctx: .init(gr: nil, paperGrid: nil, axes: nil, free: false), xshapes: false)?.0)
        let Z = line((0..<12).flatMap { k in (0..<6).map { j -> (Double, Double) in let f = Double(j) / 6; return ((k % 2 == 0 ? f : 1 - f) * 7 + 100, 100 + Double(k) * 0.5) } }).pts
        XCTAssertNil(Geo.scribbleShape(Z)); XCTAssertNotNil(Geo.scribbleShape(Z, least: 10 / 8))
    }
    func testAHalfDoneShapeEditNeverUndoesLaterWriting() {
        let s = shape(100, 100, 300, 100)
        let ed = editor { $0.pages[0].strokes = [s] }
        ed.shp = ShapeSel(page: 0, id: s.id)
        var n = s; n.color = "#ff0000"
        ed.applyShape(n, commit: false)          // (an equation being typed, a slider held)
        ed.closeShape()                          // the Pencil starts writing
        XCTAssertEqual(ed.undoS.count, 1)
        ed.commit(line([(10, 500), (60, 520)]), page: 0)
        ed.shp = ShapeSel(page: 0, id: s.id); n.color = "#0000ff"
        ed.applyShape(n, commit: true)
        ed.undo()
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 2, "only the recolouring is undone")
        // Undo in the middle of one takes back just that
        n.color = "#00ff00"; ed.applyShape(n, commit: false)
        ed.undo()
        XCTAssertEqual(ed.nb.pages[0].strokes.first?.color, "#ff0000"); XCTAssertNil(ed.shapeBefore)
    }

    // MARK: typing
    func testTypedTextLandsOnItsOwnPage() {
        let ed = editor { $0.pages = [Page(), Page()] }
        let id = ed.nb.pages[1].id
        ed.beginText(1, x: 790, y: 2)
        guard var d = ed.textEditing?.obj else { return XCTFail("no text box") }
        XCTAssertLessThanOrEqual(d.x, 700, "all of it on the page"); XCTAssertGreaterThanOrEqual(d.y, 0)
        d.text = "hi"
        ed.nb.pages.insert(Page(), at: 0)          // someone adds a page above while you type
        ed.endText(d)
        XCTAssertEqual(ed.nb.pages.first { $0.id == id }?.images.count, 1)
        XCTAssertNil(ed.textEditing)
    }
    func testDoubleTappedToolOnlyGoesBackFromItself() {
        let ed = editor { _ in }
        Settings.shared.t.tool = "eraser"; ed.oneShot = "pen"
        Settings.shared.t.tool = "hl"                  // picked from the ring before erasing
        ed.endOneShot()
        XCTAssertEqual(Settings.shared.t.tool, "hl")
        Settings.shared.t.tool = "eraser"; ed.oneShot = "pen"; ed.endOneShot()
        XCTAssertEqual(Settings.shared.t.tool, "pen")
    }
}
