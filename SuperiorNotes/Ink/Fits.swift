import Foundation

/// Curve fits through points (least squares): straight line, polynomials, exponential, power, log and sine,
/// or the best of them. Each gives an equation the graph can plot and its R².
enum Fits {
    static let kinds: [(String, String)] = [("lin", "Linear"), ("quad", "Quadratic"), ("cubic", "Cubic"), ("exp", "Exponential"),
                                            ("pow", "Power"), ("log", "Log"), ("sin", "Sine"), ("best", "Best")]
    struct Result { var kind: String; var expr: String; var r2: Double; var params: Int }

    /// The fit of `kind` through the points, or nil when it can't be made (too few points, or the points don't
    /// suit it: an exponential needs positive y, a power curve positive x and y, a log curve positive x).
    static func fit(_ kind: String, _ xs: [Double], _ ys: [Double]) -> Result? {
        guard xs.count == ys.count else { return nil }
        let pts = zip(xs, ys).filter { $0.0.isFinite && $0.1.isFinite }
        let X = pts.map(\.0), Y = pts.map(\.1), n = X.count
        switch kind {
        case "best": return best(X, Y)
        case "lin", "quad", "cubic":
            let d = kind == "lin" ? 1 : kind == "quad" ? 2 : 3
            guard n >= d + 1, let c = poly(X, Y, d) else { return nil }
            return Result(kind: kind, expr: short(X) { polyExpr(c, $0) }, r2: r2(Y, X.map { x in c.enumerated().reduce(0) { $0 + $1.element * pow(x, Double($1.offset)) } }), params: d + 1)
        case "exp":
            guard n >= 2, Y.allSatisfy({ $0 > 0 }), let c = poly(X, Y.map { log($0) }, 1) else { return nil }
            let a = exp(c[0]), b = c[1]
            return Result(kind: kind, expr: short(X) { "\(num(a, $0))*exp(\(num(b, $0))*x)" }, r2: r2(Y, X.map { a * exp(b * $0) }), params: 2)
        case "pow":
            guard n >= 2, X.allSatisfy({ $0 > 0 }), Y.allSatisfy({ $0 > 0 }), let c = poly(X.map { log($0) }, Y.map { log($0) }, 1) else { return nil }
            let a = exp(c[0]), b = c[1]
            return Result(kind: kind, expr: short(X) { "\(num(a, $0))*x^(\(num(b, $0)))" }, r2: r2(Y, X.map { a * pow($0, b) }), params: 2)
        case "log":
            guard n >= 2, X.allSatisfy({ $0 > 0 }), let c = poly(X.map { log($0) }, Y, 1) else { return nil }
            return Result(kind: kind, expr: short(X) { "\(num(c[0], $0))\(signed(c[1], $0))*ln(x)" }, r2: r2(Y, X.map { c[0] + c[1] * log($0) }), params: 2)
        case "sin": return sine(X, Y)
        default: return nil
        }
    }

    /// The fit with the highest adjusted R² (so extra terms have to earn their place).
    static func best(_ X: [Double], _ Y: [Double]) -> Result? {
        let n = Double(X.count)
        var top: (Result, Double)?
        for k in ["lin", "quad", "cubic", "exp", "pow", "log", "sin"] {
            guard var r = fit(k, X, Y), n > Double(r.params) else { continue }
            let adj = 1 - (1 - r.r2) * (n - 1) / (n - Double(r.params))
            if top == nil || adj > top!.1 + 1e-9 { r.kind = k; top = (r, adj) }
        }
        return top?.0
    }

    /// The equation with as few figures as it takes to draw the same line: 4 usually, more when x is far from 0 (years:
    /// 0.3x² − 1206x + … needs them all, or the curve misses its points).
    static func short(_ X: [Double], _ make: (Int) -> String) -> String {
        guard let full = Plots.parse(make(14)) else { return make(4) }
        let want = X.map(full), lo = want.min() ?? 0, hi = want.max() ?? 0
        let close = max((hi - lo) * 0.002, max(abs(lo), abs(hi)) * 1e-9, 1e-12)
        for n in 4..<14 {
            let e = make(n)
            guard let f = Plots.parse(e) else { continue }
            if zip(X, want).allSatisfy({ abs(f($0) - $1) <= close }) { return e }
        }
        return make(14)
    }

