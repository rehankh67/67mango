import Foundation

// Notes from other apps. Each reader turns one file into a `FNote`: pages in points with ink, pictures, text and the PDF
// under them. `ForeignImport` makes a notebook from it. Readers are plain Foundation and never crash on a damaged file:
// what can't be read is left out and counted in `lost`.
//
// How these formats are laid out was worked out by gnnote (github.com/jakubfabrici/notability-goodnotes, MIT License,
// © 2026 Jakub Fabrici) and inkterop (github.com/cable729/inkterop, MIT License, © 2026 Caleb); the readers here follow
// their work. The licences are in THIRD-PARTY.md.

struct FColor: Equatable {
    var r = 0.0, g = 0.0, b = 0.0, a = 1.0
    var hex: String { func c(_ x: Double) -> Int { max(0, min(255, Int((x * 255).rounded()))) }; return String(format: "#%02x%02x%02x", c(r), c(g), c(b)) }
    /// "#rgb", "#rrggbb", "#rrggbbaa" or a plain name.
    init?(_ s: String) {
        var h = s.trimmingCharacters(in: .whitespaces).lowercased()
        if h == "transparent" || h == "none" { return nil }
        if let n = Self.names[h] { h = n }
        guard h.hasPrefix("#") else { return nil }
        h.removeFirst()
        if h.count == 3 || h.count == 4 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6 || h.count == 8, let v = UInt64(h, radix: 16) else { return nil }
        let k = h.count == 8 ? v >> 8 : v
        r = Double(k >> 16 & 255) / 255; g = Double(k >> 8 & 255) / 255; b = Double(k & 255) / 255
        a = h.count == 8 ? Double(v & 255) / 255 : 1
    }
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    /// 0xAARRGGBB
    init(argb v: UInt32) { self.init(Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255, Double(v >> 24) / 255) }
    static let black = FColor(0, 0, 0)
    static let names = ["black": "#000000", "white": "#ffffff", "red": "#ff0000", "green": "#008000", "blue": "#3333cc", "gray": "#808080", "lightblue": "#00c0ff",
                        "lightgreen": "#00ff00", "magenta": "#ff00ff", "orange": "#ff8000", "yellow": "#ffff00", "purple": "#800080"]
}
struct FInk {
    var pts: [Double] = []              // x, y, width of the line there; points
    var color = FColor.black
    var hl = false
    var dash: String?                   // dash | dot
    var fill: FColor?                   // a closed shape's inside
    var closed = false
}
/// turn: degrees clockwise about its middle. crop: the part that shows (x, y, width, height), as shares of the whole.
struct FPic { var x: Double, y: Double, w: Double, h: Double, data: Data, turn = 0.0, crop: (Double, Double, Double, Double)? = nil }
struct FRun { var text: String; var bold = false, italic = false, underline = false; var size: Double?; var color: FColor? }
struct FText { var x: Double, y: Double, w: Double, h: Double; var runs: [FRun]; var align = "left"; var text: String { runs.map(\.text).joined() } }
struct FPage {
    var w = 612.0, h = 792.0
    var ink: [FInk] = [], pics: [FPic] = [], texts: [FText] = []
    var pdf: (id: String, page: Int)?   // the page of `FNote.pdfs[id]` under it, from 0
    var paper = "blank"                 // blank | lined | grid | dots
}
struct FNote {
    var title = ""
    var pages: [FPage] = []
    var pdfs: [String: Data] = [:]
    var sounds: [(name: String, data: Data)] = []
    var lost: [String: Int] = [:]       // what couldn't come along, by kind
    mutating func lose(_ what: String, _ n: Int = 1) { if n > 0 { lost[what, default: 0] += n } }
    var inkCount: Int { pages.reduce(0) { $0 + $1.ink.count } }
}

