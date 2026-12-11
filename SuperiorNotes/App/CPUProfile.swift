import UIKit

/// CI only (`-SNSnap cpuprofile`): how much work the app does in ordinary use — the thing that drains battery.
/// For each step: processor time (all threads, as % of one core), the main thread's share, wakeups per second
/// (how often the app gets the processor back from sleep; an idle app should be near zero), and where the time
/// went, from the app's own section timers. Same 24-page notebook as the memory profile. Writes memprofile.txt.
@MainActor
enum CPUProfile {
    struct Meter {
        var cpu = 0.0, main = 0.0, wakeups = 0.0, t = 0.0
        static var mainPort: thread_act_t = 0
        static func now() -> Meter {
            var m = Meter()
            m.cpu = Energy.processCPU()
            var info = thread_basic_info(), n = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(mainPort, thread_flavor_t(THREAD_BASIC_INFO), $0, &n) } }
            if kr == KERN_SUCCESS {
                m.main = Double(info.user_time.seconds) + Double(info.user_time.microseconds) / 1e6 + Double(info.system_time.seconds) + Double(info.system_time.microseconds) / 1e6
            }
            var p = task_power_info(), pn = mach_msg_type_number_t(MemoryLayout<task_power_info>.size / MemoryLayout<integer_t>.size)
            let pk = withUnsafeMutablePointer(to: &p) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(pn)) { task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), $0, &pn) } }
            if pk == KERN_SUCCESS { m.wakeups = Double(p.task_interrupt_wakeups + p.task_platform_idle_wakeups) }
            m.t = CACurrentMediaTime()
            return m
        }
    }
    static var mark = Meter()
    static var rows: [(String, Double, Double, Double)] = []

    static func begin() { Energy.resetSections(); mark = Meter.now() }
    /// Ends a step: logs CPU %, main-thread %, wakeups/s, ms per frame if frames were given, and the top sections.
    static func end(_ name: String, frames: Int = 0) {
        let n = Meter.now(), dt = max(0.001, n.t - mark.t)
        let cpu = (n.cpu - mark.cpu) / dt * 100, main = (n.main - mark.main) / dt * 100, wk = (n.wakeups - mark.wakeups) / dt
        var line = String(format: "%-44@ CPU %5.1f%%  main %5.1f%%  wakeups %6.1f/s", name as NSString, cpu, main, wk)
        if frames > 0 { line += String(format: "  main thread %.2f ms a frame", (n.main - mark.main) * 1000 / Double(frames)) }
        MemProfile.write(line)
        let secs = Energy.sectionTimes().filter { $0.value > 0.0005 }.sorted { $0.value > $1.value }.prefix(6)
        if !secs.isEmpty { MemProfile.write("      " + secs.map { String(format: "%@ %.0f ms", $0.key, $0.value * 1000) }.joined(separator: " · ")) }
        rows.append((name, cpu, main, wk))
    }
    static func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    static func run() {
        MemProfile.start(sampling: false)
        Meter.mainPort = mach_thread_self()
        Task { @MainActor in
            Settings.shared.t.localOcr = false
            Energy.on = true
            await wait(4)
            begin(); await wait(10); end("library, idle 10 s")

            let lib = Library.shared
            guard let id = lib.newNotebook("CPUProfile", in: nil, paper: "eng"), let it = lib.items[id] else { MemProfile.write("FAIL"); return MemProfile.finish() }
            await Task.detached {
                var nb = Notebook(); nb.paper = "eng"
                nb.pages = (0..<24).map { i in var p = Page(); p.strokes = MemProfile.handwriting(seed: i); return p }
                _ = NotebookFile.save(nb, at: it.url)
            }.value
            await wait(1)
            begin(); lib.openDoc(it.id); await wait(3); end("opening the notebook (3 s)")
            await session()
            begin(); lib.closeTab(it.id); lib.go(.library(nil)); await wait(8); end("closing it (8 s: save, thumbnail, PDF copy)")
            begin(); await wait(10); end("library again, idle 10 s")
            MemProfile.write("")
            MemProfile.write("SUMMARY: " + rows.map { String(format: "%@ %.1f%%", $0.0, $0.1) }.joined(separator: " · "))
            MemProfile.finish()
        }
    }

    static func session() async {
        guard let ed = UIState.shared.editor, let cv = ed.canvas else { MemProfile.write("FAIL: didn't open"); return }
        await wait(2)
        begin(); await wait(10); end("notebook open, idle 10 s")

        // scrolling: 3 s of steady flick, a frame at a time
        let frames = 180
        begin()
        for f in 0..<frames { cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: CGFloat(f) * 14), animated: false); await wait(1.0 / 60) }
        end("scrolling (3 s)", frames: frames)
        begin(); await wait(2); end("after scrolling, 2 s (tiles catching up)")

        // pinching in and out
        begin()
        cv.simulatingPinch = true
        for f in 0..<120 {
            let z = 1 + 1.5 * (1 - cos(Double(f) / 120 * 2 * .pi)) / 2
            cv.setZoomScale(CGFloat(z), animated: false); cv.updateTiles(pinching: true)
            await wait(1.0 / 60)
        }
        cv.simulatingPinch = false
        cv.scrollViewDidEndZooming(cv, with: cv.content, atScale: cv.zoomScale)
        end("pinching in and out (2 s)", frames: 120)
        begin(); await wait(2); end("after the pinch, 2 s")

        // writing: 12 words, the ink in progress drawn a point a frame, each kept when the pen lifts
        cv.jump(page: 0, y: nil, animated: false); await wait(0.5)
        let pv = cv.pages[0], k = pv.bounds.width / Ink.PW
        var n = 0
        begin()
        for w in 0..<12 {
            var s = Stroke(); s.color = "#1d1d1f"; s.w = 2.0
            let x0 = 80.0 + Double(w % 4) * 170, y0 = 200.0 + Double(w / 4) * 60
            for f in 0..<30 {
                let x = x0 + Double(f) * 4, y = y0 + sin(Double(f) / 3) * 10
                s.pts += [x, y, 0.5]
                pv.live.stroke = s
                pv.live.setNeedsDisplay(CGRect(x: (x - 20) * k, y: (y - 20) * k, width: 40 * k, height: 40 * k).offsetBy(dx: -pv.live.frame.minX, dy: -pv.live.frame.minY))
                await wait(1.0 / 120); n += 1
            }
            pv.live.stroke = nil; ed.commit(s, page: 0)
            await wait(0.15)
        }
        end("writing 12 words (≈5 s)", frames: n)
        begin(); await wait(6); end("after writing, 6 s (autosave)")

        // what a pause in writing costs, then and now: rewriting the whole notebook vs. the changed page
        let nb = ed.nb, u = ed.pkg
        let full = await Task.detached { () -> Double in let t = Energy.threadCPU(); _ = NotebookFile.save(nb, at: u); return Energy.threadCPU() - t }.value
        let one = await Task.detached { () -> Double in let t = Energy.threadCPU(); NotebookFile.writeJournal([nb.pages[0]], at: u); return Energy.threadCPU() - t }.value
        MemProfile.write(String(format: "a pause while writing, before: rewrite the whole notebook (%d pages) %.0f ms of processor · now: write the changed page %.1f ms (%.0f× less; grows with the notebook, so ~%.0f ms before on a 300-page one)",
                                nb.pages.count, full * 1000, one * 1000, full / max(one, 0.0001), full * 1000 * 300 / Double(nb.pages.count)))

        begin(); ed.fly = "index"; await wait(4); end("index open (4 s)")
        ed.fly = nil; await wait(1)
        begin(); await wait(10); end("notebook open again, idle 10 s")
    }
}
