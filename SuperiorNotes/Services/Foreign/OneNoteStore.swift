import Foundation

/// A GUID with a number: how OneNote names everything.
struct OneID: Hashable {
    var a: UInt64 = 0, b: UInt64 = 0, n: Int = 0
    static let none = OneID()
    init() {}
    /// "{84DEFAB9-AAA3-4A0D-A3A8-520C77AC7073}"
    init(_ s: String, _ n: Int = 0) {
        let h = s.filter(\.isHexDigit), v = stride(from: 0, to: 32, by: 2).map { UInt8(h.dropFirst($0).prefix(2), radix: 16) ?? 0 }
        let o = [3, 2, 1, 0, 5, 4, 7, 6, 8, 9, 10, 11, 12, 13, 14, 15].map { v[$0] }
        var b = Bytes(o); a = b.le(8) ?? 0; self.b = b.le(8) ?? 0; self.n = n
    }
    init(a: UInt64, b: UInt64, n: Int) { self.a = a; self.b = b; self.n = n }
}
extension Bytes {
    mutating func guid(_ n: Int = 0) -> OneID? { guard let a = le(8), let c = le(8) else { return nil }; return OneID(a: a, b: c, n: n) }
    mutating func guid20() -> OneID? { guard let g = guid(), let n = u32() else { return nil }; return OneID(a: g.a, b: g.b, n: n) }
}

/// One thing in a OneNote file: what it is and its properties by number. Values are numbers' raw bytes, flags, links to
/// other things, or sets of more properties.
final class OneObj {
    let kind: Int, props: [Int: Value]
    enum Value { case none, flag(Bool), bytes([UInt8]), refs([OneID?]), cells([(OneID, OneID)?]), sets([[Int: Value]]) }
    init(_ k: Int, _ p: [Int: Value]) { kind = k; props = p }
    func bytes(_ k: Int) -> [UInt8]? { Self.bytes(props, k) }
    static func bytes(_ p: [Int: Value], _ k: Int) -> [UInt8]? { if case .bytes(let b)? = p[k] { return b }; return nil }
    static func num(_ p: [Int: Value], _ k: Int) -> Int? { bytes(p, k).flatMap { var b = Bytes($0); return b.le(min(8, $0.count)).map { Int(truncatingIfNeeded: $0) } } }
    static func float(_ p: [Int: Value], _ k: Int) -> Double? { bytes(p, k).flatMap { $0.count == 4 ? { var b = Bytes($0); return b.f32() }($0) : nil }.flatMap { $0.isFinite ? $0 : nil } }
    func num(_ k: Int) -> Int? { Self.num(props, k) }
    func float(_ k: Int) -> Double? { Self.float(props, k) }
    /// Lengths are in half inches.
    func length(_ k: Int) -> Double? { float(k).map { $0 * 36 } }
    func flag(_ k: Int) -> Bool { if case .flag(let b)? = props[k] { return b }; return false }
    func refs(_ k: Int) -> [OneID?] { if case .refs(let r)? = props[k] { return r }; return [] }
    func links(_ k: Int) -> [OneID] { refs(k).compactMap { $0 } }
    func text(_ k: Int) -> String? { bytes(k).map { b in String(decoding: stride(from: 0, to: b.count - 1, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 }, as: UTF16.self).trimmingCharacters(in: CharacterSet(charactersIn: "\0")) } }
    func sets(_ k: Int) -> [[Int: Value]] { if case .sets(let s)? = props[k] { return s }; return [] }

