import SwiftUI
import PDFKit

/// Rearranging pages: move, duplicate and delete several at once, and add a PDF's pages anywhere.
/// Bookmarks, index entries and comments follow their pages; every change is one Undo step.
extension EditorController {
    /// Puts the pages in a new order (or a new set), keeping index entries and comments with their pages
    /// (dropping those whose page is gone).
    func rearrange(_ newPages: [Page], _ label: String) {
        guard !newPages.isEmpty else { return }
        endTextEditingIfAny()
        let before = nb.pages, meta = (nb.index, nb.comments)
        var newIndex: [String: Int] = [:]
        for (i, p) in newPages.enumerated() where newIndex[p.id] == nil { newIndex[p.id] = i }
        func remap(_ old: Int) -> Int? { old < before.count ? newIndex[before[old].id] : nil }
        nb.index = nb.index.compactMap { e in var e = e; guard let n = remap(e.page) else { return nil }; e.page = n; return e }
        nb.comments = nb.comments.compactMap { c in var c = c; guard let n = remap(c.page) else { return nil }; c.page = n; return c }
        nb.pages = newPages
        pushStructural(before, label, meta: meta)
        sel = nil; shp = nil; cmOpen = nil
        canvas?.refreshPins()
        canvas?.rebuild()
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
                c.strokes = c.strokes.map { var s = $0; s.id = UID.make(); return s }
                c.images = c.images.map { var o = $0; o.id = UID.make(); return o }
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
        var any = false
        for i in nb.pages.indices where ids.contains(nb.pages[i].id) && nb.pages[i].pdf == nil { nb.pages[i].paper = p == nb.paper ? nil : p; any = true }
        guard any else { return }
        changed(); canvas?.rebuild()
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
        guard let add = PDFDocument(url: src), add.pageCount > 0 else { return nil }
        let fm = FileManager.default
        let dest = pkg.appendingPathComponent("source.pdf")
        let base = (fm.fileExists(atPath: dest.path) ? PDFDocument(url: dest) : nil) ?? PDFDocument()
        let first = base.pageCount
        let lo = max(0, range?.lowerBound ?? 0), hi = min(add.pageCount - 1, range?.upperBound ?? add.pageCount - 1)
        guard lo <= hi else { return nil }
        var texts: [String] = (try? Data(contentsOf: pkg.appendingPathComponent("text.json"))).flatMap { try? JSONDecoder.sn.decode([String].self, from: $0) } ?? []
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
        if fm.fileExists(atPath: dest.path) { guard (try? fm.replaceItemAt(dest, withItemAt: tmp)) != nil else { try? fm.removeItem(at: tmp); return nil } }
        else { guard (try? fm.moveItem(at: tmp, to: dest)) != nil else { return nil } }
        if let d = try? JSONEncoder.sn.encode(texts) { try? d.write(to: pkg.appendingPathComponent("text.json"), options: .atomic) }
        guard let cg = CGPDFDocument(dest as CFURL) else { return nil }
        var hs: [Double] = []
        for k in first..<cg.numberOfPages {
            guard let p = cg.page(at: k + 1) else { continue }
            let s = PDFDraw.size(p)
            hs.append(s.width > 0 ? Double(Ink.PW * s.height / s.width) : Double(Ink.PH))
        }
        return Result(first: first, heights: hs)
    }

    /// For a notebook that isn't open: adds the PDF's pages at the end, straight in its files.
    static func appendToFile(_ picked: URL, item: Item) -> Bool {
        let acc = picked.startAccessingSecurityScopedResource()
        defer { if acc { picked.stopAccessingSecurityScopedResource() } }
        let r = NotebookFile.read(item.url)
        guard r.state != .broken, let m = append(picked, to: item.url, range: nil), !m.heights.isEmpty else { return false }
        var nb = r.nb
        nb.pages += m.heights.enumerated().map { k, h in var p = Page(); p.pdf = m.first + k; p.h = h; p.paper = "blank"; return p }
        return NotebookFile.save(nb, at: item.url)
    }
}
