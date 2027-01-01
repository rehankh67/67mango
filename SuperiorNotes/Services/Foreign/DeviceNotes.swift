import Foundation

/// Noteful's .noteful: blobs one after another with an index at the end; records are tagged values, big-endian.
enum NotefulRead {
    static func isOne(_ d: Data) -> Bool { let m: [UInt8] = [0xaa, 0xbb, 0xcc, 0xde]; return d.count > 20 && [UInt8](d.prefix(4)) == m && [UInt8](d.suffix(16).prefix(4)) == m }
    private static let K = 72.0 / 132

    /// A record: what each tag holds (numbers as Double, flags as Bool, text, bytes, records, or lists of them).
    private final class Rec {
        var v: [Int: Any] = [:]
        func num(_ t: Int) -> Double? { v[t] as? Double }
        func int(_ t: Int) -> Int? { num(t).flatMap { $0.isFinite && abs($0) < 1e15 ? Int($0) : nil } }
        func str(_ t: Int) -> String? { v[t] as? String }
        func rec(_ t: Int) -> Rec? { v[t] as? Rec }
        func list<T>(_ t: Int, _: T.Type) -> [T] { (v[t] as? [Any])?.compactMap { $0 as? T } ?? [] }
        func size(_ t: Int) -> (Double, Double)? { (v[t] as? [Double]).flatMap { $0.count == 2 ? ($0[0], $0[1]) : nil } }
        /// A keyed collection's live items.
        func items(byNumber: Bool = false) -> [Rec] {
            let keys = v[1] as? [Any] ?? [], alive = list(3, Bool.self)
            var gone = Set<String>()
            for (k, a) in zip(keys, alive) where !a { gone.insert("\(k)") }
            return list(0, Rec.self).filter { r in let k = byNumber ? r.num(2).map { "\($0)" } : r.str(1); return k.map { !gone.contains($0) } ?? true }
        }
    }
    private static func record(_ b: [UInt8], _ from: Int, _ to: Int, _ depth: Int = 0) -> Rec {
        let r = Rec()
        guard from >= 0, to <= b.count, from <= to, depth < 32 else { return r }
        var p = from
        func be(_ n: Int) -> UInt64? { guard p + n <= to else { return nil }; defer { p += n }; return (0..<n).reduce(0) { $0 << 8 | UInt64(b[p + $1]) } }
        func value(_ t: Int) -> Any? {
            switch t {
            case 1: return be(1).map { $0 != 0 }
            case 0x11: return be(2).map { Double($0) }
            case 0x12: return be(4).map { Double($0) }
            case 0x14: return be(4).map { Double(Int32(truncatingIfNeeded: $0)) }
            case 2, 0x13: return be(8).map { Double($0) }
            case 3: return be(4).map { Double(Float(bitPattern: UInt32($0))) }
            case 4, 0x20: return be(8).map { Double(bitPattern: $0) }
            case 0x21: guard let w = be(8), let h = be(8) else { return nil }; return [Double(bitPattern: w), Double(bitPattern: h)]
            case 5, 6, 7:
                guard let n = be(4).map({ Int($0) }), n <= to - p else { return nil }
                defer { p += n }
                if t == 5 { return String(decoding: b[p..<p + n], as: UTF8.self) }
                if t == 6 { return Data(b[p..<p + n]) }
                return record(b, p, p + n, depth + 1)
            default: return nil
            }
        }
        while p < to {
            guard let tag = be(2), let typ = be(2) else { break }
            let base = Int(typ) & ~0xc00
            var x: Any?
            if typ & 0x400 != 0 {
                guard let n = be(4), Int(n) <= to - p else { break }
                var l: [Any] = []; l.reserveCapacity(Int(n)); var bad = false
                for _ in 0..<Int(n) { guard let v = value(base) else { bad = true; break }; l.append(v) }
                if bad { break }
                x = l
            } else { x = value(base) }
            guard let x else { break }
            if r.v[Int(tag)] == nil { r.v[Int(tag)] = x }
            if typ & 0x800 != 0, be(8) == nil { break }
        }
        return r
    }

