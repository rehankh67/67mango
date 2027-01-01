import UIKit

/// Curves inside graph axes: fitting a drawn curve to a function, plotting, and the equation parser.
enum Plots {
    /// A point close to a tick, or half-way between two, goes onto it.
    static func nearTick(_ v: Double, _ step: Double) -> Double { let h = step / 2, r = (v / h).rounded() * h; return abs(r - v) < h * 0.2 ? r : (v * 1000).rounded() / 1000 }
    typealias F = (Double) -> Double

    /// A small expression parser: + − × ÷ ^, implicit multiplication, sin cos tan (and asin acos atan) exp ln log
    /// sqrt abs, pi, e, x. With `deg`, trig functions take degrees and the inverse ones give degrees.
    static func parse(_ src: String, deg: Bool = false) -> F? {
        var s = src.replacingOccurrences(of: " ", with: "").lowercased()
        if s.hasPrefix("y=") { s.removeFirst(2) }
        s = s.replacingOccurrences(of: "·", with: "*").replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "²", with: "^2").replacingOccurrences(of: "³", with: "^3").replacingOccurrences(of: "π", with: "pi")
            .replacingOccurrences(of: "theta", with: "x").replacingOccurrences(of: "θ", with: "x")
        let c = Array(s)
        guard !c.isEmpty else { return nil }
        var i = 0
        struct Bad: Error {}
        func eat(_ ch: Character) -> Bool { if i < c.count && c[i] == ch { i += 1; return true }; return false }
        func expr() throws -> F {
            var v = try term()
            while true {
                if eat("+") { let a = v, b = try term(); v = { a($0) + b($0) } }
                else if eat("-") { let a = v, b = try term(); v = { a($0) - b($0) } }
                else { return v }
            }
        }
        func term() throws -> F {
            var v = try unary()
            while true {
                if eat("*") { let a = v, b = try unary(); v = { a($0) * b($0) } }
                else if eat("/") { let a = v, b = try unary(); v = { a($0) / b($0) } }
                else if i < c.count, c[i].isLetter || c[i].isNumber || c[i] == "." || c[i] == "(" { let a = v, b = try power(); v = { a($0) * b($0) } }
                else { return v }
            }
        }
        func unary() throws -> F {
            if eat("-") { let a = try unary(); return { -a($0) } }
            if eat("+") { return try unary() }
            return try power()
        }
        func power() throws -> F {
            let b = try atom()
            if eat("^") { let e = try unary(); return { pow(b($0), e($0)) } }
            return b
        }
        func atom() throws -> F {
            if eat("(") { let v = try expr(); guard eat(")") else { throw Bad() }; return v }
            var j = i
            while j < c.count, c[j].isNumber || c[j] == "." { j += 1 }
            if j > i, let n = Double(String(c[i..<j])) { i = j; return { _ in n } }
            let rest = String(c[i...])
            let k = deg ? Double.pi / 180 : 1
            for w in ["asin", "acos", "atan", "arcsin", "arccos", "arctan", "sqrt", "sin", "cos", "tan", "exp", "abs", "ln", "log", "pi", "x", "e"] where rest.hasPrefix(w) {
                i += w.count
                switch w {
                case "x": return { $0 }
                case "pi": return { _ in .pi }
                case "e": return { _ in M_E }
                default:
                    let a = try power()
                    let f: F
                    switch w {
                    case "sqrt": f = { sqrt($0) }
                    case "sin": f = { sin($0 * k) }
                    case "cos": f = { cos($0 * k) }
                    case "tan": f = { tan($0 * k) }
                    case "asin", "arcsin": f = { asin($0) / k }
                    case "acos", "arccos": f = { acos($0) / k }
                    case "atan", "arctan": f = { atan($0) / k }
                    case "exp": f = { exp($0) }
                    case "abs": f = { abs($0) }
                    case "ln": f = { log($0) }
                    default: f = { log10($0) }
                    }
                    return { f(a($0)) }
                }
            }
            throw Bad()
        }
        do { let v = try expr(); guard i == c.count else { return nil }; _ = v(1); return v } catch { return nil }
    }

    static func fn(_ g: ShapeGeo) -> F {
        let a = g.a ?? 0, b = g.b ?? 0, c = g.c ?? 0, d = g.d ?? 0
        switch g.tpl {
        case "lin": return { a * $0 + b }
        case "quad": return { a * $0 * $0 + b * $0 + c }
        case "sin": return { a * sin(b * $0 + c) + d }
        case "cos": return { a * cos(b * $0 + c) + d }
        case "exp": return { a * exp(b * $0) + c }
        case "pcirc": return { _ in a }
        case "rose": return { a * cos(b * $0) }
        case "card": return { a * (1 + cos($0)) }
        case "spiral": return { a * $0 }
        default: return parse(g.expr ?? "", deg: g.deg == true) ?? { _ in .nan }
        }
    }

    static func text(_ g: ShapeGeo) -> String {
        func f(_ v: Double?) -> String { let n = ((v ?? 0) * 100).rounded() / 100; guard n.isFinite else { return "?" }; return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n) }
        func sg(_ v: Double?) -> String { let n = ((v ?? 0) * 100).rounded() / 100; return (n < 0 ? " − " : " + ") + f(abs(n)) }
        switch g.tpl {
        case "lin": return "\(f(g.a))x\(sg(g.b))"
        case "quad": return "\(f(g.a))x²\(sg(g.b))x\(sg(g.c))"
        case "sin": return "\(f(g.a))·sin(\(f(g.b))x\(sg(g.c)))\(sg(g.d))"
        case "cos": return "\(f(g.a))·cos(\(f(g.b))x\(sg(g.c)))\(sg(g.d))"
        case "exp": return "\(f(g.a))·e^(\(f(g.b))x)\(sg(g.c))"
        case "pcirc": return f(g.a)
        case "rose": return "\(f(g.a))·cos(\(f(g.b))θ)"
        case "card": return "\(f(g.a))(1 + cos θ)"
        case "spiral": return "\(f(g.a))θ"
        default: return g.expr ?? ""
        }
    }

    static func gen(_ g: ShapeGeo, _ A0: ShapeGeo, _ p: Double) -> [Double] {
        var A = A0; Shapes.normAxes(&A)
        if g.polar == true {
            let m = Shapes.AxMap(g: A), f = fn(g), RR = abs(A.xmax!) * 1.02, N = 480
            let t0 = g.t0 ?? 0, t1 = g.t1 ?? 2 * .pi
            guard t0.isFinite, t1.isFinite, abs(t1 - t0) < 400 else { return [m.X(0), m.Y(0), p] }
            var o: [Double] = [], pen = false
            for k in 0...N {
                let t = t0 + (t1 - t0) * Double(k) / Double(N), r = f(t)
                if !r.isFinite || abs(r) > RR { pen = false; continue }
                o += [m.X(r * cos(t)), m.Y(r * sin(t)), pen ? p : -1]; pen = true
            }
            if !o.isEmpty { o[2] = p }
            return o.isEmpty ? [m.X(0), m.Y(0), p] : o
        }
        guard A.xmax! > A.xmin!, A.ymax! > A.ymin! else { return [A.ox ?? 0, A.oy ?? 0, p] }
        // The curve ends exactly at the graph's edges (each step that crosses one is cut where it crosses, instead
        // of the curve stopping a step short), and never draws a line through an asymptote (tan, 1/x): a step whose
        // middle isn't anywhere near its ends jumped across one.
        let m = Shapes.AxMap(g: A), f = fn(g), lo = A.ymin!, hi = A.ymax!, R = hi - lo, N = 400
        var o: [Double] = [], pen = false
        func put(_ X: Double, _ Y: Double) { o += [m.X(X), m.Y(Y), pen ? p : -1]; pen = true }
        let x0 = max(min(g.x0 ?? A.xmin!, g.x1 ?? A.xmax!), A.xmin!), x1 = min(max(g.x0 ?? A.xmin!, g.x1 ?? A.xmax!), A.xmax!)
        var pX = x0, pY = f(x0)
        if pY.isFinite && pY >= lo && pY <= hi { put(pX, pY) }
        for k in 1...N {
            let X = x0 + (x1 - x0) * Double(k) / Double(N), Y = f(X)
            defer { pX = X; pY = Y }
            guard pY.isFinite, Y.isFinite else { pen = false; continue }
            let mY = f((pX + X) / 2), tol = R * 0.6
            if !mY.isFinite || mY > max(pY, Y) + tol || mY < min(pY, Y) - tol { pen = false; continue }
            // the part of this step inside the band lo…hi
            let dy = Y - pY
            var t0 = 0.0, t1 = 1.0
            if dy == 0 { if pY < lo || pY > hi { pen = false; continue } }
            else {
                let ta = (lo - pY) / dy, tb = (hi - pY) / dy
                t0 = max(0, min(ta, tb)); t1 = min(1, max(ta, tb))
                if t0 > t1 { pen = false; continue }
            }
            if t0 > 0 || !pen { pen = false; put(pX + (X - pX) * t0, pY + dy * t0) }
            put(pX + (X - pX) * t1, pY + dy * t1)
            if t1 < 1 { pen = false }
        }
        if !o.isEmpty { o[2] = p }
        return o.isEmpty ? [m.X(x0), m.Y(A.ymin!), p] : o
    }

    /// A curve plotted on its axes: its points, plus where its equation and key points go when those are shown.
    /// Every place that re-plots a curve goes through here.
    static func place(_ s: Stroke, on A0: ShapeGeo) -> Stroke {
        guard var g = s.geo else { return s }
        var A = A0; Shapes.normAxes(&A)
        var n = s
        n.pts = gen(g, A, StrokeDraw.avgP(s))
        if g.keyPts == true && g.polar != true {
            let m = Shapes.AxMap(g: A)
            g.kp = keyPoints(g, A).flatMap { [m.X($0.0), m.Y($0.1), $0.0, $0.1] }
        } else { g.kp = nil }
        let c = n.pts.count / 3
        // the equation rides the curve's right-hand end; where the curve runs off the top or bottom of the graph
        // the label pins to that spot with ↑ or ↓ (third number: 1 up, -1 down, 0 neither)
        if g.eqLabel == true, c >= 2 {
            let k = (c - 1) * 3, x = n.pts[k], y = n.pts[k + 1]
            var edge = 0.0
            if g.polar != true {
                let m = Shapes.AxMap(g: A), top = m.Y(A.ymax!), bot = m.Y(A.ymin!), right = m.X(A.xmax!)
                let atRight = abs(x - right) < 0.75
                if !atRight && abs(y - top) < 0.75 { edge = top < bot ? 1 : -1 }
                else if !atRight && abs(y - bot) < 0.75 { edge = top < bot ? -1 : 1 }
            }
            g.la = [x, y, edge]
        } else { g.la = nil }
        n.geo = g
        return n
    }

    /// A shaded area of a graph: the region enclosed around its seed point (graph units, in geo x0/y0) by the
    /// graph's curves, its x axis and its edges, worked out again whenever the graph or a curve changes.
    /// Column by column from the seed, left and right: each column's stretch lies between the same two boundaries
    /// as the last one (or the part of it nearest the last one, when another curve comes between them), and the
    /// area ends where those two boundaries meet or a bounding curve ends.
    static func placeFill(_ s: Stroke, on A0: ShapeGeo, curves: [Stroke]) -> Stroke {
        guard let g = s.geo, let sx = g.x0, let sy = g.y0 else { return s }
        var A = A0; Shapes.normAxes(&A)
        guard A.polar != true, A.xmax! > A.xmin!, A.ymax! > A.ymin! else { return s }
        let m = Shapes.AxMap(g: A), lo = A.ymin!, hi = A.ymax!, x0 = A.xmin!, x1 = A.xmax!, N = 300, eps = (hi - lo) * 1e-3
        let ya = Shapes.at0(A).ya
        let fs: [(F, Double, Double)] = curves.compactMap { c in
            guard let cg = c.geo, cg.polar != true else { return nil }
            return (fn(cg), min(cg.x0 ?? x0, cg.x1 ?? x1), max(cg.x0 ?? x0, cg.x1 ?? x1))
        }
        // boundaries at one x: the edges (-1 bottom, -2 top), the x axis (-3) and each curve there (its index)
        func bounds(_ X: Double) -> [(id: Int, y: Double)] {
            var v: [(id: Int, y: Double)] = [(-1, lo), (-2, hi)]
            if ya > lo && ya < hi { v.append((-3, ya)) }
            for (k, c) in fs.enumerated() where X >= c.1 - 1e-9 && X <= c.2 + 1e-9 {
                let y = c.0(X); if y.isFinite { v.append((k, min(hi, max(lo, y)))) }
            }
            return v.sorted { $0.y < $1.y }
        }
        func pick(_ v: [(id: Int, y: Double)], near y: Double) -> (Int, Int, Double, Double)? {
            var best: (Int, Int, Double, Double)?, bd = Double.infinity
            for k in 0..<max(0, v.count - 1) where v[k + 1].y - v[k].y > eps {
                let a = v[k].y, b = v[k + 1].y, d = y < a ? a - y : y > b ? y - b : 0
                if d < bd { bd = d; best = (v[k].id, v[k + 1].id, a, b) }
            }
            return best
        }
        func step(_ X: Double, _ p: (Int, Int, Double, Double)) -> (Int, Int, Double, Double)? {
            let v = bounds(X)
            guard let yb = v.first(where: { $0.id == p.0 })?.y, let yt = v.first(where: { $0.id == p.1 })?.y, yt - yb > eps else { return nil }
            let inside = v.filter { $0.y >= yb && $0.y <= yt && $0.id != p.0 && $0.id != p.1 }
            if inside.isEmpty { return (p.0, p.1, yb, yt) }
            return pick([(p.0, yb)] + inside + [(p.1, yt)], near: (p.2 + p.3) / 2)
        }
        let dx = (x1 - x0) / Double(N)
        let k0 = min(N, max(0, Int(((sx - x0) / dx).rounded())))
        guard let start = pick(bounds(x0 + Double(k0) * dx), near: sy) else { return s }
        var cols: [(Double, Double, Double)] = [(x0 + Double(k0) * dx, start.2, start.3)]
        var p = start, k = k0 - 1
        while k >= 0, let q = step(x0 + Double(k) * dx, p) { cols.insert((x0 + Double(k) * dx, q.2, q.3), at: 0); p = q; k -= 1 }
        p = start; k = k0 + 1
        while k <= N, let q = step(x0 + Double(k) * dx, p) { cols.append((x0 + Double(k) * dx, q.2, q.3)); p = q; k += 1 }
        var pts: [Double] = []
        for c in cols { pts += [m.X(c.0), m.Y(c.2), 0.5] }
        for c in cols.reversed() { pts += [m.X(c.0), m.Y(c.1), 0.5] }
        var n = s; n.pts = pts
        return n
    }
    /// Every shaded area of one graph, worked out again from its axes and curves.
    static func refill(_ ss: [Stroke], gid: String) -> [Stroke] {
        guard ss.contains(where: { $0.kind == "fill" && $0.geo?.gid == gid }) else { return ss }
        guard let A = ss.first(where: { $0.kind == "axes" && $0.geo?.gid == gid })?.geo else { return ss.filter { !($0.kind == "fill" && $0.geo?.gid == gid) } }
        let curves = ss.filter { $0.kind == "plot" && $0.geo?.gid == gid }
        return ss.map { $0.kind == "fill" && $0.geo?.gid == gid ? placeFill($0, on: A, curves: curves) : $0 }
    }
    static func refillAll(_ ss: [Stroke]) -> [Stroke] {
        var out = ss
        for gid in Set(ss.filter { $0.kind == "fill" }.compactMap { $0.geo?.gid }) { out = refill(out, gid: gid) }
        return out
    }

    /// Where the curve crosses the x axis, meets the y axis, and turns (maxima and minima), inside the graph.
    static func keyPoints(_ g: ShapeGeo, _ A: ShapeGeo) -> [(Double, Double)] {
        let f = fn(g), lo = A.ymin!, hi = A.ymax!, R = hi - lo, N = 400
        let x0 = max(min(g.x0 ?? A.xmin!, g.x1 ?? A.xmax!), A.xmin!), x1 = min(max(g.x0 ?? A.xmin!, g.x1 ?? A.xmax!), A.xmax!)
        guard x1 > x0 else { return [] }
        let xs = (0...N).map { x0 + (x1 - x0) * Double($0) / Double(N) }, ys = xs.map(f)
        func ok(_ y: Double) -> Bool { y.isFinite && y >= lo - R * 1e-9 && y <= hi + R * 1e-9 }
        var out: [(Double, Double)] = []
        if x0 <= 0 && x1 >= 0, ok(f(0)) { out.append((0, f(0))) }
        for i in 1...N {
            let a = ys[i - 1], b = ys[i]
            guard a.isFinite, b.isFinite else { continue }
            // a zero: the sign changes and the curve really passes through (not an asymptote)
            if a == 0 || (a < 0) != (b < 0), abs(a) < R, abs(b) < R {
                var l = xs[i - 1], r = xs[i], fl = a
                for _ in 0..<40 { let mid = (l + r) / 2, fm = f(mid); if (fm < 0) == (fl < 0) { l = mid; fl = fm } else { r = mid } }
                let z = (l + r) / 2
                if abs(f(z)) < R * 1e-3, lo <= 0, hi >= 0 { out.append((z, 0)) }
            }
            // a turn: the slope changes sign
            if i < N, ys[i + 1].isFinite, (b - a) * (ys[i + 1] - b) < 0 {
                let up = b > a
                var l = xs[i - 1], r = xs[i + 1]
                for _ in 0..<40 {
                    let m1 = l + (r - l) / 3, m2 = r - (r - l) / 3
                    if (f(m1) < f(m2)) == up { l = m1 } else { r = m2 }
                }
                let t = (l + r) / 2, v = f(t)
                if ok(v) { out.append((t, v)) }
            }
        }
        // one mark per spot
        var kept: [(Double, Double)] = []
        let gap = (x1 - x0) * 0.012
        for p in out where !kept.contains(where: { abs($0.0 - p.0) < gap && abs($0.1 - p.1) < R * 0.012 }) { kept.append(p) }
        return Array(kept.sorted { $0.0 < $1.0 }.prefix(12))
    }

    // MARK: points and fits
    /// Points on a graph (kind "pts"): each a small ring at its spot; with residuals on, where each goes on the fit.
    static func placePoints(_ s: Stroke, on A0: ShapeGeo, fit: F?) -> Stroke {
        guard var g = s.geo else { return s }
        var A = A0; Shapes.normAxes(&A)
        guard A.xmax! > A.xmin!, A.ymax! > A.ymin! else { return s }
        let m = Shapes.AxMap(g: A), d = g.data ?? [], r = 3.4
        var o: [Double] = [], res: [Double] = []
        var i = 0
        while i + 1 < d.count {
            let X = d[i], Y = d[i + 1]; i += 2
            guard X >= A.xmin! - 1e-9, X <= A.xmax! + 1e-9, Y >= A.ymin! - 1e-9, Y <= A.ymax! + 1e-9 else { continue }
            let cx = m.X(X), cy = m.Y(Y)
            for k in 0...12 { let t = Double(k) / 12 * 2 * .pi; o += [cx + r * cos(t), cy + r * sin(t), k == 0 ? -1 : 0.5] }
            if g.res == true, let f = fit { let fy = f(X); if fy.isFinite { res += [cx, cy, cx, m.Y(min(max(fy, A.ymin!), A.ymax!))] } }
        }
        if o.isEmpty { o = [m.X(A.xmin!), m.Y(A.ymin!), -1] }
        o[2] = 0.5
        var n = s
        n.pts = o
        g.kp = res.isEmpty ? nil : res
        n.geo = g
        return n
    }
    /// Re-works every fit and its points on the graph `gid` (all graphs when nil): new equation and R² from the
    /// points, the curve re-plotted over the points (or across the graph), residuals redrawn.
    static func refit(_ strokes: [Stroke], gid: String?) -> [Stroke] {
        guard strokes.contains(where: { $0.kind == "pts" }) else { return strokes }
        var out = strokes
        let axes = Dictionary(strokes.compactMap { s -> (String, ShapeGeo)? in guard s.kind == "axes", let g = s.geo, let id = g.gid else { return nil }; return (id, g) }, uniquingKeysWith: { a, _ in a })
        var fns: [String: F] = [:]
        for (i, s) in out.enumerated() where s.kind == "plot" && s.geo?.fit != nil && (gid == nil || s.geo?.gid == gid) {
            guard var g = s.geo, let A0 = axes[g.gid ?? ""], let src = g.src, let p = out.first(where: { $0.id == src && $0.kind == "pts" }) else { continue }
            var A = A0; Shapes.normAxes(&A)
            let d = p.geo?.data ?? []
            let xs = stride(from: 0, to: d.count - 1, by: 2).map { d[$0] }, ys = stride(from: 1, to: d.count, by: 2).map { d[$0] }
            if let r = Fits.fit(g.fit ?? "lin", xs, ys) {
                g.tpl = "custom"; g.expr = r.expr; g.r2 = r.r2; g.fitK = r.kind
            } else { g.r2 = nil; g.fitK = nil }
            if g.ext == true || xs.isEmpty { g.x0 = A.xmin; g.x1 = A.xmax } else { g.x0 = xs.min(); g.x1 = xs.max() }
            var n = s; n.geo = g
            out[i] = place(n, on: A)
            if g.expr != nil { fns[src] = fn(g) }
        }
        for (i, s) in out.enumerated() where s.kind == "pts" && (gid == nil || s.geo?.gid == gid) {
            guard let A = axes[s.geo?.gid ?? ""] else { continue }
            out[i] = placePoints(s, on: A, fit: fns[s.id])
        }
        return out
    }
    /// Residuals: dashed lines from each point to the fit.
    static func drawResiduals(_ s: Stroke, ctx: CGContext) {
        guard let r = s.geo?.kp, r.count >= 4 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(UIColor(red: 1, green: 0.23, blue: 0.19, alpha: 0.85).cgColor)
        ctx.setLineWidth(1.2); ctx.setLineDash(phase: 0, lengths: [3, 3])
        var i = 0
        while i + 3 < r.count { ctx.move(to: CGPoint(x: r[i], y: r[i + 1])); ctx.addLine(to: CGPoint(x: r[i + 2], y: r[i + 3])); i += 4 }
        ctx.strokePath(); ctx.restoreGState()
    }

    /// The equation beside the curve and its key points with their coordinates (drawn over the curve).
    static func drawMarks(_ s: Stroke, ctx: CGContext) {
        guard let g = s.geo, g.kp != nil || g.la != nil else { return }
        let col = UIColor(hex: s.color)
        UIGraphicsPushContext(ctx); defer { UIGraphicsPopContext() }
        ctx.saveGState(); ctx.setLineDash(phase: 0, lengths: [])
        func num(_ v: Double) -> String { let r = (v * 100).rounded() / 100; return r == r.rounded() && abs(r) < 1e9 ? String(Int(r)) : String(r) }
        let small: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: col]
        if let kp = g.kp {
            ctx.setFillColor(col.cgColor)
            var i = 0
            while i + 3 < kp.count {
                let x = kp[i], y = kp[i + 1]
                ctx.fillEllipse(in: CGRect(x: x - 2.6, y: y - 2.6, width: 5.2, height: 5.2))
                ("(\(num(kp[i + 2])), \(num(kp[i + 3])))" as NSString).draw(at: CGPoint(x: x + 4, y: y - 15), withAttributes: small)
                i += 4
            }
        }
        if let la = g.la, la.count >= 2 {
            let edge = la.count >= 3 ? la[2] : 0
            let f = UIFont.italicSystemFont(ofSize: 12)
            let t = ((g.polar == true ? "r = " : "y = ") + pretty(text(g), polar: g.polar == true) + (edge > 0 ? " ↑" : edge < 0 ? " ↓" : "")) as NSString
            let at: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: col]
            let sz = t.size(withAttributes: at)
            // beside the end (to its right), or over/under the spot where it leaves the graph
            let o = edge > 0 ? CGPoint(x: la[0] - sz.width / 2, y: la[1] - sz.height - 7)
                : edge < 0 ? CGPoint(x: la[0] - sz.width / 2, y: la[1] + 7)
                : CGPoint(x: la[0] + 8, y: la[1] - sz.height / 2)
            // a soft white chip so the label reads over grid lines and other curves
            let chip = CGRect(x: o.x - 4, y: o.y - 1, width: sz.width + 8, height: sz.height + 2)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: chip, cornerRadius: chip.height / 2).cgPath); ctx.fillPath()
            t.draw(at: o, withAttributes: at)
            if edge != 0 { ctx.setFillColor(col.cgColor); ctx.fillEllipse(in: CGRect(x: la[0] - 2.6, y: la[1] - 2.6, width: 5.2, height: 5.2)) }
        }
        ctx.restoreGState()
    }

    /// An equation as it reads on paper: x², √, π, ×, −.
    static func pretty(_ e: String, polar: Bool = false) -> String {
        var s = e
        for (a, b) in [("^(2)", "²"), ("^(3)", "³"), ("^2", "²"), ("^3", "³"), ("sqrt(", "√("), ("asin(", "sin⁻¹("), ("acos(", "cos⁻¹("), ("atan(", "tan⁻¹("),
                       ("exp(", "e^("), ("pi", "π"), ("*", "×"), ("/", "÷"), ("-", "−")] { s = s.replacingOccurrences(of: a, with: b) }
        if polar { s = s.replacingOccurrences(of: "x", with: "θ") }
        return s
    }

    /// A stroke around polar axes → circle, cardioid, spiral or rose (prototype fitPolar).
    static func fitPolar(_ pts: [(Double, Double)], axes A: ShapeGeo) -> (tpl: String, a: Double, b: Double?, e: Double, t0: Double, t1: Double)? {
        let m = Shapes.AxMap(g: A)
        guard m.sx != 0, m.sy != 0 else { return nil }
        var th: [Double] = [], r: [Double] = [], prev: Double?, off = 0.0
        let near = abs(A.xmax ?? 1) * 0.03
        for (x, y) in pts {
            let X = A.xmin! + (x - A.ox!) / m.sx, Y = A.ymin! + (y - A.oy!) / m.sy
            if hypot(X, Y) < near { continue }   // the angle is meaningless at the pole
            var t = atan2(Y, X) + off
            if let pv = prev {
                while t - pv > .pi { off -= 2 * .pi; t -= 2 * .pi }
                while t - pv < -.pi { off += 2 * .pi; t += 2 * .pi }
            }
            th.append(t); r.append(hypot(X, Y)); prev = t
        }
        guard th.count >= 4 else { return nil }
        if th.last! < th.first! { th.reverse(); r.reverse() }
        let k = floor(th[0] / (2 * .pi)); th = th.map { $0 - k * 2 * .pi }
        let n = th.count, R = A.xmax ?? 1, span = th[n - 1] - th[0]
        guard span >= 0.4, span.isFinite else { return nil }
        func err(_ f: (Double) -> Double) -> Double { var s = 0.0; for i in 0..<n { let d = f(th[i]) - r[i]; s += d * d }; return sqrt(s / Double(n)) / (R == 0 ? 1 : R) }
        var C: [(String, Double, Double?, Double)] = []
        let ac = r.reduce(0, +) / Double(n); C.append(("pcirc", ac, nil, err { _ in ac }))
        do { var nu = 0.0, de = 0.0; for i in 0..<n { let c = 1 + cos(th[i]); nu += r[i] * c; de += c * c }; let a = nu / (de == 0 ? 1 : de); C.append(("card", a, nil, err { a * (1 + cos($0)) } * 1.1)) }
        do { var nu = 0.0, de = 0.0; for i in 0..<n { nu += r[i] * th[i]; de += th[i] * th[i] }; let a = nu / (de == 0 ? 1 : de); C.append(("spiral", a, nil, err { a * $0 } * 1.1)) }
        for b in [2.0, 3, 4, 5, 6] {
            var nu = 0.0, de = 0.0; for i in 0..<n { let c = abs(cos(b * th[i])); nu += r[i] * c; de += c * c }
            let a = nu / (de == 0 ? 1 : de); C.append(("rose", a, b, err { abs(a * cos(b * $0)) } * 1.15))
        }
        let best = C.min { $0.3 < $1.3 }!
        var t0 = th[0], t1 = th[n - 1]
        if span > 5.2 && best.0 != "spiral" { t0 = 0; t1 = 2 * .pi }
        return (best.0, best.1, best.2, best.3, t0, t1)
    }

    // MARK: fitting
    static func lsq(_ X: [Double], _ Y: [Double]) -> (a: Double, b: Double) {
        let n = Double(X.count)
        var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
        for i in X.indices { sx += X[i]; sy += Y[i]; sxx += X[i] * X[i]; sxy += X[i] * Y[i] }
        var d = n * sxx - sx * sx; if d == 0 { d = 1e-9 }
        let a = (n * sxy - sx * sy) / d
        return (a, (sy - a * sx) / n)
    }
    static func det3(_ m: [[Double]]) -> Double {
        m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]) + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
    }
    static func fitQuad(_ X: [Double], _ Y: [Double]) -> ShapeGeo {
        var s = [0.0, 0, 0, 0, 0], t = [0.0, 0, 0]
        for i in X.indices { let x = X[i], y = Y[i]; var p = 1.0; for k in 0..<5 { s[k] += p; p *= x }; t[0] += y * x * x; t[1] += y * x; t[2] += y }
        let M = [[s[4], s[3], s[2]], [s[3], s[2], s[1]], [s[2], s[1], s[0]]]
        var D = det3(M); if D == 0 { D = 1e-12 }
        func r(_ j: Int) -> Double { det3(M.enumerated().map { i, row in row.enumerated().map { k, v in k == j ? t[i] : v } }) / D }
        var g = ShapeGeo(); g.tpl = "quad"; g.a = r(0); g.b = r(1); g.c = r(2); return g
    }
    static func fitExp(_ X: [Double], _ Y: [Double]) -> ShapeGeo? {
        let lo = Y.min()!, hi = Y.max()!, R = (hi - lo) == 0 ? 1 : hi - lo
        var best: (ShapeGeo, Double)?
        for off in [0.02, 0.1, 0.35, 1] {
            for up in [false, true] {
                let c = up ? hi + R * off : lo - R * off
                let Z = Y.map { log(up ? c - $0 : $0 - c) }
                if Z.contains(where: { !$0.isFinite }) { continue }
                let l = lsq(X, Z)
                var g = ShapeGeo(); g.tpl = "exp"; g.a = (up ? -1 : 1) * exp(l.b); g.b = l.a; g.c = c
                let e = rmse(g, X, Y, R)
                if best == nil || e < best!.1 { best = (g, e) }
            }
        }
        return best?.0
    }
    static func fitSin(_ X: [Double], _ Y: [Double]) -> ShapeGeo? {
        let n = X.count, c = Y.reduce(0, +) / Double(n), so = Y.sorted()
        let A = (so[Int(Double(n) * 0.92)] - so[Int(Double(n) * 0.08)]) / 2
        var cr: [Double] = []
        for i in 1..<n { let s0 = Y[i - 1] - c, s1 = Y[i] - c; if s0 == 0 || (s0 > 0) != (s1 > 0) { let t = s0 / ((s0 - s1) == 0 ? 1 : s0 - s1); cr.append(X[i - 1] + (X[i] - X[i - 1]) * t) } }
        guard cr.count >= 2, A > 0 else { return nil }
        let lam = 2 * (cr[cr.count - 1] - cr[0]) / Double(cr.count - 1)
        guard lam > 0 else { return nil }
        let b = 2 * .pi / lam
        let j = X.firstIndex { $0 > cr[0] + lam / 8 }
        let a = j != nil && Y[j!] > c ? A : -A
        var ph = -b * cr[0]
        ph = ((ph + .pi).truncatingRemainder(dividingBy: 2 * .pi) + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi) - .pi
        var g = ShapeGeo(); g.tpl = "sin"; g.a = a; g.b = b; g.c = ph; g.d = c; return g
    }
    static func rmse(_ g: ShapeGeo, _ X: [Double], _ Y: [Double], _ R: Double) -> Double {
        let f = fn(g); var s = 0.0
        for i in X.indices { let d = f(X[i]) - Y[i]; s += d.isFinite ? d * d : 1e6 }
        return sqrt(s / Double(X.count)) / (R == 0 ? 1 : R)
    }

    /// An open, left-to-right stroke drawn inside axes → a plotted function.
    static func fit(_ pts: [(Double, Double)], axes A0: ShapeGeo, force: Bool, straight: Bool, gridsnap: Bool) -> ShapeGeo? {
        var A = A0; Shapes.normAxes(&A)
        let n = pts.count
        guard n >= 4 else { return nil }
        let a = pts[0], b = pts[n - 1]
        let dir: Double = b.0 - a.0 >= 0 ? 1 : -1
        var mono = 0
        for j in 1..<n where (pts[j].0 - pts[j - 1].0) * dir >= 0 { mono += 1 }
        guard Double(mono) / Double(n - 1) > 0.85, abs(b.0 - a.0) > 16 else { return nil }
        let m = Shapes.AxMap(g: A)
        let G = pts.map { (A.xmin! + ($0.0 - A.ox!) / m.sx, A.ymin! + ($0.1 - A.oy!) / m.sy) }.sorted { $0.0 < $1.0 }
        let X = G.map(\.0), Y = G.map(\.1)
        let yr = (Y.max()! - Y.min()!)
        let R = yr > 0 ? yr : (A.ymax! - A.ymin!) * 0.05
        let l = lsq(X, Y)
        var lin = ShapeGeo(); lin.tpl = "lin"; lin.a = l.a; lin.b = l.b
        var cs: [(ShapeGeo, Double)] = [(lin, 1), (fitQuad(X, Y), 1.3)]
        if let e = fitExp(X, Y) { cs.append((e, 1.1)) }
        if let s = fitSin(X, Y) { cs.append((s, 1.15)) }
        let scored = cs.map { ($0.0, rmse($0.0, X, Y, R) * $0.1) }.sorted { $0.1 < $1.1 }
        // a nearly straight stroke stays a line unless a curve fits it far better
        let lin0 = scored.first { $0.0.tpl == "lin" }!, best = scored[0]
        let pk = straight && !(best.1 < lin0.1 * 0.4 && lin0.1 > 0.02) ? lin0 : best
        guard pk.1 < 0.09 || force else { return nil }
        let pick = pk
        var g = pick.0
        let st = A.xstep ?? 1
        var x0 = X.first!, x1 = X.last!
        if gridsnap { func sn(_ v: Double) -> Double { abs(v - (v / st).rounded() * st) < st * 0.35 ? (v / st).rounded() * st : v }; x0 = sn(x0); x1 = sn(x1) }
        g.gid = A.gid; g.x0 = x0; g.x1 = x1
        func r3(_ v: Double?) -> Double? { v.map { ($0 * 1000).rounded() / 1000 } }
        g.a = r3(g.a); g.b = r3(g.b); g.c = r3(g.c); g.d = r3(g.d)
        return g
    }
}
