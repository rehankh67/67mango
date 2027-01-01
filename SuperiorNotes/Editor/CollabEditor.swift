import SwiftUI

/// A shared notebook's editor side: what goes out when you change something, what comes in from others,
/// your own Undo, layers, presence, tasks.
extension EditorController {
    var isShared: Bool { collab != nil }

    // MARK: opening and closing
    func attachCollab() {
        guard collab == nil, let room = nb.share, let rec = ShareStore.shared.rec(room) else { return }
        // a copy of the shared notebook (duplicated with its folder, restored from a backup or a version) is your own
        if let at = rec.item, at != itemID, let it = Library.shared.items[at] {
            guard !Locks.blocked(at) else { return }                // can't tell which is which until it's unlocked
            let other = UIState.shared.editors.allObjects.first { $0.itemID == at && !$0.gone }?.nb ?? NotebookFile.loadSettled(it.url)
            if other.share == room { nb.share = nil; nb.uid = nil; nb.tasks = nil; changed(); return }
        }
        guard let c = CollabClient(room: room) else { return }
        // steps from before it was shared would put back whole pages over other people's work
        undoS = []; redoS = []; undoN = 0; redoN = 0
        c.editor = self
        collab = c
        lastMeta = metaNow
        ShareStore.shared.update(room) { $0.item = itemID }
        c.connect()
        Task { await fetchMissingBlobs() }         // pictures that didn't come down when it was joined
    }
    func detachCollab() { collab?.close(); collab = nil }

