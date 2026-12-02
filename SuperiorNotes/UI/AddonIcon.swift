import SwiftUI

/// An add-on's icon: an SF Symbol name, or "draw:<part>" for a drawn circuit symbol that looks like the real thing
/// (resistor zigzag, inductor coil, capacitor plates, battery, ground, diode, sources, switch, op-amp, transistor).
struct AddonIcon: View {
    let symbol: String
    @Environment(\.font) var font
    var body: some View {
        if symbol.hasPrefix("draw:") {
            PartGlyph(part: String(symbol.dropFirst(5)))
                .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                .frame(width: 24, height: 18)
        } else {
            Image(systemName: symbol)
        }
    }
    @MainActor static func uiImage(_ symbol: String) -> UIImage? {
        if symbol.hasPrefix("draw:") {
            let r = ImageRenderer(content: PartGlyph(part: String(symbol.dropFirst(5))).stroke(Color.black, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round)).frame(width: 24, height: 18))
            r.scale = 3
            return r.uiImage?.withRenderingMode(.alwaysTemplate)
        }
        return UIImage(systemName: symbol)
    }
}

/// The parts, drawn in a 24 × 18 box with leads on both sides, like a schematic.
struct PartGlyph: Shape {
    let part: String
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, my = r.midY, x0 = r.minX
        func X(_ f: CGFloat) -> CGFloat { x0 + w * f }
        var p = Path()
        func lead(_ a: CGFloat, _ b: CGFloat) { p.move(to: CGPoint(x: X(0), y: my)); p.addLine(to: CGPoint(x: X(a), y: my)); p.move(to: CGPoint(x: X(b), y: my)); p.addLine(to: CGPoint(x: X(1), y: my)) }
        switch part {
        case "circuit":
            let L = r.minX + 2, R = r.maxX - 2, T = r.minY + 2, B = r.maxY - 2
            // wire loop with a battery on the left and a resistor along the top
            p.move(to: CGPoint(x: L, y: T + (B - T) * 0.35)); p.addLine(to: CGPoint(x: L, y: T))
            p.addLine(to: CGPoint(x: L + w * 0.22, y: T))
            for k in 0..<4 { p.addLine(to: CGPoint(x: L + w * (0.26 + 0.1 * CGFloat(k)), y: T + (k % 2 == 0 ? -2.5 : 2.5))) }
            p.addLine(to: CGPoint(x: L + w * 0.66, y: T)); p.addLine(to: CGPoint(x: R, y: T)); p.addLine(to: CGPoint(x: R, y: B)); p.addLine(to: CGPoint(x: L, y: B))
            p.addLine(to: CGPoint(x: L, y: T + (B - T) * 0.62))
            p.move(to: CGPoint(x: L - 3, y: T + (B - T) * 0.35)); p.addLine(to: CGPoint(x: L + 3, y: T + (B - T) * 0.35))
            p.move(to: CGPoint(x: L - 1.6, y: T + (B - T) * 0.62)); p.addLine(to: CGPoint(x: L + 1.6, y: T + (B - T) * 0.62))
        case "resistor":
            p.move(to: CGPoint(x: X(0), y: my)); p.addLine(to: CGPoint(x: X(0.2), y: my))
            for k in 0..<6 { p.addLine(to: CGPoint(x: X(0.2 + 0.6 * (CGFloat(k) + 0.5) / 6), y: my + (k % 2 == 0 ? -1 : 1) * h * 0.32)) }
            p.addLine(to: CGPoint(x: X(0.8), y: my)); p.addLine(to: CGPoint(x: X(1), y: my))
        case "inductor":
            p.move(to: CGPoint(x: X(0), y: my)); p.addLine(to: CGPoint(x: X(0.14), y: my))
            let n = 4, rr = w * 0.72 / CGFloat(n) / 2
            for k in 0..<n { p.addArc(center: CGPoint(x: X(0.14) + rr * CGFloat(2 * k + 1), y: my), radius: rr, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false) }
            p.addLine(to: CGPoint(x: X(1), y: my))
        case "capacitor":
            lead(0.42, 0.58)
            p.move(to: CGPoint(x: X(0.42), y: my - h * 0.4)); p.addLine(to: CGPoint(x: X(0.42), y: my + h * 0.4))
            p.move(to: CGPoint(x: X(0.58), y: my - h * 0.4)); p.addLine(to: CGPoint(x: X(0.58), y: my + h * 0.4))
        case "battery":
            lead(0.42, 0.58)
            p.move(to: CGPoint(x: X(0.42), y: my - h * 0.45)); p.addLine(to: CGPoint(x: X(0.42), y: my + h * 0.45))
            p.move(to: CGPoint(x: X(0.58), y: my - h * 0.22)); p.addLine(to: CGPoint(x: X(0.58), y: my + h * 0.22))
        case "ground":
            p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: my - 1))
            for (k, f) in [0.42, 0.28, 0.14].enumerated() {
                let y = my - 1 + CGFloat(k) * h * 0.22
                p.move(to: CGPoint(x: r.midX - w * f, y: y)); p.addLine(to: CGPoint(x: r.midX + w * f, y: y))
            }
        case "vcc":
            p.move(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.midX, y: r.minY + 3))
            p.move(to: CGPoint(x: r.midX - w * 0.3, y: r.minY + 3)); p.addLine(to: CGPoint(x: r.midX + w * 0.3, y: r.minY + 3))
        case "diode", "led":
            lead(0.36, 0.64)
            p.move(to: CGPoint(x: X(0.36), y: my - h * 0.36)); p.addLine(to: CGPoint(x: X(0.36), y: my + h * 0.36)); p.addLine(to: CGPoint(x: X(0.64), y: my)); p.closeSubpath()
            p.move(to: CGPoint(x: X(0.64), y: my - h * 0.36)); p.addLine(to: CGPoint(x: X(0.64), y: my + h * 0.36))
            if part == "led" { p.move(to: CGPoint(x: X(0.6), y: my - h * 0.46)); p.addLine(to: CGPoint(x: X(0.74), y: r.minY)); p.move(to: CGPoint(x: X(0.72), y: my - h * 0.36)); p.addLine(to: CGPoint(x: X(0.86), y: r.minY + 2)) }
        case "source", "isource":
            lead(0.3, 0.7)
            p.addEllipse(in: CGRect(x: X(0.3), y: my - w * 0.2, width: w * 0.4, height: w * 0.4))
            if part == "source" {
                p.move(to: CGPoint(x: r.midX - 2.5, y: my - 3)); p.addLine(to: CGPoint(x: r.midX + 2.5, y: my - 3)); p.move(to: CGPoint(x: r.midX, y: my - 5.5)); p.addLine(to: CGPoint(x: r.midX, y: my - 0.5))
                p.move(to: CGPoint(x: r.midX - 2.5, y: my + 3.5)); p.addLine(to: CGPoint(x: r.midX + 2.5, y: my + 3.5))
            } else {
                p.move(to: CGPoint(x: r.midX - 4, y: my)); p.addLine(to: CGPoint(x: r.midX + 4, y: my)); p.move(to: CGPoint(x: r.midX + 1, y: my - 3)); p.addLine(to: CGPoint(x: r.midX + 4, y: my)); p.addLine(to: CGPoint(x: r.midX + 1, y: my + 3))
            }
        case "switch":
            lead(0.3, 0.7)
            p.move(to: CGPoint(x: X(0.3), y: my)); p.addLine(to: CGPoint(x: X(0.66), y: my - h * 0.4))
        case "opamp":
            p.move(to: CGPoint(x: X(0.25), y: r.minY + 1)); p.addLine(to: CGPoint(x: X(0.25), y: r.maxY - 1)); p.addLine(to: CGPoint(x: X(0.8), y: my)); p.closeSubpath()
            p.move(to: CGPoint(x: X(0), y: my - h * 0.25)); p.addLine(to: CGPoint(x: X(0.25), y: my - h * 0.25))
            p.move(to: CGPoint(x: X(0), y: my + h * 0.25)); p.addLine(to: CGPoint(x: X(0.25), y: my + h * 0.25))
            p.move(to: CGPoint(x: X(0.8), y: my)); p.addLine(to: CGPoint(x: X(1), y: my))
        case "npn":
            p.addEllipse(in: CGRect(x: r.midX - h * 0.48, y: my - h * 0.48, width: h * 0.96, height: h * 0.96))
            p.move(to: CGPoint(x: X(0.1), y: my)); p.addLine(to: CGPoint(x: r.midX - 2, y: my))
            p.move(to: CGPoint(x: r.midX - 2, y: my - h * 0.3)); p.addLine(to: CGPoint(x: r.midX - 2, y: my + h * 0.3))
            p.move(to: CGPoint(x: r.midX - 2, y: my - 2)); p.addLine(to: CGPoint(x: r.midX + 5, y: r.minY))
            p.move(to: CGPoint(x: r.midX - 2, y: my + 2)); p.addLine(to: CGPoint(x: r.midX + 5, y: r.maxY))
        default:
            p.addRoundedRect(in: r.insetBy(dx: 4, dy: 3), cornerSize: CGSize(width: 3, height: 3))
        }
        return p
    }
}
