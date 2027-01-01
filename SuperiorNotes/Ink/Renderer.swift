import UIKit
import ImageIO

/// Paper and ink drawing, ported from the prototype's canvas code (paper, drawStroke, drawPencil, drawInk).
/// All drawing happens in page units (800 wide); `k` is device pixels per page unit, used for hairlines.
enum Paper {
    /// Engineering paper, measured off a standard sheet (8.5 × 11 in; the page is 800 units wide, 94.12 a inch):
    /// 5 squares an inch (0.2 in), heavier every inch; header band 0.498 in with dividers at 3.00 and 5.25 in;
    /// margin lines at 0.872 in from the left and 0.628 in from the right (35 squares between them = 7.0 in);
    /// the grid starts at the margin and header lines and runs to the bottom edge.
    static let ENG = (g: 800.0 / 8.5 / 5.0, L: 82.04, R: 740.86, top: 46.90, div: [282.2, 494.0])

    static func grid(_ p: String) -> (gx: Double, gy: Double, ox: Double, oy: Double)? {
        if p == "eng" { return (ENG.g, ENG.g, ENG.L, ENG.top) }
        if p == "grid" || p == "dots" || p == "graph" { return (32, 32, 0, 0) }
        if p == "small" { return (16, 16, 0, 0) }
        if p == "iso" { return (32 * 0.866, 16, 0, 0) }
        if p == "college" || p == "legal" { return (24, 24, 0, 112) }
        return nil
    }

    /// A notebook's cover: "cover:style:#colour".
    private static func cover(_ type: String, ctx: CGContext, W: CGFloat, H: CGFloat) {
        let bits = type.split(separator: ":").map(String.init), style = bits.count > 1 ? bits[1] : "plain"
        ctx.setFillColor(UIColor(hex: bits.count > 2 ? bits[2] : "#3d8eef").cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        func shade(_ dark: Bool, _ a: CGFloat) { ctx.setFillColor(UIColor(white: dark ? 0 : 1, alpha: a).cgColor) }
        switch style {
        case "band": shade(true, 0.22); ctx.fill(CGRect(x: 0, y: H * 0.33 - 90, width: W, height: 180))
        case "spine": shade(true, 0.2); ctx.fill(CGRect(x: 0, y: 0, width: 72, height: H)); shade(false, 0.25); ctx.fill(CGRect(x: 72, y: 0, width: 3, height: H))
        case "lines": shade(false, 0.14); var y = H * 0.55; while y < H { ctx.fill(CGRect(x: 0, y: y, width: W, height: 10)); y += 34 }
        case "dots": shade(false, 0.16); var y = H * 0.55; while y < H { var x: CGFloat = 25; while x < W { ctx.fillEllipse(in: CGRect(x: x - 7, y: y, width: 14, height: 14)); x += 50 }; y += 50 }
        default: break
        }
    }

    /// `unit`: a whiteboard's scale (its squares and dots stay the same size on screen at its zoom).
    static func draw(_ type: String, ctx: CGContext, H: CGFloat, k: CGFloat, unit: CGFloat = 1) {
        let W = Ink.PW
        ctx.saveGState()
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        // your own background picture: fills the page (cropped to fit, never stretched)
        if type.hasPrefix("bg:"), let img = Backgrounds.image(String(type.dropFirst(3))) {
            let s = max(W / img.size.width, H / img.size.height), w = img.size.width * s, h = img.size.height * s
            ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H))
            img.draw(in: CGRect(x: (W - w) / 2, y: (H - h) / 2, width: w, height: h))
            ctx.restoreGState(); return
        }
        if type.hasPrefix("cover:") { cover(type, ctx: ctx, W: W, H: H); ctx.restoreGState(); return }
        let G: CGFloat = 32 / max(1, unit)
        let U = max(1, unit)
        /// A line width: `a` page units on a normal page (scaled down on a whiteboard), never thinner than `b` pixels.
        func lw(_ a: CGFloat, _ b: CGFloat) -> CGFloat { max(a / U, b / k) }
        func stroke(_ color: UIColor, _ lw: CGFloat, _ build: () -> Void) {
            ctx.beginPath(); build(); ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(lw); ctx.strokePath()
        }
        switch type {
        case "eng":
            let g = CGFloat(ENG.g), L = CGFloat(ENG.L), R = CGFloat(ENG.R), top = CGFloat(ENG.top)
            // the measured layout in the app's own colours: a cream sheet, soft green squares and inch lines,
            // lighter green margin and header lines
            ctx.setFillColor(UIColor(hex: "#fdfcf2").cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let minor = lw(0.6, 0.45)
            stroke(UIColor(red: 150/255, green: 185/255, blue: 125/255, alpha: 0.11), minor) {
                var x = L; while x <= R + 0.1 { ctx.move(to: CGPoint(x: x, y: top)); ctx.addLine(to: CGPoint(x: x, y: H)); x += g }
                var y = top; while y <= H { ctx.move(to: CGPoint(x: L, y: y)); ctx.addLine(to: CGPoint(x: R, y: y)); y += g }
            }
            stroke(UIColor(red: 130/255, green: 175/255, blue: 110/255, alpha: 0.3), minor) {
                var x = L; while x <= R + 0.1 { ctx.move(to: CGPoint(x: x, y: top)); ctx.addLine(to: CGPoint(x: x, y: H)); x += g * 5 }
                var y = top; while y <= H { ctx.move(to: CGPoint(x: L, y: y)); ctx.addLine(to: CGPoint(x: R, y: y)); y += g * 5 }
            }
            stroke(UIColor(hex: "#8cc68a"), lw(1.4, 0.8)) {
                ctx.move(to: CGPoint(x: 0, y: top)); ctx.addLine(to: CGPoint(x: W, y: top))
                ctx.move(to: CGPoint(x: L, y: 0)); ctx.addLine(to: CGPoint(x: L, y: H))
                ctx.move(to: CGPoint(x: R, y: 0)); ctx.addLine(to: CGPoint(x: R, y: H))
                for x in ENG.div { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: top)) }
            }
        case "lined":
            let lwv = lw(0.9, 0.7)
            stroke(UIColor(hex: "#cfdaf0"), lwv) { var y: CGFloat = 112; while y < H - 20 { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += G } }
            stroke(UIColor(hex: "#f1b9b4"), lwv) { ctx.move(to: CGPoint(x: 84, y: 0)); ctx.addLine(to: CGPoint(x: 84, y: H)) }
        case "grid":
            stroke(UIColor(hex: "#e0e4eb"), lw(0.9, 0.7)) {
                var x = G; while x < W { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: H)); x += G }
                var y = G; while y < H { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += G }
            }
        case "college", "legal":
            let lwv = lw(0.9, 0.7)
            if type == "legal" { ctx.setFillColor(UIColor(hex: "#fdf6b8").cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H)) }
            stroke(UIColor(hex: type == "legal" ? "#9fb8d8" : "#cfdaf0"), lwv) { var y: CGFloat = 112; while y < H - 16 { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += 24 } }
            stroke(UIColor(hex: "#f1b9b4"), lwv) {
                ctx.move(to: CGPoint(x: 84, y: 0)); ctx.addLine(to: CGPoint(x: 84, y: H))
                if type == "legal" { ctx.move(to: CGPoint(x: 90, y: 0)); ctx.addLine(to: CGPoint(x: 90, y: H)) }
            }
        case "cornell":
            let lwv = lw(0.9, 0.7)
            let sumTop = H - 190
            stroke(UIColor(hex: "#cfdaf0"), lwv) { var y: CGFloat = 112; while y < sumTop - 8 { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += G } }
            stroke(UIColor(hex: "#9fb3d6"), lw(1.2, 0.9)) {
                ctx.move(to: CGPoint(x: 0, y: 80)); ctx.addLine(to: CGPoint(x: W, y: 80))
                ctx.move(to: CGPoint(x: 220, y: 80)); ctx.addLine(to: CGPoint(x: 220, y: sumTop))
                ctx.move(to: CGPoint(x: 0, y: sumTop)); ctx.addLine(to: CGPoint(x: W, y: sumTop))
            }
        case "small", "graph":
            let g: CGFloat = type == "small" ? 16 : G
            stroke(UIColor(hex: "#e6e9ef"), lw(0.7, 0.5)) {
                var x = g; while x < W { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: H)); x += g }
                var y = g; while y < H { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += g }
            }
            if type == "graph" {
                stroke(UIColor(hex: "#c9cfd9"), lw(1, 0.8)) {
                    var x = G * 5; while x < W { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: H)); x += G * 5 }
                    var y = G * 5; while y < H { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += G * 5 }
                }
            }
        case "iso":
            ctx.setFillColor(UIColor(hex: "#d4d8df").cgColor)
            let dr = lw(1.0, 0.7), dx = G * 0.866, dy = G / 2
            var row = 0, y: CGFloat = dy
            while y < H { var x: CGFloat = row % 2 == 0 ? dx / 2 : dx; while x < W { ctx.addEllipse(in: CGRect(x: x - dr, y: y - dr, width: dr * 2, height: dr * 2)); x += dx }; y += dy; row += 1 }
            ctx.fillPath()
        case "music":
            let lwv = lw(0.9, 0.7)
            stroke(UIColor(hex: "#b9c2d0"), lwv) {
                var top: CGFloat = 96
                while top + 40 < H - 40 { for l in 0..<5 { let y = top + CGFloat(l) * 10; ctx.move(to: CGPoint(x: 48, y: y)); ctx.addLine(to: CGPoint(x: W - 48, y: y)) }; top += 96 }
            }
        case "dots":
            // small round dots, the same size on screen at any zoom (1.4 pixels across the radius); when they'd
            // crowd together, only every fourth one shows, and they fade out before they turn into a grey wash
            var g = G
            if g * k < 14 { g = G * 4 }
            let a = min(1, max(0, (g * k - 9) / 16))
            guard a > 0.03 else { break }
            ctx.setFillColor(UIColor(hex: "#bfc5ce").withAlphaComponent(0.9 * a).cgColor)
            let dr = 1.4 / k
            // only the dots in the part being drawn (a tile), not the whole board
            let clip = ctx.boundingBoxOfClipPath.intersection(CGRect(x: 0, y: 0, width: W, height: H))
            guard !clip.isNull, !clip.isEmpty else { break }
            let x0 = max(g, (clip.minX / g).rounded(.down) * g), y0 = max(g, (clip.minY / g).rounded(.down) * g)
            var x = x0
            while x < min(W, clip.maxX + g) { var y = y0; while y < min(H, clip.maxY + g) { ctx.addEllipse(in: CGRect(x: x - dr, y: y - dr, width: dr * 2, height: dr * 2)); y += g }; x += g }
            ctx.fillPath()
        default: break
        }
        ctx.restoreGState()
    }
}

