import XCTest
import UIKit
@testable import SuperiorNotes

/// Finds out exactly how UIKit's low-latency Pencil link behaves (build 260 trapped in setRequiresContinuousUpdates,
/// and a test of it hung). Runs only from the probe workflow (LINK_PROBE set), so it never holds up the normal tests.
final class LinkProbe: XCTestCase {
    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["LINK_PROBE"] != nil else { throw XCTSkip("probe only") }
    }
    private func sceneWindow() -> UIWindow {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let w = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        w.frame = CGRect(x: 0, y: 0, width: 400, height: 300); w.isHidden = false
        print("PROBE scene:", scene != nil)
        return w
    }
    private func spin(_ s: Double) { let t = Date(); RunLoop.main.run(until: Date().addingTimeInterval(s)); print("PROBE spun", Date().timeIntervalSince(t)) }

    func test1_appLinkInSceneWindow() {
        let w = sceneWindow(); let v = UIView(frame: w.bounds); w.addSubview(v)
        print("PROBE 1 make"); let l = CanvasView.makeLowLink(v); print("PROBE 1 made", l.isEnabled)
        spin(0.3); l.isEnabled = false; print("PROBE 1 done")
    }
    func test2_appLinkNoSpin() {
        let w = sceneWindow(); let v = UIView(frame: w.bounds); w.addSubview(v)
        let l = CanvasView.makeLowLink(v); l.isEnabled = false; print("PROBE 2 done")
    }
    func test3_eachPreferenceAlone() {
        let w = sceneWindow(); let v = UIView(frame: w.bounds); w.addSubview(v)
        for k in 0..<3 {
            let l = UIUpdateLink(view: v)
            l.addAction(to: .beforeCATransactionCommit) { _, _ in }
            if k == 0 { l.wantsLowLatencyEventDispatch = true }
            if k == 1 { l.wantsImmediatePresentation = true }
            l.isEnabled = true
            if k == 2 { print("PROBE 3 continuous after enable"); l.requiresContinuousUpdates = true }
            spin(0.2); l.isEnabled = false; print("PROBE 3 ok", k)
        }
    }
    func test4_continuousBeforeEnable() {     // what build 260 did (expected to trap: last on purpose)
        let w = sceneWindow(); let v = UIView(frame: w.bounds); w.addSubview(v)
        let l = UIUpdateLink(view: v)
        l.wantsLowLatencyEventDispatch = true; l.wantsImmediatePresentation = true
        print("PROBE 4 continuous before enable"); l.requiresContinuousUpdates = true
        print("PROBE 4 survived"); l.isEnabled = false
    }
}
