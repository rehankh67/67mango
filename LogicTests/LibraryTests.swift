import XCTest
import CryptoKit
import PDFKit
@testable import SuperiorNotes

/// The library, saving, export and import: names, moving, deleting and bringing back, locks, versions, backups, search.
@MainActor
final class LibraryTests: XCTestCase {
    var dir: URL!
    var made: [String] = []
    var before = ToolState()
    var key: SymmetricKey?
    var lib: Library { Library.shared }

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        made = []; before = Settings.shared.t; key = Vault.key
        Vault.key = nil
    }
    override func tearDown() async throws {
        for id in made { lib.delete(id) }
        Settings.shared.t = before; Vault.key = key
        try? FileManager.default.removeItem(at: dir)
    }
    /// A folder of its own in the library, taken away afterwards.
    func folder(_ name: String = "T") -> String {
        let id = lib.newFolder("\(name) \(UUID().uuidString.prefix(6))", in: nil, meta: FolderMeta()); made.append(id); return id
    }
    func line(_ p: [Double], tool: String = "pen") -> Stroke { var s = Stroke(); s.tool = tool; s.pts = p; return s }

    // MARK: names
    func testNamesTheDiskTakes() {
        XCTAssertEqual(FileNames.clean("HW 1/2: a"), "HW 1-2- a")
        XCTAssertEqual(FileNames.clean("  "), "Untitled")
        XCTAssertFalse(FileNames.clean(".5 mm beam").hasPrefix("."), "a hidden file isn't in the library")
        XCTAssertEqual(FileNames.clean("one\ntwo"), "one two")
        XCTAssertLessThanOrEqual(FileNames.bytes(FileNames.clean(String(repeating: "📐", count: 300))), 200)
        XCTAssertLessThanOrEqual(FileNames.bytes(FileNames.clean(String(repeating: "é", count: 300))), 200)
        XCTAssertEqual(FileNames.folder("Old.snote"), "Old snote")
        XCTAssertEqual(FileNames.folder("Lab 1.2"), "Lab 1.2")
        let l = ["Physics 2", "Physics/Labs", "Physics", "Physics 10"].sorted(by: FileNames.before)
        XCTAssertEqual(l, ["Physics", "Physics/Labs", "Physics 2", "Physics 10"])
    }
    func testLongAndDottedNamesStayInTheLibrary() throws {
        let f = folder()
        let a = try XCTUnwrap(lib.newNotebook(String(repeating: "é", count: 400), in: f, paper: nil)), b = try XCTUnwrap(lib.newNotebook(".hidden", in: f, paper: nil))
        XCTAssertNotNil(lib.items[a]); XCTAssertNotNil(lib.items[b])
        XCTAssertNotNil(lib.trash(a), "a long name can be deleted too")
        for t in lib.trashed() where t.parent == f { lib.purge(t) }
    }
    func testRenamingToTheSameNameChangesNothing() throws {
        let id = try XCTUnwrap(lib.newNotebook("HW 3", in: folder(), paper: nil))
        XCTAssertEqual(lib.rename(id, to: "HW 3"), id)
        XCTAssertEqual(lib.rename(id, to: " HW 3 "), id)
    }
    func testFoldersWithDotsKeepTheirNames() throws {
        let f = folder(), g = lib.newFolder("Lab 1.2", in: f, meta: FolderMeta())
        lib.duplicate(g)
        XCTAssertNotNil(lib.items[f + "/Lab 1.2 copy"])
        let t = try XCTUnwrap(lib.trash(g))
        lib.restore(t)
        XCTAssertEqual(lib.items[g]?.name, "Lab 1.2")
    }

    // MARK: moving and deleting
    func testMoveSaysWhereItWent() throws {
        let f = folder(), g = lib.newFolder("In", in: f, meta: FolderMeta())
        let old = try XCTUnwrap(lib.newNotebook("HW", in: g, paper: nil)), id = try XCTUnwrap(lib.newNotebook("HW", in: f, paper: nil))
        let n = try XCTUnwrap(lib.move(id, to: g))
        XCTAssertNotEqual(n, old, "not the one that was there"); XCTAssertEqual(lib.items[n]?.name, "HW 2")
        XCTAssertEqual(lib.move(g, to: g), g, "a folder can't go into itself"); XCTAssertNotNil(lib.items[g])
    }
    func testOpenNotebookKeepsItsPageThroughARename() throws {
        let id = try XCTUnwrap(lib.newNotebook("Pages", in: folder(), paper: nil)), it = try XCTUnwrap(lib.items[id])
        let ed = EditorController(item: it); UIState.shared.editors.add(ed)
        for _ in 0..<4 { ed.addPage() }
        ed.curPage = 3
        let n = try XCTUnwrap(lib.rename(id, to: "Pages again"))
        ed.close()
        let now = try XCTUnwrap(lib.items[n])
        XCTAssertEqual(LastPage.get(now.url), 3)
        XCTAssertEqual(LastPage.get(it.url), 0, "nothing is left at the old name")
    }
    func testLeavingTheAppRemembersThePage() throws {
        let id = try XCTUnwrap(lib.newNotebook("Long", in: folder(), paper: nil)), it = try XCTUnwrap(lib.items[id])
        let ed = EditorController(item: it); UIState.shared.editors.add(ed)
        for _ in 0..<3 { ed.addPage() }
        ed.curPage = 2; ed.backgrounded()
        XCTAssertEqual(LastPage.get(it.url), 2)
    }
    func testDeletedThingsComeBackLockedAndStarred() throws {
        let f = folder(), id = try XCTUnwrap(lib.newNotebook("Diary", in: f, paper: nil))
        Settings.shared.t.locked.append(id); lib.toggleStar(id)
        let t = try XCTUnwrap(lib.trash(id))
        let other = try XCTUnwrap(lib.newNotebook("Diary", in: f, paper: nil))
        XCTAssertEqual(other, id); XCTAssertFalse(Locks.isLocked(other), "a new notebook with that name isn't locked")
        lib.restore(t)
        let back = f + "/Diary 2.snote"
        XCTAssertNotNil(lib.items[back]); XCTAssertTrue(Locks.isLocked(back)); XCTAssertTrue(lib.isStarred(back))
    }
    func testOutOfALockedFolderStaysLocked() throws {
        let f = folder(), g = lib.newFolder("Private", in: f, meta: FolderMeta()), id = try XCTUnwrap(lib.newNotebook("A", in: g, paper: nil))
        Settings.shared.t.locked.append(g)
        XCTAssertTrue(Locks.blocked(id))
        let n = try XCTUnwrap(lib.move(id, to: f))
        XCTAssertTrue(Locks.blocked(n))
    }
    func testWaitingRecordingFollowsItsNotebook() throws {
        let u = Recorder.dir.appendingPathComponent("test-\(UUID().uuidString).aac.json")
        defer { try? FileManager.default.removeItem(at: u) }
        let clip = AudioClip(file: "x.aac", start: 1, name: "Recording 1")
        try JSONEncoder().encode(Recorder.Waiting(item: "Old folder/A.snote", clip: clip)).write(to: u)
        Recorder.shared.moved("Old folder", to: "New folder")
        XCTAssertEqual(try JSONDecoder().decode(Recorder.Waiting.self, from: Data(contentsOf: u)).item, "New folder/A.snote")
    }

    // MARK: versions, backups
    func testVersionGoesBackIntoANotebookThatCantBeRead() throws {
        let id = try XCTUnwrap(lib.newNotebook("Broken", in: folder(), paper: nil)), u = try XCTUnwrap(lib.items[id]).url
        XCTAssertTrue(NotebookFile.update(u) { nb in nb.pages = [Page(), Page(), Page()]; return true })
        NotebookFile.queue.sync { NotebookFile.snapshot(u, pages: 3, force: true) }
        let v = try XCTUnwrap(NotebookFile.versions(u).first)
        NotebookFile.forget()
        for n in [NotebookFile.mainName, NotebookFile.backupName] { try Data("{not a notebook".utf8).write(to: u.appendingPathComponent(n)) }
        XCTAssertTrue(lib.restoreClosed(id, v))
        NotebookFile.forget()
        let r = NotebookFile.read(u)
        XCTAssertEqual(r.state, .ok); XCTAssertEqual(r.nb.pages.count, 3)
        let kept = try FileManager.default.contentsOfDirectory(atPath: u.path).filter { $0.hasPrefix("notebook.unreadable-") }
        XCTAssertFalse(kept.isEmpty, "the unreadable file is kept")
    }
    func testBackupBringsBackNamesEndingInADot() async throws {
        let root = dir.appendingPathComponent("lib"), u = root.appendingPathComponent("Lab 1..snote")
        try NotebookFile.create(at: u, Notebook())
        let out = dir.appendingPathComponent("b.snbackup")
        XCTAssertTrue(Backup.write(to: out, root: root, settings: Data()))
        let was = Set(lib.items.keys)
        Backup.restore(out)
        for _ in 0..<100 where !lib.items.values.contains(where: { !was.contains($0.id) && $0.type == .notebook }) { try await Task.sleep(for: .milliseconds(100)) }
        let new = lib.items.values.filter { !was.contains($0.id) }
        made += new.filter { $0.parent == nil }.map(\.id)
        XCTAssertEqual(new.first { $0.type == .notebook }?.name, "Lab 1.")
    }

    // MARK: search
    func testSearchSnippetsAndTakenOutPDFPages() throws {
        XCTAssertTrue(Search.snip("İİİİİİİİ torque", "torque").contains("torque"), "letters that change length in lower case")
        XCTAssertTrue(Search.snip("300 \u{212A} torque", "torque").contains("torque"))
        let u = dir.appendingPathComponent("P.snote")
        var nb = Notebook(); nb.isPDF = true
        nb.pages = [0, 2].map { k in var p = Page(); p.pdf = k; return p }          // the PDF's second page was deleted
        try NotebookFile.create(at: u, nb)
        try JSONEncoder().encode(["alpha", "beta", "gamma"]).write(to: u.appendingPathComponent("text.json"))
        let it = Item(id: "P.snote", type: .pdf, name: "P", parent: nil, url: u, created: Date(), modified: Date())
        XCTAssertEqual(Search.run("gamma", docs: [it]).map(\.page), [1])
        XCTAssertTrue(Search.run("beta", docs: [it]).isEmpty, "not on a page that isn't there")
    }

    // MARK: export
    func testEditableInkOnBookletPagesAndDots() throws {
        let u = dir.appendingPathComponent("B.snote")
        var nb = Notebook(); var p = Page(); p.bk = true; p.bs = 2; p.h = 517.5
        p.strokes = [line([500, 100, 0.5, 700, 100, 0.5]), line([100, 50, 0.5])]
        nb.pages = [p]; nb.comments = [Comment(page: 1, y: 5, text: "second")]
        var q = Page(); q.strokes = []; nb.pages.append(q)
        try NotebookFile.create(at: u, nb)
        var o = ExportOptions(); o.paper = false; o.marks = false
        let whole = try XCTUnwrap(PDFDocument(data: ExportKit.editablePDF(nb, pkg: u, pages: [0], o: o)))
        let ink = try XCTUnwrap(whole.page(at: 0)).annotations.filter { $0.type == "Ink" }
        XCTAssertEqual(ink.count, 2, "the dot is there too")
        XCTAssertEqual(ink.map(\.bounds.midX).max() ?? 0, 600 * 1224 / 800, accuracy: 2, "where it was written")
        o.splitBk = true
        let halves = try XCTUnwrap(PDFDocument(data: ExportKit.editablePDF(nb, pkg: u, pages: [0], o: o)))
        XCTAssertEqual(halves.pageCount, 2)
        XCTAssertEqual(halves.page(at: 0)?.annotations.filter { $0.type == "Ink" }.count, 1)
        let right = try XCTUnwrap(halves.page(at: 1)).annotations.filter { $0.type == "Ink" }
        XCTAssertEqual(right.count, 1); XCTAssertEqual(right.first?.bounds.midX ?? 0, 200 * 612 / 400, accuracy: 2)
        XCTAssertEqual(ExportKit.sheets(nb, [0, 1], o).map(\.page), [0, 0, 1], "the page after a split one is the third")
    }
    func testPageRangesStaySmall() {
        XCTAssertEqual(ExportDialog.parse("1-99999999999", count: 3), [0, 1, 2])
        XCTAssertEqual(ExportDialog.parse("12-", count: 3), [])
        XCTAssertEqual(ExportDialog.parse("1–2", count: 3), [0, 1])
    }

    // MARK: import
    func testPasswordPDFSaysSo() throws {
        let u = dir.appendingPathComponent("N.snote")
        try NotebookFile.create(at: u, Notebook())
        let d = ExportKit.protect(Exporter.pdf(Notebook(), pkg: u, pages: [0], o: ExportOptions()), password: "pw")
        let src = dir.appendingPathComponent("Secret.pdf"); try d.write(to: src)
        XCTAssertThrowsError(try NotebookFile.createPDF(at: dir.appendingPathComponent("S.snote"), from: src, paper: "blank")) { e in
            XCTAssertTrue(e.localizedDescription.contains("password"))
        }
    }
    func testOldWindowsZipNames() throws {
        let u = dir.appendingPathComponent("z.zip"), z = try XCTUnwrap(ZipWriter(u))
        z.add("resum_.txt", Data("hi".utf8)); XCTAssertTrue(z.close())
        var b = [UInt8](try Data(contentsOf: u))
        for k in b.indices where b[k] == UInt8(ascii: "_") { b[k] = 0x82 }          // é in the old DOS letters
        XCTAssertEqual(Zip.entries(Data(b))?.map(\.name), ["resumé.txt"])
    }

    // MARK: the AI service
    func testErrorsSentAsAnswersAreShown() {
        let fine: [String: Any] = ["error": NSNull(), "model": "m"], e: [String: Any] = ["message": "Out of credit", "code": 402], bad: [String: Any] = ["error": e]
        XCTAssertNil(AI.refused(fine))
        XCTAssertEqual(AI.refused(bad)?.errorDescription?.contains("Out of credit"), true)
    }
    func testAIOffSendsNothing() async {
        let was = Power.aiOff; Power.aiOff = true; defer { Power.aiOff = was }
        do { _ = try await AI.chat([]); XCTFail("sent") } catch { XCTAssertTrue(error.localizedDescription.contains("off")) }
    }
    func testGroupListOrder() {
        func it(_ n: String, _ t: ItemType) -> Item { Item(id: n, type: t, name: n, parent: nil, url: dir, created: Date(), modified: Date()) }
        XCTAssertEqual(GroupPanel.listed([it("HW 10", .notebook), it("Book", .pdf), it("HW 2", .notebook)]).map(\.name), ["HW 2", "HW 10", "Book"])
    }
}
