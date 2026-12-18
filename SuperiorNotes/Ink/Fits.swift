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
            return Result(kind: kind, expr: polyExpr(c), r2: r2(Y, X.map { x in c.enumerated().reduce(0) { $0 + $1.element * pow(x, Double($1.offset)) } }), params: d + 1)
        case "exp":
            guard n >= 2, Y.allSatisfy({ $0 > 0 }), let c = poly(X, Y.map { log($0) }, 1) else { return nil }
            let a = exp(c[0]), b = c[1]
            return Result(kind: kind, expr: "\(num(a))*exp(\(num(b))*x)", r2: r2(Y, X.map { a * exp(b * $0) }), params: 2)
        case "pow":
            guard n >= 2, X.allSatisfy({ $0 > 0 }), Y.allSatisfy({ $0 > 0 }), let c = poly(X.map { log($0) }, Y.map { log($0) }, 1) else { return nil }
            let a = exp(c[0]), b = c[1]
            return Result(kind: kind, expr: "\(num(a))*x^(\(num(b)))", r2: r2(Y, X.map { a * pow($0, b) }), params: 2)
        case "log":
            guard n >= 2, X.allSatisfy({ $0 > 0 }), let c = poly(X.map { log($0) }, Y, 1) else { return nil }
            return Result(kind: kind, expr: "\(num(c[0]))\(signed(c[1]))*ln(x)", r2: r2(Y, X.map { c[0] + c[1] * log($0) }), params: 2)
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

    /// y = a sin(bx + c) + d: for each frequency in a sweep, the best a, c, d come straight from a linear fit of
    /// y on sin bx, cos bx and 1; the frequency with the smallest error wins.
    static func sine(_ X: [Double], _ Y: [Double]) -> Result? {
        let n = X.count
        guard n >= 4, let lo = X.min(), let hi = X.max(), hi > lo else { return nil }
        let span = hi - lo
        let xs = X.sorted()
        var gap = span
        for i in 1..<xs.count where xs[i] - xs[i - 1] > 1e-12 { gap = min(gap, xs[i] - xs[i - 1]) }
        let pMin = max(2 * gap, span / 50), pMax = span * 2
        guard pMax > pMin else { return nil }
        var best: (b: Double, A: Double, B: Double, d: Double, e: Double)?
        let steps = 160
        for k in 0...steps {
            let period = pMin * pow(pMax / pMin, Double(k) / Double(steps)), b = 2 * .pi / period
            let rows = X.map { [sin(b * $0), cos(b * $0), 1.0] }
            guard let c = lsq(rows, Y) else { continue }
            var e = 0.0
            for (i, r) in rows.enumerated() { let f = c[0] * r[0] + c[1] * r[1] + c[2]; e += (Y[i] - f) * (Y[i] - f) }
            if best == nil || e < best!.e { best = (b, c[0], c[1], c[2], e) }
        }
        guard let s = best else { return nil }
        let a = hypot(s.A, s.B), c = atan2(s.B, s.A)
        let pred = X.map { a * sin(s.b * $0 + c) + s.d }
        return Result(kind: "sin", expr: "\(num(a))*sin(\(num(s.b))*x\(signed(c)))\(signed(s.d))", r2: r2(Y, pred), params: 4)
    }

    /// Polynomial coefficients c0 + c1 x + … + cd x^d.
    static func poly(_ X: [Double], _ Y: [Double], _ d: Int) -> [Double]? {
        lsq(X.map { x in (0...d).map { pow(x, Double($0)) } }, Y)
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

    /// A number for an equation: about 4 significant figures, never in e-notation.
    static func num(_ v: Double) -> String {
        guard v.isFinite else { return "0" }
        if v == 0 { return "0" }
        let d = max(0, min(8, 3 - Int(floor(log10(abs(v))))))
        var s = String(format: "%.\(d)f", v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s == "-0" ? "0" : s
    }
    /// "+3" or "-3".
    static func signed(_ v: Double) -> String { let t = num(abs(v)); return (v < 0 && t != "0" ? "-" : "+") + t }
    static func polyExpr(_ c: [Double]) -> String {
        var out = ""
        for p in stride(from: c.count - 1, through: 0, by: -1) {
            let v = c[p]
            if num(abs(v)) == "0" && !(p == 0 && out.isEmpty) { continue }
            let body = p == 0 ? num(abs(v)) : (num(abs(v)) == "1" ? "" : num(abs(v)) + "*") + (p == 1 ? "x" : "x^(\(p))")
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
