import XCTest
import PDFKit
@testable import SuperiorNotes

/// Saves that can't be written, light undo, notes merged between people, big shared changes, packed points, search
/// text and quick PDF copies.
@MainActor
final class SafetyTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    func editor(pages: Int = 1, _ fill: ((inout Notebook) -> Void)? = nil) -> EditorController {
        var nb = Notebook(); nb.pages = (0..<pages).map { _ in Page() }
        fill?(&nb)
        let u = dir.appendingPathComponent("S\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "S", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func line(_ x: Double, _ y: Double = 100) -> Stroke { var s = Stroke(); s.pts = [x, y, 0.5, x + 50, y + 20, 0.5]; return s }

    // MARK: saving
    func testAFailedSaveIsHeldAndWrittenLater() throws {
        let ed = editor()
        let fm = FileManager.default
        ed.commit(line(100), page: 0)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ed.pkg.path)      // nothing can be written in it, like a full iPad
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.pkg.path) }
        ed.flush()
        XCTAssertTrue(NotebookFile.isUnsaved(ed.pkg), "held, not forgotten")
        XCTAssertEqual(NotebookFile.load(ed.pkg).pages[0].strokes.count, 1, "opening it again shows the unsaved writing")
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ed.pkg.path)
        NotebookFile.queue.sync { NotebookFile.retryUnsaved() }
        XCTAssertFalse(NotebookFile.isUnsaved(ed.pkg))
        NotebookFile.forget()
        XCTAssertEqual(NotebookFile.load(ed.pkg).pages[0].strokes.count, 1, "on disk once there's room")
    }
    func testKeptCopyIsNeverStale() {
        let ed = editor()
        XCTAssertNotNil(NotebookFile.ready(ed.pkg), "ready for the next time")
        XCTAssertTrue(NotebookFile.update(ed.pkg) { $0.pages[0].strokes.append(self.line(10)); return true })
        XCTAssertEqual(NotebookFile.load(ed.pkg).pages[0].strokes.count, 1)
        // changed on disk by something else: the file wins
        var nb = Notebook(); nb.pages = [Page(), Page(), Page()]
        Thread.sleep(forTimeInterval: 0.02)
        try? JSONEncoder.sn.encode(nb).write(to: ed.pkg.appendingPathComponent(NotebookFile.mainName))
        XCTAssertNil(NotebookFile.ready(ed.pkg)); XCTAssertEqual(NotebookFile.load(ed.pkg).pages.count, 3)
    }
    func testPackedPointsReadBackExactly() throws {
        var p = Page(); var s = line(12.34, 56.78); s.pts += [799.99, -40.25, 1]; var g = ShapeGeo(); g.x0 = 4
        var t = line(5); t.kind = "line"; t.geo = g
        p.strokes = [s, t]
        let e = JSONEncoder(); e.userInfo[PackedPoints.flag] = true
        XCTAssertEqual(try JSONDecoder().decode(Page.self, from: e.encode(p)), p)
        XCTAssertEqual(try JSONDecoder().decode(Page.self, from: JSONEncoder().encode(p)), p)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(p), as: UTF8.self).contains("\"q\""), "what's sent to others stays readable by older versions")
        XCTAssertNil(PackedPoints.open("100;gICA"), "damaged points are refused, not guessed")
    }

    // MARK: undo
    func testWritingKeepsOneStrokePerUndoStep() {
        let ed = editor()
        for k in 0..<5 { ed.commit(line(Double(k) * 60), page: 0) }
        XCTAssertTrue(ed.undoS.allSatisfy { $0.pages.isEmpty && $0.one != nil })
        let all = ed.nb.pages[0].strokes
        ed.undo(); ed.undo()
        XCTAssertEqual(ed.nb.pages[0].strokes, Array(all.prefix(3)))
        ed.redo(); ed.redo()
        XCTAssertEqual(ed.nb.pages[0].strokes, all)
        // mixed with an erase
        Settings.shared.t.er = EraserCfg(); Settings.shared.t.er.mode = "stroke"
        ed.eraseBegin(); ed.eraseAt(0, 10, 104); ed.eraseEnd()
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 4)
        ed.undo(); XCTAssertEqual(ed.nb.pages[0].strokes, all)
        ed.undo(); XCTAssertEqual(ed.nb.pages[0].strokes, Array(all.prefix(4)))
    }

    // MARK: sharing
    func testCommentsFromTwoPeopleBothStay() {
        let start = Comment(page: 0, y: 1, text: "start")
        let a = editor { $0.comments = [start] }, b = editor { $0.comments = [start] }
        a.lastMeta = a.metaNow; b.lastMeta = b.metaNow
        a.nb.comments.append(Comment(page: 0, y: 10, text: "mine")); b.nb.comments.append(Comment(page: 0, y: 20, text: "yours"))
        let fromA = a.metaNow.changes(since: a.lastMeta!), fromB = b.metaNow.changes(since: b.lastMeta!)
        a.lastMeta = a.metaNow
        b.applyRemote(CollabOp(by: "a", k: "m", m: fromA), at: Date(), quiet: true)
        a.applyRemote(CollabOp(by: "b", k: "m", m: fromB), at: Date(), quiet: true)
        XCTAssertEqual(Set(a.nb.comments.map(\.text)), ["start", "mine", "yours"]); XCTAssertEqual(Set(b.nb.comments.map(\.text)), ["start", "mine", "yours"])
        XCTAssertNotEqual(b.lastMeta, b.metaNow, "b's own comment still has to go out")
        // deleting one deletes only that one
        let was = a.metaNow
        a.nb.comments.removeAll { $0.text == "start" }
        b.applyRemote(CollabOp(by: "a", k: "m", m: a.metaNow.changes(since: was)), at: Date(), quiet: true)
        XCTAssertEqual(Set(b.nb.comments.map(\.text)), ["mine", "yours"])
        // an older app version's whole list still works
        b.applyRemote(CollabOp(by: "old", k: "m", m: MetaOp(comments: [start])), at: Date(), quiet: true)
        XCTAssertEqual(b.nb.comments.map(\.text), ["start"])
    }
    func testBigChangesGoInPieces() throws {
        let a = editor(), b = editor()
        b.nb.pages[0].id = a.nb.pages[0].id
        var big: [Stroke] = []
        for k in 0..<900 { var s = Stroke(); s.pts = (0..<200).flatMap { [Double($0) + 0.25, Double(k) + 0.5, 0.41] }; big.append(s) }
        let op = CollabOp(by: "a", k: "d", d: [PageDelta(p: a.nb.pages[0].id, aS: big, dS: ["gone"])])
        let ps = op.pieces()
        XCTAssertGreaterThan(ps.count, 5)
        for p in ps { XCTAssertLessThan(try JSONEncoder().encode(p).count * 4 / 3, 880_000); b.applyRemote(p, at: Date(), quiet: true) }
        XCTAssertEqual(b.nb.pages[0].strokes.map(\.id), big.map(\.id))
        // a page added with all that on it
        var pg = Page(); pg.strokes = big
        let st = CollabOp(by: "a", k: "s", s: Structure(order: [a.nb.pages[0].id, pg.id], props: [:], add: [pg])).pieces()
        let c = editor(); c.nb.pages[0].id = a.nb.pages[0].id
        for p in st { c.applyRemote(p, at: Date(), quiet: true) }
        XCTAssertEqual(c.nb.pages.count, 2); XCTAssertEqual(c.nb.pages[1].strokes.count, 900)
        XCTAssertEqual(CollabOp(by: "a", k: "d", d: [PageDelta(p: "x", aS: [line(1)])]).pieces().count, 1)
    }

    // MARK: search and PDF copies
    func testSearchFindsTypedTextWithoutReadingInk() {
        let ed = editor { nb in
            nb.pages[0].images = [PageObject(kind: "text", x: 0, y: 40, w: 200, h: 30, text: "Shear stress in the web")]
            nb.comments = [Comment(page: 0, y: 5, text: "ask about torsion")]
        }
        let it = Item(id: "S/x", type: .notebook, name: "S", parent: nil, url: ed.pkg, created: Date(), modified: Date())
        XCTAssertEqual(Search.run("shear", docs: [it]).first?.kind, "Typed text")
        XCTAssertEqual(Search.run("torsion", docs: [it]).first?.kind, "Comment")
        // a change is found once it's saved
        ed.nb.pages[0].images[0].text = "Bending moment"; ed.changed(); ed.flush()
        XCTAssertTrue(Search.run("shear", docs: [it]).isEmpty); XCTAssertEqual(Search.run("bending", docs: [it]).count, 1)
    }
    func testPDFCopyRedoesOnlyChangedPages() throws {
        var nb = Notebook(); nb.pages = (0..<6).map { k in
            var p = Page(); p.images = [PageObject(kind: "text", x: 60, y: 60, w: 400, h: 40, text: "Page number \(k)", size: 24)]; return p
        }
        let u = dir.appendingPathComponent("P.snote"); try NotebookFile.create(at: u, nb)
        let pdf = u.deletingPathExtension().appendingPathExtension("pdf")
        Exporter.writeSibling(nb, pkg: u)
        XCTAssertEqual(PDFDocument(url: pdf)?.pageCount, 6)
        nb.pages[2].images[0].text = "Changed words"
        XCTAssertTrue(Exporter.patch(nb, pkg: u, pdf))
        let d = PDFDocument(url: pdf)
        XCTAssertEqual(d?.pageCount, 6)
        XCTAssertTrue(d?.page(at: 2)?.string?.contains("Changed words") ?? false)
        XCTAssertTrue(d?.page(at: 3)?.string?.contains("Page number 3") ?? false); XCTAssertTrue(d?.page(at: 1)?.string?.contains("Page number 1") ?? false)
        nb.pages.append(Page())
        XCTAssertFalse(Exporter.patch(nb, pkg: u, pdf), "a page added: the whole copy is made again")
    }

    /// A big notebook read in the background is the one the editor opens, not read again, and never an old copy.
    func testBigNotebookIsHandedOver() throws {
        let u = dir.appendingPathComponent("Big.snote")
        var nb = Notebook(); nb.pages = [Page()]
        nb.pages[0].strokes = (0..<60_500).map { _ in var s = Stroke(); s.pts = [1, 2, 0.5]; return s }
        try NotebookFile.create(at: u, nb)
        NotebookFile.forget(); NotebookFile.preload(u)
        XCTAssertNil(NotebookFile.ready(u), "too big to keep")
        let t = Date(); XCTAssertEqual(NotebookFile.read(u).nb.pages[0].strokes.count, 60_500); XCTAssertLessThan(Date().timeIntervalSince(t), 0.05)
        NotebookFile.preload(u); nb.pages[0].strokes = []; XCTAssertTrue(NotebookFile.save(nb, at: u))
        XCTAssertEqual(NotebookFile.read(u).nb.pages[0].strokes.count, 0, "saved since: the newer one")
    }
    func testLastPageFollowsAFolder() {
        let a = dir.appendingPathComponent("F"), b = dir.appendingPathComponent("G")
        LastPage.set(a.appendingPathComponent("N.snote"), 4); LastPage.set(dir.appendingPathComponent("F2/N.snote"), 7)
        LastPage.move(a, b)
        XCTAssertEqual(LastPage.get(b.appendingPathComponent("N.snote")), 4); XCTAssertEqual(LastPage.get(a.appendingPathComponent("N.snote")), 0); XCTAssertEqual(LastPage.get(dir.appendingPathComponent("F2/N.snote")), 7)
    }
}
