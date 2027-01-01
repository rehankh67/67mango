import UIKit
import JavaScriptCore
import WebKit

// How an add-on runs, and why it can't do harm:
//
//  1. It's given a copy of what you allow: the numbers typed in its form, the size of the page, and (only if you say so)
//     the page's text or the stroke you drew. It's never given another notebook, a file, a setting or a key.
//  2. Anyone's add-on but the app's own runs in a process of its own (a hidden web page with nothing on it), in a worker
//     with the network taken away: by the page's rules (CSP), by a block list, and by removing the calls themselves.
//     A run has a time limit and is ended when it's over, so nothing keeps going in the background.
//  3. All it can hand back is a list of lines, text and short notes. The app checks every number, trims what's too much,
//     and draws it as one Undo step (AddonDrawing).

/// What one run gets.
struct AddonInput {
    var page: Int
    var at: CGPoint?
    var angle: Double
    var color: String
    var icon = false, preview = false
    /// Drawn round 0, 0 and placed by the app; otherwise in page coordinates.
    var local = true
    var arg: [String: Any] = [:]
    let unit: Double, height: Double, key: String, cell: Double
    let grid: Shapes.Grid?
    let selection: [Double]?
    let snaps: Bool
    let text: () -> String

    @MainActor init(nb: Notebook, item: Item, page i: Int, at: CGPoint? = nil, angle: Double = 0, color: String = "#1d1d1f", grid: Shapes.Grid? = nil, selection: [Double]? = nil, snaps: Bool = true) {
        let p = nb.pages[i]
        page = i; self.at = at; self.angle = angle; self.color = color; unit = max(1, p.bs ?? 1); height = p.height
        key = String(p.id.prefix(10)); self.grid = grid; self.selection = selection; self.snaps = snaps
        // a part is measured in squares of the paper, when they're a sensible size
        let g = grid.map { min($0.gx, $0.gy) * max(1, p.bs ?? 1) } ?? 18.82
        cell = g >= 12 && g <= 34 ? g : 18.82
        text = { Tools.pageText(item, nb, i) }
    }
    @MainActor init(_ ed: EditorController, page i: Int, at: CGPoint? = nil, angle: Double = 0, color: String? = nil, icon: Bool = false) {
        let grid = ed.pgrid(i), snaps = ed.t.gridsnap
        var p = at
        // a placed part's middle sits on the grid
        if let q = at, snaps, let g = grid, g.gx > 0, g.gy > 0 { p = CGPoint(x: g.ox + ((Double(q.x) - g.ox) / g.gx).rounded() * g.gx, y: g.oy + ((Double(q.y) - g.oy) / g.gy).rounded() * g.gy) }
        let it = Library.shared.items[ed.itemID]
        if let it { self.init(nb: ed.nb, item: it, page: i, at: p, angle: angle, color: color ?? ed.t.pen.color, grid: grid, selection: ed.sel?.page == i ? ed.sel?.box : nil, snaps: snaps) }
        else { self.init(nb: ed.nb, page: i, at: p, angle: angle, color: color ?? ed.t.pen.color, grid: grid, snaps: snaps) }
        self.icon = icon
    }
    /// For the little picture of what a button draws.
    init(icon nb: Notebook) { self.init(nb: nb, page: 0, at: nil, angle: 0, color: "#1d1d1f", grid: nil, snaps: true); icon = true }
    /// A notebook that isn't in the library (a picture, a test).
    init(nb: Notebook, page i: Int, at: CGPoint?, angle: Double, color: String, grid: Shapes.Grid?, snaps: Bool) {
        let p = nb.pages[i], u = max(1, p.bs ?? 1)
        page = i; self.at = at; self.angle = angle; self.color = color; unit = u; height = p.height; key = String(p.id.prefix(10)); self.grid = grid; selection = nil; self.snaps = snaps
        let g = grid.map { min($0.gx, $0.gy) * u } ?? 18.82
        cell = g >= 12 && g <= 34 ? g : 18.82; text = { "" }
    }

