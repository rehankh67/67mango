import Foundation

/// A binary property list, with the references (UIDs) an NSKeyedArchiver file is made of, which Foundation won't show.
enum BPlist {
    struct UID: Hashable { let n: Int }
    static func parse(_ d: Data) -> Any? {
        let b = [UInt8](d)
        guard b.count > 40, b.starts(with: Array("bplist0".utf8)) else {
            return try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)      // an XML one
        }
        let t = b.count - 32, osz = Int(b[t + 6]), rsz = Int(b[t + 7])
        func be(_ at: Int, _ n: Int) -> Int? { guard n >= 0, n <= 8, at >= 0, at + n <= b.count else { return nil }; return Int(truncatingIfNeeded: (0..<n).reduce(UInt64(0)) { $0 << 8 | UInt64(b[at + $1]) }) }
        guard let count = be(t + 8, 8), let top = be(t + 16, 8), let table = be(t + 24, 8), count > 0, count <= b.count, osz > 0, rsz > 0 else { return nil }
        var done: [Any?] = Array(repeating: nil, count: count), busy = Set<Int>()
        func object(_ i: Int, _ depth: Int) -> Any? {
            guard i >= 0, i < count, depth < 200 else { return nil }
            if let x = done[i] { return x }
            guard busy.insert(i).inserted, let at = be(table + i * osz, osz), at >= 0, at < t else { return nil }
            defer { busy.remove(i) }
            let hi = b[at] >> 4, lo = Int(b[at] & 15)
            var p = at + 1
            func size() -> Int? {
                if lo < 15 { return lo }
                guard p < b.count, b[p] >> 4 == 1 else { return nil }
                let n = 1 << Int(b[p] & 15)
                guard let v = be(p + 1, n) else { return nil }
                p += 1 + n; return v
            }
            var out: Any?
            switch hi {
            case 0: out = lo == 8 ? false : lo == 9 ? true : nil
            case 1:
                let n = 1 << lo
                if n == 16 { out = be(p + 8, 8) } else if let v = be(p, n) { out = v }
            case 2:
                if lo == 2, let v = be(p, 4) { out = Double(Float(bitPattern: UInt32(truncatingIfNeeded: v))) } else if lo == 3, let v = be(p, 8) { out = Double(bitPattern: UInt64(bitPattern: Int64(v))) }
            case 3: if let v = be(p, 8) { out = Date(timeIntervalSinceReferenceDate: Double(bitPattern: UInt64(bitPattern: Int64(v)))) }
            case 4: if let n = size(), n >= 0, n <= b.count - p { out = Data(b[p..<p + n]) }
            case 5: if let n = size(), n >= 0, n <= b.count - p { out = String(decoding: b[p..<p + n], as: UTF8.self) }
            case 6: if let n = size(), n >= 0, n <= (b.count - p) / 2 { out = String(decoding: (0..<n).map { UInt16(b[p + $0 * 2]) << 8 | UInt16(b[p + $0 * 2 + 1]) }, as: UTF16.self) }
            case 8: if let v = be(p, lo + 1) { out = UID(n: v) }
            case 10, 12: if let n = size(), n >= 0, n <= (b.count - p) / rsz { out = (0..<n).map { k -> Any in be(p + k * rsz, rsz).flatMap { object($0, depth + 1) } ?? NSNull() } }
            case 13:
                if let n = size(), n >= 0, n <= (b.count - p) / (2 * rsz) {
                    var m: [String: Any] = [:]; m.reserveCapacity(n)
                    for k in 0..<n {
                        guard let ki = be(p + k * rsz, rsz), let vi = be(p + (n + k) * rsz, rsz), let key = object(ki, depth + 1) else { continue }
                        m[key as? String ?? "\(key)"] = object(vi, depth + 1) ?? NSNull()
                    }
                    out = m
                }
            default: break
            }
            done[i] = .some(out)
            return out
        }
        return object(top, 0)
    }
}