/// Reading numbers out of bytes, in either order; nil past the end.
struct Bytes {
    let b: [UInt8]
    var p = 0
    init(_ d: Data) { b = [UInt8](d) }
    init(_ a: [UInt8]) { b = a }
    var left: Int { b.count - p }
    mutating func skip(_ n: Int) -> Bool { guard n >= 0, n <= left else { p = b.count; return false }; p += n; return true }
    mutating func take(_ n: Int) -> [UInt8]? { guard n >= 0, n <= left else { return nil }; defer { p += n }; return Array(b[p..<p + n]) }
    mutating func u8() -> Int? { guard left >= 1 else { return nil }; defer { p += 1 }; return Int(b[p]) }
    mutating func le(_ n: Int) -> UInt64? { guard n <= left else { return nil }; defer { p += n }; return (0..<n).reduce(0) { $0 | UInt64(b[p + $1]) << (8 * UInt64($1)) } }
    mutating func be(_ n: Int) -> UInt64? { guard n <= left else { return nil }; defer { p += n }; return (0..<n).reduce(0) { $0 << 8 | UInt64(b[p + $1]) } }
    mutating func u16() -> Int? { le(2).map(Int.init) }
    mutating func u32() -> Int? { le(4).map(Int.init) }
    mutating func i32() -> Int? { le(4).map { Int(Int32(truncatingIfNeeded: $0)) } }
    mutating func f32() -> Double? { le(4).map { Double(Float(bitPattern: UInt32($0))) } }
    mutating func f64() -> Double? { le(8).map(Double.init(bitPattern:)) }
    mutating func text(_ n: Int) -> String? { take(n).map { String(decoding: $0, as: UTF8.self) } }
    mutating func varint() -> Int? {
        var v: UInt64 = 0, s: UInt64 = 0
        while let x = u8() { v |= UInt64(x & 127) << s; if x & 128 == 0 { return Int(truncatingIfNeeded: v) }; s += 7; if s > 63 { return nil } }
        return nil
    }
}

enum Foreign {
    static func ok(_ v: Double) -> Bool { v.isFinite && abs(v) < 1e7 }
    /// A chain of Bézier curves as a line with a point about every `step`. `a` holds x, y, width per anchor; `c` the two handles of each piece.
    static func flatten(_ a: [(x: Double, y: Double, w: Double)], _ c: [(Double, Double, Double, Double)], step: Double = 2) -> [Double] {
        guard let f = a.first else { return [] }
        var out = [f.x, f.y, f.w]
        for k in 0..<min(c.count, a.count - 1) {
            let p = a[k], q = a[k + 1], h = c[k]
            let len = hypot(h.0 - p.x, h.1 - p.y) + hypot(h.2 - h.0, h.3 - h.1) + hypot(q.x - h.2, q.y - h.3)
            guard len.isFinite else { continue }
            let n = max(1, min(400, Int((len / step).rounded(.up))))
            for s in 1...n {
                let t = Double(s) / Double(n), m = 1 - t
                let A = m * m * m, B = 3 * m * m * t, C = 3 * m * t * t, D = t * t * t
                out += [A * p.x + B * h.0 + C * h.2 + D * q.x, A * p.y + B * h.1 + C * h.3 + D * q.y, p.w + (q.w - p.w) * t]
            }
        }
        return out
    }
    static func ellipse(_ cx: Double, _ cy: Double, _ rx: Double, _ ry: Double, _ w: Double, turn: Double = 0) -> [Double] {
        let n = max(24, min(120, Int(max(rx, ry) / 2)))
        return (0...n).flatMap { k -> [Double] in
            let t = Double(k) / Double(n) * 2 * .pi, x = rx * cos(t), y = ry * sin(t)
            return [cx + x * cos(turn) - y * sin(turn), cy + x * sin(turn) + y * cos(turn), w]
        }
    }
    /// Straight lines through these points.
    static func lines(_ p: [(Double, Double)], _ w: Double) -> [Double] { p.flatMap { [$0.0, $0.1, w] } }
    static func turned(_ p: [Double], about cx: Double, _ cy: Double, _ t: Double) -> [Double] {
        guard t != 0 else { return p }
        var q = p
        for i in stride(from: 0, to: p.count - 2, by: 3) { let x = p[i] - cx, y = p[i + 1] - cy; q[i] = cx + x * cos(t) - y * sin(t); q[i + 1] = cy + x * sin(t) + y * cos(t) }
        return q
    }
    /// The line width perfect-freehand draws for a pressure (Saber, Excalidraw and tldraw use it).
    static func freehand(_ size: Double, _ thinning: Double, _ p: Double) -> Double { max(size * (1 - thinning * (1 - 2 * min(1, max(0, p)))), size * 0.05) }

