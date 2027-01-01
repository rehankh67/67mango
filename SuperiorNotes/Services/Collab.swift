import Foundation
import CryptoKit
import UIKit
import UserNotifications

// MARK: - who you are (no accounts: a device, a name and a colour)

enum Me {
    static var id: String {
        if let v = UserDefaults.standard.string(forKey: "collab.me"), v.count >= 10 { return v }
        let v = Seal.rnd(16); UserDefaults.standard.set(v, forKey: "collab.me"); return v
    }
    static var name: String? {
        get { UserDefaults.standard.string(forKey: "collab.name") }
        set { UserDefaults.standard.set(newValue, forKey: "collab.name") }
    }
    static var color: String {
        get { UserDefaults.standard.string(forKey: "collab.color") ?? "#007aff" }
        set { UserDefaults.standard.set(newValue, forKey: "collab.color") }
    }
    static let colors = ["#ff2d55", "#ff9500", "#34c759", "#00c7be", "#007aff", "#5856d6", "#af52de", "#a2845e"]
}

// MARK: - sealing (AES-GCM; the key only travels in links' #fragments)

enum Seal {
    static func rnd(_ n: Int) -> String {
        var b = [UInt8](repeating: 0, count: n)
        _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
        return Data(b).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func newKey() -> String { rnd(32) }
    static func key(_ s: String) -> SymmetricKey? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let d = Data(base64Encoded: b), d.count == 32 else { return nil }
        return SymmetricKey(data: d)
    }
    static func seal(_ d: Data, _ k: SymmetricKey) -> Data? { try? AES.GCM.seal(d, using: k).combined }
    static func open(_ d: Data, _ k: SymmetricKey) -> Data? { (try? AES.GCM.SealedBox(combined: d)).flatMap { try? AES.GCM.open($0, using: k) } }
}

// MARK: - what's shared (kept on this iPad only)

struct ShareRec: Codable, Equatable {
    var room: String
    var kind: String                    // n: a notebook, f: a folder
    var role: String                    // owner | edit | view
    var token: String                   // the token this iPad joins with
    var edit: String? = nil, view: String? = nil     // the owner's links
    var key: String
    var lastSeq = 0
    var item: String? = nil             // library id of the notebook / folder here
    var name: String
    var seen: Date = Date()             // when you last looked (for "what changed")
    var rooms: [String]? = nil          // a folder: its notebooks' rooms
}

@MainActor
final class ShareStore: ObservableObject {
    static let shared = ShareStore()
    @Published private(set) var recs: [String: ShareRec] = [:]
    private var url: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("shares.json") }
    init() {
        if let d = try? Data(contentsOf: url), let r = try? JSONDecoder().decode([String: ShareRec].self, from: d) { recs = r }
    }
    func put(_ r: ShareRec) { recs[r.room] = r; save() }
    func remove(_ room: String) { recs[room] = nil; save() }
    func rec(_ room: String?) -> ShareRec? { room.flatMap { recs[$0] } }
    func update(_ room: String, _ f: (inout ShareRec) -> Void) { guard var r = recs[room] else { return }; f(&r); if r != recs[room] { recs[room] = r; save() } }
    /// A notebook or folder moved or was renamed: its share follows.
    func moved(_ old: String, to new: String) {
        var any = false
        for (k, r) in recs { if let i = r.item, i == old || i.hasPrefix(old + "/") { recs[k]?.item = new + i.dropFirst(old.count); any = true } }
        if any { save() }
    }
    /// Shared (a notebook or a folder) — for the library's badge.
    func isShared(_ itemID: String) -> Bool { recs.values.contains { $0.item == itemID } }
    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(recs) { try? d.write(to: url, options: [.atomic, .completeFileProtection]) }
    }
}

// MARK: - the wire

enum CollabWire {
    static let base = URL(string: "https://superior-notes-mcp.rehan0kh.workers.dev")!
    static func link(_ r: ShareRec, view: Bool) -> URL? {
        guard let t = view ? r.view : (r.edit ?? r.token) else { return nil }
        let kind = view ? "v" : r.kind == "f" ? "f" : "j"
        return URL(string: "\(base.absoluteString)/\(kind)/\(r.room)~\(t)#\(r.key)")
    }
}