/// An NSKeyedArchiver file, followed by name.
struct Archive {
    let objs: [Any]
    private(set) var root: Any?
    init?(_ d: Data) {
        guard let m = BPlist.parse(d) as? [String: Any], let o = m["$objects"] as? [Any], let top = m["$top"] as? [String: Any] else { return nil }
        objs = o
        root = deref(top["root"] ?? top["$0"] ?? top.values.first)
    }
    func deref(_ v: Any?) -> Any? {
        var v = v, n = 0
        while let u = v as? BPlist.UID { guard u.n >= 0, u.n < objs.count, n < 64 else { return nil }; v = objs[u.n]; n += 1 }
        if v is NSNull { return nil }
        if let s = v as? String, s == "$null" { return nil }
        return v
    }
    func get(_ o: Any?, _ k: String) -> Any? { deref((deref(o) as? [String: Any])?[k]) }
    func className(_ o: Any?) -> String { string(get(get(o, "$class"), "$classname")) ?? "" }
    func string(_ v: Any?) -> String? {
        switch deref(v) {
        case let s as String: return s
        case let d as Data: return String(decoding: d, as: UTF8.self)
        case let m as [String: Any]: return string(m["NS.string"] ?? m["NS.bytes"])
        default: return nil
        }
    }
    func num(_ v: Any?) -> Double? {
        switch deref(v) {
        case let b as Bool: return b ? 1 : 0
        case let i as Int: return Double(i)
        case let d as Double: return d
        case let n as NSNumber: return n.doubleValue
        case let s as String: return Double(s)
        default: return nil
        }
    }
    func data(_ v: Any?) -> Data { switch deref(v) { case let d as Data: return d; case let m as [String: Any]: return deref(m["NS.data"]) as? Data ?? Data(); default: return Data() } }
    /// "key0", "key1" or "NS.key.0", "NS.key.1"… in order.
    private func numbered(_ m: [String: Any], _ kind: String) -> [Any] {
        m.compactMap { k, v in let k = k.hasPrefix("NS.") ? k.dropFirst(3) : k[...]; return k.hasPrefix(kind) ? (Int(k.dropFirst(kind.count).drop { $0 == "." || $0 == "$" || $0 == "_" }).map { ($0, v) }) : nil }.sorted { $0.0 < $1.0 }.map(\.1)
    }
    func array(_ v: Any?) -> [Any] {
        switch deref(v) {
        case let a as [Any]: return a.compactMap { deref($0) }
        case let m as [String: Any]: return ((deref(m["NS.objects"]) as? [Any]) ?? numbered(m, "object")).compactMap { deref($0) }
        default: return []
        }
    }
    func dict(_ v: Any?) -> [String: Any] {
        guard let m = deref(v) as? [String: Any] else { return [:] }
        let keys = (deref(m["NS.keys"]) as? [Any]) ?? numbered(m, "key"), vals = (deref(m["NS.objects"]) as? [Any]) ?? numbered(m, "object")
        if keys.isEmpty { return m["$class"] == nil ? m.compactMapValues { deref($0) } : [:] }
        var out: [String: Any] = [:]
        for (k, v) in zip(keys, vals) { if let n = string(k) ?? num(k).map({ "\($0)" }), let x = deref(v) { out[n] = x } }
        return out
    }
    /// "{1, 2}" or "{{1, 2}, {3, 4}}"
    func nums(_ v: Any?) -> [Double] { (string(v) ?? "").split { "{}, ".contains($0) }.compactMap { Double($0) } }
    func color(_ v: Any?) -> FColor? {
        guard let m = deref(v) as? [String: Any] else { return nil }
        if m["UIRed"] != nil || m["UIGreen"] != nil || m["UIBlue"] != nil { return FColor(num(m["UIRed"]) ?? 0, num(m["UIGreen"]) ?? 0, num(m["UIBlue"]) ?? 0, num(m["UIAlpha"]) ?? 1) }
        if let w = num(m["UIWhite"]) { return FColor(w, w, w, num(m["UIAlpha"]) ?? 1) }
        func ascii(_ k: String) -> [Double] { String(decoding: data(m[k]).filter { $0 != 0 }, as: UTF8.self).split(separator: " ").compactMap { Double($0) } }
        let c = ascii("NSRGB"); if c.count >= 3 { return FColor(c[0], c[1], c[2], c.count > 3 ? c[3] : 1) }
        let w = ascii("NSWhite"); return w.first.map { FColor($0, $0, $0, w.count > 1 ? w[1] : 1) }
    }
}
