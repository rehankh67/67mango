import Foundation
import UIKit
import SwiftUI
import PDFKit
import Compression
import UniformTypeIdentifiers

/// How an import is going, for the progress bar (over the app and in Settings).
@MainActor
final class ImportProgress: ObservableObject {
    static let shared = ImportProgress()
    @Published var active = false
    @Published var done = 0
    @Published var total = 0
    @Published var current = ""
    @Published var from = ""            // the app the notes are from, when it's one
    var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }
}

/// The progress bar shown while notebooks are being imported.
struct ImportBar: View {
    @ObservedObject var p = ImportProgress.shared
    var body: some View {
        if p.active {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Importing" + (p.from.isEmpty ? "" : " from \(p.from)") + (p.total > 1 ? " · \(p.done) of \(p.total)" : "…"))
                        .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                }
                ProgressView(value: p.fraction).progressViewStyle(.linear).tint(.accentColor)
                if !p.current.isEmpty { Text(p.current).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(width: 340)
            .surface(in: RoundedRectangle(cornerRadius: UIK.panel, style: .continuous))
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Importing, \(p.done) of \(p.total)")
        }
    }
}

/// Imports GoodNotes notebooks (.goodnotes files, or a GoodNotes backup .zip of them) as Superior Notes
/// notebooks with the handwriting kept as real, editable ink.
///
/// The .goodnotes format (worked out from a real backup; see Tools/goodnotes/convert.py):
/// - a zip: index.events.pb (length-prefixed protobuf event log of pages, papers and attachments),
///   notes/<page uuid + 1> (one per page: element records), attachments/<id> (PDF backgrounds, pictures).
/// - a stroke record: protobuf → field 2 is Apple LZ4 ("bv41" blocks) → a "tpl" typed tuple.
enum GoodNotesImport {
    struct Stats { var notebooks = 0, pages = 0, strokes = 0, pictures = 0, failed: [String] = [] }

    /// What the picker offers: GoodNotes notebooks (its own type, or by extension) and backup zips.
    static let types: [UTType] = {  // built once (each lookup is an IPC call)
        var t: [UTType] = [.zip]
        if let g = UTType("com.goodnotesapp.goodnotes.v5") { t.append(g) }
        if let g = UTType(filenameExtension: "goodnotes") { t.append(g) }
        return t
    }()


    /// Imports .goodnotes files and backup zips into a new "GoodNotes" folder inside `pid`.
    @MainActor static func run(_ urls: [URL], into pid: String?) {
        let lib = Library.shared
        let dest = lib.unique("GoodNotes", ext: nil, in: lib.dir(for: pid))
        let prog = ImportProgress.shared
        guard !prog.active else { UIState.shared.say("An import is already running"); return }
        withAnimation(Motion.panel) { prog.active = true }
        prog.done = 0; prog.total = 0; prog.current = ""; prog.from = "GoodNotes"
        let had = Set(lib.allDocs.map(\.id))
        Task.detached(priority: .userInitiated) {
            var st = Stats()
            // count first, so the bar can show "12 of 121"
            var total = 0
            for u in urls {
                let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
                if u.pathExtension.lowercased() == "goodnotes" { total += 1 }
                else if let d = try? Data(contentsOf: u, options: .alwaysMapped), let es = Zip.entries(d) { total += es.filter { $0.name.lowercased().hasSuffix(".goodnotes") }.count }
            }
            let t = total
            await MainActor.run { prog.total = t }
            let tick: (String) -> Void = { name in Task { @MainActor in prog.done += 1; prog.current = name } }
            for u in urls {
                let access = u.startAccessingSecurityScopedResource()
                defer { if access { u.stopAccessingSecurityScopedResource() } }
                // mapped, not read: the file stays on disk and pages in as it's used
                guard let data = try? Data(contentsOf: u, options: .alwaysMapped) else { st.failed.append(u.lastPathComponent); continue }
                if u.pathExtension.lowercased() == "goodnotes" {
                    autoreleasepool { one(data, name: u.deletingPathExtension().lastPathComponent, in: dest, &st) }
                    tick(u.deletingPathExtension().lastPathComponent)
                } else {
                    backup(data, into: dest, &st, tick: tick)
                }
            }
            let done = st
            await MainActor.run {
                withAnimation(Motion.panel) { prog.active = false }
                lib.scan()
                if done.notebooks == 0 {
                    UIState.shared.say("Nothing to import: choose .goodnotes files or a GoodNotes backup .zip")
                    try? FileManager.default.removeItem(at: dest); lib.scan()
                } else {
                    Habits.imported(since: had)
                    UIState.shared.say("Imported \(done.notebooks) notebook\(done.notebooks == 1 ? "" : "s"), \(done.pages) pages" + (done.failed.isEmpty ? "" : " (\(done.failed.count) couldn't be read)"))
                }
            }
        }
    }

