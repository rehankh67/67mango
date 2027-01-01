import Foundation

/// Arithmetic that carries its units: "4.5 kN / 12 mm²" is 375 MPa, and adding a length to a force is an error instead
/// of a number. Works on typed text and on handwriting that's been read (·, ×, ÷, ², common misreadings).
enum Units {
    /// What a quantity is made of: powers of metre, kilogram, second, ampere, kelvin, mole.
    struct Dim: Hashable {
        var m = 0.0, kg = 0.0, s = 0.0, A = 0.0, K = 0.0, mol = 0.0
        static let none = Dim()
        static func + (a: Dim, b: Dim) -> Dim { Dim(m: a.m + b.m, kg: a.kg + b.kg, s: a.s + b.s, A: a.A + b.A, K: a.K + b.K, mol: a.mol + b.mol) }
        static func * (a: Dim, n: Double) -> Dim { Dim(m: a.m * n, kg: a.kg * n, s: a.s * n, A: a.A * n, K: a.K * n, mol: a.mol * n) }
        func same(_ o: Dim) -> Bool { abs(m - o.m) + abs(kg - o.kg) + abs(s - o.s) + abs(A - o.A) + abs(K - o.K) + abs(mol - o.mol) < 1e-9 }
    }
    struct Unit { var f: Double; var d: Dim; var off = 0.0 }          // SI value = x·f + off
    struct Quantity { var v: Double; var d: Dim }                     // in SI base units
    struct Fail: Error, Equatable { var why: String }
    struct Answer: Equatable { var main: String; var also: [String]; var note: String? = nil }

