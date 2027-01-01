import SwiftUI
import PDFKit
import UniformTypeIdentifiers

/// Files on a page: a page of any document as a picture (optionally kept up to date with the file), or a
/// spreadsheet as a live table you can tap, edit and write over.
extension EditorController {
    /// A bookmark to the file, so a live picture or table can find it again (Files, iCloud Drive…).
    nonisolated static func bookmark(_ u: URL) -> String? {
        let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
        return (try? u.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))?.base64EncodedString()
    }
    nonisolated static func modified(_ u: URL) -> Double? {
        (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970
    }
    /// The file a bookmark points to (and whether it moved).
    nonisolated static func resolve(_ b: String) -> URL? {
        guard let d = Data(base64Encoded: b) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: d, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    /// A PDF page as a picture, white margins trimmed so a slide or table sits snugly.
    nonisolated static func picture(_ pg: PDFPage, width px: CGFloat = 1800, trim: Bool = true) -> UIImage {
        let box = pg.bounds(for: .cropBox)
        let k = px / max(box.width, 1)
        let full = pg.thumbnail(of: CGSize(width: box.width * k, height: box.height * k), for: .cropBox)
        guard trim, let cg = full.cgImage else { return full }
        // the ink's box, from a small copy
        let n = 200, m = max(1, Int(CGFloat(n) * full.size.height / max(full.size.width, 1)))
        var px8 = [UInt8](repeating: 255, count: n * m)
        let ok: Bool = px8.withUnsafeMutableBytes { p in
            guard let c = CGContext(data: p.baseAddress, width: n, height: m, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: n, height: m))
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: m)); return true
        }
        guard ok else { return full }
        var x0 = n, x1 = -1, y0 = m, y1 = -1
        for y in 0..<m { for x in 0..<n where px8[y * n + x] < 245 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        guard x1 >= x0, y1 >= y0 else { return full }
        let sx = CGFloat(cg.width) / CGFloat(n), sy = CGFloat(cg.height) / CGFloat(m), pad: CGFloat = 4
        // the context's rows run bottom-up
        let r = CGRect(x: max(0, (CGFloat(x0) - pad) * sx), y: max(0, (CGFloat(m - 1 - y1) - pad) * sy),
                       width: min(CGFloat(cg.width), (CGFloat(x1 - x0 + 1) + 2 * pad) * sx), height: min(CGFloat(cg.height), (CGFloat(y1 - y0 + 1) + 2 * pad) * sy))
        guard r.width > 20, r.height > 20, let cut = cg.cropping(to: r.integral) else { return full }
        return UIImage(cgImage: cut)
    }

    /// Pictures of pages `ks` of `pdf`, stacked down the page you're on (more pages are added if they don't fit).
    /// `source`: the original file, for live pictures.
    func addPictures(pdf: URL, pages ks: [Int], source: URL?, live: Bool) {
        guard let doc = PDFDocument(url: pdf), !ks.isEmpty else { return }
        canvas?.endTextEditing()
        var i = min(cp, nb.pages.count - 1)
        var u = unit(i), at = span(i)
        let bm = live ? source.flatMap(Self.bookmark) : nil
        let mod = live ? source.flatMap(Self.modified) : nil
        let before = nb.pages
        var y = Double(canvas?.visibleCenter(page: i).y ?? 60) - 120 / u
        var ids: Set<String> = [], firstPage = i
        for k in ks {
            guard let pg = doc.page(at: k) else { continue }
            let img = Self.picture(pg)
            guard let name = NotebookFile.storeImage(pkg, img) else { continue }
            var w = min(at.w - 80 / u, at.w * 0.8), h = w * Double(img.size.height / max(img.size.width, 1))
            if y + h > nb.pages[i].height - 20 / u, !nb.isBoard, !ids.isEmpty {
                if nb.pages[i].booklet, at.x < Page.fold { at.x = Page.fold }       // the booklet's other page
                else {
                    // a new page if there isn't room
                    let p = nb.newPage(at: i + 1, like: i)
                    nb.pages.insert(p, at: i + 1); i += 1
                    u = unit(i); at = span(i, x: 0)
                    w = min(at.w - 80 / u, at.w * 0.8); h = w * Double(img.size.height / max(img.size.width, 1))
                }
                y = 40 / u
            }
            if ids.isEmpty, !nb.isBoard { y = min(y, nb.pages[i].height - 20 / u - h) }      // (the first one: its bottom was cut off by the page's edge)
            y = max(10 / u, y)
            var o = PageObject(kind: "image", x: at.x + (at.w - w) / 2, y: y, w: w, h: h, blob: name)
            if let bm { o.src = bm; o.srcPage = k; o.srcAt = mod; o.srcName = source?.lastPathComponent }
            nb.pages[i].images.append(o)
            if i == firstPage { ids.insert(o.id) }
            y += h + 14 / u
        }
        pushStructural(before, live ? "Added live picture" : "Added picture")
        if nb.pages.count != before.count { canvas?.rebuild() }      // pages were added: until they're on screen, writing went onto the wrong one
        firstPage = min(firstPage, nb.pages.count - 1)
        tempLasso(); select(firstPage, [], ids)
    }

    /// Where across page `i` something new goes: the whole page, the page of a booklet you're looking at (or the one at `x`;
    /// it used to land across the fold), or what's on screen of a whiteboard.
    func span(_ i: Int, x: Double? = nil) -> (x: Double, w: Double) {
        let W = Double(Ink.PW), u = unit(i)
        guard u > 1 else { return (0, W) }
        let mid = x ?? canvas?.visibleCenter(page: i).x ?? (nb.pages[i].booklet ? 0 : W / 2)
        if nb.pages[i].booklet { return (mid < Page.fold ? 0 : Page.fold, Page.fold) }
        return (Geo.clamp(mid - W / u / 2, 0, W - W / u), W / u)
    }
    /// A new picture on a booklet, kept to one of its two pages (`x`: where it was asked for, or nil for the one you're looking at).
    func onHalf(_ o: PageObject, page i: Int, at x: Double?) -> PageObject {
        guard nb.pages[i].booklet, o.w > 0 else { return o }
        let s = span(i, x: x), k = min(1, (s.w - 10) / o.w)
        var n = o
        n.w = o.w * k; n.h = o.h * k
        n.x = Geo.clamp((x ?? s.x + s.w / 2) - n.w / 2, s.x + 5, s.x + s.w - n.w - 5); n.y = o.y + (o.h - n.h) / 2
        return n
    }
    /// A spreadsheet as a live table on the page.
    func addSheet(_ s: SheetData, source: URL?) {
        let i = min(cp, nb.pages.count - 1), u = unit(i), W = Double(Ink.PW), H = nb.pages[i].height
        guard s.width > 0, s.height > 0 else { return }
        let w = min(W - 60, max(200, s.width)) / u, h = w * s.height / s.width, at = span(i)
        let cy = Double(canvas?.visibleCenter(page: i).y ?? H / 2)
        var o = PageObject(kind: "sheet", x: at.x + (at.w - w) / 2, y: Geo.clamp(cy - h / 2, 10 / u, max(10 / u, H - h - 10 / u)), w: w, h: h)
        o.sheet = s
        if let source { o.src = Self.bookmark(source); o.srcAt = Self.modified(source); o.srcName = source.lastPathComponent }
        let before = snap(i)
        nb.pages[i].images.append(o)
        push(i, before, "Added table")
        tempLasso(); select(i, [], [o.id])
    }

    // MARK: tables
    func sheetAt(_ i: Int, _ x: Double, _ y: Double) -> PageObject? {
        guard i < nb.pages.count else { return nil }
        return nb.pages[i].images.last { $0.kind == "sheet" && x >= $0.x && x <= $0.x + $0.w && y >= $0.y && y <= $0.y + $0.h }
    }
    func linkAt(_ i: Int, _ x: Double, _ y: Double) -> PageObject? {
        guard i < nb.pages.count else { return nil }
        return nb.pages[i].images.last { $0.kind == "link" && $0.link != nil && x >= $0.x - 2 && x <= $0.x + $0.w + 2 && y >= $0.y - 2 && y <= $0.y + $0.h + 2 }
    }
    /// A tap on a table: that cell opens for editing.
    func tapSheet(_ i: Int, _ o: PageObject, _ x: Double, _ y: Double) {
        guard let s = o.sheet, let c = s.hit(x, y, box: CGRect(x: o.x, y: o.y, width: o.w, height: o.h)) else { return }
        cellEdit = CellEdit(page: i, obj: o.id, r: c.r, c: c.c)
    }
    /// What the cell editor shows: the formula (with "=") or the value.
    func cellText(_ e: CellEdit) -> String {
        guard let o = nb.pages[safe: e.page]?.images.first(where: { $0.id == e.obj }), let cl = o.sheet?.cell(e.r, e.c) else { return "" }
        return cl.f.map { "=" + $0 } ?? cl.v
    }
    func setCell(_ e: CellEdit, _ text: String) {
        guard e.page < nb.pages.count, let k = nb.pages[e.page].images.firstIndex(where: { $0.id == e.obj }), var s = nb.pages[e.page].images[k].sheet else { return }
        let before = snap(e.page)
        s.set(e.r, e.c, text)
        // a cell past the edge grows the table (and its box, at the same scale)
        let o = nb.pages[e.page].images[k], kx = o.w / max(nb.pages[e.page].images[k].sheet?.width ?? 1, 1)
        if s.cols > (o.sheet?.cols ?? 0) { while s.colW.count < s.cols { s.colW.append(80) } }
        nb.pages[e.page].images[k].sheet = s
        nb.pages[e.page].images[k].w = s.width * kx
        nb.pages[e.page].images[k].h = s.height * kx
        push(e.page, before, "Edited cell")
        tableChanged(e.page, e.obj)
    }
    /// Adds a row or column at the end of a table.
    func growSheet(_ e: CellEdit, row: Bool) {
        guard e.page < nb.pages.count, let k = nb.pages[e.page].images.firstIndex(where: { $0.id == e.obj }), var s = nb.pages[e.page].images[k].sheet else { return }
        let before = snap(e.page), kx = nb.pages[e.page].images[k].w / max(s.width, 1)
        if row { s.cells.append(Array(repeating: SheetCell(), count: s.cols)) } else { for r in s.cells.indices { s.cells[r].append(SheetCell()) }; s.colW.append(80) }
        nb.pages[e.page].images[k].sheet = s
        nb.pages[e.page].images[k].w = s.width * kx; nb.pages[e.page].images[k].h = s.height * kx
        push(e.page, before, row ? "Added row" : "Added column")
        tableChanged(e.page, e.obj)
    }
    /// Shows a changed table or picture (the page kept its old one until something else redrew it), with the selection's box
    /// around its new size.
    private func tableChanged(_ i: Int, _ id: String) {
        if let s = sel, s.page == i, s.objects.contains(id) { select(i, s.strokes, s.objects) } else { canvas?.refresh(i) }
    }

    // MARK: live pictures and tables
    /// Brings live pictures and tables up to date with their files (only those whose file changed, unless `force`).
    func refreshLive(force: Bool = false, only: Set<String>? = nil) {
        var jobs: [(page: Int, obj: PageObject, url: URL)] = []
        for (i, p) in nb.pages.enumerated() {
            for o in p.images where o.src != nil && (only == nil || only!.contains(o.id)) {
                guard let u = Self.resolve(o.src!) else { continue }
                let a = u.startAccessingSecurityScopedResource()
                let m = Self.modified(u)
                if a { u.stopAccessingSecurityScopedResource() }
                if force || (m ?? 0) > (o.srcAt ?? 0) + 0.5 { jobs.append((i, o, u)) }
            }
        }
        guard !jobs.isEmpty else { if force { UIState.shared.say("Already up to date") }; return }
        Task { @MainActor in
            var converted: [URL: URL] = [:]       // one conversion per file
            var changed = 0
            for j in jobs {
                let a = j.url.startAccessingSecurityScopedResource()
                defer { if a { j.url.stopAccessingSecurityScopedResource() } }
                let mod = Self.modified(j.url)
                if j.obj.kind == "sheet" {
                    let ss: [SheetData]
                    if Convert.isTable(j.url), ["csv", "tsv"].contains(j.url.pathExtension.lowercased()) {
                        ss = [SheetData.csv((try? String(contentsOf: j.url, encoding: .utf8)) ?? "", name: j.obj.sheet?.name ?? "", tabs: j.url.pathExtension.lowercased() == "tsv")]
                    } else { ss = (try? Data(contentsOf: j.url)).map(SheetData.xlsx) ?? [] }
                    guard let s = ss.first(where: { $0.name == j.obj.sheet?.name }) ?? ss.first else { continue }
                    replace(j.page, j.obj.id) { o in
                        let kx = o.w / max(o.sheet?.width ?? 1, 1)
                        o.sheet = s; o.w = s.width * kx; o.h = s.height * kx; o.srcAt = mod
                    }
                    changed += 1
                } else {
                    if converted[j.url] == nil { converted[j.url] = try? await Convert.pdf(j.url) }
                    guard let pdf = converted[j.url], let doc = PDFDocument(url: pdf), let pg = doc.page(at: j.obj.srcPage ?? 0) else { continue }
                    let img = Self.picture(pg)
                    guard let name = NotebookFile.storeImage(pkg, img) else { continue }
                    replace(j.page, j.obj.id) { o in
                        o.blob = name; o.h = o.w * Double(img.size.height / max(img.size.width, 1)); o.srcAt = mod; o.crop = nil
                    }
                    changed += 1
                }
            }
            converted.values.forEach { try? FileManager.default.removeItem(at: $0) }
            if changed > 0 { UIState.shared.say("Updated \(changed) from \(changed == 1 ? "its file" : "their files")") }
        }
    }
    private func replace(_ i: Int, _ id: String, _ f: (inout PageObject) -> Void) {
        guard i < nb.pages.count, let k = nb.pages[i].images.firstIndex(where: { $0.id == id }) else { return }
        let before = snap(i)
        f(&nb.pages[i].images[k])
        push(i, before, "Updated from file")
        tableChanged(i, id)
    }
}

