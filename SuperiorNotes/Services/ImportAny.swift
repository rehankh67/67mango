import SwiftUI
import PDFKit

/// One way in for every kind of file: PDFs, pictures, Office/iWork/text files, ZIPs (a folder of notebooks),
/// GoodNotes and Notability. Several files can become one notebook.
enum ImportAny {
    /// Imports `urls` into folder `pid`. `merge`: everything into one notebook (pictures picked together always are).
    @MainActor static func run(_ urls: [URL], into pid: String?, merge: Bool = false, open: Bool = true) {
        guard !urls.isEmpty else { return }
        let gn = urls.filter { Convert.kind($0) == .goodnotes || ($0.pathExtension.lowercased() == "zip" && zipHas($0, ".goodnotes")) }
        let nt = urls.filter { Convert.kind($0) == .notability || ($0.pathExtension.lowercased() == "zip" && zipHas($0, ".note")) }
        let zips = urls.filter { Convert.kind($0) == .zip && !gn.contains($0) && !nt.contains($0) }
        let rest = urls.filter { ![.goodnotes, .notability, .zip].contains(Convert.kind($0)) }
        if !gn.isEmpty { GoodNotesImport.run(gn, into: pid) }
        if !nt.isEmpty { NotabilityImport.run(nt, into: pid) }
        Task { @MainActor in
            var last: String?
            for z in zips { last = await unzip(z, into: pid) ?? last }
            let pics = rest.filter { Convert.kind($0) == .image }
            if merge || (pics.count > 1 && pics.count == rest.count) {
                last = await mergeAll(rest, into: pid) ?? last
            } else {
                for u in rest { last = await one(u, into: pid) ?? last }
            }
            if open, urls.count == 1 || merge, let last { Library.shared.openDoc(last) }
        }
    }

    static func zipHas(_ u: URL, _ ext: String) -> Bool {
        let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
        return ZipFile(url: u)?.names.contains { $0.lowercased().hasSuffix(ext) } ?? false
    }

    /// One file → one notebook. Returns its id.
    @MainActor static func one(_ u: URL, into pid: String?) async -> String? {
        let ui = UIState.shared
        let name = u.deletingPathExtension().lastPathComponent
        if Convert.kind(u) != .pdf && Convert.kind(u) != .image { ui.say("Converting \(name)…") }
        do {
            let pdf = try await Convert.pdf(u)
            defer { try? FileManager.default.removeItem(at: pdf) }
            guard let id = Library.shared.importPDF(pdf, in: pid, name: name), let it = Library.shared.items[id] else { return nil }
            OfficeExtras.apply(it.url, original: u)
            return id
        } catch {
            ui.say(error.localizedDescription); return nil
        }
    }

    /// Several files → one notebook, in the order picked.
    @MainActor static func mergeAll(_ urls: [URL], into pid: String?) async -> String? {
        let out = PDFDocument()
        var tmp: [URL] = []
        defer { tmp.forEach { try? FileManager.default.removeItem(at: $0) } }
        for u in urls {
            guard let p = try? await Convert.pdf(u) else { UIState.shared.say("Skipped \(u.lastPathComponent)"); continue }
            tmp.append(p)
            guard let d = PDFDocument(url: p) else { continue }
            for k in 0..<d.pageCount { if let pg = d.page(at: k) { out.insert(pg, at: out.pageCount) } }
        }
        guard out.pageCount > 0 else { UIState.shared.say("Nothing could be read"); return nil }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("merged-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: f) }
        guard out.write(to: f) else { return nil }
        let first = urls.first?.deletingPathExtension().lastPathComponent ?? "Imported"
        return Library.shared.importPDF(f, in: pid, name: urls.count > 1 ? "\(first) and \(urls.count - 1) more" : first)
    }

    /// A ZIP becomes a folder with the same insides (subfolders too); every file in it is imported.
    @MainActor static func unzip(_ u: URL, into pid: String?) async -> String? {
        let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u, options: .alwaysMapped), let es = Zip.entries(d) else { UIState.shared.say("That ZIP couldn't be opened"); return nil }
        let lib = Library.shared
        let top = lib.newFolder(u.deletingPathExtension().lastPathComponent, in: pid, meta: FolderMeta())
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var folders: [String: String] = ["": top]
        var count = 0
        for e in es where !e.name.hasSuffix("/") && !e.name.hasPrefix("__MACOSX") && !(e.name as NSString).lastPathComponent.hasPrefix(".") {
            let dir = (e.name as NSString).deletingLastPathComponent
            // its folder (made on first use)
            var fid = top
            if !dir.isEmpty {
                var path = ""
                for part in dir.split(separator: "/").map(String.init) {
                    let parent = folders[path] ?? top
                    path = path.isEmpty ? part : path + "/" + part
                    if folders[path] == nil { folders[path] = lib.newFolder(part, in: parent, meta: FolderMeta()) }
                }
                fid = folders[dir] ?? top
            }
            let f = tmp.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent((e.name as NSString).lastPathComponent)
            try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard Convert.kind(f) != .unknown, Zip.extract(d, e, to: f) else { continue }
            if Convert.kind(f) == .zip { _ = await unzip(f, into: fid) } else if await one(f, into: fid) != nil { count += 1 }
        }
        lib.scan()
        UIState.shared.say("Imported \(count) file\(count == 1 ? "" : "s") from \(u.lastPathComponent)")
        return nil
    }

    /// Pages of any file added to the end of an open notebook.
    @MainActor static func pages(_ u: URL, into ed: EditorController, after i: Int) async {
        do {
            let pdf = try await Convert.pdf(u)
            ed.insertPDF(pdf, after: i)
            // insertPDF copies it first; this temp goes a little later
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { try? FileManager.default.removeItem(at: pdf) }
        } catch { UIState.shared.say(error.localizedDescription) }
    }
}
