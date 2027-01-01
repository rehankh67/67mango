import SwiftUI
import PDFKit

/// One way in for every kind of file: PDFs, pictures, Office/iWork/text files, other apps' notes (told apart by what's in
/// them), and ZIPs or folders of any of these. Several files can become one notebook.
enum ImportAny {
    enum Sort { case goodnotes, app, zip, folder, file }
    /// How an import went.
    struct Tally {
        var made = 0, failed: [String] = [], why: String?, lost: [String: Int] = [:], apps: Set<String> = [], last: String?
        var left: String { lost.sorted { $0.value > $1.value }.prefix(4).map { "\($0.value) \($0.value == 1 && $0.key.hasSuffix("s") ? String($0.key.dropLast()) : $0.key)" }.joined(separator: ", ") }
        var line: String {
            if made == 0, failed.count == 1, let why { return why }
            guard made > 0 else { return failed.isEmpty ? "Nothing to import there" : "\(failed[0]) couldn't be read" + (failed.count > 1 ? ", nor \(failed.count - 1) more" : "") }
            return "Imported \(made) notebook\(made == 1 ? "" : "s")" + (apps.count == 1 ? " from \(apps.first!)" : "") + (failed.isEmpty ? "" : " · \(failed.count) couldn't be read") + (lost.isEmpty ? "" : " · left out \(left)")
        }
    }

