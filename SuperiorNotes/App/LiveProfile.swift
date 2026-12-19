import UIKit
import Darwin
import Combine
import QuartzCore
import MachO

/// Report a problem → Record 1 minute: a full performance recording of a minute of ordinary use, sent as a report.
///
/// What it records:
/// - every screen frame, the frames that were missed, and what was going on (writing, scrolling, zooming, a menu…)
/// - every main-thread run loop turn over 4 ms, split into "handling events" and "layout + drawing + sending to screen"
/// - the main thread's call stack 200 times a second while it's busy (a sampling profiler), and the stacks of any
///   other thread that used the processor, 50 times a second
/// - processor time per thread, memory, heat, Low Power Mode
/// - Pencil timing (how late touches arrive, move/draw/end times), the app's own timed sections
/// - SwiftUI updates per second, and every change of screen, page, zoom, tool and menu
/// System functions are named on the iPad (dladdr). The app's own come out as app@<function start> (TestFlight builds carry no
/// names) and are named afterwards from that build's dSYM (CI artifact dsym-<build>): Tools/symbolize.py.
final class LiveProfile {
    static let shared = LiveProfile()
    nonisolated(unsafe) static var on = false
    static let seconds = 60.0

    // MARK: shared with the sampler thread (raw memory: no locks, no Swift access checks)
    private let flags = UnsafeMutablePointer<Double>.allocate(capacity: 4)   // [busy (0/1), turn start, context, running]
    private var mainPort: thread_act_t = 0
    private var mainLo: UInt = 0, mainHi: UInt = 0

    // MARK: main thread data
    private struct Frame { var t: Double; var gap: Float; var missed: UInt16; var ctx: UInt8 }
    private struct Turn { var t: Double; var d: Float; var commit: Float; var ctx: UInt8 }
    private var frames: [Frame] = [], turns: [Turn] = []
    private var prevTarget = 0.0, t0 = 0.0, link: CADisplayLink?, timer: Timer?
    private var obsStart: CFRunLoopObserver?, obsPre: CFRunLoopObserver?, obsEnd: CFRunLoopObserver?
    private var preAt = 0.0
    private var timeline: [(Double, String)] = []
    private var lastState: [String: String] = [:]
    private var mem: [(Double, Double)] = []
    private var thermal: [(Double, String)] = []
    private var late: [Float] = [], moveMs: [Float] = [], paintMs: [Float] = [], endMs: [Float] = []
    private var updates: [String: [Int]] = [:]        // SwiftUI change notifications per second, per object
    private var subs: [AnyCancellable] = []
    private weak var canvas: CanvasView?
    private var watchedEditor: ObjectIdentifier?
    private var sections0: [String: Double] = [:], calls0: [String: Int] = [:]
    private var energyWas = false, diagWas = false
    private var startState: [String: String] = [:]
    private var diagnostics: [(Double, String)] = []
    private var pill: UIView?, pillLabel: UILabel?, shownSec = -1
    private var hidden = false

    // MARK: sampler thread data
    private struct Sample { var t: Double; var thread: Int32; var stack: Int32; var ctx: UInt8 }
    private var samples: [Sample] = []
    private var stacks: [[UInt]] = [], stackIDs: [[UInt]: Int32] = [:]
    private var threadNames: [Int32: String] = [:]
    private var threadCPU: [Int32: (total: Double, peak: Double)] = [:]
    private var hangs: [(Double, Double)] = []
    private var samplerDone = DispatchSemaphore(value: 0)

    private init() { flags.initialize(repeating: 0, count: 4) }

    // MARK: start / stop

