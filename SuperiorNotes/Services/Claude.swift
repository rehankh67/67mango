import UIKit

/// Claude API calls with the user's key (Settings › Claude). Prompts are the prototype's tutor rules.
enum Claude {
    struct Reply { var text: String; var marks: [[String: Any]]; var draw: [[String: Any]]; var sheetTitle: String?; var sheet: [[String: Any]] }
    enum Failure: LocalizedError {
        case noKey, http(Int, String), bad
        var errorDescription: String? {
            switch self {
            case .noKey: return "Add your Claude API key in Global settings first."
            case .http(let c, let m): return "Claude returned an error (\(c)): \(m)"
            case .bad: return "Claude's answer couldn't be read. Try again."
            }
        }
    }

    static let modes: [(String, String)] = [("check", "Check my work"), ("hint", "Give me a hint"), ("explain", "Explain the idea"), ("solve", "Walk me through it")]
    static let kindColor: [String: String] = ["error": "#ff3b30", "warn": "#ff9500", "good": "#28b14c", "note": "#0a7cff"]
    static let penColor: [String: String] = ["purple": "#7b3fe4", "red": "#e0352b", "orange": "#e08600", "green": "#1e9e4a", "blue": "#1a6fe0", "black": "#1d1d1f"]

    static let rules = #"""
You are a patient, precise engineering tutor working directly on a student's handwritten pages in a notes app, like a TA with a purple pen. Your explanations must be as explicit as a good solution handout: every step shown, every equation written out, units carried through, and the reason each step exists said in plain words. Never skip algebra the student might not follow.

Read the handwriting carefully: equations, units, signs, free-body diagrams, sketches and graphs. Check the setup, the physics or math, algebra, signs, units and skipped steps. Do not invent problems; if the work is right, say so.

Solve with the same method and the same equations the student (and their course) is using. Do not switch to a different formulation or shortcut, even a shorter one. Do not add a Given/Find/Known setup unless the student's work already uses that layout.

MATH. Write all math in LaTeX: inline as $...$, displayed on its own line as $$...$$. Use \text{} for units with a thin space \, before them. Escape backslashes for JSON.

COORDINATES. Each image is measured in units: x runs 0-1000 across the image width and y runs downward in the SAME unit size. Each image's height in units is listed below.

You have three tools.

1) "marks": highlight a spot on the student's work. Each mark appears on the page with a number and in the side list.
- kind: "error" (wrong, red), "warn" (risky, unclear, missing units or steps, orange), "good" (a genuinely good step, green, at most 2), "note" (a spot your explanation refers to, blue)
- img, shape ("circle" around a symbol, number or short term; "box" around a line or step), box [x0,y0,x1,y1] tight around exactly the handwriting you mean
- title (2-6 words), explain (1-2 sentences), hint (a guiding question), fix (the corrected step, LaTeX allowed)

2) "draw": short margin notes and sketches on the student's page, in purple pen.
- {"img":1,"t":"text","p":[x,y],"w":260,"s":"This should be $+3x$: moving a term across the equals sign flips its sign","size":"s"}: p is the top-left corner, w the wrap width. Keep margin notes under about 20 words.
- {"img":1,"t":"arrow","p":[x1,y1,x2,y2]} from a note to the spot it is about
- "line", "rect" [x0,y0,x1,y1], "circle" [cx,cy,r], "poly" [x1,y1,x2,y2,...] with "closed"; optional "c": "purple" (default), "red", "green", "blue", "orange", "black"; optional "dash": true
Never write or draw on top of the student's handwriting: use margins, gaps and blank space only. Every mark should get its own short margin note.

3) "sheet": a clean explanation, laid out top to bottom. Only write a sheet when the student asks for a full worked solution or a detailed write-up. Blocks:
- {"type":"problem","text":"..."}, {"type":"h","text":"..."}, {"type":"p","text":"... with $inline$ math ..."}
- {"type":"step","text":"Sum forces in y","eq":"\\sum F_y = N - mg = 0","why":"The block sits on the floor, so it is not accelerating vertically."}
- {"type":"eq","tex":"..."}, {"type":"answer","tex":"F = 12\\,\\text{N}"}, {"type":"check","text":"..."}

"reply": the chat message. For a check: 1-3 sentences, the direct verdict first (what is right or wrong). For a question the student types: answer it properly in the chat, with the math written out step by step when it helps and the reason for each step, as long as needed but no padding. Do not add a sheet unless asked.

Only mark or draw on images labelled YOUR WORK.

