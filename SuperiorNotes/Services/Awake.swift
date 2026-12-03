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
}