    @MainActor func start() {
        guard !Self.on else { return }
        reset()
        Self.on = true
        energyWas = Energy.on; diagWas = Diag.off
        Energy.on = true; Diag.off = false
        sections0 = Energy.sectionTimes(); calls0 = Energy.sectionCalls()
        startState = Report.state()
        t0 = CACurrentMediaTime()
        let pt = pthread_self()
        mainHi = UInt(bitPattern: pthread_get_stackaddr_np(pt)); mainLo = mainHi &- UInt(pthread_get_stacksize_np(pt))
        mainPort = mach_thread_self()
        flags[0] = 1; flags[1] = t0; flags[2] = Double(context()); flags[3] = 1

        // frames
        let l = CADisplayLink(target: self, selector: #selector(frame(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: Float(UIScreen.main.maximumFramesPerSecond), preferred: Float(UIScreen.main.maximumFramesPerSecond))
        l.add(to: .main, forMode: .common); link = l

        // run loop turns: start (first thing after waking), before Core Animation's commit, end (last thing before sleeping)
        let f = flags
        obsStart = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min) { _, _ in
            f[1] = CACurrentMediaTime(); f[0] = 1
        }
        obsPre = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_999_000) { [weak self] _, _ in
            self?.preAt = CACurrentMediaTime()
        }
        obsEnd = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { [weak self] _, _ in
            guard let self else { return }
            let now = CACurrentMediaTime(), d = now - f[1]
            f[0] = 0
            if d > 0.004, self.turns.count < 40_000 {
                let c = self.preAt >= f[1] ? now - self.preAt : 0
                self.turns.append(Turn(t: f[1] - self.t0, d: Float(d), commit: Float(c), ctx: UInt8(f[2])))
            }
        }
        for o in [obsStart, obsPre, obsEnd] { if let o { CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes) } }

        // state, memory, heat, the timer pill: 4 times a second
        let tm = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(tm, forMode: .common); timer = tm

        // SwiftUI updates
        watch(Library.shared, "Library"); watch(UIState.shared, "UIState"); watch(Settings.shared, "Settings")
        NotificationCenter.default.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)

        // the sampler
        let th = Thread { [weak self] in self?.samplerLoop() }
        th.name = "sn.profiler"; th.qualityOfService = .userInteractive; th.stackSize = 1 << 20
        th.start()

        showPill()
        tick()
        UIState.shared.say("Recording — use the app normally for a minute")
    }

    @MainActor func stop(send: Bool = true) {
        guard Self.on else { return }
        Self.on = false
        flags[3] = 0
        link?.invalidate(); link = nil
        timer?.invalidate(); timer = nil
        for o in [obsStart, obsPre, obsEnd] { if let o { CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes) } }
        obsStart = nil; obsPre = nil; obsEnd = nil
        subs.removeAll()
        NotificationCenter.default.removeObserver(self, name: UIApplication.didEnterBackgroundNotification, object: nil)
        pill?.removeFromSuperview(); pill = nil
        let secNow = Energy.sectionTimes(), callNow = Energy.sectionCalls()
        Energy.on = energyWas; Diag.off = diagWas
        let ink = InkStats.shared.summary, endState = Report.state()
        let dur = CACurrentMediaTime() - t0
        guard send else { return }
        UIState.shared.say("Recording done — sending")
        let sem = samplerDone
        DispatchQueue.global(qos: .utility).async { [self] in
            _ = sem.wait(timeout: .now() + 2)
            let text = report(dur: dur, sections: secNow, calls: callNow, ink: ink, endState: endState)
            Self.save(text)
            Task {
                let ok = await Report.send(text: String(format: "Performance recording (%.0f s)", dur), state: startState, image: nil, profile: text)
                await MainActor.run {
                    if ok { Self.clearPending(); UIState.shared.say("Performance recording sent — thanks") }
                    else { UIState.shared.say("Couldn't send — it'll try again next time the app opens") }
                }
            }
        }
    }

    @objc private func background() { MainActor.assumeIsolated { stop() } }

    private func reset() {
        frames = []; frames.reserveCapacity(Int(Self.seconds) * 125)
        turns = []; turns.reserveCapacity(4000)
        samples = []; samples.reserveCapacity(20_000)
        stacks = []; stackIDs = [:]; threadNames = [:]; threadCPU = [:]; hangs = []
        timeline = []; lastState = [:]; mem = []; thermal = []; late = []; moveMs = []; paintMs = []; endMs = []
        updates = [:]; subs = []; watchedEditor = nil; diagnostics = []; prevTarget = 0; shownSec = -1
        samplerDone = DispatchSemaphore(value: 0)
    }

    // MARK: hooks (main thread)

    func inkLate(_ s: Double) { if Self.on, late.count < 30_000 { late.append(Float(s)) } }
    func ink(_ k: InkStats.K, _ d: Double) {
        guard Self.on else { return }
        switch k { case .moved: if moveMs.count < 30_000 { moveMs.append(Float(d * 1000)) }
        case .paint: if paintMs.count < 30_000 { paintMs.append(Float(d * 1000)) }
        case .ended: endMs.append(Float(d * 1000)) }
    }

    private func watch<O: ObservableObject>(_ o: O, _ name: String) {
        subs.append(o.objectWillChange.sink { [weak self] _ in
            guard let self, Self.on else { return }
            let s = Int(CACurrentMediaTime() - self.t0)
            var a = self.updates[name] ?? []
            while a.count <= s { a.append(0) }
            a[s] += 1; self.updates[name] = a
        })
    }

    /// What's going on, as bits: 1 writing, 2 scrolling, 4 zooming, 8 in a notebook, 16 a menu or sheet is open.
    @MainActor private func context() -> Int {
        var c = 0
        if InkStats.shared.writing { c |= 1 }
        if let cv = canvas { if cv.isDragging || cv.isDecelerating { c |= 2 }; if cv.isZooming || cv.isZoomBouncing { c |= 4 }; c |= 8 }
        if UIState.shared.modal != nil { c |= 16 }
        return c
    }
    static func ctxName(_ c: UInt8) -> String {
        if c & 1 != 0 { return "writing" }
        if c & 4 != 0 { return "zooming" }
        if c & 2 != 0 { return "scrolling" }
        if c & 16 != 0 { return "menu/sheet open" }
        if c & 8 != 0 { return "notebook (other)" }
        return "library"
    }

    @objc private func frame(_ l: CADisplayLink) {
        MainActor.assumeIsolated {
            let c = context(); flags[2] = Double(c)
            let now = l.timestamp
            if prevTarget > 0, frames.count < 20_000 {
                let gap = now - prevTarget, period = max(1.0 / 125, l.targetTimestamp - l.timestamp)
                let missed = max(0, Int((gap / period).rounded()))
                frames.append(Frame(t: now - t0, gap: Float(gap + period), missed: UInt16(min(missed, 60_000)), ctx: UInt8(c)))
            }
            prevTarget = l.targetTimestamp
            if now - t0 >= Self.seconds { stop() }
        }
    }

    @MainActor private func tick() {
        let now = CACurrentMediaTime() - t0
        let lib = Library.shared, ui = UIState.shared
        var s: [String: String] = [:]
        switch lib.view {
        case .library(let f): s["screen"] = "library " + (f.flatMap { lib.items[$0]?.name } ?? "top"); canvas = nil
        case .doc(let id):
            s["screen"] = "notebook " + (lib.items[id]?.name ?? "?")
            if let e = Tools.editor(id) {
                canvas = e.canvas
                s["page"] = "\(e.curPage + 1)/\(e.nb.pages.count)"
                s["zoom"] = String(format: "%.2f", e.zoom)
                s["panel"] = e.fly ?? "none"
                s["selection"] = e.sel != nil ? "yes" : "no"
                s["shape edit"] = e.shp != nil ? "yes" : "no"
                s["text edit"] = e.textEditing != nil ? "yes" : "no"
                let oid = ObjectIdentifier(e)
                if watchedEditor != oid { watchedEditor = oid; watch(e, "Editor") }
                if diagnostics.last.map({ now - $0.0 >= 5 }) ?? true { diagnostics.append((now, e.canvas?.diagnostics ?? "no canvas")) }
            }
        }
        let t = Settings.shared.t
        s["tool"] = "\(t.tool)"
        s["menu"] = ui.modal.map { "\($0)" } ?? "none"
        for (k, v) in s.sorted(by: { $0.key < $1.key }) where lastState[k] != v { timeline.append((now, "\(k): \(v)")) }
        lastState = s
        mem.append((now, MemTest.footprint()))
        let th: String = { switch ProcessInfo.processInfo.thermalState { case .nominal: "normal"; case .fair: "warm"; case .serious: "hot"; case .critical: "critical"; @unknown default: "?" } }()
        let tl = th + (ProcessInfo.processInfo.isLowPowerModeEnabled ? ", Low Power" : "")
        if thermal.last?.1 != tl { thermal.append((now, tl)) }
        // the pill: once a second
        let left = max(0, Int((Self.seconds - now).rounded(.up)))
        if left != shownSec { shownSec = left; pillLabel?.text = String(format: "● Recording 0:%02ld  ·  Stop", left) }
    }

    // MARK: the timer pill (UIKit on the window: no SwiftUI updates while recording)

    @MainActor private func showPill() {
        guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        let v = UIView(), l = UILabel()
        v.backgroundColor = UIColor.black.withAlphaComponent(0.78); v.layer.cornerRadius = 15; v.layer.cornerCurve = .continuous
        l.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold); l.textColor = .white
        l.text = "● Recording 1:00  ·  Stop"
        l.translatesAutoresizingMaskIntoConstraints = false; v.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(l); win.addSubview(v)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 14), l.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -14),
            l.topAnchor.constraint(equalTo: v.topAnchor, constant: 7), l.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -7),
            v.centerXAnchor.constraint(equalTo: win.centerXAnchor), v.bottomAnchor.constraint(equalTo: win.safeAreaLayoutGuide.bottomAnchor, constant: -6),
        ])
        v.isAccessibilityElement = true; v.accessibilityLabel = "Recording. Tap to stop"; v.accessibilityTraits = .button
        v.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(pillTap)))
        pill = v; pillLabel = l
    }
    @objc private func pillTap() { MainActor.assumeIsolated { stop() } }

    // MARK: the sampler thread

    private func samplerLoop() {
        let me = mach_thread_self()
        let buf = UnsafeMutablePointer<UInt>.allocate(capacity: 128)
        defer { buf.deallocate(); mach_port_deallocate(mach_task_self_, me); samplerDone.signal() }
        var others: [(port: thread_act_t, id: Int32, lo: UInt, hi: UInt, cpu: Double)] = []
        var nextID: Int32 = 1
        var ids: [UInt64: Int32] = [:]
        threadNames[0] = "main"
        var i = 0, lastList = 0.0, lastCPU = CACurrentMediaTime()
        var cpuMark: [Int32: Double] = [:]
        var mainCPU0 = Self.cpu(mainPort)
        while flags[3] != 0 {
            let now = CACurrentMediaTime()
            // main thread, while it's busy
            if flags[0] != 0 {
                let n = Self.walk(mainPort, lo: mainLo, hi: mainHi, into: buf, max: 128)
                if n > 0 { record(buf, n, thread: 0, now: now) }
                let busy = now - flags[1]
                if busy > 0.25 {
                    if let h = hangs.last, abs(h.0 - (flags[1] - t0)) < 0.0005 { hangs[hangs.count - 1].1 = busy } else { hangs.append((flags[1] - t0, busy)) }
                }
            }
            // other threads: refresh the list 4 times a second; sample the ones that ran, 50 times a second
            if now - lastList > 0.25 {
                lastList = now
                for o in others { mach_port_deallocate(mach_task_self_, o.port) }
                others = []
                var list: thread_act_array_t?, cnt: mach_msg_type_number_t = 0
                if task_threads(mach_task_self_, &list, &cnt) == KERN_SUCCESS, let list {
                    for k in 0..<Int(cnt) {
                        let p = list[k]
                        if p == me || p == mainPort { mach_port_deallocate(mach_task_self_, p); continue }
                        let tid = Self.threadID(p)
                        let id: Int32
                        if let x = ids[tid] { id = x } else {
                            id = nextID; nextID += 1; ids[tid] = id
                            threadNames[id] = Self.name(p) ?? "thread \(id)"
                        }
                        var lo: UInt = 0, hi: UInt = 0
                        if let pt = pthread_from_mach_thread_np(p) {
                            hi = UInt(bitPattern: pthread_get_stackaddr_np(pt)); lo = hi &- UInt(pthread_get_stacksize_np(pt))
                            if let nm = Self.pname(pt), !nm.isEmpty { threadNames[id] = nm }
                        }
                        others.append((p, id, lo, hi, Self.cpu(p)))
                    }
                    vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(cnt) * MemoryLayout<thread_act_t>.stride))
                }
                // processor time per thread over the last quarter second
                let dt = max(0.001, now - lastCPU); lastCPU = now
                let m = Self.cpu(mainPort), md = m - mainCPU0; mainCPU0 = m
                var e = threadCPU[0] ?? (0, 0); e.total += md; e.peak = max(e.peak, md / dt); threadCPU[0] = e
                for o in others {
                    let d = max(0, o.cpu - (cpuMark[o.id] ?? o.cpu)); cpuMark[o.id] = o.cpu
                    var x = threadCPU[o.id] ?? (0, 0); x.total += d; x.peak = max(x.peak, d / dt); threadCPU[o.id] = x
                }
            }
            if i % 4 == 0 {
                for k in others.indices {
                    let c = Self.cpu(others[k].port)
                    if c - others[k].cpu > 0.0002, others[k].hi > 0 {
                        others[k].cpu = c
                        let n = Self.walk(others[k].port, lo: others[k].lo, hi: others[k].hi, into: buf, max: 128)
                        if n > 0 { record(buf, n, thread: others[k].id, now: now) }
                    } else { others[k].cpu = c }
                }
            }
            i += 1
            usleep(4600)
        }
        for o in others { mach_port_deallocate(mach_task_self_, o.port) }
    }

    private func record(_ buf: UnsafeMutablePointer<UInt>, _ n: Int, thread: Int32, now: Double) {
        guard samples.count < 60_000 else { return }
        let s = Array(UnsafeBufferPointer(start: buf, count: n))
        let id: Int32
        if let x = stackIDs[s] { id = x } else { id = Int32(stacks.count); stacks.append(s); stackIDs[s] = id }
        samples.append(Sample(t: now - t0, thread: thread, stack: id, ctx: UInt8(flags[2])))
    }

    /// Code addresses lose their pointer-signing bits (all code is well below 64 GB).
    private static let mask: UInt = 0x0000_000F_FFFF_FFFF

    /// The call stack of a thread: stops it for a moment, reads its registers, follows the frame pointers, resumes it.
    /// Nothing in between allocates or takes a lock (the stopped thread might hold it).
    private static func walk(_ t: thread_act_t, lo: UInt, hi: UInt, into buf: UnsafeMutablePointer<UInt>, max: Int) -> Int {
        #if arch(arm64)
        guard thread_suspend(t) == KERN_SUCCESS else { return 0 }
        var st = arm_thread_state64_t()
        var cnt = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &st) { p in
            p.withMemoryRebound(to: natural_t.self, capacity: Int(cnt)) { thread_get_state(t, ARM_THREAD_STATE64, $0, &cnt) }
        }
        var n = 0
        if kr == KERN_SUCCESS {
            buf[0] = UInt(st.__pc) & mask; n = 1
            let sp = UInt(st.__sp)
            let low = Swift.max(lo, sp)
            var fp = UInt(st.__fp)
            while n < max, fp >= low, fp &+ 16 <= hi, fp & 7 == 0 {
                guard let p = UnsafePointer<UInt>(bitPattern: fp) else { break }
                let next = p[0], ret = p[1] & mask
                if ret < 0x1000 { break }
                buf[n] = ret &- 1; n += 1           // the call instruction, not the one after it
                if next <= fp { break }
                fp = next
            }
        }
        thread_resume(t)
        return n
        #else
        return 0
        #endif
    }

    private static func cpu(_ t: thread_act_t) -> Double {
        var info = thread_basic_info(), n = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(t, thread_flavor_t(THREAD_BASIC_INFO), $0, &n) } }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds) + Double(info.user_time.microseconds) / 1e6 + Double(info.system_time.seconds) + Double(info.system_time.microseconds) / 1e6
    }
    private static func threadID(_ t: thread_act_t) -> UInt64 {
        var info = thread_identifier_info(), n = mach_msg_type_number_t(MemoryLayout<thread_identifier_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(t, thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &n) } }
        return kr == KERN_SUCCESS ? info.thread_id : UInt64(t)
    }
    private static func name(_ t: thread_act_t) -> String? { pthread_from_mach_thread_np(t).flatMap(pname) }
    private static func pname(_ pt: pthread_t) -> String? {
        var b = [CChar](repeating: 0, count: 64)
        guard pthread_getname_np(pt, &b, 64) == 0 else { return nil }
        let s = String(cString: b); return s.isEmpty ? nil : s
    }

    // MARK: names for addresses

    private struct Sym { let name: String; let module: String; let app: Bool }
    private final class Symbolizer {
        var appLo: UInt = 0, appHi: UInt = 0, slide: UInt = 0, uuid = "?"
        var addrs: [UInt] = [], names: [String] = []
        var starts: [UInt] = []      // function starts (LC_FUNCTION_STARTS: in every build, unlike names)
        let demangle: (@convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?)?
        var cache: [UInt: Sym] = [:]
        init() {
            if let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_demangle") { demangle = unsafeBitCast(p, to: (@convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?).self) } else { demangle = nil }
            loadAppSymbols()
        }
        /// The app's own symbol table (local symbols too), read from the loaded binary's __LINKEDIT.
        func loadAppSymbols() {
            let me = #dsohandle
            var slide = 0
            for i in 0..<_dyld_image_count() where UnsafeRawPointer(_dyld_get_image_header(i)) == UnsafeRawPointer(me) { slide = _dyld_get_image_vmaddr_slide(i) }
            let h = me.assumingMemoryBound(to: mach_header_64.self)
            guard h.pointee.magic == UInt32(MH_MAGIC_64) else { return }
            var cmd = UnsafeRawPointer(me).advanced(by: MemoryLayout<mach_header_64>.size)
            var linkVM: UInt64 = 0, linkOff: UInt64 = 0, symoff: UInt32 = 0, nsyms: UInt32 = 0, stroff: UInt32 = 0
            var fsOff: UInt32 = 0, fsSize: UInt32 = 0, textVM: UInt64 = 0
            self.slide = UInt(bitPattern: slide)
            for _ in 0..<h.pointee.ncmds {
                let lc = cmd.assumingMemoryBound(to: load_command.self).pointee
                if lc.cmd == UInt32(LC_SEGMENT_64) {
                    let seg = cmd.assumingMemoryBound(to: segment_command_64.self).pointee
                    let name = withUnsafeBytes(of: seg.segname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                    if name == "__TEXT" { textVM = seg.vmaddr; appLo = UInt(seg.vmaddr) &+ UInt(bitPattern: slide); appHi = appLo &+ UInt(seg.vmsize) }
                    if name == "__LINKEDIT" { linkVM = seg.vmaddr; linkOff = seg.fileoff }
                } else if lc.cmd == UInt32(LC_FUNCTION_STARTS) {
                    let d = cmd.assumingMemoryBound(to: linkedit_data_command.self).pointee
                    fsOff = d.dataoff; fsSize = d.datasize
                } else if lc.cmd == UInt32(LC_UUID) {
                    let u = cmd.assumingMemoryBound(to: uuid_command.self).pointee
                    uuid = UUID(uuid: u.uuid).uuidString
                } else if lc.cmd == UInt32(LC_SYMTAB) {
                    let s = cmd.assumingMemoryBound(to: symtab_command.self).pointee
                    symoff = s.symoff; nsyms = s.nsyms; stroff = s.stroff
                }
                cmd = cmd.advanced(by: Int(lc.cmdsize))
            }
            guard linkVM > 0, let base = UnsafeRawPointer(bitPattern: UInt(linkVM) &+ UInt(bitPattern: slide) &- UInt(linkOff)) else { return }
            if fsSize > 0 {
                // ULEB128 gaps from the start of __TEXT
                let p = base.advanced(by: Int(fsOff)).assumingMemoryBound(to: UInt8.self)
                var a = UInt(textVM), k = 0, v: UInt = 0, shift: UInt = 0
                while k < Int(fsSize) {
                    let b = p[k]; k += 1
                    v |= UInt(b & 0x7f) << shift; shift += 7
                    if b & 0x80 == 0 { if v == 0 { break }; a &+= v; starts.append(a); v = 0; shift = 0 }
                }
            }
            guard nsyms > 0 else { return }
            let syms = base.advanced(by: Int(symoff)).assumingMemoryBound(to: nlist_64.self)
            let strs = base.advanced(by: Int(stroff)).assumingMemoryBound(to: CChar.self)
            var pairs: [(UInt, String)] = []; pairs.reserveCapacity(Int(nsyms))
            for k in 0..<Int(nsyms) {
                let s = syms[k]
                guard s.n_type & UInt8(N_STAB) == 0, s.n_type & UInt8(N_TYPE) == UInt8(N_SECT), s.n_value > 0 else { continue }
                pairs.append((UInt(s.n_value) &+ UInt(bitPattern: slide), String(cString: strs.advanced(by: Int(s.n_un.n_strx)))))
            }
            pairs.sort { $0.0 < $1.0 }
            addrs = pairs.map(\.0); names = pairs.map(\.1)
        }
        func clean(_ raw: String) -> String {
            var s = raw.hasPrefix("_") ? String(raw.dropFirst()) : raw
            if let d = demangle, s.hasPrefix("$s") || s.hasPrefix("_T") || s.hasPrefix("$S") {
                if let out = s.withCString({ d($0, strlen($0), nil, nil, 0) }) { s = String(cString: out); free(out) }
            }
            for p in ["SuperiorNotes.", "Swift.", "__C.", "SwiftUI.", "Foundation.", "CoreGraphics."] { s = s.replacingOccurrences(of: p, with: "") }
            return s.count > 150 ? String(s.prefix(150)) + "…" : s
        }
        func sym(_ a: UInt) -> Sym {
            if let s = cache[a] { return s }
            var r: Sym
            if a >= appLo && a < appHi {
                var lo = 0, hi = addrs.count - 1, best = -1
                while lo <= hi { let m = (lo + hi) / 2; if addrs[m] <= a { best = m; lo = m + 1 } else { hi = m - 1 } }
                if best >= 0 { r = Sym(name: clean(names[best]), module: "app", app: true) }
                else {
                    // no names in this build: the start of the function, as an unslid address (named later from the dSYM)
                    let u = a &- slide
                    var lo = 0, hi = starts.count - 1, f = -1
                    while lo <= hi { let m = (lo + hi) / 2; if starts[m] <= u { f = m; lo = m + 1 } else { hi = m - 1 } }
                    r = Sym(name: String(format: "app@0x%lx", f >= 0 ? starts[f] : u), module: "app", app: true)
                }
            } else {
                var info = Dl_info()
                if dladdr(UnsafeRawPointer(bitPattern: a), &info) != 0 {
                    let mod = info.dli_fname.map { (String(cString: $0) as NSString).lastPathComponent } ?? "?"
                    let nm = info.dli_sname.map { clean(String(cString: $0)) } ?? String(format: "0x%lx", a - UInt(bitPattern: info.dli_fbase))
                    r = Sym(name: nm, module: mod, app: false)
                } else { r = Sym(name: String(format: "0x%lx", a), module: "?", app: false) }
            }
            cache[a] = r
            return r
        }
    }

    // MARK: the report

    private func report(dur: Double, sections: [String: Double], calls: [String: Int], ink: String, endState: [String: String]) -> String {
        var o = ""
        func w(_ s: String = "") { o += s + "\n" }
        func ms(_ v: Double) -> String { String(format: "%.1f", v * 1000) }
        func pct(_ a: [Float], _ p: Double) -> Float { guard !a.isEmpty else { return 0 }; let s = a.sorted(); return s[min(s.count - 1, Int(Double(s.count - 1) * p))] }
        func stat(_ a: [Float], _ unit: String = "ms") -> String { a.isEmpty ? "–" : String(format: "n %ld · median %.2f · p95 %.2f · p99 %.2f · worst %.2f %@", a.count, pct(a, 0.5), pct(a, 0.95), pct(a, 0.99), a.max() ?? 0, unit) }

        w("SUPERIOR NOTES PERFORMANCE RECORDING")
        w(String(format: "Length %.1f s · screen max %ld fps · %ld processor cores", dur, UIScreen.main.maximumFramesPerSecond, ProcessInfo.processInfo.activeProcessorCount))
        w(); w("== App state at start =="); for (k, v) in startState.sorted(by: { $0.key < $1.key }) { w("\(k): \(v)") }

        // frames
        w(); w("== Frames (display link; a missed frame = the main thread didn't get the next frame out in time) ==")
        let total = frames.count, missed = frames.reduce(0) { $0 + Int($1.missed) }
        w(String(format: "frames %ld · missed %ld (%.1f%%) · hitch time %.0f ms per second", total, missed, total + missed > 0 ? Double(missed) * 100 / Double(total + missed) : 0,
                 frames.filter { $0.missed > 0 }.reduce(0.0) { $0 + Double($1.gap) - Double($1.gap) / Double(Int($1.missed) + 1) } * 1000 / max(dur, 0.001)))
        var byCtx: [String: [Frame]] = [:]
        for f in frames { byCtx[Self.ctxName(f.ctx), default: []].append(f) }
        for (k, fs) in byCtx.sorted(by: { $0.value.count > $1.value.count }) {
            let mi = fs.reduce(0) { $0 + Int($1.missed) }, secs = fs.reduce(0.0) { $0 + Double($1.gap) }
            let gaps = fs.map { $0.gap * 1000 }
            w(String(format: "  %-18@ %5.1f s · %4.0f fps · missed %ld (%.1f%%) · frame %@", k as NSString, secs, Double(fs.count + mi) > 0 ? Double(fs.count) / max(secs, 0.001) : 0, mi, Double(mi) * 100 / Double(max(1, fs.count + mi)), stat(gaps)))
        }

        // symbols
        let sy = Symbolizer()
        var counts: [Int32: Int] = [:]                 // per stack, main thread
        var mainSamples = 0
        for s in samples where s.thread == 0 { counts[s.stack, default: 0] += 1; mainSamples += 1 }
        func appTop(_ st: [UInt]) -> String { st.lazy.map { sy.sym($0) }.first { $0.app }?.name ?? "(no app code: " + sy.sym(st.first ?? 0).name + ")" }
        func leaf(_ st: [UInt]) -> String { let s = sy.sym(st.first ?? 0); return s.module == "app" ? s.name : "\(s.module)`\(s.name)" }
        func topIn(_ a: Double, _ b: Double, thread: Int32 = 0, n: Int = 4) -> String {
            var c: [String: Int] = [:], m = 0
            for s in samples where s.thread == thread && s.t >= a && s.t <= b { c[appTop(stacks[Int(s.stack)]), default: 0] += 1; m += 1 }
            guard m > 0 else { return "(no samples)" }
            var leaves: [String: Int] = [:]
            for s in samples where s.thread == thread && s.t >= a && s.t <= b { leaves[leaf(stacks[Int(s.stack)]), default: 0] += 1 }
            let top = c.sorted { $0.value > $1.value }.prefix(n).map { "\($0.key) ×\($0.value)" }.joined(separator: " | ")
            let lf = leaves.sorted { $0.value > $1.value }.prefix(2).map { "\($0.key) ×\($0.value)" }.joined(separator: " | ")
            return "\(m) samples: \(top)  ‖ innermost: \(lf)"
        }

        // worst frames
        w(); w("== Worst 30 hitches (what the main thread was doing during each) ==")
        for f in frames.filter({ $0.missed > 0 }).sorted(by: { $0.gap > $1.gap }).prefix(30) {
            w(String(format: "  at %6.2f s  %6.1f ms (%ld missed) [%@]  ", f.t, Double(f.gap) * 1000, Int(f.missed), Self.ctxName(f.ctx) as NSString) + topIn(f.t - Double(f.gap), f.t))
        }

        // turns
        w(); w("== Main thread run loop turns over 4 ms ==")
        let td = turns.map { $0.d * 1000 }, tc = turns.map { $0.commit * 1000 }
        w("turn length: " + stat(td)); w("of which layout + drawing + sending to screen (Core Animation commit): " + stat(tc))
        let busyTotal = turns.reduce(0.0) { $0 + Double($1.d) }
        w(String(format: "main thread busy in long turns: %.1f s of %.1f s (%.0f%%)", busyTotal, dur, busyTotal * 100 / max(dur, 0.001)))
        var tctx: [String: (Int, Double, Double)] = [:]
        for t in turns { var e = tctx[Self.ctxName(t.ctx)] ?? (0, 0, 0); e.0 += 1; e.1 += Double(t.d); e.2 += Double(t.commit); tctx[Self.ctxName(t.ctx)] = e }
        for (k, e) in tctx.sorted(by: { $0.value.1 > $1.value.1 }) { w(String(format: "  %-18@ %ld turns · %.0f ms total · %.0f ms of it committing", k as NSString, e.0, e.1 * 1000, e.2 * 1000)) }
        w("Longest 25 turns:")
        for t in turns.sorted(by: { $0.d > $1.d }).prefix(25) {
            w(String(format: "  at %6.2f s  %6.1f ms (commit %5.1f) [%@]  ", t.t, Double(t.d) * 1000, Double(t.commit) * 1000, Self.ctxName(t.ctx) as NSString) + topIn(t.t, t.t + Double(t.d)))
        }
        if !hangs.isEmpty { w("Hangs (main thread stuck over 250 ms):"); for h in hangs { w(String(format: "  at %6.2f s for %.0f ms  ", h.0, h.1 * 1000) + topIn(h.0, h.0 + h.1, n: 6)) } }

        // main thread profile
        w(); w("== Main thread profile (\(mainSamples) samples at ~200/s while busy; ×1 ≈ 5 ms) ==")
        func flat(_ cs: [Int32: Int], _ n: Int, title: String) {
            var selfC: [String: Int] = [:], incl: [String: Int] = [:], paths: [String: Int] = [:], all = 0
            for (sid, c) in cs {
                let st = stacks[Int(sid)]; all += c
                selfC[leaf(st), default: 0] += c
                var seen = Set<String>()
                for a in st { let s = sy.sym(a); let k = s.module == "app" ? s.name : "\(s.module)`\(s.name)"; if seen.insert(k).inserted { incl[k, default: 0] += c } }
                let ap = st.map { sy.sym($0) }.filter(\.app).prefix(7).map(\.name)
                paths[ap.isEmpty ? "(system only) " + leaf(st) : ap.joined(separator: "  ←  "), default: 0] += c
            }
            guard all > 0 else { w("\(title): no samples"); return }
            func p(_ c: Int) -> String { String(format: "%5.1f%% %5ld", Double(c) * 100 / Double(all), c) }
            w("-- \(title): inclusive (time in this function and what it calls) --")
            for (k, c) in incl.sorted(by: { $0.value > $1.value }).prefix(n) { w("  \(p(c))  \(k)") }
            w("-- \(title): self (innermost function) --")
            for (k, c) in selfC.sorted(by: { $0.value > $1.value }).prefix(n * 2 / 3) { w("  \(p(c))  \(k)") }
            w("-- \(title): app call paths (innermost app function first) --")
            for (k, c) in paths.sorted(by: { $0.value > $1.value }).prefix(n / 2) { w("  \(p(c))  \(k)") }
        }
        flat(counts, 90, title: "all")
        for name in ["writing", "scrolling", "zooming", "menu/sheet open", "notebook (other)", "library"] {
            var cs: [Int32: Int] = [:]
            for s in samples where s.thread == 0 && Self.ctxName(s.ctx) == name { cs[s.stack, default: 0] += 1 }
            if cs.values.reduce(0, +) >= 10 { w(); flat(cs, 40, title: "while \(name)") }
        }

        // call tree
        w(); w("== Main thread call tree (outermost first; nodes ≥ 0.5%) ==")
        final class Node { var c = 0; var kids: [String: Node] = [:] }
        let root = Node()
        for (sid, c) in counts {
            var n = root; n.c += c
            for a in stacks[Int(sid)].reversed() {
                let s = sy.sym(a), k = s.module == "app" ? s.name : "\(s.module)`\(s.name)"
                let x = n.kids[k] ?? Node(); n.kids[k] = x; x.c += c; n = x
            }
        }
        var lines = 0
        func walkTree(_ n: Node, _ depth: Int) {
            for (k, x) in n.kids.sorted(by: { $0.value.c > $1.value.c }) where Double(x.c) >= Double(max(1, root.c)) * 0.005 && lines < 1500 {
                lines += 1
                w(String(repeating: " ", count: min(depth, 60)) + String(format: "%.1f%% ", Double(x.c) * 100 / Double(max(1, root.c))) + k)
                walkTree(x, depth + 1)
            }
        }
        walkTree(root, 0)

        // other threads
        w(); w("== Threads (processor time over the recording) ==")
        for (id, e) in threadCPU.sorted(by: { $0.value.total > $1.value.total }).prefix(16) where e.total > 0.005 {
            w(String(format: "  %-34@ %6.0f ms (%4.1f%% of a core) · peak %3.0f%%", (threadNames[id] ?? "thread \(id)") as NSString, e.total * 1000, e.total * 100 / max(dur, 0.001), e.peak * 100))
        }
        var byThread: [Int32: [Int32: Int]] = [:]
        for s in samples where s.thread != 0 { byThread[s.thread, default: [:]][s.stack, default: 0] += 1 }
        for (id, cs) in byThread.sorted(by: { $0.value.values.reduce(0, +) > $1.value.values.reduce(0, +) }).prefix(8) where cs.values.reduce(0, +) >= 10 {
            w(); flat(cs, 24, title: "thread \(threadNames[id] ?? "\(id)") (samples at ~50/s while it runs)")
        }

        // app sections
        w(); w("== App timed sections (processor time during the recording) ==")
        let secs = sections.map { ($0.key, $0.value - (sections0[$0.key] ?? 0), (calls[$0.key] ?? 0) - (calls0[$0.key] ?? 0)) }.filter { $0.1 > 0.0002 }.sorted { $0.1 > $1.1 }
        for (k, v, c) in secs.prefix(40) { w(String(format: "  %-34@ %7.1f ms · %ld calls · %.2f ms each", k as NSString, v * 1000, c, c > 0 ? v * 1000 / Double(c) : 0)) }

        // pencil
        w(); w("== Pencil ==")
        w("touch arrives late: " + stat(late.map { $0 * 1000 }))
        w("pencil move handling: " + stat(moveMs)); w("live ink drawing: " + stat(paintMs)); w("stroke end: " + stat(endMs))
        w("ink stats since launch: " + ink)

        // UI updates
        w(); w("== SwiftUI updates (change notifications per second) ==")
        for (k, a) in updates.sorted(by: { $0.value.reduce(0, +) > $1.value.reduce(0, +) }) {
            w(String(format: "  %-10@ total %ld · busiest second %ld (at %ld s)", k as NSString, a.reduce(0, +), a.max() ?? 0, a.firstIndex(of: a.max() ?? 0) ?? 0))
        }

        // memory, heat
        w(); w("== Memory and heat ==")
        if let lo = mem.map(\.1).min(), let hi = mem.map(\.1).max() { w(String(format: "memory %.0f–%.0f MB (start %.0f, end %.0f)", lo, hi, mem.first?.1 ?? 0, mem.last?.1 ?? 0)) }
        for (t, s) in thermal { w(String(format: "  at %5.1f s: %@", t, s as NSString)) }

        // timeline
        w(); w("== What happened (changes, 4 checks a second) ==")
        for (t, s) in timeline.prefix(400) { w(String(format: "  %6.2f s  %@", t, s as NSString)) }
        w(); w("== Page view (every 5 s) ==")
        for (t, s) in diagnostics { w(String(format: "  %5.1f s  %@", t, s as NSString)) }
        w(); w("== App state at end =="); for (k, v) in endState.sorted(by: { $0.key < $1.key }) { w("\(k): \(v)") }
        w(); w(String(format: "symbols: %ld names, %ld function starts · app slide 0x%lx · UUID %@ · app@ addresses are unslid: name them with the build's dSYM", sy.addrs.count, sy.starts.count, sy.slide, sy.uuid as NSString))
        return o
    }

    // MARK: a recording that couldn't be sent goes again next time

    private static var pendingURL: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("perf-recording.txt") }
    private static func save(_ s: String) {
        try? FileManager.default.createDirectory(at: pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? s.data(using: .utf8)?.write(to: pendingURL, options: .atomic)
    }
    private static func clearPending() { try? FileManager.default.removeItem(at: pendingURL) }
    static func sendPending() {
        guard !on, let d = try? Data(contentsOf: pendingURL), let s = String(data: d, encoding: .utf8) else { return }
        Task {
            let st = await MainActor.run { Report.state() }
            if await Report.send(text: "Performance recording (sent later)", state: st, image: nil, profile: s) { clearPending() }
        }
    }
}
