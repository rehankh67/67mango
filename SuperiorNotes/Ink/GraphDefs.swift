import Foundation

/// A variable or function of the notebook, for use in any graph's equations: a = 2, b = 3a, f(x) = sin(x) + a.
struct GraphDef: Codable, Equatable, Identifiable {
    var n: String                       // its name: a letter, or a letter with an index (v_0)
    var e: String                       // its number, or what it's worked out from
    var fn: Bool? = nil                 // a function of x
    var lo: Double? = nil, hi: Double? = nil      // how far its slider goes (nil = −10 to 10)
    var id: String { n }
    /// A plain number: it has a slider.
    var number: Double? { fn == true ? nil : Double(e) }
}

/// Names in equations. A curve keeps what the names in it stand for (ShapeGeo.defs: "a" → "2", "f()" → "sin(x)+a"), so it
/// draws the same anywhere: on its own page, copied into another notebook, in an export.
enum GraphDefs {
    /// Letters that mean something else already.
    static let taken: Set<String> = ["x", "y", "e"]
    /// Names offered for a new variable, in order.
    static let letters = ["a", "b", "c", "d", "k", "m", "n", "h", "p", "q", "r", "s", "t", "u", "v", "w", "g", "i", "j", "l", "o", "z", "f"]

    static func map(_ l: [GraphDef]) -> [String: String] {
        Dictionary(l.map { ($0.n + ($0.fn == true ? "()" : ""), $0.e) }, uniquingKeysWith: { a, _ in a })
    }
    /// The names an equation uses, in order, each once. `known`: names with more than one letter.
    static func names(_ src: String, known: Set<String> = []) -> [String] {
        let c = Plots.plain(src), long = known.filter { $0.count > 1 }.map(Array.init).sorted { $0.count > $1.count }
        var out: [String] = [], i = 0
        func has(_ w: [Character]) -> Bool { i + w.count <= c.count && Array(c[i..<(i + w.count)]) == w }
        while i < c.count {
            guard c[i].isLetter else { i += 1; continue }
            if let w = Plots.funcs.first(where: { has(Array($0)) }) { i += w.count; continue }
            if has(["p", "i"]) { i += 2; continue }
            if let w = long.first(where: has) { if !out.contains(String(w)) { out.append(String(w)) }; i += w.count; continue }
            var w = String(c[i]); i += 1
            // an index: v_0
            if i + 1 < c.count, c[i] == "_", c[i + 1].isLetter || c[i + 1].isNumber {
                w += "_"; i += 1
                if c[i].isNumber { while i < c.count, c[i].isNumber { w.append(c[i]); i += 1 } } else { w.append(c[i]); i += 1 }
            }
            if !taken.contains(w), !out.contains(w) { out.append(w) }
        }
        return out
    }
    private static func known(_ m: [String: String]) -> Set<String> { Set(m.keys.map { $0.hasSuffix("()") ? String($0.dropLast(2)) : $0 }) }
    /// What an equation needs, with what those need in turn.
    static func used(_ src: String, _ all: [String: String]) -> [String: String] {
        let k = known(all)
        var out: [String: String] = [:], todo = names(src, known: k)
        while let n = todo.popLast() {
            for key in [n, n + "()"] where out[key] == nil {
                if let e = all[key] { out[key] = e; todo += names(e, known: k) }
            }
        }
        return out
    }
    /// Names an equation uses that nothing gives a value to yet.
    static func missing(_ src: String, _ all: [String: String]) -> [String] {
        let k = known(all)
        var seen = Set<String>(), todo = names(src, known: k), out: [String] = []
        while !todo.isEmpty {
            let n = todo.removeFirst()
            guard seen.insert(n).inserted else { continue }
            if let e = all[n] ?? all[n + "()"] { todo += names(e, known: k) } else { out.append(n) }
        }
        return out
    }
    /// The same, with 1 for every name that has no value yet (what a new slider starts at).
    static func filled(_ src: String, _ all: [String: String]) -> [String: String] {
        var m = all
        for n in missing(src, all) { m[n] = "1" }
        return m
    }
    /// What a variable comes to. Nil when it can't be worked out (it needs itself, or has an x in it).
    static func value(_ n: String, _ all: [String: String]) -> Double? {
        guard let e = all[n], let f = Plots.parse(e, defs: all) else { return nil }
        let a = f(0.37), b = f(5.81)
        return a.isFinite && a == b ? a : nil
    }
    /// A name that can be given to something new: one letter, or one with an index.
    static func clean(_ s: String) -> String? {
        let t = s.lowercased().trimmingCharacters(in: .whitespaces)
        return names(t) == [t] ? t : nil
    }
    static func free(_ l: [GraphDef], fn: Bool = false) -> String {
        let used = Set(l.map(\.n)), order = fn ? ["f", "g", "h"] + letters : letters
        return order.first { !used.contains($0) } ?? "a_\(l.count)"
    }
    /// A slider's ends: wide enough for the number it has.
    static func ends(_ d: GraphDef) -> (Double, Double) {
        let v = d.number ?? 0
        let lo = d.lo ?? -10, hi = d.hi ?? 10
        return (min(lo, v), max(hi, v, min(lo, v) + 1e-6))
    }
}

