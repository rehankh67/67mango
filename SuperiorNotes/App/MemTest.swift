import UIKit

/// CI only (`-SNSnap memtest`): the heavy cases from real use, run on M1 iPad simulators with the app's
/// memory measured all the way through. A GoodNotes notebook with a 600-page PDF (plus a few blank pages,
/// so it takes the page-by-page path), scrolling the whole thing, a page with 4000 strokes, Select All,
/// dragging, resizing, copy/paste, undo, the same zoomed all the way in, the index, the app going to the
/// background (save + PDF copy of every page), a memory warning, and all of it again in Lighter mode.
/// Writes Documents/memtest.txt; the last line is PASS or FAIL.
@MainActor
enum MemTest {
    /// A ceiling well under what any iPad that runs iPadOS 26 allows an app.
    static let budgetMB = 1200.0
    nonisolated(unsafe) static var peak = 0.0, stepPeak = 0.0
    nonisolated(unsafe) static var sampler: DispatchSourceTimer?
    static var t0 = Date()
    static var failed = false
    static var file: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("memtest.txt") }

    nonisolated static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
    static func log(_ m: String) {
        let line = String(format: "%6.1fs  now %7.1f MB  step peak %7.1f MB  %@\n", Date().timeIntervalSince(t0), footprint(), stepPeak, m)
        stepPeak = footprint()
        if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: file, atomically: true, encoding: .utf8) }
    }
    static func fail(_ m: String) { failed = true; log("FAIL: " + m) }
    static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    static func run() {
        Task { @MainActor in
            try? FileManager.default.removeItem(at: file)
            t0 = Date()
            let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
            t.schedule(deadline: .now(), repeating: .milliseconds(20))
            t.setEventHandler { let f = footprint(); if f > peak { peak = f }; if f > stepPeak { stepPeak = f } }
            t.resume(); sampler = t
            Settings.shared.t.localOcr = false     // the handwriting reader isn't what's measured here
            log("start")

            let pages = 600
            let tmp = FileManager.default.temporaryDirectory
            let pdf = tmp.appendingPathComponent("memtest.pdf"), gn = tmp.appendingPathComponent("MemTest 600.goodnotes")
            await Task.detached { makePDF(pdf, pages: pages) }.value
            let mb = ((try? FileManager.default.attributesOfItem(atPath: pdf.path))?[.size] as? Int ?? 0) / 1_048_576
            log("made a \(pages)-page PDF (\(mb) MB)")
            await Task.detached { makeGoodNotes(gn, pdf: pdf, pages: pages) }.value
            log("made a GoodNotes notebook from it")

            GoodNotesImport.run([gn], into: nil)
            var waited = 0.0
            while (ImportProgress.shared.active || waited < 1) && waited < 900 { await wait(0.25); waited += 0.25 }
            Library.shared.scan()
            log("GoodNotes import finished")
            guard let it = Library.shared.items.values.first(where: { $0.name.hasPrefix("MemTest 600") && $0.isDoc }) else { fail("the imported notebook isn't in the library"); return finish() }
            Library.shared.openDoc(it.id)
            await wait(3)
            guard let ed = UIState.shared.editor, let cv = ed.canvas else { fail("the notebook didn't open"); return finish() }
            if ed.nb.pages.count != pages + pages / 100 { fail("expected \(pages + pages / 100) pages, got \(ed.nb.pages.count)") }
            log("opened, \(ed.nb.pages.count) pages")

            for i in stride(from: 0, to: ed.nb.pages.count, by: 2) { cv.jump(page: i, y: nil, animated: false); await wait(0.02) }
            await wait(1.5); log("scrolled through every page")
            cv.jump(page: 0, y: nil, animated: false); await wait(1)

            ed.nb.pages[0].strokes += heavyInk(4000)
            cv.refresh(0); ed.changed(); await wait(2)
            log("4000 strokes on page 1")
            await selectAndDrag(ed, "")
            if let s = ed.sel { ed.transformSel(dx: 0, dy: 0, scale: 0.7, from: s, baseStrokes: ed.selStrokes, baseObjs: ed.selObjects, done: true) }
            await wait(1); log("resized the selection")
            ed.copy(quiet: true); ed.paste(); await wait(1); log("copy + paste")
            ed.undo(); ed.undo(); ed.undo(); await wait(1); log("undo ×3")
            ed.redo(); await wait(0.5); log("redo")
            ed.clearSel()

            cv.setZoomScale(cv.maximumZoomScale, animated: false); await wait(2); log("zoomed all the way in")
            await selectAndDrag(ed, " (zoomed in)")
            ed.clearSel(); cv.setZoomScale(1, animated: false); await wait(1)

            ed.fly = "index"; await wait(5); log("Pages & index open")
            ed.fly = nil; await wait(1)

            ed.backgrounded(); await wait(12); log("went to the background (save + PDF copy of every page)")
            NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
            await wait(2); log("memory warning handled")

            Settings.shared.t.lite = "on"; await wait(0.5)
            for i in stride(from: 0, to: ed.nb.pages.count, by: 4) { cv.jump(page: i, y: nil, animated: false); await wait(0.02) }
            cv.jump(page: 0, y: nil, animated: false); await wait(1.5)
            log("Lighter mode: scrolled through every page")
            await selectAndDrag(ed, " (Lighter mode)")
            ed.clearSel()
            Settings.shared.t.lite = "auto"
            finish()
        }
    }

    static func selectAndDrag(_ ed: EditorController, _ note: String) async {
        ed.selectAllOnPage(0); await wait(1.5)
        guard let s = ed.sel, s.strokes.count >= 4000 else { fail("Select All picked \(ed.sel?.strokes.count ?? 0) strokes" + note); return }
        log("Select All" + note)
        let ss = ed.selStrokes, os = ed.selObjects
        for k in 1...45 {
            ed.transformSel(dx: Double(k) * 3, dy: Double(k) * 2, scale: 1, from: s, baseStrokes: ss, baseObjs: os, done: k == 45)
            await wait(1.0 / 60)
        }
        await wait(1.5)
        // the strokes really moved, and none were lost
        let moved = ed.nb.pages[0].strokes.filter { s.strokes.contains($0.id) }
        if moved.count != s.strokes.count { fail("the drag lost strokes (\(moved.count) of \(s.strokes.count))" + note) }
        if let a = ss.first, let b = moved.first(where: { $0.id == a.id }), abs((b.pts[0] - a.pts[0]) - 135) > 0.5 { fail("the drag didn't move the strokes" + note) }
        log("dragged the selection" + note)
    }

    static func finish() {
        sampler?.cancel()
        log(String(format: "peak %.0f MB (budget %.0f MB)", peak, budgetMB))
        if peak > budgetMB { failed = true }
        log(failed ? "RESULT FAIL" : "RESULT PASS")
    }

    // MARK: test material
    nonisolated static func heavyInk(_ n: Int) -> [Stroke] {
        var out: [Stroke] = []; out.reserveCapacity(n)
        var g = SystemRandomNumberGenerator()
        for _ in 0..<n {
            var s = Stroke(); s.tool = "pen"; s.color = "#1d1d1f"; s.w = 2.2
            var x = Double.random(in: 40...760, using: &g), y = Double.random(in: 40...1000, using: &g)
            for _ in 0..<Int.random(in: 40...140, using: &g) {
                x = min(790, max(10, x + Double.random(in: -6...6, using: &g))); y = min(1025, max(10, y + Double.random(in: -6...6, using: &g)))
                s.pts += [x, y, 0.5]
            }
            out.append(s)
        }
        return out
    }

    /// A long PDF like a scanned course reader: every page a picture (JPEG) with text on it.
    nonisolated static func makePDF(_ url: URL, pages: Int) {
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try? r.writePDF(to: url) { ctx in
            for i in 0..<pages {
                autoreleasepool {
                    ctx.beginPage()
                    let img = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1165)).image { c in
                        let cg = c.cgContext
                        let hue = CGFloat(i % 30) / 30
                        cg.setFillColor(UIColor(hue: hue, saturation: 0.08, brightness: 0.98, alpha: 1).cgColor); cg.fill(CGRect(x: 0, y: 0, width: 900, height: 1165))
                        cg.setStrokeColor(UIColor(white: 0.2, alpha: 1).cgColor); cg.setLineWidth(2)
                        for k in 0..<40 { cg.move(to: CGPoint(x: 60, y: 80 + k * 26)); cg.addLine(to: CGPoint(x: 60 + CGFloat((i * 37 + k * 53) % 780), y: 80 + CGFloat(k) * 26)) }
                        cg.strokePath()
                    }
                    if let d = img.jpegData(compressionQuality: 0.5), let j = UIImage(data: d) { j.draw(in: CGRect(x: 0, y: 0, width: 612, height: 792)) }
                    ("Page \(i + 1) — Thermodynamics reader" as NSString).draw(at: CGPoint(x: 40, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 18, weight: .bold)])
                    ("Conservation of energy for a control volume. The rate of change of energy inside equals the rate in minus the rate out." as NSString)
                        .draw(in: CGRect(x: 40, y: 700, width: 530, height: 60), withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
                }
            }
        }
    }

    /// A .goodnotes file in the real format: the event log (pages, papers, the PDF) and the PDF itself,
    /// with a blank page after every 100 so it isn't simply the PDF page for page.
    nonisolated static func makeGoodNotes(_ url: URL, pdf: URL, pages: Int) {
        func varint(_ v: Int) -> [UInt8] { var v = UInt64(v), o: [UInt8] = []; while v >= 0x80 { o.append(UInt8(v & 0x7f) | 0x80); v >>= 7 }; o.append(UInt8(v)); return o }
        func bytes(_ f: Int, _ b: [UInt8]) -> [UInt8] { varint(f << 3 | 2) + varint(b.count) + b }
        func str(_ f: Int, _ s: String) -> [UInt8] { bytes(f, Array(s.utf8)) }
        func int(_ f: Int, _ v: Int) -> [UInt8] { varint(f << 3) + varint(v) }
        func f32(_ f: Int, _ x: Float) -> [UInt8] { varint(f << 3 | 5) + withUnsafeBytes(of: x.bitPattern.littleEndian) { Array($0) } }
        func record(_ type: Int, _ body: [UInt8]) -> [UInt8] { let r = bytes(type, body); return varint(r.count) + r }
        let att = UUID().uuidString
        var ev: [UInt8] = record(6, str(1, att) + str(2, "reader.pdf"))
        var k = 0
        func page(_ paper: [UInt8]) {
            let pid = UUID().uuidString, paperID = UUID().uuidString
            ev += record(2, str(2, paperID) + paper + bytes(8, f32(1, 1122) + f32(2, 1452)))
            ev += record(54, str(2, pid) + bytes(3, str(1, paperID)) + bytes(4, str(1, String(format: "%06d", k))))
            k += 1
        }
        for i in 0..<pages {
            page(str(4, att) + int(5, i + 1))
            if (i + 1) % 100 == 0 { page([]) }           // a blank sheet added in GoodNotes
        }
        Zip.writeStored(url, [("index.events.pb", .data(Data(ev))), ("attachments/reader.pdf", .file(pdf))])
    }
}