    // MARK: the units
    private static let N = Dim(m: 1, kg: 1, s: -2), Pa = Dim(m: -1, kg: 1, s: -2), J = Dim(m: 2, kg: 1, s: -2), W = Dim(m: 2, kg: 1, s: -3)
    private static let V = Dim(m: 2, kg: 1, s: -3, A: -1), C = Dim(s: 1, A: 1), ohm = Dim(m: 2, kg: 1, s: -3, A: -2), F = Dim(m: -2, kg: -1, s: 4, A: 2)
    private static let H = Dim(m: 2, kg: 1, s: -2, A: -2), T = Dim(kg: 1, s: -2, A: -1), Wb = Dim(m: 2, kg: 1, s: -2, A: -1)
    private static let L = Dim(m: 1), M = Dim(kg: 1), S = Dim(s: 1), vel = Dim(m: 1, s: -1), vol = Dim(m: 3), per = Dim(s: -1)
    /// These take SI prefixes (k, M, m, µ…).
    static let metric: [String: Unit] = [
        "m": Unit(f: 1, d: L), "g": Unit(f: 1e-3, d: M), "s": Unit(f: 1, d: S), "A": Unit(f: 1, d: Dim(A: 1)), "K": Unit(f: 1, d: Dim(K: 1)), "mol": Unit(f: 1, d: Dim(mol: 1)),
        "N": Unit(f: 1, d: N), "Pa": Unit(f: 1, d: Pa), "J": Unit(f: 1, d: J), "W": Unit(f: 1, d: W), "V": Unit(f: 1, d: V), "C": Unit(f: 1, d: C),
        "Ω": Unit(f: 1, d: ohm), "ohm": Unit(f: 1, d: ohm), "F": Unit(f: 1, d: F), "H": Unit(f: 1, d: H), "Hz": Unit(f: 1, d: per), "T": Unit(f: 1, d: T), "Wb": Unit(f: 1, d: Wb),
        "L": Unit(f: 1e-3, d: vol), "l": Unit(f: 1e-3, d: vol), "eV": Unit(f: 1.602176634e-19, d: J), "rad": Unit(f: 1, d: .none), "bar": Unit(f: 1e5, d: Pa),
        "Nm": Unit(f: 1, d: J), "Wh": Unit(f: 3600, d: J), "Ah": Unit(f: 3600, d: C), "Ns": Unit(f: 1, d: Dim(m: 1, kg: 1, s: -1)),
    ]
    static let plain: [String: Unit] = [
        "min": Unit(f: 60, d: S), "h": Unit(f: 3600, d: S), "hr": Unit(f: 3600, d: S), "hrs": Unit(f: 3600, d: S), "sec": Unit(f: 1, d: S), "day": Unit(f: 86400, d: S), "days": Unit(f: 86400, d: S), "yr": Unit(f: 31_557_600, d: S),
        "atm": Unit(f: 101_325, d: Pa), "psi": Unit(f: 6894.757293168, d: Pa), "ksi": Unit(f: 6_894_757.293168, d: Pa), "psf": Unit(f: 47.88025898, d: Pa), "mmHg": Unit(f: 133.322387415, d: Pa),
        "lbf": Unit(f: 4.4482216152605, d: N), "kip": Unit(f: 4448.2216152605, d: N), "kips": Unit(f: 4448.2216152605, d: N), "ozf": Unit(f: 0.27801385095, d: N), "kgf": Unit(f: 9.80665, d: N),
        "lb": Unit(f: 0.45359237, d: M), "lbs": Unit(f: 0.45359237, d: M), "lbm": Unit(f: 0.45359237, d: M), "oz": Unit(f: 0.028349523125, d: M), "slug": Unit(f: 14.593902937206, d: M), "slugs": Unit(f: 14.593902937206, d: M),
        "tonne": Unit(f: 1000, d: M), "ton": Unit(f: 907.18474, d: M),
        "in": Unit(f: 0.0254, d: L), "inch": Unit(f: 0.0254, d: L), "inches": Unit(f: 0.0254, d: L), "ft": Unit(f: 0.3048, d: L), "feet": Unit(f: 0.3048, d: L), "yd": Unit(f: 0.9144, d: L), "mi": Unit(f: 1609.344, d: L), "mil": Unit(f: 2.54e-5, d: L),
        "gal": Unit(f: 0.003785411784, d: vol), "mph": Unit(f: 0.44704, d: vel), "kph": Unit(f: 1 / 3.6, d: vel), "kmh": Unit(f: 1 / 3.6, d: vel), "fps": Unit(f: 0.3048, d: vel), "knot": Unit(f: 0.514444444444, d: vel), "knots": Unit(f: 0.514444444444, d: vel),
        "cal": Unit(f: 4.184, d: J), "kcal": Unit(f: 4184, d: J), "Btu": Unit(f: 1055.05585262, d: J), "BTU": Unit(f: 1055.05585262, d: J), "hp": Unit(f: 745.69987158227, d: W),
        "ft-lb": Unit(f: 1.3558179483314, d: J), "ft-lbf": Unit(f: 1.3558179483314, d: J), "lb-ft": Unit(f: 1.3558179483314, d: J), "in-lb": Unit(f: 0.1129848290276, d: J), "lb-in": Unit(f: 0.1129848290276, d: J), "in-lbf": Unit(f: 0.1129848290276, d: J),
        "deg": Unit(f: .pi / 180, d: .none), "°": Unit(f: .pi / 180, d: .none), "rev": Unit(f: 2 * .pi, d: .none), "rpm": Unit(f: 2 * .pi / 60, d: per), "RPM": Unit(f: 2 * .pi / 60, d: per), "%": Unit(f: 0.01, d: .none),
        "°C": Unit(f: 1, d: Dim(K: 1), off: 273.15), "degC": Unit(f: 1, d: Dim(K: 1), off: 273.15), "°F": Unit(f: 5.0 / 9, d: Dim(K: 1), off: 459.67 * 5 / 9), "degF": Unit(f: 5.0 / 9, d: Dim(K: 1), off: 459.67 * 5 / 9), "°R": Unit(f: 5.0 / 9, d: Dim(K: 1)),
    ]
    private static let prefix: [Character: Double] = ["p": 1e-12, "n": 1e-9, "u": 1e-6, "µ": 1e-6, "μ": 1e-6, "m": 1e-3, "c": 1e-2, "d": 1e-1, "k": 1e3, "M": 1e6, "G": 1e9, "T": 1e12]
    static func unit(_ s: String) -> Unit? {
        if let u = plain[s] ?? metric[s] { return u }
        if let p = s.first, let k = prefix[p], let u = metric[String(s.dropFirst())] { return Unit(f: u.f * k, d: u.d) }
        return nil
    }