    // MARK: a backup: a zip of .goodnotes files in folders, plus .goodnotesmeta (folder colours)
    static func backup(_ data: Data, into dest: URL, _ st: inout Stats, tick: (String) -> Void = { _ in }) {
        guard let entries = Zip.entries(data) else { st.failed.append("backup"); return }
        var colors: [String: String] = [:]
        if let m = entries.first(where: { $0.name == ".goodnotesmeta" }), let d = Zip.read(data, m),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let items = j["items"] as? [[String: Any]] {
            for it in items { if let p = it["path"] as? String, let c = it["color"] as? String { colors[p] = c } }
        }
        for e in entries where e.name.lowercased().hasSuffix(".goodnotes") && !e.name.contains("__MACOSX") { autoreleasepool {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("gn-" + UUID().uuidString + ".zip")
            defer { try? FileManager.default.removeItem(at: tmp) }
            guard Zip.extract(data, e, to: tmp), let d = try? Data(contentsOf: tmp, options: .alwaysMapped) else { st.failed.append(e.name); return }
            let parts = e.name.split(separator: "/").map(String.init)
            var dir = dest
            for f in parts.dropLast() where !f.isEmpty {
                dir = dir.appendingPathComponent(clean(f), isDirectory: true)
                if !FileManager.default.fileExists(atPath: dir.path) {
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    var fm = FolderMeta(); fm.created = Date()
                    let key = parts.prefix(while: { $0 != f }).joined(separator: "/")
                    let path = key.isEmpty ? f : key + "/" + f
                    if let c = colors[path], c.range(of: "^#?[0-9A-Fa-f]{6}$", options: .regularExpression) != nil {
                        fm.color = "#" + c.replacingOccurrences(of: "#", with: "").lowercased()
                    }
                    try? JSONEncoder.sn.encode(fm).write(to: dir.appendingPathComponent(".folder.json"))   // Library.metaName
                }
            }
            let nm = String(parts.last!.dropLast(".goodnotes".count))
            one(d, name: nm, in: dir, &st)
            tick(nm)
        } }
    }

    static func clean(_ s: String) -> String {
        FileNames.clean(s)
    }

