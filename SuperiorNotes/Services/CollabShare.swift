import Foundation
import CryptoKit
import UIKit

/// Starting a share (notebook or folder), and joining one from a link.
@MainActor
enum CollabShare {
    struct Fail: Error { let why: String }

    /// Shares the open notebook: makes its room, puts a sealed copy and its pictures there, and connects.
    static func share(_ ed: EditorController) async throws -> ShareRec {
        if let r = ShareStore.shared.rec(ed.nb.share) { return r }
        guard !Vault.isSealed(ed.pkg) else { throw Fail(why: "Locked notebooks can't be shared. Unlock it first.") }
        if Me.name == nil { throw Fail(why: "name") }
        ed.flush()
        if ed.nb.isBoard { ed.roomyForSharing() }
        guard let (d, _) = await CollabClient.http("POST", "room/new", token: nil, body: Data("{}".utf8)),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: String], let room = j["room"], let owner = j["owner"] else {
            throw Fail(why: "Couldn't reach the sharing server. Check the internet connection.")
        }
        let keyS = Seal.newKey()
        guard let key = Seal.key(keyS) else { throw Fail(why: "Couldn't make a key") }
        if ed.nb.uid == nil { ed.nb.uid = Seal.rnd(12) }
        ed.nb.share = room
        ed.nb.title = Library.shared.items[ed.itemID]?.name
        let rec = ShareRec(room: room, kind: "n", role: "owner", token: owner, edit: j["edit"], view: j["view"], key: keyS, item: ed.itemID,
                           name: Library.shared.items[ed.itemID]?.name ?? "Notebook")
        ShareStore.shared.put(rec)
        // a picture that didn't go up: not shared after all (trying again gave a link to an empty room)
        do { try await uploadFiles(pkg: ed.pkg, room: room, token: owner, key: key) } catch { ShareStore.shared.remove(room); ed.nb.share = nil; throw error }
        guard let snap = try? JSONEncoder().encode(ed.sharedCopy()), let sealed = Seal.seal(snap, key),
              await CollabClient.http("PUT", "room/\(room)/snap?seq=0", token: owner, body: sealed) != nil else {
            ShareStore.shared.remove(room); ed.nb.share = nil
            throw Fail(why: "Couldn't upload the notebook. Try again.")
        }
        ed.changed(); ed.saveNow()
        ed.attachCollab()
        return rec
    }
    /// Pictures and the PDF a notebook shows, sealed, into its room.
    static func uploadFiles(pkg: URL, room: String, token: String, key: SymmetricKey) async throws {
        let fm = FileManager.default
        let imgs = pkg.appendingPathComponent("images", isDirectory: true)
        var files: [(String, URL)] = ((try? fm.contentsOfDirectory(at: imgs, includingPropertiesForKeys: nil)) ?? []).map { ($0.lastPathComponent, $0) }
        let pdf = pkg.appendingPathComponent("source.pdf")
        if fm.fileExists(atPath: pdf.path) { files.append(("source.pdf", pdf)) }
        for (n, u) in files {
            guard let d = try? Data(contentsOf: u) else { continue }
            guard await CollabClient.putBlob(room: room, token: token, key: key, name: n, data: d) else { throw Fail(why: "Couldn't upload \(n). Try again.") }
        }
    }

    /// Shares a folder: each notebook in it gets shared, and the folder's room lists them.
    static func shareFolder(_ folderID: String, editorFor: (String) -> EditorController?) async throws -> ShareRec {
        let lib = Library.shared
        guard let f = lib.items[folderID] else { throw Fail(why: "Folder not found") }
        if Me.name == nil { throw Fail(why: "name") }
        var books: [FolderManifest.Book] = []
        for it in lib.items.values where it.parent == folderID && it.type == .notebook {
            let open = UIState.shared.editors.allObjects.first { $0.itemID == it.id && !$0.gone }
            guard let ed = open ?? editorFor(it.id) else { continue }
            let r = try await share(ed)
            books.append(.init(room: r.room, token: r.edit ?? r.token, key: r.key, name: it.name))
            if open == nil { ed.detachCollab(); ed.flush() }
        }
        guard let (d, _) = await CollabClient.http("POST", "room/new", token: nil, body: Data("{}".utf8)),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: String], let room = j["room"], let owner = j["owner"] else { throw Fail(why: "Couldn't reach the sharing server.") }
        let keyS = Seal.newKey(); guard let key = Seal.key(keyS) else { throw Fail(why: "Couldn't make a key") }
        let rec = ShareRec(room: room, kind: "f", role: "owner", token: owner, edit: j["edit"], view: j["view"], key: keyS, item: folderID, name: f.name, rooms: books.map(\.room))
        ShareStore.shared.put(rec)
        try await putManifest(rec, FolderManifest(name: f.name, books: books), key: key)
        return rec
    }
    static func putManifest(_ r: ShareRec, _ m: FolderManifest, key: SymmetricKey) async throws {
        guard let d = try? JSONEncoder().encode(m), let s = Seal.seal(d, key), await CollabClient.http("PUT", "room/\(r.room)/snap?seq=0", token: r.token, body: s) != nil else {
            throw Fail(why: "Couldn't save the folder's list. Try again.")
        }
    }

    // MARK: joining
    struct Invite: Identifiable { var kind: String; var room: String; var token: String; var key: String; var id: String { room } }
    static func invite(_ url: URL) -> Invite? {
        guard url.scheme == "superiornotes", url.host == "join", let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func v(_ n: String) -> String? { q.first { $0.name == n }?.value }
        guard let r = v("r"), let t = v("t"), let x = v("x"), Seal.key(x) != nil else { return nil }
        return Invite(kind: v("k") ?? "j", room: r, token: t, key: x)
    }
    /// Brings a shared notebook (or folder) into the library and opens it. Returns its library id.
    @discardableResult
    static func join(_ inv: Invite, progress: @escaping (Double) -> Void) async throws -> String {
        if let r = ShareStore.shared.rec(inv.room), let id = r.item, Library.shared.items[id] != nil { return id }    // already here
        guard let key = Seal.key(inv.key) else { throw Fail(why: "That link isn't complete.") }
        guard let (info, _) = await CollabClient.http("GET", "room/\(inv.room)/info", token: inv.token),
              let ij = try? JSONSerialization.jsonObject(with: info) as? [String: Any], let role = ij["role"] as? String else {
            throw Fail(why: "That share link has been turned off, or there's no internet connection.")
        }
        progress(0.15)
        guard let (snap, sr) = await CollabClient.http("GET", "room/\(inv.room)/snap", token: inv.token), let open = Seal.open(snap, key) else {
            throw Fail(why: "Couldn't download it. Try again.")
        }
        let seq = Int(sr.value(forHTTPHeaderField: "X-Seq") ?? "0") ?? 0
        progress(0.35)
        if inv.kind == "f" {
            guard let m = try? JSONDecoder().decode(FolderManifest.self, from: open) else { throw Fail(why: "That folder link isn't right.") }
            let fid = Library.shared.newFolder(m.name, in: nil, meta: FolderMeta())
            ShareStore.shared.put(ShareRec(room: inv.room, kind: "f", role: role, token: inv.token, key: inv.key, item: fid, name: m.name, rooms: m.books.map(\.room)))
            for (k, b) in m.books.enumerated() {
                _ = try? await joinNotebook(Invite(kind: "j", room: b.room, token: b.token, key: b.key), in: fid, role: role == "view" ? "view" : nil) { p in progress(0.35 + 0.65 * (Double(k) + p) / Double(max(1, m.books.count))) }
            }
            progress(1)
            return fid
        }
        guard let nb = try? JSONDecoder().decode(Notebook.self, from: open) else { throw Fail(why: "That share couldn't be read.") }
        return try await place(nb, inv: inv, role: role, key: key, in: sharedFolder(), seq: seq) { p in progress(0.35 + 0.65 * p) }
    }
    static func joinNotebook(_ inv: Invite, in folder: String?, role: String?, progress: @escaping (Double) -> Void) async throws -> String {
        guard let key = Seal.key(inv.key), let (snap, sr) = await CollabClient.http("GET", "room/\(inv.room)/snap", token: inv.token),
              let open = Seal.open(snap, key), let nb = try? JSONDecoder().decode(Notebook.self, from: open) else { throw Fail(why: "Couldn't download a notebook.") }
        let seq = Int(sr.value(forHTTPHeaderField: "X-Seq") ?? "0") ?? 0
        var r = role ?? "edit"
        if role == nil, let (info, _) = await CollabClient.http("GET", "room/\(inv.room)/info", token: inv.token), let ij = try? JSONSerialization.jsonObject(with: info) as? [String: Any] { r = ij["role"] as? String ?? r }
        return try await place(nb, inv: inv, role: r, key: key, in: folder, seq: seq, progress: progress)
    }
    /// Writes the downloaded notebook (and its pictures and PDF) into the library.
    static func place(_ nb0: Notebook, inv: Invite, role: String, key: SymmetricKey, in folder: String?, seq: Int = 0, progress: @escaping (Double) -> Void) async throws -> String {
        let lib = Library.shared
        var nb = nb0; nb.share = inv.room
        let u = lib.unique(nb.title ?? "Shared notebook", ext: "snote", in: lib.dir(for: folder))
        try NotebookFile.create(at: u, nb)
        // pictures and the PDF
        let names = Set(nb.pages.flatMap { $0.images.compactMap(\.blob) })
        let imgs = u.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: imgs, withIntermediateDirectories: true)
        var k = 0.0
        for n in names {
            if let d = await CollabClient.getBlob(room: inv.room, token: inv.token, key: key, name: n) { try? d.write(to: imgs.appendingPathComponent(n), options: .atomic) }
            k += 1; progress(k / Double(names.count + 1))
        }
        if nb.isPDF || nb.pages.contains(where: { $0.pdf != nil }), let d = await CollabClient.getBlob(room: inv.room, token: inv.token, key: key, name: "source.pdf") {
            try? d.write(to: u.appendingPathComponent("source.pdf"), options: .atomic)
        }
        progress(1)
        lib.scan()
        guard let id = lib.items.values.first(where: { $0.url.standardizedFileURL == u.standardizedFileURL })?.id else { throw Fail(why: "Couldn't save it here.") }
        ShareStore.shared.put(ShareRec(room: inv.room, kind: "n", role: role, token: inv.token, key: inv.key, lastSeq: seq, item: id, name: lib.items[id]?.name ?? "Shared notebook"))
        return id
    }
    /// Shared notebooks you join go in a "Shared with me" folder.
    static func sharedFolder() -> String {
        let lib = Library.shared
        if let f = lib.items.values.first(where: { $0.type == .folder && $0.parent == nil && $0.name == "Shared with me" }) { return f.id }
        return lib.newFolder("Shared with me", in: nil, meta: FolderMeta(symbol: "person.2.fill"))
    }

    /// Folders you joined: notebooks added to them since come in too (when the app comes back to the front).
    /// `only`: just this folder (when you open it). Shows the library's thin loading bar while it runs.
    @MainActor static func refreshFolders(only: String? = nil) async {
        let todo = ShareStore.shared.recs.values.filter { $0.kind == "f" && $0.role != "owner" && (only == nil || $0.item == only) }
        guard !todo.isEmpty, !UIState.shared.updatingShared else { return }
        UIState.shared.updatingShared = true
        defer { UIState.shared.updatingShared = false }
        for r in todo {
            guard let key = Seal.key(r.key), let (snap, _) = await CollabClient.http("GET", "room/\(r.room)/snap", token: r.token),
                  let o = Seal.open(snap, key), let m = try? JSONDecoder().decode(FolderManifest.self, from: o) else { continue }
            for b in m.books where ShareStore.shared.rec(b.room) == nil {
                _ = try? await joinNotebook(Invite(kind: "j", room: b.room, token: b.token, key: b.key), in: r.item, role: r.role == "view" ? "view" : nil) { _ in }
            }
            ShareStore.shared.update(r.room) { $0.rooms = m.books.map(\.room) }
        }
    }
    /// Stops sharing (owner): everyone's link stops working; your copy stays.
    static func stop(_ ed: EditorController?, room: String) {
        if let c = ed?.collab, c.room == room { c.admin(["t": "close"]); ed?.detachCollab() }
        else if let r = ShareStore.shared.rec(room) {
            // not open: tell the room once through a short connection
            Task {
                var c = URLComponents(url: CollabWire.base.appendingPathComponent("room/\(room)/ws"), resolvingAgainstBaseURL: false)!
                c.scheme = "wss"; c.queryItems = [.init(name: "t", value: r.token), .init(name: "d", value: Me.id)]
                if let u = c.url { let t = URLSession.shared.webSocketTask(with: u); t.resume(); try? await t.send(.string("{\"t\":\"close\"}")); try? await Task.sleep(for: .seconds(1)); t.cancel() }
            }
        }
        if let ed, ed.nb.share == room { ed.nb.share = nil; ed.changed() }
        ShareStore.shared.remove(room)
    }
}