    /// Reads properties; `find` turns the short numbers links are stored as into names.
    static func parse(_ raw: [UInt8], _ find: ([Int], [Int], [Int]) -> ([OneID?], [(OneID, OneID)?])?) -> [Int: Value]? {
        var b = Bytes(raw)
        func stream() -> (ids: [Int], more: Bool, absent: Bool)? { guard let h = b.u32() else { return nil }; let n = h & 0xffffff; guard n * 4 <= b.left else { return nil }; return ((0..<n).map { _ in b.u32() ?? 0 }, h & 0x40000000 != 0, h & 0x80000000 != 0) }
        guard let o = stream() else { return nil }
        var sp: [Int] = [], cx: [Int] = []
        if !o.absent { guard let s = stream() else { return nil }; sp = s.ids; if s.more { guard let c = stream() else { return nil }; cx = c.ids } }
        guard let (oids, cells) = find(o.ids, sp, cx) else { return nil }
        var oi = 0, ci = 0
        func set(_ depth: Int) -> [Int: Value]? {
            guard depth < 16, let n = b.u16(), n * 4 <= b.left else { return nil }
            let ids = (0..<n).map { _ in b.u32() ?? 0 }
            var out: [Int: Value] = [:]
            for id in ids {
                let v: Value
                func objs(_ n: Int) -> Value? { guard n >= 0, oi + n <= oids.count else { return nil }; defer { oi += n }; return .refs(Array(oids[oi..<oi + n])) }
                func spaces(_ n: Int) -> Value? { guard n >= 0, ci + n <= cells.count else { return nil }; defer { ci += n }; return .cells(Array(cells[ci..<ci + n])) }
                switch id >> 26 & 31 {
                case 1: v = .none
                case 2: v = .flag(id & 0x80000000 != 0)
                case 3, 4, 5, 6: guard let x = b.take([3: 1, 4: 2, 5: 4, 6: 8][id >> 26 & 31]!) else { return nil }; v = .bytes(x)
                case 7: guard let n = b.u32(), let x = b.take(n) else { return nil }; v = .bytes(x)
                case 8: guard let x = objs(1) else { return nil }; v = x
                case 9: guard let n = b.u32(), let x = objs(n) else { return nil }; v = x
                case 10, 12: guard let x = spaces(1) else { return nil }; v = x
                case 11, 13: guard let n = b.u32(), let x = spaces(n) else { return nil }; v = x
                case 16:
                    guard let n = b.u32() else { return nil }
                    var l: [[Int: Value]] = []
                    if n > 0 { guard b.skip(4), n <= b.left / 2 else { return nil }; for _ in 0..<n { guard let s = set(depth + 1) else { return nil }; l.append(s) } }
                    v = .sets(l)
                case 17: guard let s = set(depth + 1) else { return nil }; v = .sets([s])
                default: return nil
                }
                out[id & 0x7fffffff] = v
            }
            return out
        }
        return set(0)
    }
}

/// A page or a section inside the file: its things by name.
class OneSpace {
    var roots: [Int: OneID] = [:]
    private var seen: [OneID: OneObj?] = [:]
    func get(_ id: OneID?) -> OneObj? { guard let id else { return nil }; if let o = seen[id] { return o }; let o = make(id); seen[id] = .some(o); return o }
    func make(_ id: OneID) -> OneObj? { nil }
    func file(_ id: OneID?) -> Data? { nil }
}

protocol OneStore { func root() -> OneSpace?; func space(_ c: (OneID, OneID)) -> OneSpace? }

/// A section as OneDrive hands it out: cells of revisions of groups of objects.
final class OneCloudStore: OneStore {
    private struct Cell: Hashable { let c: OneID, s: OneID }
    private struct El { let type: Int, from: Int, to: Int; let b: [UInt8] }
    private final class Rec { var kind = 0, raw: [UInt8]?, oids: [OneID] = [], cells: [(OneID, OneID)] = [], blob: OneID? }
    private let b: [UInt8]
    private var els: [OneID: El] = [:], cells: [Cell: OneID] = [:], revs: [OneID: OneID] = [:], top: [OneID: Cell] = [:]
    private static let usual = OneID("84DEFAB9-AAA3-4A0D-A3A8-520C77AC7073", 1)

