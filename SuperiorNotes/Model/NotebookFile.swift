import UIKit
import PDFKit

/// Reads and writes `.snote` packages: notebook.json, meta.json, thumb.png, source.pdf, images/.
///
/// Never losing work:
///  - a save writes the new version beside the old one and swaps it in, keeping the previous version as
///    notebook.bak.json, so a crash mid-save can't leave a half-written notebook
///  - if notebook.json can't be read, the backup opens instead; if neither can, the notebook is marked broken
///    and nothing is ever written over it (an empty notebook used to be saved over a file that failed to load)
///  - if a few strokes can't be read, the rest open and the original file is copied aside once, untouched
///  - journal.json holds the pages changed since the last save (written every few seconds while you write),
///    and is folded back in when the notebook next opens after a crash
///  - every write goes through one queue, in order, and opening a notebook waits for it: a save still finishing
///    can't be read stale or written over (Claude writing in a closed notebook used to bypass it)
///  - versions/ keeps compressed earlier copies (every 15 minutes, thinned out as they age) to go back to
enum NotebookFile {
    /// The one queue every notebook write goes through (the editor's saves, Claude's edits, copied pages).
    static let queue = DispatchQueue(label: "notebook-save", qos: .utility)
    /// Read, change and save a notebook that isn't open, in order with every other write (waits for them).
    /// `f` returns false to save nothing. False when it couldn't be read or saved.
    @discardableResult static func update(_ u: URL, _ f: (inout Notebook) -> Bool) -> Bool { queue.sync { updateNow(u, f) } }
    /// The same, already on the queue.
    @discardableResult static func updateNow(_ u: URL, _ f: (inout Notebook) -> Bool) -> Bool {
        let r = read(u)
        guard r.state != .broken else { return false }
        var nb = r.nb
        guard f(&nb) else { return false }
        return save(nb, at: u)
    }
    /// Reads a notebook after any write still on its way.
    static func loadSettled(_ u: URL) -> Notebook { queue.sync {}; return load(u) }

    enum State { case ok, recovered, broken }
    static let mainName = "notebook.json", backupName = "notebook.bak.json", journalName = "journal.json"
    private static let lock = NSLock()
    private static var brokenSet = Set<String>()
    private static func key(_ u: URL) -> String { u.standardizedFileURL.path }
    /// This notebook's file couldn't be read: it is never saved over.
    static func isBroken(_ u: URL) -> Bool { lock.lock(); defer { lock.unlock() }; return brokenSet.contains(key(u)) }
    private static func mark(_ u: URL, broken: Bool) {
        lock.lock(); if broken { brokenSet.insert(key(u)) } else { brokenSet.remove(key(u)) }; lock.unlock()
    }