enum StrokeDraw {
    static let HLA: CGFloat = 0.38
    static func pw(_ s: Stroke, _ p: Double) -> CGFloat { CGFloat(s.w * max(0.1, 1 + (s.ps ?? 1) * (0.9 * p - 0.65))) }
    static func avgP(_ s: Stroke) -> Double {
        var a = 0.0, n = 0.0, i = 2
        while i < s.pts.count { if s.pts[i] >= 0 { a += s.pts[i]; n += 1 }; i += 3 }
        return n > 0 ? a / n : 0.5
    }

    /// Just the part of the centre line between points `range` (in the whole stroke's terms): exactly that stretch
    /// of the full curve, so stretches drawn side by side (overlapping by a segment) make the whole line.
    static func trace(_ s: Stroke, _ path: CGMutablePath, range: Range<Int>) {
        let P = s.pts, n = P.count / 3
        guard n > 2, s.shape != true, range.lowerBound > 0 || range.upperBound < n else { trace(s, path); return }
        func pt(_ i: Int) -> CGPoint { CGPoint(x: P[i * 3], y: P[i * 3 + 1]) }
        func mid(_ i: Int) -> CGPoint { CGPoint(x: (P[i * 3] + P[i * 3 + 3]) / 2, y: (P[i * 3 + 1] + P[i * 3 + 4]) / 2) }
        // segment i (1...n-2) runs from the end of segment i-1 (P[0] for the first) to mid(i, i+1), bent towards P[i]
        let a = max(1, range.lowerBound), b = min(n - 1, range.upperBound)
        path.move(to: a <= 1 ? pt(0) : mid(a - 1))
        if a < b { for i in a..<b { path.addQuadCurve(to: mid(i), control: pt(i)) } }
        if range.upperBound >= n { path.addLine(to: pt(n - 1)) }
    }

    static func trace(_ s: Stroke, _ path: CGMutablePath) {
        let P = s.pts, n = P.count / 3
        guard n > 0 else { return }
        if n == 1, s.kind == "plot" || s.kind == "pts" { return }      // a curve or points with nothing inside the graph: no stray dot in its corner
        path.move(to: CGPoint(x: P[0], y: P[1]))
        if n == 1 { path.addLine(to: CGPoint(x: P[0] + 0.01, y: P[1])); return }
        if s.shape == true {
            for i in 1..<n { let pt = CGPoint(x: P[i * 3], y: P[i * 3 + 1]); if P[i * 3 + 2] < 0 { path.move(to: pt) } else { path.addLine(to: pt) } }
            if s.closed == true { path.closeSubpath() }
            return
        }
        if n > 2 { for i in 1..<(n - 1) { path.addQuadCurve(to: CGPoint(x: (P[i * 3] + P[i * 3 + 3]) / 2, y: (P[i * 3 + 1] + P[i * 3 + 4]) / 2), control: CGPoint(x: P[i * 3], y: P[i * 3 + 1])) } }
        path.addLine(to: CGPoint(x: P[(n - 1) * 3], y: P[(n - 1) * 3 + 1]))
    }