    // MARK: reading
    private enum Tok: Equatable { case num(Double), word(String), op(Character) }
    private static let supers: [Character: Character] = ["⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁻": "-"]
    private static func tokens(_ s0: String) throws -> [Tok] {
        var s = ""
        // ² → ^2
        var up = false
        for c in s0 {
            if let d = supers[c] { if !up { s += "^"; up = true }; s.append(d) } else { up = false; s.append(c) }
        }
        for (a, b) in [("×", "*"), ("·", "*"), ("⋅", "*"), ("•", "*"), ("∙", "*"), ("÷", "/"), ("−", "-"), ("–", "-"), ("º", "°"), ("**", "^"), ("√", "sqrt"), ("Ω", "Ω"), ("→", " to "), ("->", " to "), ("=?", ""), ("½", " 1/2"), ("¼", " 1/4"), ("¾", " 3/4")] { s = s.replacingOccurrences(of: a, with: b) }
        s = s.replacingOccurrences(of: "° C", with: "°C").replacingOccurrences(of: "° F", with: "°F")
        let c = Array(s); var i = 0, out: [Tok] = []
        func digit(_ k: Int) -> Bool { k < c.count && c[k].isASCII && c[k].isNumber }
        while i < c.count {
            let ch = c[i]
            if ch.isWhitespace { i += 1; continue }
            if digit(i) || (ch == "." && digit(i + 1)) {
                var n = ""
                while i < c.count, digit(i) || c[i] == "." || (c[i] == "," && digit(i + 1) && digit(i + 2) && digit(i + 3) && !digit(i + 4)) { if c[i] != "," { n.append(c[i]) }; i += 1 }
                // 2e3, 2E-3 (never the start of a unit such as eV)
                if i < c.count, c[i] == "e" || c[i] == "E", digit(i + 1) || (i + 1 < c.count && (c[i + 1] == "-" || c[i + 1] == "+") && digit(i + 2)) {
                    n.append("e"); i += 1; if !digit(i) { n.append(c[i]); i += 1 }
                    while digit(i) { n.append(c[i]); i += 1 }
                }
                guard let v = Double(n) else { throw Fail(why: "“\(n)” isn't a number") }
                // 3/8 in, 1 1/2 in: a fraction as it's written for inches, not a division by 8 in
                if v == v.rounded(), i < c.count, c[i] == "/", digit(i + 1), out.last != .op("^"), out.last != .op("/") {
                    var j = i + 1, b = ""; while digit(j) { b.append(c[j]); j += 1 }
                    var k = j; while k < c.count, c[k].isWhitespace { k += 1 }
                    var whole: Double?
                    if case .num(let w)? = out.last, w == w.rounded(), !(out.count > 1 && out[out.count - 2] == .op("^")) { whole = w }
                    if let d = Double(b), [2, 3, 4, 8, 16, 32, 64].contains(d), v < d, whole != nil || k < c.count && c[k].isLetter && unit(String(c[k...].prefix { $0.isLetter })) != nil {
                        i = j
                        if let whole { out[out.count - 1] = .num(whole + v / d) } else { out.append(.num(v / d)) }
                        continue
                    }
                }
                out.append(.num(v)); continue
            }
            if ch.isLetter || ch == "°" || ch == "%" {
                var w = String(ch); i += 1
                if ch != "%" {
                    while i < c.count, c[i].isLetter { w.append(c[i]); i += 1 }
                    // ft-lb and friends are one unit
                    if i + 1 < c.count, c[i] == "-", c[i + 1].isLetter {
                        var j = i + 1, t = w + "-"; while j < c.count, c[j].isLetter { t.append(c[j]); j += 1 }
                        if plain[t] != nil { w = t; i = j }
                    }
                }
                out.append(.word(w))
                // mm2, m/s2: a digit right after a unit is its power
                // (5ft3in: the 3 belongs to the inches)
                func smaller() -> Bool {
                    var k = i + 1; while k < c.count, c[k].isWhitespace { k += 1 }
                    let n = k < c.count ? String(c[k...].prefix { $0.isLetter }) : ""
                    guard let a = unit(w), let b = unit(n) else { return false }
                    return a.d.same(b.d) && b.f < a.f && [L, M, S].contains { $0.same(a.d) }
                }
                if digit(i), !digit(i + 1), !(i + 1 < c.count && c[i + 1] == "."), unit(w) != nil, !smaller() { out += [.op("^"), .num(Double(c[i].wholeNumberValue ?? 1))]; i += 1 }
                continue
            }
            if "+-*/^()=".contains(ch) { out.append(.op(ch)); i += 1; continue }
            throw Fail(why: "Can't read “\(ch)”")
        }
        return out
    }
    static let funcs: Set<String> = ["sqrt", "sin", "cos", "tan", "asin", "acos", "atan", "ln", "log", "abs", "exp"]