    private static func cu(_ r: inout Bytes) -> Int? {
        guard let f = r.u8() else { return nil }
        if f == 0 { return 0 }; if f == 0x80 { return r.le(8).flatMap { $0 < 1 << 40 ? Int($0) : nil } }
        for w in 1..<8 where f & ((1 << w) - 1) == 1 << (w - 1) { r.p -= 1; return r.le(w).map { Int($0 >> UInt64(w)) } }
        return nil
    }
    private static func id(_ r: inout Bytes) -> OneID? {
        guard let f = r.u8() else { return nil }
        if f == 0 { return OneID.none }
        let n: Int?
        if f & 7 == 4 { n = f >> 3 } else if f & 63 == 32 { n = r.u8().map { (f | $0 << 8) >> 6 } } else if f & 127 == 64 { r.p -= 1; n = r.le(3).map { Int($0 >> 7) } } else if f == 0x80 { n = r.u32() } else { n = nil }
        return n.flatMap { r.guid($0) }
    }
    /// A stream object: its type, whether it has others inside, its body, and where it ends.
    private static func head(_ b: [UInt8], _ p: Int, _ end: Int) -> (stop: Bool, type: Int, deep: Bool, from: Int, to: Int)? {
        guard p < end else { return nil }
        let f = Int(b[p])
        if f & 3 == 1 { return (true, f >> 2, false, p + 1, p + 1) }
        guard p + 2 <= end else { return nil }
        let h2 = f | Int(b[p + 1]) << 8
        if f & 3 == 3 { return (true, h2 >> 2, false, p + 2, p + 2) }
        if f & 3 == 0 { let n = h2 >> 9; guard p + 2 + n <= end else { return nil }; return (false, h2 >> 3 & 63, h2 & 4 != 0, p + 2, p + 2 + n) }
        guard p + 4 <= end else { return nil }
        let h = h2 | Int(b[p + 2]) << 16 | Int(b[p + 3]) << 24
        var n = h >> 17, at = p + 4
        if n == 0x7fff { var r = Bytes(Array(b[at..<min(end, at + 9)])); guard let l = cu(&r), l >= 0 else { return nil }; n = l; at += r.p }
        guard n <= end - at else { return nil }
        return (false, h >> 3 & 0x3fff, h & 4 != 0, at, at + n)
    }
    private static func skip(_ b: [UInt8], _ p: Int, _ end: Int, _ depth: Int = 0) -> Int? {
        guard depth < 24 else { return nil }
        var p = p
        while let h = head(b, p, end) { if h.stop { return h.to }; if h.deep { guard let q = skip(b, h.to, end, depth + 1) else { return nil }; p = q } else { p = h.to } }
        return nil
    }
    private static func kids(_ e: El, _ at: Int? = nil) -> [(type: Int, from: Int, to: Int)] {
        var p = at ?? e.from, out: [(Int, Int, Int)] = []
        while let h = head(e.b, p, e.to), !h.stop { out.append((h.type, h.from, h.to)); if h.deep { guard let q = skip(e.b, h.to, e.to) else { break }; p = q } else { p = h.to } }
        return out
    }
    private func at(_ e: El, _ k: (type: Int, from: Int, to: Int)) -> Bytes { Bytes(Array(e.b[k.from..<k.to])) }

    init?(_ d: Data) {
        b = [UInt8](d)
        guard let h = Self.head(b, 68, b.count), h.type == 0x7a, let pk = Self.head(b, h.to, b.count), pk.type == 0x15 else { return nil }
        var p = pk.to, parts: [OneID: (Int, [(Int, [UInt8])])] = [:]
        func element(_ b: [UInt8], _ p: Int, _ end: Int) {
            guard let h = Self.head(b, p, end) else { return }
            var r = Bytes(Array(b[h.from..<h.to]))
            guard let id = Self.id(&r), let s = r.u8(), s != 0x80 || r.skip(24), let t = Self.cu(&r) else { return }
            let e = El(type: t, from: h.to, to: end, b: b)
            if t == 6 {        // a piece of a bigger element
                for k in Self.kids(e) where k.type == 0x6a { var q = at(e, k); if let w = Self.id(&q), let all = Self.cu(&q), let from = Self.cu(&q), let n = Self.cu(&q), let x = q.take(min(n, q.left)), all <= self.b.count, from >= 0, from + x.count <= all { parts[w, default: (all, [])].1.append((from, x)) } }
            } else { els[id] = e }
        }
        while let h = Self.head(b, p, b.count), !h.stop {
            guard let end = h.deep ? Self.skip(b, h.to, b.count) : h.to else { break }
            if h.type == 1 { element(b, p, end) }
            p = end
        }
        for (_, v) in parts { var w = [UInt8](repeating: 0, count: v.0); for x in v.1 { w.replaceSubrange(x.0..<x.0 + x.1.count, with: x.1) }; if let h = Self.head(w, 0, w.count), h.type == 1, let end = h.deep ? Self.skip(w, h.to, w.count) : h.to { element(w, 0, end) } }
        for e in els.values {
            if e.type == 1 {
                for k in Self.kids(e) {
                    var r = at(e, k)
                    if k.type == 0x0e, let c = Self.id(&r), let s = Self.id(&r), let m = Self.id(&r) { cells[Cell(c: c, s: s)] = m } else if k.type == 0x0d, let a = Self.id(&r), let m = Self.id(&r) { revs[a] = m }
                }
            } else if e.type == 2 { for k in Self.kids(e) where k.type == 7 { var r = at(e, k); if let a = Self.id(&r), let c = Self.id(&r), let s = Self.id(&r) { top[a] = Cell(c: c, s: s) } } }
        }
        if cells.isEmpty { return nil }
    }
    func root() -> OneSpace? {
        if let c = top[OneID("84DEFAB9-AAA3-4A0D-A3A8-520C77AC7073", 2)], let s = open(c) { return s }
        for c in cells.keys { if let s = open(c), s.get(s.roots[1])?.kind == 0x60007 { return s } }
        return nil
    }
    func space(_ c: (OneID, OneID)) -> OneSpace? { let k = Cell(c: c.0, s: c.1); return open(cells[k] != nil ? k : Cell(c: Self.usual, s: c.1)) }

