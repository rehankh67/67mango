import SwiftUI
import PDFKit
import PencilKit
import AVFoundation
import Compression

/// Which app a file is from, told by what's in it (two apps use .note, and files arrive with the wrong name).
enum ForeignKind: String, CaseIterable {
    case notability, ntb, noteful, remarkable, rm, samsung, onenote, collanote, flexcil, nebo, xournal, excalidraw, obsidian, tldraw, rnote, inkml, saber, pencilkit
    var app: String {
        ["notability": "Notability", "ntb": "Notability", "noteful": "Noteful", "remarkable": "reMarkable", "rm": "reMarkable", "samsung": "Samsung Notes", "onenote": "OneNote", "collanote": "CollaNote", "flexcil": "Flexcil", "nebo": "Nebo",
         "xournal": "Xournal++", "excalidraw": "Excalidraw", "obsidian": "Obsidian", "tldraw": "tldraw", "rnote": "Rnote", "inkml": "InkML", "saber": "Saber", "pencilkit": "PencilKit"][rawValue] ?? rawValue
    }
    /// The endings these files have (besides .zip).
    static let exts = ["note", "ntb", "noteful", "rmdoc", "rm", "sdocx", "one", "onepkg", "cnote", "flx", "flex", "nebo", "xopp", "xoj", "excalidraw", "tldr", "rnote", "inkml", "sba", "sbn2", "sbn", "pkdrawing", "drawing"]

    static func of(_ d: Data, name: String) -> ForeignKind? {
        let b = [UInt8](d.prefix(64)), ext = (name as NSString).pathExtension.lowercased()
        func starts(_ s: String) -> Bool { b.starts(with: Array(s.utf8)) }
        if b.starts(with: [0x50, 0x4b, 3, 4]) || b.starts(with: [0x50, 0x4b, 5, 6]) { return ZipFile(d).flatMap { of(names: $0.names) } }
        if NotefulRead.isOne(d) { return .noteful }
        if starts("reMarkable .lines") { return .rm }
        if OneNoteRead.isOne(d) { return .onenote }
        if starts("wrd") || ["pkdrawing", "drawing"].contains(ext) { return .pencilkit }
        if b.starts(with: [0x1f, 0x8b]) { return gunzip(d).flatMap { of(text: $0, ext) } }
        if ["sbn2", "sbn"].contains(ext) { return .saber }
        return of(text: d, ext)
    }
    private static func of(text d: Data, _ ext: String) -> ForeignKind? {
        let s = String(decoding: d.prefix(ext == "md" ? 200_000 : 6000), as: UTF8.self)
        if s.contains("<xournal") || s.contains("<MrWriter") { return .xournal }
        if s.contains("InkML") || ext == "inkml" { return .inkml }
        if s.contains("tldrawFileFormatVersion") { return .tldraw }
        if s.range(of: "\"type\"\\s*:\\s*\"excalidraw\"", options: .regularExpression) != nil { return .excalidraw }
        if ext == "md", s.contains("excalidraw-plugin") { return .obsidian }
        if ext == "rnote" { return .rnote }
        if ext == "cnote", s.hasPrefix("{") { return .collanote }
        return nil
    }
    static func of(names l: [String]) -> ForeignKind? {
        let l = l.filter { !$0.hasPrefix("__MACOSX") }
        func has(_ f: (String) -> Bool) -> Bool { l.contains(where: f) }
        func base(_ s: String) -> String { (s as NSString).lastPathComponent }
        func shallow(_ s: String) -> Bool { s.split(separator: "/").count <= 2 }
        if l.contains("noteBundle") { return .ntb }
        // one note's own insides (a zip of several notes isn't any of these)
        if l.filter({ base($0) == "Session.plist" }).count == 1, has({ base($0) == "Session.plist" && shallow($0) }) { return .notability }
        if has({ base($0) == "note.note" && shallow($0) }) { return .samsung }
        if has({ $0.hasSuffix(".content") && !$0.contains("/") }) { return .remarkable }
        if l.contains("rel.json"), has({ $0.hasSuffix("ink.bink") || $0.hasSuffix(".bdom") }) { return .nebo }
        if l.contains("pages.index"), l.contains("info") { return .flexcil }
        if has({ ["basenote.cdat", "manifest.cnm", "note without pdf.cnote"].contains(base($0)) && shallow($0) }) || has({ $0.hasSuffix(".cpage") && shallow($0) }) { return .collanote }
        if l.contains("content.xml"), l.contains("META-INF/version") || l.contains("mimetype"), !has({ $0.hasPrefix("styles.xml") }) { return .xournal }
        if has({ ($0.hasSuffix(".sbn2") || $0.hasSuffix(".sbn")) && !$0.contains("/") }) { return .saber }
        return nil
    }