    /// Draws one stroke (not highlighters' shared layer; see `drawInk`).
    static func draw(_ s: Stroke, ctx: CGContext, k: CGFloat) {
        let P = s.pts, n = P.count / 3
        guard n > 0 else { return }
        if s.tool == "pencil" { Graphite.draw(s, ctx: ctx); return }
        if s.tool == "marker" { MarkerDraw.draw(s, ctx: ctx); return }
        if s.tool == "tape" { TapeDraw.draw(s, ctx: ctx, open: false); return }
        if s.tool == "laser" { TapeDraw.laser(s, ctx: ctx, alpha: 1); return }
        if s.kind == "fill" {
            // a shaded area of a graph: see-through, so the grid and curves show through it
            guard n >= 3 else { return }
            let p = CGMutablePath(); p.move(to: CGPoint(x: P[0], y: P[1]))
            var i = 3; while i < P.count { p.addLine(to: CGPoint(x: P[i], y: P[i + 1])); i += 3 }
            p.closeSubpath()
            ctx.saveGState(); ctx.setFillColor(UIColor(hex: s.color).withAlphaComponent(0.28).cgColor); ctx.addPath(p); ctx.fillPath(); ctx.restoreGState()
            return
        }
        // a filled shape: its inside first, then the outline over it
        if s.shape == true, let f = s.fl, n >= 3 {
            let p = CGMutablePath(); var open = false
            var i = 0
            while i + 2 < P.count {
                let pt = CGPoint(x: P[i], y: P[i + 1])
                if P[i + 2] < 0 || !open { if open { p.closeSubpath() }; p.move(to: pt); open = true } else { p.addLine(to: pt) }
                i += 3
            }
            if open { p.closeSubpath() }
            ctx.saveGState(); ctx.setFillColor(UIColor(hex: f).cgColor); ctx.addPath(p); ctx.fillPath(); ctx.restoreGState()
        }
        let col = UIColor(hex: s.color).cgColor
        ctx.saveGState()
        // see-through pen: one layer for the whole stroke so its own overlaps don't darken
        let faded = s.tool == "pen" && (s.op ?? 1) < 0.99
        if faded { ctx.setAlpha(CGFloat(max(0.05, s.op ?? 1))); ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
        ctx.setStrokeColor(col); ctx.setFillColor(col)
        ctx.setLineJoin(.round); ctx.setLineCap(.round)
        if s.tool == "hl" {
            // flat tip: square ends, and corners that never grow into spikes
            if s.cap == "flat" { ctx.setLineCap(.butt); ctx.setLineJoin(.miter); ctx.setMiterLimit(2) }
            ctx.setLineWidth(CGFloat(s.w))
            var h = s; h.pts = Geo.cleanHL(s.pts, w: s.w)
            let p = CGMutablePath(); trace(h, p); ctx.addPath(p); ctx.strokePath()
        } else if s.shape == true || (s.dash != nil && s.dash != "solid") {
            let lw = pw(s, avgP(s)); ctx.setLineWidth(lw)
            if s.dash == "dash" { ctx.setLineDash(phase: 0, lengths: [lw * 3, lw * 2.4]) }
            else if s.dash == "dot" { ctx.setLineDash(phase: 0, lengths: [0.001, lw * 2.2]) }
            ShapeDraw.underlay(s, ctx: ctx)
            let p = CGMutablePath(); trace(s, p); ctx.addPath(p); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ShapeDraw.overlay(s, ctx: ctx)
        } else if n < 3 {
            let r = pw(s, P[2]) / 2
            ctx.fillEllipse(in: CGRect(x: P[0] - r, y: P[1] - r, width: r * 2, height: r * 2))
            if n == 2 { ctx.setLineWidth(pw(s, P[5])); ctx.move(to: CGPoint(x: P[0], y: P[1])); ctx.addLine(to: CGPoint(x: P[3], y: P[4])); ctx.strokePath() }
        } else {
            // one smooth filled outline: width follows pressure without steps, edges stay clean at any zoom
            let o = outline(s)
            ctx.addPath(o.body); ctx.fillPath()
            ctx.addPath(o.ends); ctx.fillPath()
        }
        if faded { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    /// The pen stroke as a filled shape: the smoothed centre line (same curve as before), offset by half the width
    /// on each side, with round ends and round joins at sharp turns. Width changes are eased so there are no steps.
    static func outline(_ s: Stroke) -> (body: CGPath, ends: CGPath) { outline(s, range: nil) }
    /// With `range` (points of the whole stroke): only the pieces of the outline for that stretch, worked out with the
    /// whole stroke around them (same pressure easing, widths and edges), so stretches drawn together are exactly the
    /// whole stroke. Round ends only at the stroke's real ends.
    static func outline(_ s: Stroke, range: Range<Int>?) -> (body: CGPath, ends: CGPath) {
        let P = s.pts, n = P.count / 3
        var c: [CGPoint] = [], w: [CGFloat] = []
        c.reserveCapacity(n * 3); w.reserveCapacity(n * 3)
        func add(_ p: CGPoint, _ wd: CGFloat) {
            if let l = c.last, abs(l.x - p.x) + abs(l.y - p.y) < 0.05 { return }
            c.append(p); w.append(wd)
        }
        // pressure: a light running average along the stroke, so the Pencil's jitter doesn't show as lumps.
        // It only looks backwards, so ink already on screen never changes as you keep writing.
        var pe = P[2], ps = [Double](repeating: 0, count: n)
        for i in 0..<n { let p = P[i * 3 + 2]; if p >= 0 { pe += (p - pe) * 0.45 }; ps[i] = pe }
        func pw(_ s: Stroke, _ p: Double) -> CGFloat { StrokeDraw.pw(s, p) }
        let w0 = pw(s, ps[0])
        add(CGPoint(x: P[0], y: P[1]), w0)
        var mark = [Int](repeating: 0, count: max(n, 1))       // last sample of each segment
        var prev = CGPoint(x: P[0], y: P[1]), prevW = w0
        for i in 1..<max(1, n - 1) {
            let ctl = CGPoint(x: P[i * 3], y: P[i * 3 + 1])
            let m = CGPoint(x: (P[i * 3] + P[i * 3 + 3]) / 2, y: (P[i * 3 + 1] + P[i * 3 + 4]) / 2)
            let mw = (pw(s, ps[i]) + pw(s, ps[i + 1])) / 2
            let len = hypot(ctl.x - prev.x, ctl.y - prev.y) + hypot(m.x - ctl.x, m.y - ctl.y)
            let k = max(1, min(6, Int(len / 2)))
            for j in 1...k {
                let t = CGFloat(j) / CGFloat(k), u = 1 - t
                add(CGPoint(x: u * u * prev.x + 2 * u * t * ctl.x + t * t * m.x, y: u * u * prev.y + 2 * u * t * ctl.y + t * t * m.y), prevW + (mw - prevW) * t)
            }
            prev = m; prevW = mw
            mark[i] = c.count - 1
        }
        add(CGPoint(x: P[(n - 1) * 3], y: P[(n - 1) * 3 + 1]), pw(s, ps[n - 1]))
        let m = c.count
        if n > 1 { mark[n - 1] = m - 1 }
        // the samples this stretch covers (a segment's worth either side, so stretches overlap and leave no gap)
        var lo = 0, hi = max(0, m - 1)
        if let r = range, n > 2 {
            lo = r.lowerBound <= 1 ? 0 : mark[min(n - 1, r.lowerBound - 1)]
            lo = max(0, lo - 1)
            hi = r.upperBound >= n ? m - 1 : min(m - 1, mark[max(0, min(n - 1, r.upperBound))] + 1)
        }
        let path = CGMutablePath(), ends = CGMutablePath()
        guard m >= 2 else {
            let r = w0 / 2; ends.addEllipse(in: CGRect(x: P[0] - r, y: P[1] - r, width: r * 2, height: r * 2)); return (path, ends)
        }
        // no sudden steps in width: limit the change per unit length (forwards only — never reshapes ink behind the tip)
        let rate: CGFloat = 0.6
        for i in 1..<m {
            let d = hypot(c[i].x - c[i - 1].x, c[i].y - c[i - 1].y)
            w[i] = min(max(w[i], w[i - 1] - rate * d), w[i - 1] + rate * d)
        }
        var L: [CGPoint] = [], R: [CGPoint] = []
        L.reserveCapacity(m); R.reserveCapacity(m)
        var lastN = CGPoint(x: 0, y: -1)
        for i in 0..<m {
            let a = c[max(0, i - 1)], b = c[min(m - 1, i + 1)]
            var tx = b.x - a.x, ty = b.y - a.y
            let tl = hypot(tx, ty)
            if tl > 1e-6 { tx /= tl; ty /= tl; lastN = CGPoint(x: -ty, y: tx) }
            let h = max(0.05, w[i] / 2)
            L.append(CGPoint(x: c[i].x + lastN.x * h, y: c[i].y + lastN.y * h))
            R.append(CGPoint(x: c[i].x - lastN.x * h, y: c[i].y - lastN.y * h))
        }
        // one quad per step, all wound the same way so overlaps add up (never cancel into holes)
        for i in lo..<max(lo, hi) {
            let q = [L[i], L[i + 1], R[i + 1], R[i]]
            var area: CGFloat = 0
            for j in 0..<4 { let a = q[j], b = q[(j + 1) % 4]; area += a.x * b.y - b.x * a.y }
            let o = area >= 0 ? q : q.reversed()
            path.move(to: o[0]); path.addLine(to: o[1]); path.addLine(to: o[2]); path.addLine(to: o[3]); path.closeSubpath()
        }
        // round ends, and round joins where the line turns sharply
        func dot(_ i: Int) { let r = max(0.05, w[i] / 2); ends.addEllipse(in: CGRect(x: c[i].x - r, y: c[i].y - r, width: r * 2, height: r * 2)) }
        if lo == 0 { dot(0) }
        if hi == m - 1 { dot(m - 1) }
        if m > 2 {
            for i in max(1, lo)..<max(max(1, lo), min(m - 1, hi + 1)) {
                let ax = c[i].x - c[i - 1].x, ay = c[i].y - c[i - 1].y, bx = c[i + 1].x - c[i].x, by = c[i + 1].y - c[i].y
                let la = hypot(ax, ay), lb = hypot(bx, by)
                if la > 1e-6, lb > 1e-6, (ax * bx + ay * by) / (la * lb) < 0.5 { dot(i) }
            }
        }
        return (path, ends)
    }

    /// Highlighters share one translucent layer so overlaps never get darker; everything else on top.
    /// `open`: tape shown see-through (tapped, or the Pencil hovering over it); `cover`: highlighter colours
    /// covered with tape too (studying: the Answer colour).
    static func drawInk(_ strokes: [Stroke], ctx: CGContext, k: CGFloat, clip: CGRect? = nil, open: Set<String> = [], cover: Set<String> = []) {
        let vis = clip.map { c in strokes.filter { $0.bounds.intersects(c) } } ?? strokes
        let hs = vis.filter { $0.tool == "hl" }
        if !hs.isEmpty {
            ctx.saveGState(); ctx.setAlpha(HLA); ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            for s in hs { draw(s, ctx: ctx, k: k) }
            ctx.endTransparencyLayer(); ctx.restoreGState()
        }
        // the marker sits between the highlighter and the pen: your writing always stays readable on top of it
        for s in vis where s.tool == "marker" { draw(s, ctx: ctx, k: k) }
        for s in vis where s.tool != "hl" && s.tool != "marker" && s.tool != "tape" { draw(s, ctx: ctx, k: k) }
        // tape on top of everything (it hides what's under it until tapped)
        if !cover.isEmpty { for s in hs where cover.contains(s.color.lowercased()) { TapeDraw.draw(TapeDraw.covering(s), ctx: ctx, open: open.contains(s.id)) } }
        for s in vis where s.tool == "tape" { TapeDraw.draw(s, ctx: ctx, open: open.contains(s.id)) }
    }
}

/// Tape: an opaque strip with a pattern that hides what's under it; tapped, it shows as a faint outline instead.
/// And the laser pointer's glowing line.
enum TapeDraw {
    /// Tape goes on in a straight strip, start to end, like the real thing.
    static func straight(_ P: [Double]) -> [Double] {
        guard P.count >= 6 else { return P }
        return [P[0], P[1], P[2], P[P.count - 3], P[P.count - 2], P[P.count - 1]]
    }
    static func band(_ s: Stroke) -> CGPath? {
        let P = s.pts, n = P.count / 3
        guard n > 0 else { return nil }
        let p = CGMutablePath(); p.move(to: CGPoint(x: P[0], y: P[1]))
        if n == 1 { p.addLine(to: CGPoint(x: P[0] + 0.1, y: P[1])) }
        // (a highlight over several lines jumps from one to the next: no tape between them)
        var i = 3; while i + 2 < P.count { let q = CGPoint(x: P[i], y: P[i + 1]); if P[i + 2] < 0 { p.move(to: q) } else { p.addLine(to: q) }; i += 3 }
        return p.copy(strokingWithWidth: CGFloat(max(2, s.w)), lineCap: s.cap == "round" ? .round : .butt, lineJoin: .round, miterLimit: 4)
    }
    /// A highlight covered in study mode: tape over the same band.
    static func covering(_ h: Stroke) -> Stroke { var t = h; t.tool = "tape"; t.color = "#f2c12e"; t.pat = "stripes"; t.cap = "flat"; return t }
    static func draw(_ s: Stroke, ctx: CGContext, open: Bool) {
        guard let b = band(s) else { return }
        let col = UIColor(hex: s.color), bb = b.boundingBox
        guard bb.width.isFinite, bb.height.isFinite else { return }
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.setLineDash(phase: 0, lengths: [])
        if open {
            // lifted: just a faint outline where it goes back
            ctx.addPath(b); ctx.setFillColor(col.withAlphaComponent(0.06).cgColor); ctx.fillPath()
            ctx.addPath(b); ctx.setStrokeColor(col.withAlphaComponent(0.45).cgColor); ctx.setLineWidth(0.7); ctx.setLineDash(phase: 0, lengths: [4, 3]); ctx.strokePath()
            return
        }
        // a soft shadow lifts it off the page a little, like real tape
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 0.8), blur: 2, color: UIColor.black.withAlphaComponent(0.18).cgColor)
        ctx.addPath(b); ctx.setFillColor(col.cgColor); ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(b); ctx.clip()
        let ink = UIColor.white.withAlphaComponent(0.22).cgColor
        switch s.pat ?? "solid" {
        case "stripes":
            ctx.setStrokeColor(ink); ctx.setLineWidth(2.4)
            let p = CGMutablePath(); var x = bb.minX - bb.height
            while x < bb.maxX { p.move(to: CGPoint(x: x, y: bb.maxY)); p.addLine(to: CGPoint(x: x + bb.height, y: bb.minY)); x += 7 }
            ctx.addPath(p); ctx.strokePath()
        case "dots" where bb.width * bb.height < 250_000:
            ctx.setFillColor(ink)
            var y = bb.minY + 3.5
            while y < bb.maxY { var x = bb.minX + 3.5; while x < bb.maxX { ctx.fillEllipse(in: CGRect(x: x - 1.3, y: y - 1.3, width: 2.6, height: 2.6)); x += 7 }; y += 7 }
        case "grid":
            ctx.setStrokeColor(ink); ctx.setLineWidth(0.7)
            let p = CGMutablePath()
            var x = bb.minX; while x < bb.maxX { p.move(to: CGPoint(x: x, y: bb.minY)); p.addLine(to: CGPoint(x: x, y: bb.maxY)); x += 6 }
            var y = bb.minY; while y < bb.maxY { p.move(to: CGPoint(x: bb.minX, y: y)); p.addLine(to: CGPoint(x: bb.maxX, y: y)); y += 6 }
            ctx.addPath(p); ctx.strokePath()
        default: break
        }
    }
    /// The laser: a bright red line, faded by `alpha`.
    static func laser(_ s: Stroke, ctx: CGContext, alpha: CGFloat) {
        let P = s.pts, n = P.count / 3
        guard n > 0, alpha > 0 else { return }
        let p = CGMutablePath(); p.move(to: CGPoint(x: P[0], y: P[1]))
        if n == 1 { p.addLine(to: CGPoint(x: P[0] + 0.1, y: P[1])) }
        var i = 3; while i < P.count { p.addLine(to: CGPoint(x: P[i], y: P[i + 1])); i += 3 }
        let red = UIColor(red: 1, green: 0.23, blue: 0.19, alpha: 1), m = CGFloat(s.w) / 3      // (thinner page units on a whiteboard)
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineDash(phase: 0, lengths: [])
        // a clean red line with only a thin halo (the wide glow looked smeared)
        ctx.addPath(p); ctx.setStrokeColor(red.withAlphaComponent(0.12 * alpha).cgColor); ctx.setLineWidth(5 * m); ctx.strokePath()
        ctx.addPath(p); ctx.setStrokeColor(red.withAlphaComponent(alpha).cgColor); ctx.setLineWidth(2.6 * m); ctx.strokePath()
    }
}

/// The marker: a solid, slightly dry ink with a felt texture, like a real marker on paper.
/// Round tip (same width every way) or chisel (a flat nib held at a fixed angle: thick one way, thin the other).
/// The texture is (1) a fine grain fixed to the page, so neighbouring strokes share it, and (2) dry streaks along
/// the stroke that grow toward where the pen lifted (the feathered end). Both come from the stroke's id, so a
/// stroke looks exactly the same every time it's drawn — no shimmer when zooming or redrawing tiles.
enum MarkerDraw {
    static let nib = CGFloat.pi * 0.22          // chisel angle (about 40°)
    static let tile: CGFloat = 36               // grain tile, in page units
    private static let lock = NSLock()
    nonisolated(unsafe) private static var grainTile: CGImage?

