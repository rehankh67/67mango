import SwiftUI

/// A slider that can't be handed a broken range (NaN, inf, lo ≥ hi) and keeps its own value while dragging,
/// so the thumb moves smoothly no matter how heavy the thing it drives is.
struct SafeSlider: View {
    let value: Double
    let lo: Double
    let hi: Double
    var step: Double? = nil
    var live: ((Double) -> Void)? = nil      // called while dragging (keep it cheap)
    let done: (Double) -> Void               // called once on release
    @State private var drag: Double?

    static func clean(_ lo: Double, _ hi: Double, _ v: Double) -> (Double, Double, Double) {
        var a = lo.isFinite ? lo : 0, b = hi.isFinite ? hi : 1
        if a > b { swap(&a, &b) }
        if b - a < 1e-9 { b = a + 1 }
        let x = v.isFinite ? min(max(v, a), b) : a
        return (a, b, x)
    }

    var body: some View {
        let (a, b, v) = Self.clean(lo, hi, value)
        let bind = Binding<Double>(get: { drag ?? v }, set: { n in
            guard n.isFinite else { return }
            drag = n; live?(n)
        })
        Group {
            if let s = step, s > 0, s < b - a {
                Slider(value: bind, in: a...b, step: s, onEditingChanged: edited)
            } else {
                Slider(value: bind, in: a...b, onEditingChanged: edited)
            }
        }
        .transaction { $0.animation = nil }
    }
    func edited(_ began: Bool) {
        if !began { if let d = drag { done(d) }; drag = nil }
    }
}
