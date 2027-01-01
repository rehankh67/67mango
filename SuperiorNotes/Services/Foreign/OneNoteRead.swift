import Foundation

/// A OneNote section (.one), from OneNote for Windows or exported from OneDrive: each page with its ink, pictures and text.
struct OneNoteRead {
    private static let one = OneID("7B5C52E4-D88C-4DA7-AEB1-5378D02996D3"), disk = OneID("109ADD3F-911B-49F5-A5D0-1791EDC8AED8"), cloud = OneID("638DE92F-A6D4-4BC1-9A36-B3FC2511A5B7")
    private static let gx = OneID("598A6A8F-52C0-4BA0-93AF-AF357411A561"), gy = OneID("B53F9F75-04E0-4498-A7EE-C30DBB5A9011"), gp = OneID("7307502D-F9F4-4E18-B3F2-2CE1B1A3610C")
    private static func guid(_ d: Data, _ at: Int) -> OneID? { guard d.count >= at + 16 else { return nil }; var b = Bytes(d.subdata(in: d.startIndex + at..<d.startIndex + at + 16)); return b.guid() }
    static func isOne(_ d: Data) -> Bool { guid(d, 0) == one || guid(d, 48) == disk && guid(d, 0) != OneID("43FF2FA1-EFD9-4C76-9EE2-10EA5722765F") }

    static func read(_ d: Data) -> FNote? {
        guard isOne(d), let st: OneStore = guid(d, 48) == cloud ? OneCloudStore(d) : OneDiskStore(d), let root = st.root(), let sec = root.get(root.roots[1]), sec.kind == 0x60007 else { return nil }
        var n = FNote()
        for o in [root.get(root.roots[2]), sec] { if n.title.isEmpty { n.title = (o?.text(0x1C00349B) ?? o?.text(0x1C001D69) ?? "").replacingOccurrences(of: ".one", with: "") } }
        for s in sec.links(0x24001C20) {
            guard let series = root.get(s), series.kind == 0x60008, case .cells(let cs)? = series.props[0x2C001D63] else { continue }
            for c in cs.compactMap({ $0 }) where n.pages.count < 3000 {
                guard let sp = st.space(c) else { n.lose("pages"); continue }
                var r = OneNoteRead(sp: sp)
                if let p = r.page() { n.pages.append(p); for (k, v) in r.lost { n.lose(k, v) } }
            }
        }
        return n.pages.isEmpty ? nil : n
    }

    private struct Pen { var w = 1.0, color = FColor.black, hl = false, flat = false, dims: [(OneID, Int, Int)] = [] }
    private struct Style { var bold = false, italic = false, underline = false, hidden = false, math = false, size: Double?, color: FColor? }
    private enum Bit { case text(Double, Double), ink(OneID, [Double?]), holder(OneObj), space(Double, Double), turn }
    private struct Para {
        var indent: Int, prefix = "", runs: [FRun] = [], align = 0, size = 11.0, bits: [Bit] = [], inked = false
        var text: String { runs.map(\.text).joined() }
        func height(_ w: Double) -> Double {
            let per = max(1, Int(max(w - Double(indent) * 18, size) / (size * 0.5)))
            return (prefix + text).components(separatedBy: "\n").reduce(0) { $0 + Double(max(1, ($1.count + per - 1) / per)) } * size * 1.25
        }
    }
    private enum Item { case para(Para), pic(OneObj, Int), ink(OneObj, Int) }

    private let sp: OneSpace
    private var out = FPage(w: 754, h: 783), lost: [String: Int] = [:], seen = Set<OneID>(), pens: [OneID: Pen] = [:]
    private init(sp: OneSpace) { self.sp = sp }
    private mutating func lose(_ k: String) { lost[k, default: 0] += 1 }