    static func read(_ d: Data, pdfSizes: (Data) -> [(Double, Double)]) -> FNote? {
        guard isOne(d) else { return nil }
        let b = [UInt8](d)
        var t = Bytes(Array(b.suffix(8)))
        guard let s0 = t.be(4), let n0 = t.be(4), Int(s0) + Int(n0) <= b.count - 16, n0 > 0 else { return nil }
        let root = record(b, Int(s0), Int(s0 + n0))
        let names = root.list(0xa, String.self), starts = root.list(0xb, Double.self), lens = root.list(0xc, Double.self)
        var blobs: [String: Range<Int>] = [:]
        for (n, (s, l)) in zip(names, zip(starts, lens)) where s >= 4 && l >= 0 && s + l <= Double(b.count - 16) { blobs[n] = Int(s)..<Int(s + l) }
        func rec(_ n: String?) -> Rec? { n.flatMap { blobs[$0] }.map { record(b, $0.lowerBound, $0.upperBound) } }
        func blob(_ n: String?) -> Data? { n.flatMap { blobs[$0] }.map { Data(b[$0]) } }
        guard let meta = root.list(2, String.self).first ?? blobs.keys.first(where: { $0.hasPrefix("d:") }).map({ String($0.dropFirst(2)) }), let book = rec("d:" + meta), let list = book.rec(2) else { return nil }
        var note = FNote(); note.title = rec("n:" + meta)?.str(3) ?? ""
        var sizes: [String: [(Double, Double)]] = [:]
        let pages = list.items().enumerated().sorted { a, c in
            switch (a.element.str(5), c.element.str(5)) { case (let x?, let y?): return x == y ? a.offset < c.offset : x < y; case (_?, nil): return true; case (nil, _?): return false; default: return a.offset < c.offset }
        }
        for (_, pr) in pages.prefix(5000) {
            var page = FPage()
            let bg = pr.rec(4), sz = bg?.size(1) ?? (1091.34, 1543.46)
            page.w = max(50, sz.0) * K; page.h = max(50, sz.1) * K
            let kind = bg?.int(0) ?? 0
            if kind == 1 || kind == 2, let id = bg?.str(kind == 1 ? 4 : 3), let pd = blob(id) {
                if sizes[id] == nil { sizes[id] = pdfSizes(pd) }
                let n = sizes[id]?.count ?? 0
                if n > 0 { note.pdfs[id] = pd; page.pdf = (id, kind == 1 ? min(max(0, bg?.int(3) ?? 0), n - 1) : 0) }
            }
            if let c = rec(pr.rec(2)?.str(0)) {
                var all: [(Double, FInk)] = []
                if let ink = c.v[2] as? Data { all = self.ink(ink) }
                for o in c.rec(5)?.items() ?? [] { object(o, &page, &all, blob, &note) }
                page.ink = all.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
            }
            note.pages.append(page)
        }
        return note.pages.isEmpty ? nil : note
    }
    private static func colour(_ r: Rec?) -> FColor? { let c = r?.list(0, Double.self) ?? []; return c.count >= 3 ? FColor(c[0], c[1], c[2], c.count > 3 ? c[3] : 1) : nil }