    static func gunzip(_ d: Data) -> Data? {
        let b = [UInt8](d)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b else { return nil }
        var p = 10; let f = b[3]
        if f & 4 != 0 { guard p + 2 <= b.count else { return nil }; p += 2 + Int(b[p]) + Int(b[p + 1]) << 8 }
        if f & 8 != 0 { while p < b.count, b[p] != 0 { p += 1 }; p += 1 }
        if f & 16 != 0 { while p < b.count, b[p] != 0 { p += 1 }; p += 1 }
        if f & 2 != 0 { p += 2 }
        guard p < b.count else { return nil }
        return inflate(d.dropFirst(p))
    }
    /// Raw deflate, whatever size it comes out (up to 1 GB).
    static func inflate(_ d: Data) -> Data? {
        var out = Data(), at = d.startIndex
        guard let f = try? InputFilter(.decompress, using: .zlib, readingFrom: { n -> Data? in
            guard at < d.endIndex else { return nil }
            let e = min(d.endIndex, at + n); defer { at = e }; return d.subdata(in: at..<e)
        }) else { return nil }
        while let c = try? f.readData(ofLength: 1 << 20), !c.isEmpty { out.append(c); if out.count > 1 << 30 { return nil } }
        return out.isEmpty ? nil : out
    }

    func read(_ d: Data) -> FNote? {
        func zip<T>(_ f: (ZipFile) -> T?) -> T? { ZipFile(d).flatMap(f) }
        let plain = d.starts(with: [0x1f, 0x8b]) ? Self.gunzip(d) ?? d : d
        let sizes = ForeignImport.pdfSizes
        switch self {
        case .notability: return zip { NotabilityRead.read($0, pdfSizes: sizes) }
        case .ntb: return zip { NotabilityNew.read($0, pdfSizes: sizes) }
        case .noteful: return NotefulRead.read(d, pdfSizes: sizes)
        case .remarkable: return zip { RemarkableRead.doc($0, pdfSizes: sizes) }
        case .rm: return RemarkableRead.rm(d)
        case .samsung: return zip { SamsungRead.read($0) }
        case .onenote: return OneNoteRead.read(d)
        case .collanote: return CollaNoteRead.read(d, zip: ZipFile(d), pdfSizes: sizes, pencil: PencilKitRead.ink)
        case .flexcil: return zip { FlexcilRead.read($0, pdfSizes: sizes) }
        case .nebo: return zip { NeboRead.read($0) }
        case .xournal:
            if d.starts(with: [0x50, 0x4b]) { return zip { z in z.xml("content.xml").flatMap { XournalRead.read($0, pdf: { f in z.read(f) ?? z.names.first { ($0 as NSString).lastPathComponent == (f as NSString).lastPathComponent }.flatMap(z.read) }, pdfSizes: sizes) } } }
            return XNode.parse(plain).flatMap { XournalRead.read($0, pdf: { _ in nil }, pdfSizes: sizes) }
        case .excalidraw: return ExcalidrawRead.read(d)
        case .obsidian: return ExcalidrawRead.obsidian(String(decoding: d, as: UTF8.self))
        case .tldraw: return TldrawRead.read(d)
        case .rnote: return RnoteRead.read(plain)
        case .inkml: return XNode.parse(plain).flatMap(InkMLRead.read)
        case .saber:
            if d.starts(with: [0x50, 0x4b]) { return zip { z in z.names.first { $0.hasSuffix(".sbn2") || $0.hasSuffix(".sbn") }.flatMap { m in z.read(m).flatMap { SaberRead.read($0, asset: { z.read("\(m).\($0)") }, pdfSizes: sizes) } } } }
            return SaberRead.read(d, asset: { _ in nil }, pdfSizes: sizes)
        case .pencilkit: return PencilKitRead.read(d)
        }
    }
}