/// One page's change: ink and objects added (or replaced, same id) and removed.
struct PageDelta: Codable, Equatable {
    var p: String
    var aS: [Stroke]? = nil, dS: [String]? = nil
    var aO: [PageObject]? = nil, dO: [String]? = nil
    var isEmpty: Bool { (aS ?? []).isEmpty && (dS ?? []).isEmpty && (aO ?? []).isEmpty && (dO ?? []).isEmpty }
}
/// The same, with what was removed kept whole: what your own Undo needs to take it back.
struct UndoDelta {
    var p: String
    var added: [Stroke] = [], removed: [Stroke] = [], addedO: [PageObject] = [], removedO: [PageObject] = []
    var inverted: UndoDelta { UndoDelta(p: p, added: removed, removed: added, addedO: removedO, removedO: addedO) }
    var wire: PageDelta {
        let aid = Set(added.map(\.id)), oid = Set(addedO.map(\.id))
        return PageDelta(p: p, aS: added.isEmpty ? nil : added, dS: removed.map(\.id).filter { !aid.contains($0) }.nilIfEmpty,
                         aO: addedO.isEmpty ? nil : addedO, dO: removedO.map(\.id).filter { !oid.contains($0) }.nilIfEmpty)
    }
}
extension Array { var nilIfEmpty: [Element]? { isEmpty ? nil : self } }

