import UIKit

/// Whether the screen may dim and lock.
/// "pencil" (default): stays on while the Pencil is being used — writing or hovering in the last
/// few minutes, which is when it's off the iPad — then the iPad's own auto-lock takes over again.
/// "always": on while a notebook is open. "off": the iPad decides.
/// iOS can't tell an app whether the Pencil is attached, so recent Pencil use stands in for "detached".
@MainActor
final class Awake {
    static let shared = Awake()
    private var lastPencil = Date.distantPast
    private var lastCheck = Date.distantPast
    private var timer: Timer?
    private var docs = 0
    static let window: TimeInterval = 4 * 60

    func opened() { docs += 1; update() }
    func closed() { docs = max(0, docs - 1); update() }

    /// Called on Pencil touches and hovers; cheap, at most one real update every few seconds.
    func pencil() {
        lastPencil = Date()
        if Date().timeIntervalSince(lastCheck) > 5 { update() }
    }

    func update() {
        lastCheck = Date()
        timer?.invalidate(); timer = nil
        let on: Bool
        switch Settings.shared.t.awakeMode {
        case "always": on = docs > 0
        case "off": on = false
        default:
            let left = Awake.window - Date().timeIntervalSince(lastPencil)
            on = docs > 0 && left > 0
            // one timer to hand the screen back once the Pencil has been idle long enough
            if on { timer = Timer.scheduledTimer(withTimeInterval: left + 1, repeats: false) { _ in Task { @MainActor in Awake.shared.update() } } }
        }
        if UIApplication.shared.isIdleTimerDisabled != on { UIApplication.shared.isIdleTimerDisabled = on }
    }
}

/// Low Power Mode: background AI (titles, summaries, the AI double-checking handwriting) waits,
/// and handwriting is read when you close a notebook rather than every time you pause.
enum Power {
    static var low: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    static var hot: Bool { ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue }
    // copies of two settings that background threads read (Settings itself lives on the main thread)
    nonisolated(unsafe) static var liteSetting = "auto"
    nonisolated(unsafe) static var aiOff = false
    nonisolated(unsafe) static var undoSteps = 150
    static func sync(_ t: ToolState) { ToolState.sized(t.barSize); liteSetting = t.lite; aiOff = t.aiOff; undoSteps = max(10, t.undoSteps); simpleUI = t.simpleUI; liteBelow = t.liteBelow; drained(level: lastLevel.0, charging: lastLevel.1); Diag.off = !t.diagnostics
        Shapes.magnet = max(0.05, min(0.45, t.snapStrength)); PageTiles.setWorkers(t.tileWorkers); versionMins = max(1, t.versionMins) }
    nonisolated(unsafe) static var versionMins = 15
    /// Settings → Simple look: solid bars and panels, no glass (read by the few UIKit pieces; SwiftUI gets it from the environment)
    nonisolated(unsafe) static var simpleUI = false
    /// Lighter mode: less drawing, smaller pictures in memory, nothing reading in the background while
    /// you write, quicker animations. On when chosen, or (Automatic) in Low Power Mode, when the iPad is hot, or when the battery runs low.
    static var lite: Bool { liteSetting == "on" || (liteSetting == "auto" && auto) }
    /// What turns Automatic on, right now.
    static var auto: Bool { low || hot || under }
    /// Automatic also turns on under this much battery (0 = never); `under` is kept by BatteryWatch.
    nonisolated(unsafe) static var liteBelow = 0
    nonisolated(unsafe) private static var under = false
    nonisolated(unsafe) private static var lastLevel: (Float, Bool) = (1, true)
    static func drained(level: Float, charging: Bool) { lastLevel = (level, charging); under = !charging && level > 0 && Int((level * 100).rounded()) <= liteBelow }
    /// iPads older than the A14/M1 (iPad Pro 2018/2020 with A12X/A12Z, iPad 8th/9th gen, mini 5, Air 3…), shown in
    /// problem reports. Ink is never drawn at less detail for them: writing is full quality everywhere.
    static let slowChip: Bool = {
        var u = utsname(); uname(&u)
        let m = withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return isSlow(m)
    }()
    nonisolated static func isSlow(_ model: String) -> Bool {
        guard model.hasPrefix("iPad"), let major = Int(model.dropFirst(4).prefix { $0.isNumber }) else { return false }
        return major <= 12
    }
    /// Background work that isn't needed right now (reading handwriting while you write, smart features).
    static var quiet: Bool { low || lite }
    /// Undo depth: Lighter mode keeps fewer steps (each one holds a copy of the pages it changed).
    static var undoLimit: Int { lite ? min(undoSteps, 40) : undoSteps }
}

/// Gives memory that's been freed back to iOS. Big one-off jobs (reading or saving a notebook, making its PDF
/// copy) free what they used, but the allocator keeps those pages for reuse, and they count against the app as
/// if still in use: measured, that was ~50 MB left behind after opening and saving a 24-page notebook.
/// Cheap (a few ms), so it runs after each such job.
/// Hands freed memory back to iOS. It walks every allocator zone holding its locks, so the main thread can stall on
/// its next allocation while this runs: at most once every 30 s (after saves and drawing bursts), right away only
/// when iOS is short of memory.
private let reliefLock = NSLock()
nonisolated(unsafe) private var lastRelief = 0.0
func relieveMemory(force: Bool = false) {
    let now = CFAbsoluteTimeGetCurrent()
    reliefLock.lock()
    if !force && now - lastRelief < 30 { reliefLock.unlock(); return }
    lastRelief = now
    reliefLock.unlock()
    _ = malloc_zone_pressure_relief(nil, 0)
}

/// Frees caches when iOS says memory is low, so the app gives memory back instead of being closed.
@MainActor
enum Memory {
    static var purgers: [() -> Void] = []
    static func onLow(_ f: @escaping () -> Void) { purgers.append(f) }
    static func purge() { for f in purgers { f() }; DispatchQueue.global(qos: .utility).async { relieveMemory(force: true) } }
    private static var started = false
    static func start() {
        guard !started else { return }; started = true
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { purge() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { purge() }
        }
    }
}
