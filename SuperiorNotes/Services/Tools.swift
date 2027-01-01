import UIKit

/// Everything Claude (through the connector) and add-ons can do in the app. One list, used by both.
/// Pages are 800 units wide; x grows right, y grows down. Page numbers are 1-based.
struct ToolResult {
    var text: String
    var image: UIImage? = nil
    var isError = false
    static func fail(_ s: String) -> ToolResult { ToolResult(text: s, isError: true) }
    /// MCP "content" for this result.
    var content: [[String: Any]] {
        var c: [[String: Any]] = [["type": "text", "text": text]]
        if let im = image, let d = im.jpegData(compressionQuality: 0.6) { c.append(["type": "image", "data": d.base64EncodedString(), "mimeType": "image/jpeg"]) }
        return c
    }
}

struct ToolDef {
    let name: String
    let about: String
    let params: [String: [String: Any]]      // JSON-schema properties
    let required: [String]
    /// Tools that need the network (uploading an export) finish here; `run` is the instant fallback.
    var later: (@MainActor ([String: Any]) async -> ToolResult)? = nil
    let run: @MainActor ([String: Any]) -> ToolResult
    var schema: [String: Any] {
        ["name": name, "description": about, "inputSchema": ["type": "object", "properties": params, "required": required]]
    }
}