    /// One .goodnotes notebook → a .snote package in `dir`.
    static func one(_ data: Data, name: String, in dir: URL, _ st: inout Stats) {
        guard let entries = Zip.entries(data) else { st.failed.append(name); return }
        var files: [String: Zip.Entry] = [:]
        for e in entries { files[e.name] = e }
        guard let ev = files["index.events.pb"], let evd = Zip.read(data, ev) else { st.failed.append(name); return }
        let (pages, papers, atts) = events(evd)
        guard !pages.isEmpty else { st.failed.append(name); return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var u = dir.appendingPathComponent(clean(name)).appendingPathExtension("snote")
        var n = 2
        while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(clean(name)) \(n)").appendingPathExtension("snote"); n += 1 }
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)

        // The pages under the ink are written straight to source.pdf one at a time (a 600-page
        // document used to be built up in memory, then written, and that ran the iPad out of memory).
        // Each PDF the notebook uses is unpacked to a temp file and opened from there, so only the
        // page being copied is in memory.
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("gn-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        var docs: [String: (URL, CGPDFDocument)?] = [:]
        func doc(_ e: Zip.Entry) -> CGPDFDocument? {
            if let d = docs[e.name] { return d?.1 }
            let f = tmpDir.appendingPathComponent(UUID().uuidString + ".pdf")
            let d = Zip.extract(data, e, to: f) ? CGPDFDocument(f as CFURL) : nil
            docs[e.name] = d.map { (f, $0) }
            return d
        }
        // what goes under each page: (document, 1-based page) or a blank page of a size
        var under: [(Zip.Entry?, Int, CGSize)] = []
        var usedDocs: [String: Int] = [:]
        for p in pages {
            let pa = p.paper.flatMap { papers[$0] }
            let W = pa?.w ?? 1122, H = pa?.h ?? 1452
            let blank = CGSize(width: W * 6 / 11, height: H * 6 / 11)
            if let a = pa?.att, let e = files["attachments/" + (atts[a] ?? a)], let d = doc(e) {
                let n = max(1, pa?.page ?? 1)
                if n <= d.numberOfPages { under.append((e, n, blank)); usedDocs[e.name] = d.numberOfPages; continue }
            }
            under.append((nil, 0, blank))
        }
        let pdfURL = u.appendingPathComponent("source.pdf")
        // the common case, a whole document page for page: copy the file as it is
        if let first = under.first?.0, usedDocs.count == 1, under.count == usedDocs[first.name],
           under.enumerated().allSatisfy({ $0.element.0?.name == first.name && $0.element.1 == $0.offset + 1 }),
           let f = docs[first.name]??.0 {
            docs.removeAll()       // close it before moving the file
            try? FileManager.default.moveItem(at: f, to: pdfURL)
        }
        if !FileManager.default.fileExists(atPath: pdfURL.path) {
            var box = CGRect(x: 0, y: 0, width: 612, height: 792)
            if let ctx = CGContext(pdfURL as CFURL, mediaBox: &box, nil) {
                for (e, n, blank) in under {
                    autoreleasepool {
                        if let e, let d = doc(e), let pg = d.page(at: n) {
                            let r = pg.getBoxRect(.cropBox)
                            let turned = (pg.rotationAngle % 180 + 180) % 180 != 0
                            var mb = CGRect(origin: .zero, size: turned ? CGSize(width: r.height, height: r.width) : r.size)
                            ctx.beginPage(mediaBox: &mb)
                            ctx.concatenate(pg.getDrawingTransform(.cropBox, rect: mb, rotate: 0, preserveAspectRatio: true))
                            ctx.drawPDFPage(pg)
                            ctx.endPage()
                        } else {
                            var mb = CGRect(origin: .zero, size: blank)
                            ctx.beginPage(mediaBox: &mb); ctx.endPage()
                        }
                    }
                }
                ctx.closePDF()
            }
        }
        docs.removeAll()

        var nb = Notebook(); nb.pages = []; nb.paper = "blank"; nb.named = true
        for (i, p) in pages.enumerated() {
            autoreleasepool {
                let pa = p.paper.flatMap { papers[$0] }
                let W = pa?.w ?? 1122, H = pa?.h ?? 1452, s = Double(Ink.PW) / W
                var page = Page(); page.pdf = i; page.h = Double(Ink.PW) * H / W; page.paper = "blank"
                if let e = files["notes/" + notesID(p.id)], e.size > 0, let d = Zip.read(data, e) {
                    let (ss, objs) = elements(d, scale: s, pkg: u, zip: data, files: files, atts: atts)
                    page.strokes = ss; page.images = objs
                    st.strokes += ss.count; st.pictures += objs.filter { $0.kind == "image" }.count
                }
                nb.pages.append(page)
            }
        }
        // a document (homework, handout) rather than notebook paper: shown as a PDF in the library
        nb.isPDF = usedDocs.values.contains { $0 > 1 } || usedDocs.count > 1
        NotebookFile.save(nb, at: u)
        // the text of each page, for search; opened from the file so pages load one at a time
        if let pd = PDFDocument(url: pdfURL) {
            var texts: [String] = []; texts.reserveCapacity(pd.pageCount)
            for k in 0..<pd.pageCount { autoreleasepool { texts.append(pd.page(at: k)?.string ?? "") } }
            if let d = try? JSONEncoder.sn.encode(texts) { try? d.write(to: u.appendingPathComponent("text.json")) }
        }
        st.notebooks += 1; st.pages += nb.pages.count
    }

    // MARK: the event log: pages (order key, paper), papers (PDF + page + size), attachments (id → file)
    struct GPage { var key: String; var id: String; var paper: String? }
    struct GPaper { var att: String?; var page: Int; var w: Double; var h: Double }

    static func events(_ d: Data) -> ([GPage], [String: GPaper], [String: String]) {
        var pages: [String: GPage] = [:], papers: [String: GPaper] = [:], atts: [String: String] = [:]
        for r in PB.records(d) {
            guard let top = PB.parse(r).last, case .bytes(let body) = top.value else { continue }
            let f = PB.map(body)
            switch top.field {
            case 54:
                guard let id = f[2]?.string else { continue }
                let key = f[4].flatMap { PB.map($0.data)[1]?.string } ?? ""
                let paper = f[3].flatMap { PB.map($0.data)[1]?.string }
                pages[id] = GPage(key: key, id: id, paper: paper)
            case 2:
                guard let id = f[2]?.string else { continue }
                let sz = f[8].map { PB.floats($0.data) } ?? [:]
                papers[id] = GPaper(att: f[4]?.string, page: Int(f[5]?.int ?? 1), w: Double(sz[1] ?? 1122), h: Double(sz[2] ?? 1452))
            case 6:
                guard let id = f[1]?.string else { continue }
                atts[id] = f[2]?.string ?? id
            default: break
            }
        }
        return (pages.values.sorted { $0.key < $1.key }, papers, atts)
    }

    /// A page's ink file is named after the page's uuid plus one.
    static func notesID(_ pid: String) -> String {
        guard let u = UUID(uuidString: pid) else { return pid }
        var b = u.uuid
        withUnsafeMutableBytes(of: &b) { p in
            var i = 15
            while i >= 0 { p[i] = p[i] &+ 1; if p[i] != 0 { break }; i -= 1 }
        }
        return UUID(uuid: b).uuidString
    }

    // MARK: a page's elements
    static let MAIN = "vuA(v)A(S(uu))A(S(uuuu))vA(f)"
    static let NEW = "vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))A(S(uu))A(v)A(S(uu))A(S(uuuu))A(u)"

    static func elements(_ d: Data, scale s: Double, pkg: URL, zip: Data, files: [String: Zip.Entry], atts: [String: String]) -> ([Stroke], [PageObject]) {
        var deleted = Set<String>()
        var last: [String: (Int, [Int: PB.Field])] = [:], order: [String] = []
        for r in PB.records(d) {
            let fs = PB.parse(r)
            let keys = Set(fs.map(\.field))
            if keys.contains(2) && keys.contains(8) {                       // header: field 3 = deleted
                if keys.contains(3), let id = fs.first(where: { $0.field == 1 })?.string { deleted.insert(id) }
                continue
            }
            guard let top = fs.first, case .bytes(let body) = top.value else { continue }
            let f = PB.map(body)
            guard let id = f[1]?.string else { continue }
            if last[id] == nil { order.append(id) }
            last[id] = (top.field, f)                                       // later records replace earlier ones
        }
        var strokes: [Stroke] = [], objs: [PageObject] = []
        for id in order where !deleted.contains(id) {
            guard let el = last[id] else { continue }
            let (kind, f) = el
            switch kind {
            case 7:
                guard let blob = f[2]?.data, let raw = appleLZ4(blob), let t = TPL(raw) else { continue }
                let c = f[4].map { PB.floats($0.data) } ?? [:]
                let col = (Double(c[1] ?? 0), Double(c[2] ?? 0), Double(c[3] ?? 0), Double(c[4] ?? 1))
                if t.sig == MAIN || t.sig == NEW { if let st = stroke(t, col, s) { strokes.append(st) } }
                else if t.sig.hasPrefix("vuA(v)A(u)") { strokes += shapes(t, col, s) }
            case 1:                                                          // picture
                guard let aid = f[4]?.string, let fr = f[2], let e = files["attachments/" + (atts[aid] ?? aid)], let img = Zip.read(zip, e) else { continue }
                let fm = PB.map(fr.data)
                let o = fm[1].map { PB.floats($0.data) } ?? [:], z = fm[2].map { PB.floats($0.data) } ?? [:]
                let png = img.starts(with: [0x89, 0x50, 0x4E, 0x47]), jpg = img.starts(with: [0xFF, 0xD8])
                guard png || jpg else { continue }
                let dir = pkg.appendingPathComponent("images")
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let name = UID.make() + (png ? ".png" : ".jpg")
                guard (try? img.write(to: dir.appendingPathComponent(name))) != nil else { continue }
                var ob = PageObject(); ob.kind = "image"; ob.blob = name
                ob.x = Double(o[1] ?? 0) * s; ob.y = Double(o[2] ?? 0) * s
                ob.w = Double(z[1] ?? 100) * s; ob.h = Double(z[2] ?? 100) * s
                objs.append(ob)
            case 21:                                                         // typed text box
                let o = f[20].flatMap { PB.map($0.data)[1] }.map { PB.floats($0.data) } ?? [:]
                guard let box = f[32].map({ PB.map($0.data) }), let tb = box[1].flatMap({ PB.map($0.data)[2] }) else { continue }
                let txt = longestText(appleLZ4(tb.data) ?? tb.data)
                guard !txt.isEmpty else { continue }
                let z = box[2].map { PB.floats($0.data) } ?? [:]
                var ob = PageObject(); ob.kind = "text"; ob.text = txt; ob.size = 24 * s
                ob.x = Double(o[1] ?? 0) * s; ob.y = Double(o[2] ?? 0) * s
                ob.w = Double(z[1] ?? 300) * s; ob.h = Double(z[2] ?? 40) * s
                objs.append(ob)
            default: break
            }
        }
        return (strokes, objs)
    }

    static func hex(_ r: Double, _ g: Double, _ b: Double) -> String {
        let c = { (x: Double) in max(0, min(255, Int((x * 255).rounded()))) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }

    static func stroke(_ t: TPL, _ col: (Double, Double, Double, Double), _ s: Double) -> Stroke? {
        var pts: [(Double, Double)] = [], widths: [Double]? = nil
        let w0 = t.num(1)
        if t.sig == MAIN {
            guard let st = t.arr(3).first?.nums, st.count >= 2 else { return nil }
            pts.append((st[0], st[1]))
            for seg in t.arr(4) { let v = seg.nums; if v.count >= 4 { pts += [(v[0], v[1]), (v[2], v[3])] } }
        } else {
            if let st = t.arr(3).first?.nums, st.count >= 3 {
                pts.append((st[0], st[1])); var ws = [st[2]]
                for seg in t.arr(4) { let v = seg.nums; if v.count >= 9 { pts += [(v[1], v[2]), (v[6], v[7])]; ws += [v[3], v[8]] } }
                widths = ws
            } else if let st = t.arr(5).first?.nums, st.count >= 2 {
                pts.append((st[0], st[1]))
                for seg in t.arr(6) { let v = seg.nums; if v.count >= 4 { pts += [(v[0], v[1]), (v[2], v[3])] } }
            } else { return nil }
        }
        let keep = pts.indices.filter { !pts[$0].0.isNaN && !pts[$0].1.isNaN }
        guard !keep.isEmpty else { return nil }
        let hl = col.3 < 0.99 && w0 >= 8
        var st = Stroke()
        st.tool = hl ? "hl" : "pen"
        st.color = hex(col.0, col.1, col.2)
        var w = w0
        var flat: [Double] = []
        if let ws = widths, ws.count == pts.count, let mx = ws.max(), mx > 0 {
            let mean = keep.map { ws[$0] }.reduce(0, +) / Double(keep.count)
            w = mean
            // Superior Notes draws width × (0.35 + 0.9 p): solve for p so each point keeps its width
            for i in keep { flat += [pts[i].0 * s, pts[i].1 * s, max(0, min(1, (ws[i] / mean - 0.35) / 0.9))] }
        } else {
            for i in keep { flat += [pts[i].0 * s, pts[i].1 * s, 0.722] }       // 0.722 → exactly the stroke width
        }
        if flat.count == 3 { flat += [flat[0] + 0.01, flat[1] + 0.01, flat[2]] }  // a dot
        st.pts = flat
        st.w = max(0.3, w * s)
        if hl { st.cap = "round" } else if col.3 < 0.99 { st.op = col.3 }
        return st
    }

    /// Lines GoodNotes snapped into shapes: xy pairs, broken at (0, 0) or big jumps.
    static func shapes(_ t: TPL, _ col: (Double, Double, Double, Double), _ s: Double) -> [Stroke] {
        let a = t.arr(4).flatMap(\.nums)
        var lines: [[(Double, Double)]] = [], cur: [(Double, Double)] = []
        var i = 0
        while i + 1 < a.count {
            let x = a[i], y = a[i + 1]; i += 2
            if (abs(x) < 1e-3 && abs(y) < 1e-3) || x.isNaN || y.isNaN { if cur.count > 1 { lines.append(cur) }; cur = []; continue }
            if let p = cur.last, abs(x - p.0) + abs(y - p.1) > 400 { if cur.count > 1 { lines.append(cur) }; cur = [] }
            cur.append((x, y))
        }
        if cur.count > 1 { lines.append(cur) }
        return lines.map { l in
            var st = Stroke(); st.tool = "pen"; st.color = hex(col.0, col.1, col.2); st.w = max(0.3, (t.num(1) > 0 ? t.num(1) : 2) * s)
            st.pts = l.flatMap { [$0.0 * s, $0.1 * s, 0.722] }
            return st
        }
    }

    static func longestText(_ d: Data) -> String {
        var best = ""
        func walk(_ b: Data, _ depth: Int) {
            for f in PB.parse(b) {
                guard case .bytes(let v) = f.value else { continue }
                if let t = String(data: v, encoding: .utf8), t.count > best.count,
                   t.unicodeScalars.filter({ $0.properties.isWhitespace || !CharacterSet.controlCharacters.contains($0) }).count >= t.unicodeScalars.count * 95 / 100 { best = t }
                if depth < 6 { walk(v, depth + 1) }
            }
        }
        walk(d, 0)
        return best.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Apple's LZ4 stream: "bv41" (raw size, compressed size, LZ4 block) and "bv4-" (stored) blocks, ending
    /// "bv4$". Decoded here block by block (the same decoder the converter was tested with on a real backup).
    static func appleLZ4(_ d: Data) -> Data? {
        let b = [UInt8](d)
        var out: [UInt8] = []; var i = 0
        while i + 4 <= b.count {
            guard b[i] == 0x62, b[i + 1] == 0x76, b[i + 2] == 0x34 else { return nil }     // "bv4"
            switch b[i + 3] {
            case 0x31:                                                                     // "1": LZ4 block
                guard i + 12 <= b.count else { return nil }
                let raw = Int(le32(b, i + 4)), n = Int(le32(b, i + 8))
                guard i + 12 + n <= b.count, let blk = lz4Block(b, i + 12, n, raw) else { return nil }
                out += blk; i += 12 + n
            case 0x2D:                                                                     // "-": stored
                guard i + 8 <= b.count else { return nil }
                let n = Int(le32(b, i + 4))
                guard i + 8 + n <= b.count else { return nil }
                out += b[(i + 8)..<(i + 8 + n)]; i += 8 + n
            case 0x24: i = b.count                                                         // "$": end
            default: return nil
            }
        }
        return Data(out)
    }

    /// One raw LZ4 block.
    static func lz4Block(_ s: [UInt8], _ start: Int, _ len: Int, _ rawSize: Int) -> [UInt8]? {
        var dst = [UInt8](); dst.reserveCapacity(rawSize)
        var i = start; let end = start + len
        while i < end {
            let tok = Int(s[i]); i += 1
            var lit = tok >> 4
            if lit == 15 { while i < end { let x = Int(s[i]); i += 1; lit += x; if x != 255 { break } } }
            guard i + lit <= end else { return nil }
            dst += s[i..<(i + lit)]; i += lit
            if i >= end { break }
            guard i + 2 <= end else { return nil }
            let off = Int(s[i]) | Int(s[i + 1]) << 8; i += 2
            var ml = tok & 15
            if ml == 15 { while i < end { let x = Int(s[i]); i += 1; ml += x; if x != 255 { break } } }
            ml += 4
            let from = dst.count - off
            guard off > 0, from >= 0 else { return nil }
            for k in 0..<ml { dst.append(dst[from + k]) }
        }
        return dst
    }
    static func le32(_ b: [UInt8], _ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
}

// MARK: - protobuf, read-only and schema-less
enum PB {
    enum Value { case int(UInt64), bytes(Data), f32(Float), f64(Double) }
    struct Field {
        let field: Int; let value: Value
        var data: Data { if case .bytes(let d) = value { return d }; return Data() }
        var string: String? { if case .bytes(let d) = value { return String(data: d, encoding: .utf8) }; return nil }
        var int: UInt64? { if case .int(let v) = value { return v }; return nil }
    }
    static func varint(_ b: [UInt8], _ i: inout Int) -> UInt64? {
        var r: UInt64 = 0, s: UInt64 = 0
        while i < b.count {
            let c = b[i]; i += 1
            if s < 64 { r |= UInt64(c & 0x7f) << s }
            s += 7
            if c < 0x80 { return r }
        }
        return nil
    }
    static func parse(_ d: Data) -> [Field] {
        let b = [UInt8](d); var i = 0; var out: [Field] = []
        while i < b.count {
            guard let k = varint(b, &i) else { return out }
            let f = Int(k >> 3), w = Int(k & 7)
            guard f > 0 else { return out }
            switch w {
            case 0: guard let v = varint(b, &i) else { return out }; out.append(Field(field: f, value: .int(v)))
            case 1: guard i + 8 <= b.count else { return out }
                var v: UInt64 = 0; for j in 0..<8 { v |= UInt64(b[i + j]) << (8 * UInt64(j)) }
                out.append(Field(field: f, value: .f64(Double(bitPattern: v)))); i += 8
            case 2: guard let n = varint(b, &i), i + Int(n) <= b.count else { return out }
                out.append(Field(field: f, value: .bytes(Data(b[i..<i + Int(n)])))); i += Int(n)
            case 5: guard i + 4 <= b.count else { return out }
                out.append(Field(field: f, value: .f32(Float(bitPattern: GoodNotesImport.le32(b, i))))); i += 4
            default: return out
            }
        }
        return out
    }
    /// First value of each field.
    static func map(_ d: Data) -> [Int: Field] {
        var m: [Int: Field] = [:]
        for f in parse(d) where m[f.field] == nil { m[f.field] = f }
        return m
    }
    static func floats(_ d: Data) -> [Int: Float] {
        var m: [Int: Float] = [:]
        for f in parse(d) { if case .f32(let v) = f.value { m[f.field] = v } }
        return m
    }
    /// Length-prefixed records.
    static func records(_ d: Data) -> [Data] {
        let b = [UInt8](d); var i = 0; var out: [Data] = []
        while i < b.count {
            guard let n = varint(b, &i), i + Int(n) <= b.count else { break }
            out.append(Data(b[i..<i + Int(n)])); i += Int(n)
        }
        return out
    }
}

// MARK: - GoodNotes' typed tuple ("tpl"): signature letters v = u16, u/f = float32, A(x) = u32 count + items, S(...) = struct
struct TPL {
    indirect enum V { case n(Double), list([V]), tup([V])
        var nums: [Double] {
            switch self { case .n(let x): return [x]; case .list(let a), .tup(let a): return a.flatMap(\.nums) }
        }
    }
    let sig: String
    let vals: [V]
    func num(_ i: Int) -> Double { if i < vals.count, case .n(let x) = vals[i] { return x }; return 0 }
    func arr(_ i: Int) -> [V] { if i < vals.count, case .list(let a) = vals[i] { return a }; return [] }

    init?(_ d: Data) {
        let b = [UInt8](d)
        guard b.count > 9, b[0] == 0x74, b[1] == 0x70, b[2] == 0x6c, b[3] == 0,
              let end = b[8...].firstIndex(of: 0), let s = String(bytes: b[8..<end], encoding: .ascii) else { return nil }
        sig = s
        var i = end + 1
        func items(_ s: Substring) -> [(Character, Substring)] {
            var out: [(Character, Substring)] = []; var k = s.startIndex
            while k < s.endIndex {
                let c = s[k]
                if c == "A" || c == "S" {
                    var depth = 0, m = s.index(after: k)
                    while m < s.endIndex {
                        if s[m] == "(" { depth += 1 } else if s[m] == ")" { depth -= 1; if depth == 0 { break } }
                        m = s.index(after: m)
                    }
                    guard m < s.endIndex else { return out }
                    out.append((c, s[s.index(k, offsetBy: 2)..<m])); k = s.index(after: m)
                } else { out.append((c, "")); k = s.index(after: k) }
            }
            return out
        }
        func read(_ t: Character, _ sub: Substring) -> V? {
            switch t {
            case "v": guard i + 2 <= b.count else { return nil }; let v = Int(b[i]) | Int(b[i + 1]) << 8; i += 2; return .n(Double(v))
            case "u", "f": guard i + 4 <= b.count else { return nil }; let v = Float(bitPattern: GoodNotesImport.le32(b, i)); i += 4; return .n(Double(v))
            case "S": var a: [V] = []; for (c, s2) in items(sub) { guard let v = read(c, s2) else { return nil }; a.append(v) }; return .tup(a)
            case "A":
                guard i + 4 <= b.count else { return nil }
                let n = Int(GoodNotesImport.le32(b, i)); i += 4
                guard n < 10_000_000 else { return nil }
                let ts = items(sub); var a: [V] = []; a.reserveCapacity(n)
                for _ in 0..<n {
                    if ts.count == 1 { guard let v = read(ts[0].0, ts[0].1) else { return nil }; a.append(v) }
                    else { var t2: [V] = []; for (c, s2) in ts { guard let v = read(c, s2) else { return nil }; t2.append(v) }; a.append(.tup(t2)) }
                }
                return .list(a)
            default: return nil
            }
        }
        var v: [V] = []
        for (c, s2) in items(Substring(s)) { guard let x = read(c, s2) else { return nil }; v.append(x) }
        vals = v
    }
}

// MARK: - a small zip reader (stored and deflate, with zip64 sizes)
enum Zip {
    struct Entry { let name: String; let method: Int; let csize: Int; let size: Int; let offset: Int }
    private static let dos = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosLatin1.rawValue)))
    static func u16(_ d: Data, _ i: Int) -> Int { Int(d[d.startIndex + i]) | Int(d[d.startIndex + i + 1]) << 8 }
    static func u32(_ d: Data, _ i: Int) -> Int { u16(d, i) | u16(d, i + 2) << 16 }
    static func u64(_ d: Data, _ i: Int) -> Int { u32(d, i) | u32(d, i + 4) << 32 }

    static func entries(_ d: Data) -> [Entry]? {
        let n = d.count
        guard n >= 22 else { return nil }
        var e = -1
        var i = n - 22
        while i >= max(0, n - 65_557) { if u32(d, i) == 0x06054b50 { e = i; break }; i -= 1 }
        guard e >= 0 else { return nil }
        var count = u16(d, e + 10), cdOff = u32(d, e + 16)
        if (count == 0xFFFF || cdOff == 0xFFFFFFFF), e >= 20, u32(d, e - 20) == 0x07064b50 {
            let z = u64(d, e - 12)
            if z + 56 <= n, u32(d, z) == 0x06064b50 { count = u64(d, z + 32); cdOff = u64(d, z + 48) }
        }
        var out: [Entry] = []; var p = cdOff
        for _ in 0..<count {
            guard p + 46 <= n, u32(d, p) == 0x02014b50 else { break }
            let method = u16(d, p + 10)
            var cs = u32(d, p + 20), us = u32(d, p + 24)
            let nl = u16(d, p + 28), xl = u16(d, p + 30), cl = u16(d, p + 32)
            var off = u32(d, p + 42)
            guard p + 46 + nl + xl <= n else { break }
            // (names with accents from an older Windows zip aren't UTF-8: read as the old DOS letters, or those files were skipped)
            let raw = d.subdata(in: d.startIndex + p + 46 ..< d.startIndex + p + 46 + nl)
            let name = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: dos) ?? ""
            // zip64 extra field holds the real sizes and offset when the 32-bit ones are 0xFFFFFFFF
            var x = p + 46 + nl
            while x + 4 <= p + 46 + nl + xl {
                let id = u16(d, x), len = u16(d, x + 2)
                if id == 0x0001 {
                    var q = x + 4
                    if us == 0xFFFFFFFF { us = u64(d, q); q += 8 }
                    if cs == 0xFFFFFFFF { cs = u64(d, q); q += 8 }
                    if off == 0xFFFFFFFF { off = u64(d, q) }
                }
                x += 4 + len
            }
            out.append(Entry(name: name, method: method, csize: cs, size: us, offset: off))
            p += 46 + nl + xl + cl
        }
        return out
    }