    @MainActor func json(_ a: Addon, _ fn: String) -> String {
        var p: [String: Any] = ["cell": local ? cell : cell / unit, "key": key, "ink": color, "lock": snaps]
        if let g = grid, snaps, !local { p["grid"] = ["gx": g.gx, "gy": g.gy, "ox": g.ox, "oy": g.oy] }
        if a.version == nil {
            p["page"] = page + 1; p["notebook"] = ""; p["rotate"] = angle
            if let q = at { p["x"] = Double(q.x); p["y"] = Double(q.y); p["tap"] = true }
        } else { p["page"] = ["width": Double(Ink.PW), "height": height, "number": page + 1] as [String: Any] }
        if icon { p["icon"] = true }; if preview { p["preview"] = true }
        let read = a.may("read")
        var top: [String: Any] = ["fn": fn, "ink": color, "store": a.store ?? [:], "widths": AddonRun.widths]
        if read { let t = text(); top["text"] = t; p["text"] = t; if let s = selection { p["selection"] = s } }
        for (k, v) in arg { p[k] = v }
        var o: [String: Double] = [:]; for q in a.options ?? [] { o[q.key] = a.option(q.key) }
        top["options"] = o; top["arg"] = p
        guard JSONSerialization.isValidJSONObject(top), let d = try? JSONSerialization.data(withJSONObject: top) else { return "{\"fn\":\"\"}" }
        return String(data: d, encoding: .utf8) ?? "{}"
    }
}

/// What came back from a run, checked.
struct AddonDrawing {
    var strokes: [Stroke] = []
    var erase: [[Double]] = []
    var unselect = false
    var say: String?
    var store: [(String, String?)] = []
    var mode: Bool?
    var ret: Any?
    var log: [String] = []
    var error: String?
    /// Something was too much and was left out.
    var trimmed = false

    static func hex(_ v: Any?) -> String? {
        guard let s = v as? String, s.count == 7 || s.count == 9, s.hasPrefix("#"), s.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
        return s.lowercased()
    }
    static let maxStrokes = 4000, maxPoints = 150_000