    /// The ink: a style, then the strokes drawn with it.
    private static func ink(_ d: Data) -> [(Double, FInk)] {
        var b = Bytes(d), out: [(Double, FInk)] = []
        var col = FColor.black, blend = 0, dash = 0
        while let tag = b.be(2) {
            if tag == 0xf102 {
                let c = (0..<4).compactMap { _ in b.be(8).map(Double.init(bitPattern:)) }
                guard c.count == 4, let m = b.be(2), let ds = b.be(8) else { break }
                col = FColor(c[0], c[1], c[2], c[3]); blend = Int(m); dash = ds == 0 ? 0 : 1
                continue
            }
            guard tag == 0xf101, b.skip(8), let layout = b.be(2), layout <= 1, b.skip(16), let z = b.be(8), b.skip(4), let nom = b.be(8).map(Double.init(bitPattern:)), b.skip(4), let n = b.be(4).map({ Int($0) }) else { break }
            let dims = layout == 1 ? 3 : 2
            guard n <= b.left else { break }
            func f() -> Double { b.be(4).map { Double(Float(bitPattern: UInt32($0))) } ?? .nan }
            var v: [[Double]] = []
            if n <= 4 { guard b.left >= n * 4 * dims else { break }; v = (0..<n).map { _ in (0..<dims).map { _ in f() } } }
            else {
                guard b.left >= 8 * dims + 2 * n * dims else { break }
                let r = (0..<dims).map { _ in (f(), f()) }
                v = (0..<n).map { _ in (0..<dims).map { k in r[k].0 + Double(b.be(2) ?? 0) / 65535 * r[k].1 } }
            }
            guard n > 0, v.allSatisfy({ $0.allSatisfy(Foreign.ok) }) else { continue }
            let w0 = nom.isFinite && nom > 0 ? 2 * nom * K : 0.5
            var k = FInk(); k.color = col; k.hl = blend == 1; k.dash = dash == 1 ? "dash" : nil
            k.pts = v.flatMap { [$0[0] * K, $0[1] * K, dims == 3 ? max(0.05, 2 * $0[2] * K) : w0] }
            out.append((Double(z), k))
        }
        return out
    }
    private static func object(_ o: Rec, _ page: inout FPage, _ ink: inout [(Double, FInk)], _ blob: (String?) -> Data?, _ note: inout FNote) {
        guard let d = o.rec(6), let type = d.int(1), let box = o.rec(2)?.list(1, Double.self), box.count >= 4, box.allSatisfy(Foreign.ok) else { note.lose("objects"); return }
        let cx = box[0], cy = box[1], w = abs(box[2]), h = abs(box[3]), th = box.count > 4 ? box[4] : 0, z = o.num(5) ?? 0
        func at(_ x: Double, _ y: Double) -> (Double, Double) { let a = x - w / 2, b = y - h / 2; return ((cx + a * cos(th) - b * sin(th)) * K, (cy + a * sin(th) + b * cos(th)) * K) }
        switch type {
        case 1:
            guard let img = blob(d.str(0xa)), Foreign.kind(img) != .other, w > 0, h > 0 else { note.lose("pictures"); return }
            page.pics.append(FPic(x: (cx - w / 2) * K, y: (cy - h / 2) * K, w: w * K, h: h * K, data: img, turn: th * 180 / .pi))
        case 2:
            guard let t = d.rec(4) else { return }
            let strings = t.list(2, String.self), counts = t.list(3, Double.self), keys = t.list(4, Double.self)
            let lists = [1: 5, 2: 6, 3: 6, 4: 8, 5: 8, 6: 7, 7: 7, 8: 8, 9: 9, 10: 10, 11: 10, 12: 10, 13: 5, 14: 5]
            var next: [Int: Int] = [:], st: [Int: Any] = [:], k = 0, runs: [FRun] = []
            for (i, s) in strings.enumerated() {
                let n = i < counts.count ? max(0, Int(counts[i])) : 0
                for key in keys.dropFirst(k).prefix(n) {
                    guard let src = lists[Int(key)], let l = t.v[src] as? [Any], next[src, default: 0] < l.count else { continue }
                    st[Int(key)] = l[next[src, default: 0]]; next[src, default: 0] += 1
                }
                k += n
                let text = s.replacingOccurrences(of: "\u{200b}", with: "")
                if text.isEmpty { continue }
                runs.append(FRun(text: text, bold: st[2] as? Bool ?? false, italic: st[3] as? Bool ?? false, underline: (st[4] as? Double ?? 0) != 0, size: (st[10] as? Double ?? 22) * K, color: colour(st[6] as? Rec)))
            }
            guard !runs.isEmpty else { return }
            page.texts.append(FText(x: (cx - w / 2 + 5) * K, y: (cy - h / 2 + 2) * K, w: max(10, (w - 10) * K), h: max(10, (h - 4) * K), runs: runs, align: ["left", "center", "right"][min(2, max(0, Int(st[8] as? Double ?? 0)))]))
        case 3, 6, 12, 20, 21:
            let s = d.rec(7), lw = max(0, s?.num(2) ?? 0), line = colour(s?.rec(7)), inside = colour(d.rec(5)?.rec(1))
            var paths: [([Double], Bool)] = []
            func flat(_ p: [(Double, Double)]) -> [Double] { p.flatMap { q -> [Double] in let r = at(q.0, q.1); return [r.0, r.1, max(0.3, lw * K)] } }
            if type == 3 { paths = [(flat([(0, 0), (w, 0), (w, h), (0, h), (0, 0)]), true)] }
            else if type == 6 { paths = [(flat((0...60).map { let a = Double($0) / 60 * 2 * .pi; return (w / 2 + w / 2 * cos(a), h / 2 + h / 2 * sin(a)) }), true)] }
            else if let p = d.rec(0xd) {
                let c = p.list(1, Double.self), sz = d.size(2), sx = sz.map { $0.0 > 1e-9 ? w / $0.0 : 1 } ?? 1, sy = sz.map { $0.1 > 1e-9 ? h / $0.1 : 1 } ?? 1
                let q = stride(from: 0, to: c.count - 1, by: 2).map { (c[$0] * sx, c[$0 + 1] * sy) }
                var i = 0, cur: [(Double, Double)] = []
                func end(_ closed: Bool) { if cur.count > 1 { paths.append((flat(closed ? cur + [cur[0]] : cur), closed)) }; cur = [] }
                for cmd in p.list(2, Double.self) {
                    let need = [0: 1, 1: 1, 2: 2, 3: 3][Int(cmd)] ?? 0
                    if Int(cmd) == 4 { end(true); continue }
                    guard need > 0, i + need <= q.count else { break }
                    let g = Array(q[i..<i + need]); i += need
                    if Int(cmd) == 0 || cur.isEmpty { end(false); cur = [g[need - 1]]; continue }
                    let a = cur[cur.count - 1]
                    if need == 1 { cur.append(g[0]) } else {
                        let c1 = need == 3 ? g[0] : (a.0 + 2 / 3 * (g[0].0 - a.0), a.1 + 2 / 3 * (g[0].1 - a.1)), e = g[need - 1]
                        let c2 = need == 3 ? g[1] : (e.0 + 2 / 3 * (g[0].0 - e.0), e.1 + 2 / 3 * (g[0].1 - e.1))
                        let f = Foreign.flatten([(a.0, a.1, 1), (e.0, e.1, 1)], [(c1.0, c1.1, c2.0, c2.1)], step: 4)
                        for k in stride(from: 3, to: f.count - 2, by: 3) { cur.append((f[k], f[k + 1])) }
                    }
                }
                end(false)
            }
            for (p, closed) in paths where lw > 0 || inside != nil {
                var k = FInk(); k.pts = p; k.color = line ?? inside ?? .black; k.closed = closed; k.fill = closed ? inside : nil
                k.dash = (s?.rec(3)?.int(0) ?? 0) != 0 ? "dash" : nil
                ink.append((z, k))
            }
        default: note.lose("objects")
        }
    }
}