struct PageProps: Codable, Equatable { var h: Double?, bs: Double?, paper: String?, nm: String?, pdf: Int?, bk: Bool? }
extension PageProps {
    init(_ p: Page) { self.init(h: p.h, bs: p.bs, paper: p.paper, nm: p.nm, pdf: p.pdf, bk: p.bk) }
    static func of(_ l: [Page]) -> [String: PageProps] { Dictionary(l.map { ($0.id, PageProps($0)) }, uniquingKeysWith: { a, _ in a }) }
}
struct Structure: Codable {
    var order: [String]; var props: [String: PageProps]; var add: [Page]?
    var cut: [String]? = nil            // pages this change removed (older app versions don't say)
    /// The page list after someone's change. Pages they didn't know about yet stay, after the page they followed: taking
    /// their list as it was deleted a page added at the same moment, with everything on it. Two added in the same place
    /// come in the order of their ids, so every iPad ends up with the same list.
    func merged(with pages: [Page]) -> [Page] {
        let have = Dictionary(pages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), new = Dictionary((add ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out = order.compactMap { id -> Page? in
            guard var p = have[id] ?? new[id] else { return nil }
            if let pr = props[id] { p.h = pr.h; p.bs = pr.bs; p.paper = pr.paper; p.nm = pr.nm; p.pdf = pr.pdf; p.bk = pr.bk }
            return p
        }
        guard let cut else { return out }
        let gone = Set(cut), listed = Set(order)
        for (k, p) in pages.enumerated() where !listed.contains(p.id) && !gone.contains(p.id) {
            var at = pages[..<k].last { q in out.contains { $0.id == q.id } }.flatMap { q in out.firstIndex { $0.id == q.id } }.map { $0 + 1 } ?? 0
            while at < out.count, have[out[at].id] == nil, out[at].id < p.id { at += 1 }
            out.insert(p, at: at)
        }
        return out
    }
}
/// What changed in a list: items added or edited, and the ids of those removed. (The whole list used to be sent, so two
/// people commenting at the same moment, or one of them offline, wiped each other's comments.)
struct ListDelta<T: Codable & Equatable & Identifiable>: Codable, Equatable where T.ID == String {
    var put: [T]? = nil, cut: [String]? = nil
    init?(_ old: [T], _ new: [T]) {
        let was = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), ids = Set(new.map(\.id))
        put = new.filter { was[$0.id] != $0 }.nilIfEmpty
        cut = old.map(\.id).filter { !ids.contains($0) }.nilIfEmpty
        if put == nil && cut == nil { return nil }
    }
    /// Changes every item that was put in.
    mutating func edit(_ f: (inout T) -> Void) {
        guard var l = put else { return }
        for k in l.indices { f(&l[k]) }
        put = l
    }
    func applied(to l: [T]) -> [T] {
        let gone = Set(cut ?? []), new = Dictionary((put ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        var seen = Set<String>()
        let kept = l.compactMap { x -> T? in if let n = new[x.id] { seen.insert(x.id); return n }; return gone.contains(x.id) ? nil : x }
        return kept + (put ?? []).filter { seen.insert($0.id).inserted }
    }
}
struct MetaOp: Codable, Equatable {
    // whole lists: what app versions before the lists below read
    var comments: [Comment]? = nil, index: [IndexEntry]? = nil, frames: [BoardFrame]? = nil, tasks: [TaskItem]? = nil, timer: Double? = nil
    var v: Int? = nil                   // 2: the changes are below, use those
    var dc: ListDelta<Comment>? = nil, di: ListDelta<IndexEntry>? = nil, df: ListDelta<BoardFrame>? = nil, dt: ListDelta<TaskItem>? = nil
    var tm: Bool? = nil                 // the timer was started or stopped
    /// This (the notes as they are now), with what changed since `old`.
    func changes(since old: MetaOp) -> MetaOp {
        var m = self
        m.v = 2
        m.dc = ListDelta(old.comments ?? [], comments ?? []); m.di = ListDelta(old.index ?? [], index ?? [])
        m.df = ListDelta(old.frames ?? [], frames ?? []); m.dt = ListDelta(old.tasks ?? [], tasks ?? [])
        m.tm = old.timer != timer ? true : nil
        return m
    }
    /// Someone else's changes put into these notes.
    func with(_ m: MetaOp) -> MetaOp {
        var o = self
        if let d = m.dc { o.comments = d.applied(to: comments ?? []) }
        if let d = m.di { o.index = d.applied(to: index ?? []) }
        if let d = m.df { o.frames = d.applied(to: frames ?? []) }
        if let d = m.dt { o.tasks = d.applied(to: tasks ?? []) }
        if m.tm == true { o.timer = m.timer }
        return o
    }
}
/// One change sent to a room: page changes, the page list, or notes about the notebook.
struct CollabOp: Codable {
    var by: String
    var k: String                       // d | s | m
    var d: [PageDelta]? = nil
    var s: Structure? = nil
    var m: MetaOp? = nil
}
extension CollabOp {
    /// The same change in pieces small enough for the server (it takes up to 900 KB at a time; a big paste or a PDF's
    /// worth of written pages is more). Every piece stands on its own, and older app versions read them too.
    static let limit = 300_000
    static func size(_ s: Stroke) -> Int { 260 + s.pts.count * 8 + (s.raw?.count ?? 0) * 8 + (s.geo?.data?.count ?? 0) * 18 }
    static func size(_ o: PageObject) -> Int { 400 + (o.text?.utf8.count ?? 0) + (o.src?.utf8.count ?? 0) + (o.sheet.map { $0.cells.reduce(0) { $0 + $1.count * 60 } } ?? 0) }
    func pieces(_ max: Int = CollabOp.limit) -> [CollabOp] {
        func total(_ p: PageDelta) -> Int { (p.aS ?? []).reduce(0) { $0 + Self.size($1) } + (p.aO ?? []).reduce(0) { $0 + Self.size($1) } + ((p.dS?.count ?? 0) + (p.dO?.count ?? 0)) * 16 }
        func cutUp(_ ds: [PageDelta]) -> [CollabOp] {
            var out: [CollabOp] = [], cur: [PageDelta] = [], n = 0
            func flush() { if !cur.isEmpty { out.append(CollabOp(by: by, k: "d", d: cur)); cur = []; n = 0 } }
            for d in ds {
                if n + total(d) <= max { cur.append(d); n += total(d); continue }
                flush()
                var x = PageDelta(p: d.p, dS: d.dS, dO: d.dO), m = 0
                func next() { if !x.isEmpty { out.append(CollabOp(by: by, k: "d", d: [x])) }; x = PageDelta(p: d.p); m = 0 }
                for s in d.aS ?? [] { if m > 0, m + Self.size(s) > max { next() }; x.aS = (x.aS ?? []) + [s]; m += Self.size(s) }
                for o in d.aO ?? [] { if m > 0, m + Self.size(o) > max { next() }; x.aO = (x.aO ?? []) + [o]; m += Self.size(o) }
                next()
            }
            flush()
            return out
        }
        if k == "d", let d, d.reduce(0, { $0 + total($1) }) > max { return cutUp(d) }
        if k == "s", var s, let add = s.add {
            let ds = add.map { PageDelta(p: $0.id, aS: $0.strokes.nilIfEmpty, aO: $0.images.nilIfEmpty) }.filter { !$0.isEmpty }
            guard ds.reduce(0, { $0 + total($1) }) > max else { return [self] }
            // the pages first, empty, then what's on them
            s.add = add.map { var p = $0; p.strokes = []; p.images = []; return p }
            return [CollabOp(by: by, k: "s", s: s)] + cutUp(ds)
        }
        return [self]
    }
}
struct Presence: Codable, Equatable {
    var by: String, n: String, c: String
    var page: String? = nil, x: Double? = nil, y: Double? = nil
    var vx: Double? = nil, vy: Double? = nil, vz: Double? = nil      // what they're looking at (page units, zoom)
    var present: Bool? = nil
    var t: Double = Date().timeIntervalSince1970
}
struct LiveInk: Codable { var by: String; var page: String; var s: Stroke? }
struct Member: Codable, Equatable, Identifiable { var d: String; var n: String; var c: String; var role: String; var online: Bool? = nil; var id: String { d } }
/// A folder share: its notebooks, each a room of its own.
struct FolderManifest: Codable { var name: String; var books: [Book]
    struct Book: Codable, Equatable { var room: String; var token: String; var key: String; var name: String } }
struct Activity: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var by: String, name: String, color: String, text: String
    var page: Int? = nil, box: [Double]? = nil
    var at: Date
}

// MARK: - a live connection to one room

@MainActor
final class CollabClient: ObservableObject {
    let room: String
    private(set) var key: SymmetricKey
    weak var editor: EditorController?
    @Published var connected = false
    @Published var syncing = true
    @Published var members: [Member] = []
    @Published var presence: [String: Presence] = [:]
    @Published var activity: [Activity] = []
    @Published var role = "edit"
    private var task: URLSessionWebSocketTask?
    private var pending: [[String: String]] = []      // ops waiting to go (kept on disk: nothing is lost offline)
    private var backoff = 1.0
    private var closed = false
    private var lastPres = 0.0, lastLive = 0.0
    private var opsSinceSnap = 0
    /// The last change this notebook has (in memory). `ShareRec.lastSeq` follows only once the notebook is saved: noted
    /// before that, a crash in between lost other people's ink for good (the server thought this iPad had it).
    private(set) var seq = 0
    private var waiting: [[String: Any]]?            // changes that arrive while catching up, in order
    private var pinger: Timer?
    private var heard = Date()

    var rec: ShareRec? { ShareStore.shared.rec(room) }
    init?(room: String) {
        guard let r = ShareStore.shared.rec(room), let k = Seal.key(r.key) else { return nil }
        self.room = room; key = k; role = r.role; seq = r.lastSeq
        pending = (try? JSONDecoder().decode([[String: String]].self, from: Data(contentsOf: pendingURL))) ?? []
        activity = (try? JSONDecoder().decode([Activity].self, from: Data(contentsOf: activityURL))) ?? []
    }
    private var dir: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("collab", isDirectory: true) }
    private var pendingURL: URL { dir.appendingPathComponent("\(room).pending.json") }
    private var activityURL: URL { dir.appendingPathComponent("\(room).activity.json") }
    private func savePending() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(pending).write(to: pendingURL, options: .atomic)
    }
    var unseen: Int { let s = rec?.seen ?? .distantPast; return activity.filter { $0.at > s }.count }
    func markSeen() { ShareStore.shared.update(room) { $0.seen = Date() }; objectWillChange.send() }