    /// Nothing in here is believed: numbers have to be numbers on or near the page, colours colours, and there's a limit to everything.
    static func read(_ json: String, _ input: AddonInput) -> AddonDrawing {
        var d = AddonDrawing()
        guard let o = (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])) as? [String: Any] else { d.error = "It didn't answer."; return d }
        d.error = (o["error"] as? String).map { String($0.prefix(300)) }
        d.log = (o["log"] as? [Any] ?? []).prefix(50).compactMap { ($0 as? String).map { String($0.prefix(300)) } }
        d.ret = o["ret"] is NSNull ? nil : o["ret"]
        guard d.error == nil else { return d }
        let co = cos(input.angle * .pi / 180), si = sin(input.angle * .pi / 180), k = input.local ? 1 / input.unit : 1, wk = 1 / input.unit
        let at = input.local ? input.at ?? .zero : .zero, turned = input.local && input.angle != 0
        func num(_ v: Any?) -> Double? { guard let n = (v as? NSNumber)?.doubleValue, n.isFinite, abs(n) < 20_000 else { return nil }; return n }
        func move(_ x: Double, _ y: Double) -> (Double, Double) {
            let q = turned ? (x * co - y * si, x * si + y * co) : (x, y)
            return (q.0 * k + Double(at.x), q.1 * k + Double(at.y))
        }
        var points = 0, chars = 0
        func add(_ s: Stroke) { if d.strokes.count < maxStrokes, points < maxPoints { points += s.pts.count / 3; d.strokes.append(s) } else { d.trimmed = true } }
        for any in (o["ops"] as? [Any] ?? []).prefix(8000) {
            guard let q = any as? [String: Any], let op = q["op"] as? String else { continue }
            switch op {
            case "ink":
                let raw = q["points"] as? [Any] ?? []
                guard raw.count <= 20_000 else { d.trimmed = true; continue }
                var P: [Double] = []; P.reserveCapacity(raw.count * 3)
                for e in raw { if let e = e as? [Any], e.count >= 2, let x = num(e[0]), let y = num(e[1]) { let m = move(x, y); P += [m.0, m.1, 0.5] } }
                guard P.count >= 3 else { continue }
                if P.count == 3 { P += [P[0] + 0.01, P[1] + 0.01, 0.5] }
                var s = Stroke(); let hl = q["tool"] as? String == "hl"
                s.tool = hl ? "hl" : "pen"; s.color = hex(q["color"]) ?? (hl ? "#ffd60a" : input.color)
                s.w = min(hl ? 60 : 40, max(0.3, num(q["width"]) ?? (hl ? 22 : 2.2))) * wk
                if let h = q["dash"] as? String, h == "dash" || h == "dot" { s.dash = h }
                if let f = hex(q["fill"]) { s.fl = f }
                s.shape = true; if (q["closed"] as? Bool) == true { s.closed = true }
                s.pts = Geo.resample(P, 2 * k); add(s)
            case "text":
                guard let t = q["text"] as? String, let x = num(q["x"]), let y = num(q["y"]) else { continue }
                chars += t.count; guard t.count <= 400, chars <= 20_000 else { d.trimmed = true; continue }
                let size = min(90, max(4, num(q["size"]) ?? 13)) * k, m = move(x, y)
                var al = q["align"] as? String ?? "left"
                if al == "auto" { let dx = m.0 - Double(at.x), dy = m.1 - Double(at.y); al = abs(dx) > abs(dy) * 1.2 ? dx > 0 ? "left" : "right" : "center" }
                let c = hex(q["color"]) ?? input.color, w = num(q["width"]).map { min(6, max(0.3, $0)) * wk } ?? max(0.9 * k, size / 9)
                for P in AddonRun.letters(t, x: m.0, y: m.1, size: size, align: al) { var s = Stroke(); s.tool = "pen"; s.color = c; s.w = w; s.shape = true; s.pts = P; add(s) }
            case "erase":
                if let b = q["box"] as? [Any], b.count == 4 { let v = b.compactMap(num); if v.count == 4, d.erase.count < 50 { let p0 = move(min(v[0], v[2]), min(v[1], v[3])), p1 = move(max(v[0], v[2]), max(v[1], v[3])); d.erase.append([min(p0.0, p1.0), min(p0.1, p1.1), max(p0.0, p1.0), max(p0.1, p1.1)]) } }
            case "unselect": d.unselect = true
            case "say": if let t = q["text"] as? String, !t.isEmpty { d.say = String(t.prefix(140)) }
            case "store": if let key = q["key"] as? String, key.count <= 60, d.store.count < 40 { d.store.append((key, (q["value"] as? String).map { String($0.prefix(20_000)) })) }
            case "mode": d.mode = (q["on"] as? Bool) == true
            default: break
            }
        }
        return d
    }
    /// The strokes it may take away: wholly inside its boxes, or what you had selected. Never locked ones.
    func removes(_ page: [Stroke], selected: Set<String>) -> Set<String> {
        guard !erase.isEmpty || unselect else { return [] }
        var out = Set<String>()
        for s in page where s.lk != true {
            if unselect, selected.contains(s.id) { out.insert(s.id); continue }
            guard !erase.isEmpty else { continue }
            let b = Geo.ptsBox(s.pts)
            if erase.contains(where: { b[0] >= $0[0] && b[1] >= $0[1] && b[2] <= $0[2] && b[3] <= $0[3] }) { out.insert(s.id) }
        }
        return out
    }
}