/// reMarkable: an .rmdoc (a zip) or one page's .rm, version 6. A page is a tree of groups with lines in them, kept so
/// that edits on two devices merge.
enum RemarkableRead {
    private struct ID: Hashable { let a: Int, b: Int }
    private struct Line { var tool: Int, color: FColor?, colorID: Int, pts: [(Double, Double, Double)] }
    private struct Item { let id: ID, left: ID, right: ID; let value: Value }
    private enum Value { case none, line(Line), group(ID), marks([(Double, Double, Double, Double)], FColor?, Int) }
    private final class Scene {
        var items: [ID: [Item]] = [:], hidden = Set<ID>(), anchor: [ID: ID] = [:], dx: [ID: Double] = [:], size: (Double, Double)?
        var words: [(id: ID, left: ID, right: ID, text: String)] = [], styles: [ID: Int] = [:], tx = 0.0, ty = 0.0, tw = 0.0, hasText = false
    }
    static let U = 72.0 / 226
    static let palette: [Int: UInt32] = [0: 0xff000000, 1: 0xff909090, 2: 0xffffffff, 3: 0xfffbf719, 4: 0xff00ff00, 5: 0xffffc0cb, 6: 0xff4e69c9, 7: 0xffb33e39, 8: 0xff7d7d7d, 9: 0xffffed75, 10: 0xffa1d87d, 11: 0xff8bd0e5, 12: 0xffb782cd, 13: 0xfff7e851]

