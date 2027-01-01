import SwiftUI
import PDFKit

/// Rearranging pages: move, duplicate and delete several at once, and add a PDF's pages anywhere.
/// Bookmarks, index entries and comments follow their pages; every change is one Undo step.
extension BoardFrame {
    /// Which board it's on (`page` isn't set on the first one).
    var board: Int { get { page ?? 0 } set { page = newValue } }
}

extension EditorController {
    /// Puts the pages in a new order (or a new set), keeping index entries and comments with their pages
    /// (dropping those whose page is gone).
    func rearrange(_ newPages: [Page], _ label: String) {
        guard !newPages.isEmpty else { return }
        endTextEditingIfAny()
        let before = nb.pages, shown = nb.pages[safe: curPage]
        nb.pages = newPages
        pushStructural(before, label)
        sel = nil; shp = nil; cmOpen = nil
        canvas?.refreshPins()
        if nb.isBoard { boardBack(shown) } else { canvas?.rebuild() }
    }
    /// Things that note a page by its number, renumbered for the pages as they are now (`was`: the page ids their numbers
    /// mean). What was on a page that's gone is left out.
    func withPages<T>(_ l: [T], _ k: WritableKeyPath<T, Int>, _ was: [String]) -> [T] {
        let now = Dictionary(nb.pages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return l.compactMap { x in
            guard let id = was[safe: x[keyPath: k]], let n = now[id] else { return nil }
            var y = x; y[keyPath: k] = n
            return y
        }
    }
    private func endTextEditingIfAny() { canvas?.endTextEditing() }

    /// Moves these pages so they sit just before page `dest` (an index in the current order; count = the end).
    func movePages(_ ids: Set<String>, before dest: Int) {
        guard !ids.isEmpty else { return }
        let moving = nb.pages.filter { ids.contains($0.id) }
        let anchor = dest < nb.pages.count ? nb.pages[dest].id : nil
        var rest = nb.pages.filter { !ids.contains($0.id) }
        // the page they go before, or the first page after it that isn't moving
        var at = rest.count
        if let anchor, let i = rest.firstIndex(where: { $0.id == anchor }) { at = i }
        else if dest < nb.pages.count, let next = nb.pages[dest...].first(where: { !ids.contains($0.id) }), let i = rest.firstIndex(where: { $0.id == next.id }) { at = i }
        rest.insert(contentsOf: moving, at: at)
        guard rest.map(\.id) != nb.pages.map(\.id) else { return }
        let first = at
        rearrange(rest, moving.count == 1 ? "Moved page" : "Moved \(moving.count) pages")
        DispatchQueue.main.async { self.canvas?.jump(page: min(first, self.nb.pages.count - 1), y: nil) }
    }
    func duplicatePages(_ ids: Set<String>) {
        var out: [Page] = []
        for p in nb.pages {
            out.append(p)
            if ids.contains(p.id) {
                var c = p; c.id = UID.make()
                (c.strokes, c.images) = Copies.of(c.strokes, c.images)
                out.append(c)
            }
        }
        guard out.count > nb.pages.count else { return }
        rearrange(out, ids.count == 1 ? "Duplicated page" : "Duplicated \(ids.count) pages")
        UIState.shared.say(ids.count == 1 ? "Page duplicated" : "\(ids.count) pages duplicated")
    }
    func deletePages(_ ids: Set<String>) {
        let keep = nb.pages.filter { !ids.contains($0.id) }
        guard !keep.isEmpty else { UIState.shared.say("A notebook keeps at least one page"); return }
        let n = nb.pages.count - keep.count
        guard n > 0 else { return }
        rearrange(keep, n == 1 ? "Deleted page" : "Deleted \(n) pages")
        UIState.shared.say(n == 1 ? "Page deleted" : "\(n) pages deleted", action: ("Undo", { [weak self] in self?.undo() }))
    }
    func setPaper(_ p: String, pages ids: Set<String>) {
        setPaper(p, at: nb.pages.indices.filter { ids.contains(nb.pages[$0].id) })
    }

    /// Adds a PDF's pages after page `i` (all of them, or `range`, 0-based). The PDF is joined onto this
    /// notebook's own source.pdf in the background; Undo takes the pages out again.
    func insertPDF(_ picked: URL, after i: Int, range: ClosedRange<Int>? = nil) {
        // the picked file is only readable while we hold its access: copy it first
        let acc = picked.startAccessingSecurityScopedResource()
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UID.make() + ".pdf")
        let ok = (try? FileManager.default.copyItem(at: picked, to: tmp)) != nil
        if acc { picked.stopAccessingSecurityScopedResource() }
        guard ok, !gone, !NotebookFile.isBroken(pkg) else { UIState.shared.say("That PDF couldn't be added"); return }
        UIState.shared.say("Adding PDF…")
        flush()
        let u = pkg
        Task.detached(priority: .userInitiated) {
            let r = PDFMerge.append(tmp, to: u, range: range)
            try? FileManager.default.removeItem(at: tmp)
            await MainActor.run { self.finishInsert(r, after: i) }
        }
    }
    private func finishInsert(_ r: PDFMerge.Result?, after i: Int) {
        guard let r, !r.heights.isEmpty else { UIState.shared.say("That PDF couldn't be added"); return }
        pdf = NotebookFile.pdf(pkg)
        PDFText.forget(pkg)
        let added: [Page] = r.heights.enumerated().map { k, h in var p = Page(); p.pdf = r.first + k; p.h = h; p.paper = "blank"; return p }
        var l = nb.pages
        let at = min(max(0, i + 1), l.count)
        l.insert(contentsOf: added, at: at)
        rearrange(l, added.count == 1 ? "Added PDF page" : "Added \(added.count) PDF pages")
        DispatchQueue.main.async { self.canvas?.jump(page: at, y: nil) }
        UIState.shared.say(added.count == 1 ? "1 page added" : "\(added.count) pages added")
    }
}