    // MARK: the last few notebooks, kept ready
    // Switching tabs read and decoded the whole notebook again every time, on the main thread: the stutter. The ones
    // you just had open stay in memory (their ink is shared with the editor's while it's open, so that costs nothing),
    // and are used only while the file on disk is still the one they came from.
    private struct Kept { var nb: Notebook; var at: Date; var used: Double }
    nonisolated(unsafe) private static var kept: [String: Kept] = [:]
    /// Notebooks whose last save failed (no room left on the iPad), exactly as they should be saved: tried again until
    /// it works, and what opens if you go back to one meanwhile.
    nonisolated(unsafe) private static var unsaved: [String: (u: URL, nb: Notebook)] = [:]
    static let saveTrouble = Notification.Name("snSaveTrouble")
    private static func stamp(_ u: URL) -> Date? { u.appendingPathComponent(mainName).changedAt }
    static func keep(_ nb: Notebook, _ u: URL) {
        guard !Vault.isSealed(u), let at = stamp(u) else { return }      // a locked notebook never stays readable in memory
        let strokes = nb.pages.reduce(0) { $0 + $1.strokes.count }
        lock.lock(); defer { lock.unlock() }
        guard strokes < 60_000 else { kept[key(u)] = nil; return }
        kept[key(u)] = Kept(nb: nb, at: at, used: ProcessInfo.processInfo.systemUptime)
        while kept.count > (Power.lite ? 1 : 3), let k = kept.min(by: { $0.value.used < $1.value.used })?.key { kept[k] = nil }
    }
    /// The copy in memory, when it's still what's on disk.
    static func ready(_ u: URL) -> Notebook? {
        lock.lock(); let k = kept[key(u)]; lock.unlock()
        guard let k, stamp(u) == k.at, !Vault.isSealed(u), !FileManager.default.fileExists(atPath: u.appendingPathComponent(journalName).path) else { return nil }
        lock.lock(); kept[key(u)]?.used = ProcessInfo.processInfo.systemUptime; lock.unlock()
        return k.nb
    }
    static func forget(_ u: URL? = nil) {
        lock.lock(); defer { lock.unlock() }
        if let u { kept[key(u)] = nil; handed[key(u)] = nil } else { kept = [:]; handed = [:] }
    }
    /// A notebook read in the background for the editor about to open it: handed over once, whatever its size. (The
    /// biggest aren't kept, so they were read a second time on the main thread.)
    nonisolated(unsafe) private static var handed: [String: (nb: Notebook, state: State, at: Date?)] = [:]
    private static func take(_ u: URL) -> (nb: Notebook, state: State)? {
        lock.lock(); let h = handed.removeValue(forKey: key(u)); lock.unlock()
        guard let h, h.at == stamp(u) else { return nil }
        return (h.nb, h.state)
    }
    /// The package was renamed or moved: what's kept in memory follows it.
    static func moved(_ from: URL, _ to: URL) {
        lock.lock(); defer { lock.unlock() }
        let a = key(from), b = key(to)
        for (k, v) in kept where k == a || k.hasPrefix(a + "/") { kept[k] = nil; kept[b + k.dropFirst(a.count)] = v }
        for (k, v) in unsaved where k == a || k.hasPrefix(a + "/") {
            unsaved[k] = nil
            let n = b + k.dropFirst(a.count); unsaved[n] = (URL(fileURLWithPath: n, isDirectory: true), v.nb)
        }
    }
    /// Opens without making you wait: it's in memory, or small. (Otherwise it's read in the background first.)
    static func quick(_ u: URL) -> Bool {
        if ready(u) != nil { return true }
        let n = ((try? FileManager.default.attributesOfItem(atPath: u.appendingPathComponent(mainName).path))?[.size] as? Int) ?? 0
        return n < 1_200_000
    }
    /// Reads a notebook into memory (off the main thread), so opening it is instant.
    static func preload(_ u: URL) {
        queue.sync {}
        guard ready(u) == nil else { return }
        let r = read(u)
        guard r.state != .broken else { return }
        if r.state == .ok { keep(r.nb, u) }
        if ready(u) == nil { lock.lock(); handed = [key(u): (r.nb, r.state, stamp(u))]; lock.unlock() }
    }
    static var troubled: Int { lock.lock(); defer { lock.unlock() }; return unsaved.count }
    static func isUnsaved(_ u: URL) -> Bool { lock.lock(); defer { lock.unlock() }; return unsaved[key(u)] != nil }
    /// An editor's save (on the queue): when it can't be written, the notebook is held in memory and tried again.
    @discardableResult static func saveOrHold(_ nb: Notebook, at u: URL) -> Bool {
        if save(nb, at: u) { return true }
        guard !isBroken(u) else { return false }
        lock.lock(); let first = unsaved.isEmpty; unsaved[key(u)] = (u, nb); lock.unlock()
        NotificationCenter.default.post(name: saveTrouble, object: u)
        if first { retrySoon() }
        return false
    }
    private static func retrySoon() { queue.asyncAfter(deadline: .now() + 15) { retryUnsaved() } }
    /// Tries the failed saves again (on the queue).
    static func retryUnsaved() {
        lock.lock(); let l = Array(unsaved.values); lock.unlock()
        for x in l {
            if !FileManager.default.fileExists(atPath: x.u.path) { lock.lock(); unsaved[key(x.u)] = nil; lock.unlock(); continue }
            save(x.nb, at: x.u)
        }
        if troubled > 0 { retrySoon() } else if !l.isEmpty { NotificationCenter.default.post(name: saveTrouble, object: nil) }
    }