/// Pieces of an equation put back together: a name next to a letter keeps a × between them (a·sin isn't asin).
extension GraphDefs {
    static func join(_ toks: [String], names: Set<String>) -> String {
        var o = ""
        for (i, t) in toks.enumerated() {
            if i > 0, let a = toks[i - 1].last, let b = t.first, a.isLetter || a.isNumber && toks[i - 1].contains("_"), b.isLetter || b.isNumber && names.contains(toks[i - 1]),
               names.contains(toks[i - 1]) || names.contains(t) { o += "*" }
            o += t
        }
        return o
    }
}

// MARK: - ticks that set themselves
extension Shapes {
    /// Tick steps for a graph that picks its own (geo.auto): as many as fit its size with room for the numbers, and of the
    /// steps that do, the one the lines on it land on most (where they cross the axes, turn, start and end, and its points).
    static func autoSteps(_ g0: ShapeGeo, curves: [ShapeGeo] = [], points: [Double] = []) -> ShapeGeo {
        var g = g0; normAxes(&g)
        let u = g.u ?? 1, fs = (g.fs ?? 11) / u
        var xs: [Double] = [], ys: [Double] = []
        for c in curves.prefix(12) where c.off != true {
            if c.polar == true {
                let f = Plots.fn(c), a = c.t0 ?? 0, b = c.t1 ?? 2 * .pi
                let far = (0...120).map { abs(f(a + (b - a) * Double($0) / 120)) }.filter(\.isFinite).max()
                if let far { xs.append(far) }
                continue
            }
            guard g.polar != true else { continue }
            for p in Plots.keyPoints(c, g) { xs.append(p.0); ys.append(p.1) }
            for e in [c.x0, c.x1] { if let e, e > g.xmin!, e < g.xmax! { xs.append(e) } }
        }
        var i = 0
        while i + 1 < points.count, i < 80 { xs.append(points[i]); ys.append(points[i + 1]); i += 2 }
        /// `text`: how much room a number takes along the axis.
        func pick(_ lo: Double, _ hi: Double, _ len: Double, _ marks: [Double], pi: Bool, text: (Double) -> Double) -> Double {
            let span = hi - lo
            guard span > 0, span.isFinite, len > 0 else { return 1 }
            let marks = marks.filter { $0.isFinite && $0 >= lo && $0 <= hi && abs($0) > span * 1e-6 }, ideal = 44 / u
            var list: [Double] = []
            if pi { list = [1.0 / 6, 0.25, 0.5, 1, 2, 5, 10, 20, 50, 100] }
            else { let e = floor(log10(span)); for k in -3...1 { for d in [1.0, 2, 2.5, 5] { list.append(Double(String(format: "%g", d * pow(10, e + Double(k)))) ?? d * pow(10, e + Double(k))) } } }
            var best: (Double, Double)?
            for s in list where span / s >= 1.999 && span / s <= 60 {
                let gap = len * s / span, need = text(s)
                guard gap >= need else { continue }
                let hit = marks.isEmpty ? 0 : Double(marks.filter { abs($0 / s - ($0 / s).rounded()) < 0.02 }.count) / Double(marks.count)
                let odd = String(format: "%.1e", s).hasPrefix("2.5") ? 0.3 : 0
                let score = abs(log2(gap / ideal)) + odd - 0.9 * hit
                if best == nil || score < best!.1 - 1e-9 { best = (s, score) }
            }
            // no room for a number at every tick: the fewest ticks there can be (the numbers are thinned out when drawn)
            return best?.0 ?? list.filter { span / $0 >= 1.999 }.max() ?? niceStep(span)
        }
        if g.polar == true {
            let R = abs(g.xmax!)
            g.xstep = pick(0, R, abs(g.xe! - g.ox!) / 2, xs, pi: false) { s in fs * 0.62 * Double(tickText(R, s).count) + 8 / u }
            g.ystep = g.xstep
            return g
        }
        let k = g.pix == true ? Double.pi : 1
        g.xstep = pick(g.xmin! / k, g.xmax! / k, abs(g.xe! - g.ox!), xs.map { $0 / k }, pi: g.pix == true) { s in
            let n = g.pix == true ? 3 : max(tickText(g.xmin!, s).count, tickText(g.xmax!, s).count)
            return fs * 0.62 * Double(n) + 9 / u
        }
        g.ystep = pick(g.ymin!, g.ymax!, abs(g.ye! - g.oy!), ys, pi: false) { _ in max(fs * 1.25 + 8 / u, 22 / u) }
        return g
    }
}