    private final class Space: OneSpace {
        let st: OneCloudStore, recs: [OneID: Rec]
        init(_ s: OneCloudStore, _ r: [OneID: Rec]) { st = s; recs = r }
        override func make(_ id: OneID) -> OneObj? {
            guard let r = recs[id] else { return nil }
            guard let raw = r.raw else { return OneObj(r.kind, [:]) }
            func pair<T>(_ ids: [Int], _ v: [T]) -> [T?]? { if v.count >= ids.count { return ids.indices.map { v[$0] } }; if v.count == ids.filter({ $0 != 0 }).count { var i = 0; return ids.map { if $0 == 0 { return nil }; defer { i += 1 }; return v[i] } }; return nil }
            return OneObj.parse(raw) { o, s, c in
                guard let a = pair(o, r.oids), let x = pair(s + c, r.cells) ?? pair(s, r.cells) else { return nil }
                return (a.map { $0 == OneID.none ? nil : $0 }, x)
            }.map { OneObj(r.kind, $0) }
        }
        override func file(_ id: OneID?) -> Data? { id.flatMap { recs[$0]?.blob }.flatMap(st.blob) }
    }
    private func blob(_ id: OneID) -> Data? {
        guard let e = els[id], e.type == 10, let k = Self.kids(e).first(where: { $0.type == 2 }) else { return nil }
        var r = at(e, k)
        if let n = Self.cu(&r), n == r.left { return r.take(n).map { Data($0) } }
        return Data(e.b[k.from..<k.to])
    }
    private func open(_ c: Cell) -> OneSpace? {
        guard let m = cells[c].flatMap({ els[$0] }), m.type == 3 else { return nil }
        var rid = OneID.none
        for k in Self.kids(m) where k.type == 0x0b { var r = at(m, k); rid = Self.id(&r) ?? rid }
        var chain: [([OneID], [Int: OneID])] = [], seen = Set<OneID>()
        while rid != OneID.none, seen.insert(rid).inserted, let e = revs[rid].flatMap({ els[$0] }), e.type == 4 {
            var base = OneID.none, groups: [OneID] = [], roots: [Int: OneID] = [:]
            for k in Self.kids(e) {
                var r = at(e, k)
                if k.type == 0x1a { _ = Self.id(&r); base = Self.id(&r) ?? base } else if k.type == 0x19 { if let g = Self.id(&r) { groups.append(g) } }
                else if k.type == 0x0a, let w = Self.id(&r), let o = Self.id(&r) { let role = OneID("4A3717F8-1C14-49E7-9526-81D942DE1741"); if w.a == role.a, w.b == role.b { roots[w.n] = o } }
            }
            chain.append((groups, roots)); rid = base
        }
        if chain.contains(where: { $0.1[3] != nil }) { return nil }         // password protected
        var recs: [OneID: Rec] = [:], roots: [Int: OneID] = [:]
        for (groups, rs) in chain.reversed() { for g in groups { group(g, &recs) }; roots.merge(rs) { $1 } }
        let s = Space(self, recs); s.roots = roots; return s
    }
    private func group(_ id: OneID, _ recs: inout [OneID: Rec]) {
        guard let e = els[id], e.type == 5 else { return }
        var d: Int?, p: Int?
        for k in Self.kids(e) { if k.type == 0x1d, d == nil { d = k.to } else if k.type == 0x1e, p == nil { p = k.to } }
        guard let d, let p else { return }
        let decl = Self.kids(e, d).filter { [0x18, 5].contains($0.type) }, pay = Self.kids(e, p).filter { [0x16, 0x1c, 3].contains($0.type) }
        for (a, x) in zip(decl, pay) {
            var r = at(e, a)
            guard let oid = Self.id(&r) else { continue }
            let blob = a.type == 5 ? Self.id(&r) : nil
            guard let part = Self.cu(&r) else { continue }
            let rec = recs[oid] ?? Rec(); recs[oid] = rec
            if x.type == 3 { continue }
            var q = at(e, x)
            guard let n = Self.cu(&q), n <= q.left else { continue }
            let oids = (0..<n).compactMap { _ in Self.id(&q) }
            guard let m = Self.cu(&q), m <= q.left else { continue }
            let cs = (0..<m).compactMap { _ -> (OneID, OneID)? in guard let c = Self.id(&q), let s = Self.id(&q) else { return nil }; return (c, s) }
            if x.type == 0x1c { rec.blob = Self.id(&q); continue }
            guard let len = Self.cu(&q), let body = q.take(len) else { continue }
            if part == 4 { var k = Bytes(body); rec.kind = k.u32() ?? 0 } else if part == 1 { rec.raw = body; rec.oids = oids; rec.cells = cs } else if part == 2, let blob { rec.blob = blob }
        }
    }
}

