import SwiftUI
import UniformTypeIdentifiers

/// Everything lives as real files in the app's Documents folder, which shows up in the Files app
/// under "On My iPad › Superior Notes". Folders are folders, notebooks are `.snote` packages.
@MainActor
final class LibraryStore: ObservableObject {
    let root: URL
    @Published var revision = 0
    private let fm = FileManager.default
    static let metaName = ".folder.json"

    init() {
        root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        seedIfNeeded()
    }

    func touch() { revision += 1 }

    // MARK: listing
    func items(in dir: URL, sortByName: Bool) -> [LibraryItem] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        let notebookNames = Set(urls.filter { $0.pathExtension == NotebookDocument.ext }.map { $0.deletingPathExtension().lastPathComponent })
        var out: [LibraryItem] = []
        for u in urls {
            let rv = try? u.resourceValues(forKeys: Set(keys))
            let mod = modified(of: u) ?? rv?.contentModificationDate ?? .distantPast
            if u.pathExtension == NotebookDocument.ext {
                out.append(LibraryItem(url: u, kind: .notebook, name: u.deletingPathExtension().lastPathComponent, modified: mod))
            } else if rv?.isDirectory == true {
                let meta = folderMeta(u)
                let n = (try? fm.contentsOfDirectory(atPath: u.path).filter { !$0.hasPrefix(".") }.count) ?? 0
                out.append(LibraryItem(url: u, kind: meta.isGroup ? .group : .folder, name: u.lastPathComponent, modified: mod, folderMeta: meta, childCount: n))
            } else if u.pathExtension == "snlink" {
                out.append(LibraryItem(url: u, kind: .link, name: u.deletingPathExtension().lastPathComponent, modified: mod))
            } else if u.pathExtension.lowercased() == "pdf", !notebookNames.contains(u.deletingPathExtension().lastPathComponent) {
                out.append(LibraryItem(url: u, kind: .loosePDF, name: u.deletingPathExtension().lastPathComponent, modified: mod))
            }
        }
        let rank: (ItemKind) -> Int = { $0 == .folder ? 0 : $0 == .group ? 1 : 2 }
        return out.sorted { a, b in
            if rank(a.kind) != rank(b.kind) { return rank(a.kind) < rank(b.kind) }
            return sortByName ? a.name.localizedStandardCompare(b.name) == .orderedAscending : a.modified > b.modified
        }
    }

    private func modified(of u: URL) -> Date? {
        guard u.pathExtension == NotebookDocument.ext else { return nil }
        return (try? fm.attributesOfItem(atPath: u.appendingPathComponent("drawing.data").path))?[.modificationDate] as? Date
    }

    func allNotebooks() -> [URL] {
        var out: [URL] = []
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return out }
        for case let u as URL in en {
            if u.pathExtension == NotebookDocument.ext { out.append(u); en.skipDescendants() }
        }
        return out
    }

    func allFolders() -> [URL] {
        var out: [URL] = [root]
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return out }
        for case let u as URL in en {
            if u.pathExtension == NotebookDocument.ext { en.skipDescendants(); continue }
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { out.append(u) }
        }
        return out
    }

    // MARK: folder metadata
    func folderMeta(_ dir: URL) -> FolderMeta {
        guard let d = try? Data(contentsOf: dir.appendingPathComponent(Self.metaName)), let m = try? JSONDecoder.sn.decode(FolderMeta.self, from: d) else { return FolderMeta() }
        return m
    }
    func setFolderMeta(_ m: FolderMeta, for dir: URL) {
        try? JSONEncoder.sn.encode(m).write(to: dir.appendingPathComponent(Self.metaName), options: .atomic)
        touch()
    }
    /// Default paper for new notebooks: the nearest folder that sets one, else the app default.
    func defaultPaper(in dir: URL) -> PaperKind {
        var d = dir
        while d.path.hasPrefix(root.path) && d.path != root.path {
            if let p = folderMeta(d).paper { return p }
            d = d.deletingLastPathComponent()
        }
        return PaperKind(rawValue: AppSettings.shared.defaultPaper) ?? .engineering
    }

    func isInGroup(_ url: URL) -> URL? {
        let parent = url.deletingLastPathComponent()
        return folderMeta(parent).isGroup ? parent : nil
    }

    // MARK: creating
    func uniqueURL(_ name: String, ext: String?, in dir: URL) -> URL {
        let clean = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces)
        let base = clean.isEmpty ? "Untitled" : clean
        func make(_ n: String) -> URL { ext.map { dir.appendingPathComponent(n).appendingPathExtension($0) } ?? dir.appendingPathComponent(n) }
        var u = make(base); var i = 2
        while fm.fileExists(atPath: u.path) { u = make("\(base) \(i)"); i += 1 }
        return u
    }

    @discardableResult
    func createFolder(_ name: String, in dir: URL, meta: FolderMeta) -> URL {
        let u = uniqueURL(name, ext: nil, in: dir)
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        setFolderMeta(meta, for: u)
        return u
    }

    @discardableResult
    func createNotebook(_ name: String, in dir: URL, paper: PaperKind) -> URL? {
        let u = uniqueURL(name, ext: NotebookDocument.ext, in: dir)
        do { try NotebookDocument.create(at: u, paper: paper); touch(); return u } catch { return nil }
    }

    @discardableResult
    func importPDF(_ src: URL, in dir: URL) -> URL? {
        let access = src.startAccessingSecurityScopedResource()
        defer { if access { src.stopAccessingSecurityScopedResource() } }
        let u = uniqueURL(src.deletingPathExtension().lastPathComponent, ext: NotebookDocument.ext, in: dir)
        do { try NotebookDocument.createFromPDF(at: u, pdf: src, paper: defaultPaper(in: dir)); touch(); return u } catch { return nil }
    }

    func createLink(_ name: String, url: String, note: String?, in dir: URL) {
        let u = uniqueURL(name, ext: "snlink", in: dir)
        try? JSONEncoder.sn.encode(LinkItem(url: url, note: note)).write(to: u)
        touch()
    }
    func link(at u: URL) -> LinkItem? { (try? Data(contentsOf: u)).flatMap { try? JSONDecoder.sn.decode(LinkItem.self, from: $0) } }

    // MARK: editing
    @discardableResult
    func rename(_ item: LibraryItem, to name: String) -> URL? {
        let ext: String? = item.kind == .notebook ? NotebookDocument.ext : item.kind == .link ? "snlink" : item.kind == .loosePDF ? "pdf" : nil
        let dest = uniqueURL(name, ext: ext, in: item.url.deletingLastPathComponent())
        do { try fm.moveItem(at: item.url, to: dest); touch(); return dest } catch { return nil }
    }
    func delete(_ url: URL) { try? fm.removeItem(at: url); touch() }
    func move(_ url: URL, to dir: URL) {
        guard dir != url.deletingLastPathComponent(), !dir.path.hasPrefix(url.path + "/") else { return }
        let ext = url.pathExtension.isEmpty ? nil : url.pathExtension
        let name = ext == nil ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        let dest = uniqueURL(name, ext: ext, in: dir)
        try? fm.moveItem(at: url, to: dest); touch()
    }
    func duplicate(_ url: URL) {
        let ext = url.pathExtension.isEmpty ? nil : url.pathExtension
        let name = (ext == nil ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent) + " copy"
        try? fm.copyItem(at: url, to: uniqueURL(name, ext: ext, in: url.deletingLastPathComponent())); touch()
    }

    // MARK: first launch
    private func seedIfNeeded() {
        let flag = "seeded.v1"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        let existing = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        guard existing.filter({ !$0.hasPrefix(".") }).isEmpty else { return }
        let physics = createFolder("Physics 1", in: root, meta: FolderMeta(color: "orange", symbol: "atom"))
        let lab = createFolder("Lab 4 — Projectile motion", in: physics, meta: FolderMeta(color: "orange", isGroup: true))
        createNotebook("My work", in: lab, paper: .engineering)
        createLink("Lab 4 reading", url: "https://en.wikipedia.org/wiki/Projectile_motion", note: "Background for the intro.", in: lab)
        createNotebook("Lecture notes", in: physics, paper: .lined)
        createFolder("Calculus", in: root, meta: FolderMeta(color: "green", symbol: "function"))
        createNotebook("Scratch", in: root, paper: .engineering)
    }
}

