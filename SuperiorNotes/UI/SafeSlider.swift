import SwiftUI

/// The app's slider. Hand-built (no SwiftUI Slider): a track, a fill and a thumb driven by one drag.
/// It can't be given a broken range, keeps its own value while dragging, and calls `done` once on release.
/// `curve` > 1 gives the low end more travel (fine brush sizes).
struct SafeSlider: View {
    let value: Double
    let lo: Double
    let hi: Double
    var step: Double? = nil
    var curve: Double = 1
    var live: ((Double) -> Void)? = nil      // while dragging
    let done: (Double) -> Void               // once, on release
    @State private var drag: Double?
    @Environment(\.pal) var pal

    static func clean(_ lo: Double, _ hi: Double, _ v: Double) -> (Double, Double, Double) {
        var a = lo.isFinite ? lo : 0, b = hi.isFinite ? hi : 1
        if a > b { swap(&a, &b) }
        if b - a < 1e-9 { b = a + 1 }
        let x = v.isFinite ? min(max(v, a), b) : a
        return (a, b, x)
    }

    func frac(_ v: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(max((v - a) / (b - a), 0), 1)
        return curve == 1 ? t : pow(t, 1 / curve)
    }
    func value(at t0: Double, _ a: Double, _ b: Double) -> Double {
        let t = min(max(t0, 0), 1)
        var v = a + (b - a) * (curve == 1 ? t : pow(t, curve))
        if let s = step, s > 0 { v = a + ((v - a) / s).rounded() * s }
        return min(max(v, a), b)
    }

    var body: some View {
        let (a, b, v0) = Self.clean(lo, hi, value)
        let v = drag ?? v0
        let thumb: CGFloat = 26
        GeometryReader { geo in
            let w = max(geo.size.width, thumb + 1), run = w - thumb
            let x = CGFloat(frac(v, a, b)) * run
            ZStack(alignment: .leading) {
                Capsule().fill(pal.line).frame(height: 5).padding(.horizontal, thumb / 2)
                Capsule().fill(.tint).frame(width: x + 2.5, height: 5).padding(.leading, thumb / 2)
                Circle().fill(.white)
                    .overlay(Circle().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1.5)
                    .frame(width: thumb, height: thumb)
                    .offset(x: x)
            }
            .frame(width: w, height: 36)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let n = value(at: Double((g.location.x - thumb / 2) / max(run, 1)), a, b)
                if n != drag { drag = n; live?(n) }
            }.onEnded { g in
                let n = value(at: Double((g.location.x - thumb / 2) / max(run, 1)), a, b)
                drag = nil; done(n)
            })
        }
        .frame(height: 36)
        .transaction { $0.animation = nil }
        .accessibilityElement()
        .accessibilityIdentifier("slider")
        .accessibilityAddTraits(.allowsDirectInteraction)
        .accessibilityValue(String(format: "%g", v))
        .accessibilityAdjustableAction { dir in
            let s = step ?? (b - a) / 20
            done(min(max(v + (dir == .increment ? s : -s), a), b))
        }
    }
}