@MainActor enum Tools {
    // MARK: helpers
    static var lib: Library { Library.shared }
    static func str(_ a: [String: Any], _ k: String) -> String? { (a[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
    static func num(_ a: [String: Any], _ k: String) -> Double? { (a[k] as? NSNumber)?.doubleValue ?? (a[k] as? String).flatMap(Double.init) }
    static func int(_ a: [String: Any], _ k: String) -> Int? { num(a, k).map { Int($0) } }

    /// A notebook by id, exact name, or the closest name. Falls back to the one open on screen.
    static func doc(_ a: [String: Any]) -> Item? {
        // a locked notebook isn't there for Claude until you unlock it on the iPad
        guard let it = findDoc(a), !Locks.blocked(it.id) else { return nil }
        return it
    }
    static func findDoc(_ a: [String: Any]) -> Item? {
        let docs = lib.allDocs
        guard let q = str(a, "notebook") else {
            if case .doc(let id) = lib.view { return lib.items[id] }
            return nil
        }
        if let it = lib.items[q], it.isDoc { return it }
        let l = q.lowercased()
        return docs.first { $0.name.lowercased() == l } ?? docs.first { $0.name.lowercased().contains(l) } ?? docs.first { $0.id.lowercased().contains(l) }
    }
    static func editor(_ id: String) -> EditorController? { UIState.shared.editors.allObjects.first { $0.itemID == id && !$0.gone } }

    static func found(_ q: String, _ hits: [SearchHit]) -> ToolResult {
        if hits.isEmpty { return ToolResult(text: "Nothing found for “\(q)”.") }
        return ToolResult(text: hits.prefix(40).map { "- \($0.doc), page \(($0.page ?? 0) + 1) [\($0.kind)]: \($0.snippet)" }.joined(separator: "\n"))
    }
    /// Read a notebook (live copy if it's open).
    static func notebook(_ it: Item) -> Notebook { editor(it.id)?.nb ?? NotebookFile.loadSettled(it.url) }
    /// A closed notebook's index after its highlights changed.
    nonisolated static func follow(_ nb: inout Notebook, _ cats: [SmartRule]) {
        let l = nb.smart ?? cats, on = Set(nb.pages.indices)
        var none: [String: IndexEntry] = [:]
        nb.followHighlights(on, rules: l, known: l + cats, gone: &none) { _, _ in nil }
    }
    /// Change one page, with undo when the notebook is open, saved either way.
    @discardableResult
    static func edit(_ it: Item, page i: Int, _ label: String, _ f: (inout Page) -> Void) -> Bool {
        // whatever Claude or the Assistant adds floats above the page until you keep it
        func g(_ p: inout Page) {
            let had = Set(p.strokes.map(\.id)), hadO = Set(p.images.map(\.id))
            f(&p)
            guard let b = floatBatch(it.id, i) else { return }
            for k in p.strokes.indices where !had.contains(p.strokes[k].id) { p.strokes[k].ai = b }
            for k in p.images.indices where !hadO.contains(p.images[k].id) { p.images[k].ai = b }
        }
        if let ed = editor(it.id) {
            guard i >= 0, i < ed.nb.pages.count else { return false }
            let before = ed.snap(i)
            g(&ed.nb.pages[i])
            ed.push(i, before, label)
            ed.changed()
            ed.canvas?.refresh(i)
        } else {
            // in order with every other write to this notebook (a save still finishing can't overwrite it)
            let cats = Settings.shared.t.smart
            let ok = NotebookFile.update(it.url) { nb in
                guard i >= 0, i < nb.pages.count else { return false }
                nb.adoptHighlights(nb.smart ?? cats)
                g(&nb.pages[i]); follow(&nb, cats); return true
            }
            guard ok else { return false }
            let u = it.url
            Task.detached(priority: .utility) { await OCR.index(u) }
        }
        return true
    }
    /// Who is using the tools right now: "Claude" (connector), "Assistant", or nil (you / an add-on button).
    static var source: String?
    private static var batches: [String: (id: String, t: Date)] = [:]
    /// One batch per page per burst of work (marks made within two minutes are kept or removed together).
    static func floatBatch(_ doc: String, _ page: Int) -> String? {
        guard let src = source, Settings.shared.t.aiFloat else { return nil }
        let k = "\(doc)#\(page)"
        if let b = batches[k], Date().timeIntervalSince(b.t) < 120 { batches[k] = (b.id, Date()); return b.id }
        let id = src + ":" + UID.make()
        batches[k] = (id, Date())
        return id
    }
    static var natural: Bool { Settings.shared.t.aiNatural }
    static func pageIndex(_ a: [String: Any], _ nb: Notebook) -> Int? {
        // no page given: the page the user is looking at (when it's this notebook on screen), else the first
        var cur = 0
        if int(a, "page") == nil, case .doc(let id) = lib.view, let e = editor(id), e.nb.pages.count == nb.pages.count, (str(a, "notebook") == nil || doc(a)?.id == id) { cur = e.curPage }
        let p = (int(a, "page") ?? cur + 1) - 1
        return p >= 0 && p < nb.pages.count ? p : nil
    }
    static func color(_ a: [String: Any], _ def: String) -> String {
        guard var c = str(a, "color") else { return def }
        let named = ["black": "#1d1d1f", "blue": "#0a84ff", "red": "#ff3b30", "green": "#34c759", "orange": "#ff9500", "purple": "#af52de",
                     "yellow": "#ffd60a", "pink": "#ff2d55", "gray": "#8e8e93", "white": "#ffffff"]
        if let n = named[c.lowercased()] { return n }
        if !c.hasPrefix("#") { c = "#" + c }
        return c
    }
    /// Points as [[x,y], …] (or a flat [x,y,x,y]) → stroke data, filled in so lines are smooth.
    static func points(_ any: Any?) -> [Double] {
        var xy: [(Double, Double)] = []
        if let arr = any as? [Any] {
            if let pairs = arr as? [[Any]] {
                for p in pairs where p.count >= 2 { if let x = (p[0] as? NSNumber)?.doubleValue, let y = (p[1] as? NSNumber)?.doubleValue { xy.append((x, y)) } }
            } else {
                let f = arr.compactMap { ($0 as? NSNumber)?.doubleValue }
                var i = 0; while i + 1 < f.count { xy.append((f[i], f[i + 1])); i += 2 }
            }
        }
        guard !xy.isEmpty else { return [] }
        var P: [Double] = []
        for (x, y) in xy { P += [x, y, 0.5] }
        return Geo.resample(P, 2)
    }
    static func pageText(_ it: Item, _ nb: Notebook, _ i: Int) -> String {
        let p = nb.pages[i]
        var out = "Page \(i + 1) of \(nb.pages.count) — 800 × \(Int(p.height)) units\n"
        if p.booklet { out += "Booklet: two pages side by side, left x 0–400, right x 400–800 (fold at 400); everything on it is drawn at half size, so pen widths and text sizes are halved\n" }
        if let ai = Brain.load(it.url)?.pages[p.id], !ai.title.isEmpty { out += "Title: \(ai.title)\n"; if let s = ai.summary { out += "About: \(s)\n" } }
        let ocr = OCR.load(it.url)[p.id]?.lines ?? []
        if !ocr.isEmpty {
            out += "Handwriting (x0,y0,x1,y1: text):\n"
            for l in ocr { out += "  \(l.box.map { String(Int($0)) }.joined(separator: ",")): \(l.text)\n" }
        }
        let texts = p.images.filter { $0.kind == "text" }
        if !texts.isEmpty {
            out += "Typed text boxes:\n"
            for o in texts { out += "  \(Int(o.x)),\(Int(o.y)),\(Int(o.x + o.w)),\(Int(o.y + o.h)): \(o.text ?? "")\n" }
        }
        let pics = p.images.filter { $0.kind != "text" }.count
        out += "Ink strokes: \(p.strokes.count)" + (pics > 0 ? ", pictures: \(pics)" : "") + "\n"
        if ocr.isEmpty && !p.strokes.isEmpty { out += "(Handwriting not read yet — look at the image.)\n" }
        let used = p.strokes.map { Geo.ptsBox($0.pts) } + p.images.map { [$0.x, $0.y, $0.x + $0.w, $0.y + $0.h] }
        if let lowest = used.map({ $0[3] }).max() { out += "Lowest used y: \(Int(lowest)) — free space below that.\n" } else { out += "The page is empty.\n" }
        return out
    }

    // MARK: the tools
    static let all: [ToolDef] = [
        ToolDef(name: "list_notebooks", about: "List notebooks and folders (with descriptions and topics). Optional folder to look inside.",
                params: ["folder": ["type": "string", "description": "Folder name (optional)"]], required: []) { a in
            var lines: [String] = []
            for it in lib.items.values.sorted(by: { $0.id.localizedStandardCompare($1.id) == .orderedAscending }) {
                if let f = str(a, "folder"), !(it.id.lowercased().hasPrefix(f.lowercased() + "/") || it.parent.flatMap { lib.items[$0]?.name.lowercased() } == f.lowercased()) { continue }
                var s = "- [\(it.type.rawValue)] \(it.id)"
                if Locks.blocked(it.id) { lines.append(s + " (locked)"); continue }
                if it.isDoc {
                    let n = editor(it.id)?.nb.pages.count ?? it.pages
                    s += " (\(n) page\(n == 1 ? "" : "s"))"
                    if let ai = AICache.shared.info[it.id] { if !ai.summary.isEmpty { s += " — \(ai.summary)" }; if !ai.tags.isEmpty { s += " #" + ai.tags.joined(separator: " #") } }
                }
                lines.append(s)
            }
            if case .doc(let id) = lib.view { lines.insert("Open on screen: \(id)", at: 0) }
            return ToolResult(text: lines.isEmpty ? "No notebooks." : lines.joined(separator: "\n"))
        },
        ToolDef(name: "search", about: "Search all notes: handwriting (read on the iPad), typed text, PDF text, titles, comments.",
                params: ["query": ["type": "string"]], required: ["query"],
                later: { a in
            // off the main thread: the app stays usable while it looks
            guard let q = str(a, "query") else { return .fail("Give a query.") }
            return found(q, await Search.find(q, docs: lib.allDocs.filter { !Locks.blocked($0.id) }))
        }) { a in
            guard let q = str(a, "query") else { return .fail("Give a query.") }
            return found(q, Search.run(q, docs: lib.allDocs.filter { !Locks.blocked($0.id) }))
        },
        ToolDef(name: "read_page", about: "Read one page: its recognized handwriting with positions, typed text, free space, and a picture of the page.",
                params: ["notebook": ["type": "string", "description": "Name or id; omit for the one on screen"], "page": ["type": "integer", "description": "1-based"]], required: []) { a in
            guard let it = doc(a) else { return .fail("Notebook not found. Use list_notebooks.") }
            let nb = notebook(it)
            guard let i = pageIndex(a, nb) else { return .fail("That page doesn't exist (it has \(nb.pages.count)).") }
            let img = PageRenderer.image(page: nb.pages[i], nb: nb, pkg: it.url, width: 800)
            let fl = nb.pages[i].strokes.filter { $0.ai != nil }.count + nb.pages[i].images.filter { $0.ai != nil }.count
            return ToolResult(text: "\(it.id)\n" + pageText(it, nb, i) + (fl > 0 ? "\nYour earlier marks on this page are still floating (not kept yet by the user): \(fl) item\(fl == 1 ? "" : "s"). They're in the picture." : ""), image: img)
        },
        ToolDef(name: "read_notebook", about: "Read a whole notebook as text: contents, summary and every page's handwriting.",
                params: ["notebook": ["type": "string"]], required: []) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            let nb = notebook(it)
            var s = "\(it.id) — \(nb.pages.count) pages\n"
            if let ai = Brain.load(it.url) {
                if !ai.summary.isEmpty { s += "Summary: \(ai.summary)\n" }
                if let o = ai.outline, !o.isEmpty { s += "Contents:\n" + o.map { String(repeating: "  ", count: $0.level - 1) + "- \($0.title) (p\($0.page + 1))" }.joined(separator: "\n") + "\n" }
            }
            let ocr = OCR.load(it.url)
            for (i, p) in nb.pages.enumerated() {
                let t = (ocr[p.id]?.lines.map(\.text) ?? []) + p.images.filter { $0.kind == "text" }.compactMap(\.text)
                s += "\n--- Page \(i + 1) ---\n" + (t.isEmpty ? (p.strokes.isEmpty ? "(blank)" : "(drawing or not read yet)") : t.joined(separator: "\n"))
                if s.count > 30000 { s += "\n…"; break }
            }
            return ToolResult(text: s)
        },
        ToolDef(name: "open_notebook", about: "Show a notebook (and page) on the iPad's screen.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"]], required: ["notebook"]) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            lib.openDoc(it.id)
            if let p = int(a, "page") {
                Jump.pending = (it.id, max(0, p - 1), nil)          // opening it now; or it's already open:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if let c = editor(it.id)?.canvas { c.jump(page: max(0, p - 1), y: nil); if Jump.pending?.0 == it.id { Jump.pending = nil } } }
            }
            return ToolResult(text: "Opened \(it.id).")
        },
        ToolDef(name: "write_text", about: "Type text onto a page at x,y (top-left of the text box). Supports several lines.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "x": ["type": "number"], "y": ["type": "number"], "text": ["type": "string"],
                         "size": ["type": "number", "description": "Font size, default 18"], "color": ["type": "string"], "width": ["type": "number", "description": "Box width, default to the right margin"]],
                required: ["text", "x", "y"]) { a in
            guard let it = doc(a), let text = str(a, "text") else { return .fail("Need a notebook and text.") }
            let nb = notebook(it)
            guard let i = pageIndex(a, nb) else { return .fail("No such page.") }
            let x = num(a, "x") ?? 60, y = num(a, "y") ?? 60, size = num(a, "size") ?? 18
            let w = num(a, "width") ?? max(80, Double(Ink.PW) - 40 - x)
            let lines = Double(text.split(separator: "\n", omittingEmptySubsequences: false).count)
            let o = PageObject(kind: "text", x: x, y: y, w: w, h: max(size * 1.3, lines * size * 1.35), text: text, size: size, color: color(a, "#1d1d1f"))
            edit(it, page: i, "AI wrote") { $0.images.append(o) }
            return ToolResult(text: "Wrote on page \(i + 1) at \(Int(x)),\(Int(y)).")
        },
        ToolDef(name: "handwrite", about: "Write text in ink at x,y (top-left), in natural-looking handwriting (uneven, slanted, pressure). Prefer this over write_text in handwritten notes. What you write floats above the page until the user keeps it.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "x": ["type": "number"], "y": ["type": "number"], "text": ["type": "string"],
                         "size": ["type": "number", "description": "Capital letter height, default 18"], "color": ["type": "string"], "width": ["type": "number", "description": "Pen width, default 2"],
                         "max_width": ["type": "number", "description": "Wrap after this width, default to the right margin"],
                         "neat": ["type": "boolean", "description": "Font-perfect letters instead of natural handwriting (default false)"]], required: ["text", "x", "y"]) { a in
            guard let it = doc(a), let text = str(a, "text") else { return .fail("Need a notebook and text.") }
            let nb = notebook(it)
            guard let i = pageIndex(a, nb) else { return .fail("No such page.") }
            let x = num(a, "x") ?? 60, y = num(a, "y") ?? 60, size = num(a, "size") ?? 18
            let maxW = num(a, "max_width") ?? max(60, Double(Ink.PW) - 40 - x)
            let neat = (a["neat"] as? Bool) == true || !natural
            let flat: [[Double]] = neat ? InkFont.strokes(text, x: x, y: y, size: size, maxWidth: maxW).map { Geo.resample($0.flatMap { [$0.0, $0.1, 0.5] }, 1.5) }
                                        : Hand.write(text, x: x, y: y, size: size, maxWidth: maxW)
            let made: [Stroke] = flat.filter { $0.count >= 6 }.map { pts in
                var st = Stroke(); st.tool = "pen"; st.color = color(a, "#1d1d1f"); st.w = num(a, "width") ?? max(1.4, size / 9)
                if neat { st.shape = true }
                st.pts = pts
                return st
            }
            edit(it, page: i, "AI wrote") { $0.strokes += made }
            let bottom = made.map { Geo.ptsBox($0.pts)[3] }.max() ?? y
            return ToolResult(text: "Wrote in ink on page \(i + 1) (\(Int(x)),\(Int(y)) to y \(Int(bottom))).")
        },
        ToolDef(name: "draw", about: "Draw ink strokes with the pen, pencil or highlighter. strokes = list of strokes, each a list of [x,y] points.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"],
                         "strokes": ["type": "array", "items": ["type": "array", "items": ["type": "array", "items": ["type": "number"]]]],
                         "color": ["type": "string"], "width": ["type": "number", "description": "Pen width, default 2.2"],
                         "tool": ["type": "string", "enum": ["pen", "highlighter"]]], required: ["strokes"]) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            let nb = notebook(it)
            guard let i = pageIndex(a, nb) else { return .fail("No such page.") }
            let tool = str(a, "tool") ?? "pen"
            var made: [Stroke] = []
            for s in (a["strokes"] as? [Any]) ?? [] {
                let P = points(s)
                guard !P.isEmpty else { continue }
                var st = Stroke()
                st.tool = tool == "highlighter" ? "hl" : "pen"
                st.color = color(a, st.tool == "hl" ? "#ffd60a" : "#1d1d1f")
                st.w = num(a, "width") ?? (st.tool == "hl" ? 22 : 2.2)
                st.pts = P
                made.append(st)
            }
            guard !made.isEmpty else { return .fail("No points to draw.") }
            edit(it, page: i, "AI drew") { $0.strokes += made }
            return ToolResult(text: "Drew \(made.count) stroke\(made.count == 1 ? "" : "s") on page \(i + 1).")
        },
        ToolDef(name: "draw_shape", about: "Draw a shape by hand: line, arrow, rect, ellipse (x1,y1 to x2,y2 is the line or the bounding box). Looks hand-drawn (slight wobble, overshoot, loops that don't quite close) unless neat is true. Good for circling work, underlining, boxing an answer, arrows to a margin note.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "shape": ["type": "string", "enum": ["line", "arrow", "rect", "ellipse"]],
                         "x1": ["type": "number"], "y1": ["type": "number"], "x2": ["type": "number"], "y2": ["type": "number"],
                         "color": ["type": "string"], "width": ["type": "number"],
                         "neat": ["type": "boolean", "description": "Ruler-perfect instead of hand-drawn (default false)"]], required: ["shape", "x1", "y1", "x2", "y2"]) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            let nb = notebook(it)
            guard let i = pageIndex(a, nb), let x1 = num(a, "x1"), let y1 = num(a, "y1"), let x2 = num(a, "x2"), let y2 = num(a, "y2") else { return .fail("Need page and coordinates.") }
            var polys: [[(Double, Double)]] = []
            switch str(a, "shape") ?? "line" {
            case "rect": polys = [[(x1, y1), (x2, y1), (x2, y2), (x1, y2), (x1, y1)]]
            case "ellipse":
                let cx = (x1 + x2) / 2, cy = (y1 + y2) / 2, rx = abs(x2 - x1) / 2, ry = abs(y2 - y1) / 2
                polys = [(0...72).map { k in let t = Double(k) / 72 * 2 * .pi; return (cx + rx * cos(t), cy + ry * sin(t)) }]
            case "arrow":
                let ang = atan2(y2 - y1, x2 - x1), h = max(10, min(22, hypot(x2 - x1, y2 - y1) * 0.18))
                polys = [[(x1, y1), (x2, y2)], [(x2 - h * cos(ang - 0.45), y2 - h * sin(ang - 0.45)), (x2, y2), (x2 - h * cos(ang + 0.45), y2 - h * sin(ang + 0.45))]]
            default: polys = [[(x1, y1), (x2, y2)]]
            }
            let neat = (a["neat"] as? Bool) == true || !natural
            let flat: [[Double]] = neat ? polys.map { Geo.resample($0.flatMap { [$0.0, $0.1, 0.5] }, 2) }
                                        : Hand.shape(str(a, "shape") ?? "line", x1, y1, x2, y2)
            let made: [Stroke] = flat.map { pts in
                var st = Stroke(); st.tool = "pen"; st.color = color(a, "#1d1d1f"); st.w = num(a, "width") ?? 2.2
                st.shape = true
                st.pts = pts
                return st
            }
            edit(it, page: i, "AI drew a shape") { $0.strokes += made }
            return ToolResult(text: "Drew a \(str(a, "shape") ?? "line") on page \(i + 1).")
        },
        ToolDef(name: "highlight", about: "Highlight an area of a page (e.g. a line of handwriting from read_page).",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "x1": ["type": "number"], "y1": ["type": "number"], "x2": ["type": "number"], "y2": ["type": "number"], "color": ["type": "string"]],
                required: ["x1", "y1", "x2", "y2"]) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            let nb = notebook(it)
            guard let i = pageIndex(a, nb), let x1 = num(a, "x1"), let y1 = num(a, "y1"), let x2 = num(a, "x2"), let y2 = num(a, "y2") else { return .fail("Need page and box.") }
            var st = Stroke(); st.tool = "hl"; st.color = color(a, "#ffd60a"); st.w = max(8, abs(y2 - y1)); st.cap = "flat"
            let cy = (y1 + y2) / 2
            st.pts = Geo.resample([min(x1, x2), cy, 0.5, max(x1, x2), cy, 0.5], 2)
            edit(it, page: i, "AI highlighted") { $0.strokes.insert(st, at: 0) }
            return ToolResult(text: "Highlighted on page \(i + 1).")
        },
        ToolDef(name: "erase", about: "Erase ink and text boxes that lie inside a box on a page.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "x1": ["type": "number"], "y1": ["type": "number"], "x2": ["type": "number"], "y2": ["type": "number"]],
                required: ["x1", "y1", "x2", "y2"]) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            let nb = notebook(it)
            guard let i = pageIndex(a, nb), let x1 = num(a, "x1"), let y1 = num(a, "y1"), let x2 = num(a, "x2"), let y2 = num(a, "y2") else { return .fail("Need page and box.") }
            let r = [min(x1, x2), min(y1, y2), max(x1, x2), max(y1, y2)]
            var n = 0
            edit(it, page: i, "AI erased") { p in
                let before = p.strokes.count + p.images.count
                p.strokes.removeAll { Tools.inside(Geo.ptsBox($0.pts), r) }
                p.images.removeAll { Tools.inside([$0.x, $0.y, $0.x + $0.w, $0.y + $0.h], r) }
                n = before - p.strokes.count - p.images.count
            }
            return ToolResult(text: "Erased \(n) item\(n == 1 ? "" : "s") (undo on the iPad brings them back).")
        },
        ToolDef(name: "add_page", about: "Add a blank page (after the given page, or at the end).",
                params: ["notebook": ["type": "string"], "after": ["type": "integer"]], required: []) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            if let ed = editor(it.id) { ed.addPage(after: int(a, "after").map { $0 - 1 }); return ToolResult(text: "Added page \(ed.nb.pages.count > 0 ? (int(a, "after") ?? ed.nb.pages.count - 1) + 1 : 1).") }
            var at = 0
            let ok = NotebookFile.update(it.url) { nb in
                let p = nb.newPage()
                at = min(int(a, "after") ?? nb.pages.count, nb.pages.count)
                nb.pages.insert(p, at: at); return true
            }
            return ok ? ToolResult(text: "Added page \(at + 1).") : .fail("Couldn't change that notebook.")
        },
        ToolDef(name: "create_notebook", about: "Make a new notebook (optionally in a folder).",
                params: ["name": ["type": "string"], "folder": ["type": "string"], "open": ["type": "boolean"]], required: ["name"]) { a in
            guard let name = str(a, "name") else { return .fail("Need a name.") }
            let pid = str(a, "folder").flatMap { f in lib.items.values.first { ($0.type == .folder || $0.type == .group) && ($0.name.lowercased() == f.lowercased() || $0.id == f) }?.id }
            guard let id = lib.newNotebook(name, in: pid, paper: nil) else { return .fail("Couldn't make it.") }
            if (a["open"] as? Bool) == true { lib.openDoc(id) }
            return ToolResult(text: "Made \(id).")
        },
        ToolDef(name: "import_file", about: "Import a PDF or picture as a new notebook. Either give url (the app downloads it; Google Drive/Dropbox/OneDrive share links work) or send the file as data_base64. Big files: split the base64 into pieces under 700 KB and send them with the same name, part 1..parts.",
                params: ["name": ["type": "string"], "folder": ["type": "string", "description": "Folder or group name or id"],
                         "url": ["type": "string"], "data_base64": ["type": "string"],
                         "part": ["type": "integer"], "parts": ["type": "integer"], "open": ["type": "boolean"]], required: ["name"]) { a in
            guard let name = str(a, "name") else { return .fail("Need a name.") }
            var pid: String? = nil
            if let f = str(a, "folder") {
                let q = f.lowercased()
                let fs = lib.items.values.filter { $0.type == .folder || $0.type == .group }
                pid = (fs.first { $0.id == f || $0.name.lowercased() == q } ?? fs.first { $0.name.lowercased().hasPrefix(q) } ?? fs.first { $0.name.lowercased().contains(q) })?.id
                if pid == nil { return .fail("No folder called \(f).") }
            }
            let open = (a["open"] as? Bool) == true
            if let u = str(a, "url") {
                Importer.link(u, name: name, folder: pid, open: open)
                return ToolResult(text: "Downloading \(name) into \(pid.flatMap { lib.items[$0]?.name } ?? "the library"). Check list_notebooks in a few seconds.")
            }
            guard let b = str(a, "data_base64"), let data = Data(base64Encoded: b, options: .ignoreUnknownCharacters) else { return .fail("Give url or data_base64.") }
            let total = max(1, (a["parts"] as? Int) ?? 1), part = max(1, (a["part"] as? Int) ?? 1)
            do {
                guard let id = try Importer.piece(name + "|" + (pid ?? ""), part: part, of: total, data, name: name, folder: pid) else {
                    return ToolResult(text: "Got part \(part) of \(total).")
                }
                if open { lib.openDoc(id) }
                UIState.shared.say("Imported \(lib.items[id]?.name ?? name)")
                return ToolResult(text: "Imported as \(id).")
            } catch { return .fail((error as? Importer.Fail)?.text ?? "Import failed.") }
        },
        ToolDef(name: "export_notebook", about: "Export a notebook as a PDF (ink, paper, pictures). Returns a download link (good for an hour) you can fetch or give to the user. Optional pages like \"1-3,5\". as: \"base64\" returns the bytes in the reply instead, in parts (call again with part 2, 3… until part == parts).",
                params: ["notebook": ["type": "string"], "pages": ["type": "string"], "as": ["type": "string", "enum": ["link", "base64"]], "part": ["type": "integer"]], required: ["notebook"],
                later: { a in
            guard str(a, "as") != "base64", let it = doc(a) else { return run("export_notebook", a.merging(["as": "base64"]) { $1 }) }
            guard Remote.shared.state == "Connected", !Remote.shared.base.isEmpty else { return run("export_notebook", a.merging(["as": "base64"]) { $1 }) }
            let first = run("export_notebook", a.merging(["as": "base64", "part": 1]) { $1 })
            guard !first.isError, let j = try? JSONSerialization.jsonObject(with: Data(first.text.utf8)) as? [String: Any], let parts = j["parts"] as? Int else { return first }
            var b64 = j["data_base64"] as? String ?? ""
            if parts > 1 { for k in 2...parts { let r = run("export_notebook", a.merging(["as": "base64", "part": k]) { $1 }); if let jj = try? JSONSerialization.jsonObject(with: Data(r.text.utf8)) as? [String: Any] { b64 += jj["data_base64"] as? String ?? "" } } }
            guard let data = Data(base64Encoded: b64) else { return .fail("Export failed.") }
            let name = (j["name"] as? String ?? it.name + ".pdf")
            var c = URLComponents(string: Remote.shared.base + "/up/" + Remote.shared.key)
            c?.queryItems = [URLQueryItem(name: "dir", value: "out"), URLQueryItem(name: "name", value: name)]
            guard let url = c?.url else { return .fail("No connector address.") }
            var req = URLRequest(url: url); req.httpMethod = "POST"; req.setValue("application/pdf", forHTTPHeaderField: "Content-Type"); req.timeoutInterval = 45
            do {
                let (d, _) = try await URLSession.shared.upload(for: req, from: data)
                guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any], let link = o["link"] as? String else { return .fail("Upload failed.") }
                return ToolResult(text: "\(name) (\(data.count / 1024) KB): \(link)\nThe link works for an hour.")
            } catch { return .fail("Couldn't upload the PDF: \(error.localizedDescription)") }
        }) { a in
            guard let it = doc(a) else { return .fail("Not found.") }
            let part = max(1, (a["part"] as? Int) ?? 1)
            let key = it.id + "|" + (str(a, "pages") ?? "")
            if part == 1 || Exports.cache[key] == nil {
                editor(it.id)?.flush()
                let nb = notebook(it)
                var pages = Array(nb.pages.indices)
                if let spec = str(a, "pages") {
                    var pick: [Int] = []
                    for r in spec.split(separator: ",") {
                        let ends = r.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                        if ends.count == 2, ends[0] <= ends[1] { pick += Array(ends[0]...ends[1]).map { $0 - 1 } } else if let n = ends.first { pick.append(n - 1) }
                    }
                    pages = pick.filter { nb.pages.indices.contains($0) }
                    if pages.isEmpty { return .fail("No such pages.") }
                }
                Exports.cache[key] = Exporter.pdf(nb, pkg: it.url, pages: pages, o: ExportOptions()).base64EncodedString()
            }
            let b = Exports.cache[key] ?? ""
            let size = 700_000, total = max(1, (b.count + size - 1) / size)
            guard part <= total else { return .fail("Only \(total) parts.") }
            let lo = b.index(b.startIndex, offsetBy: (part - 1) * size), hi = b.index(lo, offsetBy: min(size, b.distance(from: lo, to: b.endIndex)))
            if part == total { Exports.cache[key] = nil }
            let out: [String: Any] = ["name": Exporter.fsafe(it.name) + ".pdf", "part": part, "parts": total, "data_base64": String(b[lo..<hi])]
            let j = (try? JSONSerialization.data(withJSONObject: out)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            return ToolResult(text: j)
        },
        ToolDef(name: "rename", about: "Rename a notebook or folder.", params: ["notebook": ["type": "string"], "name": ["type": "string"]], required: ["notebook", "name"]) { a in
            guard let it = doc(a) ?? str(a, "notebook").flatMap({ q in lib.items.values.first { $0.name.lowercased() == q.lowercased() } }), let n = str(a, "name") else { return .fail("Not found.") }
            return lib.rename(it.id, to: n).map { ToolResult(text: "Renamed to \($0).") } ?? .fail("Couldn't rename.")
        },
        ToolDef(name: "move", about: "Move a notebook into a folder (folder empty = top of the library).", params: ["notebook": ["type": "string"], "folder": ["type": "string"]], required: ["notebook"]) { a in
            guard let it = doc(a) else { return .fail("Not found.") }
            let pid = str(a, "folder").flatMap { f in lib.items.values.first { ($0.type == .folder || $0.type == .group) && ($0.name.lowercased() == f.lowercased() || $0.id == f) }?.id }
            lib.move(it.id, to: pid)
            return ToolResult(text: "Moved.")
        },
        ToolDef(name: "add_comment", about: "Pin a comment in the margin of a page at height y.",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"], "y": ["type": "number"], "text": ["type": "string"]], required: ["text"]) { a in
            guard let it = doc(a), let text = str(a, "text") else { return .fail("Need a notebook and text.") }
            let c = Comment(page: max(0, (int(a, "page") ?? 1) - 1), y: num(a, "y") ?? 100, text: text)
            if let ed = editor(it.id) { ed.nb.comments.append(c); ed.changed(); ed.canvas?.refreshMarks() }
            else if !NotebookFile.update(it.url, { $0.comments.append(c); return true }) { return .fail("Couldn't change that notebook.") }
            return ToolResult(text: "Comment added.")
        },
        ToolDef(name: "get_messages", about: "Messages the user typed to you from inside the app (AI panel → Send to: Connected AI). Returns the unread ones (with the notebook and page they were on) and marks them read. Check this when the user says they sent you something.",
                params: ["all": ["type": "boolean", "description": "Include ones already read (last 20)"]], required: []) { a in
            var box = Inbox.all
            let pick = (a["all"] as? Bool) == true ? Array(box.suffix(20)) : box.filter { !$0.read }
            guard !pick.isEmpty else { return ToolResult(text: "No new messages.") }
            for k in box.indices { box[k].read = true }
            Inbox.all = box
            let f = DateFormatter(); f.dateFormat = "MMM d, h:mm a"
            return ToolResult(text: pick.map { "- [\(f.string(from: $0.at))] on \($0.notebook), page \($0.page): \($0.text)" }.joined(separator: "\n"))
        },
        ToolDef(name: "reply_message", about: "Answer the user inside the app: your text appears in the AI panel of the notebook on screen (and as a banner).",
                params: ["text": ["type": "string"]], required: ["text"]) { a in
            guard let t = str(a, "text") else { return .fail("Give text.") }
            if case .doc(let id) = lib.view, let e = editor(id) {
                e.agent.append(AgentLine(role: "assistant", text: t)); e.chatRev += 1
                if e.fly != "ai" { e.aiUnread += 1 }   // a dot on the AI button; the panel doesn't jump open
            }
            UIState.shared.say("New message from your AI")
            return ToolResult(text: "Shown in the app.")
        },
        ToolDef(name: "get_strokes", about: "The raw pen strokes on a page (or inside an area, or the newest ones): each with tool, colour, width and its points [x, y, pressure]. For studying how the user draws (e.g. to tune an add-on).",
                params: ["notebook": ["type": "string"], "page": ["type": "integer"],
                         "area": ["type": "array", "items": ["type": "number"], "description": "[x0, y0, x1, y1] (optional)"],
                         "last": ["type": "integer", "description": "Only the newest N strokes (optional)"]], required: []) { a in
            guard let it = doc(a) else { return .fail("Notebook not found.") }
            let nb = notebook(it)
            guard let i = pageIndex(a, nb) else { return .fail("That page doesn't exist.") }
            var ss = nb.pages[i].strokes
            if let r = a["area"] as? [NSNumber], r.count == 4 {
                let q = r.map(\.doubleValue)
                ss = ss.filter { let b = Geo.ptsBox($0.pts); return b[0] >= q[0] - 2 && b[1] >= q[1] - 2 && b[2] <= q[2] + 2 && b[3] <= q[3] + 2 }
            }
            if let n = int(a, "last"), n > 0 { ss = Array(ss.suffix(n)) }
            guard !ss.isEmpty else { return ToolResult(text: "No strokes there.") }
            func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
            let out: [[String: Any]] = ss.prefix(60).map { s in
                var d: [String: Any] = ["id": s.id, "tool": s.tool, "color": s.color, "width": r1(s.w),
                                        "points": stride(from: 0, to: s.pts.count - 2, by: 3).map { [r1(s.pts[$0]), r1(s.pts[$0 + 1]), (s.pts[$0 + 2] * 100).rounded() / 100] }]
                if s.shape == true { d["clean"] = true }
                if let k = s.kind { d["kind"] = k }
                if s.ai != nil { d["floating"] = true }
                return d
            }
            let data = (try? JSONSerialization.data(withJSONObject: out)) ?? Data()
            return ToolResult(text: (ss.count > 60 ? "First 60 of \(ss.count) strokes.\n" : "") + (String(data: data, encoding: .utf8) ?? "[]"))
        },
        ToolDef(name: "get_selection", about: "What's selected on the iPad right now: its page, box and the handwriting inside it.", params: [:], required: []) { _ in
            guard case .doc(let id) = lib.view, !Locks.blocked(id), let ed = editor(id), let sel = ed.sel else { return ToolResult(text: "Nothing is selected.") }
            let lines = (OCR.load(ed.pkg)[ed.nb.pages[sel.page].id]?.lines ?? []).filter { l in
                l.box[0] >= sel.box[0] - 6 && l.box[2] <= sel.box[2] + 6 && l.box[1] >= sel.box[1] - 6 && l.box[3] <= sel.box[3] + 6 }
            return ToolResult(text: "\(id), page \(sel.page + 1), box \(sel.box.map { String(Int($0)) }.joined(separator: ",")), \(sel.strokes.count) strokes, \(sel.objects.count) objects\n" + lines.map(\.text).joined(separator: "\n"))
        },
        ToolDef(name: "select_area", about: "Select everything inside a box on the page on screen (the user then sees the selection bar).",
                params: ["page": ["type": "integer"], "x1": ["type": "number"], "y1": ["type": "number"], "x2": ["type": "number"], "y2": ["type": "number"]], required: ["x1", "y1", "x2", "y2"]) { a in
            guard case .doc(let id) = lib.view, !Locks.blocked(id), let ed = editor(id), let x1 = num(a, "x1"), let y1 = num(a, "y1"), let x2 = num(a, "x2"), let y2 = num(a, "y2") else { return .fail("Open a notebook first.") }
            let i = max(0, min(ed.nb.pages.count - 1, (int(a, "page") ?? ed.curPage + 1) - 1))
            ed.finishLasso([x1, y1, x2, y1, x2, y2, x1, y2], page: i)
            return ToolResult(text: ed.sel == nil ? "Nothing there." : "Selected.")
        },
        ToolDef(name: "go_to_page", about: "Scroll the notebook on screen to a page.", params: ["page": ["type": "integer"]], required: ["page"]) { a in
            guard case .doc(let id) = lib.view, !Locks.blocked(id), let ed = editor(id), let p = int(a, "page") else { return .fail("Open a notebook first.") }
            ed.canvas?.jump(page: max(0, min(ed.nb.pages.count - 1, p - 1)), y: nil)
            return ToolResult(text: "On page \(p).")
        },
        ToolDef(name: "set_pen", about: "Change the user's pen: color (name or #hex) and/or width.", params: ["color": ["type": "string"], "width": ["type": "number"]], required: []) { a in
            if a["color"] != nil { Settings.shared.t.pen.color = color(a, Settings.shared.t.pen.color) }
            if let w = num(a, "width") { Settings.shared.t.pen.w = max(0.6, min(16, w)) }
            return ToolResult(text: "Pen is now \(Settings.shared.t.pen.color), width \(Settings.shared.t.pen.w).")
        },
        ToolDef(name: "undo", about: "Undo the last change in the notebook open on screen.", params: [:], required: []) { _ in
            guard case .doc(let id) = lib.view, !Locks.blocked(id), let ed = editor(id) else { return .fail("No notebook open.") }
            ed.undo(); return ToolResult(text: "Undone.")
        },
    ]

    /// Built-in tools plus the add-ons' tools.
    static var everything: [ToolDef] { all + more + Addons.manage + Addons.shared.tools }
    static func run(_ name: String, _ args: [String: Any]) -> ToolResult {
        guard let t = everything.first(where: { $0.name == name }) else { return .fail("Unknown tool \(name).") }
        return t.run(args)
    }
    static func runAsync(_ name: String, _ args: [String: Any]) async -> ToolResult {
        guard let t = everything.first(where: { $0.name == name }) else { return .fail("Unknown tool \(name).") }
        if let l = t.later { return await l(args) }
        return t.run(args)
    }
}

/// PDFs being handed out in parts by export_notebook.
@MainActor enum Exports { static var cache: [String: String] = [:] }