    private struct Parser {
        var t: [Tok]; var i = 0
        var temps = 0, terms = 0            // temperatures with a zero of their own, and how many numbers there are
        var off: Double?                    // the only number is a °C or °F: its zero
        // what turns are counted in: Hz is turns a second, rpm and rad/s are angles a second (2π apart)
        var hertz = false, angle = false, pi = false
        var radians = false                 // sin(30): no ° or rad written
        var peek: Tok? { i < t.count ? t[i] : nil }
        mutating func eat(_ c: Character) -> Bool { if peek == .op(c) { i += 1; return true }; return false }
        mutating func sum() throws -> Quantity {
            var a = try product()
            while let p = peek, p == .op("+") || p == .op("-") {
                i += 1
                let b = try product()
                guard a.d.same(b.d) else { throw Fail(why: "Can't \(p == .op("+") ? "add" : "subtract") \(Units.kind(b.d)) \(p == .op("+") ? "to" : "from") \(Units.kind(a.d))") }
                a.v += p == .op("+") ? b.v : -b.v
            }
            return a
        }
        mutating func product() throws -> Quantity {
            var a = try power()
            while let p = peek {
                if p == .op("*") { i += 1; let b = try power(); a = Quantity(v: a.v * b.v, d: a.d + b.d) }
                else if p == .op("/") {
                    i += 1; let b = try power()
                    guard b.v != 0 else { throw Fail(why: "Can't divide by zero") }
                    a = Quantity(v: a.v / b.v, d: a.d + b.d * -1)
                }
                else if p == .op("(") { let b = try power(); a = Quantity(v: a.v * b.v, d: a.d + b.d) }
                else if case .num = p { let b = try power(); a = Quantity(v: a.v * b.v, d: a.d + b.d) }
                else if case .word(let w) = p, w != "to", w != "as" { let b = try power(); a = Quantity(v: a.v * b.v, d: a.d + b.d) }
                else { break }
            }
            return a
        }
        mutating func power() throws -> Quantity {
            if eat("-") { let q = try power(); return Quantity(v: -q.v, d: q.d) }
            if eat("+") { return try power() }
            var a = try atom()
            if eat("^") {
                let neg = eat("-")
                var e: Double
                if case .num(let v)? = peek { e = v; i += 1 } else if peek == .op("(") { let q = try atom(); guard q.d.same(.none) else { throw Fail(why: "A power can't have units") }; e = q.v } else { throw Fail(why: "A power is missing") }
                if neg { e = -e }
                a = Quantity(v: pow(a.v, e), d: a.d * e)
                guard a.v.isFinite, abs(e) <= 30 || a.d == .none else { throw Fail(why: "That power has no answer") }
            }
            return a
        }
        mutating func atom() throws -> Quantity {
            switch peek {
            case .op("(")?:
                i += 1; let q = try sum()
                guard eat(")") || peek == nil else { throw Fail(why: "A bracket isn't closed") }
                // (3 + 4) kN: the unit after a bracket belongs to it
                return q
            case .num(let v)?:
                i += 1; terms += 1
                var x = v
                // 12^2 mm: the power is the number's
                if peek == .op("^"), i + 1 < t.count, case .num(let e) = t[i + 1] { i += 2; x = pow(x, e) }
                else if peek == .op("^"), i + 2 < t.count, t[i + 1] == .op("-"), case .num(let e) = t[i + 2] { i += 3; x = pow(x, -e) }
                guard case .word(let w)? = peek, let u = Units.unit(w) else { return Quantity(v: x, d: .none) }
                var q = try units(x), last = u
                // 5 ft 3 in, 1 h 30 min: one length or time in two units
                while q.d.same(u.d), [Units.L, Units.M, Units.S].contains(where: { $0.same(u.d) }), case .num(let y)? = peek, i + 1 < t.count, case .word(let w2) = t[i + 1],
                      let u2 = Units.unit(w2), u2.d.same(u.d), u2.f < last.f, !(i + 2 < t.count && t[i + 2] == .op("^")) { i += 2; q.v += y * u2.f; last = u2 }
                return q
            case .word(let w)?:
                if Units.funcs.contains(w) { i += 1; return try function(w) }
                if w == "pi" || w == "π" { i += 1; terms += 1; pi = true; return Quantity(v: .pi, d: .none) }
                if w.hasPrefix("π") || w.hasPrefix("pi"), Units.unit(w) == nil { pi = true; t[i] = .word(String(w.dropFirst(w.hasPrefix("π") ? 1 : 2))); return Quantity(v: .pi, d: .none) }
                if Units.unit(w) != nil { return try units(1) }
                throw Fail(why: "Don't know the unit “\(w)”")
            case .op(let c)?: throw Fail(why: "Something's missing before “\(c)”")
            case nil: throw Fail(why: "It ends too soon")
            }
        }
        /// The units written after a number, as one thing: "12 N/mm^2", "3 kg m/s^2".
        mutating func units(_ x: Double) throws -> Quantity {
            var q = Quantity(v: x, d: .none), sign = 1.0, first = true, count = 0
            var zero: Double?
            while true {
                guard case .word(let w)? = peek, let u = Units.unit(w) else { break }
                i += 1; count += 1
                if w.hasSuffix("Hz") { hertz = true } else if Units.turns.contains(w) { angle = true }
                var e = 1.0
                if peek == .op("^") {
                    if i + 1 < t.count, case .num(let v) = t[i + 1] { e = v; i += 2 }
                    else if i + 2 < t.count, t[i + 1] == .op("-"), case .num(let v) = t[i + 2] { e = -v; i += 3 }
                    else { break }
                    guard abs(e) <= 30 else { throw Fail(why: "That power is too big") }
                }
                if first, u.off != 0, e == 1 { zero = u.off }
                q.v *= pow(u.f, e * sign); q.d = q.d + u.d * (e * sign)
                first = false
                // carries on only into another unit ("/ 2 m" is a division)
                if let p = peek, p == .op("*") || p == .op("/"), i + 1 < t.count, case .word(let n) = t[i + 1], Units.unit(n) != nil {
                    i += 1
                    // "N/m*s": only what follows the slash directly is under it
                    sign = p == .op("/") ? -1 : 1
                } else if case .word(let n)? = peek, Units.unit(n) != nil { /* kg m/s²: written side by side */ } else { break }
            }
            if count == 1, let z = zero { temps += 1; off = z }
            return q
        }
        mutating func function(_ f: String) throws -> Quantity {
            let had = (angle, pi); angle = false; pi = false
            let q = peek == .op("(") ? try atom() : try power()
            if ["sin", "cos", "tan"].contains(f), !angle, !pi { radians = true }
            angle = had.0; pi = had.1 || pi
            if f == "sqrt" { guard q.v >= 0 else { throw Fail(why: "Can't take the root of a negative number") }; return Quantity(v: q.v.squareRoot(), d: q.d * 0.5) }
            if f == "abs" { return Quantity(v: Swift.abs(q.v), d: q.d) }
            guard q.d.same(.none) else { throw Fail(why: "\(f) needs a plain number or an angle, not \(Units.kind(q.d))") }
            let v: Double
            switch f {
            case "sin": v = sin(q.v); case "cos": v = cos(q.v); case "tan": v = tan(q.v)
            case "asin": v = asin(q.v); case "acos": v = acos(q.v); case "atan": v = atan(q.v)
            case "ln": v = Foundation.log(q.v); case "log": v = log10(q.v)
            default: v = Foundation.exp(q.v)
            }
            guard v.isFinite else { throw Fail(why: "\(f) has no answer there") }
            return Quantity(v: v, d: .none)
        }
    }

