import UIKit

/// A straightedge on the page. One finger slides it, two fingers turn it (it settles on every 15°), a tap turns it to the
/// next 45°. Pen lines started along an edge follow it exactly. The marks are real centimetres of the paper (a Letter page
/// is 21.59 cm wide), at any zoom, and the angle in the middle is measured from the horizontal like a protractor's.
final class RulerView: UIView {
    static let thick: CGFloat = 76, long: CGFloat = 1700
    /// Turned anticlockwise from horizontal, in degrees.
    private(set) var deg = 0.0
    var cm: CGFloat = 40 { didSet { if abs(cm - oldValue) > 0.05 { setNeedsDisplay() } } }      // screen points in a centimetre of paper
    private let label = UILabel()
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.long, height: Self.thick))
        isUserInteractionEnabled = false          // fingers are handled by the canvas, so the Pencil passes through
        isOpaque = false; contentMode = .redraw
        label.font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold); label.textAlignment = .center
        label.frame = CGRect(x: Self.long / 2 - 45, y: Self.thick / 2 - 15, width: 90, height: 30)
        addSubview(label)
        turn(to: 0); restyle()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: RulerView, _) in v.restyle() }
    }
    required init?(coder: NSCoder) { fatalError() }
    func restyle() { label.textColor = Settings.shared.dark ? .white : .black; setNeedsDisplay() }
    /// Settles on multiples of 15° when it's close. True when it just settled on one.
    @discardableResult func turn(to d: Double, settle: Bool = true) -> Bool {
        var v = d.truncatingRemainder(dividingBy: 360); if v > 180 { v -= 360 }; if v <= -180 { v += 360 }
        let n = (v / 15).rounded() * 15, on = settle && abs(v - n) < 1.6
        let was = deg
        deg = on ? (n == -180 ? 180 : n) : v
        transform = CGAffineTransform(rotationAngle: -deg * .pi / 180)
        // (a line has no direction: 0 to 180)
        var s = deg.truncatingRemainder(dividingBy: 180); if s < 0 { s += 180 }; if s > 179.95 { s = 0 }
        label.text = s == s.rounded() ? "\(Int(s))°" : String(format: "%.1f°", s)
        label.transform = abs(deg) > 90 ? CGAffineTransform(rotationAngle: .pi) : .identity       // never upside down
        return on && was != deg
    }
    override func draw(_ r: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let dark = Settings.shared.dark
        c.setFillColor(UIColor(white: dark ? 0.22 : 0.97, alpha: 0.86).cgColor); c.fill(bounds)
        let ink = UIColor(white: dark ? 1 : 0, alpha: 0.75).cgColor
        c.setStrokeColor(ink); c.setLineWidth(1)
        c.stroke(bounds.insetBy(dx: -2, dy: 0.5))
        // millimetres when there's room for them, then halves, then centimetres; numbered from the left end of the page's worth in the middle
        let step: CGFloat = cm / 10 >= 3.5 ? cm / 10 : cm >= 7 ? cm / 2 : cm, per = max(1, Int((cm / step).rounded()))
        let mid = bounds.midX, n = Int(bounds.width / 2 / step)
        let font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium), col = UIColor(cgColor: ink)
        for k in -n...n {
            let x = (mid + CGFloat(k) * step).rounded() + 0.5, whole = k % per == 0, half = per == 10 && k % 5 == 0
            let h: CGFloat = whole ? 16 : half ? 11 : 7
            c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x, y: h))
            c.move(to: CGPoint(x: x, y: bounds.height)); c.addLine(to: CGPoint(x: x, y: bounds.height - h))
            if whole, cm >= 18 || (k / per) % 5 == 0 {
                let t = "\(abs(k / per))" as NSString, a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: col], w = t.size(withAttributes: a).width
                if abs(x - mid) > 50 { t.draw(at: CGPoint(x: x - w / 2, y: 17), withAttributes: a) }
            }
        }
        c.strokePath()
    }
}

/// Which edge a line follows: points go straight across onto it. Pure, for tests.
struct RulerEdge {
    var o: CGPoint          // a point on the ruler's middle line
    var u: CGVector         // along it
    var side: CGFloat       // which edge: 1 or -1 (times half the thickness)
    var half: CGFloat
    /// Nil when the pen starts too far from the ruler. `reach`: how near an edge counts.
    init?(center: CGPoint, deg: Double, half: CGFloat, start: CGPoint, reach: CGFloat) {
        let a = -deg * .pi / 180
        u = CGVector(dx: cos(a), dy: sin(a)); o = center; self.half = half
        let d = (start.x - o.x) * -u.dy + (start.y - o.y) * u.dx
        guard abs(d) <= half + reach else { return nil }
        side = d >= 0 ? 1 : -1
    }
    /// `gap`: how far off the edge the line's middle runs (half its width), so ink touches the ruler instead of going under it.
    func on(_ p: CGPoint, gap: CGFloat) -> CGPoint {
        let t = (p.x - o.x) * u.dx + (p.y - o.y) * u.dy, h = side * (half + gap)
        return CGPoint(x: o.x + u.dx * t - u.dy * h, y: o.y + u.dy * t + u.dx * h)
    }
}