    /// (notebook, whether anything in it couldn't be read)
    private static func decode(_ d: Data) -> (Notebook, Bool)? {
        let t = Thread.current.threadDictionary
        t["sn.loss"] = 0
        defer { t["sn.loss"] = nil }
        guard let nb = try? JSONDecoder.sn.decode(Notebook.self, from: d) else { return nil }
        return (nb, ((t["sn.loss"] as? Int) ?? 0) > 0)
    }
    /// A copy of a file that couldn't be fully read, kept once, next to it, so nothing in it is lost for good.
    private static func keepAside(_ f: URL, in u: URL) {
        let fm = FileManager.default
        let name = "notebook.unreadable-\(Int(Date().timeIntervalSince1970)).json"
        if ((try? fm.contentsOfDirectory(atPath: u.path)) ?? []).contains(where: { $0.hasPrefix("notebook.unreadable-") }) { return }
        try? fm.copyItem(at: f, to: u.appendingPathComponent(name))
    }

    static func read(_ u: URL) -> (nb: Notebook, state: State) {
        // a save that couldn't be written yet is newer than the file
        lock.lock(); let held = unsaved[key(u)]?.nb; lock.unlock()
        if let held { return (held, .ok) }
        if let nb = ready(u) { mark(u, broken: false); return (nb, .ok) }
        if let h = take(u) { return h }
        let et = Energy.begin(); defer { Energy.end("Reading notebook file", et) }
        let fm = FileManager.default
        let mainURL = u.appendingPathComponent(mainName), bakURL = u.appendingPathComponent(backupName)
        var nb: Notebook, state = State.ok
        let sealed = Vault.isSealed(u)
        if let d = try? Data(contentsOf: mainURL), let r = decode(Vault.open(d, sealed: sealed)) {
            nb = r.0
            if r.1 { keepAside(mainURL, in: u) }
        } else if let d = try? Data(contentsOf: bakURL), let r = decode(Vault.open(d, sealed: sealed)) {
            nb = r.0; state = .recovered
            if fm.fileExists(atPath: mainURL.path) { keepAside(mainURL, in: u) }
        } else {
            // nothing readable (damaged, or still in iCloud): open empty, and never save over it
            mark(u, broken: true)
            return (Notebook(), .broken)
        }
        mark(u, broken: false)
        if applyJournal(&nb, at: u) { state = .recovered }
        nb.pages = nb.pages.map { $0.compact() }
        return (nb, state)
    }
    static func load(_ u: URL) -> Notebook { read(u).nb }