/// A section as OneNote for Windows keeps it on disk: lists of changes, each object in its last state.
final class OneDiskStore: OneStore {
    private struct Node { let id: Int, sf: Int, cf: Int, from: Int, to: Int }
    private struct Decl { var kind: Int, at: Int?, len: Int, names: [Int: OneID], file: String? }
    private struct Rev { var base: OneID; var locked: Bool; var groups: [(Int, Int)] = [], objs: [(OneID, Decl)] = [], roots: [Int: OneID] = [:], names: [Int: OneID] = [:] }
    private let b: [UInt8]
    private var counts: [Int: Int] = [:], spaces: [OneID: (Int, Int)] = [:], files: (Int, Int)?, top: OneID?
    private lazy var store: [OneID: (Int, Int)] = {
        var m: [OneID: (Int, Int)] = [:]
        if let f = files { for n in nodes(f) where n.id == 0x94 { var r = at(n); if let x = ref(&r, n), let g = r.guid() { m[g] = x } } }
        return m
    }()
    private func at(_ n: Node) -> Bytes { Bytes(Array(b[n.from..<n.to])) }
    private func le(_ p: Int, _ n: Int) -> Int { p >= 0 && p + n <= b.count ? Int(truncatingIfNeeded: (0..<n).reduce(UInt64(0)) { $0 | UInt64(b[p + $1]) << (8 * UInt64($1)) }) : 0 }
    private func ref(_ r: inout Bytes, _ n: Node) -> (Int, Int)? {
        let s: Int?, c: Int?
        switch n.sf { case 0: s = r.le(8).map { Int(truncatingIfNeeded: $0) }; case 1: s = r.u32(); case 2: s = r.u16().map { $0 * 8 }; default: s = r.u32().map { $0 * 8 } }
        switch n.cf { case 0: c = r.u32(); case 1: c = r.le(8).map { Int(truncatingIfNeeded: $0) }; case 2: c = r.u8().map { $0 * 8 }; default: c = r.u16().map { $0 * 8 } }
        guard let s, let c, s > 0, c > 0, s <= b.count, c <= b.count - s else { return nil }
        return (s, c)
    }
    private func nodes(_ f: (Int, Int)) -> [Node] {
        var out: [Node] = [], (s, c) = f, seen = Set<Int>(), lim: Int?, list: Int?
        while s > 0, c >= 36, s <= b.count - c, seen.insert(s).inserted, le(s, 8) == Int(bitPattern: 0xA4567AB1F5F7F4C4) {
            let id = le(s + 8, 4)
            if list == nil { list = id; lim = counts[id] } else if id != list { break }
            var p = s + 16; let end = s + c - 20
            while p + 4 <= end {
                if let lim, out.count >= lim { return out }
                let h = le(p, 4), fid = h & 0x3ff, n = h >> 10 & 0x1fff
                if fid == 0xff || n < 4 || p + n > end { break }
                out.append(Node(id: fid, sf: h >> 23 & 3, cf: h >> 25 & 3, from: p + 4, to: p + n)); p += n
            }
            if let lim, out.count >= lim { return out }
            (s, c) = (le(s + c - 20, 8), le(s + c - 12, 4))
        }
        return out
    }
    init?(_ d: Data) {
        b = [UInt8](d)
        guard b.count > 1024 else { return nil }
        // only what was written completely counts
        var left = le(96, 4), s = le(160, 8), c = le(168, 4), wait: [Int: Int] = [:], seen = Set<Int>()
        while left > 0, s > 0, c >= 12, s <= b.count - c, seen.insert(s).inserted {
            var p = s
            while p + 20 <= s + c, left > 0 { let a = le(p, 4); if a == 1 { counts.merge(wait) { $1 }; wait = [:]; left -= 1 } else if a >= 16 { wait[a] = le(p + 4, 4) }; p += 8 }
            (s, c) = (le(s + c - 12, 8), le(s + c - 4, 4))
        }
        for n in nodes((le(172, 8), le(180, 4))) {
            var r = at(n)
            if n.id == 4 { top = r.guid20() } else if n.id == 8 { if let x = ref(&r, n), let g = r.guid20() { spaces[g] = x } } else if n.id == 0x90 { files = ref(&r, n) }
        }
        if top == nil, spaces.count == 1 { top = spaces.keys.first }
        if top == nil { return nil }
    }
    func root() -> OneSpace? { top.flatMap(open) }
    func space(_ c: (OneID, OneID)) -> OneSpace? { open(c.1) }

