import UIKit
import JavaScriptCore

/// Add-ons: small JavaScript programs that use the same tools Claude does (read pages, write, draw, search…).
/// Anyone — you, or Claude through the connector — can make one. An add-on can be a button (in the More menu,
/// with its own SF Symbol, like a Fusion add-in) and/or new tools that Claude can call.
///
///   function run(ctx) { … }            // the button: ctx.notebook, ctx.page
///   function my_tool(args) { … }       // a tool listed in "tools"
///   app.call("draw", {...})            // any built-in tool → {text, isError}
///   app.say("Done")                    // a message on screen
struct Addon: Codable, Identifiable, Hashable {
    struct Tool: Codable, Hashable { var name: String; var about: String; var params: [String: String]? = nil }
    /// Extra buttons: each runs one function of the script with {notebook, page}.
    struct Button: Codable, Hashable { var name: String; var symbol: String; var function: String }
    var id: String
    var name: String
    var symbol: String = "puzzlepiece.extension"
    var about: String = ""
    var script: String
    var button: Bool = true
    var tools: [Tool]? = nil
    var on: Bool = true
    var buttons: [Button]? = nil
    var builtin: Bool? = nil
    /// The script defines onStroke(s): called after each pen stroke; return {replace: [...]} to swap it for clean ink.
    var watchesStrokes: Bool { script.contains("function onStroke") }
}

