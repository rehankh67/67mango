import SwiftUI
import UniformTypeIdentifiers

enum ItemType: String, Codable { case folder, group, notebook, pdf, link }

/// Something in the library. Folders and groups are real folders in Files;
/// notebooks and PDFs are `.snote` packages; links are small `.snlink` files.
struct Item: Identifiable, Hashable {
    let id: String                  // path relative to Documents
    var type: ItemType
    var name: String
    var parent: String?             // id of the containing folder/group, nil at the top
    var url: URL
    var created: Date
    var modified: Date
    var color: String? = nil
    var symbol: String? = nil
    var paper: String? = nil
    var link: String? = nil
    var note: String? = nil
    var pages: Int = 1

    var isDoc: Bool { type == .notebook || type == .pdf || type == .link }
}

struct FolderMeta: Codable {
    var type: String = "folder"
    var color: String? = nil
    var symbol: String? = nil
    var paper: String? = nil
    var created: Date? = nil
}
struct LinkMeta: Codable { var url: String; var note: String?; var created: Date? }
struct DocMeta: Codable { var pages: Int; var isPDF: Bool; var created: Date? }

/// A name as a file name: what the disk won't take is changed, and nothing it would hide or refuse gets through.
enum FileNames {
    /// Room is left for the ending, " copy 12" and the id Recently Deleted puts in front (a file name is 255 bytes at most).
    static let most = 200
    static func clean(_ name: String) -> String {
        var t = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if t.hasPrefix(".") { t = "_" + t }          // a file starting with a dot is hidden: the notebook would be gone from the library
        t = String(t.prefix(most))
        while bytes(t) > most { t.removeLast() }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "Untitled" : t
    }
    /// Its length on disk, where an accent is a letter of its own ("é" is three bytes).
    static func bytes(_ s: String) -> Int { s.decomposedStringWithCanonicalMapping.utf8.count }
    /// A folder can't end like a notebook or a link, or it would be read as one.
    static func folder(_ name: String) -> String {
        let t = clean(name), e = (t as NSString).pathExtension
        return e == "snote" || e == "snlink" ? String(t.dropLast(e.count + 1)) + " " + e : t
    }
    /// Folder order the way folders are nested: everything in "Physics" comes before "Physics 2".
    static func before(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: "/"), y = b.split(separator: "/")
        for (p, q) in zip(x, y) where p != q { return String(p).localizedStandardCompare(String(q)) == .orderedAscending }
        return x.count < y.count
    }
}
/// Told when something in the library gets a new id (`from`, `to`): a rename or a move.
extension Notification.Name { static let snMoved = Notification.Name("sn.moved") }