    private mutating func page() -> FPage? {
        let sp = self.sp
        guard var node = sp.get(sp.roots[1]) else { return nil }
        if node.kind == 0x60037 { guard let p = node.links(0x24001C1F).lazy.compactMap({ sp.get($0) }).first(where: { $0.kind == 0x6000B }) else { return nil }; node = p }
        let meta = sp.get(sp.roots[2])
        guard node.kind == 0x6000B, !node.flag(0x08001D7C), meta?.kind != 0x20038, !(meta?.bytes(0x1C001DE9) ?? []).contains(where: { $0 != 0 }) else { return nil }
        for r in node.links(0x24001C20) {
            guard let o = sp.get(r), seen.insert(r).inserted else { continue }
            let x = o.length(0x14001C14) ?? 0, y = o.length(0x14001C15) ?? 0
            switch o.kind {
            case 0x6000C: _ = outline(o, x, y)
            case 0x60011: _ = picture(o, x, y)
            case 0x60014: ink(o, nil, 0)
            case 0x60035: attached(o)
            default: break
            }
        }
        for r in node.links(0x24001D5F) {
            guard let t = sp.get(r), t.kind == 0x6002C else { continue }
            let x = 36 + (t.length(0x14001C14) ?? 0); var y = 18 + (t.length(0x14001C15) ?? 0)
            for l in t.links(0x24001C20) { if let o = sp.get(l), o.kind == 0x6000C, seen.insert(l).inserted { y = outline(o, x, y) } }
        }
        // the page grows to hold everything, as it does in OneNote
        var x0 = 0.0, y0 = 0.0, x1 = 0.0, y1 = 0.0, any = false
        func see(_ x: Double, _ y: Double) { x0 = min(x0, x); y0 = min(y0, y); x1 = max(x1, x); y1 = max(y1, y); any = true }
        for s in out.ink { for i in stride(from: 0, to: s.pts.count - 2, by: 3) { see(s.pts[i], s.pts[i + 1]) } }
        for p in out.pics { see(p.x, p.y); see(p.x + p.w, p.y + p.h) }
        for t in out.texts { see(t.x, t.y); see(t.x + t.w, t.y + t.h) }
        if let w = node.length(0x14001C01), w > 0, w < 1e5 { out.w = w }
        if let h = node.length(0x14001C02), h > 0, h < 1e5 { out.h = h }
        guard any else { return out }
        let dx = x0 < 0 ? 36 - x0 : 0, dy = y0 < 0 ? 36 - y0 : 0
        if dx > 0 || dy > 0 {
            for i in out.ink.indices { move(&out.ink[i], dx, dy) }
            for i in out.pics.indices { out.pics[i].x += dx; out.pics[i].y += dy }
            for i in out.texts.indices { out.texts[i].x += dx; out.texts[i].y += dy }
        }
        out.w = max(out.w, x1 + dx + 36); out.h = max(out.h, y1 + dy + 36)
        return out
    }
    private func move(_ s: inout FInk, _ dx: Double, _ dy: Double) { for i in stride(from: 0, to: s.pts.count - 2, by: 3) { s.pts[i] += dx; s.pts[i + 1] += dy } }

