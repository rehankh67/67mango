import SwiftUI
import PDFKit

/// Notability notes (.note: a zip with Session.plist, an NSKeyedArchiver plist holding every stroke as packed
/// arrays: points, points per stroke, width and colour per stroke), plus the PDFs and pictures inside the note.
/// Worked out from people who took the format apart; Notability doesn't document it.
enum NotabilityImport {
    struct NInk { var strokes: [(pts: [(Float, Float)], w: Float, rgba: (UInt8, UInt8, UInt8, UInt8))] = []; var maxX: Float = 0; var maxY: Float = 0 }

    /// A note's strokes from its Session.plist.
    static func ink(_ plist: Data) -> NInk? {
        guard let root = try? PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any],
              let objs = root["$objects"] as? [Any] else { return nil }
        func resolve(_ v: Any?) -> Any? {
            guard let v else { return nil }
            if v is Data || v is String || v is NSNumber || v is [Any] || v is [String: Any] { return v }
            // an archiver reference ("<CFKeyedArchiverUID …>{value = 12}")
            let d = String(describing: v)
            if let r = d.range(of: "value = "), let n = Int(d[r.upperBound...].prefix { $0.isNumber }), n < objs.count { return objs[n] }
            return nil
        }
        // the object holding the curves (there may be several in older notes: merge them)
        var ink = NInk()
        for o in objs {
            guard let d = o as? [String: Any], d["curvespoints"] != nil else { continue }
            guard let pts = resolve(d["curvespoints"]) as? Data, let num = resolve(d["curvesnumpoints"]) as? Data else { continue }
            let widths = resolve(d["curveswidth"]) as? Data
            let colors = resolve(d["curvescolors"]) as? Data
            let P: [Float] = floats(pts), N: [Int32] = ints(num), W: [Float] = widths.map(floats) ?? []
            let C: [UInt8] = colors.map { [UInt8]($0) } ?? []
            var at = 0
            for (k, n) in N.enumerated() {
                let n = Int(n)
                guard n > 0, (at + n) * 2 <= P.count else { break }
                var s: [(Float, Float)] = []
                s.reserveCapacity(n)
                for j in at..<(at + n) {
                    let x = P[j * 2], y = P[j * 2 + 1]
                    s.append((x, y)); ink.maxX = max(ink.maxX, x); ink.maxY = max(ink.maxY, y)
                }
                at += n
                let w = k < W.count ? W[k] : 2
                let c = k * 4 + 3 < C.count ? (C[k * 4], C[k * 4 + 1], C[k * 4 + 2], C[k * 4 + 3]) : (0, 0, 0, 255)
                ink.strokes.append((s, w, c))
            }
        }
        return ink.strokes.isEmpty ? (objs.isEmpty ? nil : ink) : ink
    }
    static func floats(_ d: Data) -> [Float] {
        var out = [Float](repeating: 0, count: d.count / 4)
        _ = out.withUnsafeMutableBytes { d.copyBytes(to: $0, count: out.count * 4) }
        return out.map { Float(bitPattern: $0.bitPattern.littleEndian) }
    }
    static func ints(_ d: Data) -> [Int32] {
        var out = [Int32](repeating: 0, count: d.count / 4)
        _ = out.withUnsafeMutableBytes { d.copyBytes(to: $0, count: out.count * 4) }
        return out.map { Int32(littleEndian: $0) }
    }

    /// Makes a notebook from one .note in `dir`. Returns the package, or nil if the note couldn't be read.
    static func one(_ data: Data, name: String, in dir: URL) -> URL? {
        guard let z = ZipFile(data) else { return nil }
        guard let sessName = z.names.first(where: { $0.hasSuffix("Session.plist") }), let sess = z.read(sessName), let ink = ink(sess) else { return nil }
        let base = (sessName as NSString).deletingLastPathComponent
        let pre = base.isEmpty ? "" : base + "/"
        let fm = FileManager.default
        var u = dir.appendingPathComponent(name).appendingPathExtension("snote"), n = 2
        while fm.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(name) \(n)").appendingPathExtension("snote"); n += 1 }

        // the canvas width: Notability's page widths, or as wide as the writing goes
        let mx = ink.maxX
        let W: Double = mx <= 576 ? 576 : mx <= 612 ? 612 : mx <= 768 ? 768 : Double(mx) * 1.04
        let s = Double(Ink.PW) / W

        // a PDF under the note (an annotated PDF): its pages, laid one after another
        let pdfs = z.names.filter { $0.hasPrefix(pre + "PDFs/") && $0.lowercased().hasSuffix(".pdf") }.sorted()
        var nb = Notebook()
        nb.named = true
        var tops: [Double] = []           // each page's top, in note units (y grows down the whole note)
        if pdfs.count == 1, let pd = z.read(pdfs[0]) {
            let tmp = fm.temporaryDirectory.appendingPathComponent("nb-\(UUID().uuidString).pdf")
            defer { try? fm.removeItem(at: tmp) }
            guard (try? pd.write(to: tmp)) != nil, (try? NotebookFile.createPDF(at: u, from: tmp, paper: "blank")) != nil else { return nil }
            nb = NotebookFile.load(u)
            var y = 0.0
            for p in nb.pages { tops.append(y); y += p.height / s }
        } else {
            let ph = W * 11 / 8.5
            let count = max(1, Int(ceil(Double(ink.maxY + 1) / ph)))
            nb.paper = "blank"
            nb.pages = (0..<count).map { _ in Page() }
            for k in 0..<count { tops.append(Double(k) * ph) }
            for k in nb.pages.indices { nb.pages[k].h = ph * s }
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        }
        // strokes onto the page their first point is on
        for st in ink.strokes where st.pts.count >= 1 {
            let y0 = Double(st.pts[0].1)
            let i = max(0, (tops.lastIndex { $0 <= y0 } ?? 0))
            guard i < nb.pages.count else { continue }
            var x = Stroke()
            let (r, g, b, a) = st.rgba
            x.color = String(format: "#%02x%02x%02x", r, g, b)
            if a < 200 { x.tool = "hl"; x.cap = "flat"; x.w = max(4, Double(st.w) * s) } else { x.tool = "pen"; x.w = max(0.6, Double(st.w) * s) }
            x.pts = st.pts.flatMap { [Double($0.0) * s, (Double($0.1) - tops[i]) * s, 0.5] }
            if x.pts.count == 3 { x.pts += [x.pts[0] + 0.5, x.pts[1], 0.5] }    // a dot
            nb.pages[i].strokes.append(x)
        }
        // pictures: where Notability put them isn't known, so they go on pages of their own at the end
        let pics = z.names.filter { $0.hasPrefix(pre + "Images/") && !$0.hasSuffix("/") }.sorted()
        if !pics.isEmpty { try? fm.createDirectory(at: u.appendingPathComponent("images"), withIntermediateDirectories: true) }
        for pth in pics.prefix(60) {
            guard let d = z.read(pth), let img = UIImage(data: d), img.size.width > 0 else { continue }
            let nm = UID.make() + ".jpg"
            guard let jpg = (UIImage.downsampled(d) ?? img).jpegData(compressionQuality: 0.85), (try? jpg.write(to: u.appendingPathComponent("images").appendingPathComponent(nm))) != nil else { continue }
            var p = Page(); p.paper = "blank"
            let ar = Double(img.size.height / img.size.width)
            var w = Double(Ink.PW) - 80, h = w * ar
            if h > Double(Ink.PH) - 80 { h = Double(Ink.PH) - 80; w = h / ar }
            p.images = [PageObject(kind: "image", x: 40, y: 40, w: w, h: h, blob: nm)]
            nb.pages.append(p)
        }
        _ = NotebookFile.save(nb, at: u)
        return u
    }

    /// Imports .note files (or zips of them, e.g. a whole exported folder) into a "Notability" folder.
    @MainActor static func run(_ urls: [URL], into pid: String?) {
        let lib = Library.shared
        let dest = lib.unique("Notability", ext: nil, in: lib.dir(for: pid))
        let prog = ImportProgress.shared
        guard !prog.active else { UIState.shared.say("An import is already running"); return }
        withAnimation(Motion.panel) { prog.active = true }
        prog.done = 0; prog.total = urls.count; prog.current = ""
        Task.detached(priority: .userInitiated) {
            var ok = 0, bad: [String] = []
            try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            // a folder picked: every .note in it (and its subfolders)
            var files: [(URL, URL)] = []           // (file, what to hold access on)
            for u in urls {
                var isDir: ObjCBool = false
                let a = u.startAccessingSecurityScopedResource()
                if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
                    let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil)
                    while let f = e?.nextObject() as? URL { if ["note", "zip"].contains(f.pathExtension.lowercased()) { files.append((f, u)) } }
                } else { files.append((u, u)) }
                if a { u.stopAccessingSecurityScopedResource() }
            }
            let all = files.count
            await MainActor.run { prog.total = all }
            for (u, scope) in files {
                let a = scope.startAccessingSecurityScopedResource(); defer { if a { scope.stopAccessingSecurityScopedResource() } }
                let name = u.deletingPathExtension().lastPathComponent
                guard let d = try? Data(contentsOf: u, options: .alwaysMapped) else { bad.append(name); continue }
                if u.pathExtension.lowercased() == "zip", let z = ZipFile(d) {
                    // a zip of notes: each one
                    for e in z.names where e.lowercased().hasSuffix(".note") {
                        if let nd = z.read(e), autoreleasepool(invoking: { one(nd, name: ((e as NSString).lastPathComponent as NSString).deletingPathExtension, in: dest) }) != nil { ok += 1 }
                        else { bad.append(e) }
                    }
                } else if autoreleasepool(invoking: { one(d, name: name, in: dest) }) != nil { ok += 1 } else { bad.append(name) }
                await MainActor.run { prog.done += 1; prog.current = name }
            }
            let (o, b) = (ok, bad)
            await MainActor.run {
                withAnimation(Motion.panel) { prog.active = false }
                if o == 0 { try? FileManager.default.removeItem(at: dest) }
                lib.scan()
                UIState.shared.say(o == 0 ? "Those notes couldn't be read" : "Imported \(o) Notability note\(o == 1 ? "" : "s")" + (b.isEmpty ? "" : " (\(b.count) couldn't be read)"))
            }
        }
    }
}