/// Apple's own drawings (.pkdrawing), which PencilKit opens.
enum PencilKitRead {
    static func read(_ d: Data) -> FNote? {
        let l = ink(d); guard !l.isEmpty else { return nil }
        var n = FNote(); n.pages = Foreign.paged(l, [], [], scale: 0.75); return n
    }
    static func ink(_ d: Data) -> [FInk] {
        guard let dr = try? PKDrawing(data: d) else { return [] }
        return dr.strokes.map { s -> FInk in
            var k = FInk(); var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
            s.ink.color.getRed(&r, green: &g, blue: &b, alpha: &a)
            k.color = FColor(Double(r), Double(g), Double(b), Double(a)); k.hl = s.ink.inkType == .marker
            let sc = hypot(s.transform.a, s.transform.b)
            k.pts = s.path.interpolatedPoints(by: .distance(2)).flatMap { p -> [Double] in let q = p.location.applying(s.transform); return [Double(q.x), Double(q.y), Double((p.size.width + p.size.height) / 2 * sc)] }
            return k
        }
    }
}

/// Makes notebooks from other apps' files.
enum ForeignImport {
    static func pdfSizes(_ d: Data) -> [(Double, Double)] {
        guard let p = CGDataProvider(data: d as CFData), let doc = CGPDFDocument(p), !doc.isEncrypted || doc.unlockWithPassword("") else { return [] }
        return (1...max(1, doc.numberOfPages)).compactMap { doc.page(at: $0).map { let s = PDFDraw.size($0); return (Double(s.width), Double(s.height)) } }
    }

    /// Reads a file and makes a notebook in `dir`. Nil when it isn't another app's note, or can't be read.
    static func one(_ d: Data, name: String, in dir: URL) -> (url: URL, app: String, lost: [String: Int])? {
        guard let k = ForeignKind.of(d, name: name), var n = k.read(d), !n.pages.isEmpty else { return nil }
        Foreign.readable(&n)
        // the file's name, unless it's only an id (as in a whole backup)
        let own = (name as NSString).deletingPathExtension, coded = own.range(of: "^[0-9A-Fa-f-]{20,}$", options: .regularExpression) != nil
        let title = (coded ? [n.title, own] : [own, n.title]).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? k.app
        return build(n, name: GoodNotesImport.clean(title), in: dir).map { ($0, k.app, n.lost) }
    }