    /// Pinholes of paper showing through: alpha where ink is missing.
    static func grain() -> CGImage? {
        lock.lock(); if let g = grainTile { lock.unlock(); return g }; lock.unlock()
        let N = 192
        var px = [UInt8](repeating: 0, count: N * N)
        for y in 0..<N { for x in 0..<N {
            let a = Graphite.hash(x, y, 41), b = Graphite.hash(x / 3, y / 3, 43)
            // mostly solid; small clustered gaps
            let v = max(0, (a * 0.55 + b * 0.45) - 0.74) / 0.26
            px[y * N + x] = UInt8(min(255, v * 255 * 0.5))
        } }
        // a grey image used as a clip mask: white = where ink goes missing (CoreGraphics wants grey, no alpha)
        guard let c = CGContext(data: &px, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let img = c.makeImage() else { return nil }
        lock.lock(); grainTile = img; lock.unlock()
        return img
    }

    static func seed(_ id: String) -> UInt32 { var h: UInt32 = 2166136261; for u in id.utf8 { h = (h ^ UInt32(u)) &* 16777619 }; return h }

    /// The marker's shape (page units).
    static func body(_ s: Stroke) -> CGPath {
        let P = s.pts, n = P.count / 3, w = CGFloat(s.w)
        let path = CGMutablePath()
        guard n > 0 else { return path }
        if s.cap != "flat" {
            let c = CGMutablePath(); c.move(to: CGPoint(x: P[0], y: P[1]))
            if n == 1 { c.addLine(to: CGPoint(x: P[0] + 0.01, y: P[1])) }
            for i in 1..<max(n, 1) { c.addLine(to: CGPoint(x: P[i * 3], y: P[i * 3 + 1])) }
            return c.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 4)
        }
        // chisel: the nib (w long, a quarter as thick) swept along the line. Each step is the outline (convex hull)
        // of the nib at both ends, so the edges stay smooth; all wound the same way so overlaps add up.
        let nib = s.rl.map { CGFloat($0) } ?? Self.nib         // turned with the Pencil's barrel when it can
        let v = CGPoint(x: cos(nib) * w / 2, y: -sin(nib) * w / 2)
        let thick = max(0.8, w * 0.24)
        let l = hypot(v.x, v.y), nx = -v.y / max(l, 0.001) * thick / 2, ny = v.x / max(l, 0.001) * thick / 2
        func corners(_ c: CGPoint) -> [CGPoint] {
            [CGPoint(x: c.x + v.x + nx, y: c.y + v.y + ny), CGPoint(x: c.x - v.x + nx, y: c.y - v.y + ny),
             CGPoint(x: c.x - v.x - nx, y: c.y - v.y - ny), CGPoint(x: c.x + v.x - nx, y: c.y + v.y - ny)]
        }
        func add(_ poly: [CGPoint]) {
            guard poly.count >= 3 else { return }
            path.move(to: poly[0]); for q in poly.dropFirst() { path.addLine(to: q) }; path.closeSubpath()
        }
        var prev = CGPoint(x: P[0], y: P[1])
        add(hull(corners(prev)))
        for i in 1..<max(n, 1) {
            let p = CGPoint(x: P[i * 3], y: P[i * 3 + 1])
            add(hull(corners(prev) + corners(p)))
            prev = p
        }
        return path
    }
    /// Convex hull, counter-clockwise (monotone chain): every piece wound the same way.
    static func hull(_ pts: [CGPoint]) -> [CGPoint] {
        let p = pts.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard p.count > 2 else { return p }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lo: [CGPoint] = [], up: [CGPoint] = []
        for q in p { while lo.count >= 2 && cross(lo[lo.count - 2], lo[lo.count - 1], q) <= 0 { lo.removeLast() }; lo.append(q) }
        for q in p.reversed() { while up.count >= 2 && cross(up[up.count - 2], up[up.count - 1], q) <= 0 { up.removeLast() }; up.append(q) }
        return Array(lo.dropLast() + up.dropLast())
    }