enum AddonRun {
    static let prelude: String = Bundle.main.url(forResource: "addon-prelude", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    /// How wide each letter is (in sixths of its height), so a script can measure its text.
    static let widths: [String: Double] = {
        var w: [String: Double] = [" ": 3.2]
        for (c, g) in InkFont.glyphs { let m = Hand.glyphWidth(g); w[String(c)] = m.max - m.min + 1.5 }
        return w
    }()

    // MARK: the app's own, right here
    @MainActor private static var contexts: [String: JSContext] = [:]
    @MainActor static func here(_ a: Addon, _ json: String) -> String {
        let c: JSContext
        if let have = contexts[a.id] { c = have } else {
            guard let n = JSContext() else { return "{\"error\":\"JavaScript isn't available.\"}" }
            var bad: String?
            n.exceptionHandler = { _, e in bad = e?.toString() }
            n.evaluateScript(prelude); n.evaluateScript(a.script)
            if bad != nil { return "{\"error\":\"This add-on has a mistake in it.\"}" }
            contexts[a.id] = n; c = n
        }
        c.exceptionHandler = { _, _ in }
        return c.objectForKeyedSubscript("__run")?.call(withArguments: [json])?.toString() ?? "{}"
    }

    /// The first Circuits' buttons: the app's own tools, as before. Only ever used for that one script, and only these three.
    @MainActor private static var old: JSContext?
    @MainActor static func legacy(_ a: Addon, _ fn: String, _ args: [String: Any]) -> String? {
        var bad: String?
        if old == nil, let n = JSContext(), let app = JSValue(newObjectIn: n) {
            let call: @convention(block) (String, JSValue) -> [String: Any] = { name, v in
                guard ["draw", "handwrite", "read_page"].contains(name) else { return ["text": "Not allowed.", "isError": true] }
                let r = Tools.run(name, (v.toDictionary() as? [String: Any]) ?? [:])
                return ["text": r.text, "isError": r.isError]
            }
            let say: @convention(block) (String) -> Void = { UIState.shared.say($0) }
            let option: @convention(block) (String) -> Any = { k in Addons.shared.list.first { $0.id == "circuits" }?.option(k) ?? NSNull() }
            let storage: @convention(block) (String, JSValue) -> Any = { k, v in
                if !v.isUndefined { let t = v.toString() ?? ""; Addons.shared.change("circuits") { var s = $0.store ?? [:]; s[k] = t; $0.store = s }; return t }
                return Addons.shared.list.first { $0.id == "circuits" }?.store?[k] ?? NSNull()
            }
            app.setObject(call, forKeyedSubscript: "call" as NSString); app.setObject(say, forKeyedSubscript: "say" as NSString)
            app.setObject(option, forKeyedSubscript: "option" as NSString); app.setObject(storage, forKeyedSubscript: "storage" as NSString)
            n.setObject(app, forKeyedSubscript: "app" as NSString)
            n.evaluateScript(a.script); old = n
        }
        guard let c = old else { return "JavaScript isn't available." }
        c.exceptionHandler = { _, e in bad = e?.toString() }
        guard let f = c.objectForKeyedSubscript(fn), !f.isUndefined else { return "There's no \(fn) in it." }
        f.call(withArguments: [args])
        return bad
    }

    // MARK: anyone else's, sealed off
    /// Everything that could reach out of the worker is taken away before the script is there to look for it.
    static let lock = """
    (function(){var n=['fetch','XMLHttpRequest','WebSocket','WebSocketStream','EventSource','WebTransport','importScripts','indexedDB','caches','BroadcastChannel','Worker','SharedWorker','RTCPeerConnection','Notification','FileReaderSync','navigator','location'];
    for(var o=Object.getPrototypeOf(self);o;o=Object.getPrototypeOf(o))for(var j=0;j<n.length;j++){try{delete o[n[j]]}catch(e){}}
    for(var i=0;i<n.length;i++){try{Object.defineProperty(self,n[i],{value:undefined,writable:false,configurable:false})}catch(e){try{self[n[i]]=undefined}catch(_){}}}})();
    var __send=self.postMessage.bind(self);
    """
    @MainActor static func sealed(_ a: Addon, _ json: String, seconds: Double = 2) async -> String {
        let head = lock + "\n" + prelude + "\n"
        let code = head + a.script + "\n;self.onmessage=function(e){self.onmessage=null;__send(__run(e.data));};\n"
        return await AddonBox.shared.run(code: code, input: json, seconds: seconds, skip: head.reduce(0) { $1 == "\n" ? $0 + 1 : $0 })
    }

    // MARK: letters
    /// Text in ink: one line, half way up the capitals at y. x^2 and F_max (or ^{…} _{…}) are written small, raised or lowered.
    static func letters(_ text: String, x: Double, y: Double, size: Double, align: String) -> [[Double]] {
        let T = Array(text.replacingOccurrences(of: "\u{2212}", with: "-").replacingOccurrences(of: "µ", with: "μ").replacingOccurrences(of: "\n", with: " "))
        let k = size / 6
        var w = 0.0, out: [[(Double, Double)]] = [], small = false, dy = 0.0, i = 0
        func put(_ c: Character, _ s: Double, _ d: Double) {
            guard let g = InkFont.glyphs[c] ?? InkFont.glyphs[Character(c.uppercased().prefix(1).description)] else { w += 3.2 * k * s; return }
            let m = Hand.glyphWidth(g)
            for part in g.split(separator: "|") {
                out.append(part.split(separator: " ").compactMap { p in let v = p.split(separator: ",").compactMap { Double($0) }; return v.count == 2 ? (w + (v[0] - m.min) * k * s, (v[1] - 3) * k * s + d) : nil })
            }
            w += (m.max - m.min + 1.5) * k * s
        }
        while i < T.count {
            let c = T[i]
            if c == "^" || c == "_", i + 1 < T.count {
                let up = c == "^"
                if small { put(T[i + 1], 0.5, dy + (up ? -1.2 : 1.2) * k); i += 2; continue }
                if T[i + 1] == "{" { small = true; dy = (up ? -2.2 : 2.2) * k } else { put(T[i + 1], 0.66, (up ? -2.2 : 2.2) * k) }
                i += 2; continue
            }
            if c == "}", small { small = false; dy = 0; i += 1; continue }
            put(c, small ? 0.66 : 1, dy); i += 1
        }
        let x0 = x - (align == "center" ? w / 2 : align == "right" ? w : 0)
        return out.compactMap { P in
            guard P.count > 1 else { return nil }
            // corners a little round, as a pen makes them
            var Q = P
            if P.count > 2 {
                Q = [P[0]]
                for j in 1..<(P.count - 1) { let a = P[j - 1], b = P[j], c = P[j + 1]; Q.append((b.0 * 0.8 + a.0 * 0.2, b.1 * 0.8 + a.1 * 0.2)); Q.append((b.0 * 0.95 + (a.0 + c.0) * 0.025, b.1 * 0.95 + (a.1 + c.1) * 0.025)); Q.append((b.0 * 0.8 + c.0 * 0.2, b.1 * 0.8 + c.1 * 0.2)) }
                Q.append(P[P.count - 1])
            }
            return Q.flatMap { [$0.0 + x0, $0.1 + y, 0.5] }
        }
    }
}

/// The sealed room: an empty web page nobody sees, in a process of its own, where each run is a fresh worker that's ended when it
/// answers or runs out of time. It's let go after a minute without use.
@MainActor final class AddonBox: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
    static let shared = AddonBox()
    private var web: WKWebView?
    private var waiting: [CheckedContinuation<Bool, Never>] = []
    private var ready = false
    private var idle: DispatchWorkItem?
    private static let page = URL(string: "addon://box/index.html")!
    private static let rules = #"[{"trigger":{"url-filter":"^(https?|wss?|ftp|file)://"},"action":{"type":"block"}}]"#