    /// Where an entry's compressed bytes start, or nil if the header is broken.
    static func start(_ d: Data, _ e: Entry) -> Int? {
        guard e.offset + 30 <= d.count, u32(d, e.offset) == 0x04034b50 else { return nil }
        let st = e.offset + 30 + u16(d, e.offset + 26) + u16(d, e.offset + 28)
        guard st + e.csize <= d.count, e.method == 0 || e.method == 8 else { return nil }
        return st
    }

    /// A small entry in memory (page ink, the event log, a picture).
    static func read(_ d: Data, _ e: Entry) -> Data? {
        guard let st = start(d, e) else { return nil }
        if e.method == 0 { return d.subdata(in: d.startIndex + st ..< d.startIndex + st + e.csize) }
        if e.size == 0 { return Data() }
        var out = Data(count: e.size)
        let got = out.withUnsafeMutableBytes { dst in
            d.withUnsafeBytes { s in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size, s.bindMemory(to: UInt8.self).baseAddress! + st, e.csize, nil, COMPRESSION_ZLIB)
            }
        }
        return got == e.size ? out : nil
    }

    /// A big entry (a notebook, a PDF) unpacked straight to a file, 1 MB at a time.
    static func extract(_ d: Data, _ e: Entry, to url: URL) -> Bool {
        guard let st = start(d, e) else { return false }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let fh = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? fh.close() }
        let chunk = 1 << 20
        return d.withUnsafeBytes { raw -> Bool in
            let base = raw.bindMemory(to: UInt8.self).baseAddress! + st
            if e.method == 0 {
                var off = 0
                while off < e.csize {
                    let n = min(chunk, e.csize - off)
                    // (a full disk makes `write` fail; the older call crashed the app)
                    guard autoreleasepool(invoking: { (try? fh.write(contentsOf: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + off), count: n, deallocator: .none))) != nil }) else { return false }
                    off += n
                }
                return true
            }
            let sp = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
            defer { sp.deallocate() }
            guard compression_stream_init(sp, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return false }
            defer { compression_stream_destroy(sp) }
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
            defer { buf.deallocate() }
            sp.pointee.src_ptr = UnsafePointer(base); sp.pointee.src_size = e.csize
            var total = 0
            while true {
                sp.pointee.dst_ptr = buf; sp.pointee.dst_size = chunk
                let status = compression_stream_process(sp, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let n = chunk - sp.pointee.dst_size
                if n > 0 { guard autoreleasepool(invoking: { (try? fh.write(contentsOf: Data(bytes: buf, count: n))) != nil }) else { return false }; total += n }
                if status == COMPRESSION_STATUS_END { return e.size == 0 || total == e.size }
                if status != COMPRESSION_STATUS_OK { return false }
                if n == 0 && sp.pointee.src_size == 0 { return false }
            }
        }
    }
}