/// Joins a PDF onto a notebook's source.pdf (written beside it, then swapped in), and keeps text.json in step.
enum PDFMerge {
    struct Result { var first: Int; var heights: [Double] }
    static func append(_ src: URL, to pkg: URL, range: ClosedRange<Int>?) -> Result? {
        // pages from a locked notebook's PDF are decrypted to be copied
        let srcPkg = src.deletingLastPathComponent()
        let add0 = src.lastPathComponent == "source.pdf" && Vault.isSealed(srcPkg) ? NotebookFile.pdfKit(srcPkg) : PDFDocument(url: src)
        guard let add = add0, add.pageCount > 0 else { return nil }
        let fm = FileManager.default
        let dest = pkg.appendingPathComponent("source.pdf")
        let base = NotebookFile.pdfKit(pkg) ?? PDFDocument()
        let sealed = Vault.isSealed(pkg)
        let first = base.pageCount
        let lo = max(0, range?.lowerBound ?? 0), hi = min(add.pageCount - 1, range?.upperBound ?? add.pageCount - 1)
        guard lo <= hi else { return nil }
        var texts: [String] = Vault.read(pkg.appendingPathComponent("text.json"), in: pkg).flatMap { try? JSONDecoder.sn.decode([String].self, from: $0) } ?? []
        if texts.count < first { texts += Array(repeating: "", count: first - texts.count) }
        texts = Array(texts.prefix(first))
        for k in lo...hi {
            autoreleasepool {
                guard let p = add.page(at: k)?.copy() as? PDFPage else { return }
                base.insert(p, at: base.pageCount)
                texts.append(p.string ?? "")
            }
        }
        let tmp = pkg.appendingPathComponent("source.pdf.saving")
        guard base.write(to: tmp) else { try? fm.removeItem(at: tmp); return nil }
        if sealed {
            // a locked notebook's PDF is encrypted before it takes the old one's place
            guard let d = try? Data(contentsOf: tmp), let s = Vault.seal(d), (try? s.write(to: tmp, options: .atomic)) != nil else { try? fm.removeItem(at: tmp); return nil }
        }
        if fm.fileExists(atPath: dest.path) { guard (try? fm.replaceItemAt(dest, withItemAt: tmp)) != nil else { try? fm.removeItem(at: tmp); return nil } }
        else { guard (try? fm.moveItem(at: tmp, to: dest)) != nil else { return nil } }
        if let d = try? JSONEncoder.sn.encode(texts) { Vault.write(d, to: pkg.appendingPathComponent("text.json"), in: pkg) }
        guard let cg = NotebookFile.pdf(pkg) else { return nil }
        var hs: [Double] = []
        for k in first..<cg.numberOfPages {
            guard let p = cg.page(at: k + 1) else { continue }
            let s = PDFDraw.size(p)
            hs.append(s.width > 0 ? Double(Ink.PW * s.height / s.width) : Double(Ink.PH))
        }
        return Result(first: first, heights: hs)
    }

