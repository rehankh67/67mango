import UIKit

/// Curves inside graph axes: fitting a drawn curve to a function, plotting, and the equation parser.
enum Plots {
    /// A point close to a tick, or half-way between two, goes onto it.
    static func nearTick(_ v: Double, _ step: Double) -> Double {
        guard step > 0, step.isFinite, v.isFinite else { return v }
        let h = step / 2, r = (v / h).rounded() * h, f = step / 1000
        return abs(r - v) < h * 0.2 ? r : (v / f).rounded() * f
    }
    typealias F = (Double) -> Double

    static let funcs = ["arcsin", "arccos", "arctan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "sqrt", "cbrt", "sin", "cos", "tan", "sec", "csc", "cot", "exp", "abs", "ln", "log"]
    /// A power, with the real root where there is one: (−8)^(1/3) is −2.
    static func power(_ b: Double, _ e: Double) -> Double {
        let v = pow(b, e)
        guard v.isNaN, b < 0, e.isFinite, abs(e) < 1e6 else { return v }
        for q in [3.0, 5, 7, 9] {
            let n = (e * q).rounded()
            if abs(e * q - n) < 1e-9 { let r = pow(-b, e); return n.truncatingRemainder(dividingBy: 2) == 0 ? r : -r }
        }
        return v
    }
    /// A small expression parser: + − × ÷ ^ |x|, implicit multiplication, sin cos tan (asin acos atan, sec csc cot, sinh
    /// cosh tanh) exp ln log sqrt cbrt abs, pi, e, x. With `deg`, trig functions take degrees and the inverse ones give
    /// degrees. Read the way it's written on paper: sin(x)^2 is (sin x)², sin 2x is sin(2x).
    /// `defs`: what names in it stand for (see GraphDefs).
    static func parse(_ src: String, deg: Bool = false, defs: [String: String] = [:]) -> F? { read(src, deg, defs, 0) }
    /// An equation as the parser takes it: small letters, no spaces, no "y =".
    static func plain(_ src: String) -> [Character] {
        var s = src.lowercased().filter { !$0.isWhitespace }
        for (a, b) in [("·", "*"), ("×", "*"), ("÷", "/"), ("−", "-"), ("–", "-"), ("⁻¹", "^(-1)"), ("²", "^(2)"), ("³", "^(3)"), ("π", "pi"), ("√", "sqrt"), ("theta", "x"), ("θ", "x")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        for p in ["y=", "r=", "f(x)=", "r(x)="] where s.hasPrefix(p) { s.removeFirst(p.count); break }
        return Array(s)
    }
    private static func read(_ src: String, _ deg: Bool, _ defs: [String: String], _ deep: Int) -> F? {
        let c = plain(src)
        guard !c.isEmpty, deep < 12 else { return nil }          // (one that needs itself never ends)
        let named = defs.keys.map { $0.hasSuffix("()") ? String($0.dropLast(2)) : $0 }.sorted { $0.count > $1.count }
        var i = 0, bars = 0
        struct Bad: Error {}
        func eat(_ ch: Character) -> Bool { if i < c.count && c[i] == ch { i += 1; return true }; return false }
        func has(_ w: String) -> Bool { let q = Array(w); return i + q.count <= c.count && Array(c[i..<(i + q.count)]) == q }
        func digit() -> Bool { i < c.count && (c[i].isNumber || c[i] == ".") }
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
                else if i < c.count, c[i].isLetter || digit() || c[i] == "(" || (c[i] == "|" && bars == 0) { let a = v, b = try raised(); v = { a($0) * b($0) } }
                else { return v }
            }
        }
        func unary() throws -> F {
            if eat("-") { let a = try unary(); return { -a($0) } }
            if eat("+") { return try unary() }
            return try raised()
        }
        func raised() throws -> F {
            let b = try atom()
            guard eat("^") else { return b }
            let e = try unary(), k = e(0.37)
            // the same whatever x is: a constant power
            if k.isFinite, k == e(5.81), k == e(-2.9) { return { power(b($0), k) } }
            return { pow(b($0), e($0)) }
        }
        /// What a function is of: its brackets, or without them the numbers, x and π written after it.
        func inside() throws -> F {
            if i < c.count, c[i] == "(" || c[i] == "|" { return try atom() }
            if eat("-") { let a = try inside(); return { -a($0) } }
            var num = digit(), v = try raised()
            while digit() || has("x") || has("pi") || (i < c.count && !funcs.contains(where: has) && named.contains(where: has)) || (num && has("(")) { num = digit(); let a = v, b = try raised(); v = { a($0) * b($0) } }
            return v
        }
        func atom() throws -> F {
            if eat("(") {
                let was = bars; bars = 0; defer { bars = was }
                let v = try expr(); guard eat(")") else { throw Bad() }; return v
            }
            if bars == 0, eat("|") {
                bars = 1; defer { bars = 0 }
                let v = try expr(); guard eat("|") else { throw Bad() }; return { abs(v($0)) }
            }
            var j = i
            while j < c.count, c[j].isNumber || c[j] == "." { j += 1 }
            if j > i, let n = Double(String(c[i..<j])) { i = j; return { _ in n } }
            if let w = funcs.first(where: has) {
                i += w.count
                // sin²(x), and sin⁻¹(x) for the inverse
                var e: F?, name = w
                if eat("^") {
                    let p = try unary()
                    if p(0.37) == -1, p(5.81) == -1, ["sin", "cos", "tan"].contains(w) { name = "a" + w } else { e = p }
                }
                let a = try inside(), f = function(name, deg ? Double.pi / 180 : 1)
                if let e { return { power(f(a($0)), e($0)) } }
                return { f(a($0)) }
            }
            if has("pi") { i += 2; return { _ in .pi } }
            if eat("x") { return { $0 } }
            if eat("e") { return { _ in M_E } }
            if let w = named.first(where: has) {
                i += w.count
                if i < c.count, c[i] == "(", let body = defs[w + "()"], let f = read(body, deg, defs, deep + 1) { let a = try atom(); return { f(a($0)) } }
                if let e = defs[w], let f = read(e, deg, defs, deep + 1) { let v = f(0.37); guard v == f(5.81) || v.isNaN else { throw Bad() }; return { _ in v } }
            }
            throw Bad()
        }
        do { let v = try expr(); guard i == c.count else { return nil }; _ = v(1); return v } catch { return nil }
    }
    private static func function(_ w: String, _ k: Double) -> F {
        switch w {
        case "sqrt": return { sqrt($0) }
        case "cbrt": return { cbrt($0) }
        case "sin": return { sin($0 * k) }
        case "cos": return { cos($0 * k) }
        case "tan": return { tan($0 * k) }
        case "sec": return { 1 / cos($0 * k) }
        case "csc": return { 1 / sin($0 * k) }
        case "cot": return { 1 / tan($0 * k) }
        case "sinh": return { sinh($0) }
        case "cosh": return { cosh($0) }
        case "tanh": return { tanh($0) }
        case "asin", "arcsin": return { asin($0) / k }
        case "acos", "arccos": return { acos($0) / k }
        case "atan", "arctan": return { atan($0) / k }
        case "exp": return { exp($0) }
        case "abs": return { abs($0) }
        case "ln": return { log($0) }
        default: return { log10($0) }
        }
    }

