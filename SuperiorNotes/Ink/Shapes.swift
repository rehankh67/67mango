import UIKit

/// Hold-to-snap shapes, ported from the prototype: recognise a held stroke as a line, ellipse,
/// rectangle, sine wave, graph axes (an L) or polygon, snapped to the paper grid.
enum Shapes {
    struct Grid { var gx: Double; var gy: Double; var ox: Double; var oy: Double }
    struct Ctx { var gr: Grid?; var paperGrid: Grid?; var axes: Stroke?; var free: Bool; var graphs = true
                 var unit = 1.0 }       // a whiteboard's scale: its page units are that many times bigger on screen

    static func grid(_ paper: String) -> Grid? { Paper.grid(paper).map { Grid(gx: $0.gx, gy: $0.gy, ox: $0.ox, oy: $0.oy) } }

    /// How close (share of a grid square) a point has to be to a grid line to snap onto it. Settings → Snap strength.
    nonisolated(unsafe) static var magnet = 0.22
    static func snapG(_ x: Double, _ y: Double, _ gr: Grid?) -> (Double, Double) {
        guard let gr else { return (x, y) }
        let sx = gr.ox + ((x - gr.ox) / gr.gx).rounded() * gr.gx, sy = gr.oy + ((y - gr.oy) / gr.gy).rounded() * gr.gy
        // magnetic: pulls in near a grid line, moves freely in between (no jumping)
        return (abs(sx - x) < gr.gx * magnet ? sx : x, abs(sy - y) < gr.gy * magnet ? sy : y)
    }
    static func snapAng(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> (Double, Double) {
        let a = atan2(y1 - y0, x1 - x0) * 180 / .pi, L = hypot(x1 - x0, y1 - y0)
        for t in [-180.0, -135, -90, -45, 0, 45, 90, 135, 180] where abs(a - t) < 6 { let r = t * .pi / 180; return (x0 + L * cos(r), y0 + L * sin(r)) }
        return (x1, y1)
    }
    static func fitLine(_ a: (Double, Double), _ b: (Double, Double), _ gr: Grid?, free: Bool) -> ShapeGeo {
        let e = free ? b : snapAng(a.0, a.1, b.0, b.1)
        let s0 = free ? a : snapG(a.0, a.1, gr), s1 = free ? e : snapG(e.0, e.1, gr)
        var g = ShapeGeo(); g.x0 = s0.0; g.y0 = s0.1; g.x1 = s1.0; g.y1 = s1.1; return g
    }
    static func rdp(_ pts: [(Double, Double)], _ eps: Double) -> [(Double, Double)] {
        guard pts.count >= 3 else { return pts }
        let a = pts[0], b = pts[pts.count - 1], dx = b.0 - a.0, dy = b.1 - a.1, L = max(hypot(dx, dy), 1e-9)
        var md = 0.0, mi = 0
        for i in 1..<(pts.count - 1) { let d = abs(dy * pts[i].0 - dx * pts[i].1 + b.0 * a.1 - b.1 * a.0) / L; if d > md { md = d; mi = i } }
        if md > eps { let l = rdp(Array(pts[0...mi]), eps), r = rdp(Array(pts[mi...]), eps); return Array(l.dropLast()) + r }
        return [a, b]
    }

    // MARK: axes maths
    struct AxMap { let g: ShapeGeo
        var sx: Double { (g.xe! - g.ox!) / ((g.xmax! - g.xmin!) == 0 ? 1 : (g.xmax! - g.xmin!)) }
        var sy: Double { (g.ye! - g.oy!) / ((g.ymax! - g.ymin!) == 0 ? 1 : (g.ymax! - g.ymin!)) }
        func X(_ v: Double) -> Double { g.ox! + (v - g.xmin!) * sx }
        func Y(_ v: Double) -> Double { g.oy! + (v - g.ymin!) * sy }
    }
    static func tickVals(_ mn: Double, _ mx: Double, _ step: Double) -> [Double] {
        guard step > 0, mn.isFinite, mx.isFinite, step.isFinite, abs(mn / step) < 1e7, abs(mx / step) < 1e7 else { return [] }
        let a = Int(ceil(mn / step - 1e-9)), b = Int(floor(mx / step + 1e-9))
        guard b - a <= 400, b >= a else { return [] }
        return (a...b).map { Double($0) * step }
    }
    static func at0(_ g: ShapeGeo) -> (ya: Double, xa: Double) {
        ((g.ymin! < 0 && g.ymax! > 0) ? 0 : g.ymin!, (g.xmin! < 0 && g.xmax! > 0) ? 0 : g.xmin!)
    }
    static func normAxes(_ g: inout ShapeGeo) {
        if g.ox == nil || g.oy == nil || g.xe == nil || g.ye == nil { g.ox = g.ox ?? 0; g.oy = g.oy ?? 0; g.xe = g.xe ?? 32; g.ye = g.ye ?? -32 }
        if g.xmin == nil || g.xmax == nil || g.ymin == nil || g.ymax == nil {
            let t = 32.0
            g.xmin = 0; g.ymin = 0; g.xmax = max(1, (abs(g.xe! - g.ox!) / t).rounded()); g.ymax = max(1, (abs(g.ye! - g.oy!) / t).rounded())
            g.xstep = 1; g.ystep = 1; g.arrows = true; g.labels = true
        }
        if g.gid == nil { g.gid = UID.make() }
    }

    /// Square box (page units) for polar axes of radius r around the current centre.
    static func polarBox(_ o: ShapeGeo, _ r: Double) -> (ox: Double, xe: Double, oy: Double, ye: Double) {
        let m = AxMap(g: o), sc = min(abs(m.sx), abs(m.sy)), cx = m.X(0), cy = m.Y(0)
        let sg: Double = (o.oy! - o.ye!) >= 0 ? 1 : -1
        return (cx - r * sc, cx + r * sc, cy + r * sc * sg, cy - r * sc * sg)
    }
    static func genAxes(_ g0: ShapeGeo, _ p: Double) -> [Double] {
        var g = g0; normAxes(&g)
        let u = g.u ?? 1, tk = 2.5 / u
        var o: [Double] = []
        func M(_ x: Double, _ y: Double) { o += [x, y, -1] }
        func Lt(_ x: Double, _ y: Double) { o += [x, y, p] }
        let m = AxMap(g: g)
        if g.polar == true {
            let cx = m.X(0), cy = m.Y(0), R = g.xmax!
            M(m.X(-R), cy); Lt(m.X(R), cy); M(cx, m.Y(-R)); Lt(cx, m.Y(R))
            for v in tickVals(-R, R, shown(g.xstep ?? 1, m.sx, u)) where g.ticks != false && abs(v) > 1e-9 * R { M(m.X(v), cy - tk); Lt(m.X(v), cy + tk) }
            return o
        }
        let z = at0(g), yA = m.Y(z.ya), xA = m.X(z.xa)
        // small, light arrowheads (they used to be big enough to read as part of the drawing)
        func arrow(_ tx: Double, _ ty: Double, _ dx: Double, _ dy: Double) { let l = 5.5 / u, h = 3.2 / u, bx = tx - l * dx, by = ty - l * dy; M(bx - h * dy, by + h * dx); Lt(tx, ty); Lt(bx + h * dy, by - h * dx) }
        M(m.X(g.xmin!), yA); Lt(m.X(g.xmax!), yA); M(xA, m.Y(g.ymin!)); Lt(xA, m.Y(g.ymax!))
        if g.arrows == true {
            let sx: Double = m.sx >= 0 ? 1 : -1, sy: Double = m.sy < 0 ? -1 : 1
            arrow(m.X(g.xmax!), yA, sx, 0); arrow(xA, m.Y(g.ymax!), 0, sy)
            if g.xmin! < 0 { arrow(m.X(g.xmin!), yA, -sx, 0) }
            if g.ymin! < 0 { arrow(xA, m.Y(g.ymin!), 0, -sy) }
        }
        // (no tick under an arrowhead)
        func clear(_ at: Double, _ a: Double, _ b: Double, _ neg: Bool) -> Bool { g.arrows != true || (abs(at - b) >= 7 / u && (!neg || abs(at - a) >= 7 / u)) }
        guard g.ticks != false else { return o }
        let xs = shown(xStep(g), m.sx, u), ys = shown(g.ystep ?? 1, m.sy, u)
        for v in tickVals(g.xmin!, g.xmax!, xs) where abs(v - z.xa) > xs * 1e-6 {
            let x = m.X(v); if clear(x, m.X(g.xmin!), m.X(g.xmax!), g.xmin! < 0) { M(x, yA - tk); Lt(x, yA + tk) }
        }
        for v in tickVals(g.ymin!, g.ymax!, ys) where abs(v - z.ya) > ys * 1e-6 {
            let y = m.Y(v); if clear(y, m.Y(g.ymin!), m.Y(g.ymax!), g.ymin! < 0) { M(xA - tk, y); Lt(xA + tk, y) }
        }
        return o
    }

    /// x tick spacing: counted in π when the axis is in π.
    static func xStep(_ g: ShapeGeo) -> Double { (g.xstep ?? 1) * (g.pix == true ? .pi : 1) }
    /// A round step about a tenth of a span: 1, 2, 2.5 or 5 times a power of ten.
    static func niceStep(_ span: Double) -> Double {
        guard span.isFinite, span > 0 else { return 1 }
        let raw = span / 10, e = pow(10, floor(log10(raw))), k = raw / e
        return (k < 1.5 ? 1 : k < 2.25 ? 2 : k < 3.5 ? 2.5 : k < 7.5 ? 5 : 10) * e
    }
    /// How many steps apart things that need `size` go when one step is `gap`: every one when they fit, else every 2nd,
    /// 5th, 10th… so what's left still counts in round numbers.
    static func every(_ step: Double, gap: Double, size: Double, pi: Bool = false) -> Int {
        guard gap > 0, gap.isFinite, size.isFinite, step > 0, step.isFinite else { return 1 }
        let need = size / gap
        if need <= 1 { return 1 }
        guard need < 1e6 else { return Int(min(need, 1e9).rounded(.up)) }
        if pi { var n = 1; while Double(n) < need { n *= 2 }; return n }
        let first = Int(need.rounded(.up))
        // the next round total: 1, 2, 2.5 or 5 (and 4 when counting in 2s) times a power of ten, and a whole number of steps
        let own = step / pow(10, floor(log10(step) + 1e-9)), twos = abs(own - 2) < 1e-6 || abs(own - 4) < 1e-6
        let e0 = pow(10, floor(log10(Double(first) * step) + 1e-9))
        for e in [e0, e0 * 10, e0 * 100] {
            for l in twos ? [1, 2, 4, 5] : [1, 2, 2.5, 5] {
                let n = l * e / step, k = n.rounded()
                if k >= Double(first), abs(n - k) < 1e-6 * k { return Int(k) }
            }
        }
        return first
    }
    /// The step that's drawn: the one asked for, or a multiple of it when its ticks and grid lines would run together.
    static func shown(_ step: Double, _ scale: Double, _ u: Double) -> Double {
        guard step > 0, step.isFinite, scale != 0, scale.isFinite else { return step }
        return step * Double(every(step, gap: abs(step * scale), size: 4 / u))
    }
    /// Steps that suit the ranges: kept while they give a sensible number of ticks, else a round one (a step of 100 left
    /// over from the last graph put no ticks at all on one that goes to 10).
    static func suitSteps(_ g: inout ShapeGeo) {
        normAxes(&g)
        func suit(_ step: Double?, _ span: Double) -> Double {
            if let s = step, s > 0, s.isFinite, span / s >= 1.999, span / s <= 40 { return s }
            return niceStep(span)
        }
        if g.polar == true { g.xstep = suit(g.xstep, abs(g.xmax!) * 2); g.ystep = g.xstep; return }
        g.xstep = suit(g.xstep, (g.xmax! - g.xmin!) / (g.pix == true ? .pi : 1))
        g.ystep = suit(g.ystep, g.ymax! - g.ymin!)
    }
    /// The range (graph now `a` to `b`) that also holds points from `lo` to `hi`, in round numbers. Points a long way off
    /// (years on a graph from 0 to 10) get a range of their own instead of one stretched all the way out to them.
    static func room(_ lo: Double, _ hi: Double, in a: Double, _ b: Double) -> (Double, Double) {
        guard lo < a || hi > b else { return (a, b) }
        let span = hi - lo, far = span > 0 && max(lo - b, a - hi) > 4 * span
        let l = far ? lo : min(a, lo), h = far ? hi : max(b, hi), st = niceStep(h - l)
        return (l == a ? a : (l / st + 1e-9).rounded(.down) * st, h == b ? b : (h / st - 1e-9).rounded(.up) * st)
    }
    /// Keeps a graph inside part of its page (x from `lo` to `hi`, down to `h`): slid back in where it spills over, and
    /// shrunk in proportion when it's too big for it.
    static func fitPage(_ g: inout ShapeGeo, lo: Double, hi: Double, h: Double, pad: Double) {
        normAxes(&g)
        let x0 = min(g.ox!, g.xe!), x1 = max(g.ox!, g.xe!), y0 = min(g.oy!, g.ye!), y1 = max(g.oy!, g.ye!)
        guard x0 < lo + pad || y0 < pad || x1 > hi - pad || y1 > h - pad else { return }
        let f = min(1, (hi - lo - 2 * pad) / max(x1 - x0, 1e-6), (h - 2 * pad) / max(y1 - y0, 1e-6))
        guard f > 0, f.isFinite else { return }
        let nx = min(max(x0, lo + pad), hi - pad - (x1 - x0) * f), ny = min(max(y0, pad), h - pad - (y1 - y0) * f)
        g.ox = nx + (g.ox! - x0) * f; g.xe = nx + (g.xe! - x0) * f
        g.oy = ny + (g.oy! - y0) * f; g.ye = ny + (g.ye! - y0) * f
    }

    /// Rings and spokes behind polar axes.
    static func polarGrid(_ s: Stroke, ctx: CGContext) {
        guard var g = s.geo, g.polar == true else { return }
        normAxes(&g)
        let p = CGMutablePath(), d = polarLines(g)
        for b in d.rings { p.addEllipse(in: CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1])) }
        for l in d.spokes { p.move(to: CGPoint(x: l[0], y: l[1])); p.addLine(to: CGPoint(x: l[2], y: l[3])) }
        ctx.saveGState(); ctx.setAlpha(0.3); ctx.setLineWidth(0.8 / (g.u ?? 1)); ctx.setLineDash(phase: 0, lengths: [])
        ctx.addPath(p); ctx.strokePath(); ctx.restoreGState()
    }
    /// The boxes of the rings and the ends of the spokes.
    static func polarLines(_ g: ShapeGeo) -> (rings: [[Double]], spokes: [[Double]]) {
        let m = AxMap(g: g), cx = m.X(0), cy = m.Y(0), R = g.xmax!
        let rs = shown((g.xstep ?? 0) > 0 ? g.xstep! : R / 4, m.sx, g.u ?? 1), ts = ((g.tstep ?? 0) > 0 ? g.tstep! : 30) * .pi / 180
        var rings: [[Double]] = [], spokes: [[Double]] = []
        if g.rings != false {
            for r in tickVals(rs, R, rs) where r > 1e-9 * abs(R) { let rx = abs(m.X(r) - cx), ry = abs(m.Y(r) - cy); rings.append([cx - rx, cy - ry, cx + rx, cy + ry]) }
        }
        if g.angles != false && ts > 0.01 { var t = 0.0; while t < 2 * .pi - 1e-6 { spokes.append([cx, cy, m.X(R * cos(t)), m.Y(R * sin(t))]); t += ts } }
        return (rings, spokes)
    }
    /// A multiple of π as it's written: π/2, 3π/4, −π, and 0.1π when it isn't a simple fraction.
    static func fmtPi(_ t: Double) -> String {
        let q = t / .pi
        guard q.isFinite else { return "" }
        if abs(q) < 1e-9 { return "0" }
        for d in [1, 2, 3, 4, 5, 6, 8, 9, 10, 12, 18, 36] {
            let n = q * Double(d)
            if abs(n - n.rounded()) < 1e-6, abs(n) < 1e9 { let k = Int(n.rounded()); return (k == 1 ? "" : k == -1 ? "-" : String(k)) + "π" + (d == 1 ? "" : "/\(d)") }
        }
        return Plots.num(q) + "π"
    }
    /// A number on an axis, with as many decimals as its step needs.
    static func tickText(_ v: Double, _ step: Double) -> String {
        guard v.isFinite, step > 0, step.isFinite else { return "" }
        if abs(v) < step * 1e-6 { return "0" }
        if abs(v) >= 1e15 { return String(format: "%g", v) }
        var s = String(format: "%.\(min(12, max(0, Int((2 - log10(step)).rounded(.up)))))f", v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s
    }
    struct Label { var text: String; var x: Double; var y: Double; var size: Double; var italic = false }      // top-left corner
    /// Everything written on a graph's axes and where it goes. Numbers that would run into each other are thinned out.
    /// `measure`: a text's width and height at a size.
    static func labels(_ g0: ShapeGeo, measure: (String, Double, Bool) -> (w: Double, h: Double)) -> [Label] {
        var g = g0; normAxes(&g)
        let u = g.u ?? 1, fs = (g.fs ?? 11) / u, m = AxMap(g: g)
        var out: [Label] = []
        func size(_ t: String) -> (w: Double, h: Double) { measure(t, fs, false) }
        /// A number in the middle of the others goes in only where there's room for it.
        var taken: [(x: Double, y: Double, w: Double, h: Double)] = []
        func put(_ t: String, _ x: Double, _ y: Double, _ q: (w: Double, h: Double)) {
            guard !taken.contains(where: { x < $0.x + $0.w && $0.x < x + q.w && y < $0.y + $0.h && $0.y < y + q.h }) else { return }
            taken.append((x, y, q.w, q.h)); out.append(Label(text: t, x: x, y: y, size: fs))
        }
        if g.polar == true {
            guard g.labels == true else { return [] }
            let cx = m.X(0), cy = m.Y(0), R = g.xmax!, ts = (g.tstep ?? 0) > 0 ? g.tstep! : 30
            let st = (g.xstep ?? 0) > 0 ? g.xstep! : R / 4, wide = size(tickText(R, st)).w
            let n = every(st, gap: abs(st * m.sx), size: wide + 5 / u), big = st * Double(n)
            for v in tickVals(big, R, big) { let t = tickText(v, st), z = size(t); put(t, m.X(v) - z.w / 2, cy + 7 / u, z) }
            if g.angles != false && ts > 0.5 {
                // just past the rim, whatever size the circle is
                let rx = abs(m.X(R) - cx), ry = abs(m.Y(R) - cy), up: Double = m.sy < 0 ? -1 : 1
                var d = 0.0
                while d < 360 - 1e-6 {
                    let t = d * .pi / 180, str = g.pia == true ? fmtPi(t) : tickText(d, 1) + "°", z = size(str)
                    let ex = cos(t) * (rx + 6 / u + z.w / 2), ey = sin(t) * (ry + 4 / u + z.h / 2)
                    put(str, cx + ex - z.w / 2, cy + up * ey - z.h / 2, z)
                    d += ts
                }
            }
            return out
        }
        let z = at0(g), yA = m.Y(z.ya), xA = m.X(z.xa)
        var past = 6 / u, over = 6 / u          // the names clear the last numbers
        if g.labels == true {
            let xs = xStep(g), ys = g.ystep ?? 1
            func xt(_ v: Double) -> String { g.pix == true ? fmtPi(v) : tickText(v, xs) }
            // (the widest are at the ends, or the first ones with decimals)
            let wide = max(size(xt((g.xmin! / xs).rounded(.up) * xs)).w, size(xt((g.xmax! / xs).rounded(.down) * xs)).w, size(xt(((g.xmin! / xs).rounded(.up) + 1) * xs)).w)
            let bx = xs * Double(every(g.pix == true ? g.xstep ?? 1 : xs, gap: abs(xs * m.sx), size: wide + 6 / u, pi: g.pix == true))
            let by = ys * Double(every(ys, gap: abs(ys * m.sy), size: size("0").h * 1.1))
            let both = abs(z.xa) < 1e-9 && abs(z.ya) < 1e-9
            if both { let q = size("0"); put("0", xA - 5 / u - q.w, yA + 5 / u, q) }
            for v in tickVals(g.xmin!, g.xmax!, bx) where !(abs(v - z.xa) < xs * 1e-6 && (both || z.ya != g.ymin!)) {
                let t = xt(v), q = size(t)
                put(t, m.X(v) - q.w / 2, yA + (m.sy < 0 ? 7 / u : -7 / u - q.h), q)
                past = max(past, q.w / 2 - abs(m.X(g.xmax!) - m.X(v)) + 3 / u)
            }
            for v in tickVals(g.ymin!, g.ymax!, by) where !(abs(v - z.ya) < ys * 1e-6 && (both || z.xa != g.xmin!)) {
                let t = tickText(v, ys), q = size(t)
                put(t, xA - 7 / u - q.w, m.Y(v) - q.h / 2, q)
                over = max(over, q.h / 2 - abs(m.Y(g.ymax!) - m.Y(v)) + 1 / u)
            }
        }
        // axis names past the ends of the axes
        let ns = fs + 2 / u
        if let n = g.xname, !n.isEmpty {
            let q = measure(n, ns, true)
            // (under the end of the axis when it would run off the page)
            let x = m.sx >= 0 ? m.X(g.xmax!) + past : m.X(g.xmax!) - past - q.w, off = x + q.w > Plots.pageEdge
            out.append(Label(text: n, x: off ? max(0, Plots.pageEdge - q.w) : x, y: off ? yA + 7 / u + (g.labels == true ? fs * 1.3 : 0) : yA - q.h / 2, size: ns, italic: true))
        }
        if let n = g.yname, !n.isEmpty {
            let q = measure(n, ns, true)
            out.append(Label(text: n, x: xA - q.w / 2, y: m.sy < 0 ? m.Y(g.ymax!) - over - q.h : m.Y(g.ymax!) + over, size: ns, italic: true))
        }
        return out
    }
    static func hasLabels(_ g: ShapeGeo) -> Bool { g.labels == true || !(g.xname ?? "").isEmpty || !(g.yname ?? "").isEmpty }
    /// The room a graph's numbers and names, or a curve's equation and points, take on the page. Worked out from letter
    /// counts (a little generous), not by measuring text. Nil when there are none.
    static func labelBox(_ s: Stroke) -> [Double]? {
        guard let g = s.geo else { return nil }
        let u = g.u ?? 1
        var b = [1e9, 1e9, -1e9, -1e9]
        func add(_ x: Double, _ y: Double, _ w: Double, _ h: Double) { b = [min(b[0], x), min(b[1], y), max(b[2], x + w), max(b[3], y + h)] }
        func rough(_ t: String, _ size: Double, _ it: Bool) -> (w: Double, h: Double) { (Double(t.count) * size * 0.66, size * 1.3) }
        if s.kind == "axes", hasLabels(g), g.ox != nil, g.xmin != nil, g.xmax != nil, g.ymin != nil, g.ymax != nil {
            for l in labels(g, measure: rough) { let q = rough(l.text, l.size, l.italic); add(l.x, l.y, q.w, q.h) }
        } else if s.kind == "plot" {
            if let kp = g.kp { var i = 0; while i + 3 < kp.count { add(kp[i] - 90 / u, kp[i + 1] - 16 / u, 180 / u, 20 / u); i += 4 } }
            if let la = g.la, la.count >= 2 { let q = rough(Plots.label(g), 12 / u, true), o = Plots.labelSpot(la, w: q.w, h: q.h, u: u); add(o.x - 5 / u, o.y - 3 / u, q.w + 10 / u, q.h + 6 / u) }
        }
        return b[2] >= b[0] && b.allSatisfy({ $0.isFinite }) ? b : nil
    }
    static func axisLabels(_ s: Stroke, ctx: CGContext) {
        guard let g = s.geo, hasLabels(g) else { return }
        let col = UIColor(hex: s.color)
        func attrs(_ size: Double, _ it: Bool) -> [NSAttributedString.Key: Any] { [.font: it ? UIFont.italicSystemFont(ofSize: CGFloat(size)) : UIFont.systemFont(ofSize: CGFloat(size)), .foregroundColor: col] }
        UIGraphicsPushContext(ctx)
        let ls = labels(g) { t, size, it in let q = (t as NSString).size(withAttributes: attrs(size, it)); return (Double(q.width), Double(q.height)) }
        for l in ls { (l.text as NSString).draw(at: CGPoint(x: l.x, y: l.y), withAttributes: attrs(l.size, l.italic)) }
        UIGraphicsPopContext()
    }
    /// Faint grid lines at the ticks, inside cartesian axes.
    static func cartGrid(_ s: Stroke, ctx: CGContext) {
        guard let g = s.geo, g.polar != true else { return }
        let p = CGMutablePath()
        for l in gridLines(g) { p.move(to: CGPoint(x: l[0], y: l[1])); p.addLine(to: CGPoint(x: l[2], y: l[3])) }
        ctx.saveGState(); ctx.setAlpha(0.22); ctx.setLineWidth(0.7 / (g.u ?? 1)); ctx.setLineDash(phase: 0, lengths: [])
        ctx.addPath(p); ctx.strokePath(); ctx.restoreGState()
    }
    /// The ends of the grid lines.
    static func gridLines(_ g0: ShapeGeo) -> [[Double]] {
        var g = g0; normAxes(&g)
        let m = AxMap(g: g), u = g.u ?? 1
        return tickVals(g.xmin!, g.xmax!, shown(xStep(g), m.sx, u)).map { [m.X($0), m.Y(g.ymin!), m.X($0), m.Y(g.ymax!)] }
            + tickVals(g.ymin!, g.ymax!, shown(g.ystep ?? 1, m.sy, u)).map { [m.X(g.xmin!), m.Y($0), m.X(g.xmax!), m.Y($0)] }
    }
    /// The graph's own ticks as a grid to snap to (they count from 0, wherever the axes start).
    static func axisGrid(_ g0: ShapeGeo) -> Grid {
        var g = g0; normAxes(&g)
        let m = AxMap(g: g), u = g.u ?? 1
        return Grid(gx: max(1e-6, abs(m.sx * shown(xStep(g), m.sx, u))), gy: max(1e-6, abs(m.sy * shown(g.ystep ?? 1, m.sy, u))), ox: m.X(0), oy: m.Y(0))
    }

    // MARK: building shapes
    static func box(_ k: String, _ g: ShapeGeo) -> [Double] {
        switch k {
        case "line": return [min(g.x0!, g.x1!), min(g.y0!, g.y1!), max(g.x0!, g.x1!), max(g.y0!, g.y1!)]
        case "ellipse": return [g.cx! - g.rx!, g.cy! - g.ry!, g.cx! + g.rx!, g.cy! + g.ry!]
        case "rect": return [g.x0!, g.y0!, g.x1!, g.y1!]
        case "sine": return [min(g.x0!, g.x1!), g.c! - g.A!, max(g.x0!, g.x1!), g.c! + g.A!]
        case "axes": return [min(g.ox!, g.xe!), min(g.oy!, g.ye!), max(g.ox!, g.xe!), max(g.oy!, g.ye!)]
        default:
            if let v = g.v, !v.isEmpty { return [v.map { $0[0] }.min()!, v.map { $0[1] }.min()!, v.map { $0[0] }.max()!, v.map { $0[1] }.max()!] }
            return [0, 0, 0, 0]
        }
    }

    static func gen(_ k: String, _ g: ShapeGeo, _ p: Double) -> [Double] {
        var o: [Double] = []
        func Lt(_ x: Double, _ y: Double) { o += [x, y, p] }
        switch k {
        case "line":
            Lt(g.x0!, g.y0!); Lt(g.x1!, g.y1!)
            // an arrow (connectors): a small open head at the end
            if g.head == true {
                let L = hypot(g.x1! - g.x0!, g.y1! - g.y0!), ang = atan2(g.y1! - g.y0!, g.x1! - g.x0!), h = min(L * 0.45, g.fs ?? max(5, min(14, L * 0.2)))   // fs: head length
                o += [g.x1! - h * cos(ang - 0.45), g.y1! - h * sin(ang - 0.45), -1]
                Lt(g.x1!, g.y1!); Lt(g.x1! - h * cos(ang + 0.45), g.y1! - h * sin(ang + 0.45))
            }
        case "ellipse": guard (g.rx ?? 0).isFinite, (g.ry ?? 0).isFinite else { break }; for i in 0...96 { let t = Double(i) / 96 * 2 * .pi; Lt(g.cx! + g.rx! * cos(t), g.cy! + g.ry! * sin(t)) }
        case "rect": Lt(g.x0!, g.y0!); Lt(g.x1!, g.y0!); Lt(g.x1!, g.y1!); Lt(g.x0!, g.y1!); Lt(g.x0!, g.y0!)
        case "sine":
            guard let lam = g.lam, lam > 1, lam.isFinite, let A = g.A, A.isFinite, (g.x1! - g.x0!).isFinite else { Lt(g.x0 ?? 0, g.c ?? 0); Lt(g.x1 ?? 0, g.c ?? 0); break }
            _ = A
            let n = min(4000, max(12, Int(ceil(abs(g.x1! - g.x0!) / 2.5))))
            for i in 0...n { let x = g.x0! + (g.x1! - g.x0!) * Double(i) / Double(n); Lt(x, g.c! + (g.dir ?? 1) * g.A! * sin(2 * .pi * (x - g.xz!) / g.lam!)) }
        case "poly": for v in g.v ?? [] { Lt(v[0], v[1]) }; if g.closed == true, let f = g.v?.first { Lt(f[0], f[1]) }
        case "axes": return genAxes(g, p)
        default: break
        }
        return o
    }

    static func make(_ base: Stroke, _ k: String, _ g: ShapeGeo) -> Stroke {
        var s = base
        let p = StrokeDraw.avgP(base)
        var gg = g
        if k == "axes" { normAxes(&gg) }
        s.kind = k; s.geo = gg; s.shape = true; s.closed = false; s.pts = gen(k, gg, p)
        if s.raw == nil { s.raw = base.pts }
        if s.orig == nil { s.orig = k }
        s.dash = base.dash
        Graphite.forget(s.id)
        return s
    }

    static func withGeo(_ s: Stroke, _ g: ShapeGeo) -> Stroke {
        var n = s; n.geo = g
        if s.kind == "plot" { return n }   // curves are re-plotted from their axes by the editor
        let p = gen(s.kind ?? "", g, StrokeDraw.avgP(s))
        if !p.isEmpty { n.pts = p }
        return n
    }

    static func xf(_ k: String, _ g0: ShapeGeo, _ f: (Double, Double) -> (Double, Double), _ sc: Double) -> ShapeGeo {
        var g = g0
        switch k {
        case "line": let a = f(g.x0!, g.y0!), b = f(g.x1!, g.y1!); g.x0 = a.0; g.y0 = a.1; g.x1 = b.0; g.y1 = b.1
        case "rect": let a = f(g.x0!, g.y0!), b = f(g.x1!, g.y1!); g.x0 = min(a.0, b.0); g.y0 = min(a.1, b.1); g.x1 = max(a.0, b.0); g.y1 = max(a.1, b.1)
        case "ellipse": let a = f(g.cx!, g.cy!); g.cx = a.0; g.cy = a.1; g.rx = g.rx! * sc; g.ry = g.ry! * sc
        case "sine": let a = f(g.x0!, g.c!), b = f(g.x1!, g.c!), z = f(g.xz!, g.c!); g.x0 = a.0; g.x1 = b.0; g.xz = z.0; g.c = z.1; g.A = g.A! * sc; g.lam = g.lam! * sc
        case "axes": let o = f(g.ox!, g.oy!), xe = f(g.xe!, g.oy!), ye = f(g.ox!, g.ye!); g.ox = o.0; g.oy = o.1; g.xe = xe.0; g.ye = ye.1
        case "plot":
            // the equation and key points move with the curve while it's dragged (they're placed again after)
            if let l = g.la, l.count >= 2 { let r = f(l[0], l[1]); g.la = [r.0, r.1] + Array(l.dropFirst(2)) }
            if var kp = g.kp { var i = 0; while i + 3 < kp.count { let r = f(kp[i], kp[i + 1]); kp[i] = r.0; kp[i + 1] = r.1; i += 4 }; g.kp = kp }
        case "pts":
            if var kp = g.kp { var i = 0; while i + 1 < kp.count { let r = f(kp[i], kp[i + 1]); kp[i] = r.0; kp[i + 1] = r.1; i += 2 }; g.kp = kp }
        default: if let v = g.v { g.v = v.map { let r = f($0[0], $0[1]); return [r.0, r.1] } }
        }
        return g
    }

    // MARK: recognition (prototype `recognize`)
    static func recognize(_ P: [Double], force: Bool, ctx: Ctx, xshapes: Bool) -> (String, ShapeGeo)? {
        var pts: [(Double, Double)] = []
        var i = 0
        while i < P.count { if P[i + 2] >= 0 { pts.append((P[i], P[i + 1])) }; i += 3 }
        let n = pts.count
        guard n >= 4 else { return nil }
        var L = 0.0
        for j in 1..<n { L += hypot(pts[j].0 - pts[j - 1].0, pts[j].1 - pts[j - 1].1) }
        let small = 1 / max(1, ctx.unit)         // the smallest sizes below are for a normal page
        guard L >= 20 * small else { return nil }
        let a = pts[0], b = pts[n - 1], D = hypot(b.0 - a.0, b.1 - a.1), gr = ctx.gr
        let xs = pts.map(\.0), ys = pts.map(\.1)
        let mnx = xs.min()!, mxx = xs.max()!, mny = ys.min()!, mxy = ys.max()!
        let bw = mxx - mnx, bh = mxy - mny, diag = max(hypot(bw, bh), small), cx = mnx + bw / 2, cy = mny + bh / 2, rx = max(bw / 2, small), ry = max(bh / 2, small)
        let closed = D < 0.3 * diag, straight = D / L > 0.92
        // inside polar axes, strokes become r(θ) curves
        if var ax = ctx.axes?.geo, ax.polar == true {
            normAxes(&ax)
            if let fp = Plots.fitPolar(pts, axes: ax), fp.e < 0.06 || force {
                var g = ShapeGeo(); g.tpl = fp.tpl; g.a = (fp.a * 100).rounded() / 100; g.b = fp.b; g.gid = ax.gid; g.polar = true; g.t0 = fp.t0; g.t1 = fp.t1
                return ("plot", g)
            }
        }
        // inside a graph, open strokes that read left to right become plotted functions
        if let ax = ctx.axes?.geo, ax.polar != true, !closed, !(straight && abs(b.0 - a.0) < 0.2 * abs(b.1 - a.1)),
           let g = Plots.fit(pts, axes: ax, force: force, straight: straight, gridsnap: !ctx.free && ctx.gr != nil) {
            return ("plot", g)
        }
        struct C { var k: String; var e: Double; var ok: Bool; var fok: Bool; var g: ShapeGeo? = nil }
        var cs: [C] = []
        do {
            var m = 0.0
            let dx = b.0 - a.0, dy = b.1 - a.1, LL = D > 0 ? D : 1
            for p in pts { m = max(m, abs(dy * p.0 - dx * p.1 + b.0 * a.1 - b.1 * a.0) / LL) }
            let e = m / LL
            cs.append(C(k: "line", e: e, ok: e < 0.07 && D / L > 0.85, fok: D > 12 * small))
        }
        do {
            var bins = [Int](repeating: 0, count: 16), s = 0.0
            for (x, y) in pts {
                let u = (x - cx) / rx, v = (y - cy) / ry
                s += abs(hypot(u, v) - 1)
                let ang = atan2(v, u)
                if ang.isFinite { bins[max(0, Int((ang + .pi) / (2 * .pi) * 16)) % 16] = 1 }
            }
            let cov = Double(bins.reduce(0, +)) / 16, e = s / Double(n)
            cs.append(C(k: "ellipse", e: e, ok: e < 0.14 && cov >= 0.9 && (closed || cov == 1), fok: cov >= 0.6))
        }
        do {
            let m = max(min(bw, bh), small)
            var sides = [0, 0, 0, 0], s = 0.0
            for (x, y) in pts {
                let d = [x - mnx, mxx - x, y - mny, mxy - y]
                let j = d.firstIndex(of: d.min()!)!
                sides[j] += 1; s += d[j]
            }
            var cm = 0.0
            for q in [(mnx, mny), (mxx, mny), (mxx, mxy), (mnx, mxy)] {
                var md = 1e9
                for (x, y) in pts { md = min(md, hypot(x - q.0, y - q.1)) }
                cm = max(cm, md / m)
            }
            let e = s / Double(n) / m, all = sides.allSatisfy { Double($0) > Double(n) * 0.06 }
            cs.append(C(k: "rect", e: e * 1.5, ok: e < 0.08 && all && cm < 0.16 && closed, fok: all && cm < 0.32))
        }
        if !closed && bw > 1.1 * bh {
            let sgn: Double = b.0 - a.0 >= 0 ? 1 : -1
            var mono = 0
            for j in 1..<n where (pts[j].0 - pts[j - 1].0) * sgn > 0 { mono += 1 }
            if Double(mono) / Double(n - 1) > 0.8 {
                let c = ys.reduce(0, +) / Double(n), sorted = ys.sorted()
                let A = (sorted[Int(Double(n) * 0.92)] - sorted[Int(Double(n) * 0.08)]) / 2
                var cr: [Double] = []
                for j in 1..<n {
                    let s0 = pts[j - 1].1 - c, s1 = pts[j].1 - c
                    if s0 == 0 || (s0 > 0) != (s1 > 0) { let t = s0 / ((s0 - s1) == 0 ? 1 : (s0 - s1)); cr.append(pts[j - 1].0 + (pts[j].0 - pts[j - 1].0) * t) }
                }
                if cr.count >= 2 && A > 4 * small && 2 * abs(cr[cr.count - 1] - cr[0]) / Double(cr.count - 1) > 4 * small {
                    let lam = 2 * abs(cr[cr.count - 1] - cr[0]) / Double(cr.count - 1), xz = cr[0]
                    let ia = pts.firstIndex { abs($0.0 - xz) > lam / 4 }
                    let dir: Double = ia != nil && pts[ia!].1 > c ? 1 : -1
                    var s = 0.0
                    for (x, y) in pts { s += abs(y - (c + dir * A * sin(2 * .pi * (x - xz) / lam))) }
                    let e = s / Double(n) / A
                    var g = ShapeGeo(); g.x0 = a.0; g.x1 = b.0; g.c = gr != nil ? snapG(0, c, gr).1 : c; g.A = A; g.lam = lam; g.xz = xz; g.dir = dir
                    cs.append(C(k: "sine", e: e * 0.3, ok: e < 0.42 && (cr.count >= 3 || (cr.count >= 2 && e < 0.25)), fok: true, g: g))
                }
            }
        }
        if !closed && ctx.axes == nil {
            let v = rdp(pts, diag * 0.08)
            if v.count == 3 {
                let p0 = v[0], p1 = v[1], p2 = v[2]
                let a1 = atan2(p0.1 - p1.1, p0.0 - p1.0), a2 = atan2(p2.1 - p1.1, p2.0 - p1.0)
                var ang = abs(a1 - a2) * 180 / .pi; if ang > 180 { ang = 360 - ang }
                func axl(_ p: (Double, Double), _ q: (Double, Double)) -> Bool { let t = abs(atan2(q.1 - p.1, q.0 - p.0) * 180 / .pi).truncatingRemainder(dividingBy: 90); return t < 14 || t > 76 }
                if ang > 72 && ang < 108 && axl(p0, p1) && axl(p1, p2) && !ctx.graphs {
                    // graphs turned off: just two straight lines meeting square
                    let vert = abs(p0.0 - p1.0) < abs(p0.1 - p1.1) ? p0 : p2, hor = (vert == p0) ? p2 : p0, pg = ctx.paperGrid
                    let o = snapG(p1.0, p1.1, pg), xe = snapG(hor.0, o.1, pg).0, ye = snapG(o.0, vert.1, pg).1
                    var g = ShapeGeo(); g.v = [[o.0, ye], [o.0, o.1], [xe, o.1]]; g.closed = false
                    return ("poly", g)
                }
                if ang > 72 && ang < 108 && axl(p0, p1) && axl(p1, p2) {
                    let vert = abs(p0.0 - p1.0) < abs(p0.1 - p1.1) ? p0 : p2, hor = (vert == p0) ? p2 : p0, pg = ctx.paperGrid
                    let o = snapG(p1.0, p1.1, pg), xe = snapG(hor.0, o.1, pg).0, ye = snapG(o.0, vert.1, pg).1
                    let t = pg?.gx ?? 32 / ctx.unit
                    var g = ShapeGeo(); g.ox = o.0; g.oy = o.1; g.xe = xe; g.ye = ye; g.xmin = 0; g.ymin = 0
                    g.xmax = max(1, (abs(xe - o.0) / t).rounded()); g.ymax = max(1, (abs(ye - o.1) / t).rounded()); g.xstep = 1; g.ystep = 1
                    g.arrows = true; g.labels = true; g.gid = UID.make()
                    return ("axes", g)
                }
            }
        }
        if xshapes {
            let v = rdp(pts, diag * 0.07)
            var w = closed ? Array(v.dropLast()) : v
            if closed {
                for _ in 0..<2 where w.count > 3 {
                    w = w.enumerated().filter { i, p in
                        let q = w[(i - 1 + w.count) % w.count], r = w[(i + 1) % w.count]
                        var ang = abs(atan2(q.1 - p.1, q.0 - p.0) - atan2(r.1 - p.1, r.0 - p.0)) * 180 / .pi; if ang > 180 { ang = 360 - ang }
                        return ang < 155
                    }.map(\.1)
                }
            }
            if w.count >= 3 && w.count <= 6 {
                var s = 0.0
                for p in pts {
                    var md = 1e9
                    for i in 0..<(w.count - (closed ? 0 : 1)) {
                        let q = w[i], r = w[(i + 1) % w.count], dx = r.0 - q.0, dy = r.1 - q.1, LL = max(dx * dx + dy * dy, 1e-9)
                        let t = Geo.clamp(((p.0 - q.0) * dx + (p.1 - q.1) * dy) / LL, 0, 1)
                        md = min(md, hypot(q.0 + t * dx - p.0, q.1 + t * dy - p.1))
                    }
                    s += md
                }
                let e = s / Double(n) / diag
                var g = ShapeGeo(); g.v = w.map { let q = snapG($0.0, $0.1, gr); return [q.0, q.1] }; g.closed = closed
                cs.append(C(k: "poly", e: e * 4, ok: e < 0.04, fok: true, g: g))
            }
        }
        var pick = cs.filter(\.ok).sorted { $0.e < $1.e }.first
        if pick == nil && force { pick = cs.filter(\.fok).sorted { $0.e < $1.e }.first }
        guard let pk = pick else { return nil }
        switch pk.k {
        case "line": return ("line", fitLine(a, b, gr, free: false))
        case "ellipse":
            var r1 = rx, r2 = ry, ratio = false
            if abs(rx - ry) / max(rx, ry) < 0.16 { r1 = (rx + ry) / 2; r2 = r1; ratio = true }
            let c = snapG(cx, cy, gr)
            var g = ShapeGeo(); g.cx = c.0; g.cy = c.1; g.rx = r1; g.ry = r2; g.ratio = ratio
            return ("ellipse", g)
        case "rect":
            var p0 = snapG(mnx, mny, gr), p1 = snapG(mxx, mxy, gr), ratio = false
            if abs(bw - bh) / max(bw, bh) < 0.14 { let sd = max(p1.0 - p0.0, p1.1 - p0.1); p1 = (p0.0 + sd, p0.1 + sd); ratio = true }
            _ = p0
            var g = ShapeGeo(); g.x0 = p0.0; g.y0 = p0.1; g.x1 = p1.0; g.y1 = p1.1; g.ratio = ratio
            return ("rect", g)
        default: return pk.g.map { (pk.k, $0) }
        }
    }

    // MARK: handles (positions in page units, plus an outward direction so they sit off the shape)
    static func handles(_ k: String, _ g: ShapeGeo) -> [(String, Double, Double, Double, Double)] {
        func U(_ x: Double, _ y: Double) -> (Double, Double) { let L = max(hypot(x, y), 1e-9); return (x / L, y / L) }
        switch k {
        case "line": return [("a", g.x0!, g.y0!, 0, 0), ("b", g.x1!, g.y1!, 0, 0), ("m", (g.x0! + g.x1!) / 2, (g.y0! + g.y1!) / 2, 0, 0)]
        case "plot": return []
        case "axes" where g.polar == true:
            let m = AxMap(g: g), cx = m.X(0), cy = m.Y(0)
            return [("o", cx, cy, -0.7071, 0.7071), ("x", m.X(g.xmax!), cy, 1, 0)]
        case "axes":
            let m = AxMap(g: g), z = at0(g), xA = m.X(z.xa), yA = m.Y(z.ya)
            let sx: Double = g.xe! >= g.ox! ? 1 : -1, sy: Double = g.ye! >= g.oy! ? 1 : -1, o = U(-sx, -sy)
            var h = [("o", xA, yA, o.0, o.1), ("x", g.xe!, yA, sx, 0.0), ("y", xA, g.ye!, 0.0, sy)]
            if g.xmin! < 0 { h.append(("xn", g.ox!, yA, -sx, 0)) }
            if g.ymin! < 0 { h.append(("yn", xA, g.oy!, 0, -sy)) }
            return h
        case "poly":
            let v = g.v ?? [], cx = v.map { $0[0] }.reduce(0, +) / Double(max(v.count, 1)), cy = v.map { $0[1] }.reduce(0, +) / Double(max(v.count, 1))
            return v.enumerated().map { j, p in let u = U(p[0] - cx, p[1] - cy); return ("v\(j)", p[0], p[1], u.0, u.1) } + [("m", cx, cy, 0, 0)]
        default:
            // on the shape's box: four corners, four edge midpoints (resize one direction), and the move handle in the middle
            let b = box(k, g), mx = (b[0] + b[2]) / 2, my = (b[1] + b[3]) / 2
            return [("tl", b[0], b[1], 0, 0), ("t", mx, b[1], 0, 0), ("tr", b[2], b[1], 0, 0), ("r", b[2], my, 0, 0),
                    ("br", b[2], b[3], 0, 0), ("b", mx, b[3], 0, 0), ("bl", b[0], b[3], 0, 0), ("l", b[0], my, 0, 0), ("m", mx, my, 0, 0)]
        }
    }

    /// While dragging, the editor can supply its own snapping (pull-away release).
    nonisolated(unsafe) static var snapper: ((Double, Double, Grid) -> (Double, Double))?
    static func moveHandle(_ s: Stroke, _ h: String, _ x0: Double, _ y0: Double, gr: Grid?) -> ShapeGeo {
        guard let k = s.kind, let g = s.geo else { return s.geo ?? ShapeGeo() }
        let free = g.free == true
        let (x, y) = free || gr == nil ? (x0, y0) : (snapper?(x0, y0, gr!) ?? snapG(x0, y0, gr))
        var n = g
        switch k {
        case "line":
            // only the end being dragged moves (it turned to a straight angle by moving the other one, which crept along)
            let far = h == "a" ? (g.x1!, g.y1!) : (g.x0!, g.y0!)
            let e = free ? (x, y) : snapAng(far.0, far.1, x, y), q = e.0 == x && e.1 == y ? e : snapG(e.0, e.1, gr)
            if h == "a" { n.x0 = q.0; n.y0 = q.1 } else { n.x1 = q.0; n.y1 = q.1 }
            return n
        case "axes" where g.polar == true && h == "x":
            let m = AxMap(g: g), cx = m.X(0), cy = m.Y(0), Rp = max(20 / (g.u ?? 1), abs(x - cx)), sg: Double = (g.oy! - g.ye!) >= 0 ? 1 : -1
            n.ox = cx - Rp; n.xe = cx + Rp; n.oy = cy + Rp * sg; n.ye = cy - Rp * sg
            return n
        case "axes":
            if h == "o" { let m = AxMap(g: g), z = at0(g), dx = x - m.X(z.xa), dy = y - m.Y(z.ya); n.ox! += dx; n.xe! += dx; n.oy! += dy; n.ye! += dy }
            else {
                // never through the other end (the graph used to flip over) or down to nothing
                let least = 24 / (g.u ?? 1), sx: Double = g.xe! >= g.ox! ? 1 : -1, sy: Double = g.ye! >= g.oy! ? 1 : -1
                switch h {
                case "x": n.xe = g.ox! + sx * max(least, sx * (x - g.ox!))
                case "xn": n.ox = g.xe! - sx * max(least, sx * (g.xe! - x))
                case "y": n.ye = g.oy! + sy * max(least, sy * (y - g.oy!))
                case "yn": n.oy = g.ye! - sy * max(least, sy * (g.ye! - y))
                default: break
                }
            }
            return n
        case "poly":
            if var v = g.v, let j = Int(h.dropFirst()), j < v.count { v[j] = [x, y]; n.v = v }
            return n
        default:
            let b = box(k, g)
            var nx0 = b[0], nx1 = b[2], ny0 = b[1], ny1 = b[3]
            if ["t", "b", "l", "r"].contains(h) {
                // edge handles: one direction only (with the ratio lock, the other follows around the centre)
                switch h {
                case "t": ny0 = min(y, b[3] - 2)
                case "b": ny1 = max(y, b[1] + 2)
                case "l": nx0 = min(x, b[2] - 2)
                default: nx1 = max(x, b[0] + 2)
                }
                if g.ratio == true {
                    let cx = (b[0] + b[2]) / 2, cy = (b[1] + b[3]) / 2
                    if h == "t" || h == "b" { let s = (ny1 - ny0) / max(b[3] - b[1], 1); let w = (b[2] - b[0]) * s / 2; nx0 = cx - w; nx1 = cx + w }
                    else { let s = (nx1 - nx0) / max(b[2] - b[0], 1); let hh = (b[3] - b[1]) * s / 2; ny0 = cy - hh; ny1 = cy + hh }
                }
            } else {
                let opp: (Double, Double) = h == "tl" ? (b[2], b[3]) : h == "tr" ? (b[0], b[3]) : h == "br" ? (b[0], b[1]) : (b[2], b[1])
                nx0 = min(x, opp.0); nx1 = max(x, opp.0); ny0 = min(y, opp.1); ny1 = max(y, opp.1)
                if g.ratio == true {
                    let sd = max(nx1 - nx0, ny1 - ny0)
                    if x < opp.0 { nx0 = nx1 - sd } else { nx1 = nx0 + sd }
                    if y < opp.1 { ny0 = ny1 - sd } else { ny1 = ny0 + sd }
                }
            }
            if k == "rect" { n.x0 = nx0; n.y0 = ny0; n.x1 = nx1; n.y1 = ny1 }
            else if k == "ellipse" { n.cx = (nx0 + nx1) / 2; n.cy = (ny0 + ny1) / 2; n.rx = max((nx1 - nx0) / 2, 2); n.ry = max((ny1 - ny0) / 2, 2) }
            else if k == "sine" {
                let ow = (g.x1! - g.x0!) == 0 ? 1 : (g.x1! - g.x0!)
                let nw = (g.x1! >= g.x0! ? nx1 - nx0 : nx0 - nx1)
                let sc = abs((nw == 0 ? 1 : nw) / ow), sx0 = g.x1! >= g.x0! ? nx0 : nx1
                n.x0 = sx0; n.x1 = g.x1! >= g.x0! ? nx1 : nx0; n.c = (ny0 + ny1) / 2; n.A = max((ny1 - ny0) / 2, 2); n.lam = g.lam! * sc; n.xz = sx0 + (g.xz! - g.x0!) * sc
            }
            return n
        }
    }

    /// "Keep proportions": an ellipse becomes a circle (same centre), a rectangle a square (same top-left corner).
    static func square(_ k: String, _ g: inout ShapeGeo) {
        if k == "ellipse", let a = g.rx, let b = g.ry { let r = max(a, b); g.rx = r; g.ry = r }
        else if k == "rect", let x0 = g.x0, let y0 = g.y0, let x1 = g.x1, let y1 = g.y1 { let sd = max(x1 - x0, y1 - y0); g.x1 = x0 + sd; g.y1 = y0 + sd }
    }
    static func convert(_ s: Stroke, to: String) -> Stroke {
        let b = Geo.bb(s), h = s.w / 2
        let x0 = b[0] + h, y0 = b[1] + h, x1 = b[2] - h, y1 = b[3] - h, cx = (x0 + x1) / 2, cy = (y0 + y1) / 2
        let free = s.geo?.free
        if to == "free" {
            var r = s; r.pts = s.raw ?? s.pts; r.kind = nil; r.geo = nil; r.shape = nil; r.closed = nil; r.raw = nil
            return r
        }
        var g = ShapeGeo(), k = to
        switch to {
        case "ellipse": g.cx = cx; g.cy = cy; g.rx = max((x1 - x0) / 2, 2); g.ry = max((y1 - y0) / 2, 2); g.ratio = false
        case "rect": g.x0 = x0; g.y0 = y0; g.x1 = x1; g.y1 = y1; g.ratio = false
        case "line":
            if s.kind == "line", let og = s.geo { g = og } else { let P = s.raw ?? s.pts; g.x0 = P[0]; g.y0 = P[1]; g.x1 = P[P.count - 3]; g.y1 = P[P.count - 2] }
        case "tri": k = "poly"; g.v = [[cx, y0], [x1, y1], [x0, y1]]; g.closed = true
        case "sine": g.x0 = x0; g.x1 = x1; g.c = cy; g.A = max((y1 - y0) / 2, 8); g.lam = max((x1 - x0) / 2, 24); g.xz = x0; g.dir = 1
        default: break
        }
        g.free = free
        var base = s
        if base.raw == nil { base.raw = s.pts }
        return make(base, k, g)
    }
}

/// Extra drawing for snapped shapes: graph axis numbers.
enum ShapeDraw {
    static func underlay(_ s: Stroke, ctx: CGContext) {
        guard s.kind == "axes" else { return }
        if s.geo?.polar == true { Shapes.polarGrid(s, ctx: ctx) } else if s.geo?.grid == true { Shapes.cartGrid(s, ctx: ctx) }
    }
    static func overlay(_ s: Stroke, ctx: CGContext) {
        if s.kind == "axes" { Shapes.axisLabels(s, ctx: ctx) }
        else if s.kind == "plot" { Plots.drawMarks(s, ctx: ctx) }
        else if s.kind == "pts" { Plots.drawResiduals(s, ctx: ctx) }
    }
}
