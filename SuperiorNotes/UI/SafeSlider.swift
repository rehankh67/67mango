import SwiftUI
import UIKit

/// The app's slider: Apple's own UISlider (it gets the Liquid Glass knob from the system), wrapped so values only
/// flow one way — `live` while dragging, `done` once on release. It can't be given a broken range.
/// `curve` > 1 gives the low end more travel (fine brush sizes).
struct SafeSlider: UIViewRepresentable {
    let value: Double
    let lo: Double
    let hi: Double
    var step: Double? = nil
    var curve: Double = 1
    var live: ((Double) -> Void)? = nil
    let done: (Double) -> Void

    static func clean(_ lo: Double, _ hi: Double, _ v: Double) -> (Double, Double, Double) {
        var a = lo.isFinite ? lo : 0, b = hi.isFinite ? hi : 1
        if a > b { swap(&a, &b) }
        if b - a < 1e-9 { b = a + 1 }
        let x = v.isFinite ? min(max(v, a), b) : a
        return (a, b, x)
    }

    final class Coordinator: NSObject {
        var parent: SafeSlider
        var last: Double?
        init(_ p: SafeSlider) { parent = p }
        func toValue(_ t: Float) -> Double {
            let (a, b, _) = SafeSlider.clean(parent.lo, parent.hi, parent.lo)
            let u = min(max(Double(t), 0), 1)
            var v = a + (b - a) * (parent.curve == 1 ? u : pow(u, parent.curve))
            if let s = parent.step, s > 0 { v = a + ((v - a) / s).rounded() * s }
            return min(max(v, a), b)
        }
        func toPos(_ v: Double) -> Float {
            let (a, b, x) = SafeSlider.clean(parent.lo, parent.hi, v)
            let t = (x - a) / (b - a)
            return Float(parent.curve == 1 ? t : pow(t, 1 / parent.curve))
        }
        @objc func changed(_ s: UISlider) {
            let v = toValue(s.value)
            guard v.isFinite, v != last else { return }
            last = v
            parent.live?(v)
        }
        @objc func ended(_ s: UISlider) {
            let v = toValue(s.value)
            last = nil
            if v.isFinite { parent.done(v) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UISlider {
        let s = UISlider()
        s.minimumValue = 0; s.maximumValue = 1
        s.isContinuous = true
        s.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        s.addTarget(context.coordinator, action: #selector(Coordinator.ended(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        s.accessibilityIdentifier = "slider"
        s.setContentHuggingPriority(.defaultLow, for: .horizontal)
        s.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        s.value = context.coordinator.toPos(value)
        return s
    }

    func updateUIView(_ s: UISlider, context: Context) {
        context.coordinator.parent = self
        // never fight the finger: only move the knob when it isn't being dragged
        if !s.isTracking { s.value = context.coordinator.toPos(value) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISlider, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: 34)
    }
}