    enum Kind: String { case png, jpeg, gif, pdf, other }
    static func kind(_ d: Data) -> Kind {
        let b = [UInt8](d.prefix(12))
        if b.starts(with: [0x89, 0x50, 0x4e, 0x47]) { return .png }
        if b.starts(with: [0xff, 0xd8, 0xff]) { return .jpeg }
        if b.starts(with: [0x47, 0x49, 0x46, 0x38]) { return .gif }
        if b.starts(with: [0x25, 0x50, 0x44, 0x46]) { return .pdf }
        return .other
    }
    /// How many pixels a PNG or JPEG has.
    static func pixels(_ d: Data) -> (Double, Double)? {
        var b = Bytes(d.prefix(400_000))
        if kind(d) == .png { guard b.skip(16), let w = b.be(4), let h = b.be(4) else { return nil }; return (Double(w), Double(h)) }
        guard kind(d) == .jpeg, b.skip(2) else { return nil }
        while let f = b.u8() {
            guard f == 0xff, var m = b.u8() else { return nil }
            while m == 0xff { guard let x = b.u8() else { return nil }; m = x }
            guard let n = b.be(2).map(Int.init), n >= 2 else { return nil }
            if (0xc0...0xcf).contains(m), ![0xc4, 0xc8, 0xcc].contains(m) { guard b.skip(1), let h = b.be(2), let w = b.be(2) else { return nil }; return (Double(w), Double(h)) }
            guard b.skip(n - 2) else { return nil }
        }
        return nil
    }
    /// A PNG of plain RGBA pixels (not squeezed: it's only on its way to being a picture on a page).
    static func png(_ p: [UInt8], _ w: Int, _ h: Int) -> Data? {
        guard w > 0, h > 0, w < 20_000, h < 20_000, p.count == w * h * 4 else { return nil }
        var crcs: [UInt32] = []
        for n in 0..<256 { var c = UInt32(n); for _ in 0..<8 { c = c & 1 == 1 ? 0xedb88320 ^ (c >> 1) : c >> 1 }; crcs.append(c) }
        func be(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }
        func chunk(_ t: String, _ b: [UInt8]) -> [UInt8] {
            let x: [UInt8] = Array(t.utf8) + b
            var c: UInt32 = 0xffffffff
            for v in x { c = crcs[Int((c ^ UInt32(v)) & 255)] ^ (c >> 8) }
            return be(UInt32(b.count)) + x + be(~c)
        }
        var rows: [UInt8] = []; rows.reserveCapacity(p.count + h)
        for y in 0..<h { rows.append(0); rows += p[(y * w * 4)..<((y + 1) * w * 4)] }
        var z: [UInt8] = [0x78, 1], a: UInt32 = 1, b: UInt32 = 0, i = 0
        for v in rows { a = (a + UInt32(v)) % 65521; b = (b + a) % 65521 }
        while i < rows.count {
            let n = min(65535, rows.count - i), m = 65535 - n
            z.append(i + n == rows.count ? 1 : 0)
            z.append(UInt8(n & 255)); z.append(UInt8(n >> 8)); z.append(UInt8(m & 255)); z.append(UInt8(m >> 8))
            z += rows[i..<i + n]; i += n
        }
        let size: [UInt8] = be(UInt32(w)) + be(UInt32(h))
        var out: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]
        out += chunk("IHDR", size + [8, 6, 0, 0, 0]); out += chunk("IDAT", z + be(b << 16 | a)); out += chunk("IEND", [])
        return Data(out)
    }
    /// Notes written in white on dark paper would vanish on white paper: on a page like that, white ink and text turn black.
    static func readable(_ n: inout FNote) {
        func pale(_ c: FColor) -> Bool { min(c.r, c.g, c.b) > 0.85 }
        for i in n.pages.indices where n.pages[i].pdf == nil {
            let p = n.pages[i], pens = p.ink.filter { !$0.hl }, runs = p.texts.flatMap(\.runs).compactMap(\.color)
            let light = pens.filter { pale($0.color) }.count + runs.filter(pale).count
            guard light * 2 > pens.count + runs.count else { continue }
            for k in p.ink.indices where pale(p.ink[k].color) { n.pages[i].ink[k].color = FColor(0, 0, 0, p.ink[k].color.a) }
            for k in p.texts.indices { for r in p.texts[k].runs.indices where p.texts[k].runs[r].color.map(pale) == true { n.pages[i].texts[k].runs[r].color = .black } }
        }
    }
    static func json(_ d: Data) -> Any? { try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) }
    /// A number that JSON may hold as an Int, a Double or a word.
    static func num(_ v: Any?) -> Double? { guard !(v is Bool) || v is NSNumber else { return nil }; if let n = v as? NSNumber { let d = n.doubleValue; return ok(d) ? d : nil }; return (v as? String).flatMap(Double.init).flatMap { ok($0) ? $0 : nil } }
    /// A colour kept as one whole number, 0xAARRGGBB (negative in some files).
    static func argb(_ v: Any?) -> FColor? { ((v as? Int).map(Int64.init) ?? (v as? NSNumber)?.int64Value).map { FColor(argb: UInt32(truncatingIfNeeded: $0)) } }
    /// "data:image/png;base64,…"
    static func dataURL(_ s: String) -> Data? { s.range(of: "base64,").flatMap { Data(base64Encoded: String(s[$0.upperBound...]), options: .ignoreUnknownCharacters) } }

    /// Typed text running down the pages: a box for each, cut between lines.
    static func flowed(_ runs: [FRun], x: Double, y: Double, w: Double, h: Double) -> [FText] {
        guard runs.contains(where: { !$0.text.allSatisfy(\.isWhitespace) }) else { return [] }
        var lines: [[FRun]] = [[]]
        for r in runs { for (i, p) in r.text.components(separatedBy: "\n").enumerated() { if i > 0 { lines.append([]) }; var q = r; q.text = p; if !p.isEmpty || lines[lines.count - 1].isEmpty { lines[lines.count - 1].append(q) } } }
        func tall(_ l: [FRun]) -> Double {
            var big = 0.0, wide = 0.0
            for r in l { let s: Double = r.size ?? 12; big = max(big, s); wide += Double(r.text.count) * s * 0.5 }
            return max(1, (wide / w).rounded(.up)) * (big > 0 ? big : 12) * 1.3
        }
        var out: [FText] = [], now = FText(x: x, y: y, w: w, h: 0, runs: [])
        for l in lines {
            let t = tall(l)
            if now.h + t > h, now.h > 0 { out.append(now); now.h = 0; now.runs = [] }
            if now.h > 0 { now.runs.append(FRun(text: "\n", size: l.first?.size)) }
            now.runs += l.filter { !$0.text.isEmpty }; now.h += t
        }
        while let l = now.runs.last, l.text == "\n" { now.runs.removeLast() }
        return out + [now]
    }
    /// Everything drawn on an endless canvas, cut into pages: as wide as the drawing (at least a letter page), page after page down.
    static func paged(_ ink: [FInk], _ pics: [FPic], _ texts: [FText], scale: Double = 1) -> [FPage] {
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        func see(_ x: Double, _ y: Double) { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) }
        for s in ink { for i in stride(from: 0, to: s.pts.count - 2, by: 3) { see(s.pts[i], s.pts[i + 1]) } }
        for p in pics { see(p.x, p.y); see(p.x + p.w, p.y + p.h) }
        for t in texts { see(t.x, t.y); see(t.x + t.w, t.y + t.h) }
        guard x0.isFinite else { return [FPage()] }
        let pad = 24.0 / scale
        var w = x1 - x0 + 2 * pad
        // a small drawing that was near the corner stays where it was
        if w * scale < 612 { if x0 >= 0 && x1 * scale <= 612 { x0 = pad }; w = 612 / scale }
        if y0 >= 0 && y0 * scale < 792 { y0 = pad }
        let h = w * 11 / 8.5, n = max(1, min(2000, Int(((y1 - y0 + 2 * pad) / h).rounded(.up))))
        var pages = Array(repeating: FPage(w: w * scale, h: h * scale), count: n)
        // a piece goes on the page its middle is on
        func at(_ y: Double) -> Int { max(0, min(n - 1, Int((y - y0 + pad) / h))) }
        for s in ink where s.pts.count >= 3 {
            let ys = stride(from: 1, to: s.pts.count, by: 3).map { s.pts[$0] }, i = at((ys.min()! + ys.max()!) / 2)
            var q = s
            for k in stride(from: 0, to: s.pts.count - 2, by: 3) { q.pts[k] = (s.pts[k] - x0 + pad) * scale; q.pts[k + 1] = (s.pts[k + 1] - y0 + pad - Double(i) * h) * scale; q.pts[k + 2] *= scale }
            pages[i].ink.append(q)
        }
        for p in pics { let i = at(p.y + p.h / 2); var q = p; q.x = (p.x - x0 + pad) * scale; q.y = (p.y - y0 + pad - Double(i) * h) * scale; q.w *= scale; q.h *= scale; pages[i].pics.append(q) }
        for t in texts {
            let i = at(t.y + t.h / 2); var q = t; q.x = (t.x - x0 + pad) * scale; q.y = (t.y - y0 + pad - Double(i) * h) * scale; q.w *= scale; q.h *= scale
            for k in q.runs.indices { q.runs[k].size = q.runs[k].size.map { $0 * scale } }
            pages[i].texts.append(q)
        }
        return pages
    }
}
