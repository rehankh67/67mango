import XCTest
import AVFoundation
@testable import SuperiorNotes

/// Units, links between notes, the ruler, recordings, backups and storage.
@MainActor
final class FeatureTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    func editor(pages: Int = 2) -> EditorController {
        var nb = Notebook(); nb.pages = (0..<pages).map { _ in Page() }
        let u = dir.appendingPathComponent("F\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "F", parent: nil, url: u, created: Date(), modified: Date()))
    }
    func line(_ x: Double, _ y: Double = 100) -> Stroke { var s = Stroke(); s.pts = [x, y, 0.5, x + 50, y + 20, 0.5]; return s }

    func testUnits() {
        func ok(_ q: String, _ a: String, line: UInt = #line) {
            guard case .success(let r) = Units.solve(q) else { return XCTFail("\(q) gave no answer", line: line) }
            XCTAssertEqual(r.main, a, q, line: line)
        }
        func no(_ q: String, line: UInt = #line) { if case .success(let r) = Units.solve(q) { XCTFail("\(q) = \(r.main)", line: line) } }
        ok("4.5 kN / 12 mm²", "375 MPa"); ok("12 in to mm", "304.8 mm"); ok("2 kg · 9.81 m/s²", "19.62 N"); ok("3.75 kN × cos(45°)", "2.6517 kN")
        ok("25 °C to °F", "77 °F"); ok("20 °C - 5 °C to °F", "27 °F"); ok("100 psi to kPa", "689.48 kPa"); ok("10 V / 2 kΩ", "5 mA"); ok("4.5 kN/12 mm² = 3", "375 MPa")
        ok("sqrt(2 * 9.81 m/s^2 * 5 m)", "9.9045 m/s"); ok("1500 lbf to kN", "6.6723 kN"); ok("π (25 mm)²", "1963.5 mm²")
        no("3 m + 2 kN"); no("5 kN to mm"); no("5 / 0"); no(""); no("3 bananas"); no("sin(5 m)"); no("(")
        XCTAssertEqual(UnitCard.offers("375 MPa").contains("ksi"), true)
    }
    func testLinksPointAtPagesAndFollow() {
        let l = EditorController.noteLink("ES 201/HW #3.snote", page: "abc")
        XCTAssertEqual(EditorController.readLink(l)?.id, "ES 201/HW #3.snote"); XCTAssertEqual(EditorController.readLink(l)?.page, "abc")
        XCTAssertNil(EditorController.readLink("https://a.b/#c"))
        let ed = editor(); ed.commit(line(100), page: 0)
        let s = ed.nb.pages[0].strokes[0].id
        ed.select(0, [s], [])
        ed.linkSel(to: ed.itemID, page: ed.nb.pages[1].id)
        let o = ed.nb.pages[0].images[0]
        XCTAssertEqual(o.kind, "link"); XCTAssertEqual(o.grp, ed.nb.pages[0].strokes[0].grp, "moves with its ink")
        XCTAssertNotNil(ed.linkAt(0, 120, 110))
        // linking again replaces it; removing it leaves the ink
        ed.select(0, [s], []); XCTAssertNotNil(ed.selLink, "picking up the ink picks up its link")
        ed.linkSel(to: "other.snote", page: "p"); XCTAssertEqual(ed.nb.pages[0].images.count, 1)
        ed.select(0, [s], []); ed.unlinkSel()
        XCTAssertTrue(ed.nb.pages[0].images.isEmpty); XCTAssertEqual(ed.nb.pages[0].strokes.count, 1)
        ed.undo(); XCTAssertEqual(ed.nb.pages[0].images.count, 1)
    }
    func testRulerKeepsLinesStraight() {
        for deg in [0.0, 30, 90, -45, 170] {
            let c = CGPoint(x: 500, y: 400), a = -deg * .pi / 180, u = CGVector(dx: cos(a), dy: sin(a))
            // start 5 points off one edge, then wander
            let start = CGPoint(x: c.x + u.dx * 100 - u.dy * 43, y: c.y + u.dy * 100 + u.dx * 43)
            guard let e = RulerEdge(center: c, deg: deg, half: 38, start: start, reach: 16) else { return XCTFail("\(deg)° not caught") }
            var last: CGPoint?
            for k in 0..<20 {
                let p = e.on(CGPoint(x: start.x + u.dx * CGFloat(k) * 9 + CGFloat(k % 5) * 3, y: start.y + u.dy * CGFloat(k) * 9 - CGFloat(k % 3) * 4), gap: 1)
                let off = (p.x - c.x) * -u.dy + (p.y - c.y) * u.dx
                XCTAssertEqual(off, 39, accuracy: 0.001, "on the edge, at \(deg)°")
                if let l = last { XCTAssertGreaterThan(hypot(p.x - l.x, p.y - l.y), 0) }
                last = p
            }
        }
        XCTAssertNil(RulerEdge(center: .zero, deg: 0, half: 38, start: CGPoint(x: 0, y: 70), reach: 16), "too far away: an ordinary line")
        let r = RulerView()
        r.turn(to: 44.2); XCTAssertEqual(r.deg, 45, "settles on 15° steps"); r.turn(to: 50); XCTAssertEqual(r.deg, 50); r.turn(to: 181); XCTAssertEqual(r.deg, 180, accuracy: 0.001)
    }
    func testTappedInkFindsItsMoment() {
        let ed = editor()
        var a = line(100), b = line(400); a.at = 1000; b.at = 1060
        ed.nb.pages[0].strokes = [a, b, line(600)]
        XCTAssertNil(ed.heardAt(0, 120, 110), "nothing recorded")
        ed.nb.audio = [AudioClip(file: "x.aac", start: 990, dur: 100, name: "R")]
        XCTAssertEqual(ed.heardAt(0, 120, 110), 1000); XCTAssertEqual(ed.heardAt(0, 425, 110), 1060)
        XCTAssertNil(ed.heardAt(0, 120, 600))
        ed.changed(); ed.flush(); NotebookFile.forget()
        XCTAssertEqual(NotebookFile.load(ed.pkg).audio?.first?.dur, 100); XCTAssertEqual(NotebookFile.load(ed.pkg).pages[0].strokes[0].at, 1000)
        XCTAssertNil(ed.sharedCopy().audio, "recordings never go to other people")
    }
    func testBackupIsWholeAndHasNoKey() throws {
        let root = dir.appendingPathComponent("lib"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var nb = Notebook(); nb.pages[0].strokes = [line(10)]
        try NotebookFile.create(at: root.appendingPathComponent("A.snote"), nb)
        Settings.shared.t.remoteKey = "secretsecretsecretsecretsecret"
        let s = Backup.settingsData()
        XCTAssertFalse(String(decoding: s, as: UTF8.self).contains("secretsecret"))
        let out = dir.appendingPathComponent("b.snbackup")
        XCTAssertTrue(Backup.write(to: out, root: root, settings: s))
        let d = try Data(contentsOf: out), es = Zip.entries(d) ?? []
        XCTAssertTrue(es.contains { $0.name == "library/A.snote/notebook.json" }); XCTAssertTrue(es.contains { $0.name == "settings.json" })
        XCTAssertGreaterThan(Backup.size(root), 100); XCTAssertLessThan(abs(Backup.changed(root).timeIntervalSinceNow), 60)
        // only automatic backups are ever tidied away
        for n in ["Superior Notes auto 2026-12-01 0200.snbackup", "Superior Notes auto 2026-12-02 0200.snbackup", "Superior Notes backup 2026-01-01.snbackup", "mine.txt"] { try Data().write(to: dir.appendingPathComponent(n)) }
        XCTAssertEqual(AutoBackup.older(in: dir).map(\.lastPathComponent), ["Superior Notes auto 2026-12-02 0200.snbackup", "Superior Notes auto 2026-12-01 0200.snbackup"])
    }
    func testStorageCountsByKind() throws {
        let root = dir.appendingPathComponent("lib"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try NotebookFile.create(at: root.appendingPathComponent("A.snote"), Notebook())
        try Data(count: 50_000).write(to: root.appendingPathComponent("A.pdf"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("A.snote/audio"), withIntermediateDirectories: true)
        try Data(count: 90_000).write(to: root.appendingPathComponent("A.snote/audio/x.aac"))
        let s = StorageView.measure(root, ["A.snote": "A"])
        XCTAssertGreaterThanOrEqual(s.copies, 50_000); XCTAssertGreaterThanOrEqual(s.sound, 90_000); XCTAssertGreaterThan(s.versions, 0); XCTAssertGreaterThan(s.notes, 0)
        XCTAssertEqual(s.books.first?.name, "A")
    }

    /// Return carries a list on (bullets, dashes, numbers), and ends it on an empty line.
    func testListsCarryOn() {
        for (line, marker, next) in [("•\tx", "•\t", "•\t"), ("\t- a", "\t- ", "\t- "), ("3. foo", "3. ", "4. "), ("99) a", "99) ", "100) "), ("\tindented", "\t", "\t")] {
            let l = TextStyle.list(line)
            XCTAssertEqual(l?.marker, marker, line); XCTAssertEqual(l?.next, next, line)
        }
        for line in ["", "plain", "-5x", "2.5 m", "12.5"] { XCTAssertNil(TextStyle.list(line), line) }
        let ed = editor(), v = CanvasView(ctrl: ed), tv = UITextView()
        func type(_ text: String, at: Int? = nil) -> (Bool, String, Int) {
            tv.text = text; let n = (text as NSString).length
            let ok = v.textView(tv, shouldChangeTextIn: NSRange(location: at ?? n, length: 0), replacementText: "\n")
            return (ok, tv.textStorage.string, tv.selectedRange.location)
        }
        var r = type("•\tone"); XCTAssertFalse(r.0); XCTAssertEqual(r.1, "•\tone\n•\t"); XCTAssertEqual(r.2, 8)
        r = type("1. one\n2. "); XCTAssertFalse(r.0); XCTAssertEqual(r.1, "1. one\n", "an empty one ends the list")
        r = type("9. nine"); XCTAssertEqual(r.1, "9. nine\n10. ")
        XCTAssertTrue(type("1. one", at: 0).0, "before the number: an ordinary new line")
        XCTAssertTrue(type("plain").0)
    }
    /// Settings saved by older versions still load: what's gone is skipped, the rest is kept.
    func testOlderSettingsStillLoad() throws {
        let old = #"{"tool":"hl","eqAuto":false,"railSlot":"end","railAt":0.4,"railColl":{"a":true},"dock":{"rail0":{"edge":"top","lane":1,"at":0.5}},"cloudTutor":true,"starred":["a"],"railPos":"right"}"#
        let t = try JSONDecoder().decode(ToolState.self, from: Data(old.utf8))
        XCTAssertEqual(t.tool, "hl"); XCTAssertEqual(t.starred, ["a"]); XCTAssertEqual(t.railPos, "right"); XCTAssertTrue(t.resume)
        let again = try JSONDecoder().decode(ToolState.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(again, t)
    }
    func testFirstAndLastPage() {
        XCTAssertTrue(EditorController.readSafe.isSuperset(of: ["firstpage", "lastpage"]))
        XCTAssertTrue(SettingsDialog.gact(ai: true).contains { $0.0 == "lastpage" })
        XCTAssertTrue(SettingsDialog.gact(ai: true).contains { $0.0 == "claude" }); XCTAssertFalse(SettingsDialog.gact(ai: false).contains { $0.0 == "claude" })
    }

    /// Wrong answers the calculator used to give without saying so, and sums that stopped the app.
    func testUnitsReadWhatPeopleWrite() {
        for (q, want) in [("60 Hz to rpm", "3600 rpm"), ("3600 rpm to Hz", "60 Hz"), ("2*pi*60 Hz to rad/s", "376.99 rad/s"), ("1800 rpm", "188.5 rad/s"), ("60 Hz", "60 Hz"),
                          ("4.5 kN / 12 mm2", "375 MPa"), ("9.81 m/s2", "9.81 m/s²"), ("5 ft 3 in", "1.6002 m"), ("2 * 5 ft 3 in to in", "126 in"), ("3 m 4 m", "12 m²"), ("1 1/2 in to mm", "38.1 mm"),
                          ("1/2 in to mm", "12.7 mm"), ("1/2 * 3 kg * (4 m/s)^2", "24 J"), ("sin(30°)", "0.5"), ("10 Nm", "10 J"), ("5 kNm", "5 kJ"), ("P = 5 kN / 2 m²", "2.5 kPa"),
                          ("σ = F/A = 4.5 kN / 12 mm²", "375 MPa"), ("4.5 kN / 12 mm² = ", "375 MPa"),
                          ("F1 = 5 kN + 3 kN", "8 kN"), ("m1 = 5 kg * 2", "10 kg"), ("σ_max = 5 MPa * 2", "10 MPa"), ("5ft3in", "1.6002 m"), ("3 ft2 to in2", "432 in²"), ("(1 + 0.05)^40", "7.04"), ("12 N/3/4 m", "1 N/m")] {
            XCTAssertEqual((try? Units.solve(q).get())?.main, want, q)
        }
        XCTAssertNotNil((try? Units.solve("sin(30)").get())?.note, "says it's radians")
        for q in ["1e308 K", "1e308 m²", "2 m^99999999999999999999", "5 kN + 3 m = 8", "9^999999"] { _ = Units.solve(q) }
        if case .success = Units.solve("5 kN + 3 m = 8") { XCTFail("the error is hidden by what's after =") }
    }

    /// A phone call in the middle isn't in the sound: later writing still plays the right moment.
    func testRecordingWithAGap() {
        var c = AudioClip(file: "x.aac", start: 1000, dur: 100, name: "R"); c.gaps = [1030, 60]
        XCTAssertEqual(c.at(1020), 20); XCTAssertEqual(c.at(1030), 30); XCTAssertEqual(c.at(1060), 30, "during the call"); XCTAssertEqual(c.at(1100), 40); XCTAssertEqual(c.at(1160), 100)
        XCTAssertNil(c.at(1165)); XCTAssertNil(c.at(990)); c.gaps = nil; XCTAssertEqual(c.at(1100), 100)
    }
    func testBackupsDontHoldBackups() throws {
        try Data(count: 5000).write(to: dir.appendingPathComponent("Superior Notes auto 1.snbackup")); try Data(count: 100).write(to: dir.appendingPathComponent("a.txt"))
        XCTAssertEqual(Backup.size(dir), 100)
    }
}