    /// Ready before it's needed (the first run otherwise waits for its process to start).
    func warm() { Task { _ = await open() } }

    private func open() async -> Bool {
        rest()
        if web != nil, ready { return true }
        if web == nil {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = .nonPersistent()
            c.preferences.javaScriptCanOpenWindowsAutomatically = false
            c.setURLSchemeHandler(self, forURLScheme: "addon")
            let list = try? await WKContentRuleListStore.default()?.compileContentRuleList(forIdentifier: "addons", encodedContentRuleList: Self.rules)
            if let list { c.userContentController.add(list) }
            if web == nil {
                let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: c)
                w.navigationDelegate = self; w.isUserInteractionEnabled = false; w.accessibilityElementsHidden = true; w.alpha = 0.01
                // a page outside any window is put to sleep by the system
                (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow })?.insertSubview(w, at: 0)
                web = w; ready = false
                w.load(URLRequest(url: Self.page))
            }
        }
        if ready { return true }
        return await withCheckedContinuation { waiting.append($0) }
    }
    private func rest() {
        idle?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.close() }
        idle = w; DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: w)
    }
    /// Ends the process, whatever it's doing.
    func close() {
        web?.navigationDelegate = nil; web?.stopLoading(); web?.removeFromSuperview(); web = nil; ready = false
        let q = waiting; waiting = []; for c in q { c.resume(returning: false) }
    }

    private static let host = """
    return await new Promise(function (done) {
      var u = URL.createObjectURL(new Blob([code], { type: 'text/javascript' })), w = null, t = null;
      function end(v) { clearTimeout(t); if (w) w.terminate(); URL.revokeObjectURL(u); done(v); }
      function bad(m) { end(JSON.stringify({ error: m })); }
      try { w = new Worker(u); } catch (e) { bad('It couldn\\'t start: ' + e.message); return; }
      t = setTimeout(function () { bad('It took too long, so it was stopped.'); }, limit);
      w.onmessage = function (e) { if (typeof e.data !== 'string') bad('It didn\\'t answer.'); else if (e.data.length > 8000000) bad('It drew too much.'); else end(e.data); };
      w.onerror = function (e) { e.preventDefault(); bad(String(e.message || 'It has a mistake in it.').slice(0, 250) + (e.lineno > skip ? ' (line ' + (e.lineno - skip) + ')' : '')); };
      w.postMessage(input);
    });
    """
    /// Answers once, whoever comes first.
    @MainActor private final class Once {
        private var c: CheckedContinuation<String, Never>?
        init(_ c: CheckedContinuation<String, Never>) { self.c = c }
        @discardableResult func callAsFunction(_ s: String) -> Bool { guard let k = c else { return false }; c = nil; k.resume(returning: s); return true }
    }
    func run(code: String, input: String, seconds: Double, skip: Int) async -> String {
        func fail(_ s: String) -> String { "{\"error\":\"\(s)\"}" }
        guard await open(), let w = web else { return fail("Add-ons couldn't start. Try again.") }
        return await withCheckedContinuation { c in
            let answer = Once(c)
            w.callAsyncJavaScript(Self.host, arguments: ["code": code, "input": input, "limit": seconds * 1000, "skip": skip], in: nil, in: .page) { r in
                switch r {
                case .success(let v): answer(v as? String ?? fail("It didn't answer."))
                case .failure: answer(fail("It stopped without an answer."))
                }
            }
            // the page itself stopped answering: throw the whole process away
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 3) { [weak self] in
                if answer(fail("It took too long, so it was stopped.")), self?.web === w { self?.close() }
            }
        }
    }

    // MARK: the page
    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard task.request.url == Self.page, let r = HTTPURLResponse(url: Self.page, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": "text/html; charset=utf-8",
            "Content-Security-Policy": "default-src 'none'; script-src blob:; worker-src blob:; connect-src 'none'; base-uri 'none'; form-action 'none'"]) else { task.didFailWithError(URLError(.unsupportedURL)); return }
        task.didReceive(r); task.didReceive(Data("<!doctype html><title>.</title>".utf8)); task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url == Self.page && !ready ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        let q = waiting; waiting = []; for c in q { c.resume(returning: true) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { close() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { close() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { if webView === web { close() } }
}
