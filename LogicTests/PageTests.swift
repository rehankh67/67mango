import XCTest
@testable import SuperiorNotes

/// Pages: what a new one looks like wherever it's made, booklets, whiteboards, paper, and everything that knows a page by
/// its number when pages are added, moved, deleted and undone.
@MainActor
final class PageTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("pt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    func editor(pages: Int = 3, _ fill: ((inout Notebook) -> Void)? = nil) -> EditorController {
        var nb = Notebook(); nb.pages = (0..<pages).map { _ in Page() }
        fill?(&nb)
        let u = dir.appendingPathComponent("P\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "P", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Stroke { var s = Stroke(); s.w = 2; s.pts = [x0, y0, 0.5, x1, y1, 0.5]; return s }

    // MARK: what a new page looks like
    func testNewPageMatchesTheOneBefore() {
        // a booklet made in an ordinary notebook: the page after it is a booklet, and back to ordinary after an ordinary one
        var nb = Notebook(); var bk = Page.booklet(1131); bk.paper = "grid"
        nb.pages = [Page(), bk]
        let a = nb.newPage(at: 2)
        XCTAssertTrue(a.booklet); XCTAssertEqual(a.bs, 2); XCTAssertEqual(a.height, 1131 / 2); XCTAssertEqual(a.paper, "grid"); XCTAssertNotEqual(a.id, bk.id)
        XCTAssertFalse(nb.newPage(at: 1).booklet); XCTAssertNil(nb.newPage(at: 1).bs)
        // a booklet notebook whose last booklet was split: ordinary pages from there on, the size the halves have
        nb.pageBk = true; nb.pageH = 1131 / 2; nb.pages = [bk]
        guard let (l, r) = EditorController.splitBooklet(bk) else { return XCTFail("no split") }
        nb.pages = [bk, l, r]
        let b = nb.newPage(at: 3)
        XCTAssertFalse(b.booklet); XCTAssertNil(b.bs); XCTAssertEqual(b.height, 1131); XCTAssertEqual(b.paper, "grid")
        XCTAssertTrue(nb.newPage(at: 1).booklet)
        XCTAssertTrue(nb.newPage(at: 0).booklet, "at the front: like the first page")
        XCTAssertFalse(nb.newPage(at: 1, like: 1).booklet, "asked for from a page's own menu: like that page")
    }
    func testNewPageBesideCoversPDFsAndOddPages() {
        var nb = Notebook(); nb.paper = "lined"; nb.pageBk = true; nb.pageH = 517.5
        var cover = nb.newPage(); cover.paper = Starter.cover("band", "#3d8eef")
        nb.pages = [cover]
        XCTAssertNil(nb.newPage(at: 1).paper, "never another cover"); XCTAssertTrue(nb.newPage(at: 1).booklet)
        // a slide: the same shape, on the notebook's paper, and not the slide again
        var slide = Page(); slide.pdf = 4; slide.h = 450; slide.paper = "blank"
        nb.pages = [cover, slide]
        let p = nb.newPage(at: 2)
        XCTAssertEqual(p.height, 450); XCTAssertNil(p.pdf); XCTAssertNil(p.paper); XCTAssertFalse(p.booklet)
        // a web page saved as one long page, and a board copied in, are no size for a page
        var long = Page(); long.pdf = 0; long.h = 9000
        var board = Page.board("B"); board.nm = nil
        nb.pages = [slide, long, board]
        XCTAssertEqual(nb.newPage(at: 3).height, 450)
        nb.pages = [long]
        XCTAssertEqual(nb.newPage(at: 1).height, 517.5)
    }
    /// Every way of adding a page in the editor, in a notebook that ends with a booklet.
    func testAddPageEverywhereFollowsTheBooklet() {
        let e = editor(pages: 1) { $0.pages.append(Page.booklet(1035)) }
        e.addPage()                                     // pulled up at the end, or the New page button
        XCTAssertEqual(e.nb.pages.map(\.booklet), [false, true, true])
        e.addPage(after: 0)                             // the toolbar, menus, gestures, the keyboard
        XCTAssertEqual(e.nb.pages.map(\.booklet), [false, false, true, true])
        e.addPage(after: 1, like: 2)                    // "New page before" on the booklet
        XCTAssertEqual(e.nb.pages.map(\.booklet), [false, false, true, true, true])
        e.addPage(after: -1); XCTAssertEqual(e.nb.pages.count, 6); XCTAssertFalse(e.nb.pages[0].booklet)
        e.addPage(after: 99); XCTAssertEqual(e.nb.pages.count, 7); XCTAssertTrue(e.nb.pages[6].booklet)
        for _ in 0..<5 { e.undo() }
        XCTAssertEqual(e.nb.pages.map(\.booklet), [false, true])
    }
    func testAddPageOnAWhiteboardIsANewBoard() {
        let e = editor(pages: 1) { $0.board = true; $0.pages[0] = Page.board("Board 1") }
        e.nb.frames = [BoardFrame(x: 1, y: 1, w: 50)]
        e.addPage(after: 0)
        XCTAssertEqual(e.boardNames, ["Board 1", "Board 2"]); XCTAssertEqual(e.nb.pages[1].bs, 8); XCTAssertEqual(e.curPage, 1)
        e.addPage(after: -1)
        XCTAssertEqual(e.nb.pages.count, 3); XCTAssertEqual(e.curPage, 0); XCTAssertEqual(e.nb.frames?.first?.page, 1, "its frame goes with it")
        e.undo(); XCTAssertEqual(e.nb.frames?.first?.page ?? 0, 0)
        e.curPage = 1; e.deletePage(0)
        XCTAssertEqual(e.boardNames, ["Board 2"]); XCTAssertEqual(e.curPage, 0, "still on the board you were on"); XCTAssertEqual(e.nb.frames?.count, 0)
        e.nb.share = "room"
        XCTAssertEqual(e.nb.newPage(at: 1).bs, 24, "shared boards don't grow, so they start roomy")
    }
    func testBookletStartersAndCovers() {
        let n = Starter.homework.make(name: "HW 1", paper: "eng", h: 517.5, booklet: true, count: 2, cover: Starter.cover("band", "#3d8eef"))
        XCTAssertEqual(n.pages.count, 3); XCTAssertTrue(n.pages.allSatisfy(\.booklet))
        XCTAssertEqual(n.pages[0].images.first?.text, "HW 1", "the cover has its name")
        XCTAssertTrue(n.pages[1].images.contains { $0.text == "Problem 1" }, "the layout is there")
        XCTAssertTrue(n.pages[1].images.allSatisfy { $0.x + $0.w <= Page.fold }, "on the left page")
        XCTAssertNil(EditorController.splitBooklet(n.pages[0])); XCTAssertNil(EditorController.joinBooklet(n.pages[0], Page()))
    }

    // MARK: things that know their page by its number
    func testNotesFollowTheirPages() {
        let e = editor(pages: 3) { nb in
            nb.index = [IndexEntry(page: 2, y: 5, label: "A")]; nb.comments = [Comment(page: 1, y: 5, text: "c")]
            nb.marks = [TutorMark(n: 1, page: 2, box: [1, 1, 2, 2], kind: "good", shape: "box", title: "", explain: "", hint: "", fix: "")]
            nb.draw = [AIDraw(page: 1, t: "text", p: [1, 1])]
        }
        let ids = e.nb.pages.map(\.id)
        e.cameFrom = 2; e.sel = Selection(page: 2, strokes: [], objects: [], box: [0, 0, 1, 1])
        e.addPage(after: 0)
        XCTAssertEqual(e.nb.index[0].page, 3); XCTAssertEqual(e.nb.comments[0].page, 2); XCTAssertEqual(e.nb.marks[0].page, 3); XCTAssertEqual(e.nb.draw[0].page, 2)
        XCTAssertEqual(e.cameFrom, 3); XCTAssertEqual(e.sel?.page, 3)
        e.movePages([ids[2]], before: 0)
        XCTAssertEqual(e.nb.index[0].page, 0); XCTAssertEqual(e.nb.marks[0].page, 0); XCTAssertEqual(e.nb.comments[0].page, 3)
        e.deletePage(0)
        XCTAssertTrue(e.nb.index.isEmpty); XCTAssertTrue(e.nb.marks.isEmpty); XCTAssertEqual(e.nb.draw[0].page, 2)
        e.undo(); e.undo(); e.undo()
        XCTAssertEqual(e.nb.pages.map(\.id), ids)
        XCTAssertEqual(e.nb.index[0].page, 2); XCTAssertEqual(e.nb.comments[0].page, 1); XCTAssertEqual(e.nb.marks.first?.page, 2); XCTAssertEqual(e.nb.draw.first?.page, 1)
        e.redo(); XCTAssertEqual(e.nb.marks[0].page, 3)
        // a step that says nothing about them is put right too
        let before = e.nb.pages
        e.nb.pages.insert(Page(), at: 0); e.pushStructural(before, "Test")
        XCTAssertEqual(e.nb.index[0].page, 4); XCTAssertEqual(e.nb.comments[0].page, 3)
        e.undo(); XCTAssertEqual(e.nb.index[0].page, 3)
    }
    func testSplitAndJoinCarryTheAIMarks() {
        let e = editor(pages: 1) { nb in
            nb.pages[0] = Page.booklet(1035)
            nb.marks = [TutorMark(n: 1, page: 0, box: [500, 10, 600, 20], kind: "good", shape: "box", title: "", explain: "", hint: "", fix: "")]
            nb.draw = [AIDraw(page: 0, t: "circle", p: [100, 50, 10])]
        }
        e.splitBooklet(0)
        XCTAssertEqual(e.nb.marks[0].page, 1); XCTAssertEqual(e.nb.marks[0].box, [200, 20, 400, 40])
        XCTAssertEqual(e.nb.draw[0].page, 0); XCTAssertEqual(e.nb.draw[0].p, [200, 100, 20])
        e.joinBooklet(0)
        XCTAssertEqual(e.nb.marks[0].box, [500, 10, 600, 20]); XCTAssertEqual(e.nb.draw[0].p, [100, 50, 10])
        e.undo(); e.undo()
        XCTAssertEqual(e.nb.marks[0].box, [500, 10, 600, 20]); XCTAssertEqual(e.nb.marks[0].page, 0)
    }
    /// A graph or a picture across the fold goes to one side whole.
    func testSplitKeepsGraphsAndPicturesWhole() {
        var p = Page.booklet(1035)
        var g = ShapeGeo(); g.ox = 320; g.xe = 440; g.oy = 200; g.ye = 100; g.xmin = 0; g.xmax = 5; g.ymin = 0; g.ymax = 5; g.xstep = 1; g.ystep = 1; g.gid = "G"
        var base = Stroke(); base.w = 2; base.pts = [320, 200, 0.5, 440, 100, 0.5]
        let axes = Shapes.make(base, "axes", g)
        p.strokes = [axes, line(380, 300, 420, 300)]
        p.images = [PageObject(kind: "image", x: 390, y: 10, w: 100, h: 50)]
        guard let (l, r) = EditorController.splitBooklet(p) else { return XCTFail("no split") }
        XCTAssertEqual(l.strokes.filter { $0.kind == "axes" }.count, 1); XCTAssertEqual(l.strokes.count, 2); XCTAssertEqual(r.strokes.count, 1, "plain ink is still cut at the fold")
        XCTAssertEqual(r.images.count, 1); XCTAssertEqual(r.images[0].x, 0, accuracy: 0.01); XCTAssertEqual(r.images[0].w, 200)
    }
    func testLinksFollowASplitPage() {
        let e = editor(pages: 2) { $0.pages[1] = Page.booklet(1035) }
        var o = PageObject(kind: "link", x: 1, y: 1, w: 9, h: 9); o.link = EditorController.noteLink("ME/Notes", page: e.nb.pages[1].id)
        e.nb.pages[0].images = [o]
        e.splitBooklet(1)
        XCTAssertEqual(EditorController.readLink(e.nb.pages[0].images[0].link ?? "")?.page, e.nb.pages[1].id)
        XCTAssertEqual(EditorController.readLink(e.nb.pages[0].images[0].link ?? "")?.id, "ME/Notes")
    }

    // MARK: paper
    func testPaperForOnePageAllPagesAndUndo() {
        let cover = Starter.cover("plain", "#ff5a4f")
        let e = editor(pages: 4) { nb in nb.paper = "eng"; nb.pages[0].paper = cover; nb.pages[1].paper = "grid"; nb.pages[3].pdf = 0; nb.pages[3].paper = "blank" }
        e.setPaper("lined", page: nil)
        XCTAssertEqual(e.nb.paper, "lined"); XCTAssertEqual(e.nb.pages.map(\.paper), [cover, nil, nil, "blank"], "the cover stays a cover")
        e.undo()
        XCTAssertEqual(e.nb.paper, "eng"); XCTAssertEqual(e.nb.pages[1].paper, "grid")
        e.redo(); XCTAssertEqual(e.nb.paper, "lined"); XCTAssertNil(e.nb.pages[1].paper)
        e.setPaper("dots", page: 2); XCTAssertEqual(e.nb.pages[2].paper, "dots"); XCTAssertEqual(e.nb.paper, "lined")
        let n = e.undoS.count
        e.setPaper("dots", page: 2); XCTAssertEqual(e.undoS.count, n, "nothing changed, nothing to undo")
        e.setPaper("dots", page: 9); e.setPaper(cover, page: nil); XCTAssertEqual(e.undoS.count, n)
        // what a page is on is said when it goes to another notebook
        XCTAssertEqual(e.nb.toGo(e.nb.pages[1]).paper, "lined"); XCTAssertEqual(e.nb.toGo(e.nb.pages[2]).paper, "dots"); XCTAssertEqual(e.nb.toGo(e.nb.pages[3]).paper, "blank")
        // shared: every page says its paper, since that's what's sent
        var s = Notebook(); s.share = "room"; s.pages = [Page(), Page()]
        XCTAssertTrue(s.setPaper("grid", pages: nil)); XCTAssertEqual(s.pages.map(\.paper), ["grid", "grid"])
    }

    // MARK: whiteboards
    func testUndoOfAGrownBoardSaysWhereThingsWent() {
        var nb = Notebook(); nb.board = true; nb.pages = [Page.board("B")]
        nb.pages[0].strokes = [line(10, 300, 20, 310)]
        guard let g = EditorController.grown(nb, page: 0, box: [10, 300, 20, 310]) else { return XCTFail("didn't grow") }
        guard let m = EditorController.regrown(g.nb.pages[0], nb.pages[0]) else { return XCTFail("no way back") }
        XCTAssertEqual(m.f, 1 / g.f, accuracy: 1e-9)
        let p = g.nb.pages[0].strokes[0].pts
        XCTAssertEqual(p[0] * m.f + m.dx, 10, accuracy: 1e-6); XCTAssertEqual(p[1] * m.f + m.up, 300, accuracy: 1e-6)
        XCTAssertNil(EditorController.regrown(nb.pages[0], nb.pages[0]))
    }

    // MARK: booklets
    func testSquaresStartFromTheFold() {
        let e = editor(pages: 2) { nb in nb.paper = "eng"; nb.pages[1] = Page.booklet(1035) }
        guard let l = e.pgrid(1, x: 100), let r = e.pgrid(1, x: 500), let n = e.pgrid(0, x: 500) else { return XCTFail("no grid") }
        XCTAssertEqual(r.ox - l.ox, 400); XCTAssertEqual(l.gx, n.gx / 2, accuracy: 1e-9); XCTAssertEqual(l.ox, n.ox / 2, accuracy: 1e-9)
    }
    func testPicturesStayOnOneSideOfABooklet() {
        let e = editor(pages: 2) { $0.pages[1] = Page.booklet(1035) }
        let o = PageObject(kind: "image", x: 160, y: 10, w: 480, h: 240)
        let a = e.onHalf(o, page: 1, at: 500), b = e.onHalf(o, page: 1, at: nil)
        XCTAssertGreaterThanOrEqual(a.x, 400); XCTAssertLessThanOrEqual(a.x + a.w, 800); XCTAssertEqual(a.h / a.w, 0.5, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(b.x + b.w, 400)
        XCTAssertEqual(e.onHalf(o, page: 0, at: nil), o)
    }
    /// A booklet is read down its left page, then down its right one.
    func testBookletWordsInReadingOrder() {
        var nb = Notebook(); var p = Page.booklet(1035)
        p.images = [PageObject(kind: "text", x: 420, y: 20, w: 100, h: 20, text: "three"), PageObject(kind: "text", x: 20, y: 300, w: 100, h: 20, text: "two"), PageObject(kind: "text", x: 20, y: 10, w: 100, h: 20, text: "one")]
        nb.pages = [p]
        XCTAssertEqual(ExportKit.blocks(nb, page: 0, ocr: [:], pdfText: []).map(\.text), ["one", "two", "three"])
    }
    /// A closed notebook changed by the connector: notes, marks and frames go with their pages.
    func testReorderedClosedNotebook() {
        var nb = Notebook(); nb.pages = [Page(), Page.booklet(1035)]
        nb.index = [IndexEntry(page: 1, y: 1, label: "A")]; nb.draw = [AIDraw(page: 1, t: "text", p: [1, 1])]
        var ps = nb.pages; ps.insert(nb.newPage(at: 1), at: 1)
        Tools.reorder(&nb, ps)
        XCTAssertEqual(nb.index[0].page, 2); XCTAssertEqual(nb.draw[0].page, 2); XCTAssertFalse(nb.pages[1].booklet)
        XCTAssertTrue(nb.newPage(at: 3).booklet)
    }
}
