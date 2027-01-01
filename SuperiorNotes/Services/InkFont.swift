import Foundation
import CoreGraphics

/// A simple single-line handwriting font, so add-ons and Claude can write in ink instead of typed text.
/// Each glyph is drawn on a grid: x 0…4, y 0 (cap top) … 6 (baseline) … 8 (descender). Strokes split by "|".
enum InkFont {
    static let glyphs: [Character: String] = [
        "A": "0,6 2,0 4,6|1,3.6 3,3.6", "B": "0,6 0,0 3,0 4,1 4,2 3,3 0,3|3,3 4,4 4,5 3,6 0,6", "C": "4,1 3,0 1,0 0,1 0,5 1,6 3,6 4,5",
        "D": "0,0 0,6 2.5,6 4,4.5 4,1.5 2.5,0 0,0", "E": "4,0 0,0 0,6 4,6|0,3 3,3", "F": "4,0 0,0 0,6|0,3 3,3",
        "G": "4,1 3,0 1,0 0,1 0,5 1,6 3,6 4,5 4,3.5 2.5,3.5", "H": "0,0 0,6|4,0 4,6|0,3 4,3", "I": "0.5,0 3.5,0|2,0 2,6|0.5,6 3.5,6",
        "J": "4,0 4,5 3,6 1,6 0,5", "K": "0,0 0,6|4,0 0,3.6|1.2,2.8 4,6", "L": "0,0 0,6 4,6", "M": "0,6 0,0 2,3.6 4,0 4,6",
        "N": "0,6 0,0 4,6 4,0", "O": "1,0 3,0 4,1 4,5 3,6 1,6 0,5 0,1 1,0", "P": "0,6 0,0 3,0 4,1 4,2 3,3 0,3",
        "Q": "1,0 3,0 4,1 4,5 3,6 1,6 0,5 0,1 1,0|2.5,4.5 4,6.4", "R": "0,6 0,0 3,0 4,1 4,2 3,3 0,3|2,3 4,6",
        "S": "4,1 3,0 1,0 0,1 0,2 1,3 3,3 4,4 4,5 3,6 1,6 0,5", "T": "0,0 4,0|2,0 2,6", "U": "0,0 0,5 1,6 3,6 4,5 4,0",
        "V": "0,0 2,6 4,0", "W": "0,0 1,6 2,2.5 3,6 4,0", "X": "0,0 4,6|4,0 0,6", "Y": "0,0 2,3 4,0|2,3 2,6", "Z": "0,0 4,0 0,6 4,6",
        "a": "4,3 3,2.5 1,2.5 0,3.5 0,5 1,6 3,6 4,5|4,2.5 4,6", "b": "0,0 0,6|0,4 1,2.5 3,2.5 4,3.5 4,5 3,6 1,6 0,5",
        "c": "4,3 3,2.5 1,2.5 0,3.5 0,5 1,6 3,6 4,5.5", "d": "4,0 4,6|4,4 3,2.5 1,2.5 0,3.5 0,5 1,6 3,6 4,5",
        "e": "0,4.2 4,4.2 4,3.5 3,2.5 1,2.5 0,3.5 0,5 1,6 3,6 4,5.5", "f": "3.5,0 2.5,0 1.5,1 1.5,6|0,2.5 3,2.5",
        "g": "4,4 3,2.5 1,2.5 0,3.5 0,4.5 1,5.5 3,5.5 4,4|4,2.5 4,7 3,8 1,8 0,7.3", "h": "0,0 0,6|0,4 1,2.5 3,2.5 4,3.5 4,6",
        "i": "2,2.5 2,6|2,1.1 2,1.3", "j": "2.5,2.5 2.5,7 1.5,8 0,7.5|2.5,1.1 2.5,1.3", "k": "0,0 0,6|3.5,2.5 0,4.5|1.2,3.8 3.8,6",
        "l": "1.5,0 1.5,5.3 2.3,6", "m": "0,6 0,2.5|0,3.5 1,2.5 2,3.5 2,6|2,3.5 3,2.5 4,3.5 4,6", "n": "0,6 0,2.5|0,3.8 1,2.5 3,2.5 4,3.5 4,6",
        "o": "1,2.5 3,2.5 4,3.5 4,5 3,6 1,6 0,5 0,3.5 1,2.5", "p": "0,2.5 0,8|0,3.5 1,2.5 3,2.5 4,3.5 4,5 3,6 1,6 0,5",
        "q": "4,2.5 4,8|4,3.5 3,2.5 1,2.5 0,3.5 0,5 1,6 3,6 4,5", "r": "0,2.5 0,6|0,4 1.5,2.5 3.5,2.5",
        "s": "3.8,3 3,2.5 1,2.5 0,3.2 1,4.2 3,4.3 4,5.1 3,6 1,6 0,5.5", "t": "1.5,0.8 1.5,5.3 2.3,6 3.3,6|0,2.5 3,2.5",
        "u": "0,2.5 0,5 1,6 3,6 4,5|4,2.5 4,6", "v": "0,2.5 2,6 4,2.5", "w": "0,2.5 1,6 2,3.5 3,6 4,2.5", "x": "0,2.5 4,6|4,2.5 0,6",
        "y": "0,2.5 2,6|4,2.5 1.5,8", "z": "0,2.5 4,2.5 0,6 4,6",
        "0": "1,0 3,0 4,1 4,5 3,6 1,6 0,5 0,1 1,0", "1": "1,1 2,0 2,6|0.8,6 3.2,6", "2": "0,1 1,0 3,0 4,1 4,2 0,6 4,6",
        "3": "0,0 4,0 2,2.5 3,2.5 4,3.5 4,5 3,6 1,6 0,5", "4": "3,6 3,0 0,4 4,4", "5": "4,0 0,0 0,2.7 3,2.7 4,3.7 4,5 3,6 1,6 0,5",
        "6": "3.5,0 1.5,0 0,2 0,5 1,6 3,6 4,5 4,4 3,3 0,3", "7": "0,0 4,0 1.5,6",
        "8": "1,3 0,2 0,1 1,0 3,0 4,1 4,2 3,3 1,3 0,4 0,5 1,6 3,6 4,5 4,4 3,3", "9": "4,3 1,3 0,2 0,1 1,0 3,0 4,1 4,4 2.5,6 0.5,6",
        ".": "2,5.7 2,6", ",": "2,5.5 1.4,7", "-": "0.5,3.5 3.5,3.5", "+": "0.5,3.5 3.5,3.5|2,2 2,5", "=": "0.5,2.8 3.5,2.8|0.5,4.4 3.5,4.4",
        "/": "3.5,0 0.5,6", "(": "2.5,0 1,2 1,4 2.5,6", ")": "1.5,0 3,2 3,4 1.5,6", ":": "2,2.8 2,3|2,5.8 2,6",
        "?": "0.5,1 1.5,0 3,0 4,1 4,2 2,3.5 2,4.5|2,5.8 2,6", "!": "2,0 2,4.3|2,5.8 2,6", "'": "2,0 2,1.5", "\"": "1.3,0 1.3,1.5|2.7,0 2.7,1.5",
        "°": "1.5,0 2.5,0 3,0.6 2.5,1.2 1.5,1.2 1,0.6 1.5,0", "*": "2,1.5 2,4.5|0.7,2.2 3.3,3.8|3.3,2.2 0.7,3.8",
        "<": "3.5,1.5 0.5,3.5 3.5,5.5", ">": "0.5,1.5 3.5,3.5 0.5,5.5", "π": "0,2.5 4,2.5|1.2,2.5 1.2,6|3,2.5 3,5.5 3.6,6",
        "%": "0,6 4,0|0.8,0.4 1.2,0.4 1.2,1.4 0.8,1.4 0.8,0.4|2.8,4.6 3.2,4.6 3.2,5.6 2.8,5.6 2.8,4.6", "&": "4,6 1,2 1,1 2,0 3,1 3,2 0,4.5 0,5.5 1,6 2.5,6 4,3.5",
        "#": "1.3,0.5 0.8,5.5|3.2,0.5 2.7,5.5|0,2 4,2|0,4 4,4", "_": "0,6.4 4,6.4", "[": "2.5,0 1,0 1,6 2.5,6", "]": "1.5,0 3,0 3,6 1.5,6",
        "Ω": "0,6 1.3,6 0.5,4.5 0.5,2 1.5,0.5 2.5,0.5 3.5,2 3.5,4.5 2.7,6 4,6", "μ": "0,2.5 0,8|0,5 1,6 3,6 4,5|4,2.5 4,6",
        "θ": "1,0 3,0 4,1.5 4,4.5 3,6 1,6 0,4.5 0,1.5 1,0|0,3 4,3", "Δ": "0,6 2,0 4,6 0,6", "τ": "0,2.5 4,2.5|2,2.5 2,6",
        "σ": "4,2.5 1.5,2.5 0,3.8 0,5 1,6 2.5,6 3.5,5 3.5,3.5 2.5,2.5",
        "α": "4,2.5 2.6,5.3 1.5,6 0.5,6 0,5 0,3.5 0.5,2.5 1.5,2.5 2.6,3.4 4,6", "β": "0,8 0,1.2 1,0 2.6,0 3.4,1 3,2.4 1.4,2.8 3.2,3 4,4.2 3.4,5.6 2,6 0,5.4",
        "γ": "0,2.5 1,2.6 2,5 2,7 1.6,8|4,2.5 2,5.2", "δ": "3.4,0.4 2,0 1,0.8 2.8,2.8 3.8,4.2 3,6 1,6 0,4.8 0.4,3.2 2,2.6", "ε": "3.6,2.9 2.5,2.5 1,2.6 0.5,3.4 1.2,4.1 2.6,4.1|1.2,4.1 0.3,4.9 0.9,5.9 2.4,6 3.7,5.5",
        "ζ": "1,0 3,0 1,2 0.2,4.2 1,5.4 2.8,6 3,7 2,7.8", "η": "0,2.5 0.6,3 0.6,6|0.6,3.6 1.8,2.5 3,2.7 3.4,3.8 3.4,8", "λ": "0.4,0 1.4,0.6 3.8,6|2,2.4 0,6", "ν": "0,2.5 0.8,2.6 1.6,6 3.8,2.5",
        "ρ": "0,8 0,3.8 1,2.5 3,2.5 4,3.5 4,5 3,6 1,6 0,5", "φ": "2.6,0.4 1.4,8|1.4,2.6 0.2,3.6 0.2,5 1.3,6 2.8,6 4,4.8 4,3.4 2.8,2.5 1.4,2.6", "ψ": "0,2.5 0.3,4.6 1.4,5.8 2.6,5.8 3.7,4.6 4,2.5|2,1 2,8",
        "ω": "0.8,2.5 0,4 0.3,5.6 1.2,6 2,5 2.8,6 3.7,5.6 4,4 3.2,2.5|2,5 2,3.9", "Σ": "4,0.6 4,0 0,0 2.2,3 0,6 4,6 4,5.3", "Φ": "1,1.3 3,1.3 4,2.4 4,3.8 3,4.8 1,4.8 0,3.8 0,2.4 1,1.3|2,0 2,6",
        "∂": "0.8,0.8 2,0 3.3,0.8 3.9,3 3.2,5.4 1.8,6 0.4,5.2 0.3,3.6 1.4,2.7 2.8,3 3.8,3.8", "∫": "3.6,0 2.8,-0.6 2,0.2 2,6.2 1.2,7 0.4,6.4", "√": "0,3.6 0.8,3.2 1.8,6 3.8,-0.4 4.6,-0.4",
        "·": "2,3.4 2,3.6", "×": "0.8,2.2 3.2,4.8|3.2,2.2 0.8,4.8", "÷": "0.5,3.5 3.5,3.5|2,2 2,2.2|2,4.8 2,5", "±": "0.5,2.6 3.5,2.6|2,1.1 2,4.1|0.5,5.4 3.5,5.4", "≤": "3.5,1 0.5,2.8 3.5,4.6|0.5,5.8 3.5,5.8", "≥": "0.5,1 3.5,2.8 0.5,4.6|0.5,5.8 3.5,5.8",
        "≈": "0.3,3 1.2,2.2 2.6,3 3.7,2.2|0.3,4.8 1.2,4 2.6,4.8 3.7,4", "≠": "0.5,2.8 3.5,2.8|0.5,4.4 3.5,4.4|2.9,1.4 1.1,5.8", "→": "0,3.5 4.4,3.5|3.2,2.3 4.4,3.5 3.2,4.7", "∞": "2.4,3.6 1.3,2.5 0.3,2.9 0.3,4.3 1.3,4.7 2.4,3.6 3.5,2.5 4.5,2.9 4.5,4.3 3.5,4.7 2.4,3.6",
        "{": "3,-0.3 2,0.2 2,2.4 1,3.1 2,3.8 2,6 3,6.5", "}": "1,-0.3 2,0.2 2,2.4 3,3.1 2,3.8 2,6 1,6.5", "|": "2,0 2,6.6", "~": "0.3,3.8 1.2,3 2.6,3.9 3.7,3.1", ";": "2,2.8 2,3|2,5.5 1.4,7", "²": "1,0.5 1.8,0 2.6,0.4 2.5,1.2 1,2.6 2.8,2.6", "³": "1,0.3 2.6,0 1.9,1.1 2.8,1.7 2.2,2.6 1,2.5", "′": "2.3,0 1.9,1.5",
    ]
    /// Strokes (lists of points in page units) for a text at x, y (top-left), with capitals `size` tall.
    static func strokes(_ text: String, x: Double, y: Double, size: Double, maxWidth: Double = 700) -> [[(Double, Double)]] {
        let k = size / 6, adv = 5.6 * k, space = 3.2 * k, lineH = 10.5 * k
        var out: [[(Double, Double)]] = []
        var cx = x, cy = y
        for line in text.components(separatedBy: "\n") {
            for word in line.split(separator: " ", omittingEmptySubsequences: false) {
                let w = Double(word.count) * adv
                if cx > x, cx + w > x + maxWidth { cx = x; cy += lineH }        // wrap whole words
                for ch in word {
                    if let g = glyphs[ch] ?? glyphs[Character(ch.uppercased())] {
                        for part in g.split(separator: "|") {
                            let pts = part.split(separator: " ").compactMap { p -> (Double, Double)? in
                                let v = p.split(separator: ",").compactMap { Double($0) }
                                return v.count == 2 ? (cx + v[0] * k, cy + v[1] * k) : nil
                            }
                            if pts.count == 1 { out.append([pts[0], (pts[0].0 + 0.01, pts[0].1 + 0.01)]) } else if pts.count > 1 { out.append(pts) }
                        }
                    }
                    cx += adv
                }
                cx += space
            }
            cx = x; cy += lineH
        }
        return out
    }
}