@MainActor final class Addons: ObservableObject {
    static let shared = Addons()
    @Published private(set) var list: [Addon] = []
    let dir: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".Addons")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    init() {
        load()
        if list.isEmpty { seed() }
        // the add-ons that come with the app: install new ones, update changed ones (keeping on/off)
        for b in Addons.builtins {
            let have = list.first { $0.id == b.id }
            if have == nil || (have?.builtin != false && have?.script != b.script && (have?.builtin == true || b.id == "circuits")) { var x = b; x.on = have?.on ?? true; save(x) }
        }
    }
    func load() {
        let fs = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        list = fs.filter { $0.pathExtension == "json" }.compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(Addon.self, from: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    func save(_ a: Addon) {
        if let d = try? JSONEncoder().encode(a) { try? d.write(to: dir.appendingPathComponent(a.id + ".json"), options: .atomic) }
        load()
    }
    func remove(_ id: String) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(id + ".json")); load() }
    func toggle(_ id: String) { if var a = list.first(where: { $0.id == id }) { a.on.toggle(); save(a) } }
    static func slug(_ s: String) -> String {
        let t = s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }
        return String(String(t).split(separator: "_").joined(separator: "_").prefix(40))
    }

    // MARK: running
    private var contexts: [String: (String, JSContext)] = [:]       // add-on id → (script, context)
    private var log: [String] = []
    private var failure: String?
    var hooks: Bool { list.contains { $0.on && $0.watchesStrokes } }
    private func context(_ a: Addon) -> JSContext? {
        if let c = contexts[a.id], c.0 == a.script { return c.1 }
        guard let ctx = JSContext() else { return nil }
        ctx.exceptionHandler = { [weak self] _, e in self?.failure = e?.toString() }
        let call: @convention(block) (String, JSValue) -> [String: Any] = { name, v in
            let r = Tools.run(name, (v.toDictionary() as? [String: Any]) ?? [:])
            return ["text": r.text, "isError": r.isError]
        }
        let say: @convention(block) (String) -> Void = { UIState.shared.say($0) }
        let printf: @convention(block) (String) -> Void = { [weak self] in self?.log.append($0) }
        let app = JSValue(newObjectIn: ctx)!
        app.setObject(call, forKeyedSubscript: "call" as NSString)
        app.setObject(say, forKeyedSubscript: "say" as NSString)
        ctx.setObject(app, forKeyedSubscript: "app" as NSString)
        let console = JSValue(newObjectIn: ctx)!
        console.setObject(printf, forKeyedSubscript: "log" as NSString)
        ctx.setObject(console, forKeyedSubscript: "console" as NSString)
        failure = nil
        ctx.evaluateScript(a.script)
        if failure != nil { return ctx }
        contexts[a.id] = (a.script, ctx)
        return ctx
    }
    /// Calls an add-on's onStroke for a pen stroke just drawn. If one returns {replace: [...]}, the stroke is
    /// swapped for that ink (one undo step). Returns true when the stroke was replaced.
    private var recent: [(id: String, doc: String, page: Int, t: Date)] = []
    func onStroke(_ st: Stroke, page i: Int, editor ed: EditorController) -> Bool {
        let n = st.pts.count / 3
        guard n >= 2, i < ed.nb.pages.count else { return false }
        func xy(_ s: Stroke) -> [[Double]] { (0..<(s.pts.count / 3)).map { [s.pts[$0 * 3], s.pts[$0 * 3 + 1]] } }
        let pts = xy(st)
        let b = Geo.ptsBox(st.pts)
        // strokes you drew just before this one (for symbols made of several strokes)
        recent = recent.filter { Date().timeIntervalSince($0.t) < 6 && $0.doc == ed.itemID && $0.page == i }
        let pageStrokes = ed.nb.pages[i].strokes
        let rec: [[String: Any]] = recent.suffix(6).compactMap { r in
            pageStrokes.first { $0.id == r.id }.map { s in ["id": s.id, "points": xy(s), "box": Geo.ptsBox(s.pts)] }
        }
        // ends of clean ink nearby (to connect wires)
        let near = pageStrokes.filter { $0.id != st.id && $0.shape == true }.filter { s in
            let q = Geo.ptsBox(s.pts); return q[2] > b[0] - 40 && q[0] < b[2] + 40 && q[3] > b[1] - 40 && q[1] < b[3] + 40
        }
        let ends: [[Double]] = near.flatMap { s -> [[Double]] in let p = xy(s); return p.isEmpty ? [] : [p[0], p[p.count - 1]] }
        recent.append((st.id, ed.itemID, i, Date()))
        let ev: [String: Any] = ["points": pts, "box": b, "page": i + 1, "notebook": ed.itemID, "color": st.color, "width": st.w,
                                 "recent": rec, "ends": ends]
        for a in list where a.on && a.watchesStrokes {
            let et = Energy.begin(); defer { Energy.end("Add-ons", et) }
            guard let ctx = context(a), let f = ctx.objectForKeyedSubscript("onStroke"), !f.isUndefined else { continue }
            failure = nil
            guard let r = f.call(withArguments: [ev]), r.isObject, let d = r.toDictionary() as? [String: Any],
                  let rep = d["replace"] as? [[String: Any]], !rep.isEmpty, failure == nil else { continue }
            let gone = Set((d["remove"] as? [String]) ?? [])
            var made: [Stroke] = []
            for x in rep {
                let P = Tools.points(x["points"])
                guard !P.isEmpty else { continue }
                var ns = Stroke(); ns.tool = "pen"; ns.color = (x["color"] as? String) ?? st.color
                ns.w = (x["width"] as? NSNumber)?.doubleValue ?? st.w; ns.shape = (x["shape"] as? Bool) ?? true; ns.pts = P
                if (x["closed"] as? Bool) == true { ns.closed = true }
                made.append(ns)
            }
            guard !made.isEmpty, i < ed.nb.pages.count else { continue }
            let before = ed.snap(i)
            ed.nb.pages[i].strokes.removeAll { $0.id == st.id || gone.contains($0.id) }
            ed.nb.pages[i].strokes += made
            recent.removeAll { gone.contains($0.id) || $0.id == st.id }
            ed.push(i, before, (d["label"] as? String) ?? a.name)
            ed.changed()
            ed.canvas?.refresh(i)
            if let m = d["say"] as? String { UIState.shared.say(m) }
            return true
        }
        return false
    }
    /// Runs one function of an add-on's script with the tools available as app.call(…).
    func run(_ a: Addon, function fn: String, args: [String: Any]) -> ToolResult {
        log = []; failure = nil
        guard let ctx = context(a) else { return .fail("JavaScript isn't available.") }
        if let f = failure { return .fail("\(a.name): \(f)") }
        guard let fnv = ctx.objectForKeyedSubscript(fn), !fnv.isUndefined else { return .fail("\(a.name) has no function \(fn)().") }
        let out = fnv.call(withArguments: [args])
        if let f = failure { return .fail("\(a.name): \(f)" + (log.isEmpty ? "" : "\nlog: " + log.joined(separator: "\n"))) }
        var text = "Done."
        if let o = out, !o.isUndefined, !o.isNull {
            if o.isObject, let d = o.toObject(), JSONSerialization.isValidJSONObject(d), let j = try? JSONSerialization.data(withJSONObject: d), let t = String(data: j, encoding: .utf8) { text = t }
            else { text = o.toString() ?? "Done." }
        }
        if !log.isEmpty { text += "\nlog: " + log.joined(separator: "\n") }
        return ToolResult(text: text)
    }
    /// The button: runs run({notebook, page}) on the notebook on screen.
    func press(_ a: Addon, _ fn: String = "run") {
        var ctx: [String: Any] = [:]
        if case .doc(let id) = Library.shared.view { ctx["notebook"] = id; ctx["page"] = (Tools.editor(id)?.curPage ?? 0) + 1 }
        let r = run(a, function: fn, args: ctx)
        if r.isError { UIState.shared.say(r.text) }
    }

    /// Tools the add-ons add, offered to Claude like the built-in ones.
    var tools: [ToolDef] {
        list.filter(\.on).flatMap { a in (a.tools ?? []).map { t in
            ToolDef(name: "addon_" + Addons.slug(t.name), about: "[\(a.name) add-on] " + t.about,
                    params: (t.params ?? [:]).mapValues { ["type": "string", "description": $0] as [String: Any] }, required: []) { args in
                var args = args
                if args["notebook"] == nil, case .doc(let id) = Library.shared.view { args["notebook"] = id; args["page"] = args["page"] ?? (Tools.editor(id)?.curPage ?? 0) + 1 }
                return Addons.shared.run(a, function: t.name, args: args)
            }
        } }
    }

    /// Managing add-ons, for Claude.
    static let manage: [ToolDef] = [
        ToolDef(name: "list_addons", about: "List the installed add-ons (buttons and tools made by the user or by you).", params: [:], required: []) { _ in
            let l = Addons.shared.list
            return ToolResult(text: l.isEmpty ? "No add-ons." : l.map { "- \($0.id): \($0.name) [\($0.on ? "on" : "off")] symbol \($0.symbol) — \($0.about)" + (($0.tools ?? []).isEmpty ? "" : " tools: " + ($0.tools ?? []).map(\.name).joined(separator: ", ")) }.joined(separator: "\n"))
        },
        ToolDef(name: "get_addon", about: "Show an add-on's script.", params: ["id": ["type": "string"]], required: ["id"]) { a in
            guard let x = Addons.shared.list.first(where: { $0.id == (a["id"] as? String) }) else { return .fail("No such add-on.") }
            return ToolResult(text: x.script)
        },
        ToolDef(name: "install_addon", about: """
            Install or update an add-on. script is JavaScript. Define run(ctx) for its button (ctx.notebook, ctx.page = what's on screen), \
            more buttons via buttons [{name, symbol, function}], and optionally onStroke(s) — called after every pen stroke with \
            {points:[[x,y]…], box:[x0,y0,x1,y1], page, notebook, color, width, recent:[{id, points, box}] (strokes drawn in the last few \
            seconds), ends:[[x,y]] (ends of clean ink nearby)}; return {replace:[{points, width?, color?, closed?}], remove?:[ids of recent], label?, say?} \
            to swap the stroke for clean ink, or nothing to leave it. Keep onStroke fast. \
            and one function per entry in tools (called with an args object). Inside, app.call(toolName, args) runs any built-in tool \
            (read_page, write_text, draw, draw_shape, highlight, search, …) and returns {text, isError}; app.say(text) shows a message; \
            console.log(…) is returned to you. symbol is an SF Symbol name. Keep scripts short and synchronous.
            """,
                params: ["name": ["type": "string"], "script": ["type": "string"], "symbol": ["type": "string"], "about": ["type": "string"],
                         "button": ["type": "boolean", "description": "Show a button in the More menu (default true)"],
                         "buttons": ["type": "array", "description": "Extra buttons: {name, symbol, function}", "items": ["type": "object"]],
                         "tools": ["type": "array", "items": ["type": "object", "properties": ["name": ["type": "string"], "about": ["type": "string"],
                                                                                                "params": ["type": "object", "description": "param name → description"]]]]],
                required: ["name", "script"]) { a in
            guard let name = a["name"] as? String, let script = a["script"] as? String else { return .fail("Need name and script.") }
            let tools = (a["tools"] as? [[String: Any]])?.compactMap { t -> Addon.Tool? in
                guard let n = t["name"] as? String else { return nil }
                return Addon.Tool(name: n, about: t["about"] as? String ?? "", params: (t["params"] as? [String: Any])?.mapValues { "\($0)" })
            }
            var ad = Addon(id: slug(name), name: name, symbol: a["symbol"] as? String ?? "puzzlepiece.extension", about: a["about"] as? String ?? "",
                           script: script, button: a["button"] as? Bool ?? true, tools: tools)
            ad.buttons = (a["buttons"] as? [[String: Any]])?.compactMap { b in
                guard let n = b["name"] as? String, let f = b["function"] as? String else { return nil }
                return Addon.Button(name: n, symbol: b["symbol"] as? String ?? "circle", function: f)
            }
            guard let c = JSContext() else { return .fail("No JavaScript.") }
            var bad: String?
            c.exceptionHandler = { _, e in bad = e?.toString() }
            c.evaluateScript(script)
            if let bad { return .fail("The script has an error: \(bad)") }
            Addons.shared.save(ad)
            Remote.shared.announce()
            return ToolResult(text: "Installed \(ad.name) (\(ad.id)).")
        },
        ToolDef(name: "run_addon", about: "Run an add-on's button (or one of its functions) now.", params: ["id": ["type": "string"], "function": ["type": "string"], "args": ["type": "object"]], required: ["id"]) { a in
            guard let x = Addons.shared.list.first(where: { $0.id == (a["id"] as? String) }) else { return .fail("No such add-on.") }
            var args = a["args"] as? [String: Any] ?? [:]
            if args["notebook"] == nil, case .doc(let id) = Library.shared.view { args["notebook"] = id; args["page"] = (Tools.editor(id)?.curPage ?? 0) + 1 }
            return Addons.shared.run(x, function: a["function"] as? String ?? "run", args: args)
        },
        ToolDef(name: "remove_addon", about: "Delete an add-on.", params: ["id": ["type": "string"]], required: ["id"]) { a in
            guard let id = a["id"] as? String, Addons.shared.list.contains(where: { $0.id == id }) else { return .fail("No such add-on.") }
            Addons.shared.remove(id); Remote.shared.announce()
            return ToolResult(text: "Removed.")
        },
    ]

    /// Two examples so there's something to look at (and copy).
    private func seed() {
        save(Addon(id: "date_stamp", name: "Date stamp", symbol: "calendar.badge.clock", about: "Writes today's date at the top of the page.", script: """
            function run(ctx) {
              var d = new Date();
              var s = d.toLocaleDateString('en-US', { weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' });
              app.call('write_text', { notebook: ctx.notebook, page: ctx.page, x: 560, y: 24, text: s, size: 14, color: 'gray', width: 220 });
              app.say('Stamped ' + s);
            }
            """))
        save(Addon(id: "box_it", name: "Box the page title", symbol: "rectangle.dashed", about: "Draws a box around the first line of handwriting.", script: """
            function run(ctx) {
              var r = app.call('read_page', { notebook: ctx.notebook, page: ctx.page });
              var m = /\\n  (\\d+),(\\d+),(\\d+),(\\d+): /.exec(r.text);
              if (!m) { app.say('No handwriting read on this page yet'); return; }
              app.call('draw_shape', { notebook: ctx.notebook, page: ctx.page, shape: 'rect', x1: +m[1] - 8, y1: +m[2] - 6, x2: +m[3] + 8, y2: +m[4] + 6, color: 'blue' });
            }
            """))
    }
}