    /// y = a sin(bx + c) + d: for each frequency in a sweep, the best a, c, d come straight from a linear fit of
    /// y on sin bx, cos bx and 1; the frequency with the smallest error wins, then it's narrowed down.
    static func sine(_ X: [Double], _ Y: [Double]) -> Result? {
        let n = X.count
        guard n >= 4, let lo = X.min(), let hi = X.max(), hi > lo else { return nil }
        let span = hi - lo, mid = (lo + hi) / 2, xs = X.sorted()
        var gap = span
        for i in 1..<xs.count where xs[i] - xs[i - 1] > 1e-12 { gap = min(gap, xs[i] - xs[i - 1]) }
        let fMax = 1 / max(2 * gap, span / 50), fMin = 1 / (span * 2)
        guard fMax > fMin else { return nil }
        typealias Try = (b: Double, A: Double, B: Double, d: Double, e: Double)
        func at(_ fr: Double) -> Try? {
            let b = 2 * .pi * fr
            var M = [[Double]](repeating: [0, 0, 0], count: 3), v = [0.0, 0, 0], yy = 0.0
            for i in 0..<n {
                let t = b * (X[i] - mid), s = sin(t), c = cos(t), y = Y[i]
                M[0][0] += s * s; M[0][1] += s * c; M[0][2] += s; M[1][1] += c * c; M[1][2] += c
                v[0] += s * y; v[1] += c * y; v[2] += y; yy += y * y
            }
            M[1][0] = M[0][1]; M[2][0] = M[0][2]; M[2][1] = M[1][2]; M[2][2] = Double(n)
            guard let c = solve(M, v) else { return nil }
            return (b, c[0], c[1], c[2], yy - c[0] * v[0] - c[1] * v[1] - c[2] * v[2])
        }
        // steps small enough that the sweep can't step over the right one (a quarter of a wave across the points)
        let df = 0.25 / span
        var best: Try?, fr = fMin
        while fr <= fMax + df / 2 { let f = min(fr, fMax); if let q = at(f), best == nil || q.e < best!.e { best = q }; fr += df }
        guard var s = best else { return nil }
        var a = max(fMin / 2, s.b / (2 * .pi) - df), b = min(fMax, s.b / (2 * .pi) + df)
        for _ in 0..<30 {
            let p = a + (b - a) * 0.382, q = a + (b - a) * 0.618
            guard let ep = at(p), let eq = at(q) else { break }
            if ep.e < eq.e { b = q; if ep.e < s.e { s = ep } } else { a = p; if eq.e < s.e { s = eq } }
        }
        let amp = hypot(s.A, s.B)
        var c = atan2(s.B, s.A) - s.b * mid
        c -= (c / (2 * .pi)).rounded() * 2 * .pi
        let pred = X.map { amp * sin(s.b * $0 + c) + s.d }
        // (a phase or shift of 0 isn't written)
        if abs(c) < 1e-5 { c = 0 }
        let d = abs(s.d) < 1e-7 * amp ? 0 : s.d
        return Result(kind: "sin", expr: short(X) { "\(num(amp, $0))*sin(\(num(s.b, $0))*x\(c == 0 ? "" : signed(c, $0)))\(d == 0 ? "" : signed(d, $0))" }, r2: r2(Y, pred), params: 4)
    }

