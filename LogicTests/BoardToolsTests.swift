import XCTest
@testable import SuperiorNotes

/// Whiteboard design tools: templates, connectors, align / group / lock, fills, SVG, dates.
@MainActor
final class BoardToolsTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("bt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    func editor(_ fill: (inout Notebook) -> Void) -> EditorController {
        var nb = Notebook(); nb.pages = [Page()]
        fill(&nb)
        let u = dir.appendingPathComponent("B\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "B", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func box(_ x: Double, _ y: Double, _ w: Double = 40, _ h: Double = 30) -> PageObject { PageObject(kind: "image", x: x, y: y, w: w, h: h) }

    func testTemplatesAreSizedAndCentred() {
        for (k, _, _) in EditorController.templates {
            let (ss, os) = EditorController.template(k, center: (400, 300), u: 1, ink: "#000000")
            XCTAssertFalse(ss.isEmpty && os.isEmpty, k)
            let b = Geo.bounds(ss, os)
            XCTAssertEqual((b[0] + b[2]) / 2, 400, accuracy: 120, k)
            XCTAssertTrue(ss.allSatisfy { $0.pts.count >= 6 && $0.pts.allSatisfy(\.isFinite) }, k)
            // on a board 8 screens wide the same template is 8 times smaller in page units
            let (s8, o8) = EditorController.template(k, center: (400, 300), u: 8, ink: "#000000")
            let b8 = Geo.bounds(s8, o8)
            XCTAssertEqual((b8[2] - b8[0]) * 8, b[2] - b[0], accuracy: (b[2] - b[0]) * 0.15, k)
        }
        let (_, notes) = EditorController.template("kanban", center: (0, 0), u: 1, ink: "#000")
        XCTAssertTrue(notes.contains { $0.fill != nil }, "kanban cards are sticky notes")
    }
    func testConnectorsJoinEdgesAndFollow() {
        let e = EditorController.connect([0, 0, 100, 100], [300, 0, 400, 100], gap: 0)
        XCTAssertEqual(e.0, 100, accuracy: 1e-9); XCTAssertEqual(e.1, 50, accuracy: 1e-9)
        XCTAssertEqual(e.2, 300, accuracy: 1e-9); XCTAssertEqual(e.3, 50, accuracy: 1e-9)
        let ed = editor { $0.pages[0].images = [self.box(100, 100), self.box(400, 100)] }
        let a = ed.nb.pages[0].images[0].id, b = ed.nb.pages[0].images[1].id
        ed.select(0, [], [a, b]); ed.connectSelection()
        let c = ed.nb.pages[0].strokes.first { $0.geo?.from != nil }!
        XCTAssertEqual(c.geo?.x0 ?? 0, 144, accuracy: 0.01); XCTAssertEqual(c.geo?.x1 ?? 0, 396, accuracy: 0.01)
        XCTAssertEqual(c.geo?.head, true)
        // move one: the arrow follows
        ed.moveItems(0, [b: (0, 200)], label: "moved")
        let c2 = ed.nb.pages[0].strokes.first { $0.geo?.from != nil }!
        XCTAssertGreaterThan(c2.geo?.y1 ?? 0, 250)
        // delete one: the arrow goes too
        ed.nb.pages[0].images.removeAll { $0.id == b }
        ed.fixConnectors(0)
        XCTAssertNil(ed.nb.pages[0].strokes.first { $0.geo?.from != nil })
    }
    func testAlignDistributeGroupLock() {
        let ed = editor { $0.pages[0].images = [self.box(100, 100), self.box(300, 160), self.box(200, 260, 80)] }
        let ids = ed.nb.pages[0].images.map(\.id)
        ed.select(0, [], Set(ids)); ed.alignSel("left")
        XCTAssertTrue(ed.nb.pages[0].images.allSatisfy { abs($0.x - 100) < 1e-9 })
        ed.alignSel("middle")
        let mids = ed.nb.pages[0].images.map { $0.y + $0.h / 2 }
        XCTAssertEqual(mids.max()! - mids.min()!, 0, accuracy: 1e-9)
        ed.nb.pages[0].images[0].x = 0; ed.nb.pages[0].images[1].x = 50; ed.nb.pages[0].images[2].x = 300
        ed.select(0, [], Set(ids)); ed.distributeSel(horizontal: true)
        let xs = ed.nb.pages[0].images.sorted { $0.x < $1.x }
        XCTAssertEqual(xs[1].x - (xs[0].x + xs[0].w), xs[2].x - (xs[1].x + xs[1].w), accuracy: 1e-9)
        // group: picking one picks all
        ed.select(0, [], Set(ids.prefix(2))); ed.groupSel()
        ed.select(0, [], [ids[0]])
        XCTAssertEqual(ed.sel?.objects, Set(ids.prefix(2)))
        // lock: can't be picked up
        ed.select(0, [], [ids[2]]); ed.lockSel()
        ed.select(0, [], [ids[2]])
        XCTAssertNil(ed.sel)
        XCTAssertTrue(ed.hasLocked(0))
        ed.unlockAll(0); XCTAssertFalse(ed.hasLocked(0))
    }
    func testLockedInkSurvivesTheEraser() {
        var s = Stroke(); s.pts = [100, 100, 0.5, 200, 100, 0.5]; s.lk = true
        let ed = editor { $0.pages[0].strokes = [s] }
        ed.eraseAt(0, 150, 100); ed.eraseEnd()
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 1)
    }
    func testSVGRoundTrip() {
        var r = Stroke(); r.kind = "rect"; r.shape = true; r.color = "#ff0000"; r.w = 2; r.fl = "#fff3a8"
        r.pts = [10, 10, 0.5, 110, 10, 0.5, 110, 60, 0.5, 10, 60, 0.5, 10, 10, 0.5]
        var p = Page(); p.strokes = [r]
        var t = PageObject(kind: "text", x: 20, y: 80, w: 100, h: 20, text: "Hi & bye", size: 14, color: "#000000"); t.fill = "#cdeefd"
        p.images = [t]
        let svg = SVG.make(p, box: [10, 10, 120, 100], pkg: dir)
        XCTAssertTrue(svg.contains("fill=\"#fff3a8\"")); XCTAssertTrue(svg.contains("Hi &amp; bye")); XCTAssertTrue(svg.contains("stroke=\"#ff0000\""))
        let back = SVG.parse(svg.data(using: .utf8)!, into: CGRect(x: 0, y: 0, width: 200, height: 200))
        XCTAssertTrue(back.contains { $0.fill == "#fff3a8" && $0.stroke == "#ff0000" })
        // paths with curves, relative moves and shorthand colours
        let doc = "<svg viewBox='0 0 100 100'><g transform='translate(10,0)'><path d='M0 0 C 10 20, 30 20, 40 0 s 20 -20 40 0 z' stroke='#0f0' fill='none' stroke-width='2'/></g><circle cx='50' cy='50' r='10' fill='blue'/><polygon points='0,0 10,0 5,8'/></svg>"
        let sh = SVG.parse(doc.data(using: .utf8)!, into: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(sh.count, 3)
        XCTAssertEqual(sh[0].stroke, "#00ff00"); XCTAssertNil(sh[0].fill)
        XCTAssertEqual(sh[1].fill, "#0000ff")
        XCTAssertGreaterThan(sh[0].pts.count, 30, "curves are flattened")
        XCTAssertEqual(SVG.numbers("1.5-2e-1,3.25.5"), [1.5, -0.2, 3.25, 0.5])
    }
    func testDatesOnTheBoard() {
        let ed = editor { nb in
            nb.board = true
            nb.pages[0].images = [PageObject(kind: "text", x: 0, y: 0, w: 100, h: 20, text: "March 3, 2027", size: 14),
                                  PageObject(kind: "text", x: 0, y: 30, w: 100, h: 20, text: "Kickoff", size: 14),
                                  PageObject(kind: "text", x: 300, y: 0, w: 100, h: 20, text: "Demo day April 10, 2027", size: 14)]
        }
        let d = ed.boardDates()
        XCTAssertEqual(d.count, 2)
        XCTAssertTrue(d.contains { $0.1 == "Kickoff" }, "a bare date takes the nearest note's words")
        XCTAssertTrue(d.contains { $0.1 == "Demo day" })
    }
    func testStickyHeightAndFill() {
        var o = PageObject(kind: "text", x: 0, y: 0, w: 150, h: 10, text: "a", size: 15); o.fill = "#fff3a8"; o.pad = 10
        XCTAssertGreaterThanOrEqual(TextStyle.height(o), 150 * 0.62)
        o.text = String(repeating: "word ", count: 80)
        XCTAssertGreaterThan(TextStyle.height(o), 150)
    }
}