extension EditorController {
    /// A shared whiteboard doesn't grow (everyone's ink would have to move together), so it gets plenty of room
    /// first: at least 24 screens wide, 18 tall, with what's there in the middle at the same size on screen.
    func roomyForSharing() {
        guard nb.isBoard else { return }
        let before = nb.pages, meta = (nb.index, nb.comments), fr = nb.frames
        var any = false
        for i in nb.pages.indices {
            let u = max(1, nb.pages[i].bs ?? 1)
            guard u < 24 else { continue }
            let f = u / 24, W = Double(Ink.PW), H = nb.pages[i].height
            let G = 32 / 24.0
            let dx = (W * (1 - f) / 2 / G).rounded(.down) * G, newH = W * 18 / 24, dy = (max(0, newH - H * f) / 2 / G).rounded(.down) * G
            let mv: (Double, Double) -> (Double, Double) = { (x, y) in (x * f + dx, y * f + dy) }
            nb.pages[i].strokes = Plots.sized(nb.pages[i].strokes.map { Geo.xf($0, mv, sc: f, scaleWidth: true) }, unit: 24)
            nb.pages[i].images = nb.pages[i].images.map { Geo.xf($0, mv, sc: f) }
            nb.pages[i].h = max(newH, H * f + dy * 2); nb.pages[i].bs = 24
            nb.comments = nb.comments.map { var c = $0; if c.page == i { c.y = c.y * f + dy; if let b = c.box, b.count == 4 { let a = mv(b[0], b[1]), e = mv(b[2], b[3]); c.box = [a.0, a.1, e.0, e.1] } }; return c }
            nb.index = nb.index.map { var e = $0; if e.page == i { e.y = e.y * f + dy; if let b = e.box, b.count == 4 { let a = mv(b[0], b[1]), z = mv(b[2], b[3]); e.box = [a.0, a.1, z.0, z.1] } }; return e }
            nb.frames = nb.frames?.map { var x = $0; guard (x.page ?? 0) == i else { return x }; let a = mv(x.x, x.y); x.x = a.0; x.y = a.1; x.w *= f; return x }
            any = true
        }
        guard any else { return }
        pushStructural(before, "Room to share", meta: meta, frames: .some(fr))
        canvas?.rebuild(); canvas?.showBoard()
    }
}
