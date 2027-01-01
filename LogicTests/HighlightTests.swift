import XCTest
@testable import SuperiorNotes

/// Highlighter categories and the index: an entry belongs to its highlight and follows it everywhere.
@MainActor
final class HighlightTests: XCTestCase {
    var dir: URL!
    var before = ToolState()
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("hl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        before = Settings.shared.t
        var t = ToolState()
        t.er = EraserCfg(); t.smartOn = true
        t.smart = [SmartRule(color: "#ff7fc4", label: "Problem"), SmartRule(color: "#ffd60a", label: "Answer")]
        Settings.shared.t = t
    }
    override func tearDown() async throws {
        Settings.shared.t = before
        try? FileManager.default.removeItem(at: dir)
    }
    func editor(pages: Int = 2, _ fill: ((inout Notebook) -> Void)? = nil) -> EditorController {
        var nb = Notebook(); nb.pages = (0..<pages).map { _ in Page() }
        fill?(&nb)
        let u = dir.appendingPathComponent("H\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return open(u)
    }
    func open(_ u: URL) -> EditorController {
        EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "H", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func hl(_ x: Double, _ y: Double, _ w: Double = 200, color: String = "#ffd60a") -> Stroke {
        var s = Stroke(); s.tool = "hl"; s.color = color; s.w = 20
        s.pts = [x, y, 0.5, x + w / 2, y, 0.5, x + w, y, 0.5]
        return s
    }
    func labels(_ ed: EditorController) -> [String] { ed.nb.index.sorted { ($0.page, $0.y) < ($1.page, $1.y) }.map(\.label) }

    func testUndoRedoAndErase() {
        let ed = editor()
        ed.commit(hl(100, 100), page: 0)
        ed.commit(hl(100, 200), page: 0)
        ed.commit(hl(100, 300, color: "#FF7FC4"), page: 0)
        ed.commit(hl(100, 400, color: "#86e3a1"), page: 0)
        XCTAssertEqual(labels(ed), ["Answer 1", "Answer 2", "Problem 1"], "a colour with no category isn't filed")
        ed.undo(); ed.undo()
        XCTAssertEqual(labels(ed), ["Answer 1", "Answer 2"], "Undo takes the entry too")
        ed.redo()
        XCTAssertEqual(labels(ed), ["Answer 1", "Answer 2", "Problem 1"])
        // erased, then back
        ed.eraseBegin(); ed.eraseAt(0, 200, 100); ed.eraseEnd()
        XCTAssertEqual(labels(ed), ["Answer 2", "Problem 1"])
        ed.undo()
        XCTAssertEqual(labels(ed), ["Answer 1", "Answer 2", "Problem 1"], "the same entry comes back")
        // no two with one number
        ed.eraseBegin(); ed.eraseAt(0, 200, 100); ed.eraseEnd()
        ed.commit(hl(100, 500), page: 0)
        XCTAssertEqual(labels(ed), ["Answer 2", "Problem 1", "Answer 3"])
    }
    func testMovedPastedAndRecoloured() {
        let ed = editor()
        ed.commit(hl(100, 100), page: 0)
        let id = ed.nb.pages[0].strokes[0].id
        ed.select(0, [id], [])
        ed.moveSelection(to: 1, dx: 0, dy: 50)
        XCTAssertEqual(ed.nb.index.count, 1); XCTAssertEqual(ed.nb.index[0].page, 1); XCTAssertEqual(ed.nb.index[0].y, 140, accuracy: 0.1)
        ed.undo()
        XCTAssertEqual(ed.nb.index[0].page, 0); XCTAssertEqual(ed.nb.index[0].y, 90, accuracy: 0.1)
        ed.select(0, [id], [])
        ed.dup()
        XCTAssertEqual(ed.nb.index.count, 2, "a copy has its own entry")
        XCTAssertEqual(Set(ed.nb.index.map(\.label)).count, 2)
        ed.select(0, [id], [])
        ed.restyleSel(color: "#ff7fc4", scale: nil)
        XCTAssertEqual(ed.nb.index.first { $0.sid == id }?.label, "Problem 1")
        XCTAssertEqual(ed.nb.index.first { $0.sid == id }?.color, "#ff7fc4")
        ed.restyleSel(color: "#7fd4ff", scale: nil)
        XCTAssertNil(ed.nb.index.first { $0.sid == id }, "a colour with no category isn't in the index")
        ed.undo()
        XCTAssertEqual(ed.nb.index.first { $0.sid == id }?.label, "Problem 1")
    }
    func testPagesCopiedAndDeleted() {
        let ed = editor()
        ed.commit(hl(100, 100), page: 0)
        ed.dupPage(0)
        XCTAssertEqual(ed.nb.index.map(\.page).sorted(), [0, 1], "the copy's highlight is in the index too")
        ed.deletePage(0)
        XCTAssertEqual(ed.nb.index.map(\.page), [0])
        ed.undo(); ed.undo()
        XCTAssertEqual(ed.nb.index.map(\.page), [0]); XCTAssertEqual(ed.nb.pages.count, 2)
    }
    func testCuttingAHighlightKeepsOneEntry() {
        let ed = editor()
        ed.commit(hl(100, 100, 400), page: 0)
        Settings.shared.t.er.mode = "precision"
        ed.eraseBegin(); ed.eraseAt(0, 200, 100); ed.eraseEnd()
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 2)
        XCTAssertEqual(ed.nb.index.count, 1)
    }
    func testRemovedEntryStaysOut() {
        let ed = editor()
        ed.commit(hl(100, 100), page: 0)
        ed.removeIndex(ed.nb.index[0].id)
        XCTAssertTrue(ed.nb.index.isEmpty); XCTAssertEqual(ed.nb.pages[0].strokes.count, 1, "the highlight stays")
        ed.commit(hl(100, 300, color: "#86e3a1"), page: 0)
        XCTAssertTrue(ed.nb.index.isEmpty)
        ed.undo(); ed.undo()
        XCTAssertEqual(labels(ed), ["Answer 1"])
    }
    func testCategoriesRenamedRecolouredDeleted() {
        let ed = editor()
        ed.commit(hl(100, 100), page: 0)
        ed.setRules { $0[1].label = "Key idea" }
        XCTAssertEqual(labels(ed), ["Key idea 1"], "what's filed follows the new name")
        ed.setRules { $0[1].label = "" }
        XCTAssertNotNil(ed.smartRule("#ffd60a"), "clearing the name while typing doesn't drop the category")
        ed.setRules { $0[1].label = "Key idea"; $0[1].color = "#7fd4ff" }
        XCTAssertNil(ed.smartRule("#ffd60a"))
        ed.commit(hl(100, 200, color: "#7fd4ff"), page: 0)
        XCTAssertEqual(labels(ed), ["Key idea 1", "Key idea 2"], "old and new colour, one category")
        ed.setRules { $0.remove(at: 1) }
        XCTAssertEqual(ed.nb.index.count, 2, "deleting a category keeps what was filed")
        // a new category in the old colour is its own thing
        ed.setRules { $0.append(SmartRule(color: "#ffd60a", label: "Date", id: UID.make())) }
        XCTAssertEqual(labels(ed), ["Key idea 1", "Key idea 2"])
        ed.commit(hl(100, 300), page: 0)
        XCTAssertEqual(labels(ed), ["Key idea 1", "Key idea 2", "Date 1"])
    }
    func testSimilarNamesDontMix() {
        Settings.shared.t.smart = [SmartRule(color: "#ffd60a", label: "Answer"), SmartRule(color: "#ff7fc4", label: "Answer key")]
        let ed = editor()
        ed.commit(hl(100, 100, color: "#ff7fc4"), page: 0)
        ed.commit(hl(100, 200), page: 0)
        XCTAssertEqual(labels(ed), ["Answer key 1", "Answer 1"])
        XCTAssertEqual(ed.nb.index.map(\.group), ["Answer key", "Answer"])
    }
    func testBrushThatIsntFiledAndComments() {
        let ed = editor()
        var s = hl(100, 100); s.ix = "-"
        ed.commit(s, page: 0)
        XCTAssertTrue(ed.nb.index.isEmpty); XCTAssertNil(ed.nb.pages[0].strokes[0].ix)
        var c = hl(100, 200); c.cm = "1"
        ed.commit(c, page: 0)
        XCTAssertTrue(ed.nb.index.isEmpty, "a comment highlight is a comment, not an entry as well")
        XCTAssertEqual(ed.nb.comments.count, 1)
        ed.undo()
        XCTAssertTrue(ed.nb.comments.isEmpty, "an empty comment goes with its highlight")
        ed.redo()
        XCTAssertEqual(ed.nb.comments.count, 1)
        // one with words in it is never thrown away
        ed.nb.comments[0].text = "why?"
        ed.undo()
        XCTAssertEqual(ed.nb.comments.map(\.text), ["why?"])
        ed.redo()
        // deleting it takes its highlight; Undo brings both back
        ed.cmDelete(ed.nb.comments[0].id)
        XCTAssertTrue(ed.nb.comments.isEmpty); XCTAssertEqual(ed.nb.pages[0].strokes.count, 1)
        ed.undo()
        XCTAssertEqual(ed.nb.comments.map(\.text), ["why?"]); XCTAssertEqual(ed.nb.pages[0].strokes.count, 2)
    }
    func testUndoingAPageKeepsNotesAddedSince() {
        let ed = editor(pages: 2)
        ed.addPage(after: 0)
        ed.addBookmark(page: 2, y: 50, label: "Mine")
        ed.cmNew(0, [10, 10, 50, 30], "#c9a3ff", sid: nil)
        ed.nb.comments[0].text = "keep me"
        ed.undo()
        XCTAssertEqual(ed.nb.pages.count, 2)
        XCTAssertEqual(ed.nb.index.map(\.page), [1], "the bookmark is still there, on its page")
        XCTAssertEqual(ed.nb.comments.map(\.text), ["keep me"])
    }
    func testOldNotebooksAndSettings() throws {
        // saved before entries knew their highlight
        let a = hl(100, 100), b = hl(100, 300)
        let u = dir.appendingPathComponent("Old.snote")
        var nb = Notebook(); nb.pages[0].strokes = [a, b]
        let bb = Geo.bb(a)
        nb.index = [IndexEntry(page: 0, y: bb[1], box: bb, label: "Answer 1", kind: "smart", color: "#ffd60a")]
        try NotebookFile.create(at: u, nb)
        let ed = open(u)
        XCTAssertEqual(ed.nb.index.count, 1); XCTAssertEqual(ed.nb.index[0].sid, a.id)
        ed.eraseBegin(); ed.eraseAt(0, 200, 300); ed.eraseEnd()
        XCTAssertEqual(ed.nb.index.count, 1)
        ed.eraseBegin(); ed.eraseAt(0, 200, 100); ed.eraseEnd()
        XCTAssertTrue(ed.nb.index.isEmpty)
        let old = ##"{"smart":[{"color":"#FFD60A","label":"Answer"}],"hl":{"color":"#ffd60a","w":22,"cap":"round"}}"##
        let t = try JSONDecoder().decode(ToolState.self, from: Data(old.utf8))
        XCTAssertEqual(t.smart.count, 1); XCTAssertEqual(t.smart[0].key, "c#ffd60a"); XCTAssertEqual(t.hl.color, "#ffd60a")
    }
    func testSavedAndOpenedAgain() {
        let ed = editor()
        ed.commit(hl(100, 100), page: 1); ed.flush()
        let again = open(ed.pkg)
        XCTAssertEqual(again.nb.index, ed.nb.index)
        XCTAssertEqual(again.nb.pages[1].strokes[0].ix, "c#ffd60a")
    }
    func testWordsUnderAHighlight() {
        let line = OCRLine(text: "energy is conserved always", box: [100, 90, 360, 110])
        XCTAssertEqual(IndexText.under(hl(100, 100, 90), IndexText.words(line)), "energy is")
        XCTAssertNil(IndexText.under(hl(100, 160, 90), IndexText.words(line)))
    }
    func testColoursOnceAndCategoriesShown() {
        var t = ToolState(); t.chl = ["#FFD60A", "#123456"]
        let l = t.hlSwatches()
        XCTAssertEqual(l.count, Set(l.map { $0.lowercased() }).count)
        for r in t.smart { XCTAssertTrue(l.contains { $0.lowercased() == r.color.lowercased() }, "\(r.label)'s colour can be picked") }
        var two = [SmartRule(color: "#c9a3ff", label: ""), SmartRule(color: "#c9a3ff", label: "")]
        SmartRule.settle(&two)
        XCTAssertNotEqual(two[0].key, two[1].key)
    }
    func testPrivateHighlightsArentShared() {
        let ed = editor()
        ed.commit(hl(100, 100), page: 0); ed.commit(hl(100, 200), page: 0)
        ed.nb.pages[0].strokes[0].pv = true
        XCTAssertEqual(ed.nb.sharedIndex.map(\.label), ["Answer 2"])
        XCTAssertEqual(ed.sharedCopy().index.count, 1); XCTAssertEqual(ed.nb.index.count, 2)
    }
}