    /// Imports `urls` into folder `pid`. `merge`: everything into one notebook (pictures picked together always are).
    @MainActor static func run(_ urls: [URL], into pid: String?, merge: Bool = false, open: Bool = true) {
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            let had = Set(Library.shared.allDocs.map(\.id))
            var gn: [URL] = [], rest: [URL] = [], t = Tally()
            for u in urls { if await sort(u) == .goodnotes { gn.append(u) } else { rest.append(u) } }
            if !gn.isEmpty { GoodNotesImport.run(gn, into: pid) }
            let pics = rest.filter { Convert.kind($0) == .image }
            if merge || (pics.count > 1 && pics.count == rest.count) { t.last = await mergeAll(rest, into: pid) }
            else {
                let p = ImportProgress.shared, mine = !p.active
                if mine { p.from = ""; p.done = 0; p.total = rest.count; p.current = "" }
                for u in rest { await item(u, into: pid, &t); if mine { p.done += 1 } }
                if mine { withAnimation(Motion.panel) { p.active = false } }
                if t.made > 0 || !t.failed.isEmpty, !t.apps.isEmpty || rest.count > 1 || t.made == 0 { UIState.shared.say(t.line) }
            }
            if t.made > 0 { Habits.imported(since: had) }
            // the copies iOS put in Documents/Inbox aren't needed once imported
            for u in urls where u.path.contains("/Documents/Inbox/") && !gn.contains(u) { try? FileManager.default.removeItem(at: u) }
            if open, urls.count == 1 || merge, let last = t.last { Library.shared.openDoc(last) }
        }
    }

    /// What a file is, by its insides where its name doesn't say.
    static func sort(_ u: URL) async -> Sort {
        await Task.detached(priority: .userInitiated) {
            let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
            var dir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { return Convert.kind(u) == .unknown ? .folder : .file }      // (.pages and .key can be folders)
            switch Convert.kind(u) {
            case .goodnotes: return .goodnotes
            case .foreign: return .app
            case .zip:
                guard let names = ZipFile(url: u)?.names else { return .zip }
                if ForeignKind.of(names: names) != nil { return .app }
                let notes = names.filter { Convert.kind(URL(fileURLWithPath: $0)) != .unknown && !$0.hasPrefix("__MACOSX") }
                return names.contains(".goodnotesmeta") || (!notes.isEmpty && notes.allSatisfy { $0.lowercased().hasSuffix(".goodnotes") }) ? .goodnotes : .zip
            case .markdown, .text, .unknown: return (try? Data(contentsOf: u, options: .alwaysMapped)).flatMap { ForeignKind.of($0, name: u.lastPathComponent) } != nil ? .app : .file
            default: return .file
            }
        }.value
    }

    /// One file, whatever it is, into a folder.
    @MainActor static func item(_ u: URL, into pid: String?, _ t: inout Tally) async {
        let p = ImportProgress.shared, name = u.deletingPathExtension().lastPathComponent, lib = Library.shared
        p.current = name
        switch await sort(u) {
        case .folder: await folder(u, into: pid, &t)
        case .zip: await unzip(u, into: pid, &t)
        case .file:
            reason = nil
            if let id = await one(u, into: pid) { t.made += 1; t.last = id } else { t.why = reason; t.failed.append(u.lastPathComponent) }
        case .goodnotes:
            let dir = lib.dir(for: pid)
            let n = await Task.detached(priority: .userInitiated) { () -> Int in
                let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
                var st = GoodNotesImport.Stats()
                if let d = try? Data(contentsOf: u, options: .alwaysMapped) { if u.pathExtension.lowercased() == "goodnotes" { GoodNotesImport.one(d, name: name, in: dir, &st) } else { GoodNotesImport.backup(d, into: dir, &st) } }
                return st.notebooks
            }.value
            if n > 0 { t.made += n; t.apps.insert("GoodNotes"); lib.scan() } else { t.failed.append(u.lastPathComponent) }
        case .app:
            withAnimation(Motion.panel) { p.active = true }
            let dir = lib.dir(for: pid)
            let r = await Task.detached(priority: .userInitiated) { () -> (url: URL, app: String, lost: [String: Int])? in
                let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
                return autoreleasepool { (try? Data(contentsOf: u, options: .alwaysMapped)).flatMap { ForeignImport.one($0, name: u.lastPathComponent, in: dir) } }
            }.value
            guard let r else {
                t.failed.append(u.pathExtension.lowercased() == "onepkg" ? "\(u.lastPathComponent) (in OneNote, export one section at a time as .one)" : u.lastPathComponent); return
            }
            lib.scan(); t.made += 1; t.apps.insert(r.app); p.from = r.app; t.last = lib.rel(r.url)
            t.lost.merge(r.lost) { $0 + $1 }
        }
    }

    /// A folder comes in with its folders; every file in it that can be read becomes a notebook.
    @MainActor static func folder(_ u: URL, into pid: String?, _ t: inout Tally, depth: Int = 0) async {
        let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
        let l = ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard depth < 12, !l.isEmpty else { return }
        let lib = Library.shared, id = lib.newFolder(u.lastPathComponent, in: pid, meta: FolderMeta())
        for f in l {
            var dir: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: f.path, isDirectory: &dir)
            if dir.boolValue, Convert.kind(f) == .unknown { await folder(f, into: id, &t, depth: depth + 1) } else if Convert.kind(f) != .unknown { await item(f, into: id, &t) }
        }
        lib.scan()
    }

    /// Why the last file couldn't be read, in words ("it has a password"), for when it was the only one.
    @MainActor private static var reason: String?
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
            reason = error.localizedDescription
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
    @MainActor static func unzip(_ u: URL, into pid: String?, _ t: inout Tally) async {
        let a = u.startAccessingSecurityScopedResource(); defer { if a { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u, options: .alwaysMapped), let all = Zip.entries(d) else { t.failed.append(u.lastPathComponent); return }
        let es = all.filter { !$0.name.hasSuffix("/") && !$0.name.hasPrefix("__MACOSX") && !($0.name as NSString).lastPathComponent.hasPrefix(".") && Convert.kind(URL(fileURLWithPath: $0.name)) != .unknown }
        guard !es.isEmpty else { t.failed.append(u.lastPathComponent); return }
        let lib = Library.shared, p = ImportProgress.shared, was = (p.done, p.total)
        let top = lib.newFolder(u.deletingPathExtension().lastPathComponent, in: pid, meta: FolderMeta())
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp); (p.done, p.total) = was }
        if es.count > 2 { withAnimation(Motion.panel) { p.active = true } }
        (p.done, p.total) = (0, es.count)
        var folders: [String: String] = ["": top]
        for e in es {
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
            if Zip.extract(d, e, to: f) { await item(f, into: fid, &t) } else { t.failed.append(f.lastPathComponent) }
            try? FileManager.default.removeItem(at: f.deletingLastPathComponent())
            p.done += 1
        }
        lib.scan()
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
