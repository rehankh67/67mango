import UIKit

/// What an AI is told about writing an add-on.
enum AddonGuide {
    static let script = """
    The script is plain JavaScript (classic, synchronous; no imports, network, timers, eval or DOM). Each button names a function; it gets p (the form's values as strings, plus p.cell = one grid square, 18.82 by default, p.ink = the pen colour, p.page = {width: 800, height, number}) and DRAWS with these, in page units with y growing down, round the origin 0,0 (the app places the drawing):
    draw.line(x1,y1,x2,y2,s) draw.path([[x,y]…],s) draw.closed(points,s) draw.rect(x,y,w,h,s) draw.circle(x,y,r,s) draw.ellipse(x,y,rx,ry,s) draw.arc(x,y,r,fromDegrees,toDegrees,s) draw.dot(x,y,r,s) draw.arrow(x1,y1,x2,y2,s) draw.dim(x1,y1,x2,y2,label,s) draw.turn(x,y,r,fromDegrees,sweepDegrees,s) (curved arrow) draw.hatch(x1,y1,x2,y2,side) draw.text(x,y,text,{size,align:'left'|'center'|'right',color}) (handwriting; y is the middle of the capitals; x^2, F_max, ^{…} and _{…} work; Greek letters and √ ∫ Σ · × ± ≤ ≥ → ∞ ° are fine, other symbols are not) draw.label(x,y,text,s) (a part's name: stays upright when it's turned) draw.width(text,size).
    Style s is optional: {color: 'blue' or '#rrggbb', width: 2.2, dash: 'dash'|'dot', fill: '#rrggbbaa'}. Text is usually size 12 to 14.
    Helpers: num('4.7k') → 4700, eng(4700,'Ω') → '4.7 kΩ', fmt(number, digits), calc('2x^2+1')({x: 3}), axes({x,y,w,h,xmin,xmax,ymin,ymax,xlabel,ylabel,grid}) → {X(v), Y(v), curve(points, s)}, lines(x, y, [text…], size, gap), app.option(key), app.storage(key[, value]), app.say(text). For bad input throw new Error('a short plain sentence'): the form shows it.
    Buttons: {name, symbol (an SF Symbol), function, group?}. place: true = a small part, its middle at 0,0, leads on the grid along x; the user taps where it goes. fields: [{key, name, kind: text|number|choice|switch|lines, value (a sensible start, as a string), choices?, hint?}] = a form with a live picture. at: 'page' = page coordinates (a heading, a frame). Keep drawings under 560 wide. Don't overlap text and lines.
    Optional function onHold(s): called when the pen is held still at the end of a stroke, s = {points, box, recent, ends, grid, cell}; draw the clean shape in the same coordinates and return {label: 'Resistor', remove: [ids from recent]}, or return nothing to leave it. Needs can: ['strokes'].
    can lists what it needs beyond drawing: read (p.text and p.selection), strokes (onHold), change (draw.erase(x0,y0,x1,y1), draw.replaceSelection()), ai (its tools).
    """
    static let install = """
    Write an add-on: buttons in the app that draw things. The user sees what it draws and what it asks for, and decides whether to add it, so this returns as soon as it's been checked. \(script)
    """
    static let make = """
    You write add-ons for Superior Notes, an iPad app for handwritten engineering and school notes. Answer with one JSON object and nothing else: {"name", "symbol", "about", "buttons": […], "options"?: [{key, name, min, max, value, kind?: "switch"}], "can"?: […], "script"}. name: one to three words. about: one plain sentence saying what it does for the user. 1 to 12 buttons. \(script)
    Example script: function beaker(p) { draw.path([[-30,-40],[-30,40],[30,40],[30,-40]]); draw.line(-26, 0, 26, 0, { color: 'blue' }); draw.label(0, -56, 'Beaker'); }
    """
}

@MainActor enum AddonMaker {
    struct Trouble: LocalizedError { let text: String; var errorDescription: String? { text } }

