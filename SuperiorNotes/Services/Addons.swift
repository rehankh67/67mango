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
    var id: String
    var name: String
    var symbol: String = "puzzlepiece.extension"
    var about: String = ""
    var script: String
    var button: Bool = true
    var tools: [Tool]? = nil
    var on: Bool = true
}

@MainActor final class Addons: ObservableObject {
    static let shared = Addons()
    @Published private(set) var list: [Addon] = []
    let dir: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".Addons")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    init() { load(); if list.isEmpty { seed() } }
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
    /// Runs one function of an add-on's script with the tools available as app.call(…).
    func run(_ a: Addon, function fn: String, args: [String: Any]) -> ToolResult {
        guard let ctx = JSContext() else { return .fail("JavaScript isn't available.") }
        var log: [String] = []
        var failure: String?
        ctx.exceptionHandler = { _, e in failure = e?.toString() }
        let call: @convention(block) (String, JSValue) -> [String: Any] = { name, v in
            let r = Tools.run(name, (v.toDictionary() as? [String: Any]) ?? [:])
            return ["text": r.text, "isError": r.isError]
        }
        let say: @convention(block) (String) -> Void = { UIState.shared.say($0) }
        let printf: @convention(block) (String) -> Void = { log.append($0) }
        let app = JSValue(newObjectIn: ctx)!
        app.setObject(call, forKeyedSubscript: "call" as NSString)
        app.setObject(say, forKeyedSubscript: "say" as NSString)
        ctx.setObject(app, forKeyedSubscript: "app" as NSString)
        let console = JSValue(newObjectIn: ctx)!
        console.setObject(printf, forKeyedSubscript: "log" as NSString)
        ctx.setObject(console, forKeyedSubscript: "console" as NSString)
        ctx.evaluateScript(a.script)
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
    func press(_ a: Addon) {
        var ctx: [String: Any] = [:]
        if case .doc(let id) = Library.shared.view { ctx["notebook"] = id; ctx["page"] = (Tools.editor(id)?.curPage ?? 0) + 1 }
        let r = run(a, function: "run", args: ctx)
        if r.isError { UIState.shared.say(r.text) }
    }

    /// Tools the add-ons add, offered to Claude like the built-in ones.
    var tools: [ToolDef] {
        list.filter(\.on).flatMap { a in (a.tools ?? []).map { t in
            ToolDef(name: "addon_" + Addons.slug(t.name), about: "[\(a.name) add-on] " + t.about,
                    params: (t.params ?? [:]).mapValues { ["type": "string", "description": $0] as [String: Any] }, required: []) { args in
                Addons.shared.run(a, function: t.name, args: args)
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
            Install or update an add-on. script is JavaScript. Define run(ctx) for its button (ctx.notebook, ctx.page = what's on screen) \
            and one function per entry in tools (called with an args object). Inside, app.call(toolName, args) runs any built-in tool \
            (read_page, write_text, draw, draw_shape, highlight, search, …) and returns {text, isError}; app.say(text) shows a message; \
            console.log(…) is returned to you. symbol is an SF Symbol name. Keep scripts short and synchronous.
            """,
                params: ["name": ["type": "string"], "script": ["type": "string"], "symbol": ["type": "string"], "about": ["type": "string"],
                         "button": ["type": "boolean", "description": "Show a button in the More menu (default true)"],
                         "tools": ["type": "array", "items": ["type": "object", "properties": ["name": ["type": "string"], "about": ["type": "string"],
                                                                                                "params": ["type": "object", "description": "param name → description"]]]]],
                required: ["name", "script"]) { a in
            guard let name = a["name"] as? String, let script = a["script"] as? String else { return .fail("Need name and script.") }
            let tools = (a["tools"] as? [[String: Any]])?.compactMap { t -> Addon.Tool? in
                guard let n = t["name"] as? String else { return nil }
                return Addon.Tool(name: n, about: t["about"] as? String ?? "", params: (t["params"] as? [String: Any])?.mapValues { "\($0)" })
            }
            let ad = Addon(id: slug(name), name: name, symbol: a["symbol"] as? String ?? "puzzlepiece.extension", about: a["about"] as? String ?? "",
                           script: script, button: a["button"] as? Bool ?? true, tools: tools)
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
