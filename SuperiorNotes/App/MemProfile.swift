import UIKit

/// CI only (`-SNSnap memprofile`, or `membare` for the floor): where the app's memory goes in ordinary use.
/// A 24-page notebook of handwriting (engineering paper, ~350 strokes a page, some highlighter), opened,
/// scrolled, zoomed, written on, the index opened, then closed. At each step it logs the footprint, and at the
/// heaviest point it switches parts off one at a time so each one's cost shows as the drop.
/// Also times how long the page stays soft after a zoom (until every tile on screen has drawn at the new size).
/// Writes Documents/memprofile.txt.
@MainActor
enum MemProfile {
    static var file: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("memprofile.txt") }
    nonisolated(unsafe) static var peak = 0.0, stepPeak = 0.0
    static var t0 = Date()
    static var sampler: DispatchSourceTimer?

    static func write(_ s: String) {
        if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(Data((s + "\n").utf8)); try? h.close() }
        else { try? (s + "\n").write(to: file, atomically: true, encoding: .utf8) }
    }
    static func mb() -> Double { MemTest.footprint() }
    @discardableResult static func log(_ m: String) -> Double {
        let f = mb()
        write(String(format: "%6.1fs  %7.1f MB  (highest since last line %6.1f)  %@", Date().timeIntervalSince(t0), f, stepPeak, m))
        stepPeak = f
        return f
    }
    static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    /// Settles (memory freed by Core Animation and autorelease pools shows up a moment later), then measures.
    static func settle(_ s: Double = 2) async -> Double { await wait(s); return mb() }

    static func start(sampling: Bool = true) {
        try? FileManager.default.removeItem(at: file)
        t0 = Date()
        // the 20 ms memory sampler wakes the app 50 times a second: off for the performance profile
        if sampling {
            let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
            t.schedule(deadline: .now(), repeating: .milliseconds(20))
            t.setEventHandler { let f = MemTest.footprint(); if f > peak { peak = f }; if f > stepPeak { stepPeak = f } }
            t.resume(); sampler = t
        }
        let s = UIScreen.main
        write("device \(model()) · \(ProcessInfo.processInfo.physicalMemory >> 20) MB RAM · screen \(Int(s.bounds.width))×\(Int(s.bounds.height)) pt @\(s.scale)x")
        write(String(format: "one screenful of pixels: %.1f MB", screenMB()))
    }
    static func screenMB() -> Double { let s = UIScreen.main; return Double(s.bounds.width * s.scale * s.bounds.height * s.scale * 4) / 1_048_576 }
    static func model() -> String {
        if let m = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return m }
        var u = utsname(); uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// The floor: the app with no screen built at all (frameworks, the app's code and settings).
    static func bare() {
        start()
        Task { @MainActor in
            for s in [2, 4, 6] { await wait(2); log("bare process, \(s) s in") }
            finish()
        }
    }

    /// What the page views hold right now, from their own sizes.
    static func inventory(_ cv: CanvasView) -> String {
        var under = 0, live = 0, liveN = 0, tilesOn = 0, held = 0
        for p in cv.pages {
            held += p.tiles.heldBytes
            if let i = p.under.image, let cg = i.cgImage { under += cg.bytesPerRow * cg.height }
            if !p.live.isHidden { liveN += 1; let s = p.live.contentScaleFactor; live += Int(p.live.bounds.width * s * p.live.bounds.height * s * 4) }
            if p.tiles.superview != nil { tilesOn += 1 }
        }
        let st = PageTiles.stats()
        return String(format: "tile bitmaps held %.1f MB (%.2f screenfuls) · tiles drawn so far %d · page pictures %.1f MB · live layers %d (%.1f MB)",
                      Double(held) / 1_048_576, Double(held) / 1_048_576 / screenMB(), st.count, Double(under) / 1_048_576, liveN, Double(live) / 1_048_576)
    }

    /// How sharp the middle of the screen looks, as the user sees it: mean absolute Laplacian of a 300×300 pt
    /// patch of the rendered screen (higher = crisper edges). Compared against the same spot once drawing is done.
    static func sharpness(_ cv: CanvasView) -> Double {
        guard let win = cv.window else { return 0 }
        let r = CGRect(x: win.bounds.midX - 150, y: win.bounds.midY - 150, width: 300, height: 300)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = win.screen.scale; fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: r.size, format: fmt).image { _ in
            win.drawHierarchy(in: CGRect(origin: CGPoint(x: -r.minX, y: -r.minY), size: win.bounds.size), afterScreenUpdates: false)
        }
        guard let cg = img.cgImage else { return 0 }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return 0 }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0
        for y in 1..<(h - 1) { for x in 1..<(w - 1) {
            let c = Int(px[y * w + x]) * 4 - Int(px[y * w + x - 1]) - Int(px[y * w + x + 1]) - Int(px[(y - 1) * w + x]) - Int(px[(y + 1) * w + x])
            sum += Double(abs(c))
        } }
        return sum / Double((w - 2) * (h - 2))
    }

    /// A crop of the screen as shown (2× pixels) around `c` (window points): saved as a PNG for a person to look at.
    static func crop(_ cv: CanvasView, around c: CGPoint, name: String) -> Double {
        guard let win = cv.window else { return 0 }
        let r = CGRect(x: c.x - 90, y: c.y - 45, width: 180, height: 90)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = win.screen.scale; fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: r.size, format: fmt).image { _ in
            win.drawHierarchy(in: CGRect(origin: CGPoint(x: -r.minX, y: -r.minY), size: win.bounds.size), afterScreenUpdates: false)
        }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? img.pngData()?.write(to: dir.appendingPathComponent("ink-\(name).png"))
        guard let cg = img.cgImage else { return 0 }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return 0 }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0.0
        for y in 1..<(h - 1) { for x in 1..<(w - 1) {
            let v = Int(px[y * w + x]) * 4 - Int(px[y * w + x - 1]) - Int(px[y * w + x + 1]) - Int(px[(y - 1) * w + x]) - Int(px[(y + 1) * w + x])
            sum += Double(abs(v))
        } }
        return sum / Double((w - 2) * (h - 2))
    }

    /// The stroke while the pen is still down vs. the same stroke once kept, at the same spot on screen.
    static func inkWhileDrawing(_ cv: CanvasView, _ ed: EditorController, zoom z: CGFloat) async {
        cv.setZoomScale(z, animated: false); cv.scrollViewDidEndZooming(cv, with: cv.content, atScale: z)
        // a scroll position that isn't a whole pixel, like after a flick
        cv.setContentOffset(CGPoint(x: cv.contentOffset.x + 0.37, y: cv.contentOffset.y + 0.29), animated: false)
        await wait(1.5)
        guard let win = cv.window else { return }
        let mid = CGPoint(x: win.bounds.midX, y: win.bounds.midY)
        let inContent = win.convert(mid, to: cv.content)
        guard let (i, p) = cv.pageAt(inContent) else { write("        (no page at the middle of the screen)"); return }
        let pv = cv.pages[i], k = pv.bounds.width / Ink.PW
        var s = Stroke(); s.color = "#1d1d1f"; s.w = 2.2
        s.pts = [Double(p.x) - 50, Double(p.y), 0.5]
        cv.updateLiveScale()
        pv.live.stroke = s; pv.live.setNeedsDisplay()
        for f in 1...50 {
            let x = Double(p.x) - 50 + Double(f) * 2, y = Double(p.y) + sin(Double(f) / 5) * 8
            s.pts += [x, y, 0.4 + 0.3 * sin(Double(f) / 7)]       // pressure varies, like a real hand
            pv.live.stroke = s
            pv.live.predicted = [x + 2, y, 0.5]
            pv.live.strokeGrew()                                  // exactly what the Pencil path calls
            await wait(1.0 / 60)
        }
        await wait(0.3)
        pv.live.predicted = []
        let tag = String(format: "%.1fx", z) + (Settings.shared.t.pen.taper == true ? "-taper" : "")
        let during = crop(cv, around: mid, name: "\(tag)-pen-down")
        // kept the way the Pencil path keeps it (smoothing and taper applied once, at the end)
        var fin = s; if Settings.shared.t.pen.taper == true || (Settings.shared.t.pen.smooth ?? 0) > 0 { fin.pts = Geo.finishPen(s.pts, smooth: Settings.shared.t.pen.smooth ?? 0, taper: Settings.shared.t.pen.taper == true) }
        pv.live.stroke = nil; ed.commit(fin, page: i)
        await wait(1.2)
        let kept = crop(cv, around: mid, name: "\(tag)-kept")
        write(String(format: "        zoom %@: sharpness pen down %.1f · kept %.1f (%.0f%%) · live ink at %.2f px/pt, tiles at %.2f, screen×zoom %.2f · live frame %@ page origin on screen %@",
                     tag, during, kept, 100 * during / max(kept, 0.001), pv.live.contentScaleFactor, pv.tiles.scale, (win.screen.scale) * z,
                     NSCoder.string(for: pv.live.frame), NSCoder.string(for: pv.convert(CGPoint.zero, to: win))))
    }

    /// Tile edges on a blank page at zooms where tiles end partway through a pixel: the darkest pixel in each
    /// tile's outer rows and columns, against the paper colour in the middle. Any difference is a seam line.
    static func seamCheck(_ nb: Notebook, pkg: URL) {
        var page = Page(); page.paper = "plain"
        let snap = PageTiles.Snap(page: page, nb: nb, hideObj: nil)
        let w: CGFloat = 1000, h = w * CGFloat(page.height) / Ink.PW
        var worst = 0
        for z in [0.83, 1.0477, 1.37, 1.6038, 2.71, 3.3] as [CGFloat] {
            let sc = 2 * z, T = 256 / sc, o = 3 / sc
            for r in 0..<3 { for c in 0..<3 {
                let rect = CGRect(x: CGFloat(c) * T, y: CGFloat(r) * T, width: T + o, height: T + o).intersection(CGRect(x: 0, y: 0, width: w, height: h))
                guard let img = PageTiles.render(snap, rect: rect, pageW: w, scale: sc, pkg: pkg, pdf: nil),
                      let d = img.dataProvider?.data, let b = CFDataGetBytePtr(d) else { continue }
                let bpr = img.bytesPerRow, W = img.width, H = img.height
                func px(_ x: Int, _ y: Int) -> Int { let i = y * bpr + x * 4; return min(Int(b[i]), Int(b[i + 1]), Int(b[i + 2])) }
                let paper = px(W / 2, H / 2)
                for x in 0..<W { worst = max(worst, paper - px(x, 0), paper - px(x, H - 1)) }
                for y in 0..<H { worst = max(worst, paper - px(0, y), paper - px(W - 1, y)) }
            } }
        }
        write("        tile edges on blank paper: edge pixels up to \(worst)/255 darker than the paper (0 = no seam line)")
    }

    /// The marker as drawn: a round stroke running off the left edge of the page, a chisel stroke over writing,
    /// and one entirely beside the page. Saved as pictures for a person to look at.
    static func markerPictures(_ cv: CanvasView, _ ed: EditorController) async {
        cv.setZoomScale(1, animated: false); cv.scrollViewDidEndZooming(cv, with: cv.content, atScale: 1)
        cv.jump(page: 0, y: nil, animated: false)
        await wait(1)
        guard let win = cv.window, !cv.pages.isEmpty else { return }
        let pv = cv.pages[0]
        func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, wave: Double) -> [Double] {
            (0...40).flatMap { i -> [Double] in let f = Double(i) / 40; return [x0 + (x1 - x0) * f, y0 + (y1 - y0) * f + sin(f * 6) * wave, 0.5] }
        }
        var a = Stroke(); a.tool = "marker"; a.color = "#1d1d1f"; a.w = 9; a.pts = line(-70, 196, 260, 206, wave: 4)
        var b = Stroke(); b.tool = "marker"; b.color = "#e5322d"; b.w = 12; b.cap = "flat"; b.pts = line(80, 210, 420, 230, wave: 10)
        var c = Stroke(); c.tool = "marker"; c.color = "#2f7ff0"; c.w = 8; c.pts = line(-150, 222, -30, 248, wave: 6)
        for st in [a, b, c] { ed.commit(st, page: 0) }
        await wait(1.5)
        let k = pv.bounds.width / Ink.PW
        let at = pv.convert(CGPoint(x: 10 * k, y: 220 * k), to: win)
        _ = crop(cv, around: at, name: "marker-page-edge")
        let at2 = pv.convert(CGPoint(x: 250 * k, y: 220 * k), to: win)
        _ = crop(cv, around: at2, name: "marker-chisel")
        write("        marker: pictures ink-marker-*.png · beside-the-page tiles \(pv.reachLocal.width > pv.bounds.width ? "on" : "off")")
    }

    /// Pinches to `z` and times how long until every tile on screen has drawn at the new size; and how sharp
    /// the screen looks along the way, as a share of how sharp it ends up.
    static func zoomTimed(_ cv: CanvasView, _ z: CGFloat) async -> Double {
        // a pinch: 18 frames over 300 ms, the way fingers move, then let go
        let z0 = cv.zoomScale
        cv.simulatingPinch = true
        for f in 1...18 {
            let u = Double(f) / 18, e = u * u * (3 - 2 * u)
            cv.setZoomScale(z0 + (z - z0) * CGFloat(e), animated: false)
            cv.updateTiles(pinching: true)
            await wait(1.0 / 60)
        }
        cv.simulatingPinch = false
        let before = PageTiles.stats().count
        let t = Date()
        cv.scrollViewDidEndZooming(cv, with: cv.content, atScale: z)
        var early: [(Int, Double)] = []
        for ms in [16, 50, 120, 250] {
            let left = Double(ms) / 1000 - Date().timeIntervalSince(t)
            if left > 0 { await wait(left) }
            early.append((ms, sharpness(cv)))
        }
        // done when no tile has drawn for 200 ms
        while Date().timeIntervalSince(t) < 6 {
            await wait(0.02)
            let st = PageTiles.stats()
            if st.count > before && CFAbsoluteTimeGetCurrent() - st.last > 0.2 { break }
        }
        let st = PageTiles.stats(), last = st.count
        let ms = max(0, st.last - t.timeIntervalSinceReferenceDate) * 1000
        await wait(0.3)
        let final = max(0.0001, sharpness(cv))
        let seen = early.map { String(format: "%d ms %.0f%%", $0.0, 100 * $0.1 / final) }.joined(separator: ", ")
        write(String(format: "        pinch to %.1f×, after letting go: tiles done after %.0f ms (%d tiles drawn) · sharpness vs final: %@", z, ms, last - before, seen))
        write(String(format: "        drawing so far: %d tiles, %.1f ms each on average", st.count, st.count > 0 ? st.secs * 1000 / Double(st.count) : 0))
        return ms
    }

    static func run() {
        start()
        Task { @MainActor in
            Settings.shared.t.localOcr = false
            let base = await settle(4); log("in the library, nothing open (base)")
            // a realistic notebook
            let lib = Library.shared
            guard let id = lib.newNotebook("MemProfile", in: nil, paper: "eng"), let it = lib.items[id] else { write("FAIL: couldn't make the notebook"); return finish() }
            let n = await Task.detached { () -> Int in
                var nb = Notebook(); nb.paper = "eng"
                nb.pages = (0..<24).map { i in var p = Page(); p.strokes = handwriting(seed: i); return p }
                _ = NotebookFile.save(nb, at: it.url)
                return nb.pages.reduce(0) { $0 + $1.strokes.count }
            }.value
            await wait(1)
            let a = log("made a 24-page notebook (\(n) strokes), not open yet")
            lib.openDoc(it.id)
            await wait(3)
            guard let m = await session(base: base) else { return finish() }
            let open = m["open"]!, scrolled = m["scrolled"]!, z2 = m["z2"]!, zmax = m["zmax"]!, back = m["back"]!, wrote = m["wrote"]!, idx = m["idx"]!

            lib.closeTab(it.id); lib.go(.library(nil))
            let closed = await settle(6); log("closed the notebook (should be back near base)")
            write("        editors made while it was open: \(EditorController.made) (should be 1) · still alive: \(EditorController.alive)")
            _ = await settle(20); log("20 s later")
            write("        still alive: \(EditorController.alive)")
            PageThumb.cache.removeAllObjects(); DocThumb.cache.removeAllObjects()
            let noCache = await settle(2); write(String(format: "        thumbnail caches: %.1f MB", closed - noCache))

            write("")
            write("SUMMARY (MB)")
            write(String(format: "base %.0f · open %.0f (+%.0f) · scrolled %.0f (+%.0f) · zoom 2× %.0f · zoom max %.0f · back 1× %.0f · writing %.0f · index %.0f · closed %.0f (leak %+.0f) · peak %.0f",
                         base, open, open - base, scrolled, scrolled - base, z2, zmax, back, wrote, idx, closed, closed - base, peak))
            write(String(format: "notebook file made: %.0f MB above base before opening", a - base))
            finish()
        }
    }

    /// The notebook open: its editor and canvas live only inside here, so after closing nothing of the
    /// profile's own keeps them alive.
    static func session(base: Double) async -> [String: Double]? {
        guard let ed = UIState.shared.editor, let cv = ed.canvas else { write("FAIL: the notebook didn't open"); return nil }
        let open = await settle(); log("opened at 1×")
        write("        " + inventory(cv))
        for i in 0..<ed.nb.pages.count { cv.jump(page: i, y: nil, animated: false); await wait(0.35) }
        cv.jump(page: 0, y: nil, animated: false)
        let scrolled = await settle(); log("scrolled through every page and back")
        write("        " + inventory(cv))

        // where it goes, from the parts' own sizes
        var tiles = 0, pics = 0
        for p in cv.pages { tiles += p.tiles.heldBytes; if let cg = p.under.image?.cgImage { pics += cg.bytesPerRow * cg.height } }
        let pts = ed.nb.pages.reduce(0) { $0 + $1.strokes.reduce(0) { $0 + $1.pts.count } }
        let strokes = ed.nb.pages.reduce(0) { $0 + $1.strokes.count }
        let data = Double(pts * 8 + strokes * 260) / 1_048_576        // point arrays + each stroke's fields and id
        let mbT = Double(tiles) / 1_048_576, mbP = Double(pics) / 1_048_576
        write("  where it goes (notebook open, after scrolling):")
        write(String(format: "        the library and app, nothing open: %.1f MB", base))
        write(String(format: "        page tiles on screen: %.1f MB = %.2f screenfuls", mbT, mbT / screenMB()))
        write(String(format: "        small page pictures under them: %.1f MB", mbP))
        write(String(format: "        the notebook's ink (%d strokes, %d points): %.1f MB", strokes, pts / 3, data))
        write(String(format: "        everything else (editor, toolbars, page views): %.1f MB", scrolled - base - mbT - mbP - data))
        cv.dropOffscreenTiles()
        let dropped = await settle(); write(String(format: "        (check: dropping tiles of pages off screen frees %.1f MB — nothing is kept for them)", scrolled - dropped))

        write("  zoom:")
        _ = await zoomTimed(cv, 2)
        let z2 = await settle(); log("zoomed 2×"); write("        " + inventory(cv))
        _ = await zoomTimed(cv, cv.maximumZoomScale)
        let zmax = await settle(); log(String(format: "zoomed %.0f× (most)", cv.maximumZoomScale)); write("        " + inventory(cv))
        _ = await zoomTimed(cv, 3)
        _ = await zoomTimed(cv, 1)
        let back = await settle(); log("back to 1×"); write("        " + inventory(cv))

        seamCheck(ed.nb, pkg: ed.pkg)
        await markerPictures(cv, ed)
        write("  ink while drawing (pictures in the CI files: ink-*.png):")
        for z in [1.0, 1.6, 2.4] as [CGFloat] { await inkWhileDrawing(cv, ed, zoom: z) }
        // and with smoothing and the thin start and end on
        Settings.shared.t.pen.smooth = 0.5; Settings.shared.t.pen.taper = true
        for z in [1.0, 1.6] as [CGFloat] { await inkWhileDrawing(cv, ed, zoom: z) }
        Settings.shared.t.pen.smooth = nil; Settings.shared.t.pen.taper = nil
        _ = await zoomTimed(cv, 2)      // write zoomed in: where blur would show
        // writing: the stroke in progress is drawn on the live layer, a point a frame, like the Pencil
        let pv = cv.pages[0], k = pv.bounds.width / Ink.PW
        var s = Stroke(); s.color = "#1d1d1f"; s.w = 2.0
        for f in 0..<60 {
            s.pts += [120 + Double(f) * 4, 400 + sin(Double(f) / 4) * 14, 0.5]
            pv.live.stroke = s
            let x = 120 + Double(f) * 4, y = 400.0
            pv.live.setNeedsDisplay(CGRect(x: (x - 30) * k, y: (y - 30) * k, width: 60 * k, height: 60 * k).offsetBy(dx: -pv.live.frame.minX, dy: -pv.live.frame.minY))
            await wait(1.0 / 120)
        }
        let mid = await settle(0.3); log("writing a word (pen down)"); write("        " + inventory(cv))
        write(String(format: "        resolution: screen × zoom %.2f · live ink drawn at %.2f · tiles drawn at %.2f", (cv.window?.screen.scale ?? 2) * cv.zoomScale, pv.live.contentScaleFactor, pv.tiles.scale))
        pv.live.stroke = nil; ed.commit(s, page: 0)
        let wrote = await settle(1); log("pen up, stroke kept"); write("        " + inventory(cv))
        _ = mid

        ed.fly = "index"; let idx = await settle(4); log("index open")
        ed.fly = nil; await wait(1)
        return ["open": open, "scrolled": scrolled, "z2": z2, "zmax": zmax, "back": back, "wrote": wrote, "idx": idx]
    }

    static func finish() {
        sampler?.cancel()
        write(String(format: "peak %.0f MB", peak))
        write("RESULT DONE")
    }

    /// Handwriting-like strokes: lines of short words, each letter a small looping stroke.
    nonisolated static func handwriting(seed: Int) -> [Stroke] {
        var r = UInt64(seed + 1) &* 6364136223846793005
        func rnd() -> Double { r = r &* 6364136223846793005 &+ 1442695040888963407; return Double(r >> 11) / Double(1 << 53) }
        var out: [Stroke] = []
        var y = 70.0
        while y < 980 && out.count < 340 {
            var x = 50.0
            while x < 740 {
                let letters = 2 + Int(rnd() * 5)
                for _ in 0..<letters {
                    var s = Stroke(); s.color = "#1d1d1f"; s.w = 2.0
                    let n = 14 + Int(rnd() * 18)
                    var px = x, py = y
                    for k in 0..<n {
                        let a = Double(k) / Double(n) * 2 * .pi * (1 + rnd())
                        px += cos(a) * 1.6 + 0.5; py = y - 8 * sin(a) * rnd()
                        s.pts += [px, py, 0.35 + rnd() * 0.4]
                    }
                    out.append(s)
                    x = px + 2
                }
                x += 14
            }
            y += 34
        }
        for k in 0..<6 {
            var h = Stroke(); h.tool = "hl"; h.color = "#ffd60a"; h.w = 14
            let yy = 90.0 + Double(k) * 150
            h.pts = [60, yy, 0.5, 300, yy, 0.5, 520, yy, 0.5]
            out.append(h)
        }
        return out
    }
}