    /// Polynomial coefficients c0 + c1 x + … + cd x^d. Worked out around the middle of the x's and then moved back:
    /// with x in the thousands the sums for x⁴ and x⁶ lose every digit that matters.
    static func poly(_ X: [Double], _ Y: [Double], _ d: Int) -> [Double]? {
        guard let lo = X.min(), let hi = X.max() else { return nil }
        let mid = (lo + hi) / 2, h = hi > lo ? (hi - lo) / 2 : 1
        guard let q = lsq(X.map { x in (0...d).map { pow((x - mid) / h, Double($0)) } }, Y) else { return nil }
        // q(t) with t = (x − mid) / h, multiplied out
        var out = [0.0], base = [1.0]
        for k in 0...d {
            if k > 0 {
                var nb = [Double](repeating: 0, count: base.count + 1)
                for (i, v) in base.enumerated() { nb[i] -= v * mid / h; nb[i + 1] += v / h }
                base = nb
            }
            while out.count < base.count { out.append(0) }
            for (i, v) in base.enumerated() { out[i] += q[k] * v }
        }
        // what's left of a power that isn't there (1e-16 x³) is rounding, not part of the curve
        let big = max(abs(lo), abs(hi), 1e-300), size = Y.map(abs).max() ?? 1
        for i in out.indices where abs(out[i]) * pow(big, Double(i)) < 1e-11 * max(size, 1e-300) { out[i] = 0 }
        return out
    }
    /// Least squares through the normal equations.
    static func lsq(_ rows: [[Double]], _ y: [Double]) -> [Double]? {
        guard let m = rows.first?.count, m > 0, rows.count >= m else { return nil }
        var A = Array(repeating: Array(repeating: 0.0, count: m), count: m), b = Array(repeating: 0.0, count: m)
        for (r, v) in zip(rows, y) { for i in 0..<m { b[i] += r[i] * v; for j in 0..<m { A[i][j] += r[i] * r[j] } } }
        return solve(A, b)
    }
    /// Gaussian elimination with partial pivoting; nil when the system is singular.
    static func solve(_ A0: [[Double]], _ b0: [Double]) -> [Double]? {
        var A = A0, b = b0
        let n = b.count
        let scale = A.flatMap { $0 }.map(abs).max() ?? 1
        for c in 0..<n {
            guard let p = (c..<n).max(by: { abs(A[$0][c]) < abs(A[$1][c]) }), abs(A[p][c]) > 1e-12 * max(1, scale) else { return nil }
            A.swapAt(c, p); b.swapAt(c, p)
            for r in (c + 1)..<n where r < n {
                let f = A[r][c] / A[c][c]
                for k in c..<n { A[r][k] -= f * A[c][k] }
                b[r] -= f * b[c]
            }
        }
        var x = Array(repeating: 0.0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = b[r]
            for k in (r + 1)..<n where k < n { s -= A[r][k] * x[k] }
            x[r] = s / A[r][r]
        }
        return x.allSatisfy({ $0.isFinite }) ? x : nil
    }
    static func r2(_ Y: [Double], _ P: [Double]) -> Double {
        guard !Y.isEmpty else { return 0 }
        let m = Y.reduce(0, +) / Double(Y.count)
        var ss = 0.0, st = 0.0
        for (y, p) in zip(Y, P) { ss += (y - p) * (y - p); st += (y - m) * (y - m) }
        return st < 1e-15 ? (ss < 1e-15 ? 1 : 0) : 1 - ss / st
    }

    /// A number for an equation: about 4 significant figures (or `sig`), never in e-notation.
    static func num(_ v: Double, _ sig: Int = 4) -> String {
        guard v.isFinite else { return "0" }
        if v == 0 { return "0" }
        let d = max(0, min(sig + 4, sig - 1 - Int(floor(log10(abs(v))))))
        var s = String(format: "%.\(d)f", v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s == "-0" ? "0" : s
    }
    /// "+3" or "-3".
    static func signed(_ v: Double, _ sig: Int = 4) -> String { let t = num(abs(v), sig); return (v < 0 && t != "0" ? "-" : "+") + t }
    static func polyExpr(_ c: [Double], _ sig: Int = 4) -> String {
        var out = ""
        for p in stride(from: c.count - 1, through: 0, by: -1) {
            let v = c[p]
            if num(abs(v), sig) == "0" && !(p == 0 && out.isEmpty) { continue }
            let body = p == 0 ? num(abs(v), sig) : (num(abs(v), sig) == "1" ? "" : num(abs(v), sig) + "*") + (p == 1 ? "x" : "x^(\(p))")
            out += out.isEmpty ? (v < 0 ? "-" : "") + body : (v < 0 ? "-" : "+") + body
        }
        return out.isEmpty ? "0" : out
    }

    /// Points read from pasted or imported text: CSV, tabs, or spaces; a header row is skipped.
    static func points(fromText t: String) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for line in t.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: { $0 == "," || $0 == "\t" || $0 == ";" || $0 == " " }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard parts.count >= 2, let x = Double(parts[0]), let y = Double(parts[1]), x.isFinite, y.isFinite else { continue }
            out.append((x, y))
        }
        return out
    }
}