    // MARK: answering
    /// "4.5 kN / 12 mm²", or with the units you want: "12 in to mm".
    static func solve(_ text: String) -> Result<Answer, Fail> {
        // "P = 5 kN / 2 m²": the name isn't part of the sum
        var parts = text.components(separatedBy: "=")
        func digits(_ p: String) -> Bool { p.contains { $0.isNumber } }
        func named(_ p: String) -> Bool {
            // F1, σ_max: one word is a name even when it could be a unit
            let n = p.trimmingCharacters(in: .whitespaces)
            if n.first?.isLetter == true, n.allSatisfy({ $0.isLetter || $0.isNumber || "_'′,".contains($0) }), parts.dropFirst().contains(where: digits) { return true }
            guard let w = p.split(whereSeparator: \.isWhitespace).first, w.first?.isLetter == true, !funcs.contains(String(w.prefix { $0.isLetter })), case .failure = sum(p) else { return false }
            return true
        }
        while parts.count > 1, named(parts[0]) || !digits(parts[0]) && parts.dropFirst().contains(where: digits) { parts.removeFirst() }
        return sum(parts.joined(separator: "="))
    }
    private static let turns: Set<String> = ["rpm", "RPM", "rev", "rad", "deg", "°"]
    private static func sum(_ text: String) -> Result<Answer, Fail> {
        do {
            // what's after "=" is an answer someone already wrote; the sum is before it
            var toks = try tokens(text)
            if let e = toks.firstIndex(of: .op("=")) { toks = Array(e == 0 ? toks.dropFirst() : toks[..<e]) }
            guard !toks.isEmpty else { return .failure(Fail(why: "Nothing to work out")) }
            var want: (String, Unit)?, wantHz = false, wantAngle = false
            if let k = toks.lastIndex(where: { $0 == .word("to") || $0 == .word("as") }), k > 0 {
                var p = Parser(t: Array(toks[(k + 1)...]))
                guard !p.t.isEmpty else { return .failure(Fail(why: "To what unit?")) }
                let q = try p.units(1)
                guard p.i == p.t.count else { return .failure(Fail(why: "Don't know that unit")) }
                wantHz = p.hertz; wantAngle = p.angle
                want = (label(p.t), Unit(f: q.v, d: q.d, off: p.off ?? 0))
                toks = Array(toks[..<k])
            }
            var p = Parser(t: toks)
            var q = try p.sum()
            guard p.i == p.t.count else { return .failure(Fail(why: "Can't read all of that")) }
            var note: String?
            if p.temps == 1, p.terms == 1, let z = p.off { q.v += z }                  // one temperature: its real value
            else if p.temps > 0 { note = "Temperatures are counted as differences" }
            guard q.v.isFinite else { return .failure(Fail(why: "That has no answer")) }
            if p.radians { note = "Angles without ° are counted as radians" }
            let rate = q.d.same(per) && !p.pi
            if let (name, u) = want {
                if rate, p.hertz != p.angle { if p.hertz, wantAngle { q.v *= 2 * .pi } else if p.angle, wantHz { q.v /= 2 * .pi } }
                guard u.d.same(q.d) else { return .failure(Fail(why: "\(name) can't measure \(kind(q.d))")) }
                // one temperature converts to where it sits on the other scale; a worked-out one is a difference
                return .success(Answer(main: num((q.v - (p.terms == 1 ? u.off : 0)) / u.f) + " " + name, also: [], note: note))
            }
            if rate, p.hertz != p.angle {
                let w = p.hertz ? q.v * 2 * .pi : q.v, hz = pre(w / (2 * .pi), "Hz", only: [("G", 1e9), ("M", 1e6), ("k", 1e3), ("", 1)]), rpm = num(w * 30 / .pi) + " rpm"
                return .success(Answer(main: p.hertz ? hz : num(w) + " rad/s", also: p.hertz ? [rpm] : [rpm, hz], note: note))
            }
            let l = q.d.same(Dim(K: 1)) && p.terms > 1 ? [num(q.v) + " K (or °C)", num(q.v * 1.8) + " °F"] : shown(q)
            return .success(Answer(main: l[0], also: Array(l.dropFirst()), note: note))
        } catch let f as Fail { return .failure(f) } catch { return .failure(Fail(why: "Can't read that")) }
    }
    private static func label(_ t: [Tok]) -> String {
        var s = ""
        for x in t {
            switch x {
            case .num(let v): s += Int(exactly: v).map(sup) ?? "^" + num(v)
            case .word(let w): if let l = s.last, l.isLetter || "⁰¹²³⁴⁵⁶⁷⁸⁹".contains(l) { s += "·" }; s += w
            case .op("^"): break
            case .op("*"): s += "·"
            case .op("-"): s += "⁻"
            case .op(let c): s.append(c)
            }
        }
        return s
    }
    private static func sup(_ n: Int) -> String { String(n).map { c -> String in c == "-" ? "⁻" : String(Array("⁰¹²³⁴⁵⁶⁷⁸⁹")[c.wholeNumberValue ?? 0]) }.joined() }