    /// Tagged fields: a number, whose low four bits say how long the value is.
    private struct S {
        var b: Bytes
        mutating func tag(_ i: Int, _ k: Int) -> Bool { let p = b.p; guard let x = b.varint(), x >> 4 == i, x & 15 == k else { b.p = p; return false }; return true }
        func peek() -> (Int, Int)? { var c = b; return c.varint().map { ($0 >> 4, $0 & 15) } }
        mutating func rawID() -> ID? { guard let a = b.u8(), let c = b.varint() else { return nil }; return ID(a: a, b: c) }
        mutating func id(_ i: Int) -> ID? { tag(i, 15) ? rawID() : nil }
        mutating func int(_ i: Int) -> Int? { tag(i, 4) ? b.u32() : nil }
        mutating func float(_ i: Int) -> Double? { tag(i, 4) ? b.f32() : nil }
        mutating func double(_ i: Int) -> Double? { tag(i, 8) ? b.f64() : nil }
        mutating func byte(_ i: Int) -> Int? { tag(i, 1) ? b.u8() : nil }
        mutating func sub(_ i: Int) -> S? { guard tag(i, 12), let n = b.u32(), let d = b.take(n) else { return nil }; return S(b: Bytes(d)) }
        mutating func skip() -> Bool {
            guard let x = b.varint() else { return false }
            switch x & 15 { case 15: return rawID() != nil; case 12: return b.u32().map { b.skip($0) } ?? false; case 8: return b.skip(8); case 4: return b.skip(4); case 1: return b.skip(1); default: return false }
        }
        /// The value of a field that remembers who changed it last.
        mutating func latest<T>(_ i: Int, _ f: (inout S) -> T?) -> T? { guard var s = sub(i), s.id(1) != nil else { return nil }; return f(&s) }
        mutating func rgba(_ i: Int) -> FColor? { while let t = peek() { if t == (i, 4) { return int(i).map { FColor(argb: UInt32(truncatingIfNeeded: $0)) } }; if !skip() { return nil } }; return nil }
    }

