import Foundation

extension URL {
    /// The PDF copy kept next to a notebook in Files.
    var pdfCopy: URL { deletingPathExtension().appendingPathExtension("pdf") }
    /// When this file was last changed, asked of the disk each time (nil when it isn't there).
    var changedAt: Date? { (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date }
}
import Compression

/// A small XML tree (Office files are zips of XML).
final class XNode {
    let name: String            // without its prefix ("a:t" → "t")
    let full: String
    var attrs: [String: String]
    var kids: [XNode] = []
    var text = ""
    init(_ full: String, _ attrs: [String: String]) {
        self.full = full; self.attrs = attrs
        name = full.split(separator: ":").last.map(String.init) ?? full
    }
    /// An attribute by its name without prefix (r:id → id), or with it.
    func attr(_ k: String) -> String? { attrs[k] ?? attrs.first { $0.key.split(separator: ":").last.map(String.init) == k }?.value }
    func child(_ n: String) -> XNode? { kids.first { $0.name == n } }
    func children(_ n: String) -> [XNode] { kids.filter { $0.name == n } }
    /// Every node below with this name, in document order.
    func all(_ n: String) -> [XNode] {
        var out: [XNode] = []
        func walk(_ x: XNode) { for k in x.kids { if k.name == n { out.append(k) }; walk(k) } }
        walk(self); return out
    }

    static func parse(_ d: Data) -> XNode? {
        let p = XMLParser(data: d)
        let b = Builder(); p.delegate = b
        p.shouldProcessNamespaces = false
        return p.parse() ? b.root : b.root
    }
    private final class Builder: NSObject, XMLParserDelegate {
        var root: XNode?
        var stack: [XNode] = []
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String: String] = [:]) {
            let n = XNode(e, a)
            if let top = stack.last { top.kids.append(n) } else { root = n }
            stack.append(n)
        }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName q: String?) { _ = stack.popLast() }
        func parser(_ p: XMLParser, foundCharacters s: String) { stack.last?.text += s }
    }
}

extension String {
    /// Escaped for XML text and attributes.
    var xml: String {
        var s = ""
        for c in unicodeScalars {
            switch c {
            case "&": s += "&amp;"
            case "<": s += "&lt;"
            case ">": s += "&gt;"
            case "\"": s += "&quot;"
            case "'": s += "&apos;"
            default:
                // characters XML 1.0 doesn't allow (control codes) are dropped
                if c.value < 0x20 && c != "\n" && c != "\t" && c != "\r" { continue }
                s.unicodeScalars.append(c)
            }
        }
        return s
    }
}

/// Reading a zip that's in memory (or mapped): its files by name.
struct ZipFile {
    let data: Data
    let entries: [String: Zip.Entry]
    init?(_ d: Data) {
        guard let es = Zip.entries(d) else { return nil }
        data = d
        var m: [String: Zip.Entry] = [:]
        for e in es { m[e.name] = e }
        entries = m
    }
    init?(url: URL) {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        self.init(d)
    }
    func read(_ name: String) -> Data? { entries[name].flatMap { Zip.read(data, $0) } }
    func xml(_ name: String) -> XNode? { read(name).flatMap(XNode.parse) }
    var names: [String] { entries.keys.sorted() }
}

