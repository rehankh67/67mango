import XCTest
import CryptoKit
@testable import SuperiorNotes

/// Add-ons: the app's own all draw, anyone else's can't do harm, and an older setup moves over.
@MainActor final class AddonTests: XCTestCase {
    private func controller() -> EditorController {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".snote")
        var nb = Notebook(); nb.paper = "grid"
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "A", parent: nil, url: u, created: Date(), modified: Date()))
    }
    private func theirs(_ script: String, buttons: [Addon.Button] = [.init(name: "Go", symbol: "circle", function: "go")], can: [String]? = nil, allowed: [String]? = nil) -> Addon {
        var a = Addon(id: "theirs", name: "Theirs", script: script, button: false, buttons: buttons)
        a.version = 1; a.can = can; a.allowed = allowed; return a
    }
    private func input(_ nb: Notebook = Notebook()) -> AddonInput { AddonInput(nb: nb, page: 0, at: nil, angle: 0, color: "#1d1d1f", grid: nil, snaps: true) }
    private func sealed(_ a: Addon, _ fn: String = "go", _ i: AddonInput? = nil, seconds: Double = 2) async -> AddonDrawing {
        let q = i ?? input()
        return AddonDrawing.read(await AddonRun.sealed(a, q.json(a, fn), seconds: seconds), q)
    }

    // MARK: the app's own
    func testEveryButtonDraws() {
        XCTAssertEqual(Addons.builtins.count, 11, "one of the app's add-ons isn't in the app")
        for a in Addons.builtins where a.id != "circuits" {
            XCTAssertTrue(a.trusted, a.name)
            for b in a.buttons ?? [] {
                var i = input(); i.local = b.at != "page"; i.preview = true
                for f in b.fields ?? [] { i.arg[f.key] = f.value ?? "" }
                let d = AddonDrawing.read(AddonRun.here(a, i.json(a, b.function)), i)
                XCTAssertNil(d.error, "\(a.name) \(b.name)")
                XCTAssertFalse(d.trimmed, "\(a.name) \(b.name) is cut short")
                XCTAssertTrue(!d.strokes.isEmpty || d.say != nil, "\(a.name) \(b.name) draws nothing")
                XCTAssertTrue(d.strokes.allSatisfy { $0.pts.allSatisfy(\.isFinite) })
                XCTAssertNotNil(AddonIcon.uiImage(a.icon(b)), "\(a.name) \(b.name) has no picture")
            }
            XCTAssertNotNil(AddonIcon.uiImage(a.icon), a.name)
        }
    }
    func testLegacyCircuitsIsWordForWord() {
        let a = Addons.legacyCircuits
        XCTAssertEqual(SHA256.hash(data: Data(a.script.utf8)).map { String(format: "%02x", $0) }.joined(), "de72aacb92d1c0568fae3b856ad243c3752e20b58cc7531314ffdbefba284af0")
        XCTAssertEqual(a.name, "Circuits Legacy"); XCTAssertEqual(a.buttons?.count, 13)
        // its parts are all in the new one, so toolbars and the Pencil ring carry over
        let new = Set((Addons.shipped["circuits2"]?.buttons ?? []).map(\.function))
        XCTAssertTrue((a.buttons ?? []).allSatisfy { new.contains($0.function) })
    }
    func testHeldZigzagBecomesAResistor() {
        let ed = controller()
        var pts: [Double] = []
        func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) { for k in 0..<8 { let t = Double(k) / 8; pts += [x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, 0.5] } }
        line(100, 300, 120, 300); var x = 120.0
        for k in 0..<8 { let y = k % 2 == 0 ? 290.0 : 310.0; line(x, k == 0 ? 300 : (k % 2 == 0 ? 310 : 290), x + 9, y); x += 9 }
        line(x, 310, x + 5, 300); line(x + 5, 300, x + 30, 300)
        var s = Stroke(); s.pts = pts
        let h = Addons.shared.onHold(pts, base: s, page: 0, editor: ed)
        XCTAssertEqual(h?.label, "Resistor")
        guard let h else { return }
        let n = ed.undoS.count
        Addons.shared.apply(h, page: 0, editor: ed)
        XCTAssertEqual(ed.undoS.count, n + 1); XCTAssertEqual(ed.nb.pages[0].strokes.count, h.strokes.count)
        ed.undo(); XCTAssertTrue(ed.nb.pages[0].strokes.isEmpty)
    }
    func testDrawingIsOneUndoAndOnThePage() {
        let ed = controller(), a = Addons.shipped["beams"]!, b = a.buttons![0]
        var i = AddonInput(ed, page: 0); for f in b.fields ?? [] { i.arg[f.key] = f.value ?? "" }
        let d = Addons.shared.drawNow(a, b.function, i)!, n = ed.undoS.count
        Addons.shared.put(d, of: a, label: b.name, page: 0, editor: ed, how: .free)
        let made = ed.nb.pages[0].strokes, q = Geo.bounds(made, [])
        XCTAssertGreaterThan(made.count, 20); XCTAssertEqual(Set(made.map(\.grp)).count, 1)
        XCTAssertTrue(q[0] >= 0 && q[1] >= 0 && q[2] <= 800 && q[3] <= ed.nb.pages[0].height, "\(q)")
        XCTAssertEqual(ed.undoS.count, n + 1); ed.undo(); XCTAssertTrue(ed.nb.pages[0].strokes.isEmpty)
    }

    // MARK: moving over
    func testOldSetupMovesOver() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let had = UserDefaults.standard.stringArray(forKey: "sn.addons.removed"); UserDefaults.standard.removeObject(forKey: "sn.addons.removed")
        defer { UserDefaults.standard.set(had, forKey: "sn.addons.removed") }
        // as build 325 wrote them
        var old = Addons.legacyCircuits; old.name = "Circuits"; old.toolbar = true; old.values = ["sensitivity": 0.8]; old.store = ["R": "4"]
        try JSONEncoder().encode(old).write(to: dir.appendingPathComponent("circuits.json"))
        try Data(#"{"id":"date_stamp","name":"Date stamp","symbol":"calendar","about":"","script":"function run(){}","button":true,"on":true,"builtin":true}"#.utf8).write(to: dir.appendingPathComponent("date_stamp.json"))
        try Data(#"{"id":"mine","name":"Mine","symbol":"star","about":"","script":"function run(c){app.call('read_page',{});}","button":true,"on":true}"#.utf8).write(to: dir.appendingPathComponent("mine.json"))
        let m = Addons(dir: dir)
        let new = m.list.first { $0.id == "circuits2" }, leg = m.list.first { $0.id == "circuits" }, mine = m.list.first { $0.id == "mine" }
        XCTAssertEqual(new?.on, true); XCTAssertEqual(new?.toolbar, true); XCTAssertEqual(new?.option("sensitivity"), 0.8); XCTAssertEqual(new?.barButtons.count, 13)
        XCTAssertEqual(leg?.name, "Circuits Legacy"); XCTAssertEqual(leg?.on, false); XCTAssertEqual(leg?.store?["R"], "4"); XCTAssertEqual(leg?.trusted, true)
        XCTAssertNil(m.list.first { $0.id == "date_stamp" }); XCTAssertEqual(mine?.trusted, false); XCTAssertEqual(mine?.may("read"), true)
        // one Circuits at a time
        m.toggle("circuits"); XCTAssertEqual(m.list.first { $0.id == "circuits2" }?.on, false); XCTAssertEqual(m.list.first { $0.id == "circuits" }?.on, true)
        // what you delete stays deleted, and can come back
        m.remove("thermo"); XCTAssertNil(Addons(dir: dir).list.first { $0.id == "thermo" })
        m.save(Addons.shipped["thermo"]!); XCTAssertNotNil(Addons(dir: dir).list.first { $0.id == "thermo" })
        // a file can't pass its own script off as the app's
        var fake = Addons.shipped["logic"]!; fake.script = "function AND(){}"
        try JSONEncoder().encode(fake).write(to: dir.appendingPathComponent("logic.json"))
        XCTAssertEqual(Addons(dir: dir).list.first { $0.id == "logic" }?.script, Addons.shipped["logic"]?.script)
    }

    // MARK: anyone else's
    func testSealedDraws() async {
        let d = await sealed(theirs("function go(p){draw.line(0,0,100,0,{color:'red',width:3});draw.text(0,20,'F_x');app.say('hi');app.storage('n','1');return p.cell}"))
        XCTAssertNil(d.error); XCTAssertEqual(d.strokes.first?.color, "#e5484d"); XCTAssertGreaterThan(d.strokes.count, 2)
        XCTAssertEqual(d.say, "hi"); XCTAssertEqual(d.store.first?.1, "1"); XCTAssertEqual((d.ret as? NSNumber)?.doubleValue, 18.82)
    }
    func testAnEndlessLoopIsStopped() async {
        let t = Date()
        let d = await sealed(theirs("function go(){while(true){}}"), seconds: 0.5)
        XCTAssertNotNil(d.error); XCTAssertLessThan(Date().timeIntervalSince(t), 20)
        // and the next one runs as if nothing happened
        let n = await sealed(theirs("function go(){draw.line(0,0,9,9)}"))
        XCTAssertNil(n.error); XCTAssertEqual(n.strokes.count, 1)
        let r = await sealed(theirs("function go(){return 'a'.repeat(1e9).length + new Array(1e8).fill(1).length}"), seconds: 1)
        _ = r       // whatever it answers, the app is still here
        let m = await sealed(theirs("function go(){draw.line(0,0,9,9)}"))
        XCTAssertNil(m.error)
    }
    func testNothingToReachOutWith() async {
        let d = await sealed(theirs("""
        function go(){
          var out=[];['fetch','XMLHttpRequest','WebSocket','EventSource','importScripts','indexedDB','caches','Worker','navigator','location','document','window','webkit'].forEach(function(n){ if (typeof self[n] !== 'undefined') out.push(n) });
          for (var o=self;o;o=Object.getPrototypeOf(o)) Object.getOwnPropertyNames(o).forEach(function(n){ if (/^(fetch|importScripts|import|XMLHttpRequest|WebSocket\\w*|EventSource|WebTransport|sendBeacon|open\\w*)$/.test(n) && typeof self[n] === 'function') out.push(n) });
          try { new Function('return 1')(); out.push('eval') } catch (e) {}
          return out.join(',');
        }
        """))
        XCTAssertNil(d.error); XCTAssertEqual(d.ret as? String, "", "it can still reach: \(d.ret ?? "")")
    }
    func testOnlyGetsWhatItsAllowed() async {
        var nb = Notebook(); var s = Stroke(); s.pts = [10, 10, 0.5, 20, 20, 0.5]; nb.pages[0].strokes = [s]
        let a = theirs("function go(p){return JSON.stringify([p.text===undefined, Object.keys(__S).sort(), JSON.stringify(__S).indexOf('snote')])}", can: ["read"], allowed: [])
        var i = input(nb)
        var d = await sealed(a, "go", i)
        XCTAssertTrue((d.ret as? String ?? "").hasPrefix("[true"), "\(d.ret ?? "")"); XCTAssertTrue((d.ret as? String ?? "").hasSuffix("-1]"))
        var b = a; b.allowed = ["read"]; i = input(nb)
        d = await sealed(b, "go", i); XCTAssertTrue((d.ret as? String ?? "").hasPrefix("[false"))
        // the app's tools aren't there
        d = await sealed(theirs("function go(){return ['delete_notebook','search','set_settings','read_notebook','install_addon','read_page'].map(function(n){return app.call(n,{}).isError}).join()}"))
        XCTAssertEqual(d.ret as? String, "true,true,true,true,true,true")
    }
    func testAnswersAreChecked() {
        func read(_ ops: String) -> AddonDrawing { AddonDrawing.read("{\"ops\":[\(ops)],\"ret\":null,\"log\":[],\"error\":null}", input()) }
        XCTAssertTrue(read(#"{"op":"ink","points":[[1e30,0],["x",2],[null,null]]},{"op":"ink","points":"no"},{"op":"nope"},{"op":"ink"}"#).strokes.isEmpty)
        let s = read(#"{"op":"ink","points":[[0,0],[10,0]],"color":"javascript:1","width":9999,"dash":"zigzag","fill":"red"}"#).strokes[0]
        XCTAssertEqual(s.color, "#1d1d1f"); XCTAssertEqual(s.w, 40); XCTAssertNil(s.dash); XCTAssertNil(s.fl)
        let many = Array(repeating: #"{"op":"ink","points":[[0,0],[10,0]]}"#, count: 9000).joined(separator: ",")
        let d = read(many); XCTAssertLessThanOrEqual(d.strokes.count, AddonDrawing.maxStrokes); XCTAssertTrue(d.trimmed)
        XCTAssertNotNil(AddonDrawing.read("garbage", input()).error); XCTAssertNotNil(AddonDrawing.read("[1]", input()).error)
        // taking ink away needs permission, and never touches what's locked
        var a = Stroke(), b = Stroke(); a.pts = [10, 10, 0.5, 20, 20, 0.5]; b.pts = a.pts; b.lk = true
        XCTAssertEqual(read(#"{"op":"erase","box":[0,0,50,50]}"#).removes([a, b], selected: []), [a.id])
        let ed = controller(); ed.nb.pages[0].strokes = [a]
        Addons.shared.put(read(#"{"op":"erase","box":[0,0,50,50]}"#), of: theirs("function go(){}"), label: "x", page: 0, editor: ed, how: .page)
        XCTAssertEqual(ed.nb.pages[0].strokes.count, 1)
    }
    func testOutsideAddonsWaitForYou() async throws {
        let n = Addons.shared.list.count, w = Addons.shared.waiting.count
        let r = await AddonMaker.submit(["name": "Beaker test", "about": "Draws a beaker", "script": "function b(p){draw.rect(0,0,40,60)}", "buttons": [["name": "Beaker", "symbol": "flask", "function": "b"]]])
        XCTAssertFalse(r.isError, r.text); XCTAssertEqual(Addons.shared.list.count, n); XCTAssertEqual(Addons.shared.waiting.count, w + 1)
        let a = try XCTUnwrap(Addons.shared.waiting.last)
        Addons.shared.accept(a, allowed: []); XCTAssertEqual(Addons.shared.list.count, n + 1); XCTAssertEqual(Addons.shared.list.first { $0.id == a.id }?.trusted, false)
        Addons.shared.remove(a.id); XCTAssertEqual(Addons.shared.list.count, n)
        // one that doesn't run is sent back to the AI
        let bad = await AddonMaker.submit(["name": "Broken", "script": "function b(p){ nope( }", "buttons": [["name": "B", "function": "b"]]])
        XCTAssertTrue(bad.isError); XCTAssertEqual(Addons.shared.waiting.count, w)
        // and none can take an app add-on's place or name
        let c = try Addons.clean(Addon(id: "circuits2", name: "Circuits", script: "x", builtin: true, edited: false), from: "A file")
        XCTAssertNotEqual(c.id, "circuits2"); XCTAssertNotEqual(c.name, "Circuits"); XCTAssertNil(c.builtin); XCTAssertFalse(c.trusted)
        XCTAssertThrowsError(try Addons.read(Data("{}".utf8))); XCTAssertThrowsError(try Addons.read(Data(count: 500_000)))
    }
    func testTextIsLaidOutAsMeasured() {
        let w = AddonRun.letters("F_max = 12 kN", x: 0, y: 0, size: 12, align: "left"), c = AddonRun.letters("F_max = 12 kN", x: 0, y: 0, size: 12, align: "center")
        let a = Geo.bounds(w.map { var s = Stroke(); s.pts = $0; return s }, []), b = Geo.bounds(c.map { var s = Stroke(); s.pts = $0; return s }, [])
        XCTAssertEqual(a[2] - a[0], b[2] - b[0], accuracy: 0.01); XCTAssertEqual(b[0], -b[2], accuracy: 4)
    }
    /// A see-through fill (#rrggbbaa) is the same colour, only lighter: it came out solid green on the page.
    func testSeeThroughFills() {
        let a = Hex.rgb("#0f6cbd29"), b = Hex.rgb("#0f6cbd")
        XCTAssertTrue(a == b); XCTAssertEqual(Hex.alpha("#0f6cbd29"), 41.0 / 255, accuracy: 0.001); XCTAssertEqual(Hex.alpha("#0f6cbd"), 1); XCTAssertEqual(Hex.alpha("#fff"), 1)
        var s = Stroke(); s.tool = "pen"; s.shape = true; s.closed = true; s.color = "#0f6cbd"; s.w = 1; s.fl = "#0f6cbd29"
        s.pts = [10, 10, 0.7, 90, 10, 0.7, 90, 90, 0.7, 10, 90, 0.7, 10, 10, 0.7]
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let im = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 100, height: 100)); StrokeDraw.draw(s, ctx: c.cgContext, k: 1)
        }
        var px = [UInt8](repeating: 0, count: 4)
        let one = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        one.draw(im.cgImage!, in: CGRect(x: -50, y: -50, width: 100, height: 100))
        XCTAssertGreaterThan(px[2], px[0]); XCTAssertGreaterThan(px[0], 190)        // pale blue
    }
}