    private static func scene(_ d: Data) -> Scene? {
        let head = Array("reMarkable .lines file, version=6".utf8)
        guard d.count > 43, [UInt8](d.prefix(head.count)) == head else { return nil }
        let sc = Scene()
        var f = Bytes(d); _ = f.skip(43)
        while f.left >= 8, let n = f.u32(), let h = f.take(4), let body = f.take(n) {
            let ver = Int(h[2]), type = Int(h[3])
            var s = S(b: Bytes(body))
            switch type {
            case 2:
                guard let id = s.id(1) else { continue }
                _ = s.sub(2)
                if let v = s.latest(3, { $0.byte(2) }), v == 0 { sc.hidden.insert(id) }
                while let t = s.peek() {
                    if t == (7, 12) { sc.anchor[id] = s.latest(7) { $0.id(2) } } else if t == (10, 12) { sc.dx[id] = s.latest(10) { $0.float(2) } } else if !s.skip() { break }
                }
            case 3, 4, 5:
                guard let parent = s.id(1), let id = s.id(2), let l = s.id(3), let r = s.id(4), s.int(5) != nil else { continue }
                var v = Value.none
                if var x = s.sub(6), x.b.u8() != nil {
                    if type == 4 { if let g = x.id(2) { v = .group(g) } }
                    else if type == 5, let tool = x.int(1), let col = x.int(2), x.double(3) != nil, x.float(4) != nil, var p = x.sub(5) {
                        var pts: [(Double, Double, Double)] = []
                        if ver == 1 { while p.b.left >= 24, let a = p.b.f32(), let c = p.b.f32(), p.b.skip(8), let w = p.b.f32(), p.b.skip(4) { pts.append((a, c, w)) } }
                        else { while p.b.left >= 14, let a = p.b.f32(), let c = p.b.f32(), p.b.skip(2), let w = p.b.u16(), p.b.skip(2) { pts.append((a, c, Double(w) / 4)) } }
                        v = .line(Line(tool: tool, color: x.rgba(8), colorID: col, pts: pts.filter { Foreign.ok($0.0) && Foreign.ok($0.1) && Foreign.ok($0.2) }))
                    } else if type == 3 {
                        _ = x.int(2); _ = x.int(3)
                        if let col = x.int(4), x.sub(5) != nil, var q = x.sub(6), let n = q.b.varint(), n <= q.b.left / 32 {
                            let rs = (0..<n).compactMap { _ -> (Double, Double, Double, Double)? in guard let a = q.b.f64(), let c = q.b.f64(), let w = q.b.f64(), let h = q.b.f64() else { return nil }; return (a, c, w, h) }
                            v = .marks(rs, x.rgba(10), col)
                        }
                    }
                }
                sc.items[parent, default: []].append(Item(id: id, left: l, right: r, value: v))
            case 7:
                guard s.id(1) != nil, var body = s.sub(2), var outer = body.sub(1), var inner = outer.sub(1), let n = inner.b.varint() else { continue }
                sc.hasText = true
                for _ in 0..<min(n, 200_000) {
                    guard var t = inner.sub(0), let id = t.id(2), let l = t.id(3), let r = t.id(4), let gone = t.int(5) else { break }
                    var text = ""
                    if var u = t.sub(6), let m = u.b.varint(), u.b.u8() != nil { text = u.b.text(m) ?? ""; if u.peek().map({ $0 == (2, 4) }) == true { text = "" } }
                    sc.words.append((id, l, r, gone > 0 ? "" : text))
                }
                if var fo = body.sub(2), var fi = fo.sub(1), let n = fi.b.varint() {
                    for _ in 0..<min(n, 200_000) { guard let c = fi.rawID(), fi.id(1) != nil, var g = fi.sub(2), g.b.u8() != nil, let st = g.b.u8() else { break }; sc.styles[c] = st }
                }
                if var p = s.sub(3), let x = p.b.f64(), let y = p.b.f64() { sc.tx = x; sc.ty = y }
                sc.tw = s.float(4) ?? 936
            case 13: while let t = s.peek() { if t == (5, 12), var z = s.sub(5), let w = z.b.u32(), let h = z.b.u32(), w > 99, h > 99 { sc.size = (Double(w), Double(h)) } else if !s.skip() { break } }
            default: break
            }
        }
        return sc
    }
    /// Items in reading order: each says what it came after and before when it was made.
    private static func order(_ l: [(id: ID, left: ID, right: ID)]) -> [Int] {
        var index: [ID: Int] = [:]; for (i, x) in l.enumerated() where index[x.id] == nil { index[x.id] = i }
        var after: [[Int]] = Array(repeating: [], count: l.count), deg = Array(repeating: 0, count: l.count)
        for (i, x) in l.enumerated() {
            if let j = index[x.left], j != i { after[j].append(i); deg[i] += 1 }
            if let j = index[x.right], j != i { after[i].append(j); deg[j] += 1 }
        }
        func before(_ a: Int, _ b: Int) -> Bool { l[a].id.a != l[b].id.a ? l[a].id.a > l[b].id.a : l[a].id.b < l[b].id.b }
        // what's ready, kept sorted (last first)
        var ready = l.indices.filter { deg[$0] == 0 }.sorted { before($1, $0) }, out: [Int] = []
        while let i = ready.popLast() {
            out.append(i)
            for j in after[i] { deg[j] -= 1; if deg[j] == 0 { var lo = 0, hi = ready.count; while lo < hi { let m = (lo + hi) / 2; if before(j, ready[m]) { lo = m + 1 } else { hi = m } }; ready.insert(j, at: lo) } }
        }
        if out.count < l.count { let s = Set(out); out += l.indices.filter { !s.contains($0) } }
        return out
    }
    private static func page(_ sc: Scene?, canvas: (Double, Double), pdf: (String, Int, Double, Double)?, _ note: inout FNote) -> FPage {
        var page = FPage(), ink: [FInk] = [], text: FText?
        if let sc {
            // typed text: letters in order, cut into paragraphs, which groups of ink can hang from
            var y = sc.ty + 33.6, anchors: [ID: Double] = [ID(a: 0, b: 0xFFFFFFFFFFFE): sc.hasText ? y : 0]
            if sc.hasText {
                var chars: [(id: ID, left: ID, right: ID)] = [], ch: [Character] = []
                for w in sc.words { let c = Array(w.text); for (k, x) in c.enumerated() { let id = ID(a: w.id.a, b: w.id.b + k); chars.append((id, k == 0 ? w.left : ID(a: w.id.a, b: w.id.b + k - 1), k == c.count - 1 ? w.right : ID(a: w.id.a, b: w.id.b + k + 1))); ch.append(x) } }
                let tall = [2: 150.0, 4: 35, 5: 35, 6: 35, 7: 35], dot = [4: "• ", 5: "◦ ", 6: "☐ ", 7: "☑ "]
                var runs: [FRun] = [], line = "", style = sc.styles[ID(a: 0, b: 0)] ?? 1
                func end() { runs.append(FRun(text: (runs.isEmpty ? "" : "\n") + (dot[style] ?? "") + line, bold: style == 2 || style == 3, size: style == 2 ? 22 : 11)); y += tall[style] ?? 70; line = "" }
                for i in order(chars) { if ch[i] == "\n" { end(); style = sc.styles[chars[i].id] ?? 1 } else { line.append(ch[i]) }; anchors[chars[i].id] = y }
                end()
                if !runs.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = FText(x: sc.tx, y: sc.ty, w: sc.tw > 0 ? sc.tw : 936, h: 100, runs: runs) }
            }
            anchors[ID(a: 0, b: 0xFFFFFFFFFFFF)] = sc.hasText ? y : canvas.1
            var seen = Set<ID>()
            func walk(_ g: ID, _ dx: Double, _ dy: Double, _ depth: Int) {
                guard depth < 60, seen.insert(g).inserted, !sc.hidden.contains(g) else { return }
                let l = sc.items[g] ?? []
                for i in order(l.map { ($0.id, $0.left, $0.right) }) {
                    switch l[i].value {
                    case .group(let c): walk(c, dx + (sc.dx[c] ?? 0), dy + (sc.anchor[c].flatMap { anchors[$0] } ?? 0), depth + 1)
                    case .line(let s):
                        guard ![6, 8].contains(s.tool), !s.pts.isEmpty else { continue }
                        var k = FInk(); k.hl = [5, 18, 23].contains(s.tool); k.color = s.color ?? FColor(argb: palette[s.colorID] ?? 0xff000000)
                        k.pts = s.pts.flatMap { [$0.0 + dx, $0.1 + dy, max(0.5, $0.2)] }
                        ink.append(k)
                    case .marks(let rs, let c, let id):
                        for r in rs where r.3 > 0 { var k = FInk(); k.hl = true; k.color = c ?? FColor(argb: palette[id] ?? 0xfffbf719); k.pts = [r.0 + dx, r.1 + dy + r.3 / 2, r.3, r.0 + r.2 + dx, r.1 + dy + r.3 / 2, r.3]; ink.append(k) }
                    case .none: break
                    }
                }
            }
            walk(ID(a: 0, b: 1), 0, 0, 0)
        }
        var ox = -canvas.0 / 2, oy = 0.0
        if let p = pdf { page.w = p.2; page.h = p.3; page.pdf = (p.0, p.1); ox = -p.2 / 2 / U }
        else {
            // the page grows with what's written past its edges
            var x1 = canvas.0 / 2, y1 = canvas.1
            for s in ink { for i in stride(from: 0, to: s.pts.count - 2, by: 3) { let x = s.pts[i], y = s.pts[i + 1]; if x < ox - 8 { ox = x - 48 }; if x > x1 + 8 { x1 = x + 48 }; if y < oy - 8 { oy = y - 48 }; if y > y1 + 8 { y1 = y + 48 } } }
            page.w = (x1 - ox) * U; page.h = (y1 - oy) * U
        }
        for s in ink { var k = s; for i in stride(from: 0, to: s.pts.count - 2, by: 3) { k.pts[i] = (s.pts[i] - ox) * U; k.pts[i + 1] = (s.pts[i + 1] - oy) * U; k.pts[i + 2] *= U }; page.ink.append(k) }
        if var t = text { t.x = (t.x - ox) * U; t.y = (t.y - oy) * U; t.w *= U; page.texts.append(t) }
        return page
    }
    static func rm(_ d: Data) -> FNote? {
        guard let s = scene(d) else { return nil }
        var n = FNote(); n.pages = [page(s, canvas: s.size ?? (1404, 1872), pdf: nil, &n)]
        return n
    }
    static func doc(_ z: ZipFile, pdfSizes: (Data) -> [(Double, Double)]) -> FNote? {
        guard let cn = z.names.first(where: { $0.hasSuffix(".content") && !$0.contains("/") }), let c = z.read(cn).flatMap(Foreign.json) as? [String: Any] else { return nil }
        let id = String(cn.dropLast(8))
        var note = FNote()
        note.title = ((z.read(id + ".metadata").flatMap(Foreign.json) as? [String: Any])?["visibleName"] as? String) ?? ""
        let tmpl = z.read(id + ".pagedata").map { String(decoding: $0, as: UTF8.self).components(separatedBy: "\n") } ?? []
        var pages: [(id: String, paper: String, pdf: Int?)] = []
        if let l = (c["cPages"] as? [String: Any])?["pages"] as? [[String: Any]] {
            func v(_ m: [String: Any], _ k: String) -> Any? { (m[k] as? [String: Any])?["value"] }
            pages = l.enumerated().filter { ((v($0.element, "deleted") as? NSNumber)?.intValue ?? 0) == 0 }
                .sorted { let a = v($0.element, "idx") as? String ?? "", b = v($1.element, "idx") as? String ?? ""; return a == b ? $0.offset < $1.offset : a < b }
                .compactMap { m in (m.element["id"] as? String).map { ($0, v(m.element, "template") as? String ?? "", (v(m.element, "redir") as? NSNumber)?.intValue) } }
        } else if let l = c["pages"] as? [String] {
            let r = c["redirectionPageMap"] as? [NSNumber] ?? []
            pages = l.enumerated().map { ($0.element, $0.offset < tmpl.count ? tmpl[$0.offset] : "", $0.offset < r.count ? r[$0.offset].intValue : nil) }
        }
        var sizes: [(Double, Double)] = []
        if let p = z.read(id + ".pdf") { sizes = pdfSizes(p); if !sizes.isEmpty { note.pdfs[id] = p } }
        let scenes = pages.map { p in z.read("\(id)/\(p.id).rm").flatMap(scene) }
        let any = scenes.compactMap { $0?.size }.first
        for (p, s) in zip(pages, scenes) {
            var cv = s?.size ?? any ?? (1404, 1872)
            if (c["orientation"] as? String == "landscape") != (cv.0 > cv.1) { cv = (cv.1, cv.0) }
            var g = page(s, canvas: cv, pdf: p.pdf.flatMap { $0 >= 0 && $0 < sizes.count ? (id, $0, sizes[$0].0, sizes[$0].1) : nil }, &note)
            let t = p.paper.lowercased()
            g.paper = t.contains("dot") ? "dots" : t.contains("grid") || t.contains("square") ? "grid" : t.contains("line") || t.contains("ruled") ? "lined" : "blank"
            note.pages.append(g)
        }
        return note.pages.isEmpty ? nil : note
    }
}
