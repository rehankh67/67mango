import UIKit

enum PaperKind: String, CaseIterable, Codable, Identifiable {
    case engineering, grid, dotted, lined, legal, blank
    var id: String { rawValue }
    var title: String {
        switch self {
        case .engineering: return "Engineering"
        case .grid: return "Grid"
        case .dotted: return "Dotted"
        case .lined: return "Lined"
        case .legal: return "Legal pad"
        case .blank: return "Blank"
        }
    }
}

enum PaperRenderer {
    static func background(_ k: PaperKind) -> UIColor {
        switch k {
        case .engineering: return UIColor(red: 0.976, green: 0.980, blue: 0.937, alpha: 1)
        case .legal: return UIColor(red: 0.996, green: 0.976, blue: 0.776, alpha: 1)
        case .blank: return UIColor(red: 0.992, green: 0.992, blue: 0.984, alpha: 1)
        default: return UIColor(red: 0.996, green: 0.996, blue: 0.992, alpha: 1)
        }
    }

    /// Draws one page of paper filling `r` (document units).
    static func draw(_ kind: PaperKind, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.setFillColor(background(kind).cgColor)
        ctx.fill(r)
        let W = r.width, H = r.height
        func hLine(_ y: CGFloat, _ x0: CGFloat, _ x1: CGFloat) { ctx.move(to: CGPoint(x: r.minX + x0, y: r.minY + y)); ctx.addLine(to: CGPoint(x: r.minX + x1, y: r.minY + y)) }
        func vLine(_ x: CGFloat, _ y0: CGFloat, _ y1: CGFloat) { ctx.move(to: CGPoint(x: r.minX + x, y: r.minY + y0)); ctx.addLine(to: CGPoint(x: r.minX + x, y: r.minY + y1)) }
        switch kind {
        case .engineering:
            let green = UIColor(red: 0.42, green: 0.70, blue: 0.43, alpha: 1)
            let top: CGFloat = 108, left: CGFloat = 104, right: CGFloat = W - 52
            let step = (right - left) / 40
            // minor grid
            ctx.setStrokeColor(green.withAlphaComponent(0.20).cgColor); ctx.setLineWidth(0.6)
            var x = left; var i = 0
            while x <= right + 0.5 { if i % 5 != 0 { vLine(x, top, H - 40) }; x += step; i += 1 }
            var y = top; i = 0
            while y <= H - 40 + 0.5 { if i % 5 != 0 { hLine(y, left, right) }; y += step; i += 1 }
            ctx.strokePath()
            // major grid
            ctx.setStrokeColor(green.withAlphaComponent(0.42).cgColor); ctx.setLineWidth(0.9)
            x = left; i = 0
            while x <= right + 0.5 { if i % 5 == 0 { vLine(x, top, H - 40) }; x += step; i += 1 }
            y = top; i = 0
            while y <= H - 40 + 0.5 { if i % 5 == 0 { hLine(y, left, right) }; y += step; i += 1 }
            ctx.strokePath()
            // header and margins
            ctx.setStrokeColor(green.withAlphaComponent(0.85).cgColor); ctx.setLineWidth(1.6)
            hLine(top, 0, W); vLine(left, 0, H); vLine(right, 0, H)
            vLine(W * 0.42, 0, top); vLine(W * 0.72, 0, top)
            ctx.strokePath()
        case .grid:
            ctx.setStrokeColor(UIColor(red: 0.45, green: 0.62, blue: 0.86, alpha: 0.28).cgColor); ctx.setLineWidth(0.7)
            var x: CGFloat = 0; while x <= W { vLine(x, 0, H); x += 24 }
            var y: CGFloat = 0; while y <= H { hLine(y, 0, W); y += 24 }
            ctx.strokePath()
        case .dotted:
            ctx.setFillColor(UIColor(white: 0.55, alpha: 0.55).cgColor)
            var y: CGFloat = 24
            while y < H { var x: CGFloat = 24; while x < W { ctx.fillEllipse(in: CGRect(x: r.minX + x - 1.2, y: r.minY + y - 1.2, width: 2.4, height: 2.4)); x += 24 }; y += 24 }
        case .lined, .legal:
            let blue = kind == .legal ? UIColor(red: 0.45, green: 0.62, blue: 0.80, alpha: 0.55) : UIColor(red: 0.45, green: 0.62, blue: 0.86, alpha: 0.45)
            ctx.setStrokeColor(blue.cgColor); ctx.setLineWidth(0.8)
            var y: CGFloat = 112; while y < H - 20 { hLine(y, 0, W); y += 32 }
            ctx.strokePath()
            ctx.setStrokeColor(UIColor(red: 0.90, green: 0.36, blue: 0.36, alpha: 0.6).cgColor); ctx.setLineWidth(1)
            vLine(96, 0, H); if kind == .legal { vLine(100, 0, H) }
            ctx.strokePath()
        case .blank:
            break
        }
        ctx.restoreGState()
    }
}
