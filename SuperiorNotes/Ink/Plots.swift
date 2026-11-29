import Foundation

/// Curves inside graph axes: fitting a drawn curve to a function, plotting, and the equation parser.
enum Plots {
    typealias F = (Double) -> Double

    /// A small expression parser: + − × ÷ ^, implicit multiplication, sin cos tan exp ln log sqrt abs, pi, e, x.
    static func parse(_ src: String) -> F? {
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
            for w in ["sqrt", "sin", "cos", "tan", "exp", "abs", "ln", "log", "pi", "x", "e"] where rest.hasPrefix(w) {
                i += w.count
                switch w {
                case "x": return { $0 }
                case "pi": return { _ in .pi }
                case "e": return { _ in M_E }
                default:
                    let a = try power()
                    let f: F = w == "sqrt" ? { sqrt($0) } : w == "sin" ? { sin($0) } : w == "cos" ? { cos($0) } : w == "tan" ? { tan($0) } : w == "exp" ? { exp($0) } : w == "abs" ? { abs($0) } : w == "ln" ? { log($0) } : { log10($0) }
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
        default: return parse(g.expr ?? "") ?? { _ in .nan }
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
            let m = Shapes.AxMap(g: A), f = fn(g), RR = abs(A.xmax!) * 1.1, N = 480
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
        let m = Shapes.AxMap(g: A), f = fn(g), R = A.ymax! - A.ymin!, lo = A.ymin! - R * 0.02, hi = A.ymax! + R * 0.02, N = 260
        var o: [Double] = [], pen = false
        let x0 = max(min(g.x0 ?? A.xmin!, g.x1 ?? A.xmax!), A.xmin!), x1 = min(max(g.x0 ?? A.xmin!, g.x1 ?? A.xmax!), A.xmax!)
        for k in 0...N {
            let X = x0 + (x1 - x0) * Double(k) / Double(N), Y = f(X)
            if !Y.isFinite || Y < lo || Y > hi { pen = false; continue }
            o += [m.X(X), m.Y(Y), pen ? p : -1]; pen = true
        }
        if !o.isEmpty { o[2] = p }
        return o.isEmpty ? [m.X(x0), m.Y(A.ymin!), p] : o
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