struct CellEdit: Equatable { var page: Int; var obj: String; var r: Int; var c: Int }

/// The bar for editing one cell of a table: its name, what's in it (a formula starts with =), and the next cell.
struct CellBar: View {
    @ObservedObject var ed: EditorController
    let e: CellEdit
    @State private var text = ""
    @FocusState private var focus: Bool
    var body: some View {
        HStack(spacing: 10) {
            Text(SheetData.colName(e.c) + "\(e.r + 1)").font(.system(size: 15, weight: .semibold).monospaced()).frame(minWidth: 44)
            TextField("Value or =formula", text: $text)
                .textFieldStyle(.roundedBorder).focused($focus)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { commit(down: true) }
            Button { commit(down: false, right: true) } label: { Image(systemName: "arrow.right") }.buttonStyle(.bordered).accessibilityLabel("Next cell")
            Button { commit(down: true) } label: { Image(systemName: "arrow.down") }.buttonStyle(.bordered).accessibilityLabel("Cell below")
            Menu {
                Button("Add row", systemImage: "plus") { ed.growSheet(e, row: true) }
                Button("Add column", systemImage: "plus") { ed.growSheet(e, row: false) }
            } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
            Button("Done") { commit(down: false); ed.cellEdit = nil }.buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14).frame(height: 56)
        .surface(in: Capsule())
        .frame(maxWidth: 680)
        .onAppear { text = ed.cellText(e); focus = true }
        .onChange(of: e) { _, n in text = ed.cellText(n); focus = true }
    }
    func commit(down: Bool, right: Bool = false) {
        if text != ed.cellText(e) { ed.setCell(e, text) }
        if down { ed.cellEdit = CellEdit(page: e.page, obj: e.obj, r: e.r + 1, c: e.c) }
        else if right { ed.cellEdit = CellEdit(page: e.page, obj: e.obj, r: e.r, c: e.c + 1) }
    }
}