    private final class Space: OneSpace {
        let st: OneDiskStore, objs: [OneID: Decl]
        init(_ s: OneDiskStore, _ o: [OneID: Decl]) { st = s; objs = o }
        override func make(_ id: OneID) -> OneObj? {
            guard let d = objs[id] else { return nil }
            guard d.kind & 0x20000 != 0, let at = d.at else { return OneObj(d.kind, [:]) }
            func n(_ c: Int) -> OneID? { OneDiskStore.name(c, d.names) }
            return OneObj.parse(Array(st.b[at..<at + d.len])) { o, s, c in (o.map(n), (s + c).map { n($0).map { (OneID.none, $0) } }) }.map { OneObj(d.kind, $0) }
        }
        override func file(_ id: OneID?) -> Data? {
            guard let f = id.flatMap({ objs[$0]?.file }), f.hasPrefix("<ifndf>"), let (s, c) = st.store[OneID(String(f.dropFirst(7)))] else { return nil }
            var r = Bytes(Array(st.b[s..<s + c]))
            guard r.skip(16), let n = r.le(8).map({ Int(truncatingIfNeeded: $0) }), r.skip(12), let x = r.take(n) else { return nil }
            return Data(x)
        }
    }
    private static func name(_ c: Int, _ t: [Int: OneID]) -> OneID? { c == 0 ? nil : t[c >> 8].map { OneID(a: $0.a, b: $0.b, n: c & 255) } }