    static func build(_ n: FNote, name: String, in dir: URL) -> URL? {
        let fm = FileManager.default
        var u = dir.appendingPathComponent(name).appendingPathExtension("snote"), c = 2
        while fm.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(name) \(c)").appendingPathExtension("snote"); c += 1 }
        guard (try? fm.createDirectory(at: u, withIntermediateDirectories: true)) != nil else { return nil }
        var nb = Notebook(); nb.named = true; nb.paper = "blank"; nb.pages = []
        // the PDF pages under the notes, one after another in one file
        var docs: [String: CGPDFDocument] = [:], pdfAt: [Int: Int] = [:]
        for (k, v) in n.pdfs { if let p = CGDataProvider(data: v as CFData), let d = CGPDFDocument(p) { docs[k] = d } }
        let under = n.pages.indices.filter { i in n.pages[i].pdf.map { (docs[$0.id]?.numberOfPages ?? 0) > $0.page } ?? false }
        if !under.isEmpty {
            let src = u.appendingPathComponent("source.pdf")
            var box = CGRect(x: 0, y: 0, width: 612, height: 792)
            if let first = n.pages[under[0]].pdf?.id, let d = n.pdfs[first], docs[first]?.numberOfPages == under.count, under.enumerated().allSatisfy({ n.pages[$1].pdf?.id == first && n.pages[$1].pdf?.page == $0 }) {
                try? d.write(to: src)           // a whole document page for page: as it is, with its links and text
            } else if let ctx = CGContext(src as CFURL, mediaBox: &box, nil) {
                for i in under { autoreleasepool {
                    guard let p = n.pages[i].pdf, let pg = docs[p.id]?.page(at: p.page + 1) else { return }
                    var mb = CGRect(origin: .zero, size: PDFDraw.size(pg))
                    ctx.beginPage(mediaBox: &mb); ctx.concatenate(pg.getDrawingTransform(.cropBox, rect: mb, rotate: 0, preserveAspectRatio: true)); ctx.drawPDFPage(pg); ctx.endPage()
                } }
                ctx.closePDF()
            }
            for (k, i) in under.enumerated() { pdfAt[i] = k }
            nb.isPDF = Set(under.compactMap { n.pages[$0].pdf?.page }).count > 1
            if let pd = PDFDocument(url: src), let d = try? JSONEncoder.sn.encode((0..<pd.pageCount).map { k in autoreleasepool { pd.page(at: k)?.string ?? "" } }) { try? d.write(to: u.appendingPathComponent("text.json")) }
        }
        let pics = u.appendingPathComponent("images")
        for (i, p) in n.pages.enumerated() {
            autoreleasepool {
                let s = Double(Ink.PW) / max(p.w, 1)
                var pg = Page(); pg.h = max(40, p.h * s); pg.paper = ["lined", "grid", "dots"].contains(p.paper) ? p.paper : "blank"; pg.pdf = pdfAt[i]
                pg.strokes = p.ink.compactMap { stroke($0, s) }
                for q in p.pics {
                    guard let (f, d, w, h) = picture(q) else { continue }
                    try? fm.createDirectory(at: pics, withIntermediateDirectories: true)
                    guard (try? d.write(to: pics.appendingPathComponent(f))) != nil else { continue }
                    var o = PageObject(kind: "image", x: (q.x + q.w / 2 - w / 2) * s, y: (q.y + q.h / 2 - h / 2) * s, w: w * s, h: h * s, blob: f)
                    if let c = q.crop, abs(q.turn.truncatingRemainder(dividingBy: 360)) < 0.1 { o.crop = [max(0, c.0), max(0, c.1), min(1, c.0 + c.2), min(1, c.1 + c.3)] }
                    pg.images.append(o)
                }
                pg.images += p.texts.compactMap { text($0, s) }
                nb.pages.append(pg)
            }
        }
        for (k, a) in n.sounds.enumerated() {
            let dir = u.appendingPathComponent("audio"), f = UID.make() + "." + (a.name as NSString).pathExtension.lowercased()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            guard (try? a.data.write(to: dir.appendingPathComponent(f))) != nil, let dur = (try? AVAudioPlayer(data: a.data))?.duration else { continue }
            nb.audio = (nb.audio ?? []) + [AudioClip(file: f, start: Double(k), dur: dur, name: "Recording \(k + 1)")]
        }
        _ = NotebookFile.save(nb, at: u)
        return u
    }