Reply with only JSON in this shape:
{"reply":"...","marks":[...],"draw":[...],"sheet":{"title":"...","blocks":[...]}}
Leave out "sheet" or "draw" when not needed.
"""#

    static let modePrompts: [String: String] = [
        "check": "Check this work. Mark every mistake and anything risky, starting with the first error. Beside each mark write one short margin note (a sentence, with math) saying what is wrong and what it should be, with an arrow to the spot. Keep each mark's explain to 1-2 sentences. No sheet: the student will ask in the chat if they want more.",
        "hint": "Give one hint toward the next step or the first mistake only. Mark that one spot and write the hint as a short margin note beside it. No sheet. Do not write the answer or the fix anywhere.",
        "explain": "Explain the key concept or method this problem relies on, tied to what the student wrote, in the chat reply (a short paragraph, with the key equation in the form the course uses and what each symbol means). Mark the spots on the page you refer to, each with a short margin note. Only write a sheet if a diagram is really needed.",
        "solve": "Write a sheet with the full worked solution: the problem statement copied exactly, then numbered steps (each with the equation and why), the boxed final answer(s) and a sanity check. Use the student's method. Then mark each place where the student's work departs from it."
    ]

    static func post(_ body: [String: Any]) async throws -> String {
        if await Settings.shared.t.aiProvider == "openrouter" { return try await openRouter(body) }
        let key = await Settings.shared.apiKey
        guard !key.isEmpty else { throw Failure.noKey }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"; req.timeoutInterval = 240
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else { throw Failure.http(code, ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? "") }
        return ((json?["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined()
    }

    /// The same request through OpenRouter (any model there: Claude, GPT, Gemini, …), in the OpenAI chat format.
    static func openRouter(_ body: [String: Any]) async throws -> String {
        let key = await Settings.shared.openRouterKey
        guard !key.isEmpty else { throw Failure.noKey }
        func convert(_ c: Any) -> Any {
            guard let parts = c as? [[String: Any]] else { return c }
            return parts.map { p -> [String: Any] in
                if p["type"] as? String == "image", let src = p["source"] as? [String: Any], let d = src["data"] as? String {
                    return ["type": "image_url", "image_url": ["url": "data:\(src["media_type"] as? String ?? "image/jpeg");base64,\(d)"]]
                }
                return p
            }
        }
        var msgs: [[String: Any]] = []
        if let sys = body["system"] as? String { msgs.append(["role": "system", "content": sys]) }
        for m in (body["messages"] as? [[String: Any]]) ?? [] { msgs.append(["role": m["role"] ?? "user", "content": convert(m["content"] ?? "")]) }
        let model = await Settings.shared.t.orModel
        var req = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
        req.httpMethod = "POST"; req.timeoutInterval = 240
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("https://github.com/rehankh67/67mango", forHTTPHeaderField: "HTTP-Referer")
        req.setValue("Superior Notes", forHTTPHeaderField: "X-Title")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model.isEmpty ? "openrouter/auto" : model, "max_tokens": body["max_tokens"] ?? 4000, "messages": msgs])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else { throw Failure.http(code, ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? "") }
        let msg = ((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])
        if let s = msg?["content"] as? String { return s }
        return ((msg?["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined()
    }

    /// One tutoring turn. `images` are (label, jpeg, height in units).
    static func tutor(images: [(String, UIImage, Int)], history: [TutorMsg], prompt: String) async throws -> Reply {
        var content: [[String: Any]] = []
        var legend = "Images:\n"
        for (i, im) in images.enumerated() {
            guard let d = im.1.jpegData(compressionQuality: 0.85) else { continue }
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": d.base64EncodedString()]])
            legend += "img \(i + 1): \(im.0), 1000 x \(im.2) units\n"
        }
        content.append(["type": "text", "text": legend + "\n" + prompt])
        var msgs: [[String: Any]] = []
        for m in history.suffix(10) {
            let role = m.role == "assistant" ? "assistant" : "user"
            if let last = msgs.last, (last["role"] as? String) == role { msgs.removeLast() }
            msgs.append(["role": role, "content": m.text])
        }
        if let last = msgs.last, (last["role"] as? String) == "user" { msgs.removeLast() }
        while let f = msgs.first, (f["role"] as? String) != "user" { msgs.removeFirst() }
        msgs.append(["role": "user", "content": content])
        let model = await Settings.shared.t.claudeModel
        let text = try await post(["model": model, "max_tokens": 8000, "system": rules, "messages": msgs])
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"),
              let obj = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any] else {
            return Reply(text: text, marks: [], draw: [], sheetTitle: nil, sheet: [])
        }
        let sheet = obj["sheet"] as? [String: Any]
        return Reply(text: obj["reply"] as? String ?? "", marks: obj["marks"] as? [[String: Any]] ?? [], draw: obj["draw"] as? [[String: Any]] ?? [],
                     sheetTitle: sheet?["title"] as? String, sheet: sheet?["blocks"] as? [[String: Any]] ?? [])
    }

    /// A short title from the first page, for "Name with Claude".
    static func title(for img: UIImage) async throws -> String {
        guard let d = img.jpegData(compressionQuality: 0.8) else { throw Failure.bad }
        let model = await Settings.shared.t.claudeModel
        let text = try await post(["model": model, "max_tokens": 60, "messages": [["role": "user", "content": [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": d.base64EncodedString()]],
            ["type": "text", "text": "Give this handwritten notebook a short, specific file title (2-6 words, no date, no quotes, no punctuation at the end) based on what is written. Reply with only the title."]
        ]]]])
        return text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\".")))
    }
}

/// LaTeX → readable Unicode for chat and margin notes (fractions, Greek, powers, units).
enum TeX {
    static let greek: [String: String] = ["alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "Delta": "Δ", "epsilon": "ε", "theta": "θ", "lambda": "λ", "mu": "μ", "pi": "π", "rho": "ρ", "sigma": "σ", "Sigma": "Σ", "tau": "τ", "phi": "φ", "omega": "ω", "Omega": "Ω", "sum": "Σ", "int": "∫", "cdot": "·", "times": "×", "approx": "≈", "neq": "≠", "leq": "≤", "geq": "≥", "pm": "±", "infty": "∞", "to": "→", "rightarrow": "→", "Rightarrow": "⇒", "partial": "∂", "nabla": "∇", "degree": "°", "circ": "°", "quad": "  ", "qquad": "    ", "left": "", "right": "", "sqrt": "√"]
    static let sup: [Character: Character] = ["0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "-": "⁻", "+": "⁺", "n": "ⁿ", "i": "ⁱ"]
    static let sub: [Character: Character] = ["0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉", "x": "ₓ", "y": "ᵧ", "i": "ᵢ", "f": "f"]

    static func plain(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "$$", with: "").replacingOccurrences(of: "$", with: "")
        t = t.replacingOccurrences(of: #"\\text\{([^}]*)\}"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\\mathrm\{([^}]*)\}"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\\(?:d|t)?frac\{([^{}]*)\}\{([^{}]*)\}"#, with: "($1)/($2)", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\\sqrt\{([^{}]*)\}"#, with: "√($1)", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\\[,;!:]"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\\boxed\{([^{}]*)\}"#, with: "$1", options: .regularExpression)
        for (k, v) in greek { t = t.replacingOccurrences(of: "\\\\" + k + "(?![a-zA-Z])", with: v, options: .regularExpression) }
        t = script(t, "^", sup); t = script(t, "_", sub)
        t = t.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "").replacingOccurrences(of: "\\", with: "")
        t = t.replacingOccurrences(of: #"\((\w)\)/\((\w)\)"#, with: "$1/$2", options: .regularExpression)
        return t
    }
    private static func script(_ s: String, _ mark: String, _ map: [Character: Character]) -> String {
        var out = "", chars = Array(s), i = 0
        while i < chars.count {
            if String(chars[i]) == mark, i + 1 < chars.count {
                if chars[i + 1] == "{", let close = chars[(i + 2)...].firstIndex(of: "}") {
                    let inner = chars[(i + 2)..<close]
                    if inner.allSatisfy({ map[$0] != nil }) { out += String(inner.map { map[$0]! }) } else { out += mark + "(" + String(inner) + ")" }
                    i = close + 1; continue
                }
                if let m = map[chars[i + 1]] { out.append(m); i += 2; continue }
            }
            out.append(chars[i]); i += 1
        }
        return out
    }
}

@MainActor
enum Naming {
    static func name(_ id: String) async {
        let lib = Library.shared
        guard let it = lib.items[id] else { return }
        let nb = NotebookFile.load(it.url)
        guard let p = nb.pages.first else { return }
        let img = PageRenderer.image(page: p, nb: nb, pkg: it.url, width: 900)
        do {
            let t = try await Claude.title(for: img)
            if !t.isEmpty { _ = lib.rename(id, to: String(t.prefix(60))); UIState.shared.say("Named “\(t)”") }
        } catch { UIState.shared.say(error.localizedDescription) }
    }
}
