import XCTest
import CryptoKit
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

    // MARK: never losing work
    func testVersionsKeptAndRestorable() {
        let ed = editor(pages: 2)
        let first = NotebookFile.versions(ed.pkg)          // made when the notebook was created
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(NotebookFile.loadVersion(first[0])?.pages.count, 2)
        ed.nb.pages[0].strokes.append(line([(10, 10), (100, 100)])); ed.changed(); ed.flush()
        XCTAssertEqual(NotebookFile.versions(ed.pkg).count, 1, "at most one version every 15 minutes")
        XCTAssertTrue(ed.restoreVersion(first[0]))
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 0)
        XCTAssertEqual(NotebookFile.versions(ed.pkg).count, 2, "the state before restoring is kept as a version")
        ed.undo()
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 1, "Undo takes a restore back")
    }
    func testClosedNotebookEditWaitsForPendingSave() {
        var nb = Notebook(); nb.pages = [Page()]
        let u = dir.appendingPathComponent("Q.snote"); try? NotebookFile.create(at: u, nb)
        // a save of an older copy still on its way (an editor that was just closed)
        let stale = NotebookFile.load(u)
        NotebookFile.queue.async { Thread.sleep(forTimeInterval: 0.3); _ = NotebookFile.save(stale, at: u) }
        // Claude's change waits for it, then goes on top instead of being overwritten
        let s = line([(1, 1), (50, 50)])
        XCTAssertTrue(NotebookFile.update(u) { $0.pages[0].strokes.append(s); return true })
        NotebookFile.queue.sync {}
        XCTAssertEqual(NotebookFile.load(u).pages[0].strokes.count, 1)
    }
    func testSecondEditorTakesOverSafely() {
        let e1 = editor(pages: 1)
        UIState.shared.editors.add(e1)
        defer { UIState.shared.editors.remove(e1) }
        e1.nb.pages[0].strokes.append(line([(10, 10), (90, 90)])); e1.changed()
        let it = Item(id: e1.itemID, type: .notebook, name: "N", parent: nil, url: e1.pkg, created: Date(), modified: Date())
        let e2 = EditorController(item: it)
        XCTAssertEqual(e2.nb.pages[0].strokes.count, 1, "the first editor saved before the second read the file")
        XCTAssertTrue(e1.gone); XCTAssertTrue(e1.viewOnly)
    }
    func testOldVersionsThinOut() throws {
        let u = dir.appendingPathComponent("P.snote"), d = u.appendingPathComponent("versions")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let now = Date().timeIntervalSince1970
        for k in 0..<216 { FileManager.default.createFile(atPath: d.appendingPathComponent("\(Int((now - Double(k) * 1200) * 1000))-1.lzfse").path, contents: Data()) }  // every 20 min for 3 days
        NotebookFile.keepDays = 30
        NotebookFile.prune(NotebookFile.versions(u))
        let ages = NotebookFile.versions(u).map { now - $0.date.timeIntervalSince1970 }
        XCTAssertEqual(ages.filter { $0 < 7200 }.count, 6, "everything from the last two hours")
        let hourly = ages.filter { $0 >= 7200 && $0 < 172_800 }.count
        XCTAssertTrue((44...47).contains(hourly), "one an hour for two days: \(hourly)")
        XCTAssertLessThanOrEqual(ages.filter { $0 >= 172_800 }.count, 2, "one a day after that")
    }

    // MARK: graphs
    func axes() -> ShapeGeo {
        var A = ShapeGeo(); A.ox = 100; A.xe = 500; A.oy = 500; A.ye = 100
        A.xmin = -5; A.xmax = 5; A.ymin = -5; A.ymax = 5; A.xstep = 1; A.ystep = 1; A.gid = "g"
        return A
    }
    func testCurvesStopAtTheEdgesAndSkipAsymptotes() {
        let A = axes()
        var g = ShapeGeo(); g.tpl = "custom"; g.expr = "x^2"
        let P = Plots.gen(g, A, 0.5)
        var i = 0
        while i < P.count { XCTAssertTrue((99.99...500.01).contains(P[i]) && (99.99...500.01).contains(P[i + 1])); i += 3 }
        XCTAssertEqual(P[1], 100, accuracy: 0.01, "starts exactly on the top edge")
        XCTAssertEqual(P[P.count - 2], 100, accuracy: 0.01, "ends exactly on the top edge")
        g.expr = "tan(x)"
        let T = Plots.gen(g, A, 0.5)
        i = 3
        while i < T.count { if T[i + 2] >= 0 { XCTAssertLessThan(abs(T[i + 1] - T[i - 2]), 300, "no line through an asymptote") }; i += 3 }
    }
    func testKeyPointsParserAndKeypad() {
        var g = ShapeGeo(); g.tpl = "custom"; g.expr = "x^2 - 1"
        let k = Plots.keyPoints(g, axes())
        for (x, y) in [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0)] {
            XCTAssertTrue(k.contains { abs($0.0 - x) < 1e-3 && abs($0.1 - y) < 1e-3 }, "\(x), \(y) in \(k)")
        }
        XCTAssertEqual(Plots.parse("sin(90)", deg: true)?(0) ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(Plots.parse("asin(1)", deg: true)?(0) ?? 0, 90, accuracy: 1e-9)
        XCTAssertEqual(Plots.parse("2x^(2)3")?(1) ?? 0, 6, accuracy: 1e-9, "x² then 3 is 2·x²·3, not x^23")
        XCTAssertEqual(MathKeypad.tokens("sin(x)^(2)+sqrt(2)"), ["sin(", "x", ")", "^(2)", "+", "sqrt(", "2", ")"])
        XCTAssertEqual(Plots.pretty("x^(2)-sqrt(pi)"), "x²−√(π)")
    }
    func testCurvesFollowGraphOnPage() {
        var p = Page()
        var ax = Stroke(); ax.kind = "axes"; ax.geo = axes()
        var g = ShapeGeo(); g.tpl = "custom"; g.expr = "x"; g.gid = "g"; g.keyPts = true; g.eqLabel = true
        var c = Stroke(); c.kind = "plot"; c.geo = g; c.pts = [0, 0, 0.5]
        p.strokes = [ax, c]
        Tools.replot(&p)
        XCTAssertGreaterThan(p.strokes[1].pts.count, 6)
        XCTAssertNotNil(p.strokes[1].geo?.la, "where the equation goes")
        XCTAssertEqual(p.strokes[1].geo?.kp?.count, 4, "y = x has one key point, (0, 0)")
    }

    func testEraserBackToMyTool() {
        let before = Settings.shared.t
        defer { Settings.shared.t = before }
        let ed = editor(pages: 1)
        Settings.shared.t.tool = "marker"
        ed.runGest("eraser")                       // e.g. the Pencil's double-tap
        XCTAssertEqual(Settings.shared.t.tool, "eraser")
        ed.endOneShot()
        XCTAssertEqual(Settings.shared.t.tool, "eraser", "off by default: the eraser stays")
        Settings.shared.t.er.back = true
        ed.endOneShot()
        XCTAssertEqual(Settings.shared.t.tool, "marker", "on: back to the tool you had after the erase")
    }

    func testScribbleShadesEnclosedArea() {
        // y = 4 - x² over the x axis: a scribble under the arch shades just the arch, from x = -2 to 2
        let A = axes()
        var g = ShapeGeo(); g.tpl = "custom"; g.expr = "4 - x^2"; g.gid = "g"
        var c = Stroke(); c.kind = "plot"; c.geo = g; c.pts = [0, 0, 0.5]
        c = Plots.place(c, on: A)
        var fg = ShapeGeo(); fg.tpl = "fill"; fg.gid = "g"; fg.x0 = 0; fg.y0 = 1
        var f = Stroke(); f.kind = "fill"; f.geo = fg
        f = Plots.placeFill(f, on: A, curves: [c])
        let b = Geo.ptsBox(f.pts), m = Shapes.AxMap(g: A)
        XCTAssertEqual(b[0], m.X(-2), accuracy: 3, "starts where the arch meets the axis")
        XCTAssertEqual(b[2], m.X(2), accuracy: 3, "ends where it meets it again")
        XCTAssertEqual(b[1], m.Y(4), accuracy: 2, "up to the top of the arch")
        XCTAssertEqual(b[3], m.Y(0), accuracy: 0.5, "down to the x axis")
        // seeded above the arch: the area between the arch and the top edge, across the whole graph
        fg.y0 = 4.5; f.geo = fg
        let up = Geo.ptsBox(Plots.placeFill(f, on: A, curves: [c]).pts)
        XCTAssertEqual(up[0], m.X(-5), accuracy: 0.5); XCTAssertEqual(up[2], m.X(5), accuracy: 0.5); XCTAssertEqual(up[1], m.Y(5), accuracy: 0.5)
    }

    func testLocksCoverFoldersAndFollowRenames() {
        XCTAssertEqual(Locks.lockOf("School/ES201", in: ["School"]), "School")
        XCTAssertEqual(Locks.lockOf("School", in: ["School"]), "School")
        XCTAssertNil(Locks.lockOf("Schoolwork", in: ["School"]), "a name that only starts the same isn't inside")
        let before = Settings.shared.t
        defer { Settings.shared.t = before }
        Settings.shared.t.locked = ["A/B"]
        Locks.moved("A", to: "C")
        XCTAssertEqual(Settings.shared.t.locked, ["C/B"])
        XCTAssertTrue(Tools.run("set_settings", ["changes": ["locked": [] as [String]] as [String: Any]]).isError, "Claude can't take a lock off")
    }
    func testTapeTapsOpenAndCoversAnswers() {
        let before = Settings.shared.t
        defer { Settings.shared.t = before }
        let ed = editor(pages: 1)
        var tp = line([(100, 100), (300, 100)], w: 18, tool: "tape")
        tp.cap = "flat"
        var hl = line([(100, 200), (300, 200)], w: 20, tool: "hl"); hl.color = "#ffd60a"
        ed.nb.pages[0].strokes = [hl, tp]
        XCTAssertEqual(ed.tapeAt(0, 200, 104)?.id, tp.id)
        XCTAssertNil(ed.tapeAt(0, 200, 140))
        ed.toggleTape(tp, page: 0); XCTAssertTrue(ed.tapeOpen.contains(tp.id))
        ed.toggleTape(tp, page: 0); XCTAssertFalse(ed.tapeOpen.contains(tp.id))
        XCTAssertNil(ed.tapeAt(0, 200, 200), "highlights aren't covered unless studying")
        Settings.shared.t.tpHide = true; Settings.shared.t.smart = [SmartRule(color: "#FFD60A", label: "Answer")]
        XCTAssertEqual(ed.tapeAt(0, 200, 200)?.id, hl.id, "the Answer colour is covered while studying")
        ed.showAllTape(true); XCTAssertEqual(ed.tapeOpen, [tp.id, hl.id])
    }

    func testLockedNotebookIsEncryptedAtRest() throws {
        let saved = Vault.key
        defer { Vault.key = saved }
        Vault.key = SymmetricKey(size: .bits256)
        var nb = Notebook(); var p = Page(); p.strokes = [line([(10, 10), (90, 90)])]; nb.pages = [p, Page()]
        let u = dir.appendingPathComponent("Secret.snote"); try NotebookFile.create(at: u, nb)
        let img = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { c in UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        let name = try XCTUnwrap(NotebookFile.storeImage(u, img))
        XCTAssertTrue(Vault.sealPackage(u))
        // on disk: nothing readable
        let raw = try Data(contentsOf: u.appendingPathComponent("notebook.json"))
        XCTAssertNil(try? JSONSerialization.jsonObject(with: raw), "the pages file isn't JSON any more")
        XCTAssertNil(UIImage(contentsOfFile: u.appendingPathComponent("images/\(name)").path), "the picture isn't readable as a picture")
        XCTAssertNotNil(NotebookFile.loadVersion(NotebookFile.versions(u)[0]), "versions still open with the key")
        // with the key: everything reads, and saves stay encrypted
        XCTAssertEqual(NotebookFile.load(u).pages[0].strokes.count, 1)
        XCTAssertNotNil(NotebookFile.image(u, name))
        var n2 = NotebookFile.load(u); n2.pages.append(Page())
        XCTAssertTrue(NotebookFile.save(n2, at: u))
        XCTAssertNil(try? JSONSerialization.jsonObject(with: Data(contentsOf: u.appendingPathComponent("notebook.json"))))
        NotebookFile.writeJournal([n2.pages[0]], at: u)
        XCTAssertNil(try? JSONSerialization.jsonObject(with: Data(contentsOf: u.appendingPathComponent("journal.json"))), "the journal is encrypted too")
        // without the key: it won't open, and nothing gets written over it
        Vault.key = nil
        XCTAssertEqual(NotebookFile.read(u).state, .broken)
        XCTAssertFalse(NotebookFile.save(Notebook(), at: u))
        // the key back, and the lock taken off: plain files again
        Vault.key = saved ?? Vault.key
        if Vault.key == nil { return }
    }
    func testUnsealRestoresPlainFiles() throws {
        let saved = Vault.key
        defer { Vault.key = saved }
        Vault.key = SymmetricKey(size: .bits256)
        var nb = Notebook(); nb.pages = [Page(), Page(), Page()]
        let u = dir.appendingPathComponent("Open.snote"); try NotebookFile.create(at: u, nb)
        XCTAssertTrue(Vault.sealPackage(u)); XCTAssertTrue(Vault.isSealed(u))
        XCTAssertTrue(Vault.unsealPackage(u)); XCTAssertFalse(Vault.isSealed(u))
        XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(contentsOf: u.appendingPathComponent("notebook.json"))))
        Vault.key = nil
        XCTAssertEqual(NotebookFile.load(u).pages.count, 3, "opens without any key once unlocked for good")
    }

    // MARK: connector
    func testClosedPageMovesKeepCommentsAndBookmarks() {
        var n = Notebook(); n.pages = [Page(), Page(), Page()]
        n.comments = [Comment(page: 2, y: 5, text: "c")]; n.index = [IndexEntry(page: 1, y: 0, label: "b")]
        var ps = n.pages; let p = ps.remove(at: 2); ps.insert(p, at: 0)
        Tools.reorder(&n, ps)
        XCTAssertEqual(n.comments.first?.page, 0); XCTAssertEqual(n.index.first?.page, 2)
        var q = n.pages; q.remove(at: 0); Tools.reorder(&n, q)
        XCTAssertTrue(n.comments.isEmpty, "a comment on a deleted page goes with it")
        XCTAssertEqual(n.index.first?.page, 1)
    }
    func testSettingsToolChecksTypes() {
        let before = Settings.shared.t
        defer { Settings.shared.t = before }
        let bad = Tools.run("set_settings", ["changes": ["theme": 5] as [String: Any]])
        XCTAssertTrue(bad.isError); XCTAssertEqual(Settings.shared.t.theme, before.theme)
        let ok = Tools.run("set_settings", ["changes": ["pen": ["color": "#123456"] as [String: Any], "pageGap": "roomy"] as [String: Any]])
        XCTAssertFalse(ok.isError, ok.text)
        XCTAssertEqual(Settings.shared.t.pen.color, "#123456"); XCTAssertEqual(Settings.shared.t.pageGap, "roomy")
        XCTAssertEqual(Settings.shared.t.pen.w, before.pen.w, "the rest of the pen is untouched")
        XCTAssertTrue(Tools.run("set_settings", ["changes": ["remoteKey": "x"] as [String: Any]]).isError)
        XCTAssertTrue(Tools.run("get_settings", [:]).text.contains("keepDays"))
        XCTAssertFalse(Tools.run("get_settings", [:]).text.contains("remoteKey"), "the connection key is never shown")
    }
    func testEveryToolHasAGuideEntryAndValidSchema() {
        for t in Tools.all + Tools.more {
            XCTAssertTrue(Tools.guide.contains(t.name) || ["get_strokes", "select_area"].contains(t.name) || t.name.hasPrefix("list_") || t.name.hasPrefix("get_"), "\(t.name) isn't in the guide")
            XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: t.schema), "\(t.name)'s schema isn't JSON")
            for r in t.required { XCTAssertNotNil(t.params[r], "\(t.name) requires \(r) but doesn't describe it") }
        }
        XCTAssertEqual(Set((Tools.all + Tools.more).map(\.name)).count, (Tools.all + Tools.more).count, "tool names are unique")
    }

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

    // MARK: round 8 — whiteboards, reveal card, magnifier rows

    func testBoardFramePaperShapes() {
        var f = BoardFrame(x: 0, y: 0, w: 200)
        XCTAssertEqual(f.paper.w, 612); XCTAssertEqual(f.paper.h, 792)
        XCTAssertEqual(f.h, 200 * 792 / 612, accuracy: 0.001)
        f.land = true; XCTAssertEqual(f.paper.w, 792); XCTAssertLessThan(f.h, f.w)
        f.size = "slide"; XCTAssertEqual(f.paper.w, 720); XCTAssertEqual(f.paper.h, 405)
        f.land = false; XCTAssertEqual(f.paper.w, 405)
        f.size = "a4"; XCTAssertEqual(f.paper.h, 842)
    }

    func testBoardGrowsDownAndUp() {
        var nb = Notebook(); nb.board = true
        var p = Page(); p.h = 600; p.bs = 4; p.strokes = [line([(300, 300), (320, 310), (340, 300)])]; nb.pages = [p]
        nb.comments = [Comment(page: 0, y: 300, box: [290, 290, 350, 320])]
        nb.frames = [BoardFrame(x: 100, y: 100, w: 200)]
        // well away from every edge: nothing
        XCTAssertNil(EditorController.grown(nb, page: 0, box: [300, 300, 340, 310]))
        // getting near the bottom (within a screen and a half): three screens taller, nothing moves, scale stays
        let d = EditorController.grown(nb, page: 0, box: [300, 470, 340, 500])!
        XCTAssertEqual(d.nb.pages[0].height, 1200, accuracy: 0.01)
        XCTAssertEqual(d.nb.pages[0].strokes[0].pts[1], 300, accuracy: 0.01)
        XCTAssertEqual(d.nb.pages[0].bs, 4); XCTAssertEqual(d.f, 1)
        // near the top: taller, everything (comments, frames) shifts down together, by whole dot spacings
        let u = EditorController.grown(nb, page: 0, box: [300, 100, 340, 130])!
        XCTAssertEqual(u.up, 600, accuracy: 0.01)
        XCTAssertEqual(u.up.truncatingRemainder(dividingBy: 8), 0, accuracy: 1e-9)
        XCTAssertEqual(u.nb.pages[0].height, 1200, accuracy: 0.01)
        XCTAssertEqual(u.nb.pages[0].strokes[0].pts[1], 900, accuracy: 0.01)
        XCTAssertEqual(u.nb.comments[0].y, 900, accuracy: 0.01)
        XCTAssertEqual(u.nb.comments[0].box?[1] ?? 0, 890, accuracy: 0.01)
        XCTAssertEqual(u.nb.frames?[0].y ?? 0, 700, accuracy: 0.01)
    }

    func testBoardGrowsSideways() {
        var nb = Notebook(); nb.board = true
        var p = Page(); p.h = 600; p.bs = 4; p.strokes = [line([(100, 300), (120, 310), (790, 300)], w: 2)]; nb.pages = [p]
        nb.frames = [BoardFrame(x: 100, y: 100, w: 200), BoardFrame(x: 100, y: 100, w: 200, page: 1)]
        // right edge: everything fits into 75% of the width, the scale goes up so it looks the same size
        let r = EditorController.grown(nb, page: 0, box: [100, 300, 790, 310])!
        XCTAssertEqual(r.f, 0.75); XCTAssertEqual(r.dx, 0)
        let s = r.nb.pages[0].strokes[0]
        XCTAssertEqual(s.pts[0], 75, accuracy: 0.01); XCTAssertEqual(s.pts[1], 225, accuracy: 0.01)
        XCTAssertEqual(s.w, 1.5, accuracy: 0.01)
        XCTAssertEqual(r.nb.pages[0].bs ?? 0, 16.0 / 3, accuracy: 0.001)
        XCTAssertEqual(r.nb.pages[0].height, 450, accuracy: 0.01)
        XCTAssertEqual(r.nb.frames?[0].w ?? 0, 150, accuracy: 0.01)
        XCTAssertEqual(r.nb.frames?[1].w ?? 0, 200, accuracy: 0.01)       // a frame on another board stays put
        XCTAssertLessThan(Geo.ptsBox(s.pts)[2], 800 * 0.95)
        // left edge: shrinks toward the right by whole (new) dot spacings, so the dots stay under the ink
        let l = EditorController.grown(nb, page: 0, box: [10, 300, 120, 310])!
        let G = 32 / (l.nb.pages[0].bs ?? 1)
        XCTAssertEqual(G, 6, accuracy: 1e-9)
        XCTAssertEqual(l.dx, 198, accuracy: 0.01)
        XCTAssertEqual((l.dx / G).rounded(), l.dx / G, accuracy: 1e-9)
        XCTAssertEqual(l.nb.pages[0].strokes[0].pts[0], 273, accuracy: 0.01)
        XCTAssertEqual(l.nb.frames?[0].x ?? 0, 273, accuracy: 0.01)
    }

    func testBoardDrawingGrowsAndUndoes() {
        let e = editor(pages: 1) { nb in nb.board = true; nb.pages[0].h = 600; nb.pages[0].bs = 4 }
        e.commit(line([(300, 560), (320, 590), (340, 595)]), page: 0)
        XCTAssertEqual(e.nb.pages[0].height, 1200, accuracy: 0.01)
        XCTAssertEqual(e.unit(0), 4)
        e.undo()
        XCTAssertEqual(e.nb.pages[0].height, 600, accuracy: 0.01)
        XCTAssertEqual(e.nb.pages[0].strokes.count, 1)            // one Undo takes back the growth, the stroke stays
    }

    func testNewBoardIsBigAndNamed() {
        let p = Page.board("Plan")
        XCTAssertEqual(p.bs, 8); XCTAssertEqual(p.height, 600, accuracy: 0.01); XCTAssertEqual(p.nm, "Plan")
        // a board's points keep finer steps when saved (its units are 8× bigger on screen)
        var q = p; q.strokes = [line([(100.12345, 200.98765), (110, 210)])]
        let c = q.compact()
        XCTAssertEqual(c.strokes[0].pts[0], 100.12375, accuracy: 0.0007)
        XCTAssertNotEqual(c.strokes[0].pts[0], 100.12)
        var n = Page(); n.strokes = q.strokes
        XCTAssertEqual(n.compact().strokes[0].pts[0], 100.12, accuracy: 1e-9)   // normal pages as before
    }

    func testBoardsAddRenameMoveDelete() {
        let e = editor(pages: 1) { nb in nb.board = true; nb.pages[0] = Page.board("Board 1") }
        e.nb.frames = [BoardFrame(x: 10, y: 10, w: 100)]
        e.addBoard()
        XCTAssertEqual(e.nb.pages.count, 2); XCTAssertEqual(e.curPage, 1)
        XCTAssertEqual(e.boardNames, ["Board 1", "Board 2"])
        e.renameBoard(1, "  Timeline  "); XCTAssertEqual(e.boardNames[1], "Timeline")
        e.renameBoard(1, "   "); XCTAssertEqual(e.boardNames[1], "Timeline")    // a blank name is ignored
        e.nb.frames?.append(BoardFrame(x: 0, y: 0, w: 50, page: 1))
        e.moveBoard(1, -1)
        XCTAssertEqual(e.boardNames, ["Timeline", "Board 1"]); XCTAssertEqual(e.curPage, 0)
        XCTAssertEqual(e.nb.frames?[0].page, 1); XCTAssertEqual(e.nb.frames?[1].page, 0)    // frames go with their board
        e.duplicateBoard(0)
        XCTAssertEqual(e.boardNames, ["Timeline", "Timeline copy", "Board 1"])
        XCTAssertEqual(e.nb.frames?.first { $0.w == 100 }?.page, 2)
        e.deleteBoard(0)
        XCTAssertEqual(e.boardNames, ["Timeline copy", "Board 1"])
        XCTAssertNil(e.nb.frames?.first { $0.w == 50 })                       // its frame went with it
        XCTAssertEqual(e.nb.frames?.first { $0.w == 100 }?.page, 1)
        e.undo(); XCTAssertEqual(e.boardNames, ["Timeline", "Timeline copy", "Board 1"])
        // never deletes the last board
        let one = editor(pages: 1) { nb in nb.board = true }
        one.deleteBoard(0); XCTAssertEqual(one.nb.pages.count, 1)
    }

    func testRevealStopsFollowRows() {
        let e = editor(pages: 1) { nb in
            nb.pages[0].strokes = [self.line([(100, 100), (200, 120)]), self.line([(100, 110), (300, 130)]),
                                   self.line([(100, 200), (200, 220)]), self.line([(100, 300), (200, 320)])]
        }
        let st = e.revealStops(0)
        XCTAssertEqual(st.count, 4)
        XCTAssertEqual(st[0], 165, accuracy: 0.01)               // between the first row (100–130) and the second (200–220)
        XCTAssertEqual(st[1], 260, accuracy: 0.01)
        XCTAssertEqual(st.last!, e.nb.pages[0].height, accuracy: 0.01)
        e.startReveal(); XCTAssertEqual(e.reveal?.y ?? 0, 165, accuracy: 0.01)
        e.nextStep(); XCTAssertEqual(e.reveal?.y ?? 0, 260, accuracy: 0.01)
        e.nextStep(); e.nextStep()
        XCTAssertNil(e.reveal)                                    // all shown on the last page
    }

    func testMagnifierRowsByPaper() {
        let e = editor(pages: 1) { nb in nb.pages[0].paper = "lined" }
        XCTAssertEqual(e.rows(0)?.1, 32)
        e.nb.pages[0].paper = "blank"; XCTAssertNil(e.rows(0))
    }

    // MARK: round 8 — video side window

    func testVideoLinksCarryTheMoment() {
        let yt = URL(string: "https://www.youtube.com/watch?v=abc&t=10s")!
        XCTAssertEqual(VideoLinks.time(yt), 10)
        let at = VideoLinks.at(yt, 754.6)
        XCTAssertEqual(VideoLinks.time(at), 754)
        XCTAssertEqual(URLComponents(url: at, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "t" }.count, 1)
        XCTAssertEqual(VideoLinks.base(at), "https://www.youtube.com/watch?v=abc")
        let mo = URL(string: "https://moodle.rose-hulman.edu/mod/page/view.php?id=5")!
        let m2 = VideoLinks.at(mo, 90)
        XCTAssertEqual(m2.fragment, "t=90"); XCTAssertEqual(VideoLinks.time(m2), 90)
        XCTAssertEqual(VideoLinks.base(m2), mo.absoluteString)
        XCTAssertEqual(VideoLinks.time(URL(string: "https://youtu.be/x?t=1m30s")!), 90)
        XCTAssertEqual(VideoLinks.time(URL(string: "https://youtu.be/x?t=1h2m3s")!), 3723)
        XCTAssertNil(VideoLinks.time(mo))
        XCTAssertEqual(VideoLinks.clock(65), "1:05"); XCTAssertEqual(VideoLinks.clock(3723), "1:02:03")
    }

    func testTranscriptTidy() {
        let c = VideoModel.tidy([Cue(s: 3, t: "b"), Cue(s: 1, t: " a  \n x "), Cue(s: 2, t: "a x"), Cue(s: 4, t: "  ")])
        XCTAssertEqual(c.map(\.t), ["a x", "b"])
        XCTAssertEqual(c.map(\.s), [1, 3])
    }

    func testBlankFrameIsCaught() {
        let black = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { ctx in UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 36)) }
        let real = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
            UIColor.white.setFill(); ctx.fill(CGRect(x: 10, y: 10, width: 30, height: 10))
        }
        XCTAssertTrue(VideoModel.blank(black)); XCTAssertFalse(VideoModel.blank(real))
    }

    func testVideoMomentGoesOnThePage() {
        let e = editor(pages: 1)
        let img = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 90)).image { ctx in UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 90)) }
        e.addVideoMoment(URL(string: "https://youtu.be/x?t=5s")!, label: "▶ 0:05", frame: img)
        let objs = e.nb.pages[0].images
        XCTAssertEqual(objs.count, 2)
        let pic = objs.first { $0.kind == "image" }!, link = objs.first { $0.kind == "text" }!
        XCTAssertEqual(link.link, "https://youtu.be/x?t=5s")
        XCTAssertGreaterThanOrEqual(link.y, pic.y + pic.h)          // the link sits under its frame
        XCTAssertEqual(pic.w / pic.h, 160.0 / 90.0, accuracy: 0.01)
        e.undo()
        XCTAssertEqual(e.nb.pages[0].images.count, 0)               // one Undo takes both
    }

    // MARK: Dec 12 night reports

    func testTapeIsAStraightStrip() {
        let P: [Double] = [10, 10, 0.5, 40, 60, 0.5, 90, 20, 0.5, 120, 15, 0.5]
        XCTAssertEqual(TapeDraw.straight(P), [10, 10, 0.5, 120, 15, 0.5])
        XCTAssertEqual(TapeDraw.straight([1, 2, 0.5]), [1, 2, 0.5])
    }

    func testMarkerScribbleOnlyErasesMarker() {
        let e = editor(pages: 1) { nb in
            nb.pages[0].strokes = [self.line(self.dense([(300, 400), (310, 430), (320, 400)]))]
            var m = self.line(self.dense([(300, 410), (330, 412), (360, 410)]), w: 10, tool: "marker"); m.id = "mk"; nb.pages[0].strokes.append(m)
        }
        var sc: [(Double, Double)] = []
        for k in 0..<13 { sc.append((k % 2 == 0 ? 290 : 372, 398 + Double(k) * 3)) }
        let P = line(dense(sc)).pts
        XCTAssertTrue(e.scribbleErase(P, page: 0, tool: "marker"))
        XCTAssertFalse(e.nb.pages[0].strokes.contains { $0.id == "mk" })
        XCTAssertTrue(e.nb.pages[0].strokes.contains { $0.tool == "pen" })          // the pen writing under it stays
    }

    func testScribbleToolsDefaultAndDecode() throws {
        XCTAssertEqual(ToolState().scribbleTools, ["pen", "pencil", "marker"])
        let d = try JSONEncoder().encode(ToolState())
        var j = try JSONSerialization.jsonObject(with: d) as! [String: Any]
        j.removeValue(forKey: "scribbleTools")              // settings saved by an older build
        let back = try JSONDecoder().decode(ToolState.self, from: JSONSerialization.data(withJSONObject: j))
        XCTAssertEqual(back.scribbleTools, ["pen", "pencil", "marker"])
    }

    // MARK: Dec 16 reports (scribble to erase "never works")
    func testShortUpDownScratchOutOverSmallWordErases() {
        // a two-letter word ("no", 16 tall, ~22 wide) and a tight up-down zigzag over it: about as wide as the
        // letters are tall, which the old size rule (1.5× the letter height) always refused
        let e = editor(pages: 1) { nb in
            nb.pages[0].strokes = [self.line(self.dense([(300, 416), (300, 400), (309, 416), (309, 400)])),
                                   self.line(self.dense([(313, 408), (317, 400), (322, 408), (317, 416), (313, 408)]))]
        }
        var z: [(Double, Double)] = []
        for k in 0..<9 { z.append((298 + Double(k) * 3, k % 2 == 0 ? 398 : 418)) }
        let P = line(dense(z)).pts
        XCTAssertNotNil(Geo.scribbleShape(P))
        XCTAssertTrue(e.scribbleErase(P, page: 0))
        XCTAssertTrue(e.nb.pages[0].strokes.isEmpty, "the word is gone")
    }
    func testOldSavedScribbleToolsGetTheMarkerOnce() throws {
        let d = try JSONEncoder().encode(ToolState())
        var j = try JSONSerialization.jsonObject(with: d) as! [String: Any]
        j["scribbleTools"] = ["pencil", "pen"]; j.removeValue(forKey: "scribbleMarkerAdded")   // saved before the marker was a default
        let back = try JSONDecoder().decode(ToolState.self, from: JSONSerialization.data(withJSONObject: j))
        XCTAssertTrue(back.scribbleTools.contains("marker"))
        XCTAssertTrue(back.scribbleMarkerAdded)
        j["scribbleTools"] = ["pen"]; j["scribbleMarkerAdded"] = true                           // turned off since: stays off
        let again = try JSONDecoder().decode(ToolState.self, from: JSONSerialization.data(withJSONObject: j))
        XCTAssertEqual(again.scribbleTools, ["pen"])
    }

    func testChristmasIconRunsDecemberFirstThroughChristmasDay() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Indiana/Indianapolis")!
        func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }
        XCTAssertNil(SeasonIcon.wanted(day(11, 30), calendar: cal))
        XCTAssertEqual(SeasonIcon.wanted(day(12, 1), calendar: cal), "AppIconChristmas")
        XCTAssertEqual(SeasonIcon.wanted(day(12, 16), calendar: cal), "AppIconChristmas")
        XCTAssertEqual(SeasonIcon.wanted(day(12, 25), calendar: cal), "AppIconChristmas")
        XCTAssertNil(SeasonIcon.wanted(day(12, 26), calendar: cal))
        XCTAssertNil(SeasonIcon.wanted(day(1, 5), calendar: cal))
    }

    // MARK: Dec 14 reports
    func testPrecisionEraserCutsExactlyUnderTheRing() {
        // a long straight stroke with only two points: the old eraser found no point inside the ring and cut nothing
        var st = Stroke(); st.w = 2; st.pts = [100, 300, 0.5, 500, 300, 0.5]
        let left = Geo.cutCircle(st, 300, 300, 20)
        XCTAssertEqual(left.count, 2)
        XCTAssertEqual(left[0].pts[0], 100); XCTAssertEqual(left[0].pts[3], 280, accuracy: 0.01)
        XCTAssertEqual(left[1].pts[0], 320, accuracy: 0.01); XCTAssertEqual(left[1].pts[3], 500)
        // a stroke the ring doesn't reach stays the same stroke
        XCTAssertEqual(Geo.cutCircle(st, 300, 400, 20).first?.id, st.id)
        // the ring over an end: one piece left
        XCTAssertEqual(Geo.cutCircle(st, 100, 300, 20).count, 1)
        XCTAssertEqual(Geo.cutCircle(st, 100, 300, 20).first?.pts[0] ?? 0, 120, accuracy: 0.01)
        // all of it under the ring: nothing left
        var dot = Stroke(); dot.pts = [10, 10, 0.5, 12, 10, 0.5]
        XCTAssertTrue(Geo.cutCircle(dot, 11, 10, 15).isEmpty)
        // through the editor, with the precision setting
        Settings.shared.t.er.mode = "precision"; Settings.shared.t.er.r = 10
        let e = editor(pages: 1) { nb in nb.pages[0].strokes = [st] }
        e.eraseBegin(); e.eraseAt(0, 300, 300); e.eraseEnd()
        XCTAssertEqual(e.nb.pages[0].strokes.count, 2)
        Settings.shared.t.er = EraserCfg()
    }
    func testOlderIPadsGetLighterMode() {
        XCTAssertTrue(Power.isSlow("iPad8,5"))      // iPad Pro 12.9 (2018, A12X)
        XCTAssertTrue(Power.isSlow("iPad12,1"))     // iPad 9th gen
        XCTAssertFalse(Power.isSlow("iPad13,8"))    // M1
        XCTAssertFalse(Power.isSlow("iPad15,5"))
        XCTAssertFalse(Power.isSlow("arm64"))       // simulator
    }

    /// The live stroke is drawn only where the frame repaints: it must give the same pixels as the whole stroke.
    func testLiveSliceDrawsTheSamePixels() {
        var st = Stroke(); st.tool = "pen"; st.w = 3; st.color = "#000000"
        st.pts = (0..<400).flatMap { k -> [Double] in let x = 40 + Double(k) * 1.8; return [x, 300 + 60 * sin(Double(k) / 18), 0.3 + 0.5 * abs(sin(Double(k) / 7))] }
        let clip = CGRect(x: 600, y: 230, width: 50, height: 140)     // a small box near the end, like the pen tip's
        func render(_ draw: (CGContext) -> Void) -> [UInt8] {
            let w = 900, h = 500
            var px = [UInt8](repeating: 0, count: w * h * 4)
            px.withUnsafeMutableBytes { p in
                let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.clip(to: clip); draw(c)
            }
            return px
        }
        let whole = render { StrokeDraw.draw(st, ctx: $0, k: 1) }
        let parts = LiveSlice.parts(st, in: clip)
        XCTAssertLessThan(parts.reduce(0) { $0 + $1.pts.count }, st.pts.count / 3, "only a small part is drawn")
        let sliced = render { c in for p in parts { StrokeDraw.draw(p, ctx: c, k: 1) } }
        var worst = 0
        for k in stride(from: 3, to: whole.count, by: 4) { worst = max(worst, abs(Int(whole[k]) - Int(sliced[k]))) }
        XCTAssertLessThanOrEqual(worst, 8, "same ink inside the box")
        XCTAssertGreaterThan(whole.enumerated().filter { $0.offset % 4 == 3 && $0.element > 0 }.count, 50, "there is ink in the box")
        XCTAssertTrue(LiveSlice.parts(st, in: CGRect(x: 2000, y: 2000, width: 10, height: 10)).isEmpty)
    }

    /// All the vector shapes under a view's layer (the stroke being written and held finished strokes).
    private func shapes(_ l: CALayer) -> [CAShapeLayer] {
        (l.sublayers ?? []).flatMap { s -> [CAShapeLayer] in ((s as? CAShapeLayer).map { [$0] } ?? []) + shapes(s) }
    }
    /// Alpha of every pixel: what's drawn on the page view (shapes) vs the tiles' own drawing of the same stroke.
    private func alphaMap(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> [UInt8] {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 2, y: -2)       // 2 px a point, top-left origin
        draw(ctx)
        let p = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        return (0..<(w * h)).map { p[$0 * 4 + 3] }
    }
    private func longStroke(_ n: Int) -> Stroke {
        var st = Stroke(); st.tool = "pen"; st.w = 3; st.color = "#000000"; st.id = "long"
        st.pts = (0..<n).flatMap { k -> [Double] in
            let t = Double(k)
            return [60 + t * 2.1, 300 + 40 * sin(t / 9) + 12 * sin(t / 2.3), 0.35 + 0.4 * (0.5 + 0.5 * sin(t / 5))]
        }
        return st
    }

    /// The pen being written is vector shapes (never the bitmap), and a long stroke is frozen in parts as it grows:
    /// together they must cover exactly the pixels the tiles draw for the same stroke — no gaps, no seams, no blur.
    func testLivePenShapesMatchTheTiles() {
        let pv = UIView(frame: CGRect(x: 0, y: 0, width: 800, height: 1035))
        let live = LiveLayer(frame: pv.bounds); pv.addSubview(live); live.pageW = 800
        let full = longStroke(400)
        // written point by point, the way the Pencil sends it
        var st = full; st.pts = []
        for k in 0..<400 { st.pts += Array(full.pts[(k * 3)..<(k * 3 + 3)]); live.stroke = st }
        XCTAssertGreaterThanOrEqual(live.frozenCount, 4, "the settled part of a long stroke is frozen")
        XCTAssertTrue(live.isEmpty, "a pen stroke alone never needs the bitmap")
        let ss = shapes(pv.layer).filter { $0.path != nil }
        XCTAssertGreaterThan(ss.count, 4)
        // each part only covers its own stretch, not the page
        for s in ss { XCTAssertLessThan(s.frame.width * s.frame.height, 800 * 1035 / 3) }
        let W = 1600, H = 2070
        let k = 800 / Ink.PW
        var fin = full; fin.pts = Geo.finishPen(full.pts, smooth: Settings.shared.t.pen.smooth ?? 0, taper: Settings.shared.t.pen.taper == true)
        let ref = alphaMap(W, H) { c in c.scaleBy(x: k, y: k); StrokeDraw.draw(fin, ctx: c, k: 2 * k) }
        func compare(_ what: String) {
            let got = alphaMap(W, H) { c in pv.layer.render(in: c) }
            var ink = 0, off = 0
            for i in 0..<(W * H) {
                if ref[i] > 0 || got[i] > 0 { ink += 1 }
                if abs(Int(ref[i]) - Int(got[i])) > 64 { off += 1 }
            }
            XCTAssertGreaterThan(ink, 2000, what)
            XCTAssertLessThan(Double(off) / Double(max(ink, 1)), 0.003, "\(what): \(off) of \(ink) pixels differ from the tiles")
        }
        compare("while writing")
        // lifted: the stroke is held as shapes (same pixels) until the tiles have it, then let go
        live.stroke = nil
        XCTAssertTrue(shapes(pv.layer).allSatisfy { $0.path == nil || $0.superlayer == nil }, "lifting clears the live shapes")
        live.hold(fin)
        XCTAssertEqual(live.heldCount, 1)
        compare("held after lifting")
        live.letGo([fin.id])
        XCTAssertEqual(live.heldCount, 0)
        XCTAssertTrue(shapes(pv.layer).allSatisfy { $0.path == nil }, "let go: nothing left on screen")
    }

    /// Short strokes, the highlighter, and what still uses the bitmap.
    func testLivePenVectorKinds() {
        let pv = UIView(frame: CGRect(x: 0, y: 0, width: 800, height: 1035))
        let live = LiveLayer(frame: pv.bounds); pv.addSubview(live); live.pageW = 800
        var st = Stroke(); st.tool = "pen"; st.w = 3; st.color = "#000000"
        st.pts = (0..<60).flatMap { k -> [Double] in [100 + Double(k) * 4, 300 + 30 * sin(Double(k) / 6), 0.6] }
        live.stroke = st
        guard let shape = shapes(pv.layer).first(where: { $0.path != nil }), let p = shape.path else { return XCTFail("no vector shape") }
        let o = shape.frame.origin
        XCTAssertLessThan(shape.frame.width, 300); XCTAssertLessThan(shape.frame.height, 80)
        XCTAssertTrue(p.contains(CGPoint(x: 220.0 - o.x, y: 300.0 + 30.0 * Foundation.sin(5.0) - o.y)))
        XCTAssertFalse(p.contains(CGPoint(x: 220 - o.x, y: 380 - o.y)))
        XCTAssertEqual(live.frozenCount, 0, "a short stroke is one shape")
        live.stroke = nil
        XCTAssertNil(shape.path)
        // the highlighter is a vector line, see-through as a whole (its group carries the opacity)
        var hl = st; hl.tool = "hl"; hl.id = "h"; hl.w = 16; live.stroke = hl
        XCTAssertNotNil(shape.path); XCTAssertNil(shape.fillColor)
        XCTAssertEqual(CGFloat(shape.superlayer?.opacity ?? 0), StrokeDraw.HLA, accuracy: 0.001)
        XCTAssertTrue(live.isEmpty)
        // a dashed pen still draws into the bitmap
        var d = st; d.id = "d"; d.dash = "dash"; live.stroke = d
        XCTAssertNil(shape.path); XCTAssertFalse(live.isEmpty)
    }

    /// The low-latency Pencil link exactly as the app sets it up, in a real scene window: it must set up and run
    /// without UIKit stopping the app (build 260 trapped: requiresContinuousUpdates set before the link was on).
    func testLowLatencyLinkRunsInASceneWindow() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = UIWindow(windowScene: scene); w.frame = CGRect(x: 0, y: 0, width: 400, height: 300); w.isHidden = false
        let v = UIView(frame: w.bounds); w.addSubview(v)
        let l = CanvasView.makeLowLink(v)
        // the simulator has no Pencil, so it reports the low-latency wishes as off; what matters here is that the
        // link sets up, runs and never asks for continuous updates (the 260 trap)
        XCTAssertTrue(l.isEnabled); XCTAssertFalse(l.requiresContinuousUpdates)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        l.isEnabled = false; w.isHidden = true
    }

    /// The live ink layer sits on whole screen pixels at any zoom (it was on whole points, so at 2.77 px/pt its
    /// picture was blended across pixels: soft ink until the tiles took over).
    func testLiveLayerSitsOnWholePixels() {
        let limit = CGRect(x: 0, y: 0, width: 2213.6, height: 2864.1)
        for sc in [2.0, 2.7671603534881597, 3.587755469647794, 4.39, 1.5] as [CGFloat] {
            for r in [CGRect(x: 133.7, y: 411.2, width: 57.3, height: 12.9), CGRect(x: 0.4, y: 2800, width: 2213, height: 64), CGRect(x: 1999.99, y: 7.01, width: 3, height: 3)] {
                let f = LiveLayer.pixelSnap(r, step: 96, scale: sc, limit: limit)
                XCTAssertFalse(f.isEmpty)
                for v in [f.minX, f.minY, f.maxX, f.maxY] { XCTAssertEqual((v * sc).rounded(), v * sc, accuracy: 1e-6, "scale \(sc) \(f)") }
                XCTAssertTrue(f.insetBy(dx: -1 / sc, dy: -1 / sc).contains(r.intersection(limit)), "covers what's drawn")
                XCTAssertTrue(limit.contains(f))
            }
        }
    }

    /// New settings: Simple look off and diagnostics on by default (old saved settings too); switching diagnostics
    /// off stops the ink timing and usage counts.
    @MainActor func testSimpleLookAndDiagnosticsSettings() throws {
        let old = try JSONDecoder().decode(ToolState.self, from: Data("{}".utf8))
        XCTAssertFalse(old.simpleUI); XCTAssertTrue(old.diagnostics)
        var t = old; t.simpleUI = true; t.diagnostics = false
        let back = try JSONDecoder().decode(ToolState.self, from: JSONEncoder().encode(t))
        XCTAssertTrue(back.simpleUI); XCTAssertFalse(back.diagnostics)
        Power.sync(back)
        XCTAssertTrue(Power.simpleUI); XCTAssertTrue(Diag.off)
        XCTAssertTrue(InkStats.shared.summary.hasPrefix("off"))
        let k = "test.diag.\(UUID().uuidString)"
        Counters.add(k); XCTAssertEqual(Counters.get(k), 0, "nothing counted with diagnostics off")
        Power.sync(old)
        XCTAssertFalse(Power.simpleUI); XCTAssertFalse(Diag.off)
        Counters.add(k); XCTAssertEqual(Counters.get(k), 1)
        UserDefaults.standard.removeObject(forKey: "sn.c." + k)
    }

    /// Tiles look strokes up in a grid instead of scanning every stroke: the picture must be byte-for-byte the same.
    func testTileInkIndexDrawsTheSame() {
        var page = Page()
        for k in 0..<600 {
            var s = Stroke(); s.tool = k % 9 == 0 ? "hl" : (k % 13 == 0 ? "marker" : "pen"); s.w = s.tool == "hl" ? 18 : 2.4
            s.color = ["#1d1d1f", "#0055ff", "#ffd60a"][k % 3]
            let x = Double(k % 30) * 26 + 10, y = Double(k / 30) * 48 + 20
            s.pts = (0..<30).flatMap { j -> [Double] in [x + Double(j) * 0.9, y + 6 * sin(Double(j) / 3), 0.5] }
            page.strokes.append(s)
        }
        var long = Stroke(); long.tool = "pen"; long.w = 3
        long.pts = (0..<400).flatMap { j -> [Double] in [Double(j) * 2, 500 + 200 * sin(Double(j) / 40), 0.5] }   // crosses many cells
        page.strokes.append(long)
        let snap = PageTiles.Snap(page: page, nb: Notebook(), hideObj: nil)
        let idx = PageTiles.InkIndex(snap, v: 1)
        for r in [CGRect(x: 0, y: 0, width: 128, height: 128), CGRect(x: 300, y: 420, width: 128, height: 128), CGRect(x: 700, y: 900, width: 100, height: 135)] {
            let a = PageTiles.render(snap, rect: r, pageW: 800, scale: 2, pkg: URL(fileURLWithPath: "/tmp"), pdf: nil)
            let b = PageTiles.render(snap, rect: r, pageW: 800, scale: 2, pkg: URL(fileURLWithPath: "/tmp"), pdf: nil, index: idx)
            XCTAssertEqual(a?.dataProvider?.data as Data?, b?.dataProvider?.data as Data?, "tile \(r) differs with the index")
        }
    }

    /// Booklet pages: two pages side by side at half size; split back into two normal pages and joined again.
    func testBookletSplitAndJoin() {
        var p = Page.booklet(1035)
        XCTAssertEqual(p.height, 517.5); XCTAssertEqual(p.bs, 2); XCTAssertTrue(p.booklet)
        p.strokes = [line([(50, 100), (100, 120)]), line([(500, 200), (600, 210)]), line([(300, 300), (500, 300)])]
        guard let (L, R) = EditorController.splitBooklet(p) else { return XCTFail("no split") }
        XCTAssertEqual(L.height, 1035); XCTAssertEqual(R.height, 1035); XCTAssertNil(L.bk); XCTAssertNil(R.bk)
        let lb = L.strokes.map(Geo.bb), rb = R.strokes.map(Geo.bb)
        XCTAssertTrue(lb.contains { abs($0[0] - 100) < 4 && abs($0[2] - 200) < 4 }, "left stroke doubled in place")
        XCTAssertTrue(rb.contains { abs($0[0] - 200) < 4 && abs($0[2] - 400) < 4 }, "right stroke moved to its own page")
        XCTAssertTrue(lb.allSatisfy { $0[2] <= 802 }); XCTAssertTrue(rb.allSatisfy { $0[0] >= -2 })
        XCTAssertGreaterThanOrEqual(L.strokes.count, 2); XCTAssertGreaterThanOrEqual(R.strokes.count, 2, "the stroke over the fold is on both")
        XCTAssertEqual(L.strokes.first { abs(Geo.bb($0)[0] - 100) < 4 }?.w, 4, "pen width doubles with the page")
        guard let J = EditorController.joinBooklet(L, R) else { return XCTFail("no join") }
        XCTAssertTrue(J.booklet); XCTAssertEqual(J.height, 517.5)
        XCTAssertTrue(J.strokes.map(Geo.bb).contains { abs($0[0] - 500) < 3 && abs($0[2] - 600) < 3 }, "joined back where it was")
        // new notebooks of a booklet size make booklet pages
        var nb = Notebook(); nb.pageH = 517.5; nb.pageBk = true
        XCTAssertTrue(nb.newPage().booklet)
        XCTAssertEqual(Exporter.pdfWidth(J, half: false), 1224); XCTAssertEqual(Exporter.pdfWidth(J, half: true), 612); XCTAssertEqual(Exporter.pdfWidth(L, half: false), 612)
    }

    /// Splitting a booklet page in a notebook moves its comments and bookmarks with their ink, in one Undo step.
    @MainActor func testBookletSplitInNotebook() {
        let ed = editor(pages: 3) { nb in
            nb.pages[1] = Page.booklet(1035)
            nb.comments = [Comment(page: 1, y: 100, box: [450, 100, 470, 120]), Comment(page: 2, y: 50)]
            nb.index = [IndexEntry(page: 1, y: 40, box: [100, 40, 140, 60], label: "L", kind: "bookmark")]
        }
        ed.splitBooklet(1)
        XCTAssertEqual(ed.nb.pages.count, 4)
        XCTAssertEqual(ed.nb.comments.first { $0.y == 200 }?.page, 2, "right-half comment goes to the new right page")
        XCTAssertEqual(ed.nb.comments.first { $0.y == 50 }?.page, 3, "later pages shift")
        XCTAssertEqual(ed.nb.index.first?.page, 1)
        ed.undo()
        XCTAssertEqual(ed.nb.pages.count, 3); XCTAssertTrue(ed.nb.pages[1].booklet)
    }

    /// With "keep proportions" on, a new oval comes out a circle and a rectangle a square right away.
    @MainActor func testRatioLockMakesCirclesRightAway() {
        let ed = editor(pages: 1)
        ed.set.t.lockRatio["ellipse"] = true; ed.set.t.lockRatio["rect"] = true
        defer { ed.set.t.lockRatio["ellipse"] = nil; ed.set.t.lockRatio["rect"] = nil }
        var g = ShapeGeo(); g.cx = 300; g.cy = 300; g.rx = 120; g.ry = 60
        let s = ed.shapeFrom(line([(180, 300), (420, 300)]), "ellipse", g, page: 0)
        XCTAssertEqual(s.geo?.ratio, true); XCTAssertEqual(s.geo!.rx!, s.geo!.ry!, accuracy: 0.01)
        var r = ShapeGeo(); r.x0 = 100; r.y0 = 100; r.x1 = 400; r.y1 = 200
        let q = ed.shapeFrom(line([(100, 100), (400, 200)]), "rect", r, page: 0)
        XCTAssertEqual(q.geo!.x1! - q.geo!.x0!, q.geo!.y1! - q.geo!.y0!, accuracy: 0.01)
    }

    /// Dragging along a grid: it snaps near lines, and once pulled off a line it stays free for that drag.
    @MainActor func testSnapLetsGoWhenPulledAway() {
        let ed = editor(pages: 1)
        ed.set.t.snapRelease = true
        let gr = Shapes.Grid(gx: 32, gy: 32, ox: 0, oy: 0)
        ed.snapDragBegin()
        let a = ed.snapDrag(65, 65, gr)
        XCTAssertEqual(a.0, 64); XCTAssertEqual(a.1, 64, "near a line: snaps")
        let b = ed.snapDrag(80, 80, gr)
        XCTAssertEqual(b.0, 80, "pulled off: free")
        let c = ed.snapDrag(97, 97, gr)
        XCTAssertEqual(c.0, 97, "stays free past the next line during this drag")
        ed.snapDragBegin()
        XCTAssertEqual(ed.snapDrag(97, 97, gr).0, 96, "a new drag snaps again")
        ed.set.t.snapRelease = false
        ed.snapDragBegin(); _ = ed.snapDrag(65, 65, gr); _ = ed.snapDrag(80, 80, gr)
        XCTAssertEqual(ed.snapDrag(97, 97, gr).0, 96, "without pull-away: magnetic as before")
        ed.set.t.snapRelease = true
    }
}