    /// What everyone else gets: no private layer, none of your own AI chat or marks.
    func sharedCopy() -> Notebook {
        var n = nb
        n.pages = nb.pages.map { var p = $0; p.strokes = p.strokes.filter { $0.pv != true && $0.ai == nil }; p.images = p.images.filter { $0.pv != true && $0.ai == nil }; return p }
        n.index = nb.sharedIndex
        n.chat = []; n.marks = []; n.draw = []; n.audio = nil       // (recordings stay on your iPad)
        return n
    }
    /// The room's full copy replaces this one (keeping your private layer).
    func replaceShared(_ fresh: Notebook) async {
        var n = fresh
        let mine = Dictionary(nb.pages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        n.pages = n.pages.map { p in
            guard let old = mine[p.id] else { return p }
            var q = p; q.strokes += old.strokes.filter { $0.pv == true }; q.images += old.images.filter { $0.pv == true }; return q
        }
        n.share = nb.share; n.uid = nb.uid; n.chat = nb.chat; n.marks = nb.marks; n.draw = nb.draw; n.audio = nb.audio
        remoteApplying = true
        nb = n; lastMeta = metaNow
        tidyIndex()          // (your private highlights' entries are only here)
        canvas?.rebuild()
        changed()
        remoteApplying = false
        await fetchMissingBlobs()
    }

    // MARK: going out
    /// What a step changed on each page (who wrote anything new gets stamped on it), sent to the room.
    func shareStep(_ befores: [(Int, [Stroke], [PageObject])]) -> [UndoDelta] {
        var out: [UndoDelta] = []
        for (i, bs, bo) in befores where i < nb.pages.count {
            let oldS = Dictionary(bs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), oldO = Dictionary(bo.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            // stamp what's new as yours
            for k in nb.pages[i].strokes.indices where oldS[nb.pages[i].strokes[k].id] == nil && nb.pages[i].strokes[k].by == nil {
                nb.pages[i].strokes[k].by = Me.id; if privateMode { nb.pages[i].strokes[k].pv = true }
            }
            for k in nb.pages[i].images.indices where oldO[nb.pages[i].images[k].id] == nil && nb.pages[i].images[k].by == nil {
                nb.pages[i].images[k].by = Me.id; if privateMode { nb.pages[i].images[k].pv = true }
            }
            let cur = nb.pages[i]
            var d = UndoDelta(p: cur.id)
            let curS = Set(cur.strokes.map(\.id)), curO = Set(cur.images.map(\.id))
            for s in cur.strokes { if let o = oldS[s.id] { if o != s { d.added.append(s); d.removed.append(o) } } else { d.added.append(s) } }
            for s in bs where !curS.contains(s.id) { d.removed.append(s) }
            for m in cur.images { if let o = oldO[m.id] { if o != m { d.addedO.append(m); d.removedO.append(o) } } else { d.addedO.append(m) } }
            for m in bo where !curO.contains(m.id) { d.removedO.append(m) }
            if !(d.added.isEmpty && d.removed.isEmpty && d.addedO.isEmpty && d.removedO.isEmpty) { out.append(d) }
        }
        let wire = out.map { shareable($0.wire) }.filter { !$0.isEmpty }
        if !wire.isEmpty { collab?.send(CollabOp(by: Me.id, k: "d", d: wire)); uploadNewBlobs(wire) }
        return out
    }
    /// Private things never leave this iPad (taking one off the private layer sends it).
    func shareable(_ d: PageDelta) -> PageDelta {
        var x = d
        // points to 0.01 of a page unit, like the app's files: less than half the size to send
        let q = 100 * max(1, (nb.pages.first { $0.id == d.p }?.bs ?? 1).rounded(.up))
        x.aS = d.aS?.filter { $0.pv != true && $0.ai == nil }.map { var s = $0; s.pts = s.pts.map { ($0 * q).rounded() / q }; return s }.nilIfEmpty
        x.aO = d.aO?.filter { $0.pv != true && $0.ai == nil }.nilIfEmpty
        return x
    }
    func shareStructure(_ before: [Page]) {
        let had = Set(before.map(\.id)), now = Set(nb.pages.map(\.id))
        let s = Structure(order: nb.pages.map(\.id),
                          props: PageProps.of(nb.pages),
                          add: sharedCopy().pages.filter { !had.contains($0.id) }.nilIfEmpty, cut: before.map(\.id).filter { !now.contains($0) })
        collab?.send(CollabOp(by: Me.id, k: "s", s: s))
        uploadNewBlobs((s.add ?? []).map { PageDelta(p: $0.id, aO: $0.images) })
        shareMetaSoon()
    }
    var metaNow: MetaOp { MetaOp(comments: nb.comments, index: nb.index, frames: nb.frames, tasks: nb.tasks, timer: nb.timer) }
    /// Comments, bookmarks, frames, tasks and the timer go out a moment after they change.
    func shareMetaSoon() {
        metaWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.collab != nil else { return }
            var m = self.metaNow
            m.index = self.nb.sharedIndex        // (not what's filed on your private layer)
            guard m != self.lastMeta else { return }
            var op = m.changes(since: self.lastMeta ?? MetaOp())
            // which page, not only its number: someone may have added one before it
            op.dc?.edit { $0.pid = self.nb.pages[safe: $0.page]?.id }
            op.di?.edit { $0.pid = self.nb.pages[safe: $0.page]?.id }
            self.lastMeta = m
            self.collab?.send(CollabOp(by: Me.id, k: "m", m: op))
        }
        metaWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }
    /// Pictures added in a change: their files go up so others can see them.
    func uploadNewBlobs(_ ds: [PageDelta]) {
        guard let c = collab, let r = c.rec else { return }
        let names = Set(ds.flatMap { $0.aO ?? [] }.compactMap(\.blob))
        guard !names.isEmpty else { return }
        let dir = pkg.appendingPathComponent("images", isDirectory: true), key = c.key
        Task.detached {
            for n in names {
                guard let d = try? Data(contentsOf: dir.appendingPathComponent(n)) else { continue }
                _ = await CollabClient.putBlob(room: r.room, token: r.token, key: key, name: n, data: d)
            }
        }
    }
    /// Files others added that aren't here yet.
    func fetchMissingBlobs() async {
        guard let c = collab, let r = c.rec else { return }
        let dir = pkg.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let names = Set(nb.pages.flatMap { $0.images.compactMap(\.blob) }).filter { !FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
        var got = false
        for n in names {
            for attempt in 0..<3 {
                if let d = await CollabClient.getBlob(room: r.room, token: r.token, key: c.key, name: n) { try? d.write(to: dir.appendingPathComponent(n), options: .atomic); got = true; break }
                try? await Task.sleep(for: .seconds(Double(attempt + 1) * 2))
            }
        }
        if got { ImageCache.clear(); for i in nb.pages.indices where nb.pages[i].images.contains(where: { $0.blob.map(names.contains) ?? false }) { canvas?.refresh(i) } }
    }

    // MARK: coming in
    func applyRemote(_ op: CollabOp, at: Date, quiet: Bool) {
        remoteApplying = true
        defer { remoteApplying = false }
        let who = collab?.member(op.by), name = who?.n ?? collab?.presence[op.by]?.n ?? "Someone", color = who?.c ?? collab?.presence[op.by]?.c ?? "#007aff"
        switch op.k {
        case "d":
            var touchedPages: [Int] = [], needBlobs = false
            for d in op.d ?? [] {
                guard let i = nb.pages.firstIndex(where: { $0.id == d.p }) else { continue }
                let dropS = Set((d.dS ?? []) + (d.aS ?? []).map(\.id)), dropO = Set((d.dO ?? []) + (d.aO ?? []).map(\.id))
                var p = nb.pages[i]
                // replaced things keep their place in the stacking order; new ones go on top
                let addS = Dictionary((d.aS ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, b in b }), addO = Dictionary((d.aO ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
                var seenS = Set<String>(), seenO = Set<String>()
                p.strokes = p.strokes.compactMap { s in if let n = addS[s.id] { seenS.insert(s.id); return n }; return dropS.contains(s.id) ? nil : s } + (d.aS ?? []).filter { !seenS.contains($0.id) }
                p.images = p.images.compactMap { o in if let n = addO[o.id] { seenO.insert(o.id); return n }; return dropO.contains(o.id) ? nil : o } + (d.aO ?? []).filter { !seenO.contains($0.id) }
                nb.pages[i] = p
                touchedPages.append(i)
                if (d.aO ?? []).contains(where: { $0.blob != nil }) { needBlobs = true }
                if let s = sel, s.page == i, !s.strokes.isDisjoint(with: dropS) || !s.objects.isDisjoint(with: dropO) { sel = nil }
                if let sh = shp, sh.page == i, dropS.contains(sh.id), addS[sh.id] == nil { shp = nil; eqOpen = false }
                // outline what's new until you've seen it, and say so in the activity list
                let added = (d.aS ?? []) as [Stroke], addedO = (d.aO ?? []) as [PageObject]
                if !added.isEmpty || !addedO.isEmpty {
                    let b = Geo.bounds(added, addedO)
                    if b.allSatisfy(\.isFinite), !quiet { newInk[d.p, default: []].append((color, b)) }
                    collab?.note(Activity(by: op.by, name: name, color: color, text: "\(name) wrote on page \(i + 1)", page: i, box: b, at: at))
                } else if !(d.dS ?? []).isEmpty || !(d.dO ?? []).isEmpty {
                    collab?.note(Activity(by: op.by, name: name, color: color, text: "\(name) erased on page \(i + 1)", page: i, at: at))
                }
            }
            syncPlotsTouched(touchedPages)
            for i in Set(touchedPages) { canvas?.refresh(i) }
            canvas?.refreshNewInk()
            remoteLive(LiveInk(by: op.by, page: "", s: nil), color: "", name: "")
            if needBlobs { Task { await fetchMissingBlobs() } }
            touched(touchedPages)       // only pages changed: the quick journal holds them, no need to rewrite the whole notebook
        case "s":
            guard let s = op.s else { break }
            let before = nb.pages.count, was = nb.pages.map(\.id), shown = nb.pages[safe: curPage]
            nb.pages = s.merged(with: nb.pages)
            notesFollow(was)
            if nb.pages.isEmpty { nb.pages = [Page()] }
            curPage = min(curPage, nb.pages.count - 1)
            sel = nil; shp = nil
            if nb.isBoard { boardBack(shown) } else { canvas?.rebuild() }
            if nb.pages.count != before { collab?.note(Activity(by: op.by, name: name, color: color, text: nb.pages.count > before ? "\(name) added pages" : "\(name) removed pages", at: at)) }
        case "m":
            guard var m = op.m else { break }
            func here(_ pid: String?, _ n: Int) -> Int { pid.flatMap { p in nb.pages.firstIndex { $0.id == p } } ?? n }
            m.dc?.edit { $0.page = here($0.pid, $0.page); $0.pid = nil }
            m.di?.edit { $0.page = here($0.pid, $0.page); $0.pid = nil }
            let oldComments = nb.comments, oldTasks = nb.tasks ?? []
            if m.v == 2 {
                // only what they changed; something of yours that hasn't gone out yet still will
                let n = metaNow.with(m)
                nb.comments = n.comments ?? []; nb.index = n.index ?? []; nb.frames = n.frames; nb.tasks = n.tasks; nb.timer = n.timer
                lastMeta = lastMeta?.with(m) ?? metaNow
            } else {
                if let v = m.comments { nb.comments = v }
                if let v = m.index { nb.index = v }
                if let v = m.frames { nb.frames = v }
                nb.tasks = m.tasks
                nb.timer = m.timer
                lastMeta = metaNow
            }
            canvas?.refreshPins(); canvas?.showFrames()
            // someone mentioned you, or got stuck
            let me = (Me.name ?? "").lowercased()
            for c in nb.comments where !oldComments.contains(c) {
                collab?.note(Activity(by: op.by, name: name, color: color, text: "\(name) commented on page \(c.page + 1)", page: c.page, box: c.box, at: at))
                if !me.isEmpty, c.text.lowercased().contains("@" + me), !quiet { CollabClient.notify("\(name) mentioned you", c.text) }
            }
            for t in nb.tasks ?? [] where t.status == "stuck" && oldTasks.first(where: { $0.id == t.id })?.status != "stuck" && t.who != Me.id {
                if !quiet { CollabClient.notify("\(collab?.member(t.who ?? "")?.n ?? name) is stuck", t.title) }
                collab?.note(Activity(by: op.by, name: name, color: color, text: "Stuck on \(t.title)", page: t.page, at: at))
            }
        default: break
        }
        changed()
    }
    /// Comments and bookmarks (and what was last sent of them) stay with their pages after the page list changed.
    private func notesFollow(_ was: [String]) {
        nb.comments = withPages(nb.comments, \.page, was); nb.index = withPages(nb.index, \.page, was)
        nb.marks = withPages(nb.marks, \.page, was); nb.draw = withPages(nb.draw, \.page, was)
        pagesMoved(was)
        if let m = lastMeta { lastMeta?.comments = m.comments.map { withPages($0, \.page, was) }; lastMeta?.index = m.index.map { withPages($0, \.page, was) } }
    }
    /// Undo or redo of a step that added, removed or moved pages: the pages and ink that step changed go back, and what
    /// others wrote or added since stays. (Putting the whole old page list back wiped it, here and then for everyone.)
    func undoSharedPages(_ op: UndoOp) -> UndoOp {
        let was = nb.pages, notes = (nb.index, nb.comments), now = Set(was.map(\.id)), shown = nb.pages[safe: curPage]
        let st = op.structural ?? [], old = Set(st.map(\.id)), done = op.after ?? PageProps.of(was), after = Set(done.keys)
        let back = st.filter { !now.contains($0.id) && !after.contains($0.id) }          // this step removed them
        let s = Structure(order: st.map(\.id).filter { now.contains($0) || !after.contains($0) },      // (gone since: someone else removed it)
                          props: PageProps.of(st).filter { done[$0.key] != nil && done[$0.key] != $0.value },     // (only what this step changed)
                          add: back, cut: was.map(\.id).filter { after.contains($0) && !old.contains($0) })
        let pages = s.merged(with: was)
        guard !pages.isEmpty else { return op }
        let ids = was.map(\.id)
        nb.pages = pages
        // notes stay with their pages, and the ones on a page that came back come back too
        nb.comments = withPages(nb.comments, \.page, ids); nb.index = withPages(nb.index, \.page, ids)
        nb.marks = withPages(nb.marks, \.page, ids); nb.draw = withPages(nb.draw, \.page, ids)
        pagesMoved(ids)
        if let m = op.meta {
            let again = Set(back.map(\.id)), had = st.map(\.id), haveC = Set(nb.comments.map(\.id)), haveI = Set(nb.index.map(\.id))
            func returned(_ n: Int) -> Bool { had[safe: n].map(again.contains) ?? false }
            nb.index += withPages(m.0.filter { returned($0.page) && !haveI.contains($0.id) }, \.page, had)
            nb.comments += withPages(m.1.filter { returned($0.page) && !haveC.contains($0.id) }, \.page, had)
        }
        let frames = nb.frames
        if op.hasFrames, let d = ListDelta(op.afterFrames ?? [], op.frames ?? []) { nb.frames = d.applied(to: frames ?? []) }
        curPage = min(curPage, pages.count - 1)
        shp = nil; cmOpen = nil
        if nb.isBoard { boardBack(shown) } else { canvas?.rebuild() }
        let ds = (op.delta ?? []).map(\.inverted)
        for d in ds { applyUndoDelta(d) }
        canvas?.refreshPins()
        shareStructure(was)
        let wire = ds.map { shareable($0.wire) }.filter { !$0.isEmpty }
        if !wire.isEmpty { collab?.send(CollabOp(by: Me.id, k: "d", d: wire)) }
        var inv = UndoOp(pages: [], label: op.label, t: op.t, structural: was, meta: notes)
        inv.delta = ds; inv.after = PageProps.of(nb.pages)
        if op.hasFrames { inv.frames = frames; inv.hasFrames = true; inv.afterFrames = nb.frames }
        return inv
    }
    private func syncPlotsTouched(_ pages: [Int]) { for i in Set(pages) { syncPlots(i) } }
    /// Your own Undo/Redo on a shared notebook: only the things that step touched.
    func applyUndoDelta(_ d: UndoDelta) {
        guard let i = nb.pages.firstIndex(where: { $0.id == d.p }) else { return }
        let dropS = Set(d.removed.map(\.id)), dropO = Set(d.removedO.map(\.id))
        let addS = Dictionary(d.added.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b }), addO = Dictionary(d.addedO.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        var seenS = Set<String>(), seenO = Set<String>()
        nb.pages[i].strokes = nb.pages[i].strokes.compactMap { s in if let n = addS[s.id] { seenS.insert(s.id); return n }; return dropS.contains(s.id) ? nil : s } + d.added.filter { !seenS.contains($0.id) }
        nb.pages[i].images = nb.pages[i].images.compactMap { o in if let n = addO[o.id] { seenO.insert(o.id); return n }; return dropO.contains(o.id) ? nil : o } + d.addedO.filter { !seenO.contains($0.id) }
        syncPlots(i)
        canvas?.refresh(i)
    }

    // MARK: presence
    func myPresence(at pt: (Double, Double)? = nil) -> Presence {
        let page = nb.pages[safe: curPage]?.id
        let v = canvas?.visibleCenter(page: curPage)
        return Presence(by: Me.id, n: Me.name ?? "Someone", c: Me.color, page: page, x: pt?.0, y: pt?.1, vx: v?.x, vy: v?.y, vz: canvas.map { Double($0.zoomScale) }, present: presenting != nil ? true : nil)
    }
    func sendPresence(at pt: (Double, Double)? = nil) { collab?.sendPresence(myPresence(at: pt)) }
    func remotePresence(_ p: Presence) {
        // presenting: everyone follows, unless they chose to look around
        if p.present == true, following == nil, !lookAround { following = p.by }
        guard following == p.by, let pid = p.page, let i = nb.pages.firstIndex(where: { $0.id == pid }) else { return }
        canvas?.follow(page: i, x: p.vx, y: p.vy, zoom: p.vz)
    }
    func remoteLive(_ l: LiveInk, color: String, name: String) {
        guard let s = l.s, let i = nb.pages.firstIndex(where: { $0.id == l.page }) else { canvas?.ghost(by: l.by, page: nil, stroke: nil, color: "", name: ""); return }
        canvas?.ghost(by: l.by, page: i, stroke: s, color: color, name: name)
    }
    func sendLive(_ s: Stroke?, page i: Int) {
        guard let c = collab, !privateMode, let pid = nb.pages[safe: i]?.id else { return }
        var t = s
        if let x = s, x.pts.count > 1800 { t?.pts = Array(x.pts.suffix(1800)) }
        c.sendLive(LiveInk(by: Me.id, page: pid, s: t), force: s == nil)
    }

    // MARK: layers
    /// The page as you've chosen to see it: someone's ink hidden or faded, or only yours.
    func viewPage(_ i: Int) -> Page {
        let p = nb.pages[i]
        guard collab != nil, onlyMine || !layerHidden.isEmpty || !layerFaded.isEmpty else { return p }
        func hidden(_ by: String?) -> Bool { let b = by ?? ""; return onlyMine ? b != Me.id : layerHidden.contains(b) }
        var q = p
        q.strokes = p.strokes.compactMap { s in
            if hidden(s.by) { return nil }
            if layerFaded.contains(s.by ?? "") { var t = s; t.op = 0.25; if t.tool != "pen" { t.tool = "pen" }; return t }
            return s
        }
        q.images = p.images.filter { !hidden($0.by) }
        return q
    }
    func setLayer(_ who: String, hidden: Bool? = nil, faded: Bool? = nil) {
        if let h = hidden { if h { layerHidden.insert(who); layerFaded.remove(who) } else { layerHidden.remove(who) } }
        if let f = faded { if f { layerFaded.insert(who); layerHidden.remove(who) } else { layerFaded.remove(who) } }
        canvas?.rebuild()
    }
    /// Everyone who has ink here (and "earlier", for ink from before it was shared).
    var layerPeople: [(id: String, name: String, color: String)] {
        var ids: [String] = []
        for p in nb.pages { for s in p.strokes { let b = s.by ?? ""; if !ids.contains(b) { ids.append(b) } } }
        return ids.map { id in
            if id == Me.id { return (id, "You", Me.color) }
            if id.isEmpty { return (id, "Earlier ink", "#8e8e93") }
            let m = collab?.member(id); return (id, m?.n ?? "Someone", m?.c ?? "#8e8e93")
        }
    }
    func seeNewInk(_ pageID: String? = nil) { if let p = pageID { newInk[p] = nil } else { newInk = [:] }; canvas?.refreshNewInk() }

    // MARK: tasks
    func addTask(_ title: String, page: Int?) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        nb.tasks = (nb.tasks ?? []) + [TaskItem(title: String(t.prefix(60)), page: page)]
        changed(); objectWillChange.send()
    }
    func setTask(_ id: String, _ f: (inout TaskItem) -> Void) {
        guard let k = nb.tasks?.firstIndex(where: { $0.id == id }) else { return }
        f(&nb.tasks![k]); changed(); objectWillChange.send()
    }
    func removeTask(_ id: String) { nb.tasks?.removeAll { $0.id == id }; changed(); objectWillChange.send() }

    // MARK: the group's timer
    func startTimer(minutes: Double?) {
        nb.timer = minutes.map { Date().timeIntervalSince1970 + $0 * 60 }
        changed(); objectWillChange.send()
    }

    // MARK: dot votes (sticky notes)
    func toggleVote(_ i: Int, _ id: String) {
        guard let k = nb.pages[safe: i]?.images.firstIndex(where: { $0.id == id }) else { return }
        let before = snap(i)
        var v = nb.pages[i].images[k].votes ?? [:]
        if v[Me.id] != nil { v[Me.id] = nil } else { v[Me.id] = Me.color }
        nb.pages[i].images[k].votes = v.isEmpty ? nil : v
        push(i, before, "Vote")
        canvas?.refresh(i)
    }
}