extension Zip {
    enum Source { case data(Data), file(URL) }
    /// A small zip writer (stored, no compression), enough to make test files.
    static func writeStored(_ url: URL, _ entries: [(String, Source)]) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8(v >> 8 & 0xff)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xffff) + le16(v >> 16 & 0xffff) }
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 { var c = UInt32(i); for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }; table[i] = c }
        func crc(_ d: Data) -> UInt32 {
            var c: UInt32 = 0xffffffff
            d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in for b in p { c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) } }
            return c ^ 0xffffffff
        }
        var central: [UInt8] = [], off = 0
        for (name, src) in entries {
            let d: Data
            switch src { case .data(let x): d = x; case .file(let u): d = (try? Data(contentsOf: u, options: .alwaysMapped)) ?? Data() }
            let c = Int(crc(d)), n = Array(name.utf8)
            let head = le32(0x04034b50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0x21) + le32(c) + le32(d.count) + le32(d.count) + le16(n.count) + le16(0) + n
            h.write(Data(head))
            var i = 0
            while i < d.count { let j = min(d.count, i + (4 << 20)); autoreleasepool { h.write(d.subdata(in: i..<j)) }; i = j }
            central += le32(0x02014b50) + le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0x21) + le32(c) + le32(d.count) + le32(d.count)
                + le16(n.count) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(off) + n
            off += head.count + d.count
        }
        h.write(Data(central))
        h.write(Data(le32(0x06054b50) + le16(0) + le16(0) + le16(entries.count) + le16(entries.count) + le32(central.count) + le32(off) + le16(0)))
    }
}