enum FolderPalette {
    static let names = ["blue", "red", "orange", "yellow", "green", "teal", "indigo", "purple", "pink", "gray"]
    static func color(_ n: String?) -> Color {
        switch n ?? "blue" {
        case "red": return Color(red: 1.0, green: 0.35, blue: 0.31)
        case "orange": return Color(red: 1.0, green: 0.62, blue: 0.04)
        case "yellow": return Color(red: 0.96, green: 0.77, blue: 0.0)
        case "green": return Color(red: 0.19, green: 0.78, blue: 0.37)
        case "teal": return Color(red: 0.21, green: 0.76, blue: 0.87)
        case "indigo": return Color(red: 0.37, green: 0.36, blue: 0.90)
        case "purple": return Color(red: 0.75, green: 0.35, blue: 0.95)
        case "pink": return Color(red: 1.0, green: 0.42, blue: 0.66)
        case "gray": return Color(red: 0.56, green: 0.56, blue: 0.58)
        default: return Color(red: 0.24, green: 0.56, blue: 0.94)
        }
    }
    static let symbols = ["", "book.closed.fill", "flask.fill", "gearshape.fill", "bolt.fill", "atom", "function", "sum", "ruler.fill", "chevron.left.forwardslash.chevron.right", "plus.forwardslash.minus", "globe.americas.fill", "airplane", "star.fill", "heart.fill", "music.note"]
}