    /// From an AI's answer or tool call.
    static func read(_ o: [String: Any], from: String) throws -> Addon {
        var q = o
        q["version"] = 1; q["button"] = false; q["id"] = q["id"] ?? Addons.slug(q["name"] as? String ?? "")
        // numbers and switches written as such are fine: a form's values are text
        if let bs = q["buttons"] as? [[String: Any]] {
            q["buttons"] = bs.map { b -> [String: Any] in
                var c = b
                if let fs = b["fields"] as? [[String: Any]] { c["fields"] = fs.map { f -> [String: Any] in var g = f; if let v = f["value"], !(v is String) { g["value"] = (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() ? ($0.boolValue ? "1" : "0") : $0.stringValue } ?? "" }; return g } }
                return c
            }
        }
        guard JSONSerialization.isValidJSONObject(q), let d = try? JSONSerialization.data(withJSONObject: q), let a = try? JSONDecoder().decode(Addon.self, from: d) else { throw Trouble(text: "It didn't come out as an add-on. Try again.") }
        guard !(a.buttons ?? []).isEmpty || a.script.contains("function onHold") else { throw Trouble(text: "It has no buttons.") }
        return try Addons.clean(a, from: from)
    }

    /// Runs its buttons, sealed off, on an empty page, with what its forms start with.
    static func tryOut(_ a: Addon) async -> [(String, AddonDrawing)] {
        var out: [(String, AddonDrawing)] = [], x = a; x.allowed = x.needs
        let nb = Notebook()
        for b in (a.buttons ?? []).prefix(8) {
            var i = AddonInput(nb: nb, page: 0, at: nil, angle: 0, color: "#1d1d1f", grid: nil, snaps: true)
            i.local = b.at != "page"; i.preview = true
            for f in b.fields ?? [] { i.arg[f.key] = f.value ?? "" }
            out.append((b.name, AddonDrawing.read(await AddonRun.sealed(x, i.json(x, b.function)), i)))
        }
        if out.isEmpty {
            // one that only watches the pen: at least it has to start
            let i = AddonInput(nb: nb, page: 0, at: nil, angle: 0, color: "#1d1d1f", grid: nil, snaps: true)
            var d = AddonDrawing.read(await AddonRun.sealed(x, i.json(x, "onHold")), i)
            if d.strokes.isEmpty { d.say = "Waits for you to draw and hold the pen still" }
            out.append(("Drawn with the pen", d))
        }
        return out
    }

    /// The AI writes it; if it doesn't run, the AI gets one chance to fix it.
    static func make(_ idea: String) async throws -> Addon {
        var msgs: [[String: Any]] = [["role": "system", "content": AddonGuide.make], ["role": "user", "content": idea]]
        var last = ""
        for _ in 0..<2 {
            let (m, _) = try await AI.chat(msgs, maxTokens: 8000, purpose: "Add-ons")
            let t = AI.text(m)
            do {
                guard let i = t.firstIndex(of: "{"), let j = t.lastIndex(of: "}"), i < j, let o = (try? JSONSerialization.jsonObject(with: Data(t[i...j].utf8))) as? [String: Any] else { throw Trouble(text: "The answer wasn't valid JSON.") }
                let a = try read(o, from: "Made with AI")
                let bad = await tryOut(a).filter { $0.1.error != nil }
                if bad.isEmpty { return a }
                last = bad.map { "\($0.0): \($0.1.error ?? "")" }.joined(separator: "; ")
            } catch let e as Trouble { last = e.text }
            msgs += [["role": "assistant", "content": t], ["role": "user", "content": "That has a problem: \(last). Send the whole corrected JSON object again, nothing else."]]
        }
        throw Trouble(text: "It wrote one that doesn't run (\(last.prefix(120))). Try again, or say it another way.")
    }

    /// install_addon: checked and tried, then it waits for the user.
    static func submit(_ q: [String: Any]) async -> ToolResult {
        let a: Addon
        do { a = try read(q, from: "Your AI app") } catch { return .fail((error as? LocalizedError)?.errorDescription ?? "That isn't an add-on.") }
        let t = await tryOut(a), bad = t.filter { $0.1.error != nil }
        guard bad.isEmpty else { return .fail("It doesn't run yet. " + bad.map { "\($0.0): \($0.1.error ?? "")" }.joined(separator: "; ") + ". Fix it and send it again.") }
        guard Addons.shared.waiting.count < 5 else { return .fail("Five add-ons are already waiting for the user. Ask them to look at those first.") }
        Addons.shared.offer(a, quiet: true)
        return ToolResult(text: "“\(a.name)” (\(a.id)) runs, and is waiting for the user to add it: they were asked on the iPad, and it's in Add-ons → Manage. " + t.map { n, d in
            let b = d.strokes.isEmpty ? [] : Geo.bounds(d.strokes, []).map { Int($0) }
            return "\(n): " + (b.isEmpty ? "draws nothing on an empty page" : "\(d.strokes.count) strokes, \(b[2] - b[0]) × \(b[3] - b[1])")
        }.joined(separator: "; ") + ".")
    }
}
