import UIKit

/// The rest of what a person can do, for the connector: app state, page and notebook housekeeping, editing what's
/// on a page by id, pictures, graphs, bookmarks, comments, versions and every setting. Written to the same rules
/// as Tools.swift: open notebooks change through their editor (with Undo); closed ones through `NotebookFile.update`,
/// in order with every other save.
@MainActor extension Tools {
    // MARK: helpers
    static func target(_ a: [String: Any]) -> (Item, Notebook, Int)? {
        guard let it = doc(a) else { return nil }
        let nb = notebook(it)
        guard let i = pageIndex(a, nb) else { return nil }
        return (it, nb, i)
    }
    nonisolated static func box(_ a: [String: Any], _ k: String) -> [Double]? {
        guard let r = a[k] as? [Any], r.count == 4 else { return nil }
        let q = r.compactMap { ($0 as? NSNumber)?.doubleValue }
        return q.count == 4 ? [min(q[0], q[2]), min(q[1], q[3]), max(q[0], q[2]), max(q[1], q[3])] : nil
    }
    nonisolated static func idList(_ a: [String: Any]) -> Set<String> { Set((a["ids"] as? [Any])?.compactMap { $0 as? String } ?? []) }
    nonisolated static func inside(_ b: [Double], _ r: [Double]) -> Bool { b[0] >= r[0] - 2 && b[1] >= r[1] - 2 && b[2] <= r[2] + 2 && b[3] <= r[3] + 2 }
    nonisolated static func fmt(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : String(format: "%.2f", v) }
    nonisolated static func boxText(_ b: [Double]) -> String { b.map { String(Int($0.rounded())) }.joined(separator: ",") }
    /// Graphs put right after a change to a page: curves, points and shading follow their axes, and nothing is left
    /// without its graph.
    nonisolated static func replot(_ p: inout Page) {
        guard Plots.hasGraph(p.strokes) else { return }
        let ss = Plots.sized(p.strokes, unit: p.bs ?? 1)
        let axes = Dictionary(ss.filter { $0.kind == "axes" }.compactMap { s in s.geo?.gid.map { ($0, s.geo!) } }, uniquingKeysWith: { a, _ in a })
        p.strokes = Plots.settle(ss.map { s in
            guard s.kind == "plot", let A = axes[s.geo?.gid ?? ""] else { return s }
            return Plots.place(s, on: A)
        })
    }
    /// New page order for a closed notebook: bookmarks, index entries and comments follow their pages (those on
    /// a page that's gone go too).
    nonisolated static func reorder(_ n: inout Notebook, _ pages: [Page]) {
        let old = n.pages.map(\.id)
        let pos = Dictionary(pages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        n.index = n.index.compactMap { e in guard e.page >= 0, e.page < old.count, let p = pos[old[e.page]] else { return nil }; var x = e; x.page = p; return x }
        n.comments = n.comments.compactMap { c in guard c.page >= 0, c.page < old.count, let p = pos[old[c.page]] else { return nil }; var x = c; x.page = p; return x }
        // the AI's marks and a whiteboard's frames know their page by number too
        n.marks = n.marks.compactMap { m in guard m.page >= 0, m.page < old.count, let p = pos[old[m.page]] else { return nil }; var x = m; x.page = p; return x }
        n.draw = n.draw.compactMap { d in guard d.page >= 0, d.page < old.count, let p = pos[old[d.page]] else { return nil }; var x = d; x.page = p; return x }
        n.frames = n.frames?.compactMap { f in guard f.board >= 0, f.board < old.count, let p = pos[old[f.board]] else { return nil }; var x = f; x.board = p; return x }
        n.pages = pages
    }
    /// A structural change (pages added, removed, moved): through the editor when open, else in the file.
    static func structural(_ it: Item, open: (EditorController) -> Bool, closed: (inout Notebook) -> Bool) -> Bool {
        if let ed = editor(it.id) { return open(ed) }
        return NotebookFile.update(it.url, closed)
    }
    static let hiddenSettings: Set<String> = ["markerAdded", "bars", "railItems", "starred", "templates", "remoteKey", "awake", "hand",
                                               "lockFree", "lockRatio", "quickItems", "toolbars", "tallBars", "lastInk", "presets", "cpen", "chl", "smart",
                                               "locked"]      // locks are only changed on the iPad, with Face ID
    static let lockedSettings: Set<String> = ["remoteOn", "remoteURL", "aiOff"]     // would cut this connection

    static let more: [ToolDef] = [
        ToolDef(name: "get_state", about: "What the app is doing right now: the screen (library or a notebook, page, zoom), the tool and pen, any selection or open graph, the side window, open tabs and the connection. Call it first when the user talks about \"this page\" or \"what I'm looking at\".",
                params: [:], required: []) { _ in
            let info = Bundle.main.infoDictionary ?? [:], t = Settings.shared.t
            var o = "Superior Notes \(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))\n"
            switch lib.view {
            case .library(let f): o += "Screen: the library" + (f.flatMap { lib.items[$0]?.name }.map { ", folder \"\($0)\"" } ?? ", top level") + "\n"
            case .doc(let id) where Locks.blocked(id): o += "Screen: a locked notebook (the user has to unlock it on the iPad)\n"
            case .doc(let id):
                o += "Screen: notebook \"\(id)\""
                if let ed = editor(id) {
                    o += ", page \(ed.cp + 1) of \(ed.nb.pages.count)"
                    if let z = ed.canvas?.zoomScale { o += ", zoom \(fmt(Double(z)))×" }
                    o += t.cols == 2 ? ", two pages side by side" : ""
                    if ed.viewOnly { o += ", reading only (the Pencil scrolls)" }
                    o += "\n"
                    if let s = ed.sel { o += "Selection: page \(s.page + 1), box \(boxText(s.box)), \(s.strokes.count) strokes, \(s.objects.count) text boxes/pictures\n" }
                    if let s = ed.shpStroke { o += "Open shape: \(s.kind ?? "shape") id \(s.id)" + (s.kind == "plot" ? " (y = \(Plots.text(s.geo ?? ShapeGeo())))" : "") + "\n" }
                    let fl = ed.nb.pages[ed.cp].strokes.filter { $0.ai != nil }.count + ed.nb.pages[ed.cp].images.filter { $0.ai != nil }.count
                    if fl > 0 { o += "Floating AI marks on this page (not kept yet): \(fl)\n" }
                    o += "Undo steps: \(ed.undoS.count), redo: \(ed.redoS.count)\n"
                } else { o += "\n" }
            }
            o += "Tool: \(t.tool)"
            switch t.tool {
            case "pen", "pencil": o += ", colour \(t.pen.color), width \(fmt(t.pen.w)), \(t.pen.dash)"
            case "hl": o += ", colour \(t.hl.color), width \(fmt(t.hl.w)), \(t.hl.cap ?? "round") tip"
            case "marker": o += ", colour \(t.mk.color), width \(fmt(t.mk.w)), \(t.mk.cap ?? "round") tip"
            default: break
            }
            o += "\n"
            if UIState.shared.peek, let e = UIState.shared.editors.allObjects.first(where: { $0.inPeek && !$0.gone }) { o += "Side window: \"\(e.itemID)\"\n" }
            if !lib.tabs.isEmpty { o += "Open tabs: " + lib.tabs.map { "\"\($0)\"" }.joined(separator: ", ") + "\n" }
            o += "Connection: \(Remote.shared.state). Saving is automatic."
            return ToolResult(text: o)
        },
        ToolDef(name: "list_items", about: "Everything on a page with its id and box [x0,y0,x1,y1]: ink strokes, shapes, graphs and their curves, typed text boxes, pictures, comments and bookmarks. Use the ids with edit_items, edit_text and plot_equation.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"],
                         "area": ["type": "array", "items": ["type": "number"], "description": "Only items inside [x0,y0,x1,y1] (optional)"]], required: []) { a in
            guard let (it, nb, i) = target(a) else { return .fail("Notebook or page not found.") }
            let p = nb.pages[i], r = box(a, "area")
            var out: [String] = ["\(it.id), page \(i + 1) — 800 × \(Int(p.height))"]
            var plain = 0
            for s in p.strokes {
                let b = Geo.ptsBox(s.pts)
                if let r, !inside(b, r) { continue }
                let fl = s.ai != nil ? " floating" : ""
                switch s.kind {
                case "axes":
                    if var g = s.geo { Shapes.normAxes(&g)
                        out.append("- graph id=\(s.id) box=\(boxText(b)) " + (g.polar == true ? "polar r up to \(fmt(g.xmax!))" : "x \(fmt(g.xmin!))…\(fmt(g.xmax!)) y \(fmt(g.ymin!))…\(fmt(g.ymax!))") + fl) }
                case "plot":
                    let g = s.geo ?? ShapeGeo()
                    let on = p.strokes.first { $0.kind == "axes" && $0.geo?.gid == g.gid }?.id ?? "?"
                    out.append("- curve id=\(s.id) on graph \(on): \(g.polar == true ? "r" : "y") = \(Plots.text(g)) colour \(s.color)" + fl)
                case .some(let k): out.append("- shape id=\(s.id) \(k) box=\(boxText(b)) colour \(s.color) width \(fmt(s.w))" + fl)
                case nil:
                    if out.count < 400 { out.append("- \(s.tool == "hl" ? "highlight" : s.tool) id=\(s.id) box=\(boxText(b)) colour \(s.color) width \(fmt(s.w))" + fl) } else { plain += 1 }
                }
            }
            for o in p.images {
                let b = [o.x, o.y, o.x + o.w, o.y + o.h]
                if let r, !inside(b, r) { continue }
                if o.kind == "text" { out.append("- text id=\(o.id) box=\(boxText(b)) size \(fmt(o.size ?? 18)) colour \(o.color ?? "#1d1d1f"): \(o.text ?? "")" + (o.ai != nil ? " floating" : "")) }
                else { out.append("- picture id=\(o.id) box=\(boxText(b))" + (o.ai != nil ? " floating" : "")) }
            }
            for c in nb.comments where c.page == i { out.append("- comment id=\(c.id) y=\(Int(c.y)): \(c.text)") }
            for e in nb.index where e.page == i { out.append("- \(e.kind == "bookmark" ? "bookmark" : "index entry") id=\(e.id) y=\(Int(e.y)): \(e.label)") }
            if plain > 0 { out.append("(\(plain) more strokes not listed: narrow it with area)") }
            if out.count == 1 { out.append("The page is empty.") }
            return ToolResult(text: out.joined(separator: "\n"))
        },
        ToolDef(name: "edit_items", about: "Change items on a page, picked by ids (from list_items) or everything fully inside area: move them (dx, dy), recolour, change line width, or delete. Graphs carry their curves along. Undo on the iPad reverses it when the notebook is open.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"],
                         "ids": ["type": "array", "items": ["type": "string"]], "area": ["type": "array", "items": ["type": "number"], "description": "[x0,y0,x1,y1]"],
                         "dx": ["type": "number"], "dy": ["type": "number"], "color": ["type": "string"], "width": ["type": "number"],
                         "delete": ["type": "boolean"], "keep": ["type": "boolean", "description": "Keep floating AI marks (they become normal ink)"]], required: []) { a in
            guard let (it, _, i) = target(a) else { return .fail("Notebook or page not found.") }
            let ids = idList(a), r = box(a, "area")
            guard !ids.isEmpty || r != nil else { return .fail("Give ids or an area.") }
            func picked(_ id: String, _ b: [Double]) -> Bool { ids.contains(id) || (r.map { inside(b, $0) } ?? false) }
            let dx = num(a, "dx") ?? 0, dy = num(a, "dy") ?? 0, del = (a["delete"] as? Bool) == true, keep = (a["keep"] as? Bool) == true
            let col = a["color"] != nil ? color(a, "#1d1d1f") : nil, w = num(a, "width")
            var n = 0
            let ok = edit(it, page: i, del ? "AI deleted" : "AI edited") { p in
                if del {
                    let before = p.strokes.count + p.images.count
                    let gone = Set(p.strokes.filter { picked($0.id, Geo.ptsBox($0.pts)) && $0.kind == "axes" }.compactMap { $0.geo?.gid })
                    p.strokes.removeAll { picked($0.id, Geo.ptsBox($0.pts)) || (Plots.isPart($0) && gone.contains($0.geo?.gid ?? "-")) }
                    p.images.removeAll { picked($0.id, [$0.x, $0.y, $0.x + $0.w, $0.y + $0.h]) }
                    n = before - p.strokes.count - p.images.count
                    replot(&p)
                    return
                }
                for k in p.strokes.indices where picked(p.strokes[k].id, Geo.ptsBox(p.strokes[k].pts)) {
                    var s = p.strokes[k]
                    if dx != 0 || dy != 0, !Plots.isPart(s) { s = Geo.xf(s, { ($0 + dx, $1 + dy) }, sc: 1, scaleWidth: false) }
                    if let col { s.color = col }
                    if let w { s.w = max(0.3, min(80, w)) }
                    if keep { s.ai = nil }
                    p.strokes[k] = s; n += 1
                }
                for k in p.images.indices where picked(p.images[k].id, [p.images[k].x, p.images[k].y, p.images[k].x + p.images[k].w, p.images[k].y + p.images[k].h]) {
                    p.images[k].x += dx; p.images[k].y += dy
                    if let col, p.images[k].kind == "text" { p.images[k].color = col }
                    if keep { p.images[k].ai = nil }
                    n += 1
                }
                replot(&p)
            }
            guard ok else { return .fail("Couldn't change that page.") }
            return ToolResult(text: n == 0 ? "Nothing matched." : "\(del ? "Deleted" : "Changed") \(n) item\(n == 1 ? "" : "s") on page \(i + 1).")
        },
        ToolDef(name: "edit_text", about: "Change a typed text box (id from list_items): its text, size, colour, position (x, y) or width.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "id": ["type": "string"], "text": ["type": "string"],
                         "size": ["type": "number"], "color": ["type": "string"], "x": ["type": "number"], "y": ["type": "number"], "width": ["type": "number"]], required: ["id"]) { a in
            guard let (it, nb, i) = target(a), let id = str(a, "id") else { return .fail("Need the notebook, page and text box id.") }
            guard nb.pages[i].images.contains(where: { $0.id == id && $0.kind == "text" }) else { return .fail("No text box \(id) on page \(i + 1). Use list_items.") }
            let ok = edit(it, page: i, "AI edited text") { p in
                guard let k = p.images.firstIndex(where: { $0.id == id }) else { return }
                var o = p.images[k]
                if let t = a["text"] as? String { o.text = t; o.runs = nil }
                if let s = num(a, "size") { o.size = max(6, min(120, s)) }
                if a["color"] != nil { o.color = color(a, o.color ?? "#1d1d1f") }
                if let x = num(a, "x") { o.x = x }
                if let y = num(a, "y") { o.y = y }
                if let w = num(a, "width") { o.w = max(20, w); o.autoW = false }
                let lines = Double((o.text ?? "").split(separator: "\n", omittingEmptySubsequences: false).count)
                o.h = max(o.h, lines * (o.size ?? 18) * 1.35)
                p.images[k] = o
            }
            return ok ? ToolResult(text: "Text box updated.") : .fail("Couldn't change it.")
        },
        ToolDef(name: "insert_image", about: "Put a picture on a page at x,y with a width (height follows the picture). Give url (the app downloads it) or data_base64 (PNG/JPEG).",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "url": ["type": "string"], "data_base64": ["type": "string"],
                         "x": ["type": "number"], "y": ["type": "number"], "width": ["type": "number", "description": "Default 300"]], required: [],
                later: { a in
            guard let u = str(a, "url").flatMap(URL.init(string:)) else { return run("insert_image", a) }
            do {
                let (d, _) = try await URLSession.shared.data(from: u)
                return run("insert_image", a.merging(["data_base64": d.base64EncodedString(), "url": ""]) { $1 })
            } catch { return .fail("Couldn't download the picture: \(error.localizedDescription)") }
        }) { a in
            guard let (it, _, i) = target(a) else { return .fail("Notebook or page not found.") }
            guard let b = str(a, "data_base64"), let d = Data(base64Encoded: b, options: .ignoreUnknownCharacters), let img = UIImage(data: d) else { return .fail("Give url or data_base64 of a PNG or JPEG.") }
            guard let name = NotebookFile.storeImage(it.url, img) else { return .fail("Couldn't store the picture.") }
            let w = num(a, "width") ?? 300, h = w * img.size.height / max(1, img.size.width)
            let o = PageObject(kind: "image", x: num(a, "x") ?? 60, y: num(a, "y") ?? 60, w: w, h: h, blob: name)
            return edit(it, page: i, "AI added a picture") { $0.images.append(o) } ? ToolResult(text: "Picture added on page \(i + 1), id \(o.id), box \(boxText([o.x, o.y, o.x + w, o.y + h])).") : .fail("Couldn't add it.")
        },
        ToolDef(name: "delete_page", about: "Delete a page (Undo on the iPad brings it back when the notebook is open; versions keep it either way).",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"]], required: ["page"]) { a in
            guard let (it, nb, i) = target(a) else { return .fail("Notebook or page not found.") }
            guard nb.pages.count > 1 else { return .fail("A notebook keeps at least one page.") }
            let ok = structural(it, open: { $0.deletePage(i); return true }, closed: { n in var p = n.pages; p.remove(at: i); reorder(&n, p); return true })
            return ok ? ToolResult(text: "Deleted page \(i + 1); \(nb.pages.count - 1) left.") : .fail("Couldn't delete it.")
        },
        ToolDef(name: "move_page", about: "Move a page so it becomes page `to` (1-based).",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "to": ["type": "integer"]], required: ["page", "to"]) { a in
            guard let (it, nb, i) = target(a), let to0 = int(a, "to") else { return .fail("Need page and to.") }
            let to = max(0, min(nb.pages.count - 1, to0 - 1))
            guard to != i else { return ToolResult(text: "It's already there.") }
            let pid = nb.pages[i].id
            let ok = structural(it, open: { $0.movePages([pid], before: to > i ? to + 1 : to); return true },
                                closed: { n in var ps = n.pages; let p = ps.remove(at: i); ps.insert(p, at: to); reorder(&n, ps); return true })
            return ok ? ToolResult(text: "Page \(i + 1) is now page \(to + 1).") : .fail("Couldn't move it.")
        },
        ToolDef(name: "duplicate_page", about: "Copy a page; the copy goes right after it.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"]], required: ["page"]) { a in
            guard let (it, _, i) = target(a) else { return .fail("Notebook or page not found.") }
            let cats = Settings.shared.t.smart
            let ok = structural(it, open: { $0.dupPage(i); return true }, closed: { n in
                n.adoptHighlights(n.smart ?? cats)
                var p = n.pages[i]; p.id = UID.make()
                (p.strokes, p.images) = Copies.of(p.strokes, p.images)
                if n.isBoard { p.nm = n.freeBoardName((p.nm ?? "Board") + " copy") }
                var ps = n.pages; ps.insert(p, at: i + 1); reorder(&n, ps); follow(&n, cats); return true })
            return ok ? ToolResult(text: "Page \(i + 1) copied to page \(i + 2).") : .fail("Couldn't copy it.")
        },
        ToolDef(name: "set_paper", about: "Change the paper (background) of one page, or of the whole notebook when page is omitted. Papers: \(Ink.builtInPapers.map(\.0).joined(separator: ", ")).",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "paper": ["type": "string"]], required: ["paper"]) { a in
            guard let it = doc(a), let paper = str(a, "paper") else { return .fail("Need a notebook and a paper.") }
            guard Ink.papers.contains(where: { $0.0 == paper }) else { return .fail("No paper called \(paper). Papers: \(Ink.papers.map(\.0).joined(separator: ", ")).") }
            let pg = int(a, "page").map { $0 - 1 }
            let ok = structural(it, open: { $0.setPaper(paper, page: pg); return true }, closed: { n in
                if let p = pg, p < 0 || p >= n.pages.count { return false }
                _ = n.setPaper(paper, pages: pg.map { [$0] }); return true })
            return ok ? ToolResult(text: "Paper set to \(paper)" + (pg.map { " on page \($0 + 1)." } ?? " for the notebook.")) : .fail("Couldn't change it.")
        },
        ToolDef(name: "delete_notebook", about: "Move a notebook (or folder) to Recently Deleted, where it stays 30 days. restore_deleted brings it back.",
                params: ["notebook": ["type": "string"]], required: ["notebook"]) { a in
            // only the one it names: a close match ("HW 1" finding "HW 10") or the one on screen would be the wrong one gone
            guard let q = str(a, "notebook"), let it = lib.items[q] ?? lib.items.values.first(where: { $0.name.lowercased() == q.lowercased() || $0.id.lowercased() == q.lowercased() }),
                  !Locks.blocked(it.id) else { return .fail("Not found. Give its exact name or id (list_notebooks).") }
            lib.trashWithUndo([it.id])
            return ToolResult(text: "Moved \(it.name) to Recently Deleted.")
        },
        ToolDef(name: "restore_deleted", about: "Bring something back from Recently Deleted (by name). Without a name, lists what's there.",
                params: ["name": ["type": "string"]], required: []) { a in
            let l = lib.trashed()
            guard let q = str(a, "name")?.lowercased() else {
                return ToolResult(text: l.isEmpty ? "Recently Deleted is empty." : l.map { "- \($0.name) (\($0.kind), deleted \($0.deleted.formatted(.relative(presentation: .named))))" }.joined(separator: "\n"))
            }
            guard let t = l.first(where: { $0.name.lowercased() == q }) ?? l.first(where: { $0.name.lowercased().contains(q) }) else { return .fail("Nothing called \(q) in Recently Deleted.") }
            lib.restore(t)
            return ToolResult(text: "Restored \(t.name).")
        },
        ToolDef(name: "duplicate_notebook", about: "Make a copy of a notebook next to it (named \"… copy\").",
                params: ["notebook": ["type": "string"]], required: ["notebook"]) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            editor(it.id)?.flush()
            lib.duplicate(it.id)
            return ToolResult(text: "Copied \(it.name).")
        },
        ToolDef(name: "create_folder", about: "Make a folder (inside another folder when given).",
                params: ["name": ["type": "string"], "folder": ["type": "string", "description": "Parent folder (optional)"]], required: ["name"]) { a in
            guard let name = str(a, "name") else { return .fail("Need a name.") }
            let pid = str(a, "folder").flatMap { f in lib.items.values.first { ($0.type == .folder || $0.type == .group) && ($0.name.lowercased() == f.lowercased() || $0.id == f) }?.id }
            if str(a, "folder") != nil && pid == nil { return .fail("No folder called \(str(a, "folder")!).") }
            return ToolResult(text: "Made \(lib.newFolder(name, in: pid, meta: FolderMeta())).")
        },
        ToolDef(name: "redo", about: "Redo what undo took back, in the notebook on screen.", params: [:], required: []) { _ in
            guard case .doc(let id) = lib.view, !Locks.blocked(id), let ed = editor(id) else { return .fail("No notebook open.") }
            guard !ed.redoS.isEmpty else { return ToolResult(text: "Nothing to redo.") }
            ed.redo(); return ToolResult(text: "Redone.")
        },
        ToolDef(name: "set_tool", about: "Pick the user's tool: pen, pencil, hl (highlighter), marker, eraser, lasso (select), text, tape (covers answers until tapped) or laser (a fading pointer). Optional color and width for the pen, highlighter or marker.",
                params: ["tool": ["type": "string", "enum": ["pen", "pencil", "hl", "marker", "eraser", "lasso", "text", "tape", "laser"]], "color": ["type": "string"], "width": ["type": "number"]], required: ["tool"]) { a in
            guard let k = str(a, "tool"), ["pen", "pencil", "hl", "marker", "eraser", "lasso", "text", "tape", "laser"].contains(k) else { return .fail("Unknown tool.") }
            var t = Settings.shared.t
            t.tool = k
            if k == "hl" { if a["color"] != nil { t.hl.color = color(a, t.hl.color) }; if let w = num(a, "width") { t.hl.w = max(4, min(60, w)) } }
            else if k == "marker" { if a["color"] != nil { t.mk.color = color(a, t.mk.color) }; if let w = num(a, "width") { t.mk.w = max(3, min(30, w)) } }
            else if k == "pen" || k == "pencil" { if a["color"] != nil { t.pen.color = color(a, t.pen.color) }; if let w = num(a, "width") { t.pen.w = max(0.6, min(16, w)) } }
            Settings.shared.t = t
            return ToolResult(text: "Tool is now \(k).")
        },
        ToolDef(name: "zoom", about: "Zoom the notebook on screen (1 = page fits the width; up to the user's maximum).",
                params: ["level": ["type": "number"]], required: ["level"]) { a in
            guard case .doc(let id) = lib.view, !Locks.blocked(id), let ed = editor(id), let cv = ed.canvas, let z = num(a, "level") else { return .fail("Open a notebook first.") }
            let s = max(cv.minimumZoomScale, min(cv.maximumZoomScale, CGFloat(z)))
            cv.setZoomScale(s, animated: true)
            return ToolResult(text: "Zoom \(fmt(Double(s)))×.")
        },
        ToolDef(name: "add_bookmark", about: "Bookmark a spot (page, height y) with a label; it shows in the notebook's index.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "y": ["type": "number"], "label": ["type": "string"]], required: []) { a in
            guard let (it, _, i) = target(a) else { return .fail("Notebook or page not found.") }
            let y = num(a, "y") ?? 0
            if let ed = editor(it.id) { ed.addBookmark(page: i, y: y, label: str(a, "label")); return ToolResult(text: "Bookmarked page \(i + 1).") }
            let ok = NotebookFile.update(it.url) { n in
                let label = str(a, "label") ?? IndexEntry.next("Bookmark", in: n.index, kind: "bookmark")
                n.index.append(IndexEntry(page: i, y: y, label: label, kind: "bookmark")); return true }
            return ok ? ToolResult(text: "Bookmarked page \(i + 1).") : .fail("Couldn't change that notebook.")
        },
        ToolDef(name: "list_index", about: "A notebook's index: bookmarks, smart-highlighter entries and the comments, with pages.",
                params: ["notebook": ["type": "string"]], required: []) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            let nb = notebook(it)
            let words = IndexText.all(nb, pkg: it.url, ocr: OCR.load(it.url))
            var out: [String] = nb.index.sorted { ($0.page, $0.y) < ($1.page, $1.y) }.map { e in
                let t = words[e.id].map { " — " + $0 } ?? ""
                return "- [\(e.kind)] id=\(e.id) page \(e.page + 1), y \(Int(e.y)): \(e.label)\(t)"
            }
            out += nb.comments.sorted { ($0.page, $0.y) < ($1.page, $1.y) }.map { "- [comment] id=\($0.id) page \($0.page + 1), y \(Int($0.y)): \($0.text)" }
            return ToolResult(text: out.isEmpty ? "No bookmarks, index entries or comments." : out.joined(separator: "\n"))
        },
        ToolDef(name: "delete_index_item", about: "Remove a bookmark, index entry or comment by its id (from list_index or list_items).",
                params: ["notebook": ["type": "string"], "id": ["type": "string"]], required: ["id"]) { a in
            guard let it = doc(a), let id = str(a, "id") else { return .fail("Need the notebook and id.") }
            if let ed = editor(it.id) {
                if ed.nb.index.contains(where: { $0.id == id }) { ed.removeIndex(id) }
                else if ed.nb.comments.contains(where: { $0.id == id }) { ed.cmDelete(id) }
                else { return .fail("No item \(id).") }
                ed.canvas?.refreshMarks()
                return ToolResult(text: "Removed.")
            }
            return NotebookFile.update(it.url, { $0.dropNote(id) }) ? ToolResult(text: "Removed.") : .fail("No item \(id).")
        },
        ToolDef(name: "draw_graph", about: "Draw graph axes in a box on a page (x, y = top-left, width, height in page units). Ranges and tick spacing are in graph units. Returns the graph's id for plot_equation. The user can then tap it to edit.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"],
                         "x": ["type": "number"], "y": ["type": "number"], "width": ["type": "number"], "height": ["type": "number"],
                         "xmin": ["type": "number"], "xmax": ["type": "number"], "ymin": ["type": "number"], "ymax": ["type": "number"],
                         "xstep": ["type": "number"], "ystep": ["type": "number"],
                         "polar": ["type": "boolean", "description": "Polar axes: radius = xmax, the box is made square"],
                         "numbers": ["type": "boolean", "description": "Numbers on the ticks (default true)"], "grid": ["type": "boolean", "description": "Faint grid lines (default false)"],
                         "x_name": ["type": "string"], "y_name": ["type": "string"], "color": ["type": "string"]], required: ["x", "y", "width", "height"]) { a in
            guard let (it, _, i) = target(a), let x = num(a, "x"), let y = num(a, "y"), let w = num(a, "width"), let h = num(a, "height"), w > 20, h > 20 else { return .fail("Need the page and a box at least 20 wide and tall.") }
            var g = ShapeGeo(), polar = (a["polar"] as? Bool) == true
            if polar {
                let R = max(abs(num(a, "xmax") ?? 5), 1e-6), side = min(w, h)
                g.polar = true; g.xmin = -R; g.xmax = R; g.ymin = -R; g.ymax = R; g.xstep = num(a, "xstep") ?? max(R / 5, 0.1); g.ystep = g.xstep; g.tstep = 30
                g.ox = x; g.xe = x + side; g.oy = y + side; g.ye = y; g.rings = true; g.angles = true
            } else {
                g.xmin = num(a, "xmin") ?? 0; g.xmax = num(a, "xmax") ?? 10; g.ymin = num(a, "ymin") ?? 0; g.ymax = num(a, "ymax") ?? 10
                guard g.xmax! > g.xmin!, g.ymax! > g.ymin! else { return .fail("xmax must be above xmin, and ymax above ymin.") }
                g.xstep = num(a, "xstep").flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? Shapes.niceStep(g.xmax! - g.xmin!)
                g.ystep = num(a, "ystep").flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? Shapes.niceStep(g.ymax! - g.ymin!)
                g.ox = x; g.xe = x + w; g.oy = y + h; g.ye = y; g.arrows = true
            }
            if a["xstep"] == nil, a["ystep"] == nil { g.auto = true; g = Shapes.autoSteps(g) }
            g.labels = (a["numbers"] as? Bool) ?? true; g.grid = (a["grid"] as? Bool) == true
            g.xname = str(a, "x_name"); g.yname = str(a, "y_name"); g.gid = UID.make()
            var base = Stroke(); base.color = color(a, "#1d1d1f"); base.w = 1.6; base.pts = [x, y, 0.5, x + w, y + h, 0.5]
            let s = Shapes.make(base, "axes", g)
            return edit(it, page: i, "AI drew a graph") { p in let u = p.bs ?? 1; p.strokes += Plots.sized([s], unit: u) } ? ToolResult(text: "Graph id \(s.id) on page \(i + 1).") : .fail("Couldn't draw it.")
        },
        ToolDef(name: "plot_equation", about: "Plot y = f(x) (or r = f(θ) on polar axes) on a graph. Write it like 2x^2 - 3x + 1, sin(x), sqrt(x), e^x, ln(x), abs(x), pi; x is θ on polar graphs. The notebook's own graph variables and functions (a, f(x)) work too. Optional from/to limit x (or θ). Returns the curve's id.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "graph": ["type": "string", "description": "Graph id from draw_graph or list_items (optional when the page has one graph)"],
                         "equation": ["type": "string"], "from": ["type": "number"], "to": ["type": "number"], "color": ["type": "string"],
                         "degrees": ["type": "boolean", "description": "Trig functions take degrees (default: the user's setting)"]], required: ["equation"]) { a in
            guard let (it, nb, i) = target(a), let eq = str(a, "equation") else { return .fail("Need the page and an equation.") }
            let graphs = nb.pages[i].strokes.filter { $0.kind == "axes" }
            guard let ax = str(a, "graph").flatMap({ q in graphs.first { $0.id == q || $0.geo?.gid == q } }) ?? (graphs.count == 1 ? graphs.first : nil), var A = ax.geo else {
                return .fail(graphs.isEmpty ? "No graph on page \(i + 1): draw_graph first." : "Which graph? Give graph (ids: \(graphs.map(\.id).joined(separator: ", "))).")
            }
            Shapes.normAxes(&A)
            var g = ShapeGeo(); g.tpl = "custom"; g.expr = eq.hasPrefix("y=") || eq.hasPrefix("y =") || eq.hasPrefix("r=") || eq.hasPrefix("r =") ? String(eq.split(separator: "=", maxSplits: 1)[1]) : eq
            g.gid = A.gid; Settings.shared.t.graph.applyCurve(&g)
            if let d = a["degrees"] as? Bool { g.deg = d }
            let names = GraphDefs.map(nb.defs ?? []), new = GraphDefs.missing(g.expr ?? "", names)
            guard new.isEmpty else { return .fail("No value for \(new.joined(separator: ", ")). " + (names.isEmpty ? "This notebook has no variables: put numbers in." : "This notebook's variables: \(names.map { "\($0.key) = \($0.value)" }.sorted().joined(separator: ", ")).")) }
            let used = GraphDefs.used(g.expr ?? "", names); g.defs = used.isEmpty ? nil : used
            guard Plots.parse(g.expr ?? "", deg: g.deg == true, defs: used) != nil else { return .fail("Couldn't read that equation. Use x, numbers, + - * / ^, ( ), sin cos tan asin acos atan sec csc cot sinh cosh tanh sqrt cbrt abs ln log exp, pi, e.") }
            if A.polar == true { g.polar = true; g.t0 = num(a, "from") ?? 0; g.t1 = num(a, "to") ?? 2 * .pi }
            else { g.x0 = num(a, "from") ?? A.xmin; g.x1 = num(a, "to") ?? A.xmax }
            var s = Stroke(); s.color = color(a, "#0a84ff"); s.w = 2 / max(1, nb.pages[i].bs ?? 1); s.kind = "plot"; s.geo = g; s.shape = true; s.closed = false; s.orig = "plot"
            s.pts = [0, 0, 0.5]; s = Plots.place(s, on: A)
            guard s.count >= 2 else { return .fail("Nothing of that curve falls inside the graph's ranges.") }
            return edit(it, page: i, "AI plotted") { $0.strokes.append(s) } ? ToolResult(text: "Curve id \(s.id) on graph \(ax.id).") : .fail("Couldn't plot it.")
        },
        ToolDef(name: "list_versions", about: "Earlier versions of a notebook that can be restored (kept every 15 minutes while it changes, then hourly, then daily).",
                params: ["notebook": ["type": "string"]], required: []) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            let vs = NotebookFile.versions(it.url)
            guard !vs.isEmpty else { return ToolResult(text: "No versions yet.") }
            let f = DateFormatter(); f.dateFormat = "EEE MMM d, h:mm a"
            return ToolResult(text: vs.enumerated().map { "\($0.offset + 1). \(f.string(from: $0.element.date)) — \($0.element.pages) pages" }.joined(separator: "\n"))
        },
        ToolDef(name: "restore_version", about: "Put back a version from list_versions (by its number). The notebook as it is now is kept as a version first, and Undo reverses it when the notebook is open. as_copy opens it as a new notebook instead, leaving the original alone.",
                params: ["notebook": ["type": "string"], "number": ["type": "integer"], "as_copy": ["type": "boolean"]], required: ["number"]) { a in
            guard let it = doc(a), let k = int(a, "number") else { return .fail("Need the notebook and a version number.") }
            let vs = NotebookFile.versions(it.url)
            guard k >= 1, k <= vs.count else { return .fail("There are \(vs.count) versions.") }
            let v = vs[k - 1]
            if (a["as_copy"] as? Bool) == true { return lib.versionCopy(it.id, v).map { ToolResult(text: "Copied as \($0).") } ?? .fail("That version couldn't be read.") }
            let ok = editor(it.id).map { $0.restoreVersion(v) } ?? lib.restoreClosed(it.id, v)
            return ok ? ToolResult(text: "Restored the version from \(v.date.formatted(date: .abbreviated, time: .shortened)).") : .fail("That version couldn't be read.")
        },
        ToolDef(name: "get_settings", about: "Every app setting with its current value and what it does. Change them with set_settings.",
                params: ["filter": ["type": "string", "description": "Only settings whose name or description contains this (optional)"]], required: []) { a in
            guard let d = try? JSONEncoder.sn.encode(Settings.shared.t), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return .fail("Couldn't read the settings.") }
            let q = str(a, "filter")?.lowercased()
            var out: [String] = []
            for k in o.keys.sorted() where !hiddenSettings.contains(k) {
                let doc = SettingsDocs.about[k] ?? ""
                if let q, !k.lowercased().contains(q) && !doc.lowercased().contains(q) { continue }
                let v = (try? JSONSerialization.data(withJSONObject: o[k]!, options: [.fragmentsAllowed, .sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
                out.append("\(k) = \(v)" + (doc.isEmpty ? "" : " — \(doc)") + (lockedSettings.contains(k) ? " (read only here)" : ""))
            }
            return ToolResult(text: out.joined(separator: "\n"))
        },
        ToolDef(name: "set_settings", about: "Change app settings: changes = {name: value}. Nested settings take an object with just the parts to change, e.g. {\"pen\": {\"color\": \"#0a84ff\"}, \"theme\": \"light\"}. Values must have the same type as get_settings shows.",
                params: ["changes": ["type": "object"]], required: ["changes"]) { a in
            guard let ch = a["changes"] as? [String: Any], !ch.isEmpty else { return .fail("Give changes as an object.") }
            guard let d = try? JSONEncoder.sn.encode(Settings.shared.t), var o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return .fail("Couldn't read the settings.") }
            func kind(_ v: Any) -> String {
                if v is NSNull { return "null" }
                if let n = v as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() ? "bool" : "number" }
                if v is String { return "string" }; if v is [Any] { return "array" }; if v is [String: Any] { return "object" }
                return "?"
            }
            var bad: [String] = []
            for (k, v) in ch {
                guard let old = o[k] ?? (SettingsDocs.about[k] != nil ? NSNull() : nil) else { bad.append("\(k): no such setting"); continue }
                if lockedSettings.contains(k) || hiddenSettings.contains(k) { bad.append("\(k): can't be changed from here"); continue }
                if let od = old as? [String: Any], let nd = v as? [String: Any] {
                    var m = od
                    for (kk, vv) in nd {
                        if let x = od[kk], !(x is NSNull), kind(x) != kind(vv) { bad.append("\(k).\(kk): should be a \(kind(x))"); continue }
                        m[kk] = vv
                    }
                    o[k] = m
                } else if !(old is NSNull), kind(old) != kind(v) { bad.append("\(k): should be a \(kind(old))") }
                else { o[k] = v }
            }
            guard bad.isEmpty else { return .fail("Nothing changed. " + bad.joined(separator: "; ")) }
            guard let nd = try? JSONSerialization.data(withJSONObject: o), let nt = try? JSONDecoder.sn.decode(ToolState.self, from: nd) else { return .fail("Those values didn't fit.") }
            Settings.shared.t = nt
            return ToolResult(text: "Changed: " + ch.keys.sorted().joined(separator: ", ") + ".")
        },
    ]

    /// Everything a connected AI needs to know to use the tools well. Sent with the tool list; the connector gives
    /// it to Claude as its instructions.
    static let guide = """
    Superior Notes is the user's handwritten-notes app on their iPad. These tools act on the real notebooks, live.

    PAGES AND COORDINATES
    - A page is 800 units wide; height is about 1035 for letter paper (PDF pages vary: read_page tells you). x grows right, y grows down, (0,0) is the top-left corner.
    - Page numbers are 1-based. Without notebook, tools use the notebook on screen; without page, the page on screen.
    - Notebooks are named by id (their path in the library, e.g. "ES201/HW 3") or by name; close matches work.

    READING
    - get_state: what's on screen, the page, tool, selection, open graph, tabs. Start here when the user says "this".
    - list_notebooks, search (handwriting, typed text, PDF text, titles, comments), read_notebook (all text), read_page (text with positions, free space, and a picture of the page), list_items (every item on a page with its id and box), get_strokes (raw points), get_selection, list_index (bookmarks, index, comments).
    - Handwriting is read on the iPad in the background; a fresh page may show "not read yet": look at the picture instead.

    WRITING
    - handwrite (ink that looks handwritten; best in handwritten notes), write_text (a typed text box), draw (strokes from points), draw_shape (line, arrow, rect, ellipse), highlight, insert_image, draw_graph + plot_equation.
    - Read the page first and put new things in empty space (read_page gives the lowest used y).
    - What you add floats above the page (marked "floating") until the user taps Keep, if they have that setting on; edit_items with keep: true keeps it for them when asked.

    CHANGING
    - edit_items: move (dx, dy), recolour, re-width or delete items by ids or inside an area. edit_text: change a text box. erase: remove everything inside a box.
    - Pages: add_page, delete_page, move_page, duplicate_page, set_paper. Notebooks: create_notebook, create_folder, rename, move, duplicate_notebook, delete_notebook (to Recently Deleted for 30 days), restore_deleted, import_file, export_notebook.
    - The screen: open_notebook, go_to_page, zoom, select_area, set_tool, set_pen, undo, redo.

    SAVING AND SAFETY
    - Everything saves automatically; there is no save tool. Changes to the notebook open on the iPad go through its editor, so the user can Undo them. Closed notebooks are changed on disk in order with every other save, so nothing overwrites anything.
    - Earlier versions are kept automatically (every 15 minutes while a notebook changes, then hourly for two days, then daily). list_versions and restore_version (or as_copy) recover anything; restoring keeps the current state as a version too.
    - Prefer reversible actions. Before deleting pages or notebooks, be sure the user asked for it.

    GRAPHS
    - draw_graph makes axes in a box (ranges in graph units; polar uses xmax as the radius). plot_equation plots y = f(x) on it: 2x^2 - 3x + 1, sin(x), sqrt(x), e^x, ln(x), log(x), abs(x), asin/acos/atan, pi, e. Implicit multiplication works (2x, 3sin(x)). On polar axes x means θ.
    - Curves move with their graph. list_items shows graphs and their curves with equations.

    SETTINGS
    - get_settings lists every setting with its value and meaning; set_settings changes them (nested ones take just the parts to change). The connection's own switches are read only.

    BOOKMARKS AND COMMENTS
    - add_bookmark marks a spot in the notebook's index; add_comment pins a comment in a page's margin; list_index shows both; delete_index_item removes one.

    MESSAGES
    - The user can send you messages from the app (get_messages); reply_message shows your answer in the app's AI panel.

    The app must be open on the iPad for tools to work. Files: export_notebook returns a download link; to import a file you have, POST its bytes to the upload address in import_file's description.
    """
}