    static func fn(_ g: ShapeGeo) -> F {
        let a = g.a ?? 0, b = g.b ?? 0, c = g.c ?? 0, d = g.d ?? 0, deg = g.deg == true && g.polar != true, k = deg ? Double.pi / 180 : 1      // (θ on a polar graph is always in radians)
        switch g.tpl {
        case "lin": return { a * $0 + b }
        case "quad": return { a * $0 * $0 + b * $0 + c }
        case "sin": return { a * sin((b * $0 + c) * k) + d }
        case "cos": return { a * cos((b * $0 + c) * k) + d }
        case "exp": return { a * exp(b * $0) + c }
        case "pcirc": return { _ in a }
        case "rose": return { a * cos(b * $0) }
        case "card": return { a * (1 + cos($0)) }
        case "spiral": return { a * $0 }
        default: return parse(g.expr ?? "", deg: deg, defs: g.defs ?? [:]) ?? { _ in .nan }
        }
    }

    /// A number as it's shown: two decimals, or three figures when it's small (0.0042, not 0).
    static func num(_ v: Double) -> String {
        guard v.isFinite else { return "?" }
        if abs(v) < 1e-12 { return "0" }
        if abs(v) >= 1e12 { return String(format: "%g", v) }
        var s = String(format: "%.\(min(14, max(2, 2 - Int(floor(log10(abs(v)))))))f", v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s == "-0" ? "0" : s
    }
    /// Kept to 3 decimals, or 4 figures when that's finer: a gentle parabola's 0.0004 isn't rounded away to a flat line.
    static func tidy(_ v: Double) -> Double {
        guard v.isFinite, v != 0 else { return 0 }
        let k = pow(10, max(3, 3 - floor(log10(abs(v)))))
        let r = (v * k).rounded() / k
        return r.isFinite ? r : v
    }
    /// The equation as it reads on paper (2x² − 3x + 1).
    static func text(_ g: ShapeGeo) -> String { equation(g, plain: false) }
    /// The same equation as the keypad and the parser take it, with its numbers in full.
    static func typed(_ g: ShapeGeo) -> String { equation(g, plain: true) }
    private static func equation(_ g: ShapeGeo, plain: Bool) -> String {
        let x = plain ? "x" : g.polar == true ? "θ" : "x", sq = plain ? "^(2)" : "²"
        func f(_ v: Double) -> String { plain ? Fits.num(v, 12) : num(v) }
        /// Terms joined with their signs; ones that are 0 are left out, and 1x is x.
        func sum(_ ts: [(Double?, String)]) -> String {
            var o = ""
            for (v0, sym) in ts {
                let v = v0 ?? 0, n = f(abs(v))
                if n == "0" { continue }
                var body = n
                if n == "1" && !sym.isEmpty { body = sym } else if !sym.isEmpty { body += (plain ? "*" : "") + sym }
                let sign: String
                if o.isEmpty { sign = v < 0 ? (plain ? "-" : "−") : "" }
                else if plain { sign = v < 0 ? "-" : "+" }
                else { sign = v < 0 ? " − " : " + " }
                o += sign + body
            }
            return o.isEmpty ? "0" : o
        }
        switch g.tpl {
        case "lin": return sum([(g.a, x), (g.b, "")])
        case "quad": return sum([(g.a, x + sq), (g.b, x), (g.c, "")])
        case "sin", "cos": return sum([(g.a, g.tpl! + "(" + sum([(g.b, x), (g.c, "")]) + ")"), (g.d, "")])
        case "exp": return sum([(g.a, (plain ? "exp(" : "e^(") + sum([(g.b, x)]) + ")"), (g.c, "")])
        case "pcirc": return sum([(g.a, "")])
        case "rose": return sum([(g.a, "cos(" + sum([(g.b, x)]) + ")")])
        case "card": return sum([(g.a, plain ? "(1+cos(x))" : "(1 + cos θ)")])
        case "spiral": return sum([(g.a, x)])
        default: return g.expr ?? ""
        }
    }

    static func gen(_ g: ShapeGeo, _ A0: ShapeGeo, _ p: Double) -> [Double] {
        var A = A0; Shapes.normAxes(&A)
        let m = Shapes.AxMap(g: A), f = fn(g)
        if g.polar == true {
            let t0 = g.t0 ?? 0, t1 = g.t1 ?? 2 * .pi
            guard t0.isFinite, t1.isFinite, abs(t1 - t0) < 400 else { return [m.X(0), m.Y(0), p] }
            // inside the circle of a polar graph, or the box of an ordinary one
            let RR = abs(A.xmax!) * 1.001
            func at(_ t: Double) -> (Double, Double)? {
                let r = f(t), x = r * cos(t), y = r * sin(t)
                guard r.isFinite else { return nil }
                if A.polar == true { return abs(r) <= RR ? (x, y) : nil }
                return x >= A.xmin! - 1e-9 && x <= A.xmax! + 1e-9 && y >= A.ymin! - 1e-9 && y <= A.ymax! + 1e-9 ? (x, y) : nil
            }
            /// The last point inside, going from `a` (inside) to `b` (outside).
            func edge(_ a: Double, _ b: Double) -> (Double, Double) {
                var a = a, b = b, q = at(a) ?? (0, 0)
                for _ in 0..<24 { let k = (a + b) / 2; if let w = at(k) { a = k; q = w } else { b = k } }
                return q
            }
            let rounds: Double = abs(t1 - t0) / (2 * Double.pi), N = min(4800, max(480, Int(rounds * 240)))
            var o: [Double] = [], pen = false, last = t0
            func put(_ q: (Double, Double)) { o += [m.X(q.0), m.Y(q.1), pen ? p : -1]; pen = true }
            for k in 0...N {
                let t = t0 + (t1 - t0) * Double(k) / Double(N)
                if let q = at(t) { if !pen && k > 0 { put(edge(t, last)) }; put(q) }
                else if pen { put(edge(last, t)); pen = false }
                last = t
            }
            if !o.isEmpty { o[2] = p }
            return o.isEmpty ? [m.X(0), m.Y(0), p] : o
        }
        guard A.xmax! > A.xmin!, A.ymax! > A.ymin! else { return [A.ox ?? 0, A.oy ?? 0, p] }
        // The curve ends exactly at the graph's edges, reaches the very ends of what it's defined for (a half circle
        // comes down to the axis, ln x runs off the bottom), and never draws a line through an asymptote or a jump.
        let lo = A.ymin!, hi = A.ymax!, R = hi - lo
        let x0 = max(min(g.x0 ?? A.xmin!, g.x1 ?? A.xmax!), A.xmin!), x1 = min(max(g.x0 ?? A.xmin!, g.x1 ?? A.xmax!), A.xmax!)
        guard x1 > x0 else { return [m.X(Geo.clamp(x0, A.xmin!, A.xmax!)), m.Y(lo), p] }
        var o: [Double] = [], pen = false
        func put(_ X: Double, _ Y: Double) { o += [m.X(X), m.Y(Y), pen ? p : -1]; pen = true }
        /// A straight piece, cut where it crosses the top or bottom.
        func line(_ aX: Double, _ aY: Double, _ bX: Double, _ bY: Double) {
            let dy = bY - aY
            var t0 = 0.0, t1 = 1.0
            if dy == 0 { if aY < lo || aY > hi { pen = false; return } }
            else {
                let ta = (lo - aY) / dy, tb = (hi - aY) / dy
                t0 = max(0, min(ta, tb)); t1 = min(1, max(ta, tb))
                if t0 > t1 { pen = false; return }
            }
            if t0 > 0 || !pen { pen = false; put(aX + (bX - aX) * t0, aY + dy * t0) }
            put(aX + (bX - aX) * t1, aY + dy * t1)
            if t1 < 1 { pen = false }
        }
        /// Out to a place the curve stops at (or in from one), in steps that get shorter towards it.
        func run(_ aX: Double, _ bX: Double, towards end: Bool) {
            var pX = aX, pY = f(aX)
            for k in 1...6 {
                let u = Double(k) / 6, t = end ? 1 - (1 - u) * (1 - u) : u * u
                let X = aX + (bX - aX) * t, Y = f(X)
                if pY.isFinite && Y.isFinite { step(pX, pY, X, Y, 2, whole: true) } else { pen = false }
                pX = X; pY = Y
            }
        }
        /// The last x that has a value, going from `a` (which has one) to `b` (which doesn't).
        func edge(_ a: Double, _ b: Double) -> Double {
            var a = a, b = b
            for _ in 0..<48 { let k = (a + b) / 2; if f(k).isFinite { a = k } else { b = k } }
            return a
        }
        /// Where the curve breaks between two x's: both sides of an asymptote, a jump or a gap. Nil when it's just steep.
        func gap(_ aX: Double, _ aY: Double, _ bX: Double, _ bY: Double) -> (Double, Double)? {
            var a = aX, ya = aY, b = bX, yb = bY
            for _ in 0..<44 {
                let k = (a + b) / 2
                if k <= a || k >= b { break }
                let y = f(k)
                if !y.isFinite { return (edge(a, k), edge(b, k)) }
                if abs(y - ya) >= abs(yb - y) { b = k; yb = y } else { a = k; ya = y }
            }
            return abs(yb - ya) > abs(bY - aY) * 0.5 ? (a, b) : nil
        }
        /// One step across, halved where the curve bends. `whole`: already known to have no break in it.
        func step(_ aX: Double, _ aY: Double, _ bX: Double, _ bY: Double, _ deep: Int, whole: Bool = false) {
            let k = (aX + bX) / 2, y = f(k)
            if (aY > hi && bY > hi && y > hi) || (aY < lo && bY < lo && y < lo) { pen = false; return }
            if y.isFinite && deep < 6 && abs(y - (aY + bY) / 2) > R * 0.004 { step(aX, aY, k, y, deep + 1, whole: whole); step(k, y, bX, bY, deep + 1, whole: whole); return }
            if !whole, !y.isFinite || abs(bY - aY) > R * 0.04, let q = gap(aX, aY, bX, bY) { run(aX, q.0, towards: true); pen = false; run(q.1, bX, towards: false); return }
            line(aX, aY, bX, bY)
        }
        // 400 steps across, or more for a curve that goes up and down many times
        var N = 400, turns = 0, up = true, q = f(x0)
        for k in 1...N { let y = f(x0 + (x1 - x0) * Double(k) / Double(N)); if y.isFinite, q.isFinite, y != q { if (y > q) != up { turns += 1; up.toggle() } }; q = y }
        if turns > 60 { N = 1600 }
        var pX = x0, pY = f(x0)
        for k in 1...N {
            let X = k == N ? x1 : x0 + (x1 - x0) * Double(k) / Double(N), Y = f(X)
            defer { pX = X; pY = Y }
            if pY.isFinite && Y.isFinite { step(pX, pY, X, Y, 0) }
            else if pY.isFinite { run(pX, edge(pX, X), towards: true); pen = false }
            else if Y.isFinite { pen = false; run(edge(X, pX), X, towards: false) }
            else { pen = false }
        }
        if !o.isEmpty { o[2] = p }
        return o.isEmpty ? [m.X(x0), m.Y(lo), p] : o
    }

    /// A curve plotted on its axes: its points, plus where its equation and key points go when those are shown.
    /// Every place that re-plots a curve goes through here.
    static func place(_ s: Stroke, on A0: ShapeGeo) -> Stroke {
        guard var g = s.geo else { return s }
        var A = A0; Shapes.normAxes(&A)
        var n = s
        if g.off == true {       // hidden: a single point in its corner, with nothing beside it
            let m = Shapes.AxMap(g: A)
            g.kp = nil; g.la = nil; n.geo = g; n.pts = [m.X(A.xmin!), m.Y(A.ymin!), StrokeDraw.avgP(s)]; return n
        }
        g.u = A.u      // the marks beside it are sized like the graph's numbers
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
        guard A.xmax! > A.xmin!, A.ymax! > A.ymin! else { return s }
        // polar axes, or ranges that no longer reach the shaded spot: nothing is shaded until it's back
        guard A.polar != true, sx >= A.xmin!, sx <= A.xmax!, sy >= A.ymin!, sy <= A.ymax! else { var n = s; n.pts = [A.ox!, A.oy!, 0.5]; return n }
        let m = Shapes.AxMap(g: A), lo = A.ymin!, hi = A.ymax!, x0 = A.xmin!, x1 = A.xmax!, N = 300, eps = (hi - lo) * 1e-3
        let ya = Shapes.at0(A).ya
        let fs: [(F, Double, Double)] = curves.compactMap { c in
            guard let cg = c.geo, cg.polar != true, cg.off != true else { return nil }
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

    // MARK: a graph's parts stay together
    /// What belongs to a graph besides its axes.
    static let parts: Set<String> = ["plot", "pts", "fill"]
    static func isPart(_ s: Stroke) -> Bool { s.kind.map { parts.contains($0) } ?? false }
    static func inGraph(_ s: Stroke) -> Bool { s.kind == "axes" || isPart(s) }
    /// A step changed something on a graph that sets its own ticks. (The usual case, a word written, is one quick look.)
    static func graphChanged(_ a: [Stroke], _ b: [Stroke]) -> Bool {
        guard b.contains(where: { $0.kind == "axes" && $0.geo?.auto == true }) else { return false }
        return a.filter(inGraph) != b.filter(inGraph)
    }
    static func hasGraph(_ ss: [Stroke]) -> Bool { ss.contains(where: inGraph) }
    /// Inside a shaded area (not just on its edge).
    static func shades(_ s: Stroke, _ x: Double, _ y: Double) -> Bool {
        guard s.kind == "fill", s.count >= 3 else { return false }
        var poly: [Double] = [], i = 0
        while i + 1 < s.pts.count { poly += [s.pts[i], s.pts[i + 1]]; i += 3 }
        return Geo.pip(poly, x, y)
    }

    /// After something was erased, deleted or cut: curves and points whose axes are gone become plain ink (they look the
    /// same, and no longer open a card with nothing behind it), shading without its graph goes, a fit without its points
    /// is an ordinary curve, and the rest is worked out again.
    static func settle(_ ss: [Stroke]) -> [Stroke] {
        guard hasGraph(ss) else { return ss }
        let gids = Set(ss.filter { $0.kind == "axes" }.compactMap { $0.geo?.gid }), sets = Set(ss.filter { $0.kind == "pts" }.map(\.id))
        let out = ss.compactMap { s -> Stroke? in
            guard isPart(s) else { return s }
            guard let gid = s.geo?.gid, gids.contains(gid) else {
                guard s.kind != "fill", s.count >= 2 else { return nil }
                var n = s; n.kind = nil; n.geo = nil; n.raw = nil; n.orig = nil
                return n
            }
            guard s.geo?.fit != nil, !sets.contains(s.geo?.src ?? "") else { return s }
            var n = s; n.geo = s.geo.map(unfit); return n
        }
        return refit(refillAll(out), gid: nil)
    }
    /// A fitted curve as an ordinary one: it keeps its equation and no longer follows its points.
    static func unfit(_ g: ShapeGeo) -> ShapeGeo { var n = g; n.fit = nil; n.src = nil; n.r2 = nil; n.fitK = nil; n.ext = nil; return n }
    /// Copies with new ids (a fit's points are the copied ones, not the originals).
    static func copies(_ ss: [Stroke]) -> [Stroke] {
        var ids: [String: String] = [:]
        for s in ss { ids[s.id] = UID.make() }
        return ss.map { s in
            var n = s; n.id = ids[s.id] ?? UID.make()
            if let q = s.geo?.src, let to = ids[q] { n.geo?.src = to }
            return n
        }
    }
    /// Graphs here that share an id with one in `other` get ids of their own (two copies of a page put on one page).
    static func apart(_ ss: [Stroke], from other: [Stroke]) -> [Stroke] {
        let used = Set(other.compactMap { $0.geo?.gid })
        var new: [String: String] = [:]
        for s in ss { if let g = s.geo?.gid, used.contains(g), new[g] == nil { new[g] = UID.make() } }
        guard !new.isEmpty else { return ss }
        return ss.map { s in guard let g = s.geo?.gid, let to = new[g] else { return s }; var n = s; n.geo?.gid = to; return n }
    }
    /// Graphs sized for their page: numbers, ticks and arrows on a booklet page or a whiteboard are smaller in page units
    /// by its scale, like the pens are.
    static func sized(_ ss: [Stroke], unit: Double) -> [Stroke] {
        let u: Double? = unit > 1.001 ? unit : nil
        guard ss.contains(where: { $0.kind == "axes" && abs(($0.geo?.u ?? 1) - (u ?? 1)) > 1e-9 }) else { return ss }
        var axes: [String: ShapeGeo] = [:]
        let out = ss.map { s -> Stroke in
            guard s.kind == "axes", var g = s.geo else { return s }
            g.u = u
            if let id = g.gid { axes[id] = g }
            return Shapes.withGeo(s, g)
        }
        return refit(refillAll(out.map { s in
            guard s.kind == "plot", let A = axes[s.geo?.gid ?? ""] else { return s }
            return place(s, on: A)
        }), gid: nil, solve: false)
    }
    /// What the precision eraser left of a curve: each piece is still the curve, over the stretch that's left of it.
    static func keep(_ bits: [Stroke], of s: Stroke, on A0: ShapeGeo?) -> [Stroke] {
        guard s.kind == "plot", let g0 = s.geo, g0.polar != true, var A = A0 else { return bits }
        Shapes.normAxes(&A)
        let m = Shapes.AxMap(g: A)
        guard m.sx != 0 else { return bits }
        return bits.enumerated().map { k, b in
            let x = Geo.ptsBox(b.pts), p = A.xmin! + (x[0] - A.ox!) / m.sx, q = A.xmin! + (x[2] - A.ox!) / m.sx
            var g = unfit(g0); g.x0 = min(p, q); g.x1 = max(p, q)
            if k < bits.count - 1 { g.eqLabel = nil; g.la = nil }       // the equation stays on one of them
            var n = b; n.kind = "plot"; n.geo = g; n.orig = "plot"
            return n
        }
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
            if a == 0 {
                if b != 0, lo <= 0, hi >= 0 { out.append((xs[i - 1], 0)) }      // (lying along the axis isn't crossing it)
            } else if b == 0 {
                if i == N, lo <= 0, hi >= 0 { out.append((xs[i], 0)) }
            } else if (a < 0) != (b < 0), abs(a) < R, abs(b) < R {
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
        let m = Shapes.AxMap(g: A), d = g.data ?? [], r = 3.4 / (A.u ?? 1)
        g.u = A.u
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
    /// `solve` false when only the graph changed (moved, stretched): the fits themselves stay, so they're not worked out
    /// again for every step of the drag.
    static func refit(_ strokes: [Stroke], gid: String?, solve: Bool = true) -> [Stroke] {
        guard strokes.contains(where: { $0.kind == "pts" }) else { return strokes }
        var out = strokes
        let axes = Dictionary(strokes.compactMap { s -> (String, ShapeGeo)? in guard s.kind == "axes", let g = s.geo, let id = g.gid else { return nil }; return (id, g) }, uniquingKeysWith: { a, _ in a })
        var fns: [String: F] = [:]
        for (i, s) in out.enumerated() where s.kind == "plot" && s.geo?.fit != nil && (gid == nil || s.geo?.gid == gid) {
            guard var g = s.geo, let A0 = axes[g.gid ?? ""], let src = g.src, let p = out.first(where: { $0.id == src && $0.kind == "pts" }) else { continue }
            var A = A0; Shapes.normAxes(&A)
            let d = p.geo?.data ?? []
            let xs = stride(from: 0, to: d.count - 1, by: 2).map { d[$0] }, ys = stride(from: 1, to: d.count, by: 2).map { d[$0] }
            if !solve, g.r2 != nil {
            } else if let r = Fits.fit(g.fit ?? "lin", xs, ys) {
                g.tpl = "custom"; g.expr = r.expr; g.r2 = r.r2; g.fitK = r.kind; g.deg = nil
            } else { g.tpl = "custom"; g.expr = ""; g.r2 = nil; g.fitK = nil }      // no fit, no line
            if g.ext == true || xs.isEmpty { g.x0 = A.xmin; g.x1 = A.xmax } else { g.x0 = xs.min(); g.x1 = xs.max() }
            var n = s; n.geo = g
            out[i] = place(n, on: A)
            if g.r2 != nil { fns[src] = fn(g) }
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
        let u = CGFloat(s.geo?.u ?? 1)
        ctx.setLineWidth(1.2 / u); ctx.setLineDash(phase: 0, lengths: [3 / u, 3 / u])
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
        let u = g.u ?? 1
        if let kp = g.kp {
            let small: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: CGFloat(10 / u), weight: .medium), .foregroundColor: col]
            ctx.setFillColor(col.cgColor)
            var i = 0
            while i + 3 < kp.count {
                let x = kp[i], y = kp[i + 1], r = 2.6 / u
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
                let t = "(\(num(kp[i + 2])), \(num(kp[i + 3])))" as NSString, w = Double(t.size(withAttributes: small).width)
                t.draw(at: CGPoint(x: x + 4 / u + w > pageEdge ? x - 4 / u - w : x + 4 / u, y: y - 15 / u), withAttributes: small)
                i += 4
            }
        }
        if let la = g.la, la.count >= 2 {
            let edge = la.count >= 3 ? la[2] : 0
            let t = label(g) as NSString
            let at: [NSAttributedString.Key: Any] = [.font: UIFont.italicSystemFont(ofSize: CGFloat(12 / u)), .foregroundColor: col]
            let sz = t.size(withAttributes: at)
            let o = labelSpot(la, w: Double(sz.width), h: Double(sz.height), u: u)
            // a soft white chip so the label reads over grid lines and other curves
            let chip = CGRect(x: o.x - 4 / u, y: o.y - 1 / u, width: Double(sz.width) + 8 / u, height: Double(sz.height) + 2 / u)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: chip, cornerRadius: chip.height / 2).cgPath); ctx.fillPath()
            t.draw(at: CGPoint(x: o.x, y: o.y), withAttributes: at)
            if edge != 0 { let r = 2.6 / u; ctx.setFillColor(col.cgColor); ctx.fillEllipse(in: CGRect(x: la[0] - r, y: la[1] - r, width: r * 2, height: r * 2)) }
        }
        ctx.restoreGState()
    }
    /// How far right labels may reach (the page's edge, less a little).
    static let pageEdge = Double(Ink.PW) - 4
    /// The words beside a curve: its equation, with an arrow when it's pinned where the curve leaves the graph.
    static func label(_ g: ShapeGeo) -> String {
        let edge = (g.la?.count ?? 0) >= 3 ? g.la![2] : 0
        return (g.polar == true ? "r = " : "y = ") + pretty(text(g), polar: g.polar == true) + (edge > 0 ? " ↑" : edge < 0 ? " ↓" : "")
    }
    /// Where the label goes (its top-left corner): beside the curve's end, or over/under the spot where it leaves the
    /// graph; above the end when it would run off the page.
    static func labelSpot(_ la: [Double], w: Double, h: Double, u: Double) -> (x: Double, y: Double) {
        let edge = la.count >= 3 ? la[2] : 0
        var x = edge == 0 ? la[0] + 8 / u : la[0] - w / 2
        var y = edge > 0 ? la[1] - h - 7 / u : edge < 0 ? la[1] + 7 / u : la[1] - h / 2
        if x + w > pageEdge { x = pageEdge - w; if edge == 0 { y = la[1] - h - 7 / u } }
        if x < 4 / u { x = 4 / u }
        if y < 2 / u { y = la[1] + 7 / u }
        return (x, y)
    }

    /// An equation as it reads on paper: x², √, π, ×, −.
    static func pretty(_ e: String, polar: Bool = false) -> String {
        var s = e
        for (a, b) in [("sqrt(", "√("), ("arcsin(", "sin⁻¹("), ("arccos(", "cos⁻¹("), ("arctan(", "tan⁻¹("), ("asin(", "sin⁻¹("), ("acos(", "cos⁻¹("), ("atan(", "tan⁻¹("),
                       ("exp(", "e^("), ("pi", "π")] { s = s.replacingOccurrences(of: a, with: b) }
        // ^2 and ^(2) → ², ^3 and ^(3) → ³ (not the 2 of ^25), 2*x → 2x
        let c = Array(s)
        func digit(_ k: Int) -> Bool { k >= 0 && k < c.count && (c[k].isNumber || c[k] == ".") }
        /// A letter on its own (a variable, x or π), not the end of "sin".
        func lone(_ k: Int) -> Bool { k >= 0 && k < c.count && c[k].isLetter && (k == 0 || !c[k - 1].isLetter) }
        var o = "", i = 0
        while i < c.count {
            if c[i] == "^", i + 1 < c.count {
                let open = c[i + 1] == "(", k = open ? i + 2 : i + 1
                if k < c.count, c[k] == "2" || c[k] == "3", open ? (k + 1 < c.count && c[k + 1] == ")") : !digit(k + 1) {
                    o += c[k] == "2" ? "²" : "³"; i = open ? k + 2 : k + 1; continue
                }
            }
            switch c[i] {
            case "*" where i + 1 < c.count && c[i + 1].isLetter && (lone(i - 1) || (i >= 2 && c[i - 2] == "_")):       // ax, a sin(x)
                if i + 2 < c.count, c[i + 2].isLetter { o += " " }
            case "*": if !(digit(i - 1) && i + 1 < c.count && (c[i + 1].isLetter || c[i + 1] == "(" || c[i + 1] == "√")) { o += "×" }
            case "/": o += "÷"
            case "-": o += "−"
            case "x" where polar: o += "θ"
            default: o.append(c[i])
            }
            i += 1
        }
        return o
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
        let mid = X.reduce(0, +) / Double(max(1, X.count))
        for i in X.indices { let x = X[i] - mid, y = Y[i]; var p = 1.0; for k in 0..<5 { s[k] += p; p *= x }; t[0] += y * x * x; t[1] += y * x; t[2] += y }
        let M = [[s[4], s[3], s[2]], [s[3], s[2], s[1]], [s[2], s[1], s[0]]]
        var D = det3(M); if D == 0 { D = 1e-12 }
        func r(_ j: Int) -> Double { det3(M.enumerated().map { i, row in row.enumerated().map { k, v in k == j ? t[i] : v } }) / D }
        // (worked out around the middle of the x's, then moved back: far from 0 the sums lose too many digits)
        let a = r(0), b = r(1), c = r(2)
        var g = ShapeGeo(); g.tpl = "quad"; g.a = a; g.b = b - 2 * a * mid; g.c = a * mid * mid - b * mid + c; return g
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
        guard Double(mono) / Double(n - 1) > 0.85, abs(b.0 - a.0) > 16 / (A.u ?? 1) else { return nil }
        let m = Shapes.AxMap(g: A)
        guard m.sx != 0, m.sy != 0 else { return nil }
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
        let st = Shapes.xStep(A)
        var x0 = X.first!, x1 = X.last!
        if gridsnap, st > 0 { func sn(_ v: Double) -> Double { abs(v - (v / st).rounded() * st) < st * 0.35 ? (v / st).rounded() * st : v }; x0 = sn(x0); x1 = sn(x1) }
        if x1 <= x0 { x0 = X.first!; x1 = X.last! }
        g.gid = A.gid; g.x0 = x0; g.x1 = x1
        g.a = g.a.map(tidy); g.b = g.b.map(tidy); g.c = g.c.map(tidy); g.d = g.d.map(tidy)
        return g
    }
}