    // MARK: ink
    /// Where ink sits: an offset in points and a scale.
    private typealias Spot = (x: Double, y: Double, sx: Double, sy: Double)
    private mutating func ink(_ o: OneObj, _ up: Spot?, _ depth: Int) {
        guard depth < 24 else { return }
        let u = up ?? (0, 0, 1, 1)
        func scale(_ k: Int, _ d: Double) -> Double { o.float(k).flatMap { $0 > 0 ? $0 : nil } ?? d }
        let at: Spot = (o.length(0x14001C14) ?? u.x, o.length(0x14001C15) ?? u.y, scale(0x14001C46, u.sx), scale(0x14001C47, u.sy))
        if let d = o.links(0x20003415).first { strokes(d, at) }
        for k in [0x24001C1F, 0x24001C20] { for r in o.links(k) { if let c = sp.get(r), c.kind == 0x60014, seen.insert(r).inserted { ink(c, at, depth + 1) } } }
    }
    private mutating func strokes(_ id: OneID, _ at: Spot) {
        guard let node = sp.get(id), node.kind == 0x2003B else { return }
        for s in node.links(0x24003416) {
            guard let o = sp.get(s), o.kind == 0x20047 else { lose("strokes"); continue }
            let ref = o.links(0x20003409).first ?? OneID.none, pen = pens[ref] ?? Self.pen(sp.get(ref)); pens[ref] = pen
            guard let raw = o.bytes(0x1C00340B), !raw.isEmpty else { continue }
            guard let v = Self.path(raw), let p = Self.points(v, pen, at) else { lose("strokes"); continue }
            out.ink.append(FInk(pts: p, color: pen.color, hl: pen.hl))
        }
    }
    private static func pen(_ o: OneObj?) -> Pen {
        var p = Pen()
        guard let o else { p.dims = [(gx, 0, 0), (gy, 0, 0)]; return p }
        let w = max(abs(o.float(0x1400340D) ?? 0), abs(o.float(0x1400340C) ?? 0)) * 72 / 2540
        if w > 0 { p.w = min(200, max(0.1, w)) }
        let c = o.num(0x1400340F) ?? 0, t = (o.num(0x0C003414) ?? 0) & 255, raster = o.num(0x0C003413), tip = o.num(0x0C003412)
        p.color = c & 0xff000000 != 0 ? FColor(0, 0, 0, 1 - Double(t) / 255) : FColor(Double(c & 255) / 255, Double(c >> 8 & 255) / 255, Double(c >> 16 & 255) / 255, 1 - Double(t) / 255)
        p.hl = raster == 9 || raster == nil && tip == 1 && t > 0
        p.flat = o.flag(0x08003411)
        var b = Bytes(o.bytes(0x1C00340A) ?? [])
        while b.left >= 32, let g = b.guid(), let lo = b.i32(), let hi = b.i32(), b.skip(8) { p.dims.append((g, lo, hi)) }
        if p.dims.isEmpty { p.dims = [(gx, 0, 0), (gy, 0, 0)] }
        return p
    }
    /// A count, then that many signed numbers.
    private static func path(_ raw: [UInt8]) -> [Int]? {
        var b = Bytes(raw)
        guard let c = b.varint(), c >= 0, c >> 1 <= b.left else { return nil }
        var v: [Int] = []; v.reserveCapacity(c >> 1)
        for _ in 0..<c >> 1 { guard let u = b.varint(), u >= 0 else { return nil }; v.append(u & 1 == 1 ? -(u >> 1) : u >> 1) }
        return v
    }
    /// Every channel is a run of differences: all x, then all y, then pressure and tilt.
    private static func points(_ v: [Int], _ pen: Pen, _ at: Spot) -> [Double]? {
        let n = v.count / pen.dims.count
        guard n > 0, v.count % pen.dims.count == 0, let ix = pen.dims.firstIndex(where: { $0.0 == gx }), let iy = pen.dims.firstIndex(where: { $0.0 == gy }) else { return nil }
        let ip = pen.flat ? nil : pen.dims.firstIndex { $0.0 == gp }, k = 72.0 / 2540
        var x = 0, y = 0, p = 0, o: [Double] = []
        o.reserveCapacity(n * 3)
        for i in 0..<n {
            x &+= v[ix * n + i]; y &+= v[iy * n + i]
            var w = pen.w
            if let ip { p &+= v[ip * n + i]; let d = pen.dims[ip], ranged = d.2 > d.1; w *= 1.5 * min(1, max(0, Double(p &- (ranged ? d.1 : 0)) / (ranged ? Double(d.2 - d.1) : 32767))) + 0.25 }
            let X = at.x + at.sx * k * Double(x), Y = at.y + at.sy * k * Double(y)
            guard Foreign.ok(X), Foreign.ok(Y) else { return nil }
            o += [X, Y, w]
        }
        return o
    }