    /// Beside the page on a dark screen, dark ink would vanish into the background: that part is drawn light.
    /// On the page it's always the real colour.
    static func drawBeside(_ s: Stroke, ctx: CGContext, page: CGRect, dark: Bool) {
        guard dark, Hex.lum(s.color) < 0.35, !page.contains(s.bounds) else { draw(s, ctx: ctx); return }
        ctx.saveGState(); ctx.clip(to: page); draw(s, ctx: ctx); ctx.restoreGState()
        ctx.saveGState()
        ctx.addRect(page.insetBy(dx: -100_000, dy: -100_000)); ctx.addRect(page); ctx.clip(using: .evenOdd)
        var l = s; l.color = "#e6e6e8"; draw(l, ctx: ctx)
        ctx.restoreGState()
    }

    static func draw(_ s: Stroke, ctx: CGContext) {
        let P = s.pts, n = P.count / 3
        guard n > 0 else { return }
        let path = body(s)
        let bb = path.boundingBoxOfPath
        guard bb.width.isFinite, bb.height.isFinite, !bb.isNull else { return }
        ctx.saveGState()
        ctx.addPath(path); ctx.clip(using: .winding)
        ctx.beginTransparencyLayer(in: bb.insetBy(dx: -1, dy: -1), auxiliaryInfo: nil)
        ctx.setFillColor(UIColor(hex: s.color).cgColor); ctx.fill(bb)
        ctx.setBlendMode(.destinationOut)
        // fine grain, fixed to the page
        if let g = grain() {
            ctx.saveGState(); ctx.clip(to: CGRect(x: floor(bb.minX / tile) * tile, y: floor(bb.minY / tile) * tile, width: bb.width + tile * 2, height: bb.height + tile * 2))
            ctx.setFillColor(UIColor.black.cgColor)
            var y = floor(bb.minY / tile) * tile
            while y < bb.maxY { var x = floor(bb.minX / tile) * tile; while x < bb.maxX { ctx.saveGState(); ctx.clip(to: CGRect(x: x, y: y, width: tile, height: tile), mask: g); ctx.fill(CGRect(x: x, y: y, width: tile, height: tile)); ctx.restoreGState(); x += tile }; y += tile }
            ctx.restoreGState()
        }
        // dry streaks: thin gaps running along the stroke at fixed offsets across its width, fainter where the
        // pen started and stronger toward the end, where a marker runs dry
        if n >= 3 {
            var cum = [0.0]; cum.reserveCapacity(n)
            for i in 1..<n { cum.append(cum[i - 1] + hypot(P[i * 3] - P[i * 3 - 3], P[i * 3 + 1] - P[i * 3 - 2])) }
            let L = max(cum[n - 1], 0.001), w = Double(s.w)
            var r = seed(s.id)
            func rnd() -> Double { r = r &* 1664525 &+ 1013904223; return Double(r >> 8) / Double(1 << 24) }
            let lines = max(3, min(7, Int(w * 0.5)))
            ctx.setLineCap(.round)
            for _ in 0..<lines {
                let off = (rnd() * 2 - 1) * w * 0.48, lw = w * (0.03 + rnd() * 0.07), start = 0.45 + rnd() * 0.4, strength = 0.12 + rnd() * 0.22
                ctx.setLineWidth(CGFloat(lw))
                var i = 1
                while i < n {
                    let f = cum[i] / L
                    let a = f < start ? 0 : min(1, (f - start) / max(0.01, 1 - start)) * strength
                    if a > 0.03 {
                        // the normal at this point, for the offset
                        let dx = P[i * 3] - P[i * 3 - 3], dy = P[i * 3 + 1] - P[i * 3 - 2], dl = max(hypot(dx, dy), 0.001)
                        let nx = -dy / dl * off, ny = dx / dl * off
                        ctx.setStrokeColor(UIColor(white: 0, alpha: CGFloat(a)).cgColor)
                        ctx.move(to: CGPoint(x: P[i * 3 - 3] + nx, y: P[i * 3 - 2] + ny)); ctx.addLine(to: CGPoint(x: P[i * 3] + nx, y: P[i * 3 + 1] + ny)); ctx.strokePath()
                    }
                    i += 1
                }
            }
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}

/// The graphite pencil: a faint core line plus seeded grain streaks, with tilt shading.
/// Graphite pencil. One pressure-width outline per stroke, filled with a paper-grain texture that is fixed to the page
/// (so the grain lines up across strokes like real paper tooth). One fill per stroke: as fast as the pen.
enum Graphite {
    struct Grade { let c: String; let a: CGFloat; let d: Double }
    static let grades: [String: Grade] = ["2H": Grade(c: "#77797f", a: 0.5, d: 0.5), "HB": Grade(c: "#55575c", a: 0.62, d: 0.62), "2B": Grade(c: "#3b3c40", a: 0.74, d: 0.72), "4B": Grade(c: "#2a2b2e", a: 0.82, d: 0.8), "6B": Grade(c: "#1b1b1d", a: 0.9, d: 0.88), "8B": Grade(c: "#111112", a: 0.95, d: 0.94)]
    static let order = ["2H", "HB", "2B", "4B", "6B", "8B"]
    static let tile: CGFloat = 40          // grain tile size in page units

    private static let lock = NSLock()
    private static var tiles: [String: CGImage] = [:]

    static func forget(_ id: String) {}   // nothing cached per stroke any more

    static func hash(_ x: Int, _ y: Int, _ k: UInt32) -> Double {
        var n = UInt32(truncatingIfNeeded: x) &* 374761393 &+ UInt32(truncatingIfNeeded: y) &* 668265263 &+ k &* 2246822519
        n = (n ^ (n >> 13)) &* 1274126177
        return Double(n ^ (n >> 16)) / 4294967295
    }
    /// A seamless grain tile in the graphite colour: speckles of pigment with gaps where the paper tooth shows.
    static func grain(_ hex: String, dense: Bool) -> CGImage? {
        let key = hex + (dense ? "d" : "s")
        lock.lock(); if let t = tiles[key] { lock.unlock(); return t }; lock.unlock()
        let N = 96
        var px = [UInt8](repeating: 0, count: N * N * 4)
        let col = UIColor(hex: hex)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        col.getRed(&r, green: &g, blue: &b, alpha: &a)
        func wrapped(_ x: Int, _ y: Int, _ cell: Int, _ k: UInt32) -> Double {
            // smooth value noise on a grid that wraps at the tile edge (seamless)
            let cells = N / cell
            let gx = Double(x) / Double(cell), gy = Double(y) / Double(cell)
            let x0 = Int(gx.rounded(.down)), y0 = Int(gy.rounded(.down)), fx = gx - Double(x0), fy = gy - Double(y0)
            func h(_ i: Int, _ j: Int) -> Double { hash((i % cells + cells) % cells, (j % cells + cells) % cells, k) }
            let sx = fx * fx * (3 - 2 * fx), sy = fy * fy * (3 - 2 * fy)
            let top = h(x0, y0) * (1 - sx) + h(x0 + 1, y0) * sx, bot = h(x0, y0 + 1) * (1 - sx) + h(x0 + 1, y0 + 1) * sx
            return top * (1 - sy) + bot * sy
        }
        for y in 0..<N {
            for x in 0..<N {
                let tooth = wrapped(x, y, 12, 7) * 0.55 + wrapped(x, y, 4, 11) * 0.45   // paper tooth
                let speck = hash(x, y, 3)                                              // fine graphite speckle
                var v = (dense ? 0.18 : 0.05) + tooth * 0.9 + (speck - 0.5) * 0.45
                v = min(1, max(0, (v - 0.32) * 1.7))
                let al = UInt8(min(255, max(0, v * 255)))
                let o = (y * N + x) * 4
                // premultiplied RGBA
                px[o] = UInt8(Double(r) * Double(al)); px[o + 1] = UInt8(Double(g) * Double(al)); px[o + 2] = UInt8(Double(b) * Double(al)); px[o + 3] = al
            }
        }
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: &px, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let img = c.makeImage() else { return nil }
        lock.lock(); tiles[key] = img; lock.unlock()
        return img
    }

    static func draw(_ s: Stroke, ctx: CGContext) {
        let P = s.pts, n = P.count / 3
        guard n > 0 else { return }
        let G = grades[s.grade ?? "HB"] ?? grades["HB"]!
        let blunt = s.tip == "blunt"
        // tilt: Pencil altitude (π/2 upright → 0 flat). Tilted = wider and lighter, like shading with the side of the lead.
        let alt = (s.tl?.isEmpty == false) ? s.tl!.reduce(0, +) / Double(s.tl!.count) : .pi / 2
        let tilt = max(0, min(1, 1 - alt / (.pi / 2) * 1.15))
        var pSum = 0.0, pN = 0.0
        var j = 2; while j < P.count { if P[j] >= 0 { pSum += P[j]; pN += 1 }; j += 3 }
        let pAvg = pN > 0 ? pSum / pN : 0.5
        let base = s.w * (blunt ? 1.35 : 1) * (1 + tilt * 2.4)

        // one outline per stroke: the centre line stroked once (pressure sets darkness, as with real graphite)
        let lw = CGFloat(base * (0.7 + 0.5 * pAvg))
        let centre = CGMutablePath()
        centre.move(to: CGPoint(x: P[0], y: P[1]))
        if n == 1 { centre.addLine(to: CGPoint(x: P[0] + 0.01, y: P[1])) }
        for k in 1..<max(n, 1) {
            let pt = CGPoint(x: P[k * 3], y: P[k * 3 + 1])
            if P[k * 3 + 2] < 0 { centre.move(to: pt) } else { centre.addLine(to: pt) }
        }
        let path = centre.copy(strokingWithWidth: lw, lineCap: .round, lineJoin: .round, miterLimit: 4)
        let bounds = path.boundingBoxOfPath
        guard bounds.width.isFinite, bounds.height.isFinite, !bounds.isNull else { return }
        ctx.saveGState()
        ctx.addPath(path); ctx.clip(using: .winding)
        ctx.setAlpha(min(1, G.a * CGFloat(0.45 + 0.8 * pAvg) * CGFloat(1 - tilt * 0.4) * 1.25))
        if let t = grain(G.c, dense: blunt || G.d > 0.75) {
            // tiles anchored at the page origin, so neighbouring strokes share one paper grain
            ctx.draw(t, in: CGRect(x: 0, y: 0, width: tile, height: tile), byTiling: true)
        } else {
            ctx.setFillColor(UIColor(hex: G.c).cgColor); ctx.fill(bounds)
        }
        ctx.restoreGState()
    }
}

/// Typed text and images on a page.
enum ObjectDraw {
    static func font(_ size: Double) -> UIFont { UIFont.systemFont(ofSize: CGFloat(size)) }
    static func draw(_ objs: [PageObject], pkg: URL, ctx: CGContext) {
        UIGraphicsPushContext(ctx)
        for m in objs {
            let r = CGRect(x: m.x, y: m.y, width: m.w, height: m.h)
            if m.kind == "link" {
                // a link to a page: a line under the writing (links that came with a PDF have their own look)
                if m.link?.hasPrefix("note:") == true {
                    ctx.saveGState(); ctx.setStrokeColor(UIColor(red: 0, green: 0.44, blue: 1, alpha: 0.75).cgColor); ctx.setLineWidth(1.4)
                    ctx.move(to: CGPoint(x: r.minX, y: r.maxY + 2)); ctx.addLine(to: CGPoint(x: r.maxX, y: r.maxY + 2)); ctx.strokePath(); ctx.restoreGState()
                }
                continue
            }
            if m.kind == "sheet", let s = m.sheet { s.draw(in: r, ctx: ctx); continue }
            if m.kind == "text" {
                // a sticky note: a soft coloured card with a little shadow, the text inside it
                if let f = m.fill {
                    ctx.saveGState()
                    ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: UIColor.black.withAlphaComponent(0.16).cgColor)
                    ctx.setFillColor(UIColor(hex: f).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: min(8, m.w * 0.04)).cgPath); ctx.fillPath()
                    ctx.restoreGState()
                }
                // dot votes along the bottom edge, in each voter's colour
                if let v = m.votes, !v.isEmpty {
                    let d = max(4, min(10, m.w * 0.05)), cols = v.keys.sorted().compactMap { v[$0] }
                    for (k, c) in cols.enumerated() {
                        ctx.setFillColor(UIColor(hex: c).cgColor)
                        ctx.fillEllipse(in: CGRect(x: m.x + m.w - d * 1.4 * Double(k + 1) - d * 0.4, y: m.y + m.h - d * 1.5, width: d, height: d))
                    }
                }
                let p = m.pad ?? 0
                TextStyle.attributed(m).draw(with: CGRect(x: m.x + p, y: m.y + p, width: max(1, m.w - p * 2), height: 100_000), options: [.usesLineFragmentOrigin], context: nil)
            } else if let b = m.blob, let img = ImageCache.get(pkg, b) {
                if let c = m.crop, c.count == 4, c[2] > c[0], c[3] > c[1] {
                    // the whole picture, positioned so the kept part fills the box; clipped to the box
                    let W = m.w / (c[2] - c[0]), H = m.h / (c[3] - c[1])
                    ctx.saveGState(); ctx.clip(to: r)
                    img.draw(in: CGRect(x: m.x - c[0] * W, y: m.y - c[1] * H, width: W, height: H))
                    ctx.restoreGState()
                } else { img.draw(in: r) }
            } else {
                ctx.setFillColor(UIColor.black.withAlphaComponent(0.05).cgColor); ctx.fill(r)
            }
        }
        UIGraphicsPopContext()
    }
    static func textHeight(_ m: PageObject) -> Double { TextStyle.height(m) }
}

enum ImageCache {
    private static var c: [String: UIImage] = [:]
    private static let lock = NSLock()
    private static var order: [String] = []
    /// Decoded pictures, downsized to at most 2400 px and capped in number so photos can't exhaust memory.
    static func get(_ pkg: URL, _ name: String) -> UIImage? {
        let key = pkg.path + "/" + name
        lock.lock(); if let i = c[key] { lock.unlock(); return i }; lock.unlock()
        let u = pkg.appendingPathComponent("images").appendingPathComponent(name)
        let src = Vault.isSealed(pkg) ? Vault.read(u, in: pkg).flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                                      : CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        guard let src, let i = downsample(src, max: Power.lite ? 1600 : 2400) else { return nil }
        lock.lock()
        if c[key] == nil { order.append(key) }
        c[key] = i
        while order.count > (Power.lite ? 12 : 40) { c[order.removeFirst()] = nil }
        lock.unlock()
        return i
    }
    static func clear() { lock.lock(); c.removeAll(); order.removeAll(); lock.unlock() }
    static func downsample(_ u: URL, max px: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return downsample(src, max: px)
    }
    static func downsample(_ src: CGImageSource, max px: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: px]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Whole-page rendering for thumbnails, export and Claude.
enum PageRenderer {
    static func drawBackground(page: Page, nb: Notebook, pdf: CGPDFDocument?, ctx: CGContext, k: CGFloat) {
        let H = CGFloat(page.height)
        if let i = page.pdf, let pdf, let p = pdf.page(at: i + 1) {
            ctx.setFillColor(UIColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: Ink.PW, height: H))
            PDFDraw.draw(p, in: CGRect(x: 0, y: 0, width: Ink.PW, height: H), ctx: ctx)
        } else if page.booklet {
            drawBooklet(page.paper ?? nb.paper, ctx: ctx, H: H, k: k, fold: true)
        } else {
            Paper.draw(page.paper ?? nb.paper, ctx: ctx, H: H, k: k, unit: CGFloat(page.bs ?? 1))
        }
    }
    /// A booklet's paper: each half is a whole normal page at half size (its own margins and header), with no gap
    /// between them; `fold`: a faint line down the middle on screen (left out of exports).
    /// A cover is one picture over both.
    static func drawBooklet(_ type: String, ctx: CGContext, H: CGFloat, k: CGFloat, fold: Bool) {
        if type.hasPrefix("cover:") { Paper.draw(type, ctx: ctx, H: H, k: k); return }
        let half = Ink.PW / 2
        for side in 0..<2 {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: CGFloat(side) * half, y: 0, width: half, height: H))
            ctx.translateBy(x: CGFloat(side) * half, y: 0); ctx.scaleBy(x: 0.5, y: 0.5)
            Paper.draw(type, ctx: ctx, H: H * 2, k: k * 0.5, unit: 1)
            ctx.restoreGState()
        }
        if fold {
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(white: 0.55, alpha: 0.35).cgColor); ctx.setLineWidth(1 / max(k, 0.5))
            ctx.move(to: CGPoint(x: half, y: 0)); ctx.addLine(to: CGPoint(x: half, y: H)); ctx.strokePath()
            ctx.restoreGState()
        }
    }

    static func draw(page: Page, nb: Notebook, pkg: URL, pdf: CGPDFDocument?, ctx: CGContext, k: CGFloat, background: Bool = true) {
        if background { drawBackground(page: page, nb: nb, pdf: pdf, ctx: ctx, k: k) }
        ObjectDraw.draw(page.images, pkg: pkg, ctx: ctx)
        StrokeDraw.drawInk(page.strokes, ctx: ctx, k: k)
    }

    static func image(page: Page, nb: Notebook, pkg: URL, width: CGFloat, background: Bool = true) -> UIImage {
        let k = width / Ink.PW
        let size = CGSize(width: width, height: CGFloat(page.height) * k)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let pdf = page.pdf != nil ? NotebookFile.pdf(pkg) : nil
        return UIGraphicsImageRenderer(size: size, format: fmt).image { rc in
            let ctx = rc.cgContext
            ctx.setFillColor(UIColor.white.cgColor); ctx.fill(CGRect(origin: .zero, size: size))
            ctx.scaleBy(x: k, y: k)
            draw(page: page, nb: nb, pkg: pkg, pdf: pdf, ctx: ctx, k: k, background: background)
        }
    }
}
