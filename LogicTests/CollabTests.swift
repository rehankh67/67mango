import XCTest
@testable import SuperiorNotes

/// Sharing: sealing, the changes that go out and come in, your own Undo, structure and notes, invites.
@MainActor
final class CollabTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("cl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    func editor(_ nb: Notebook) -> EditorController {
        let u = dir.appendingPathComponent("C\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "C", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func line(_ x: Double) -> Stroke { var s = Stroke(); s.pts = [x, 100, 0.5, x + 50, 120, 0.5]; return s }

    func testSealRoundTrip() {
        let k = Seal.newKey(), key = Seal.key(k)!
        let box = Seal.seal(Data("hello".utf8), key)!
        XCTAssertEqual(String(data: Seal.open(box, key)!, encoding: .utf8), "hello")
        XCTAssertNil(Seal.open(box, Seal.key(Seal.newKey())!), "another key can't open it")
        XCTAssertNil(Seal.key("short"))
    }
    func testChangesGoOutAndComeIn() {
        var nb = Notebook(); nb.pages = [Page(), Page()]
        let a = editor(nb), b = editor(nb)
        // a writes a line
        let before = a.snap(0)
        a.nb.pages[0].strokes.append(line(100))
        let ds = a.shareStep([before])
        XCTAssertEqual(ds.count, 1)
        XCTAssertEqual(ds[0].added.first?.by, Me.id, "new ink is stamped with who wrote it")
        // b gets it
        b.applyRemote(CollabOp(by: "other", k: "d", d: ds.map(\.wire)), at: Date(), quiet: true)
        XCTAssertEqual(b.nb.pages[0].strokes.count, 1)
        XCTAssertEqual(b.nb.pages[0].strokes[0].id, a.nb.pages[0].strokes[0].id)
        // a changes it (same id): b's copy is replaced, not doubled
        let b2 = a.snap(0)
        a.nb.pages[0].strokes[0].color = "#ff0000"
        let ds2 = a.shareStep([b2])
        XCTAssertEqual(ds2[0].wire.dS, nil, "a change replaces; nothing to delete")
        b.applyRemote(CollabOp(by: "other", k: "d", d: ds2.map(\.wire)), at: Date(), quiet: true)
        XCTAssertEqual(b.nb.pages[0].strokes.count, 1); XCTAssertEqual(b.nb.pages[0].strokes[0].color, "#ff0000")
        // private ink never leaves
        let b3 = a.snap(0)
        var secret = line(300); secret.pv = true
        a.nb.pages[0].strokes.append(secret)
        let ds3 = a.shareStep([b3])
        XCTAssertTrue(a.shareable(ds3[0].wire).isEmpty)
    }
    func testOwnUndoLeavesOthersAlone() {
        var nb = Notebook(); nb.pages = [Page()]
        let e = editor(nb)
        let before = e.snap(0)
        e.nb.pages[0].strokes.append(line(100))
        let mine = e.shareStep([before])
        // someone else writes after
        var theirs = line(400); theirs.by = "them"
        e.applyRemote(CollabOp(by: "them", k: "d", d: [PageDelta(p: e.nb.pages[0].id, aS: [theirs])]), at: Date(), quiet: true)
        XCTAssertEqual(e.nb.pages[0].strokes.count, 2)
        // undo mine: theirs stays
        for d in mine.map(\.inverted) { e.applyUndoDelta(d) }
        XCTAssertEqual(e.nb.pages[0].strokes.map(\.by), ["them"])
        // redo
        for d in mine { e.applyUndoDelta(d) }
        XCTAssertEqual(e.nb.pages[0].strokes.count, 2)
    }
    func testStructureAndNotes() {
        var nb = Notebook(); nb.pages = [Page(), Page()]
        let e = editor(nb)
        let ids = e.nb.pages.map(\.id)
        var fresh = Page(); fresh.h = 500
        e.applyRemote(CollabOp(by: "x", k: "s", s: Structure(order: [ids[1], fresh.id, ids[0]], props: [fresh.id: PageProps(h: 500)], add: [fresh])), at: Date(), quiet: true)
        XCTAssertEqual(e.nb.pages.map(\.id), [ids[1], fresh.id, ids[0]])
        XCTAssertEqual(e.nb.pages[1].height, 500)
        e.applyRemote(CollabOp(by: "x", k: "m", m: MetaOp(comments: [Comment(page: 0, y: 10, text: "hi")], tasks: [TaskItem(title: "#1", status: "stuck")])), at: Date(), quiet: true)
        XCTAssertEqual(e.nb.comments.count, 1); XCTAssertEqual(e.nb.tasks?.first?.status, "stuck")
        XCTAssertEqual(e.lastMeta, e.metaNow, "what came in isn't sent back out")
    }
    func testInviteLinks() {
        let k = Seal.newKey()
        let u = URL(string: "superiornotes://join?k=v&r=ABCDEFGHIJKL&t=TOKENTOKENTOKENTOKEN12&x=\(k)")!
        let inv = CollabShare.invite(u)
        XCTAssertEqual(inv?.room, "ABCDEFGHIJKL"); XCTAssertEqual(inv?.kind, "v")
        XCTAssertNil(CollabShare.invite(URL(string: "superiornotes://join?r=A&t=B&x=bad")!))
        let r = ShareRec(room: "ROOM123456", kind: "n", role: "owner", token: "o", edit: "EDITTOKEN", view: "VIEWTOKEN", key: k, name: "N")
        XCTAssertEqual(CollabWire.link(r, view: true)?.absoluteString.contains("/v/ROOM123456~VIEWTOKEN#"), true)
        XCTAssertEqual(CollabWire.link(r, view: false)?.absoluteString.contains("/j/ROOM123456~EDITTOKEN#\(k)"), true)
    }
    func testSharedBoardsGetRoomFirst() {
        var nb = Notebook(); nb.board = true; nb.pages = [Page.board("B")]
        nb.pages[0].strokes = [line(400)]
        let e = editor(nb)
        e.roomyForSharing()
        XCTAssertEqual(e.nb.pages[0].bs, 24)
        let s = e.nb.pages[0].strokes[0], b = Geo.bb(s)
        XCTAssertEqual(b[2] - b[0] - s.w, 50.0 / 3, accuracy: 0.01, "same size on screen")
        XCTAssertEqual((b[0] + b[2]) / 2, 400, accuracy: 30, "near the middle")
        XCTAssertGreaterThanOrEqual(e.nb.pages[0].height, 600)
    }

    /// Two people add a page at the same moment: both stay, in the same order on both iPads. (One was deleted, with its ink.)
    func testPagesAddedAtTheSameTimeBothStay() {
        var nb = Notebook(); nb.pages = [Page(), Page(), Page()]
        let base = nb.pages
        for (x, y) in [(1, 1), (1, 2), (3, 0), (0, 0)] {
            let a = editor(nb), b = editor(nb)
            var pa = Page(), pb = Page(); pa.strokes = [line(10)]; pb.strokes = [line(90)]
            a.nb.pages.insert(pa, at: x); b.nb.pages.insert(pb, at: y)
            func op(_ e: EditorController, _ add: Page) -> CollabOp { CollabOp(by: "x", k: "s", s: Structure(order: e.nb.pages.map(\.id), props: [:], add: [add], cut: [])) }
            let fromA = op(a, pa), fromB = op(b, pb)
            a.applyRemote(fromB, at: Date(), quiet: true); b.applyRemote(fromA, at: Date(), quiet: true)
            XCTAssertEqual(a.nb.pages.map(\.id), b.nb.pages.map(\.id), "added at \(x) and \(y)")
            XCTAssertEqual(Set(a.nb.pages.map(\.id)), Set(base.map(\.id) + [pa.id, pb.id])); XCTAssertEqual(a.nb.pages.reduce(0) { $0 + $1.strokes.count }, 2)
        }
        // a page that was removed goes, and an older app version's list still counts as the whole list
        let c = editor(nb)
        c.applyRemote(CollabOp(by: "x", k: "s", s: Structure(order: [base[0].id, base[2].id], props: [:], cut: [base[1].id])), at: Date(), quiet: true)
        XCTAssertEqual(c.nb.pages.map(\.id), [base[0].id, base[2].id])
        c.applyRemote(CollabOp(by: "old", k: "s", s: Structure(order: [base[2].id], props: [:])), at: Date(), quiet: true)
        XCTAssertEqual(c.nb.pages.map(\.id), [base[2].id])
    }
    /// The room's full copy, then what you wrote offline put back on top.
    func testOfflineInkSurvivesAFullCopy() async {
        var nb = Notebook(); nb.pages = [Page()]
        let me = editor(nb), id = nb.pages[0].id
        let before = me.snap(0); me.nb.pages[0].strokes.append(line(100))
        let mine = CollabOp(by: Me.id, k: "d", d: me.shareStep([before]).map(\.wire))
        var theirs = nb; theirs.pages[0].strokes = [line(500)]
        await me.replaceShared(theirs)
        XCTAssertEqual(me.nb.pages[0].strokes.count, 1)
        me.applyRemote(mine, at: Date(), quiet: true)
        XCTAssertEqual(me.nb.pages[0].strokes.count, 2); XCTAssertEqual(me.nb.pages[0].id, id)
        me.applyRemote(mine, at: Date(), quiet: true); XCTAssertEqual(me.nb.pages[0].strokes.count, 2, "twice is the same as once")
    }

    /// An editor joined to a room that's never connected to: what it would send waits.
    private func joined(_ nb: Notebook) -> EditorController {
        let room = "TEST\(UID.make())"
        ShareStore.shared.put(ShareRec(room: room, kind: "n", role: "owner", token: "t", key: Seal.newKey(), name: "T"))
        let e = editor(nb), c = CollabClient(room: room)
        c?.editor = e; e.collab = c; e.lastMeta = e.metaNow
        addTeardownBlock { @MainActor in e.collab = nil; ShareStore.shared.remove(room) }
        return e
    }
    /// Undoing a page you added takes back that page and nothing anyone else did. (It put the old pages back whole.)
    func testUndoOfAPageStepKeepsOthersWork() {
        var nb = Notebook(); nb.pages = [Page(), Page()]
        nb.comments = [Comment(page: 1, y: 10, text: "second")]
        let e = joined(nb), ids = nb.pages.map(\.id)
        XCTAssertNotNil(e.collab)
        let added = Page()
        e.rearrange([e.nb.pages[0], added, e.nb.pages[1]], "Added page")
        XCTAssertEqual(e.nb.comments[0].page, 2)
        // a friend writes on page 1, adds a page at the end and comments on it
        let theirs = Page()
        e.applyRemote(CollabOp(by: "them", k: "d", d: [PageDelta(p: ids[0], aS: [line(300)])]), at: Date(), quiet: true)
        e.applyRemote(CollabOp(by: "them", k: "s", s: Structure(order: [ids[0], added.id, ids[1], theirs.id], props: [:], add: [theirs], cut: [])), at: Date(), quiet: true)
        var c = Comment(page: 9, y: 5, text: "theirs"); c.pid = theirs.id
        var m = MetaOp(); m.v = 2; m.dc = ListDelta([], [c])
        e.applyRemote(CollabOp(by: "them", k: "m", m: m), at: Date(), quiet: true)
        e.undo()
        XCTAssertEqual(e.nb.pages.map(\.id), [ids[0], ids[1], theirs.id]); XCTAssertEqual(e.nb.pages[0].strokes.count, 1, "their ink stays")
        XCTAssertEqual(e.nb.comments.map(\.page), [1, 2], "comments stay with their pages"); XCTAssertNil(e.nb.comments[1].pid)
        e.redo()
        XCTAssertEqual(e.nb.pages.map(\.id), [ids[0], added.id, ids[1], theirs.id]); XCTAssertEqual(e.nb.pages[0].strokes.count, 1)
        // deleting a page and taking that back brings it back with its ink and comment
        e.nb.pages[2].strokes = [line(50)]
        e.deletePages([ids[1]]); XCTAssertEqual(e.nb.comments.map(\.text), ["theirs"])
        e.undo()
        XCTAssertEqual(e.nb.pages.map(\.id), [ids[0], added.id, ids[1], theirs.id]); XCTAssertEqual(e.nb.pages[2].strokes.count, 1)
        XCTAssertEqual(Set(e.nb.comments.map { "\($0.text) \($0.page)" }), ["second 2", "theirs 3"])
        // sharing ends in between: the page still comes back
        e.deletePages([ids[1]]); XCTAssertEqual(e.nb.pages.count, 3)
        e.collab = nil; e.undo()
        XCTAssertEqual(e.nb.pages.map(\.id), [ids[0], added.id, ids[1], theirs.id]); XCTAssertEqual(e.nb.pages[2].strokes.count, 1)
    }
    /// Paper someone changed, and a frame they added, aren't taken back with your page.
    func testUndoOfAPageStepLeavesPaperAndFramesAlone() {
        var nb = Notebook(); nb.pages = [Page(), Page()]
        let e = joined(nb), ids = nb.pages.map(\.id), before = e.nb.pages
        let mine = BoardFrame(x: 1, y: 1, w: 100)
        e.nb.pages.append(Page()); e.nb.frames = [mine]
        e.pushStructural(before, "Added", frames: .some(nil))
        let now = e.nb.pages.map(\.id)
        e.applyRemote(CollabOp(by: "them", k: "s", s: Structure(order: now, props: [ids[1]: PageProps(paper: "lined")], cut: [])), at: Date(), quiet: true)
        let theirs = BoardFrame(x: 9, y: 9, w: 50)
        e.nb.frames?.append(theirs)
        e.undo()
        XCTAssertEqual(e.nb.pages.map(\.id), ids); XCTAssertEqual(e.nb.pages[1].paper, "lined"); XCTAssertEqual(e.nb.frames?.map(\.id), [theirs.id])
        e.redo()
        XCTAssertEqual(e.nb.pages.map(\.id), now); XCTAssertEqual(Set((e.nb.frames ?? []).map(\.id)), [mine.id, theirs.id])
    }
    /// A step that changes what's on a page as well as the page list sends both.
    func testPageStepSendsWhatChangedOnPages() {
        var nb = Notebook(); nb.pages = [Page()]
        let e = joined(nb), before = e.nb.pages
        e.nb.pages[0].images = [PageObject(kind: "text", x: 1, y: 1, w: 50, h: 20, text: "placed")]; e.nb.pages.append(Page())
        e.pushStructural(before, "Added picture")
        e.applyRemote(CollabOp(by: "them", k: "d", d: [PageDelta(p: nb.pages[0].id, aS: [line(9)])]), at: Date(), quiet: true)
        e.undo()
        XCTAssertEqual(e.nb.pages.count, 1); XCTAssertTrue(e.nb.pages[0].images.isEmpty); XCTAssertEqual(e.nb.pages[0].strokes.count, 1)
        e.redo(); XCTAssertEqual(e.nb.pages[0].images.count, 1); XCTAssertEqual(e.nb.pages.count, 2); XCTAssertEqual(e.nb.pages[0].strokes.count, 1)
    }
}