/// After picking a file to put on the page: which pages, and how (pages, pictures, live pictures, a live table).
struct FilePlaceSheet: View {
    let url: URL
    @ObservedObject var ed: EditorController
    @Environment(\.dismiss) var dismiss
    @State private var pdf: URL?
    @State private var count = 0
    @State private var thumbs: [Int: UIImage] = [:]
    @State private var picked: Set<Int> = [0]
    @State private var mode = "pictures"
    @State private var sheets: [SheetData] = []
    @State private var sheetPick = 0
    @State private var failed: String?
    var table: Bool { !sheets.isEmpty }
    var body: some View {
        NavigationStack {
            Form {
                if let failed { Section { Label(failed, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) } }
                Section {
                    Picker("Add as", selection: $mode) {
                        Text("Pictures").tag("pictures")
                        Text("Live pictures").tag("live")
                        if table { Text("Live table").tag("table") }
                        Text("New pages").tag("pages")
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(mode == "live" ? "They update when the file changes (when you open this notebook, or from the picture's menu)."
                         : mode == "table" ? "A real table on your page: tap a cell to change it; formulas work them out again. Write on it like anything else."
                         : mode == "pages" ? "The file's pages go after this one, to write on." : "Pictures of the pages you pick, trimmed to what's on them.")
                }
                if mode == "table" {
                    Section("Sheet") {
                        Picker("Sheet", selection: $sheetPick) { ForEach(sheets.indices, id: \.self) { Text("\(sheets[$0].name) · \(sheets[$0].rows)×\(sheets[$0].cols)").tag($0) } }
                            .pickerStyle(.inline).labelsHidden()
                    }
                } else if mode != "pages" {
                    Section("Pages") {
                        if pdf == nil && failed == nil { HStack { ProgressView(); Text("Reading the file…").foregroundStyle(.secondary) } }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                            ForEach(0..<count, id: \.self) { j in
                                Button { if picked.contains(j) { picked.remove(j) } else { picked.insert(j) } } label: {
                                    VStack(spacing: 4) {
                                        Group { if let t = thumbs[j] { Image(uiImage: t).resizable().scaledToFit() } else { Color.white.aspectRatio(0.77, contentMode: .fit) } }
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(picked.contains(j) ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: picked.contains(j) ? 3 : 1))
                                        Text("\(j + 1)").font(.caption.weight(.semibold)).foregroundStyle(picked.contains(j) ? Color.accentColor : .secondary)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(url.deletingPathExtension().lastPathComponent).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add") { add() }.appButton(prominent: true).disabled(mode == "table" ? sheets.isEmpty : pdf == nil) }
            }
        }
        .task {
            let a = url.startAccessingSecurityScopedResource()
            if Convert.isTable(url) {
                if ["csv", "tsv"].contains(url.pathExtension.lowercased()) {
                    sheets = [SheetData.csv((try? String(contentsOf: url, encoding: .utf8)) ?? "", name: url.deletingPathExtension().lastPathComponent, tabs: url.pathExtension.lowercased() == "tsv")]
                } else if let d = try? Data(contentsOf: url) { sheets = SheetData.xlsx(d) }
                if !sheets.isEmpty { mode = "table" }
            }
            if a { url.stopAccessingSecurityScopedResource() }
            do {
                let p = try await Convert.pdf(url)
                pdf = p
                let doc = PDFDocument(url: p)
                count = doc?.pageCount ?? 0
                for j in 0..<min(count, 120) { if let pg = doc?.page(at: j) { thumbs[j] = pg.thumbnail(of: CGSize(width: 220, height: 280), for: .cropBox) } }
            } catch { failed = error.localizedDescription }
        }
    }
    func add() {
        dismiss()
        switch mode {
        case "table": if sheetPick < sheets.count { ed.addSheet(sheets[sheetPick], source: url) }
        case "pages": if let pdf { ed.insertPDF(pdf, after: ed.cp) }
        default: if let pdf { ed.addPictures(pdf: pdf, pages: picked.sorted(), source: url, live: mode == "live") }
        }
    }
}

struct IdURL: Identifiable { let url: URL; var id: String { url.absoluteString } }