    /// Ink at our scale. We draw width × (0.35 + 0.9 × pressure): solved so every point keeps the width it had.
    static func stroke(_ k: FInk, _ s: Double) -> Stroke? {
        let n = k.pts.count / 3
        guard n > 0, k.pts.allSatisfy({ $0.isFinite }) else { return nil }
        let mean = (0..<n).reduce(0.0) { $0 + k.pts[$1 * 3 + 2] } / Double(n)
        var st = Stroke(); st.tool = k.hl ? "hl" : "pen"; st.color = k.color.hex; st.w = max(k.hl ? 2 : 0.3, mean * s); st.dash = k.hl ? nil : k.dash
        st.pts.reserveCapacity(n * 3)
        for i in 0..<n { st.pts += [k.pts[i * 3] * s, k.pts[i * 3 + 1] * s, mean > 0 ? max(0, min(1, (k.pts[i * 3 + 2] / mean - 0.35) / 0.9)) : 0.722] }
        if n == 1 { st.pts += [st.pts[0] + 0.01, st.pts[1] + 0.01, st.pts[2]] }        // a dot
        if k.hl { st.cap = "round" } else if k.color.a < 0.99 { st.op = max(0.05, k.color.a) }
        if k.closed, let f = k.fill { st.shape = true; st.closed = true; st.fl = f.hex + String(format: "%02x", Int(max(0, min(1, f.a)) * 255)) }
        return st
    }
    static func text(_ t: FText, _ s: Double) -> PageObject? {
        let all = t.text
        guard !all.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        // one size for the box: the one most of its text has
        var by: [Double: Int] = [:]; for r in t.runs { by[r.size ?? 12, default: 0] += r.text.count }
        let size = by.max { $0.value < $1.value }?.key ?? 12, base = t.runs.first { !$0.text.isEmpty }?.color ?? .black
        var o = PageObject(kind: "text", x: t.x * s, y: t.y * s, w: max(30, t.w * s), h: max(10, t.h * s), text: all, size: max(4, size * s), color: base.hex)
        o.autoW = false; o.align = t.align == "left" ? nil : t.align
        var at = 0, runs: [TextRun] = []
        for r in t.runs {
            let len = r.text.utf16.count
            if r.bold || r.italic || r.underline || (r.color != nil && r.color?.hex != base.hex) { runs.append(TextRun(loc: at, len: len, b: r.bold ? true : nil, i: r.italic ? true : nil, u: r.underline ? true : nil, c: r.color?.hex == base.hex ? nil : r.color?.hex)) }
            at += len
        }
        if runs.count == 1, runs[0].loc == 0, runs[0].len == at { o.bold = runs[0].b; o.italic = runs[0].i; o.underline = runs[0].u } else if !runs.isEmpty { o.runs = runs }
        o.h = ObjectDraw.textHeight(o)
        return o
    }
    /// A picture as a file, turned if it was turned, and the size of the box it fills.
    private static func picture(_ q: FPic) -> (String, Data, Double, Double)? {
        let kind = Foreign.kind(q.data)
        if abs(q.turn.truncatingRemainder(dividingBy: 360)) < 0.1, kind == .png || kind == .jpeg {
            // as it was, unless it's huge or stored on its side
            if q.data.count < 6_000_000, let im = UIImage(data: q.data), im.imageOrientation == .up, max(im.size.width, im.size.height) <= 4000 { return (UID.make() + (kind == .png ? ".png" : ".jpg"), q.data, q.w, q.h) }
        }
        var img: UIImage?
        if kind == .pdf, let p = CGDataProvider(data: q.data as CFData), let pg = CGPDFDocument(p)?.page(at: 1) {
            let sz = CGSize(width: q.w * 3, height: q.h * 3)
            img = UIGraphicsImageRenderer(size: sz, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false; return f }()).image { c in
                let r = pg.getBoxRect(.cropBox); guard r.width > 0, r.height > 0 else { return }
                c.cgContext.translateBy(x: 0, y: sz.height); c.cgContext.scaleBy(x: sz.width / r.width, y: -sz.height / r.height); c.cgContext.translateBy(x: -r.minX, y: -r.minY); c.cgContext.drawPDFPage(pg)
            }
        } else { img = UIImage.downsampled(q.data) }
        guard let img, img.size.width > 0 else { return nil }
        let t = q.turn * .pi / 180
        if abs(q.turn.truncatingRemainder(dividingBy: 360)) < 0.1 { return img.pngData().map { (UID.make() + ".png", $0, q.w, q.h) } }
        let w = abs(q.w * cos(t)) + abs(q.h * sin(t)), h = abs(q.w * sin(t)) + abs(q.h * cos(t)), k = min(4, max(1, img.size.width / q.w))
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        let out = UIGraphicsImageRenderer(size: CGSize(width: w * k, height: h * k), format: f).image { c in
            c.cgContext.translateBy(x: w * k / 2, y: h * k / 2); c.cgContext.rotate(by: t)
            let box = CGRect(x: -q.w * k / 2, y: -q.h * k / 2, width: q.w * k, height: q.h * k)
            guard let p = q.crop, p.2 > 0, p.3 > 0 else { img.draw(in: box); return }
            c.cgContext.clip(to: box)           // the part that shows fills the box
            let bw = box.width / p.2, bh = box.height / p.3
            img.draw(in: CGRect(x: box.minX - p.0 * bw, y: box.minY - p.1 * bh, width: bw, height: bh))
        }
        return out.pngData().map { (UID.make() + ".png", $0, w, h) }
    }
}
