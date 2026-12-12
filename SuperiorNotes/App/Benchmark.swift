import SwiftUI
import UIKit

/// A repeatable workout for comparing battery drain with another notes app: the same routine every time, for as
/// long as you choose, on a throwaway 24-page notebook of handwriting. Each round: scroll down and back, pinch in
/// and out, write twelve words, rest. Afterwards it shows the processor time used and the battery it took, and
/// the notebook goes to Recently Deleted. Settings → Performance → Benchmark.
@MainActor
final class Benchmark: ObservableObject {
    static let shared = Benchmark()
    @Published var running = false
    @Published var left: TimeInterval = 0
    @Published var result: String? = UserDefaults.standard.string(forKey: "bench.last")
    private var stop = false

    func cancel() { stop = true }

    func run(minutes: Double) {
        guard !running else { return }
        running = true; stop = false
        UIApplication.shared.isIdleTimerDisabled = true
        UIDevice.current.isBatteryMonitoringEnabled = true
        UIState.shared.modal = nil
        Task { @MainActor in
            let lib = Library.shared
            guard let id = lib.newNotebook("Benchmark", in: nil, paper: "eng"), let it = lib.items[id] else { finish(nil); return }
            await Task.detached {
                var nb = Notebook(); nb.paper = "eng"
                nb.pages = (0..<24).map { i in var p = Page(); p.strokes = MemProfile.handwriting(seed: i); return p }
                _ = NotebookFile.save(nb, at: it.url)
            }.value
            lib.openDoc(it.id)
            try? await Task.sleep(for: .seconds(2))
            let b0 = UIDevice.current.batteryLevel, c0 = Energy.processCPU(), t0 = Date(), end = t0.addingTimeInterval(minutes * 60)
            var rounds = 0
            while Date() < end && !stop {
                guard let ed = UIState.shared.editor, let cv = ed.canvas else { break }
                await round(ed, cv, until: end)
                rounds += 1
            }
            let secs = Date().timeIntervalSince(t0), cpu = (Energy.processCPU() - c0) / max(secs, 1) * 100
            let b1 = UIDevice.current.batteryLevel
            let battery = (b0 >= 0 && b1 >= 0) ? String(format: "%.0f%% battery", max(0, (b0 - b1) * 100)) : "battery unknown"
            let s = String(format: "%.0f min · %d rounds · processor %.1f%% of one core · %@ · %@", secs / 60, rounds, cpu, battery,
                           UIDevice.current.batteryState == .unplugged ? "on battery" : "plugged in (battery number not meaningful)")
            lib.closeTab(it.id); lib.go(.library(nil))
            try? await Task.sleep(for: .seconds(2))
            lib.trash(it.id)
            finish(s)
        }
    }

    private func finish(_ s: String?) {
        running = false
        UIApplication.shared.isIdleTimerDisabled = false
        if let s { result = s; UserDefaults.standard.set(s, forKey: "bench.last"); UIState.shared.say("Benchmark done: " + s) }
    }

    private func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    /// One round: about 12 seconds.
    private func round(_ ed: EditorController, _ cv: CanvasView, until end: Date) async {
        func tick() { left = max(0, end.timeIntervalSinceNow) }
        // scroll down 3 s and back
        let y0 = cv.contentOffset.y
        for f in 0..<180 where !stop { cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: y0 + CGFloat(f) * 14), animated: false); await wait(1.0 / 60) }
        cv.setContentOffset(CGPoint(x: cv.contentOffset.x, y: y0), animated: false); tick()
        await wait(1)
        // pinch in and out, 2 s
        cv.simulatingPinch = true
        for f in 0..<120 where !stop {
            cv.setZoomScale(CGFloat(1 + 1.5 * (1 - cos(Double(f) / 120 * 2 * .pi)) / 2), animated: false)
            await wait(1.0 / 60)
        }
        cv.simulatingPinch = false
        cv.scrollViewDidEndZooming(cv, with: cv.content, atScale: cv.zoomScale); tick()
        await wait(1)
        // write twelve words on the first page, a point a frame
        cv.jump(page: 0, y: nil, animated: false)
        await wait(0.3)
        guard !cv.pages.isEmpty else { return }
        let pv = cv.pages[0]
        for w in 0..<12 where !stop {
            var s = Stroke(); s.color = "#1d1d1f"; s.w = 2.2
            let x0 = 80.0 + Double(w % 4) * 170, y0 = 200.0 + Double((w / 4) % 10) * 60
            s.pts = [x0, y0, 0.5]
            for f in 1..<30 {
                s.pts += [x0 + Double(f) * 4, y0 + sin(Double(f) / 3) * 10, 0.5]
                pv.live.stroke = s; pv.live.strokeGrew()
                await wait(1.0 / 120)
            }
            pv.live.stroke = nil; ed.commit(s, page: 0)
            await wait(0.15)
        }
        for _ in 0..<12 { ed.undo() }; tick()        // take the words back off: the page stays the same over a long run
        await wait(2)
        tick()
    }
}

/// While it runs: time left and Stop, at the top of the screen.
struct BenchmarkBar: View {
    @ObservedObject var b = Benchmark.shared
    var body: some View {
        if b.running {
            HStack(spacing: 10) {
                Image(systemName: "stopwatch")
                Text(String(format: "Benchmark · %d:%02d left", Int(b.left) / 60, Int(b.left) % 60)).monospacedDigit()
                Button("Stop") { b.cancel() }.fontWeight(.semibold)
            }
            .font(.system(size: 14))
            .padding(.horizontal, 16).frame(height: 40)
            .glass(Capsule())
            .padding(.top, 8)
        }
    }
}

/// Settings → Performance.
struct BenchmarkSettings: View {
    @ObservedObject var b = Benchmark.shared
    @State private var minutes = 15.0
    var body: some View {
        Section {
            Pk("Run for", "How long the test routine loops", $minutes) { Text("5 min").tag(5.0); Text("15 min").tag(15.0); Text("30 min").tag(30.0); Text("60 min").tag(60.0) }
            Button("Start benchmark", systemImage: "stopwatch") { b.run(minutes: minutes) }.disabled(b.running)
            if let r = b.result { Text(r).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Benchmark") } footer: {
            Text("Writes, scrolls and zooms on a throwaway notebook, the same way every time. For a battery comparison: unplug, set the same brightness, run it here, then do the same in the other app for the same time, and compare Settings → Battery.")
        }
    }
}