    // MARK: connection
    func connect() {
        guard !closed, task == nil, let r = rec else { return }
        var c = URLComponents(url: CollabWire.base.appendingPathComponent("room/\(room)/ws"), resolvingAgainstBaseURL: false)!
        c.scheme = "wss"
        c.queryItems = [.init(name: "t", value: r.token), .init(name: "d", value: Me.id), .init(name: "n", value: Me.name ?? "Someone"),
                        .init(name: "c", value: Me.color), .init(name: "s", value: String(seq)), .init(name: "v", value: "2")]
        guard let u = c.url else { return }
        syncing = true
        let t = URLSession.shared.webSocketTask(with: u)
        t.maximumMessageSize = 32 << 20      // catching up can be a big message (over 1 MB it failed, and tried again forever)
        task = t; waiting = []; t.resume()
        receive(t)
        // a link that went quiet can look open but be dead: connect again if nothing comes back for over a minute
        heard = Date(); pinger?.invalidate()
        pinger = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let t = self.task else { return }
                if Date().timeIntervalSince(self.heard) > 70 { t.cancel(with: .goingAway, reason: nil); self.dropped(); return }
                t.send(.string(#"{"t":"ping"}"#)) { _ in }
            }
        }
    }
    func close() {
        closed = true
        pinger?.invalidate(); pinger = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil; connected = false
        if opsSinceSnap > 0 { Task { await uploadSnapshot() } }
    }
    private func dropped() {
        task = nil; connected = false
        pinger?.invalidate(); pinger = nil
        guard !closed else { return }
        let wait = backoff; backoff = min(30, backoff * 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.connect() }
    }
    private func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.task === t else { return }
                switch result {
                case .failure:
                    let code = t.closeCode.rawValue, http = (t.response as? HTTPURLResponse)?.statusCode
                    if self.role != "owner", [4003, 4004, 4005].contains(code) { self.ended(code) }
                    else if self.role != "owner", http == 403 { self.dropped(); Task { await self.checkEnded() } }
                    else { self.dropped() }
                case .success(let m):
                    self.heard = Date()
                    if case .string(let s) = m, let d = s.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { self.handle(j) }
                    self.receive(t)
                }
            }
        }
    }
    /// Refused at the door. Ending throws away the key, so the room itself has to say so: a 403 can come from anything
    /// between here and there (a school's network, the server's host).
    private func checkEnded() async {
        guard let r = rec, let u = URL(string: "room/\(room)/info?d=\(Me.id)", relativeTo: CollabWire.base) else { return }
        var q = URLRequest(url: u); q.setValue(r.token, forHTTPHeaderField: "x-token"); q.timeoutInterval = 30
        guard let (d, a) = try? await URLSession.shared.data(for: q), (a as? HTTPURLResponse)?.statusCode == 403, !closed else { return }
        let why = String(data: d, encoding: .utf8) ?? ""
        if why.hasPrefix("The owner removed you") { ended(4004) } else if why.hasPrefix("This share link") { ended(4003) }
    }
    /// You were removed, or sharing was turned off: stop trying. Your copy stays, as an ordinary notebook.
    private func ended(_ code: Int) {
        close()
        let e = editor
        ShareStore.shared.remove(room)
        if let e, e.nb.share == room { e.nb.share = nil; e.detachCollab(); e.changed() }
        UIState.shared.say(code == 4004 ? "You were removed from this shared notebook. Your copy stays here." : "Sharing was turned off. Your copy stays here.")
    }
    private func sendRaw(_ j: [String: Any]) {
        guard let t = task, let d = try? JSONSerialization.data(withJSONObject: j), let s = String(data: d, encoding: .utf8) else { return }
        t.send(.string(s)) { [weak self] e in if e != nil { DispatchQueue.main.async { if let self, self.task === t { self.dropped() } } } }      // (an old link's failure isn't this one's)
    }
    private func handle(_ j: [String: Any]) {
        switch j["t"] as? String {
        case "hello":
            connected = true
            role = j["role"] as? String ?? role
            members = ((j["members"] as? [[String: Any]]) ?? []).compactMap(Self.member)
            let ops = (j["ops"] as? [[String: Any]]) ?? []
            let link = task
            Task {
                // fallen too far behind the room's history: start again from its latest full copy
                let behind = (j["snap"] as? Int ?? 0) > 0, got = behind ? await self.catchUpFromSnapshot() : true
                guard self.task === link else { return }       // reconnected meanwhile: that link catches up
                // without it there'd be a hole in the notebook that is never asked for again: start over
                guard got else { link?.cancel(with: .goingAway, reason: nil); self.dropped(); return }
                self.backoff = 1
                for o in ops { self.apply(o, live: false) }
                // what came in meanwhile goes on top, in order
                let w = self.waiting ?? []; self.waiting = nil
                for o in w { self.apply(o, live: o["late"] as? Bool != true) }
                // your own changes that haven't gone out go back on top: the full copy doesn't have them, and the room
                // never sends your own changes back to you
                self.splitPending()
                if behind || !ops.isEmpty || !w.isEmpty { self.putBackPending() }
                self.syncing = false
                for p in self.pending { self.sendRaw(p) }
            }
        case "ack":
            if let id = j["id"] as? String { pending.removeAll { $0["id"] == id }; savePending() }
            if let seq = j["seq"] as? Int { bump(seq) }
        case "nack":
            // too big for the server, or you can only view: it would be sent again forever
            if let id = j["id"] as? String, pending.contains(where: { $0["id"] == id }) {
                pending.removeAll { $0["id"] == id }; savePending()
                if j["why"] as? String == "big" { UIState.shared.say("One change is too big to share. It's still in your copy.") }
            }
        case "op": if waiting != nil { waiting?.append(j) } else { apply(j, live: j["late"] as? Bool != true) }
        case "pres":
            guard let b = j["body"] as? String, let p: Presence = open(b) else { return }
            presence[p.by] = p
            editor?.remotePresence(p)
        case "live":
            guard let b = j["body"] as? String, let l: LiveInk = open(b) else { return }
            editor?.remoteLive(l, color: presence[l.by]?.c ?? member(l.by)?.c ?? "#007aff", name: presence[l.by]?.n ?? member(l.by)?.n ?? "")
        case "join":
            if let m = Self.member(j) { members.removeAll { $0.d == m.d }; var x = m; x.online = true; members.append(x) }
        case "leave":
            if let d = j["d"] as? String { if let k = members.firstIndex(where: { $0.d == d }) { members[k].online = false }; presence[d] = nil; editor?.remoteLive(LiveInk(by: d, page: "", s: nil), color: "", name: "") }
        case "token":
            if let w = j["which"] as? String, let t = j["token"] as? String { ShareStore.shared.update(room) { if w == "edit" { $0.edit = t } else { $0.view = t } } }
        default: break
        }
    }
    static func member(_ j: [String: Any]) -> Member? {
        guard let d = j["d"] as? String else { return nil }
        return Member(d: d, n: j["n"] as? String ?? "Someone", c: j["c"] as? String ?? "#007aff", role: j["role"] as? String ?? "edit", online: j["online"] as? Bool)
    }
    func member(_ d: String) -> Member? { members.first { $0.d == d } }
    private func bump(_ n: Int) { if n > seq { seq = n } }
    /// The notebook is saved with every change up to `n` in it.
    func saved(_ n: Int) { if n > (rec?.lastSeq ?? 0) { ShareStore.shared.update(room) { $0.lastSeq = n } } }
    private func apply(_ j: [String: Any], live: Bool) {
        if let seq = j["seq"] as? Int { bump(seq) }
        guard let b = j["body"] as? String, let op: CollabOp = open(b) else { return }
        let from = j["from"] as? String ?? op.by
        guard from != Me.id || !live else { return }
        let at = (j["at"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        editor?.applyRemote(op, at: at, quiet: !live)
        // everyone else gets their page list first and then yours: the same here, so the order comes out the same
        if op.k == "s", from != Me.id { for p in pending { if let b = p["body"], let mine: CollabOp = open(b), mine.k == "s" { editor?.applyRemote(mine, at: at, quiet: true) } } }
        opsSinceSnap += 1
        if opsSinceSnap >= 150, role != "view" { opsSinceSnap = 0; Task { await uploadSnapshot() } }
    }
    func note(_ a: Activity) {
        if a.by == Me.id || activity.contains(where: { $0.at == a.at && $0.by == a.by && $0.text == a.text }) { return }      // caught up on twice
        activity.insert(a, at: 0)
        if activity.count > 120 { activity.removeLast(activity.count - 120) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(activity).write(to: activityURL, options: .atomic)
    }

    // MARK: sending
    func send(_ op: CollabOp) {
        guard role != "view" else { return }
        for o in op.pieces() {
            guard let body = seal(o) else { continue }
            let m: [String: String] = ["t": "op", "id": UUID().uuidString, "body": body]
            pending.append(m)
            opsSinceSnap += 1
            if connected, !syncing { sendRaw(m) }      // (still catching up: they go when that's done)
        }
        savePending()
    }
    private func putBackPending() {
        for p in pending { if let b = p["body"], let op: CollabOp = open(b) { editor?.applyRemote(op, at: Date(), quiet: true) } }
    }
    /// Changes kept from before that are too big for the server: in pieces now.
    private func splitPending() {
        guard pending.contains(where: { ($0["body"]?.utf8.count ?? 0) > 800_000 }) else { return }
        pending = pending.flatMap { p -> [[String: String]] in
            guard let b = p["body"], b.utf8.count > 800_000, let op: CollabOp = open(b) else { return [p] }
            return op.pieces().compactMap { o in seal(o).map { ["t": "op", "id": UUID().uuidString, "body": $0] } }
        }
        savePending()
    }
    func sendPresence(_ p: Presence, force: Bool = false) {
        let now = CACurrentMediaTime()
        guard connected, force || now - lastPres > 0.2, let body = seal(p) else { return }
        lastPres = now
        sendRaw(["t": "pres", "body": body])
    }
    func sendLive(_ l: LiveInk, force: Bool = false) {
        let now = CACurrentMediaTime()
        guard connected, role != "view", force || now - lastLive > 0.12, let body = seal(l) else { return }
        lastLive = now
        sendRaw(["t": "live", "body": body])
    }
    func admin(_ j: [String: Any]) { sendRaw(j) }
    private func seal<T: Encodable>(_ v: T) -> String? { (try? JSONEncoder().encode(v)).flatMap { Seal.seal($0, key) }?.base64EncodedString() }
    private func open<T: Decodable>(_ s: String) -> T? { Data(base64Encoded: s).flatMap { Seal.open($0, key) }.flatMap { try? JSONDecoder().decode(T.self, from: $0) } }

    // MARK: full copies and files
    func uploadSnapshot() async {
        guard let r = rec, role != "view", let e = editor else { return }
        e.flush()
        let at = seq
        guard let d = try? JSONEncoder().encode(e.sharedCopy()), let sealed = Seal.seal(d, key) else { return }
        _ = await Self.http("PUT", "room/\(room)/snap?seq=\(at)", token: r.token, body: sealed)
    }
    /// False when it couldn't be fetched (or a newer one replaced it half-way through).
    func catchUpFromSnapshot() async -> Bool {
        guard let r = rec, let (d, h) = await Self.http("GET", "room/\(room)/snap", token: r.token), let o = Seal.open(d, key),
              let nb = try? JSONDecoder().decode(Notebook.self, from: o), let e = editor else { return false }
        await e.replaceShared(nb)
        bump(Int(h.value(forHTTPHeaderField: "X-Seq") ?? "0") ?? 0)
        return true
    }
    /// A picture or PDF for the room: sealed, in parts of up to a megabyte.
    static func putBlob(room: String, token: String, key: SymmetricKey, name: String, data: Data) async -> Bool {
        guard let sealed = Seal.seal(data, key) else { return false }
        let P = 1_000_000, n = max(1, (sealed.count + P - 1) / P)
        for i in 0..<n {
            let part = sealed.subdata(in: i * P..<min(sealed.count, (i + 1) * P))
            guard await http("PUT", "room/\(room)/blob/\(name)?p=\(i)&n=\(n)", token: token, body: part) != nil else { return false }
        }
        return true
    }
    static func getBlob(room: String, token: String, key: SymmetricKey, name: String) async -> Data? {
        guard let (first, resp) = await http("GET", "room/\(room)/blob/\(name)?p=0", token: token) else { return nil }
        let n = Int(resp.value(forHTTPHeaderField: "X-Parts") ?? "1") ?? 1
        var all = first
        if n > 1 { for i in 1..<n { guard let (d, _) = await http("GET", "room/\(room)/blob/\(name)?p=\(i)", token: token) else { return nil }; all.append(d) } }
        return Seal.open(all, key)
    }
    @discardableResult
    static func http(_ method: String, _ path: String, token: String?, body: Data? = nil) async -> (Data, HTTPURLResponse)? {
        guard let u = URL(string: path, relativeTo: CollabWire.base) else { return nil }
        var q = URLRequest(url: u); q.httpMethod = method; q.httpBody = body; q.timeoutInterval = 60
        if let token { q.setValue(token, forHTTPHeaderField: "x-token") }
        guard let (d, r) = try? await URLSession.shared.data(for: q), let h = r as? HTTPURLResponse, (200..<300).contains(h.statusCode) else { return nil }
        return (d, h)
    }

    // MARK: notifications (mentions, someone stuck)
    static func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent(); c.title = title; c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