    @discardableResult
    static func save(_ nb: Notebook, at u: URL) -> Bool {
        let et = Energy.begin(); defer { Energy.end("Saving", et) }
        guard !isBroken(u) else { return false }
        let fm = FileManager.default
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        let mainURL = u.appendingPathComponent(mainName), bakURL = u.appendingPathComponent(backupName)
        let tmp = u.appendingPathComponent("notebook.json.saving")
        var ok = false
        let sealed = Vault.isSealed(u)
        if sealed {
            // a locked notebook: encrypted in memory, then written in one step (never in plain, not even part-way)
            guard let d = try? JSONEncoder.sn.encode(nb), let s = Vault.seal(d) else { return false }
            if fm.fileExists(atPath: mainURL.path) { try? fm.removeItem(at: bakURL); try? fm.copyItem(at: mainURL, to: bakURL) }
            ok = (try? s.write(to: mainURL, options: .atomic)) != nil
        } else if streamingWorks, writeStreaming(nb, to: tmp) {
            if fm.fileExists(atPath: mainURL.path) {
                // the previous version becomes the backup and the new one takes its place, in one step
                try? fm.removeItem(at: bakURL)
                ok = (try? fm.replaceItemAt(mainURL, withItemAt: tmp, backupItemName: backupName, options: .withoutDeletingBackupItem)) != nil
            } else { ok = (try? fm.moveItem(at: tmp, to: mainURL)) != nil }
            if !ok { try? fm.removeItem(at: tmp) }
        }
        if !ok, !sealed, let d = try? JSONEncoder.sn.encode(nb) { ok = (try? d.write(to: mainURL, options: .atomic)) != nil }     // last resort: the old way
        guard ok else { return false }
        // everything the journal held is in the file now
        try? fm.removeItem(at: u.appendingPathComponent(journalName))
        lock.lock(); unsaved[key(u)] = nil; handed[key(u)] = nil; let had = kept[key(u)] != nil; lock.unlock()
        if had { keep(nb, u) }
        SearchText.saved(nb, at: u)
        snapshot(u, pages: nb.pages.count)
        let old = (try? Data(contentsOf: u.appendingPathComponent("meta.json"))).flatMap { try? JSONDecoder.sn.decode(DocMeta.self, from: $0) }
        let meta = DocMeta(pages: nb.pages.count, isPDF: nb.isPDF, created: old?.created ?? Date())
        if let d = try? JSONEncoder.sn.encode(meta) { try? d.write(to: u.appendingPathComponent("meta.json"), options: .atomic) }
        relieveMemory()
        return true
    }

    /// Checked once per launch on a small sample: the streamed file must read back exactly; if it ever doesn't,
    /// saves go back to writing the whole file in one go (a bad file must never replace a good one).
    private static let streamingWorks: Bool = {
        var nb = Notebook()
        var a = Page(); var st = Stroke(); st.pts = [1, 2, 0.5, 3, 4, 0.5]; a.strokes = [st]
        nb.pages = [a, Page(), Page()]
        nb.comments = [Comment(page: 1, y: 10)]
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("stream-check-\(UID.make()).json")
        defer { try? FileManager.default.removeItem(at: u) }
        guard writeStreaming(nb, to: u), let d = try? Data(contentsOf: u), let back = try? JSONDecoder.sn.decode(Notebook.self, from: d) else { return false }
        return back.pages.map(\.id) == nb.pages.map(\.id) && back.pages[0].strokes.first?.pts == st.pts && back.comments.count == 1
    }()