    // MARK: pictures and files
    private mutating func picture(_ o: OneObj, _ x: Double, _ y: Double) -> Double {
        let sp = self.sp
        guard let d = [0x20001C3F, 0x200034C8].lazy.compactMap({ k in o.links(k).first.flatMap { sp.file($0) } }).first(where: { [.png, .jpeg, .gif].contains(Foreign.kind($0)) }) else { lose("pictures"); return 0 }
        var w = o.length(0x140034CD) ?? 0, h = o.length(0x140034CE) ?? 0
        if w <= 0 || h <= 0 { (w, h) = Foreign.pixels(d).map { ($0.0 * 0.75, $0.1 * 0.75) } ?? (144, 144) }
        var s = 1.0
        if let m = o.length(0x14001C1B), m > 0 { s = min(s, m / w) }
        if let m = o.length(0x14001C1C), m > 0 { s = min(s, m / h) }
        guard Foreign.ok(x), Foreign.ok(y), Foreign.ok(w), Foreign.ok(h) else { return 0 }
        out.pics.append(FPic(x: x, y: y, w: max(1, w * s), h: max(1, h * s), data: d))
        return h * s
    }
    private mutating func attached(_ o: OneObj) {
        let e = (o.text(0x1C001D9C) ?? "").lowercased()
        lose(o.props[0x14001D24] != nil || [".wma", ".mp3", ".wav", ".m4a", ".mp4", ".aac", ".wmv"].contains(where: e.hasSuffix) ? "recordings" : "attached files")
    }