/// What each setting does, for get_settings.
enum SettingsDocs {
    static let about: [String: String] = [
        "tool": "the tool in use: pen, pencil, hl (highlighter), marker, eraser, lasso, text",
        "pen": "pen: color (#hex), w (width), dash (solid|dash|dot), sens (pressure, 0…2), smooth (0…1), taper",
        "hl": "highlighter: color, w, cap (round|flat)",
        "mk": "marker: color, w, cap (round|flat)",
        "er": "eraser options",
        "exportMarker": "marker ink is included in PDF exports (only the part on the page)",
        "sel": "lasso picks up whole strokes (stroke) or cuts them at the loop (precise)",
        "wmode": "resizing keeps line width (keep) or scales it (scale)",
        "theme": "dark | light",
        "xshapes": "hold-to-snap also recognises stars, arrows, hexagons and more",
        "gridsnap": "shapes snap to the paper's grid",
        "cols": "pages on screen: 1 or 2 side by side",
        "tabsPos": "notebook tabs: top | bottom",
        "railPos": "writing toolbar side: left | right | top | bottom",
        "railPos2": "second toolbar side",
        "smartOn": "smart highlighter: highlights in certain colours go into the notebook's index",
        "text": "typed text defaults: size, color, font, grid",
        "showComments": "comment markers show on pages",
        "videoTranscribe": "side-window videos with no captions get a transcript made on the iPad",
        "loopSel": "draw a loop around writing and hold to select it",
        "scribble": "scribble over writing to erase it",
        "scribbleTools": "brushes whose scribble erases: any of pen, hl, marker (marker and highlighter erase only their own kind)",
        "holdShape": "hold the Pencil still at the end of a line to snap it to a shape",
        "g": "finger and Pencil gestures (finger: scroll|draw, tap, dtap, hold, tap2, dtap2, hold2, tap3, dtap3, hold3, ptap, psq)",
        "localOcr": "read handwriting on the iPad for search",
        "sort": "library order: recent | name",
        "lastPaper": "paper for new notebooks",
        "keepPDF": "keep a PDF copy of each notebook in the Files app",
        "claudeModel": "model used by the in-app AI panel",
        "cloudProvider": "AI service for the in-app features", "cloudModel": "model on that service", "cloudBase": "custom AI service address",
        "cloudRead": "the AI service double-checks handwriting", "cloudNotes": "titles, summaries and fixes from the AI service",
        "remoteOn": "this connection to Claude is on", "remoteURL": "the connector's server",
        "hlText": "highlights on PDFs snap to the text (null = on)",
        "freePan": "pages can be dragged past their edges",
        "eraserAgain": "tapping the eraser again: options | back (to the last pen)",
        "tapTwice": "double-tap a tool to use it for one stroke, then go back",
        "keepDays": "how many days earlier versions of notebooks are kept (7, 30 or 90)",
        "aiOff": "every AI feature off",
        "lite": "Lighter mode for slower iPads and battery: off | auto | on",
        "maxZoom": "how far pages zoom in (3–8)",
        "undoSteps": "how many steps Undo remembers",
        "pressure": "Pencil pressure changes line width",
        "hoverPreview": "a dot shows where the Pencil will land",
        "pageNums": "page numbers under pages",
        "awakeMode": "keep the screen on: pencil | always | off",
        "haptics": "small taps you feel when shapes snap",
        "holdTime": "how long to hold to snap a shape: fast | normal | slow",
        "lastSize": "page size for new notebooks",
        "graph": "graph defaults: labels (numbers), arrows, ticks, grid, names (axis names), fs (number size), pix (x in π), deg (trig in degrees), eqLabel (equation on curves), keyPts (mark intercepts and turning points), live (curves update while typing), fit (drawn curves become equations), scribbleFill (a scribble in a graph shades the enclosed area), xstep, ystep, tstep",
        "graphs": "an L drawn and held becomes a graph",
        "starOnly": "the library shows only starred items",
        "energy": "battery monitor in the corner of notebooks",
        "aiFloat": "AI writing floats above the page until the user keeps it",
        "aiNatural": "AI writes and draws like a hand, not a font",
        "turn": "which ways the screen turns: all, landscape or portrait", "barSize": "toolbar button size: small, normal or large", "presetRoom": "places the presets take on a toolbar, 0 = as many as needed (2-10)",
        "barHold": "seconds holding a toolbar before it can be moved (0.3, 0.45, 0.8)", "pillZoom": "zoom shown beside the page number", "tabName": "how much of a name a tab shows: short, normal or long", "libSize": "size of covers in the library: small, normal or large",
        "hud": "the corner readout: time, date, h24, icon, percent, left (true or false each)", "liteBelow": "automatic Lighter mode also turns on at this battery percent, 0 = never",
        "recRate": "recording quality in kbit/s: 32, 64 or 128", "recWords": "when recordings are written down as text: ask, charging or stop", "recSkip": "the player's skip buttons, seconds", "recLead": "tapping writing plays from this many seconds before it", "recFollow": "the page follows a recording as it plays",
        "resume": "the app starts in the notebook that was open", "fullScreen": "hide the status bar",
        "hwEngine": "handwriting reading: both (Google + Apple) | apple",
        "hwWhen": "when handwriting is read: idle | close | charging",
        "hwLang": "handwriting language",
        "ai": "on-device Apple Intelligence features", "aiTitles": "name untitled notebooks", "aiPageTitles": "page titles", "aiSummary": "summaries",
        "aiTags": "topic tags", "aiDrawings": "describe drawings", "aiFix": "fix handwriting misreadings", "aiSuggest": "suggest better names",
        "aiOutline": "contents with levels", "aiDescribe": "descriptions under notebooks and pages",
        "dots": "resize dots shown on: shape, graph, select (false hides them)",
        "pageGap": "space between pages: tight | normal | roomy",
        "tp": "tape: color, w, cap (flat|round)", "tpPat": "tape pattern: solid | stripes | dots | grid", "tpHide": "tape covers highlights in the Answer colour (studying)",
        "pageShadow": "pages cast a shadow",
        "zoomTo": "how far the zoom-in gesture zooms (1.5, 2, 3)",
    ]
}