    /// The same JSON as encoding the whole notebook, written a page at a time, so saving a 600-page notebook
    /// never holds the whole file in memory at once (it used to build it all as one block first).
    private static func writeStreaming(_ nb: Notebook, to url: URL) -> Bool {
        var skel = nb; skel.pages = []
        let enc = JSONEncoder.sn
        guard let sd = try? enc.encode(skel), let ss = String(data: sd, encoding: .utf8), let r = ss.range(of: "\"pages\":[]") else { return false }
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let h = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? h.close() }
        do {
            try h.write(contentsOf: Data(ss[..<r.lowerBound].utf8) + Data("\"pages\":[".utf8))
            for (i, p) in nb.pages.enumerated() {
                try autoreleasepool {
                    if i > 0 { try h.write(contentsOf: Data(",".utf8)) }
                    try h.write(contentsOf: try enc.encode(p.compact()))
                }
            }
            try h.write(contentsOf: Data("]".utf8) + Data(ss[r.upperBound...].utf8))
            try h.synchronize()
        } catch { return false }
        return true
    }

    // MARK: versions — earlier copies to go back to
    /// How long versions are kept (set from the settings at launch and when changed).
    nonisolated(unsafe) static var keepDays = 30
    static let versionsName = "versions"
    struct Version: Identifiable, Hashable { let url: URL; let date: Date; let pages: Int; var id: URL { url } }
    /// Newest first. The file name holds the time (ms) and page count, so listing reads nothing.
    static func versions(_ u: URL) -> [Version] {
        let dir = u.appendingPathComponent(versionsName)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.compactMap { n -> Version? in
            guard n.hasSuffix(".lzfse") else { return nil }
            let parts = n.dropLast(6).split(separator: "-")
            guard parts.count == 2, let t = Double(parts[0]), let p = Int(parts[1]) else { return nil }
            return Version(url: dir.appendingPathComponent(n), date: Date(timeIntervalSince1970: t > 1e11 ? t / 1000 : t), pages: p)
        }.sorted { $0.date > $1.date }
    }
    /// After a save: a compressed copy of the saved file, at most every 15 minutes (or now, with `force`).
    static func snapshot(_ u: URL, pages: Int, force: Bool = false) {
        let vs = versions(u)
        if !force, let last = vs.first, Date().timeIntervalSince(last.date) < Double(Power.versionMins) * 60 { return }
        guard let d = try? Data(contentsOf: u.appendingPathComponent(mainName)),
              let z = try? (d as NSData).compressed(using: .lzfse) as Data else { return }
        let dir = u.appendingPathComponent(versionsName)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? z.write(to: dir.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))-\(pages).lzfse"), options: .atomic)     // milliseconds: two in one second don't collide
        prune(versions(u))
    }
    /// Keeps every version from the last 2 hours, then the newest of each hour for 2 days, then of each day,
    /// up to `keepDays`.
    static func prune(_ vs: [Version]) {
        let now = Date(), fm = FileManager.default
        var kept = Set<String>()
        for v in vs {
            let age = now.timeIntervalSince(v.date), t = v.date.timeIntervalSince1970
            if age > Double(max(1, keepDays)) * 86400 { try? fm.removeItem(at: v.url); continue }
            if age < 2 * 3600 { continue }
            let bucket = age < 2 * 86400 ? "h\(Int(t / 3600))" : "d\(Int(t / 86400))"
            if kept.contains(bucket) { try? fm.removeItem(at: v.url) } else { kept.insert(bucket) }
        }
    }
    static func loadVersion(_ v: Version) -> Notebook? {
        let pkg = v.url.deletingLastPathComponent().deletingLastPathComponent()
        guard let z = try? Data(contentsOf: v.url), let d = try? (z as NSData).decompressed(using: .lzfse) as Data,
              var nb = decode(Vault.open(d, sealed: Vault.isSealed(pkg)))?.0 else { return nil }
        nb.pages = nb.pages.map { $0.compact() }
        return nb
    }

    // MARK: journal — the pages changed since the last save
    struct Journal: Codable { var t: Double; var pages: [Page] }
    static func writeJournal(_ pages: [Page], at u: URL) {
        let et = Energy.begin(); defer { Energy.end("Journal (changed pages)", et) }
        guard !pages.isEmpty, !isBroken(u), let d = try? JSONEncoder.sn.encode(Journal(t: Date().timeIntervalSinceReferenceDate, pages: pages.map { $0.compact() })) else { return }
        Vault.write(d, to: u.appendingPathComponent(journalName), in: u)
        relieveMemory()
    }
    /// Puts the journal's pages back (only when it's newer than the saved file; a save removes it).
    static func applyJournal(_ nb: inout Notebook, at u: URL) -> Bool {
        let fm = FileManager.default, jURL = u.appendingPathComponent(journalName)
        guard let d = Vault.read(jURL, in: u), let j = try? JSONDecoder.sn.decode(Journal.self, from: d) else { return false }
        let saved = stamp(u)?.timeIntervalSinceReferenceDate ?? 0
        guard j.t > saved else { try? fm.removeItem(at: jURL); return false }
        var any = false
        for p in j.pages { if let i = nb.pages.firstIndex(where: { $0.id == p.id }) { nb.pages[i] = p; any = true } }
        return any
    }

    static func create(at u: URL, _ nb: Notebook) throws {
        let was = FileManager.default.fileExists(atPath: u.path)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        mark(u, broken: false)       // a new notebook where a broken one used to be
        guard save(nb, at: u) else {
            // no room left: say so now, not an empty package that opens as a damaged notebook
            if !was { try? FileManager.default.removeItem(at: u) }
            throw CocoaError(.fileWriteOutOfSpace)
        }
    }
    /// An earlier version is going back into a notebook that can't be read (on the queue): the unreadable files are kept
    /// under another name first, and then it can be saved again. False when they couldn't be kept, or it's only locked.
    static func mend(_ u: URL) -> Bool {
        guard isBroken(u) else { return true }
        guard !Vault.isSealed(u) || Vault.key != nil else { return false }
        let fm = FileManager.default, t = Int(Date().timeIntervalSince1970)
        for (k, n) in [mainName, backupName].enumerated() {
            let f = u.appendingPathComponent(n)
            guard fm.fileExists(atPath: f.path) else { continue }
            guard (try? fm.copyItem(at: f, to: u.appendingPathComponent("notebook.unreadable-\(t)\(k == 0 ? "" : "-before").json"))) != nil else { return false }
        }
        mark(u, broken: false)
        return true
    }

    static func createPDF(at u: URL, from src: URL, paper: String) throws {
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        mark(u, broken: false)
        let dest = u.appendingPathComponent("source.pdf")
        try FileManager.default.copyItem(at: src, to: dest)
        guard let doc = CGPDFDocument(dest as CFURL) else { throw CocoaError(.fileReadCorruptFile) }
        // it has a password: its pages can't be read (it came in as one empty page)
        if doc.isEncrypted, !doc.isUnlocked, !doc.unlockWithPassword("") { throw Convert.Fail.password(src.deletingPathExtension().lastPathComponent) }
        var nb = Notebook()
        nb.isPDF = true; nb.paper = paper; nb.named = true
        nb.pages = (0..<doc.numberOfPages).compactMap { i in
            guard let p = doc.page(at: i + 1) else { return nil }
            let s = PDFDraw.size(p)
            var pg = Page(); pg.pdf = i; pg.h = s.width > 0 ? Double(Ink.PW * s.height / s.width) : Double(Ink.PH)
            return pg
        }
        if nb.pages.isEmpty { nb.pages = [Page()] }
        // other apps' ink, highlights and notes, the PDF's contents and its links come along, editable
        if let pk = PDFDocument(url: dest) { PDFExtras.apply(&nb, doc: pk) }
        guard save(nb, at: u) else { throw CocoaError(.fileWriteOutOfSpace) }
        if let pk = PDFDocument(url: dest) {
            // one page at a time: a long PDF's pages (and their text) would otherwise all stay in memory
            let texts = (0..<pk.pageCount).map { i in autoreleasepool { pk.page(at: i)?.string ?? "" } }
            if let d = try? JSONEncoder.sn.encode(texts) { try? d.write(to: u.appendingPathComponent("text.json")) }
        }
    }

    static func pdf(_ u: URL) -> CGPDFDocument? {
        let p = u.appendingPathComponent("source.pdf")
        guard FileManager.default.fileExists(atPath: p.path) else { return nil }
        guard Vault.isSealed(u) else { return CGPDFDocument(p as CFURL) }
        guard let d = Vault.read(p, in: u), let prov = CGDataProvider(data: d as CFData) else { return nil }
        return CGPDFDocument(prov)
    }
    /// The PDF for PDFKit (text, outline), decrypted when the notebook is locked.
    static func pdfKit(_ u: URL) -> PDFDocument? {
        let p = u.appendingPathComponent("source.pdf")
        guard FileManager.default.fileExists(atPath: p.path) else { return nil }
        guard Vault.isSealed(u) else { return PDFDocument(url: p) }
        return Vault.read(p, in: u).flatMap { PDFDocument(data: $0) }
    }

    static func image(_ u: URL, _ name: String) -> UIImage? {
        let f = u.appendingPathComponent("images").appendingPathComponent(name)
        guard Vault.isSealed(u) else { return UIImage(contentsOfFile: f.path) }
        return Vault.read(f, in: u).flatMap { UIImage(data: $0) }
    }
    static func storeImage(_ u: URL, _ img0: UIImage) -> String? {
        // big photos are stored at a sensible size (keeps notebooks small and fast)
        let alpha: Bool = {
            guard let a = img0.cgImage?.alphaInfo else { return false }
            return ![.none, .noneSkipFirst, .noneSkipLast].contains(a)
        }()
        var img = img0
        let longest = max(img0.size.width * img0.scale, img0.size.height * img0.scale)
        if longest > 3000 {
            let k = 3000 / longest, size = CGSize(width: img0.size.width * img0.scale * k, height: img0.size.height * img0.scale * k)
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = !alpha
            img = UIGraphicsImageRenderer(size: size, format: f).image { _ in img0.draw(in: CGRect(origin: .zero, size: size)) }
        }
        let dir = u.appendingPathComponent("images")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // keep transparency: JPEG would turn see-through areas black
        let name = UID.make() + (alpha ? ".png" : ".jpg")
        guard let d = alpha ? img.pngData() : img.jpegData(compressionQuality: 0.88) else { return nil }
        guard Vault.write(d, to: dir.appendingPathComponent(name), in: u) else { return nil }
        return name
    }

    static func thumbURL(_ u: URL) -> URL { u.appendingPathComponent("thumb.png") }

    /// Renders the first page into thumb.png for library cards.
    static func writeThumb(_ nb: Notebook, at u: URL) {
        let et = Energy.begin(); defer { Energy.end("Thumbnails", et) }
        guard !nb.pages.isEmpty, !Vault.isSealed(u) else { return }       // a locked notebook has no preview
        // the page you were last on, so the library shows where you left off
        let p = nb.pages[min(max(0, LastPage.get(u)), nb.pages.count - 1)]
        let img = PageRenderer.image(page: p, nb: nb, pkg: u, width: 360)
        try? img.pngData()?.write(to: thumbURL(u), options: .atomic)
    }
}