    /// For a notebook that isn't open: adds the PDF's pages at the end (off the main thread). The pages go in
    /// through `PDFMerge.addPages`, so if the notebook was opened meanwhile they land in the open editor.
    static func appendToFile(_ picked: URL, item: Item) async -> Bool {
        let acc = picked.startAccessingSecurityScopedResource()
        defer { if acc { picked.stopAccessingSecurityScopedResource() } }
        guard !NotebookFile.isBroken(item.url), let m = append(picked, to: item.url, range: nil), !m.heights.isEmpty else { return false }
        let pages = m.heights.enumerated().map { k, h in var p = Page(); p.pdf = m.first + k; p.h = h; p.paper = "blank"; return p }
        let id = item.id
        return await MainActor.run { addPages(pages, to: id) }
    }
    /// Pages added at the end of a notebook: through its editor when it's open (with undo), otherwise in its
    /// file, in order with every other write. Decided on the main thread, where notebooks open, so a notebook
    /// opened a moment ago can't miss them (and then save over them).
    @MainActor static func addPages(_ pages: [Page], to id: String) -> Bool {
        guard let it = Library.shared.items[id] else { return false }
        if let e = Tools.editor(id) { e.receive(pages); return true }
        return NotebookFile.update(it.url) { $0.pages += pages; return true }
    }
}

/// Choosing a PDF to add: the PDFs in your library first (newest first, searchable, with where they live),
/// or Files for one that isn't imported yet.
struct PDFChooser: View {
    var exclude: String? = nil
    let pick: (Item) -> Void
    let files: () -> Void
    let cancel: () -> Void
    @EnvironmentObject var lib: Library
    @State private var q = ""
    var pdfs: [Item] {
        let n = q.trimmingCharacters(in: .whitespaces).lowercased()
        return lib.items.values
            .filter { $0.type == .pdf && $0.id != exclude && (n.isEmpty || $0.name.lowercased().contains(n)) }
            .filter { FileManager.default.fileExists(atPath: $0.url.appendingPathComponent("source.pdf").path) }
            .sorted { $0.modified > $1.modified }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { files() } label: { Label("From Files…", systemImage: "folder") }
                }
                Section("In your library") {
                    let l = pdfs
                    if l.isEmpty { Text(q.isEmpty ? "No PDFs yet" : "None found").foregroundStyle(.secondary) }
                    ForEach(l) { it in
                        Button { pick(it) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.richtext").foregroundStyle(Color.accentColor).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(it.name).foregroundStyle(Color.primary).lineLimit(1)
                                    let where_ = lib.path(it.parent).map(\.name).joined(separator: " › ")
                                    Text(where_.isEmpty ? "Library" : where_).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search PDFs")
            .navigationTitle("Insert PDF").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) } }
        }
    }
}

