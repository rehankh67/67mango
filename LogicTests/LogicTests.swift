import XCTest
@testable import SuperiorNotes

/// Checks the app's rules directly (no tapping): erasing, undo, pages and comments, shapes and graphs,
/// files, settings — plus time budgets for the hot paths so nothing quietly burns CPU (lag, battery).
@MainActor
final class LogicTests: XCTestCase {
    var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        Settings.shared.t.er = EraserCfg()
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    // MARK: helpers
    func editor(pages: Int = 3, _ fill: ((inout Notebook) -> Void)? = nil) -> EditorController {
        var nb = Notebook(); nb.pages = (0..<pages).map { _ in Page() }
        fill?(&nb)
        let u = dir.appendingPathComponent("N\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        let it = Item(id: u.lastPathComponent, type: .notebook, name: "N", parent: nil, url: u, created: Date(), modified: Date())
        return EditorController(item: it)
    }
    func line(_ pts: [(Double, Double)], w: Double = 2, tool: String = "pen") -> Stroke {
        var s = Stroke(); s.tool = tool; s.w = w; s.pts = pts.flatMap { [$0.0, $0.1, 0.5] }; return s
    }
    func scribble(_ cx: Double, _ cy: Double, n: Int = 400) -> Stroke {
        var p: [(Double, Double)] = []
        for k in 0..<n {
            let a: Double = Double(k) * 0.37, b: Double = Double(k) * 0.11
            let x: Double = cx + 150.0 * sin(a), y: Double = cy + 80.0 * sin(b)
            p.append((x, y))
        }
        return line(p)
    }
    func ms(_ f: () -> Void) -> Double { let t = CFAbsoluteTimeGetCurrent(); f(); return (CFAbsoluteTimeGetCurrent() - t) * 1000 }

    // MARK: eraser
    func testStrokeEraserRemovesWholeScribble() {
        let ed = editor()
        ed.commit(scribble(400, 400), page: 0)
        Settings.shared.t.er.mode = "stroke"
        ed.eraseBegin(); ed.eraseAt(0, 400, 400); ed.eraseEnd()
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 0)
    }
    func testFastSwipeDoesNotSkipStrokes() {
        let ed = editor()
        for x in stride(from: 100.0, through: 700, by: 60) { ed.commit(line([(x, 300), (x, 700)]), page: 0) }
        Settings.shared.t.er.mode = "stroke"
        ed.eraseBegin(); ed.eraseAt(0, 50, 500); ed.eraseAt(0, 760, 500); ed.eraseEnd()   // one big jump
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 0)
    }
    func testPrecisionEraserSplits() {
        let ed = editor()
        var hp: [(Double, Double)] = []
        for x in stride(from: 100.0, through: 700.0, by: 5.0) { hp.append((x, 400.0)) }
        ed.commit(line(hp), page: 0)
        Settings.shared.t.er.mode = "precision"; Settings.shared.t.er.r = 10
        ed.eraseBegin(); ed.eraseAt(0, 400, 400); ed.eraseEnd()
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 2)
        ed.undo(); XCTAssertEqual(ed.nb.pages[0].strokes.count, 1)
        ed.redo(); XCTAssertEqual(ed.nb.pages[0].strokes.count, 2)
    }

    // MARK: undo, pages, comments
    func testUndoRedoAndCap() {
        let ed = editor()
        for k in 0..<200 { ed.commit(line([(Double(k), 10), (Double(k), 20)]), page: 0) }
        XCTAssertLessThanOrEqual(ed.undoS.count, 150)
        for _ in 0..<10 { ed.undo() }
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 190)
        for _ in 0..<10 { ed.redo() }
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 200)
    }
    func testCommentsFollowPages() {
        let ed = editor(pages: 3)
        _ = ed.cmNew(2, [100, 100, 200, 140], "#c9a3ff", sid: nil)
        ed.addPage(after: 0)
        XCTAssertEqual(ed.nb.comments.first?.page, 3)
        ed.deletePage(1)
        XCTAssertEqual(ed.nb.comments.first?.page, 2)
        ed.deletePage(2)
        XCTAssertTrue(ed.nb.comments.isEmpty)
        ed.undo()
        XCTAssertEqual(ed.nb.comments.first?.page, 2, "undoing a page delete brings its comment back")
        XCTAssertEqual(ed.nb.pages.count, 3)
    }
    func testMoveSelectionAndUndo() {
        let ed = editor()
        let s = line([(100, 100), (200, 100)]); ed.commit(s, page: 0)
        ed.select(0, [s.id], [])
        guard let sel = ed.sel else { return XCTFail("no selection") }
        let base = ed.nb.pages[0].strokes
        ed.transformSel(dx: 50, dy: 30, scale: 1, from: sel, baseStrokes: base, baseObjs: [], done: false)
        ed.transformSel(dx: 50, dy: 30, scale: 1, from: sel, baseStrokes: base, baseObjs: [], done: true)
        XCTAssertEqual(ed.nb.pages[0].strokes[0].pts[0], 150, accuracy: 0.001)
        ed.undo()
        XCTAssertEqual(ed.nb.pages[0].strokes[0].pts[0], 100, accuracy: 0.001)
    }
    func testEmptyPasteDoesNothing() {
        let ed = editor()
        ed.paste(ClipData(ss: [], ims: [], image: nil))
        XCTAssertTrue(ed.nb.pages[0].strokes.isEmpty)
    }

    // MARK: shapes and graphs
    func testAxesAndCurveFit() {
        let ed = editor()
        let L = line([(200, 500), (200, 630), (200, 760), (380, 760), (560, 760)])
        guard let ax = Shapes.recognize(L.pts, force: true, ctx: ed.shapeCtx(0, L.pts, free: false), xshapes: false) else { return XCTFail("no axes") }
        XCTAssertEqual(ax.0, "axes")
        ed.commit(ed.shapeFrom(L, ax.0, ax.1, page: 0), page: 0)
        var cp: [(Double, Double)] = []
        for k in 0...30 { let x: Double = 215.0 + Double(k) * 8.0; let d: Double = x - 215.0; cp.append((x, 745.0 - 0.004 * d * d)) }
        let cv = line(cp)
        guard let r = Shapes.recognize(cv.pts, force: true, ctx: ed.shapeCtx(0, cv.pts, free: false), xshapes: false) else { return XCTFail("no curve") }
        XCTAssertEqual(r.0, "plot"); XCTAssertEqual(r.1.tpl, "quad")
    }
    func testCurveFollowsAxes() {
        let ed = editor()
        let L = line([(200, 500), (200, 630), (200, 760), (380, 760), (560, 760)])
        let ax0 = Shapes.recognize(L.pts, force: true, ctx: ed.shapeCtx(0, L.pts, free: false), xshapes: false)!
        let axes = ed.shapeFrom(L, ax0.0, ax0.1, page: 0); ed.commit(axes, page: 0)
        var cp: [(Double, Double)] = []
        for k in 0...30 { cp.append((215.0 + Double(k) * 8.0, 700.0 - Double(k))) }
        let cv = line(cp)
        let r = Shapes.recognize(cv.pts, force: true, ctx: ed.shapeCtx(0, cv.pts, free: false), xshapes: false)!
        let plot = ed.shapeFrom(cv, r.0, r.1, page: 0); ed.commit(plot, page: 0)
        let before = ed.nb.pages[0].strokes.first { $0.kind == "plot" }!.pts
        ed.shp = ShapeSel(page: 0, id: axes.id)
        var g = axes.geo!; Shapes.normAxes(&g); g.ymax = g.ymax! * 2
        ed.applyShape(Shapes.withGeo(axes, g), commit: true)
        let after = ed.nb.pages[0].strokes.first { $0.kind == "plot" }!.pts
        XCTAssertNotEqual(before, after, "curve redraws when its axes change")
    }
    /// Drives the graph panels like a finger would — every control, extreme values, live then commit —
    /// rendering the page after each change. Anything that would crash on the iPad crashes here.
    func testGraphPanelsNeverCrash() {
        let ed = editor()
        let L = line([(200, 500), (200, 630), (200, 760), (380, 760), (560, 760)])
        let ax0 = Shapes.recognize(L.pts, force: true, ctx: ed.shapeCtx(0, L.pts, free: false), xshapes: false)!
        let axes = ed.shapeFrom(L, ax0.0, ax0.1, page: 0); ed.commit(axes, page: 0)
        var cp: [(Double, Double)] = []
        for k in 0...30 { cp.append((215.0 + Double(k) * 8.0, 700.0 - Double(k))) }
        let cv = line(cp)
        let r = Shapes.recognize(cv.pts, force: true, ctx: ed.shapeCtx(0, cv.pts, free: false), xshapes: false)!
        let plot = ed.shapeFrom(cv, r.0, r.1, page: 0); ed.commit(plot, page: 0)
        // a real canvas, so the on-screen paths (live layer, tiles, handles) run too
        let canvas = CanvasView(ctrl: ed); canvas.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        ed.canvas = canvas; canvas.rebuild(); canvas.layoutIfNeeded()
        func render() {
            _ = PageRenderer.image(page: ed.nb.pages[0], nb: ed.nb, pkg: ed.pkg, width: 400)
            canvas.refreshShape(); canvas.refreshSel(); canvas.layoutIfNeeded()
            for v in canvas.subviews { v.layer.displayIfNeeded() }
        }
        let vals: [Double] = [1, 2, 5, 10, 33.3, 50, 1000, 0.5, 0, -3, 1e9, .infinity, .nan]
        let ap = AxisPanel(ed: ed)
        for q in ["1", "top", "right", "4", "polar", "1", "4", "polar", "top"] {
            ed.shp = ShapeSel(page: 0, id: axes.id); ed.eqOpen = true
            ap.quad(q); render()
            for v in vals {
                for commit in [false, true] {
                    ap.edit(commit) { $0.setX(v) }; ap.edit(commit) { $0.setY(v) }; ap.edit(commit) { $0.polarR(v) }
                    ap.edit(commit) { $0.xstep = v; $0.ystep = v }; ap.edit(commit) { $0.tstep = v }
                    render()
                }
            }
            for st in AxisPanel.steps + [0.001] { ap.edit(true) { $0.xstep = st; $0.ystep = st } }
            for n in 1...120 { ap.edit(true) { $0.setX(Double(n * 4)) }; ap.edit(true) { $0.setY(Double(n * 4)) } }
            for n in stride(from: 120, through: 1, by: -1) { ap.edit(true) { $0.setX(Double(n)) } }
            render()
            if let a = ed.nb.pages[0].strokes.first(where: { $0.kind == "axes" })?.geo, a.polar != true, let ox = a.ox, let xe = a.xe {
                XCTAssertLessThanOrEqual(max(ox, xe), Double(Ink.PW) + 1, "graph stays on the page")
            }
            ap.edit(true) { $0.arrows = true; $0.labels = true; $0.angles = false; $0.pia = true }; render()
            // the curve on these axes
            guard let pl = ed.nb.pages[0].strokes.first(where: { $0.kind == "plot" }) else { continue }
            ed.shp = ShapeSel(page: 0, id: pl.id)
            let cpn = CurvePanel(ed: ed)
            let A = cpn.axes ?? ShapeGeo(xmin: 0, xmax: 10, ymin: 0, ymax: 10)
            for t in ["lin", "quad", "sin", "cos", "exp", "custom"] {
                cpn.template(t, A); render()
                for k in ["a", "b", "c", "d"] {
                    for v in vals { cpn.set(k, v, commit: false); cpn.set(k, v, commit: true) }
                    for n in -60...60 { cpn.set(k, Double(n) * 0.5, commit: true) }   // holding − / +
                }
                render()
            }
            for t in ["pcirc", "rose", "card", "spiral", "custom"] {
                cpn.polarTemplate(t, abs(A.xmax ?? 5)); render()
                for k in ["a", "b"] { for v in vals { cpn.set(k, v, commit: true) } }
                render()
            }
        }
        ed.shp = ShapeSel(page: 0, id: axes.id)
        for a in ["lockg", "lockr", "lockg", "orig", "x"] { ed.shapeAction(a) }
        render()
        XCTAssertFalse(ed.nb.pages[0].strokes.isEmpty)
    }
    /// Points every ~3 units along a path, like real Pencil input.
    func dense(_ pts: [(Double, Double)]) -> [(Double, Double)] {
        var out = [pts[0]]
        for k in 1..<pts.count {
            let a = pts[k - 1], b = pts[k], n = max(1, Int(hypot(b.0 - a.0, b.1 - a.1) / 3))
            for j in 1...n { let f = Double(j) / Double(n); out.append((a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)) }
        }
        return out
    }
    func testScratchOutErasesWordsNotHandwriting() {
        // a "word": three short strokes
        let ed = editor()
        for k in 0..<3 { let x = 300.0 + Double(k) * 30; ed.commit(line([(x, 400), (x + 10, 430), (x + 20, 400)]), page: 0) }
        var sc: [(Double, Double)] = []
        for k in 0..<9 { sc.append((k % 2 == 0 ? 290 : 385, 405 + Double(k) * 2.5)) }
        let S = line(dense(sc)).pts
        XCTAssertTrue(Geo.isScribble(S, duration: 0.6), "quick back-and-forth is a scratch-out")
        XCTAssertTrue(ed.scribbleErase(S, page: 0))
        XCTAssertTrue(ed.nb.pages[0].strokes.isEmpty, "the word is gone")
        // diagonal scratch-out
        var dg: [(Double, Double)] = []
        for k in 0..<9 { let f = k % 2 == 0 ? 0.0 : 1.0; dg.append((300 + f * 80 + Double(k), 300 + f * 60 - Double(k))) }
        XCTAssertTrue(Geo.isScribble(line(dense(dg)).pts, duration: 0.6))
        // handwriting that zig-zags: "www"
        var w: [(Double, Double)] = []
        for k in 0..<13 { w.append((100 + Double(k) * 12, k % 2 == 0 ? 500 : 530)) }
        // zig-zag letters written on empty paper never erase (the word sits elsewhere)
        let e2 = editor()
        e2.commit(line(dense([(300, 400), (310, 430), (320, 400)])), page: 0)
        XCTAssertFalse(e2.scribbleErase(line(dense(w)).pts, page: 0), "a written w on blank paper erases nothing")
        XCTAssertEqual(e2.nb.pages[0].strokes.count, 1)
    }
    func testExpressionParser() {
        XCTAssertEqual(Plots.parse("x^2+1")?(2) ?? .nan, 5, accuracy: 1e-9)
        XCTAssertEqual(Plots.parse("2x")?(3) ?? .nan, 6, accuracy: 1e-9)
        XCTAssertEqual(Plots.parse("sin(pi/2)")?(0) ?? .nan, 1, accuracy: 1e-9)
        XCTAssertEqual(Plots.parse("3(x+1)(x-2)")?(3) ?? .nan, 12, accuracy: 1e-9)
        XCTAssertNil(Plots.parse("2x+")); XCTAssertNil(Plots.parse("((")); XCTAssertNil(Plots.parse(""))
        var g = ShapeGeo(); g.tpl = "lin"; g.a = .infinity; g.b = .nan
        _ = Plots.text(g)   // must not crash
    }
    func testNothingCrashesOnEmpty() {
        XCTAssertFalse(Geo.hits(Stroke(), 1, 1, 5))
        XCTAssertFalse(Geo.pip([1, 2], 1, 1))
        let ctx = CGContext(data: nil, width: 50, height: 50, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        var p = Stroke(); p.tool = "pencil"; StrokeDraw.draw(p, ctx: ctx, k: 1)
        p.pts = [10, 10, 0.5]; StrokeDraw.draw(p, ctx: ctx, k: 1)
    }

    // MARK: PDF text
    func testHighlightSnapsToWords() {
        let words = [TextWord(s: "hello", x0: 100, y0: 200, x1: 160, y1: 214), TextWord(s: "world", x0: 166, y0: 200, x1: 220, y1: 214), TextWord(s: "next", x0: 100, y0: 230, x1: 140, y1: 244)]
        var s = Stroke(); s.tool = "hl"; s.pts = [110, 207, 0.5, 150, 208, 0.5, 200, 207, 0.5]
        guard let snapped = PDFText.snap(s, words) else { return XCTFail("no snap") }
        XCTAssertEqual(snapped.shape, true)
        XCTAssertEqual(snapped.pts.first!, 99, accuracy: 0.01)   // starts at "hello"
        XCTAssertEqual(snapped.pts[3], 221, accuracy: 0.01)      // ends after "world"
        XCTAssertEqual(PDFText.text(words), "hello world\nnext")
    }

    // MARK: files
    func testRenameOrDeleteOpenNotebookLeavesNoGhost() {
        let lib = Library.shared
        guard let id = lib.newNotebook("Ghost test \(UUID().uuidString.prefix(4))", in: nil, paper: nil), let it = lib.items[id] else { return XCTFail() }
        let ed = EditorController(item: it); UIState.shared.editors.add(ed)
        ed.commit(line([(1, 1), (50, 50)]), page: 0)
        guard let nid = lib.rename(id, to: "Ghost renamed \(UUID().uuidString.prefix(4))") else { return XCTFail("rename failed") }
        ed.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: it.url.path), "no ghost at the old name")
        XCTAssertEqual(NotebookFile.load(lib.items[nid]!.url).pages[0].strokes.count, 1, "unsaved ink moved with the rename")
        let ed2 = EditorController(item: lib.items[nid]!); UIState.shared.editors.add(ed2)
        let u = lib.items[nid]!.url
        lib.delete(nid); ed2.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: u.path), "a deleted notebook doesn't come back")
    }
    func testSettingsSurviveNewFields() throws {
        var t = ToolState(); t.hlText = false; t.pressure = false
        let d = try JSONEncoder().encode(t)
        let back = try JSONDecoder().decode(ToolState.self, from: d)
        XCTAssertEqual(back.hlText, false); XCTAssertEqual(back.pressure, false)
        let old = try JSONDecoder().decode(ToolState.self, from: Data("{\"tool\":\"hl\"}".utf8))   // settings from an older version
        XCTAssertEqual(old.tool, "hl"); XCTAssertTrue(old.pressure)
    }

    // MARK: speed budgets (simulator on a Mac is faster than an iPad, so these are deliberately tight)
    func heavyEditor() -> EditorController {
        editor(pages: 2) { nb in
            for k in 0..<1500 {
                var s = Stroke()
                let y: Double = Double(k % 50) * 18.0 + 40.0, x: Double = Double(k / 50) * 25.0 + 20.0
                var pts: [Double] = []
                for j in 0..<40 { let jj = Double(j); pts.append(x + jj * 0.6); pts.append(y + 4.0 * sin(jj / 3.0)); pts.append(0.5) }
                s.pts = pts
                s.tool = k % 7 == 0 ? "pencil" : (k % 11 == 0 ? "hl" : "pen")
                s.w = s.tool == "hl" ? 20 : 2
                nb.pages[0].strokes.append(s)
            }
        }
    }
    func testEraserIsCheap() {
        let ed = heavyEditor()
        Settings.shared.t.er.mode = "precision"
        ed.eraseBegin()
        let t = ms { for k in 0..<120 { ed.eraseAt(0, 300 + Double(k), 300 + Double(k % 9)) } }
        ed.eraseEnd()
        XCTAssertLessThan(t / 120, 4, "one eraser sample on a full page: \(t / 120) ms")
    }
    func testCommitIsCheap() {
        let ed = heavyEditor()
        let t = ms { for k in 0..<100 { ed.commit(line([(Double(k), 900), (Double(k) + 30, 930)]), page: 0) } }
        XCTAssertLessThan(t / 100, 3, "one stroke commit on a full page: \(t / 100) ms")
    }
    func testPageRenderIsCheap() {
        let ed = heavyEditor()
        _ = PageRenderer.image(page: ed.nb.pages[0], nb: ed.nb, pkg: ed.pkg, width: 800)   // warm up
        let t = ms { _ = PageRenderer.image(page: ed.nb.pages[0], nb: ed.nb, pkg: ed.pkg, width: 800) }
        XCTAssertLessThan(t, 250, "full page with 1500 strokes: \(t) ms")
    }
    func testPencilStrokeIsCheap() {
        let ctx = CGContext(data: nil, width: 800, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        var s = Stroke(); s.tool = "pencil"; s.grade = "HB"; s.w = 2
        var pts: [Double] = []
        for j in 0..<300 { let jj = Double(j); pts.append(100.0 + jj * 2.0); pts.append(400.0 + 60.0 * sin(jj / 9.0)); pts.append(0.3 + Double(j % 10) / 20.0) }
        s.pts = pts
        StrokeDraw.draw(s, ctx: ctx, k: 1)   // warm up (grain tile)
        let t = ms { for _ in 0..<50 { StrokeDraw.draw(s, ctx: ctx, k: 1) } }
        XCTAssertLessThan(t / 50, 2, "300-point pencil stroke: \(t / 50) ms")
    }
    func testSaveIsCheap() {
        let ed = heavyEditor()
        let t = ms { ed.flush() }
        XCTAssertLessThan(t, 250, "saving a 1500-stroke notebook (background autosave; blocks only on close): \(t) ms")
    }
    func testShapeRecognitionIsCheap() {
        let ed = heavyEditor()
        let cv = scribble(400, 400, n: 300)
        let t = ms { for _ in 0..<20 { _ = Shapes.recognize(cv.pts, force: false, ctx: ed.shapeCtx(0, cv.pts, free: false), xshapes: true) } }
        XCTAssertLessThan(t / 20, 6, "hold-to-snap check: \(t / 20) ms")
    }
}