    /// Five digits that matter, without a tail of zeros.
    static func num(_ v: Double) -> String {
        if v == 0 { return "0" }
        guard v.isFinite else { return v.isNaN ? "–" : v > 0 ? "∞" : "-∞" }
        let a = abs(v)
        if a >= 1e7 || a < 1e-4 {
            let e = Int(floor(log10(a))), m = v / pow(10, Double(e))
            return trim(String(format: "%.4f", m)) + "×10" + sup(e)
        }
        return trim(String(format: "%.\(max(0, 4 - Int(floor(log10(a)))))f", v))
    }
    private static func trim(_ s: String) -> String {
        guard s.contains(".") else { return s }
        var t = s; while t.last == "0" { t.removeLast() }; if t.last == "." { t.removeLast() }
        return t == "-0" ? "0" : t
    }
    /// With the prefix that keeps the number between 1 and 1000.
    private static func pre(_ v: Double, _ u: String, power n: Double = 1, only: [(String, Double)] = [("G", 1e9), ("M", 1e6), ("k", 1e3), ("", 1), ("m", 1e-3), ("µ", 1e-6), ("n", 1e-9), ("p", 1e-12)]) -> String {
        for (p, f) in only where abs(v) >= pow(f, n) * 0.99999999 { return num(v / pow(f, n)) + " " + p + u }
        let l = only.last!; return num(v / pow(l.1, n)) + " " + l.0 + u
    }
    static func kind(_ d: Dim) -> String {
        let l: [(Dim, String)] = [(.none, "a plain number"), (L, "a length"), (M, "a mass"), (S, "a time"), (N, "a force"), (Pa, "a stress or pressure"), (J, "an energy or moment"), (W, "a power"),
                                  (L * 2, "an area"), (vol, "a volume"), (vel, "a speed"), (Dim(m: 1, s: -2), "an acceleration"), (V, "a voltage"), (Dim(A: 1), "a current"), (ohm, "a resistance"),
                                  (C, "a charge"), (Dim(K: 1), "a temperature"), (Dim(m: -3, kg: 1), "a density"), (per, "a frequency"), (Dim(m: 1, kg: 1, s: -1), "a momentum")]
        return l.first { $0.0.same(d) }?.1 ?? "[\(base(d))]"
    }
    private static func base(_ d: Dim) -> String {
        let l = [("kg", d.kg), ("m", d.m), ("s", d.s), ("A", d.A), ("K", d.K), ("mol", d.mol)].filter { abs($0.1) > 1e-9 }
        func one(_ n: String, _ e: Double) -> String { e == 1 ? n : e == e.rounded() ? n + sup(Int(e)) : n + "^" + num(e) }
        let up = l.filter { $0.1 > 0 }.map { one($0.0, $0.1) }, down = l.filter { $0.1 < 0 }.map { one($0.0, -$0.1) }
        if up.isEmpty { return l.map { one($0.0, $0.1) }.joined(separator: "·") }
        return up.joined(separator: "·") + (down.isEmpty ? "" : down.count == 1 ? "/" + down[0] : "/(" + down.joined(separator: "·") + ")")
    }
    /// The answer in the units people use for it, then the other common ones.
    static func shown(_ q: Quantity) -> [String] {
        let v = q.v, d = q.d
        func u(_ n: String) -> String { let x = unit(n)!; return num(v / x.f) + " " + n }
        let len: [(String, Double)] = [("k", 1e3), ("", 1), ("m", 1e-3), ("µ", 1e-6), ("n", 1e-9)]
        if d.same(.none) { return [num(v)] }
        if d.same(N) { return [pre(v, "N"), u("lbf")] }
        if d.same(Pa) { return [pre(v, "Pa"), abs(v) >= 6.894757e6 ? u("ksi") : u("psi")] }
        if d.same(J) { return [pre(v, "J"), pre(v, "N·m"), u("ft-lb")] }
        if d.same(W) { return [pre(v, "W"), u("hp")] }
        if d.same(L) { return [pre(v, "m", only: len), abs(v) >= 0.3048 ? u("ft") : u("in")] }
        if d.same(L * 2) { return [abs(v) >= 0.01 ? num(v) + " m²" : num(v * 1e6) + " mm²", num(v / 0.00064516) + " in²"] }
        if d.same(vol) { return [abs(v) >= 0.1 ? num(v) + " m³" : abs(v) >= 1e-5 ? num(v * 1e3) + " L" : num(v * 1e9) + " mm³", num(v / 1.6387064e-5) + " in³"] }
        if d.same(L * 4) { return [num(v * 1e12) + " mm⁴", num(v / 4.162314256e-7) + " in⁴"] }
        if d.same(M) { return [abs(v) >= 1 ? num(v) + " kg" : pre(v * 1e3, "g", only: [("", 1), ("m", 1e-3), ("µ", 1e-6)]), u("lb")] }
        if d.same(S) { return [abs(v) >= 1 ? num(v) + " s" : pre(v, "s", only: [("", 1), ("m", 1e-3), ("µ", 1e-6), ("n", 1e-9)])] + (abs(v) >= 3600 ? [u("h")] : abs(v) >= 60 ? [u("min")] : []) }
        if d.same(vel) { return [num(v) + " m/s", num(v * 3.6) + " km/h", u("mph")] }
        if d.same(Dim(m: 1, s: -2)) { return [num(v) + " m/s²", num(v / 0.3048) + " ft/s²"] }
        if d.same(Dim(m: -3, kg: 1)) { return [num(v) + " kg/m³", num(v / 1000) + " g/cm³"] }
        if d.same(Dim(kg: 1, s: -2)) { return [pre(v, "N/m"), num(v / 175.12683524647) + " lbf/in"] }
        if d.same(Dim(K: 1)) { return [num(v) + " K", num(v - 273.15) + " °C", num(v * 1.8 - 459.67) + " °F"] }
        if d.same(per) { return [num(v) + " 1/s"] }
        for (x, n) in [(V, "V"), (Dim(A: 1), "A"), (ohm, "Ω"), (C, "C"), (F, "F"), (H, "H"), (T, "T"), (Wb, "Wb")] where d.same(x) { return [pre(v, n)] }
        return [num(v) + " " + base(d)]
    }
}