/// Copying pages into another notebook: their ink, pictures and PDF backgrounds come along.
enum PageTransfer {
    /// Readies copies of the pages inside the other notebook's files (pictures copied over, PDF pages joined onto
    /// its source.pdf). Runs off the main thread. nil if a PDF page couldn't be copied.
    static func prepare(_ pages: [Page], from src: URL, to dst: URL) -> [Page]? {
        let fm = FileManager.default
        try? fm.createDirectory(at: dst.appendingPathComponent("images"), withIntermediateDirectories: true)
        var out: [Page] = []
        for var p in pages {
            p.id = UID.make()
            (p.strokes, p.images) = Copies.of(p.strokes, p.images)
            p.images = p.images.map { o in
                if let b = o.blob {
                    let from = src.appendingPathComponent("images").appendingPathComponent(b), to = dst.appendingPathComponent("images").appendingPathComponent(b)
                    Vault.copy(from, in: src, to: to, in: dst)
                }
                return o
            }
            if let k = p.pdf {
                guard let r = PDFMerge.append(src.appendingPathComponent("source.pdf"), to: dst, range: k...k), r.heights.count == 1 else { return nil }
                p.pdf = r.first
            }
            out.append(p)
        }
        return out
    }
    /// Copies pages to the end of another notebook (open or not). The original pages stay where they are.
    /// `before`: where they go in a notebook that's open (otherwise, or nil, at the end). Each page should say its paper
    /// (`Notebook.toGo`): the other notebook's own may be another.
    @MainActor static func copy(_ pages: [Page], from src: URL, to id: String, before: Int? = nil) {
        guard !pages.isEmpty, let it = Library.shared.items[id], it.type == .notebook || it.type == .pdf, it.url.standardizedFileURL != src.standardizedFileURL else { return }
        let n = pages.count, dst = it.url, name = it.name
        UIState.shared.say("Copying \(n == 1 ? "page" : "\(n) pages")…")
        if let e = Tools.editor(id) {
            e.flush()
            Task.detached(priority: .userInitiated) {
                let r = prepare(pages, from: src, to: dst)
                await MainActor.run {
                    guard let r else { UIState.shared.say("Those pages couldn't be copied"); return }
                    e.receive(r, before: before)
                    UIState.shared.say(n == 1 ? "Page copied to \(name)" : "\(n) pages copied to \(name)")
                }
            }
        } else {
            Task.detached(priority: .userInitiated) {
                let r = NotebookFile.isBroken(dst) ? nil : prepare(pages, from: src, to: dst)
                await MainActor.run {
                    let ok = r.map { PDFMerge.addPages($0, to: id) } ?? false
                    UIState.shared.say(ok ? (n == 1 ? "Page copied to \(name)" : "\(n) pages copied to \(name)") : "Those pages couldn't be copied")
                }
            }
        }
    }
}

extension EditorController {
    /// Pages copied in from another notebook, before page `i` or at the end (one Undo step).
    func receive(_ pages: [Page], before i: Int? = nil) {
        pdf = NotebookFile.pdf(pkg)
        PDFText.forget(pkg)
        var l = nb.pages
        l.insert(contentsOf: pages, at: min(max(0, i ?? l.count), l.count))
        rearrange(l, pages.count == 1 ? "Added page" : "Added \(pages.count) pages")
    }
}

extension EditorController {
    /// The selection, dropped onto another page: it moves there (shifted by `dx`, `dy` to land where it was let go),
    /// and stays selected. One Undo step puts it back: `from` is its page before the drag (undoing used to leave it on
    /// its own page first, past the bottom edge where the other page had been, out of sight).
    func moveSelection(to j: Int, dx: Double, dy: Double, from: (Int, [Stroke], [PageObject])? = nil) {
        guard let s = sel, s.page != j, s.page < nb.pages.count, j < nb.pages.count else { return }
        let i = s.page
        let b0 = from ?? snap(i), b1 = snap(j)
        // from a booklet to an ordinary page or back: the same size on screen, round its middle (it came out half or twice as big)
        let sc = unit(i) / unit(j), mx = (s.box[0] + s.box[2]) / 2, my = (s.box[1] + s.box[3]) / 2
        let f: (Double, Double) -> (Double, Double) = { sc == 1 ? ($0 + dx, $1 + dy) : (mx + ($0 - mx) * sc + dx, my + ($1 - my) * sc + dy) }
        let ss = nb.pages[i].strokes.filter { s.strokes.contains($0.id) }.map { Geo.xf($0, f, sc: sc, scaleWidth: sc != 1) }
        let os = nb.pages[i].images.filter { s.objects.contains($0.id) }.map { Geo.xf($0, f, sc: sc) }
        guard !(ss.isEmpty && os.isEmpty) else { return }
        nb.pages[i].strokes.removeAll { s.strokes.contains($0.id) }
        nb.pages[i].images.removeAll { s.objects.contains($0.id) }
        nb.pages[j].strokes += ss
        nb.pages[j].images += os
        syncPlots(i); syncPlots(j); settleGraphs(i); settleGraphs(j)
        canvas?.endLiveShape(i)
        canvas?.refresh(i); canvas?.refresh(j)
        push([b0, b1], "Moved to page \(j + 1)")
        select(j, Set(ss.map(\.id)), Set(os.map(\.id)))
        curPage = j
    }
}