/// Handwriting and hand-drawn shapes for Claude: the same letters, but uneven like a person's — a slant that
/// drifts, a wandering baseline, letters of slightly different size and spacing, soft corners, a pen that
/// presses harder mid-stroke and lifts at the ends. Output: strokes as flat [x, y, pressure] lists.
enum Hand {
    struct RNG {
        var s: UInt64
        init(_ seed: UInt64) { s = seed &* 0x9E3779B97F4A7C15 | 1 }
        mutating func u() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 1_000_000) / 1_000_000 }
        mutating func n() -> Double { u() * 2 - 1 }
    }
    static func glyphWidth(_ g: String) -> (min: Double, max: Double) {
        var lo = 9.0, hi = -9.0
        for part in g.split(separator: "|") { for p in part.split(separator: " ") { if let v = Double(p.split(separator: ",").first ?? "") { lo = min(lo, v); hi = max(hi, v) } } }
        return lo > hi ? (0, 4) : (lo, hi)
    }
    /// Densify, round the corners a little, wobble gently, and give the stroke a pen pressure profile.
    static func ink(_ P: [(Double, Double)], k: Double, _ r: inout RNG, wobble: Double = 0.1) -> [Double] {
        guard let f = P.first else { return [] }
        if P.count == 1 {      // a dot: a tiny curl
            let a = r.u() * 6.28
            return [f.0, f.1, 0.5, f.0 + 0.5 * k * cos(a), f.1 + 0.5 * k * sin(a), 0.6, f.0 + 0.2 * k, f.1 + 0.6 * k, 0.4]
        }
        // round the corners the way a moving pen does (two passes of corner cutting)
        var P = P
        for _ in 0..<2 where P.count >= 3 {
            var Q = [P[0]]
            for i in 1..<P.count { let a = P[i - 1], b = P[i]; Q.append((0.75 * a.0 + 0.25 * b.0, 0.75 * a.1 + 0.25 * b.1)); Q.append((0.25 * a.0 + 0.75 * b.0, 0.25 * a.1 + 0.75 * b.1)) }
            Q.append(P[P.count - 1]); P = Q
        }
        var D: [(Double, Double)] = [P[0]]
        let step = max(0.5, 0.45 * k)
        for i in 1..<P.count {
            let a = P[i - 1], b = P[i], d = hypot(b.0 - a.0, b.1 - a.1), n = max(1, Int(d / step))
            for j in 1...n { let t = Double(j) / Double(n); D.append((a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)) }
        }
        // slow hand tremor
        var wx = 0.0, wy = 0.0
        var out: [Double] = []
        out.reserveCapacity(D.count * 3)
        let L = Double(D.count - 1)
        for (i, q) in D.enumerated() {
            wx = wx * 0.9 + wobble * k * r.n() * 0.35; wy = wy * 0.9 + wobble * k * r.n() * 0.35
            let t = L > 0 ? Double(i) / L : 0.5
            let p = 0.32 + 0.38 * pow(sin(.pi * min(1, max(0, t * 1.08 - 0.02))), 0.55) + 0.04 * r.n()
            out += [q.0 + wx, q.1 + wy, max(0.15, min(0.95, p))]
        }
        return out
    }

    static func write(_ text: String, x: Double, y: Double, size: Double, maxWidth: Double = 700, seed: UInt64? = nil) -> [[Double]] {
        var r = RNG(seed ?? UInt64.random(in: 1...UInt64.max >> 2))
        let k = size / 6
        let slant = 0.16 + 0.05 * r.n()                 // a right lean, the same for this note
        let lineH = 10.8 * k
        let amp = (0.25 + 0.15 * r.u()) * k, wave = (55 + 25 * r.u()) * k, phase = r.u() * 6.28
        var out: [[Double]] = []
        var cy = y
        for line in text.components(separatedBy: "\n") {
            var cx = x
            let tilt = 0.012 * r.n()                     // each line climbs or sinks a touch
            let words = line.split(separator: " ", omittingEmptySubsequences: false)
            for word in words {
                // measure, to wrap whole words
                var ww = 0.0
                for ch in word { if let g = InkFont.glyphs[ch] ?? InkFont.glyphs[Character(ch.uppercased())] { let w = glyphWidth(g); ww += (w.max - w.min + 1.3) * k } else { ww += 3 * k } }
                if cx > x, cx + ww > x + maxWidth { cx = x; cy += lineH }
                for ch in word {
                    guard let g = InkFont.glyphs[ch] ?? InkFont.glyphs[Character(ch.uppercased())] else { cx += 3 * k; continue }
                    let gw = glyphWidth(g)
                    let sc = 1 + 0.07 * r.n(), sx = 1 - 0.08 * r.u()      // a little taller or narrower each time
                    let base = cy + amp * sin((cx - x) / wave + phase) + (cx - x) * tilt + 0.2 * k * r.n()
                    let lean = slant + 0.04 * r.n()
                    let ox = cx - gw.min * k * sc * sx
                    for part in g.split(separator: "|") {
                        let pts: [(Double, Double)] = part.split(separator: " ").compactMap { p in
                            let v = p.split(separator: ",").compactMap { Double($0) }
                            guard v.count == 2 else { return nil }
                            let gx = v[0] * k * sc * sx, gy = (v[1] - 6) * k * sc        // from the baseline
                            return (ox + gx - gy * lean, base + 6 * k + gy)
                        }
                        let s = ink(pts, k: k, &r)
                        if !s.isEmpty { out.append(s) }
                    }
                    cx += ((gw.max - gw.min) * sx + 1.3 + 0.3 * r.n()) * k * sc
                }
                cx += (3.2 + 0.6 * r.n()) * k
            }
            cy += lineH * (1 + 0.04 * r.n())
        }
        return out
    }

    /// A line as a hand draws it: a slight bow, a little overshoot, faster in the middle.
    static func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ r: inout RNG, bow: Double = 1) -> [(Double, Double)] {
        let L = hypot(x2 - x1, y2 - y1), ux = (x2 - x1) / max(L, 1e-6), uy = (y2 - y1) / max(L, 1e-6)
        let b = L * 0.012 * bow * r.n(), o0 = L * 0.012 * r.u(), o1 = L * 0.02 * r.u()
        let n = max(8, Int(L / 3))
        return (0...n).map { j in
            let t = Double(j) / Double(n)
            let along = -o0 + (L + o0 + o1) * t, off = b * sin(.pi * t)
            return (x1 + ux * along - uy * off, y1 + uy * along + ux * off)
        }
    }
    /// The same id always gives the same wobble (so a mark doesn't shimmer when the page redraws).
    static func seed(_ id: String) -> UInt64 { var h: UInt64 = 1469598103934665603; for b in id.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }; return h }
    /// Strokes a hand-drawn shape into a context (pressure shown as a slightly thicker middle).
    static func stroke(_ flat: [[Double]], ctx: CGContext, width: CGFloat) {
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        for s in flat where s.count >= 6 {
            let n = s.count / 3
            for i in 1..<n {
                ctx.setLineWidth(width * CGFloat(0.65 + 0.7 * s[i * 3 + 2]))
                ctx.move(to: CGPoint(x: s[i * 3 - 3], y: s[i * 3 - 2])); ctx.addLine(to: CGPoint(x: s[i * 3], y: s[i * 3 + 1])); ctx.strokePath()
            }
        }
    }
    static func shape(_ kind: String, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, seed: UInt64? = nil) -> [[Double]] {
        var r = RNG(seed ?? UInt64.random(in: 1...UInt64.max >> 2))
        let k = 3.0
        switch kind {
        case "rect":
            // four sides, each starting a hair before the corner and running past it
            let c = [(x1, y1), (x2, y1), (x2, y2), (x1, y2)]
            return (0..<4).map { s in
                let a = c[s], b = c[(s + 1) % 4]
                return ink(line(a.0 + r.n() * 1.5, a.1 + r.n() * 1.5, b.0 + r.n() * 1.5, b.1 + r.n() * 1.5, &r, bow: 0.6), k: k, &r, wobble: 0.06)
            }
        case "ellipse":
            // one loop that doesn't quite meet itself: starts top-left-ish, goes round once and a bit
            let cx = (x1 + x2) / 2, cy = (y1 + y2) / 2, rx = abs(x2 - x1) / 2, ry = abs(y2 - y1) / 2
            let start = -2.3 + 0.3 * r.n(), sweep = 2 * Double.pi + 0.3 + 0.25 * r.u(), rot = 0.06 * r.n()
            let n = max(40, Int((rx + ry) * 0.9))
            let pts: [(Double, Double)] = (0...n).map { j in
                let t = Double(j) / Double(n), a = start + sweep * t
                let grow = 1 + 0.07 * (t - 0.5) + 0.025 * sin(a * 2 + 1.3)
                let px = rx * grow * cos(a), py = ry * grow * sin(a)
                return (cx + px * cos(rot) - py * sin(rot), cy + px * sin(rot) + py * cos(rot))
            }
            return [ink(pts, k: k, &r, wobble: 0.08)]
        case "arrow":
            let ang = atan2(y2 - y1, x2 - x1), h = max(10, min(22, hypot(x2 - x1, y2 - y1) * 0.18))
            let shaft = ink(line(x1, y1, x2, y2, &r), k: k, &r, wobble: 0.06)
            let a1 = ang - 0.45 + 0.08 * r.n(), a2 = ang + 0.45 + 0.08 * r.n(), h1 = h * (1 + 0.12 * r.n()), h2 = h * (1 + 0.12 * r.n())
            // the head in one go: down one side to the tip and back up the other
            let head = ink([(x2 - h1 * cos(a1), y2 - h1 * sin(a1)), (x2 + r.n(), y2 + r.n()), (x2 - h2 * cos(a2), y2 - h2 * sin(a2))], k: k, &r, wobble: 0.04)
            return [shaft, head]
        default:
            return [ink(line(x1, y1, x2, y2, &r), k: k, &r, wobble: 0.06)]
        }
    }
}