/// Writes a zip, one file at a time, straight to disk (stored or deflated; zip64 when it gets big).
final class ZipWriter {
    private let fh: FileHandle
    /// A write failed (no room left): the archive isn't whole.
    private(set) var failed = false
    private func put(_ d: Data) { guard !failed else { return }; do { try fh.write(contentsOf: d) } catch { failed = true } }     // (`fh.write` crashes the app on a full disk)
    private var central = Data()
    private var count = 0
    private var offset: UInt64 = 0
    init?(_ url: URL) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let h = try? FileHandle(forWritingTo: url) else { return nil }
        fh = h
    }
    /// Adds a file. Small text files are compressed; pictures and other packed data are stored as they are.
    func add(_ name: String, _ d: Data, compress: Bool? = nil) {
        let crc = CRC32.of(d)
        let squeeze = compress ?? (d.count > 256 && d.count < 64 << 20)
        var body = d, method: UInt16 = 0
        if squeeze, let z = Self.deflate(d), z.count < d.count { body = z; method = 8 }
        write(name, body, method: method, crc: crc, size: UInt64(d.count))
    }
    /// Adds a file that's on disk, stored, read in 1 MB pieces (for backups of big notebooks).
    func addFile(_ name: String, from url: URL) -> Bool {
        guard let rh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? rh.close() }
        // CRC first (one pass), then copy (second pass): never the whole file in memory
        var crc = CRC32(); var size: UInt64 = 0
        while let c = try? rh.read(upToCount: 1 << 20), !c.isEmpty { crc.update(c); size += UInt64(c.count) }
        try? rh.seek(toOffset: 0)
        let nm = Data(name.utf8)
        let big = size >= 0xFFFF_FFFF || offset >= 0xFFFF_FFFF
        var h = Data()
        h.le32(0x04034b50); h.le16(big ? 45 : 20); h.le16(0x0800); h.le16(0); h.le16(0); h.le16(0x21)
        h.le32(crc.value); h.le32(big ? 0xFFFF_FFFF : UInt32(size)); h.le32(big ? 0xFFFF_FFFF : UInt32(size))
        h.le16(UInt16(nm.count)); h.le16(big ? 20 : 0); h.append(nm)
        if big { h.le16(1); h.le16(16); h.le64(size); h.le64(size) }
        let at = offset
        put(h); offset += UInt64(h.count)
        while let c = try? rh.read(upToCount: 1 << 20), !c.isEmpty { autoreleasepool { put(c) }; offset += UInt64(c.count) }
        addCentral(nm, method: 0, crc: crc.value, csize: size, size: size, at: at)
        return true
    }
    private func write(_ name: String, _ body: Data, method: UInt16, crc: UInt32, size: UInt64) {
        let nm = Data(name.utf8)
        let csize = UInt64(body.count)
        let big = size >= 0xFFFF_FFFF || csize >= 0xFFFF_FFFF || offset >= 0xFFFF_FFFF
        var h = Data()
        h.le32(0x04034b50); h.le16(big ? 45 : 20); h.le16(0x0800); h.le16(method); h.le16(0); h.le16(0x21)
        h.le32(crc); h.le32(big ? 0xFFFF_FFFF : UInt32(csize)); h.le32(big ? 0xFFFF_FFFF : UInt32(size))
        h.le16(UInt16(nm.count)); h.le16(big ? 20 : 0); h.append(nm)
        if big { h.le16(1); h.le16(16); h.le64(size); h.le64(csize) }
        let at = offset
        put(h); put(body); offset += UInt64(h.count) + csize
        addCentral(nm, method: method, crc: crc, csize: csize, size: size, at: at)
    }
    private func addCentral(_ nm: Data, method: UInt16, crc: UInt32, csize: UInt64, size: UInt64, at: UInt64) {
        let big = size >= 0xFFFF_FFFF || csize >= 0xFFFF_FFFF || at >= 0xFFFF_FFFF
        var c = Data()
        c.le32(0x02014b50); c.le16(big ? 45 : 20); c.le16(big ? 45 : 20); c.le16(0x0800); c.le16(method); c.le16(0); c.le16(0x21)
        c.le32(crc); c.le32(big ? 0xFFFF_FFFF : UInt32(csize)); c.le32(big ? 0xFFFF_FFFF : UInt32(size))
        c.le16(UInt16(nm.count)); c.le16(big ? 28 : 0); c.le16(0); c.le16(0); c.le16(0); c.le32(0)
        c.le32(big ? 0xFFFF_FFFF : UInt32(at)); c.append(nm)
        if big { c.le16(1); c.le16(24); c.le64(size); c.le64(csize); c.le64(at) }
        central.append(c); count += 1
    }
    @discardableResult func close() -> Bool {
        let cdAt = offset
        put(central); offset += UInt64(central.count)
        let big = count >= 0xFFFF || cdAt >= 0xFFFF_FFFF
        if big {
            let z64 = offset
            var e = Data()
            e.le32(0x06064b50); e.le64(44); e.le16(45); e.le16(45); e.le32(0); e.le32(0)
            e.le64(UInt64(count)); e.le64(UInt64(count)); e.le64(UInt64(central.count)); e.le64(cdAt)
            e.le32(0x07064b50); e.le32(0); e.le64(z64); e.le32(1)
            put(e); offset += UInt64(e.count)
        }
        var e = Data()
        e.le32(0x06054b50); e.le16(0); e.le16(0)
        e.le16(big ? 0xFFFF : UInt16(count)); e.le16(big ? 0xFFFF : UInt16(count))
        e.le32(big ? 0xFFFF_FFFF : UInt32(central.count)); e.le32(big ? 0xFFFF_FFFF : UInt32(cdAt)); e.le16(0)
        put(e)
        return (try? fh.close()) != nil && !failed
    }
    /// Raw DEFLATE (what zip wants; Apple's ZLIB is raw deflate).
    static func deflate(_ d: Data) -> Data? {
        guard !d.isEmpty else { return Data() }
        var out = Data(count: d.count + 1024)
        let n = out.withUnsafeMutableBytes { dst in
            d.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, d.count + 1024, src.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { return nil }
        out.count = n
        return out
    }
}

struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    private var c: UInt32 = 0xFFFF_FFFF
    mutating func update(_ d: Data) {
        var x = c
        d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in for v in b { x = Self.table[Int((x ^ UInt32(v)) & 0xFF)] ^ (x >> 8) } }
        c = x
    }
    var value: UInt32 { c ^ 0xFFFF_FFFF }
    static func of(_ d: Data) -> UInt32 { var x = CRC32(); x.update(d); return x.value }
}

extension Data {
    mutating func le16(_ v: UInt16) { append(UInt8(v & 0xFF)); append(UInt8(v >> 8)) }
    mutating func le32(_ v: UInt32) { le16(UInt16(v & 0xFFFF)); le16(UInt16(v >> 16)) }
    mutating func le64(_ v: UInt64) { le32(UInt32(v & 0xFFFF_FFFF)); le32(UInt32(v >> 32)) }
}