enum PDFDraw {
    static func size(_ page: CGPDFPage) -> CGSize {
        let b = page.getBoxRect(.cropBox)
        return page.rotationAngle % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
    }
    /// Draws a PDF page filling `rect` in a top-left-origin context.
    static func draw(_ page: CGPDFPage, in rect: CGRect, ctx: CGContext) {
        let eff = size(page)
        guard eff.width > 0 else { return }
        let s = rect.width / eff.width
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: s, y: -s)
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: eff), rotate: 0, preserveAspectRatio: true))
        ctx.interpolationQuality = .high
        ctx.drawPDFPage(page)
        ctx.restoreGState()
    }
}

/// The page each notebook was last left on (by its path inside Documents, which survives app updates).
enum LastPage {
    static let key = "sn.lastPage"
    static func id(_ u: URL) -> String {
        let p = u.standardizedFileURL.path
        if let r = p.range(of: "/Documents/") { return String(p[r.upperBound...]) }
        return p
    }
    static func get(_ u: URL) -> Int { (UserDefaults.standard.dictionary(forKey: key)?[id(u)] as? Int) ?? 0 }
    static func set(_ u: URL, _ page: Int) {
        var d = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        if (d[id(u)] as? Int) == page { return }
        d[id(u)] = page; UserDefaults.standard.set(d, forKey: key)
    }
    static func move(_ from: URL, _ to: URL) {
        var d = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        let a = id(from), b = id(to)
        let l = d.filter { $0.key == a || $0.key.hasPrefix(a + "/") }      // (a folder: everything in it)
        guard !l.isEmpty else { return }
        for (k, v) in l { d[k] = nil; d[b + k.dropFirst(a.count)] = v }
        UserDefaults.standard.set(d, forKey: key)
    }
}