@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    let root: URL
    @Published private(set) var items: [String: Item] = [:]
    @Published var tabs: [String] { didSet { UserDefaults.standard.set(tabs, forKey: "sn.tabs") } }
    @Published var collapsed: Set<String> { didSet { UserDefaults.standard.set(Array(collapsed), forKey: "sn.coll") } }
    @Published var view: ViewState = .library(nil) {
        didSet {
            if case .doc(let id) = view { lastDoc = id; UserDefaults.standard.set(id, forKey: Self.openKey) }
            else { UserDefaults.standard.removeObject(forKey: Self.openKey) }
        }
    }
    /// The notebook you were last in: first among the open ones in the library.
    private(set) var lastDoc: String?
    /// The notebook on screen (nothing while in the library), and whether the app is just now reopening it.
    private static let openKey = "sn.openDoc", resumingKey = "sn.resuming"
    @Published var split: String?          // notebook shown on the right half
    @Published var query = ""
    @Published var rev = 0
    var lastFolder: String? = nil
    private let fm = FileManager.default
    static let metaName = ".folder.json"

    enum ViewState: Equatable { case library(String?), doc(String) }

    init() {
        root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        tabs = UserDefaults.standard.stringArray(forKey: "sn.tabs") ?? []
        collapsed = Set(UserDefaults.standard.stringArray(forKey: "sn.coll") ?? [])
        seedIfNeeded()
        scan()
    }

    // MARK: scanning
    func scan() {
        var out: [String: Item] = [:]
        walk(root, parent: nil, into: &out)
        items = out
        tabs = tabs.filter { out[$0] != nil }
        if case .doc(let id) = view, out[id] == nil { view = .library(nil) }
        if case .library(let f) = view, let f, out[f] == nil { view = .library(nil) }
        rev += 1
        AICache.shared.reloadAll(out)
        Locks.shared.reconcile()      // notebooks made in, moved into or out of a locked folder catch up
    }

    func rel(_ u: URL) -> String {
        let r = root.standardizedFileURL.path, p = u.standardizedFileURL.path
        return p.hasPrefix(r) ? String(p.dropFirst(r.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) : p
    }

    private func walk(_ dir: URL, parent: String?, into out: inout [String: Item]) {
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .creationDateKey], options: [.skipsHiddenFiles]) else { return }
        for u in urls {
            // iOS's own Inbox (files opened from other apps land there) and app folders aren't notes
            if parent == nil && ["Crash Reports", "stress.txt", "Inbox"].contains(u.lastPathComponent) { continue }
            let rv = try? u.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .creationDateKey])
            let mod = rv?.contentModificationDate ?? Date.distantPast
            let cre = rv?.creationDate ?? mod
            let id = rel(u)
            if u.pathExtension == "snote" {
                let m = (try? Data(contentsOf: u.appendingPathComponent("meta.json"))).flatMap { try? JSONDecoder.sn.decode(DocMeta.self, from: $0) }
                let dmod = u.appendingPathComponent(NotebookFile.mainName).changedAt ?? mod
                out[id] = Item(id: id, type: (m?.isPDF ?? false) ? .pdf : .notebook, name: u.deletingPathExtension().lastPathComponent, parent: parent, url: u, created: m?.created ?? cre, modified: dmod, pages: m?.pages ?? 1)
            } else if u.pathExtension == "snlink" {
                let m = (try? Data(contentsOf: u)).flatMap { try? JSONDecoder.sn.decode(LinkMeta.self, from: $0) }
                out[id] = Item(id: id, type: .link, name: u.deletingPathExtension().lastPathComponent, parent: parent, url: u, created: m?.created ?? cre, modified: mod, link: m?.url, note: m?.note)
            } else if rv?.isDirectory == true {
                let m = folderMeta(u)
                var latest = mod
                walk(u, parent: id, into: &out)
                for it in out.values where it.parent == id { latest = max(latest, it.modified) }
                out[id] = Item(id: id, type: m.type == "group" ? .group : .folder, name: u.lastPathComponent, parent: parent, url: u, created: m.created ?? cre, modified: latest, color: m.color, symbol: m.symbol, paper: m.paper)
            }
        }
    }

    func folderMeta(_ dir: URL) -> FolderMeta {
        (try? Data(contentsOf: dir.appendingPathComponent(Self.metaName))).flatMap { try? JSONDecoder.sn.decode(FolderMeta.self, from: $0) } ?? FolderMeta()
    }

    // MARK: queries
    /// Opens the Files app right at this folder (the app's own folder in On My iPad).
    func showInFiles(_ id: String?) {
        var u = id.flatMap { items[$0]?.url } ?? root
        if let it = id.flatMap({ items[$0] }), it.isDoc { u = it.url.deletingLastPathComponent() }   // a notebook: show the folder it's in
        let p = u.standardizedFileURL.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? u.path
        if let link = URL(string: "shareddocuments://" + p) { UIApplication.shared.open(link) }
    }
    /// The folder on screen now (or the last one visited, from inside a notebook).
    var currentFolder: String? { if case .library(let f) = view { return f }; return lastFolder }
    func kids(_ pid: String?) -> [Item] { items.values.filter { $0.parent == pid } }
    func path(_ id: String?) -> [Item] {
        var out: [Item] = []; var cur = id.flatMap { items[$0] }
        while let c = cur { out.insert(c, at: 0); cur = c.parent.flatMap { items[$0] } }
        return out
    }
    func sorted(_ a: [Item], by sort: String) -> [Item] {
        func r(_ t: ItemType) -> Int { t == .folder ? 0 : t == .group ? 1 : 2 }
        return a.sorted { x, y in
            if r(x.type) != r(y.type) { return r(x.type) < r(y.type) }
            return sort == "name" ? x.name.localizedStandardCompare(y.name) == .orderedAscending : x.modified > y.modified
        }
    }
    func groupColor(_ g: Item?) -> String {
        guard let g else { return Folder.hex(nil) }
        if let c = g.color { return Folder.hex(c) }
        if let p = g.parent.flatMap({ items[$0] }), p.type == .folder { return Folder.hex(p.color) }
        return Folder.hex(nil)
    }
    func folderPaper(_ pid: String?) -> String? {
        var cur = pid.flatMap { items[$0] }; var n = 0
        while let c = cur, n < 40 { if c.type != .notebook, let p = c.paper { return p }; cur = c.parent.flatMap { items[$0] }; n += 1 }
        return nil
    }
    func dir(for pid: String?) -> URL { pid.flatMap { items[$0]?.url } ?? root }
    var allDocs: [Item] { items.values.filter { $0.type == .notebook || $0.type == .pdf } }

    // MARK: creating
    func unique(_ name: String, ext: String?, in dir: URL) -> URL {
        let base = ext == nil ? FileNames.folder(name) : FileNames.clean(name)
        func mk(_ n: String) -> URL { ext.map { dir.appendingPathComponent(n).appendingPathExtension($0) } ?? dir.appendingPathComponent(n) }
        var u = mk(base); var i = 2
        while fm.fileExists(atPath: u.path) { u = mk("\(base) \(i)"); i += 1 }
        return u
    }

    @discardableResult
    func newFolder(_ name: String, in pid: String?, meta: FolderMeta) -> String {
        let u = unique(name, ext: nil, in: dir(for: pid))
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        var m = meta; m.created = Date()
        try? JSONEncoder.sn.encode(m).write(to: u.appendingPathComponent(Self.metaName))
        scan(); return rel(u)
    }
    func setMeta(_ id: String, _ m: FolderMeta) {
        guard let it = items[id] else { return }
        var mm = m; mm.created = it.created
        try? JSONEncoder.sn.encode(mm).write(to: it.url.appendingPathComponent(Self.metaName), options: .atomic)
        scan()
    }

    @discardableResult
    func newNotebook(_ name: String, in pid: String?, paper: String?, size: String? = nil) -> String? {
        let u = unique(name, ext: "snote", in: dir(for: pid))
        var nb = Notebook()
        nb.paper = paper ?? folderPaper(pid) ?? Settings.shared.t.lastPaper
        // (no size given: the one new notebooks start with, in Settings)
        if let s = PaperSize.all.first(where: { $0.id == size ?? Settings.shared.t.lastSize }), s.id != "letter" {
            nb.pageH = s.h
            if s.booklet { nb.pageBk = true }
            nb.pages = nb.pages.map { _ in nb.newPage() }
        }
        do { try NotebookFile.create(at: u, nb); scan(); return rel(u) } catch { noRoom(); return nil }
    }

    private func noRoom() { UIState.shared.say("Couldn't make the notebook. This iPad may be out of space.") }
    /// A whiteboard: one dotted board about eight screens wide and six tall, that quietly makes more room as you write
    /// toward an edge (so it feels endless). More boards can be added; they're the notebook's pages.
    func newBoard(_ name: String, in pid: String?) -> String? {
        let u = unique(name, ext: "snote", in: dir(for: pid))
        var nb = Notebook()
        nb.board = true; nb.paper = "dots"; nb.named = name != "Untitled whiteboard"
        nb.pages = [Page.board("Board 1")]
        do { try NotebookFile.create(at: u, nb); scan(); return rel(u) } catch { noRoom(); return nil }
    }

    @discardableResult
    func importPDF(_ src: URL, in pid: String?, name: String? = nil) -> String? {
        let access = src.startAccessingSecurityScopedResource()
        defer { if access { src.stopAccessingSecurityScopedResource() } }
        let u = unique(name ?? src.deletingPathExtension().lastPathComponent, ext: "snote", in: dir(for: pid))
        do { try NotebookFile.createPDF(at: u, from: src, paper: folderPaper(pid) ?? "eng"); scan(); return rel(u) }
        catch {
            try? fm.removeItem(at: u)          // no half-made notebook left behind
            UIState.shared.say((error as? Convert.Fail)?.errorDescription ?? "Import failed"); return nil
        }
    }

    /// A notebook package from outside the library, copied in.
    func bringIn(_ src: URL, to pid: String?) -> String? {
        let a = src.startAccessingSecurityScopedResource(); defer { if a { src.stopAccessingSecurityScopedResource() } }
        guard [NotebookFile.mainName, NotebookFile.backupName].contains(where: { fm.fileExists(atPath: src.appendingPathComponent($0).path) }) else { return nil }
        let u = unique(src.deletingPathExtension().lastPathComponent, ext: "snote", in: dir(for: pid))
        guard (try? fm.copyItem(at: src, to: u)) != nil else { try? fm.removeItem(at: u); return nil }
        if src.path.contains("/Documents/Inbox/") { try? fm.removeItem(at: src) }
        let id = rel(u)
        if Vault.isSealed(u), !Locks.isLocked(id) { Settings.shared.t.locked.append(id) }       // an encrypted one is locked here too
        scan(); return id
    }

    @discardableResult
    func newLink(_ name: String, url: String, note: String?, in pid: String?) -> String {
        let u = unique(name, ext: "snlink", in: dir(for: pid))
        try? JSONEncoder.sn.encode(LinkMeta(url: url, note: note, created: Date())).write(to: u)
        scan(); return rel(u)
    }

    // MARK: editing
    /// The file ending of an item's kind (none for folders: "Lab 1.2" has no ending, it's all name).
    private func ending(_ t: ItemType) -> String? { t == .link ? "snlink" : t == .notebook || t == .pdf ? "snote" : nil }
    @discardableResult
    /// Saves an open editor inside `id` and stops it writing to the old location.
    private func openEditors(_ id: String) -> [EditorController] {
        UIState.shared.editors.allObjects.filter { $0.itemID == id || $0.itemID.hasPrefix(id + "/") }
    }
    /// Before a package moves: open editors save, and every write on its way finishes (one that lands afterwards would
    /// make the old folder again).
    private func release(_ id: String) {
        // (the page it's on is noted too: it opens again there, under its new name)
        for e in openEditors(id) { if !e.inPeek || e.hasRail { LastPage.set(e.pkg, e.cp) }; e.flush() }
        NotebookFile.queue.sync {}
    }
    /// The PDF next to a notebook goes where the notebook went.
    private func moveCopy(_ from: URL, _ to: URL) {
        if from.pathExtension == "snote", fm.fileExists(atPath: from.pdfCopy.path) { try? fm.moveItem(at: from.pdfCopy, to: to.pdfCopy) }
    }
    /// What's remembered by a package's place follows it.
    private func followed(_ from: URL, _ to: URL) { LastPage.move(from, to); NotebookFile.moved(from, to); SearchText.forget(from) }
    private func retire(_ id: String) { openEditors(id).forEach { $0.gone = true } }
    /// Shows a notebook in the side window (split view is retired: one place for a second notebook).
    func openSplit(_ id: String) {
        split = nil
        if case .library = view { go(.doc(tabs.first { $0 != id } ?? id)) }
        UIState.shared.peekOpen = id
        withAnimation(Motion.panel) { UIState.shared.peek = true }
    }
    func rename(_ id: String, to name: String) -> String? {
        guard let it = items[id], !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let ext = ending(it.type)
        // the name it has already (it became "HW 3 2": its own file was in the way)
        if (ext == nil ? FileNames.folder(name) : FileNames.clean(name)) == it.name { return id }
        release(id)
        let dest = unique(name, ext: ext, in: it.url.deletingLastPathComponent())
        do {
            try fm.moveItem(at: it.url, to: dest)
            followed(it.url, dest)
            retire(id)
            moveCopy(it.url, dest)
            let old = it.name, shown = dest.deletingPathExtension().lastPathComponent
            // in the background, in order with every other write (it read and rewrote the whole notebook while you waited)
            if ext == "snote" { NotebookFile.queue.async { NotebookFile.updateNow(dest) { nb in let c = Starter.renamed(&nb, from: old, to: shown); if nb.named == true { return c }; nb.named = true; return true } } }
            let nid = rel(dest)
            remap(id, to: nid)
            scan(); return nid
        } catch { return nil }
    }
    /// Its id afterwards (a new one when it moved; its name can change too, when that one is taken there).
    @discardableResult func move(_ id: String, to pid: String?) -> String? {
        guard let it = items[id] else { return nil }
        let target = dir(for: pid)
        if target.standardizedFileURL == it.url.deletingLastPathComponent().standardizedFileURL { return id }
        if target.path == it.url.path || target.path.hasPrefix(it.url.path + "/") { return id }
        release(id)
        let hidden = Locks.blocked(id)
        let dest = unique(it.name, ext: ending(it.type), in: target)
        guard (try? fm.moveItem(at: it.url, to: dest)) != nil else { return id }; followed(it.url, dest)
        retire(id)
        moveCopy(it.url, dest)
        let nid = rel(dest)
        remap(id, to: nid)
        // out of a locked folder without unlocking it: it's still encrypted, so it stays locked (it looked damaged)
        if hidden, !Locks.isLocked(nid) { Settings.shared.t.locked.append(nid) }
        scan()
        return nid
    }
    func delete(_ id: String) {
        guard let it = items[id] else { return }
        retire(id); NotebookFile.queue.sync {}
        if fm.fileExists(atPath: it.url.path) { try? fm.removeItem(at: it.url) }
        let side = it.url.pdfCopy
        if it.url.pathExtension == "snote", fm.fileExists(atPath: side.path) { try? fm.removeItem(at: side) }
        Settings.shared.t.starred.removeAll { $0 == id || $0.hasPrefix(id + "/") }
        Settings.shared.t.locked.removeAll { $0 == id || $0.hasPrefix(id + "/") }       // (a new notebook with this name isn't locked)
        tabs.removeAll { $0 == id || $0.hasPrefix(id + "/") }
        // don't stay inside something that no longer exists
        func inside(_ x: String?) -> Bool { guard let x else { return false }; return x == id || x.hasPrefix(id + "/") }
        if inside(lastFolder) { lastFolder = it.parent }
        if inside(split) { split = nil }
        switch view {
        case .doc(let d) where inside(d): view = tabs.last.map { .doc($0) } ?? .library(it.parent)
        case .library(let f) where inside(f): view = .library(it.parent)
        default: break
        }
        scan()
    }
    func duplicate(_ id: String) {
        guard let it = items[id] else { return }
        guard !Locks.blocked(id) else { UIState.shared.say("Unlock “\(it.name)” to duplicate it"); return }
        let dest = unique(it.name + " copy", ext: ending(it.type), in: it.url.deletingLastPathComponent())
        openEditors(id).forEach { $0.flush() }          // what was just written goes into the copy
        NotebookFile.queue.sync {}      // a save still on its way goes into the copy
        guard (try? fm.copyItem(at: it.url, to: dest)) != nil else {
            try? fm.removeItem(at: dest)        // (no half of one left behind)
            UIState.shared.say("Couldn't duplicate “\(it.name)”. This iPad may be out of space."); return
        }
        // locked ones in a folder stay locked in its copy
        let nid = rel(dest), l = Settings.shared.t.locked
        let more = l.filter { $0.hasPrefix(id + "/") }.map { nid + String($0.dropFirst(id.count)) }.filter { !l.contains($0) }
        if !more.isEmpty { Settings.shared.t.locked += more }
        try? fm.removeItem(at: dest.appendingPathComponent(NotebookFile.versionsName))     // the copy starts its own history
        // a copy of a shared notebook is your own: it doesn't join the share
        if it.type == .notebook { NotebookFile.queue.async { NotebookFile.updateNow(dest) { nb in guard nb.share != nil else { return false }; nb.share = nil; nb.uid = nil; nb.tasks = nil; return true } } }
        scan()
    }
    private func remap(_ old: String, to new: String) {
        Locks.moved(old, to: new)
        ShareStore.shared.moved(old, to: new)
        Recorder.shared.moved(old, to: new)
        tabs = tabs.map { $0 == old ? new : $0.hasPrefix(old + "/") ? new + $0.dropFirst(old.count) : $0 }
        if case .doc(let d) = view, d == old || d.hasPrefix(old + "/") { view = .doc(new + d.dropFirst(old.count)) }
        if case .library(let f) = view, let f, f == old || f.hasPrefix(old + "/") { view = .library(new + f.dropFirst(old.count)) }
        if let d = lastDoc, d == old || d.hasPrefix(old + "/") { lastDoc = new + d.dropFirst(old.count) }
        if let f = lastFolder, f == old || f.hasPrefix(old + "/") { lastFolder = new + f.dropFirst(old.count) }
        if let f = split, f == old || f.hasPrefix(old + "/") { split = new + f.dropFirst(old.count) }
        collapsed = Set(collapsed.map { $0 == old ? new : $0.hasPrefix(old + "/") ? new + $0.dropFirst(old.count) : $0 })
        let st = Settings.shared.t.starred
        let ns = st.map { $0 == old ? new : $0.hasPrefix(old + "/") ? new + String($0.dropFirst(old.count)) : $0 }
        if ns != st { Settings.shared.t.starred = ns }
        let tp = Settings.shared.t.templates, nt = tp.map { $0 == old ? new : $0.hasPrefix(old + "/") ? new + String($0.dropFirst(old.count)) : $0 }
        if nt != tp { Settings.shared.t.templates = nt }
        NotificationCenter.default.post(name: .snMoved, object: nil, userInfo: ["from": old, "to": new])
    }

    // MARK: templates
    func isTemplate(_ id: String) -> Bool { Settings.shared.t.templates.contains(id) }
    func toggleTemplate(_ id: String) { if isTemplate(id) { Settings.shared.t.templates.removeAll { $0 == id } } else { Settings.shared.t.templates.append(id) } }
    /// A new notebook that starts as a copy of another: its pages, without its history, recordings or comments.
    func newFrom(_ id: String, _ name: String, in pid: String?) -> String? {
        guard let it = items[id], it.type == .notebook || it.type == .pdf, !Locks.blocked(id) else { return nil }
        let u = unique(name, ext: "snote", in: dir(for: pid))
        openEditors(id).forEach { $0.flush() }
        NotebookFile.queue.sync {}      // a save still on its way goes into the copy
        guard (try? fm.copyItem(at: it.url, to: u)) != nil else { try? fm.removeItem(at: u); return nil }
        for f in [NotebookFile.versionsName, "audio"] { try? fm.removeItem(at: u.appendingPathComponent(f)) }
        let old = it.name, shown = u.deletingPathExtension().lastPathComponent
        // opening it waits for this
        NotebookFile.queue.async { NotebookFile.updateNow(u) { nb in
            nb.share = nil; nb.uid = nil; nb.tasks = nil; nb.audio = nil; nb.chat = []; nb.comments = []; nb.named = true
            _ = Starter.renamed(&nb, from: old, to: shown); return true
        } }
        scan(); return rel(u)
    }
    /// A new notebook from a starter.
    func newNotebook(_ name: String, in pid: String?, _ k: Starter, paper: String?, size: PaperSize? = nil, count: Int? = nil, cover: String? = nil) -> String? {
        let u = unique(name, ext: "snote", in: dir(for: pid))
        let size = size ?? PaperSize.all.first { $0.id == Settings.shared.t.lastSize }
        let nb = k.make(name: name, paper: paper ?? folderPaper(pid) ?? Settings.shared.t.lastPaper, h: size?.h ?? Double(Ink.PH), booklet: size?.booklet ?? false, count: count ?? k.count ?? 1, cover: cover)
        do { try NotebookFile.create(at: u, nb); scan(); return rel(u) } catch { noRoom(); return nil }
    }

    // MARK: stars
    func isStarred(_ id: String) -> Bool { Settings.shared.t.starred.contains(id) }
    func toggleStar(_ id: String) {
        var s = Settings.shared.t.starred
        if let i = s.firstIndex(of: id) { s.remove(at: i) } else { s.append(id) }
        Settings.shared.t.starred = s; rev += 1
    }

    // MARK: recently deleted (a hidden folder; things can come back)
    struct Trashed: Identifiable, Codable, Hashable {
        var id: String               // file name inside .Trash
        var name: String
        var parent: String?          // where it came from
        var deleted: Date
        var kind: String             // folder | group | notebook | pdf | link
        var locks: [String]? = nil   // what in it was locked and starred ("" is the thing itself): comes back with it
        var stars: [String]? = nil
    }
    var trashDir: URL { root.appendingPathComponent(".Trash", isDirectory: true) }
    private var trashIndexURL: URL { trashDir.appendingPathComponent("index.json") }
    func trashed() -> [Trashed] {
        let l = (try? Data(contentsOf: trashIndexURL)).flatMap { try? JSONDecoder.sn.decode([Trashed].self, from: $0) } ?? []
        return l.filter { fm.fileExists(atPath: trashDir.appendingPathComponent($0.id).path) }.sorted { $0.deleted > $1.deleted }
    }
    private func saveTrash(_ l: [Trashed]) {
        try? fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder.sn.encode(l) { try? d.write(to: trashIndexURL, options: .atomic) }
    }
    /// Moves to Recently Deleted (kept 30 days). Returns the entry so it can be undone.
    @discardableResult
    func trash(_ id: String) -> Trashed? {
        guard let it = items[id] else { return nil }
        try? fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let last = it.url.lastPathComponent, ext = ending(it.type)
        let fname = UID.make() + (FileNames.bytes(last) > 235 ? ext.map { "." + $0 } ?? "" : "-" + last)      // (a file name is 255 bytes at most)
        let dest = trashDir.appendingPathComponent(fname)
        // recording for it: the sound goes in first (the microphone stayed on, with nowhere to stop it)
        if let r = Recorder.shared.item, r == id || r.hasPrefix(id + "/") { Recorder.shared.stop() }
        release(id); retire(id)       // open editors save first, then stop writing
        guard (try? fm.moveItem(at: it.url, to: dest)) != nil else { return nil }
        followed(it.url, dest); ShareStore.shared.moved(id, to: rel(dest)); Recorder.shared.moved(id, to: rel(dest))
        moveCopy(it.url, dest)
        var l = trashed()
        func under(_ l: [String]) -> [String]? { let m = l.filter { $0 == id || $0.hasPrefix(id + "/") }.map { String($0.dropFirst(id.count)) }; return m.isEmpty ? nil : m }
        let entry = Trashed(id: fname, name: it.name, parent: it.parent, deleted: Date(), kind: it.type.rawValue, locks: under(Settings.shared.t.locked), stars: under(Settings.shared.t.starred))
        l.append(entry)
        saveTrash(l)
        Settings.shared.t.starred.removeAll { $0 == id || $0.hasPrefix(id + "/") }
        delete(id)   // drops tabs / views pointing at it (the file is already gone) and rescans
        return entry
    }
    /// Delete straight away (it's in Recently Deleted), with Undo in the banner.
    func trashWithUndo(_ ids: [String]) {
        let done = ids.compactMap { trash($0) }
        guard !done.isEmpty else { return }
        UIState.shared.say(done.count == 1 ? "Deleted “\(done[0].name)”" : "Deleted \(done.count) items", action: ("Undo", { [weak self] in for t in done.reversed() { self?.restore(t) } }))      // (a folder before what was taken out of it)
    }
    func restore(_ t: Trashed) {
        let src = trashDir.appendingPathComponent(t.id)
        let parentURL = t.parent.flatMap { items[$0]?.url } ?? root
        let dest = unique(t.name, ext: ItemType(rawValue: t.kind).flatMap { ending($0) }, in: parentURL)
        NotebookFile.queue.sync {}
        guard (try? fm.moveItem(at: src, to: dest)) != nil else { return }
        let id = rel(dest)
        followed(src, dest); ShareStore.shared.moved(rel(src), to: id); Recorder.shared.moved(rel(src), to: id)
        moveCopy(src, dest)
        let locks = (t.locks ?? []).map { id + $0 }.filter { !Settings.shared.t.locked.contains($0) }, stars = (t.stars ?? []).map { id + $0 }.filter { !isStarred($0) }
        if !locks.isEmpty { Settings.shared.t.locked += locks }
        if !stars.isEmpty { Settings.shared.t.starred += stars }
        saveTrash(trashed().filter { $0.id != t.id }); scan()
        // one that's still encrypted with no lock to open it by (its locked folder is gone): it gets its own
        if Vault.key == nil {
            let lost = allDocs.filter { ($0.id == id || $0.id.hasPrefix(id + "/")) && !Locks.isLocked($0.id) && Vault.isSealed($0.url) }.map(\.id)
            if !lost.isEmpty { Settings.shared.t.locked += lost }
        }
    }
    func purge(_ t: Trashed) {
        let src = trashDir.appendingPathComponent(t.id)
        try? fm.removeItem(at: src)
        if src.pathExtension == "snote" { try? fm.removeItem(at: src.pdfCopy) }
        saveTrash(trashed().filter { $0.id != t.id }); rev += 1
    }
    func emptyTrash() { for t in trashed() { purge(t) } }
    /// Things deleted more than 30 days ago go for good.
    func cleanTrash() { for t in trashed() where t.deleted < Date().addingTimeInterval(-30 * 86400) { purge(t) } }

    // MARK: navigation + tabs (same rules as the prototype)
    func go(_ v: ViewState) {
        if case .library(let f) = view { lastFolder = f }
        // opening the notebook that's on the right moves it to the left
        if case .doc(let d) = v, d == split { split = nil }
        if case .doc(let old) = view, v != view, let it = items[old] { DocEvents.left(it) }
        view = v; query = ""
    }
    /// Back to the notebook that was on screen when the app closed. Not one that's locked, and not straight after
    /// a launch that didn't get past reopening it (a notebook that stops the app must not do it every time).
    func resume() {
        let d = UserDefaults.standard, stuck = d.bool(forKey: Self.resumingKey)
        d.removeObject(forKey: Self.resumingKey)
        if stuck { d.removeObject(forKey: Self.openKey); return }
        guard Settings.shared.t.resume, view == .library(nil), d.string(forKey: "SNSnap") == nil,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let id = d.string(forKey: Self.openKey), let it = items[id], it.type == .notebook || it.type == .pdf, !Locks.blocked(id) else { return }
        d.set(true, forKey: Self.resumingKey)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { d.removeObject(forKey: Self.resumingKey) }
        openDoc(id)
    }
    /// The app went to the background by itself: the notebook that was reopened is fine.
    func resumed() { UserDefaults.standard.removeObject(forKey: Self.resumingKey) }
    /// Open notebooks for the library's row: the one you were just in first, the rest in tab order.
    var openDocs: [Item] {
        let l = tabs.compactMap { items[$0] }
        guard let i = l.firstIndex(where: { $0.id == lastDoc }) else { return l }
        return [l[i]] + l[..<i] + l[(i + 1)...]
    }
    func addTab(_ id: String) {
        guard !tabs.contains(id) else { return }
        let p = items[id]?.parent.flatMap { items[$0] }
        if let p, p.type == .group, let idx = tabs.lastIndex(where: { items[$0]?.parent == p.id }) { tabs.insert(id, at: idx + 1) } else { tabs.append(id) }
    }
    func openDoc(_ id: String) { addTab(id); go(.doc(id)) }
    func openGroup(_ gid: String) {
        var ks = kids(gid).filter { $0.isDoc }
        if ks.isEmpty, let nid = newNotebook("My work", in: gid, paper: nil) { ks = kids(gid).filter { $0.isDoc }; _ = nid }
        let order = ks.filter { $0.type == .notebook }.sorted { $0.created < $1.created } + ks.filter { $0.type != .notebook }.sorted { $0.created < $1.created }
        order.forEach { addTab($0.id) }
        collapsed.remove(gid)
        if let nb = ks.filter({ $0.type == .notebook }).sorted(by: { $0.modified > $1.modified }).first ?? order.first { go(.doc(nb.id)) }
    }
    func openAny(_ id: String) {
        guard let it = items[id] else { return }
        switch it.type {
        case .folder: go(.library(id))
        case .group: openGroup(id)
        case .link: if let s = it.link, let u = URL(string: s) { addTab(id); UIApplication.shared.open(u) }
        default: openDoc(id)
        }
    }
    func closeTab(_ id: String) {
        guard let i = tabs.firstIndex(of: id) else { return }
        tabs.remove(at: i)
        if split == id { split = nil }
        if case .doc(let cur) = view, cur == id {
            if tabs.isEmpty { go(.library(lastFolder)) } else { go(.doc(tabs[min(i, tabs.count - 1)])) }
        }
    }

    // MARK: first launch, same sample items as the prototype
    private func seedIfNeeded() {
        let flag = "sn.seeded.v2"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        let existing = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        guard existing.filter({ !$0.hasPrefix(".") }).isEmpty else { return }
        scan()
        let f = newFolder("Physics 1", in: nil, meta: FolderMeta(type: "folder", color: "orange", symbol: "atom"))
        let g = newFolder("Lab 4 — Projectile motion", in: f, meta: FolderMeta(type: "group"))
        newNotebook("Lab write-up", in: g, paper: "eng")
        newLink("Lab 4 assignment page", url: "https://en.wikipedia.org/wiki/Projectile_motion", note: "Background reading for the intro section.", in: g)
        newNotebook("Lecture notes", in: f, paper: "lined")
        newFolder("Calculus", in: nil, meta: FolderMeta(type: "folder", color: "green", symbol: "fx"))
        newNotebook("Scratch", in: nil, paper: "eng")
    }
}

/// Hooks for when a document is left (indexing, auto-naming, PDF copy).
@MainActor
enum DocEvents {
    static var onLeave: ((Item) -> Void)?
    static func left(_ it: Item) { onLeave?(it) }
}

extension Date {
    var ago: String {
        let d = Date().timeIntervalSince(self)
        if d < 60 { return "just now" }
        if d < 3600 { return "\(Int(d / 60))m ago" }
        if d < 86400 { return "\(Int(d / 3600))h ago" }
        if d < 604800 { return "\(Int(d / 86400))d ago" }
        return formatted(.dateTime.month(.abbreviated).day())
    }
}
func plural(_ n: Int, _ w: String) -> String { "\(n) \(w)\(n == 1 ? "" : "s")" }