    // MARK: text
    private mutating func outline(_ o: OneObj, _ x: Double, _ y: Double) -> Double {
        let w = max(22, [0x14001C1B, 0x14001CDB, 0x14001CEC].lazy.compactMap { o.length($0) }.first { $0 > 0 } ?? 216)
        var items: [Item] = [], nums: [Int: Int] = [:]
        gather(o, 0, &items, 0, &nums)
        var block: [Para] = [], top = y, at = y
        for i in items {
            switch i {
            case .para(let p) where !p.inked: if block.isEmpty { top = at }; block.append(p); at += p.height(w); continue
            case .para(let p): box(block, x, top, w); at = inked(p, x, at, w)
            case .pic(let p, let n): box(block, x, top, w); at += picture(p, x + Double(n) * 18, at)
            case .ink(let c, let n): box(block, x, top, w); at = flow(c, x + Double(n) * 18, at)
            }
            block = []
        }
        box(block, x, top, w)
        return at
    }
    private mutating func gather(_ o: OneObj, _ indent: Int, _ items: inout [Item], _ depth: Int, _ nums: inout [Int: Int]) {
        guard depth < 24 else { return }
        for r in o.links(0x24001C20) {
            guard let e = sp.get(r), seen.insert(r).inserted else { continue }
            if e.kind == 0x60019 { gather(e, indent + 1, &items, depth + 1, &nums); continue }
            guard e.kind == 0x6000D else { continue }
            var mark = ""
            if let l = e.links(0x24001C26).first {
                if sp.get(l)?.text(0x1C001C1A)?.contains("\u{fffd}") == true { nums[indent, default: 0] += 1; mark = "\(nums[indent]!). " } else { nums[indent] = 0; mark = "• " }
            } else { nums[indent] = 0 }
            for c in e.links(0x24001C1F) {
                guard let k = sp.get(c), seen.insert(c).inserted else { continue }
                switch k.kind {
                case 0x6000E: var p = para(k, indent); p.prefix = mark; mark = ""; items.append(.para(p))
                case 0x60011: items.append(.pic(k, indent))
                case 0x60014: items.append(.ink(k, indent))
                case 0x60022: table(k, indent, &items, depth, &nums)
                case 0x60035: attached(k)
                default: break
                }
            }
            gather(e, indent + 1, &items, depth + 1, &nums)
        }
    }
    /// A table comes in as its rows, one line each.
    private mutating func table(_ t: OneObj, _ indent: Int, _ items: inout [Item], _ depth: Int, _ nums: inout [Int: Int]) {
        for r in t.links(0x24001C20) {
            guard let row = sp.get(r), row.kind == 0x60023, seen.insert(r).inserted else { continue }
            var line = Para(indent: indent), rest: [Item] = []
            for c in row.links(0x24001C20) {
                guard let cell = sp.get(c), cell.kind == 0x60024, seen.insert(c).inserted else { continue }
                var inside: [Item] = []
                gather(cell, 0, &inside, depth + 1, &nums)
                if !line.runs.isEmpty { line.runs.append(FRun(text: "   |   ")) }
                for i in inside { if case .para(let p) = i, !p.inked { line.runs += p.runs; line.size = max(line.size, p.size) } else { rest.append(i) } }
            }
            items.append(.para(line)); items += rest
        }
        lose("table lines")
    }
    private static func style(_ r: [Int: OneObj.Value], _ p: [Int: OneObj.Value]) -> Style {
        func on(_ k: Int) -> Bool { if case .flag(true)? = r[k] { return true }; if case .flag(true)? = p[k] { return true }; return false }
        var s = Style(bold: on(0x08001C04), italic: on(0x08001C05), underline: on(0x08001C06), hidden: on(0x08001E16), math: on(0x08003401))
        if let z = OneObj.num(r, 0x10001C0B) ?? OneObj.num(p, 0x10001C0B), z >= 2, z <= 2000 { s.size = Double(z) / 2 }
        if let c = OneObj.num(r, 0x14001C0C) ?? OneObj.num(p, 0x14001C0C), c >= 0, c & 0xff000000 == 0 { s.color = FColor(Double(c & 255) / 255, Double(c >> 8 & 255) / 255, Double(c >> 16 & 255) / 255) }
        return s
    }
    /// Windows' own characters between 128 and 159.
    private static let cp1252: [UInt16] = [0x20ac, 0x81, 0x201a, 0x192, 0x201e, 0x2026, 0x2020, 0x2021, 0x2c6, 0x2030, 0x160, 0x2039, 0x152, 0x8d, 0x17d, 0x8f, 0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x2dc, 0x2122, 0x161, 0x203a, 0x153, 0x9d, 0x17e, 0x178]
    private mutating func para(_ o: OneObj, _ indent: Int) -> Para {
        var p = Para(indent: indent)
        let base = o.links(0x2000342C).first.flatMap { sp.get($0) }?.props ?? [:]
        p.align = o.num(0x0C003477) ?? OneObj.num(base, 0x0C003477) ?? 0
        var u: [UInt16]
        if let b = o.bytes(0x1C001C22) { u = stride(from: 0, to: b.count - 1, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 } } else { u = (o.bytes(0x1C003498) ?? []).map { (128..<160).contains($0) ? Self.cp1252[Int($0) - 128] : UInt16($0) } }
        while u.last == 0 { u.removeLast() }
        var ends: [Int] = []
        if let b = o.bytes(0x1C001E12) { var r = Bytes(b); while let e = r.u32() { ends.append(e) } }
        let styles = o.refs(0x24001E13), datas = o.sets(0x40003499), objs = o.refs(0x24003458)
        var from = 0, size = 0.0
        for (i, e) in (ends + [u.count]).enumerated() {
            let to = max(from, min(e, u.count)); defer { from = to }
            let s = Self.style((i < styles.count ? styles[i] : styles.last ?? nil).flatMap { sp.get($0) }?.props ?? [:], base)
            var t = String(decoding: u[from..<to], as: UTF16.self)
            if t.contains("\u{fffc}") {
                let d = i < datas.count ? datas[i] : [:], ref = i < objs.count ? objs[i] : nil
                if let ref, let k = sp.get(ref), k.kind == 0x2003B { p.bits.append(.ink(ref, [0x1400349E, 0x1400349F, 0x140034A0, 0x140034A1].map { OneObj.float(d, $0) })); p.inked = true }
                else if let ref, let k = sp.get(ref), k.kind == 0x60014 { p.bits.append(.holder(k)); p.inked = true }
                else if let w = OneObj.float(d, 0x14001C27) { p.bits.append(.space(w * 36, (OneObj.float(d, 0x14001C28) ?? 0) * 36)) }
                else if OneObj.num(d, 0x14003457) == 0x20027 { p.bits.append(.turn) }
                t = t.replacingOccurrences(of: "\u{fffc}", with: "")
            }
            t = t.replacingOccurrences(of: "\0", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{b}", with: "\n")
            if t.isEmpty || s.hidden { continue }
            if s.math { lose("equations"); continue }
            p.runs.append(FRun(text: t, bold: s.bold, italic: s.italic, underline: s.underline, size: s.size, color: s.color))
            size = max(size, s.size ?? 11); p.bits.append(.text(Double(t.count) * (s.size ?? 11) * 0.5, s.size ?? 11))
        }
        p.size = size > 0 ? size : Self.style([:], base).size ?? 11
        return p
    }
    private mutating func box(_ ps: [Para], _ x: Double, _ y: Double, _ w: Double) {
        var runs: [FRun] = [], h = 0.0
        for (i, p) in ps.enumerated() {
            if i > 0 { runs.append(FRun(text: "\n", size: p.size)) }
            if p.indent > 0 || !p.prefix.isEmpty { runs.append(FRun(text: String(repeating: "    ", count: p.indent) + p.prefix, size: p.size)) }
            runs += p.runs; h += p.height(w)
        }
        guard runs.contains(where: { !$0.text.allSatisfy(\.isWhitespace) }), Foreign.ok(x), Foreign.ok(y), Foreign.ok(w), Foreign.ok(h) else { return }
        let a = Set(ps.filter { !$0.runs.isEmpty }.map(\.align))
        out.texts.append(FText(x: x, y: y, w: w, h: h, runs: runs, align: a == [1] ? "center" : a == [2] ? "right" : "left"))
    }
    /// A line with handwriting in it, laid out word by word.
    private mutating func inked(_ p: Para, _ x: Double, _ y: Double, _ w: Double) -> Double {
        func cap(_ v: Double) -> Double { min(max(v, 0), 5000) }
        let left = x + Double(p.indent) * 18, right = x + w, line = p.size * 1.25
        var cx = left, top = y, lh = line
        func wrap(_ w: Double) { if cx > left, cx + w > right { cx = left; top += lh; lh = line } }
        for b in p.bits {
            switch b {
            case .turn: cx = left; top += lh; lh = line
            case .text(let w, let s): wrap(w); cx += w; lh = max(lh, s * 1.25)
            case .space(let w, let h): wrap(cap(w)); cx += cap(w); lh = max(lh, cap(h))
            case .holder(let o): lh = max(lh, flow(o, cx, top) - top)
            case .ink(let id, let m):
                var r = Bytes(sp.get(id)?.bytes(0x1C003418) ?? [])
                let bb = (0..<4).compactMap { _ in r.i32() }.map { Double($0) / 1270 }, ok = bb.count == 4
                guard let sx = m[0] ?? (ok ? bb[0] : nil), let sy = m[1] ?? (ok ? bb[1] : nil) else { continue }
                let iw = cap((m[2] ?? (ok ? bb[2] - bb[0] : 1)) * 36), ih = cap((m[3] ?? (ok ? bb[3] - bb[1] : 1)) * 36)
                wrap(iw); strokes(id, (cx - sx * 36, top - sy * 36, 1, 1)); cx += iw; lh = max(lh, ih)
            }
        }
        if !p.text.allSatisfy(\.isWhitespace) { box([p], x, y, w) }
        return top + lh
    }
    private mutating func flow(_ c: OneObj, _ x: Double, _ y: Double) -> Double {
        let n = out.ink.count
        ink(c, nil, 0)
        var x0 = Double.infinity, y0 = Double.infinity, y1 = -Double.infinity
        for s in out.ink[n...] { for i in stride(from: 0, to: s.pts.count - 2, by: 3) { x0 = min(x0, s.pts[i]); y0 = min(y0, s.pts[i + 1]); y1 = max(y1, s.pts[i + 1]) } }
        guard x0.isFinite else { return y }
        for i in n..<out.ink.count { move(&out.ink[i], x - x0, y - y0) }
        return y + y1 - y0
    }
}