    private func open(_ id: OneID) -> OneSpace? {
        guard let m = spaces[id] else { return nil }
        var list: (Int, Int)?
        for n in nodes(m) where n.id == 0x10 { var r = at(n); list = ref(&r, n) ?? list }
        guard let list else { return nil }
        var revs: [OneID: Rev] = [:], order: [OneID] = [], now: OneID?, label: OneID?, cur: OneID?, names: [Int: OneID] = [:], roots: [(Int, Int)] = []
        for n in nodes(list) {
            var r = at(n)
            switch n.id {
            case 0x1b, 0x1e, 0x1f:
                guard let rid = r.guid20(), let base = r.guid20(), n.id != 0x1b || r.skip(8), let role = r.u32(), let enc = r.u16() else { continue }
                let ctx = n.id == 0x1f ? r.guid20() ?? OneID.none : OneID.none
                revs[rid] = Rev(base: base, locked: enc == 2); order.append(rid); cur = rid; names = [:]; roots = []
                if role == 1, ctx == OneID.none { label = rid }
            case 0x1c:
                if let c = cur { let old = revs[revs[c]!.base]?.names ?? [:]; revs[c]!.names = names; for (role, x) in roots { if let o = Self.name(x, names) ?? Self.name(x, old) { revs[c]!.roots[role] = o } } }
                cur = nil
            case 0x5c: if let rid = r.guid20(), revs[rid] != nil, r.u32() == 1 { label = rid }
            case 0x5d: if let rid = r.guid20(), let role = r.u32(), let ctx = r.guid20(), revs[rid] != nil, role == 1, ctx == OneID.none { label = rid }
            default:
                guard let c = cur else { continue }
                switch n.id {
                case 0x7c: revs[c]!.locked = true
                case 0xb0: if let g = ref(&r, n) { revs[c]!.groups.append(g) }
                case 0x21, 0x22: names = [:]
                case 0x24: if let i = r.u32(), let g = r.guid() { names[i] = g }
                case 0x25: if let s = r.u32(), let d = r.u32() { names[d] = revs[revs[c]!.base]?.names[s] }
                case 0x26: if let s = r.u32(), let k = r.u32(), let d = r.u32(), let old = revs[revs[c]!.base]?.names { for i in 0..<min(k, old.count) { if let g = old[s + i] { names[d + i] = g } } }
                case 0x5a: if let o = r.guid20(), let role = r.u32() { revs[c]!.roots[role] = o }
                case 0x59: if let x = r.u32(), let role = r.u32() { roots.append((role, x)) }
                default: if let d = declare(n, names) { revs[c]!.objs.append(d) }
                }
            }
        }
        now = label ?? order.last
        var chain: [Rev] = [], seen = Set<OneID>()
        while let x = now, let v = revs[x], seen.insert(x).inserted { chain.append(v); now = v.base }
        if chain.isEmpty || chain.contains(where: \.locked) { return nil }
        var objs: [OneID: Decl] = [:], tops: [Int: OneID] = [:]
        func add(_ id: OneID, _ d: Decl) { var d = d; if d.kind == 0 { guard let o = objs[id] else { return }; d.kind = o.kind; d.file = o.file }; objs[id] = d }
        for v in chain.reversed() {
            for g in v.groups {
                var t: [Int: OneID] = [:]
                for n in nodes(g) { if n.id == 0x21 || n.id == 0x22 { t = [:] } else if n.id == 0x24 { var r = at(n); if let i = r.u32(), let x = r.guid() { t[i] = x } } else if n.id == 0xb8 { break } else if let d = declare(n, t) { add(d.0, d.1) } }
            }
            for (i, d) in v.objs { add(i, d) }
            tops.merge(v.roots) { $1 }
        }
        let s = Space(self, objs); s.roots = tops; return s
    }
    private func declare(_ n: Node, _ t: [Int: OneID]) -> (OneID, Decl)? {
        var r = at(n)
        switch n.id {
        case 0x72, 0x73:
            guard let c = r.u32(), let k = r.u32(), r.skip(n.id == 0x72 ? 1 : 4), let l = r.u32(), let s = r.take(l * 2), let id = Self.name(c, t) else { return nil }
            return (id, Decl(kind: k, at: nil, len: 0, names: t, file: String(decoding: stride(from: 0, to: s.count - 1, by: 2).map { UInt16(s[$0]) | UInt16(s[$0 + 1]) << 8 }, as: UTF16.self)))
        case 0x2d, 0x2e, 0x41, 0x42, 0xa4, 0xa5, 0xc4, 0xc5:
            let x = ref(&r, n)
            guard let c = r.u32() else { return nil }
            let k: Int? = n.id == 0x41 || n.id == 0x42 ? 0 : n.id == 0x2d || n.id == 0x2e ? r.u16().map { 0x20000 | $0 & 0x3ff } : r.u32()
            guard let k, let id = Self.name(c, t) else { return nil }
            return (id, Decl(kind: k, at: x?.0, len: x?.1 ?? 0, names: t, file: nil))
        default: return nil
        }
    }
}
