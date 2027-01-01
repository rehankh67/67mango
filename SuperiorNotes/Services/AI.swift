import UIKit

/// Cloud AI through any OpenAI-style service: OpenRouter (hundreds of models with one key), OpenAI, Anthropic,
/// Google Gemini, Groq, xAI, Mistral, DeepSeek, or your own server (Ollama, LM Studio…). Used by the Assistant
/// (which can use every app tool, like the Claude connector), the tutor, reading handwriting and titles/contents.
enum AI {
    struct Provider: Identifiable, Hashable { let id: String; let name: String; let base: String; let keysURL: String }
    static let providers: [Provider] = [
        .init(id: "openrouter", name: "OpenRouter", base: "https://openrouter.ai/api/v1", keysURL: "openrouter.ai/keys"),
        .init(id: "openai", name: "OpenAI", base: "https://api.openai.com/v1", keysURL: "platform.openai.com/api-keys"),
        .init(id: "anthropic", name: "Anthropic", base: "https://api.anthropic.com/v1", keysURL: "console.anthropic.com"),
        .init(id: "gemini", name: "Google Gemini", base: "https://generativelanguage.googleapis.com/v1beta/openai", keysURL: "aistudio.google.com/apikey"),
        .init(id: "groq", name: "Groq", base: "https://api.groq.com/openai/v1", keysURL: "console.groq.com/keys"),
        .init(id: "xai", name: "xAI", base: "https://api.x.ai/v1", keysURL: "console.x.ai"),
        .init(id: "mistral", name: "Mistral", base: "https://api.mistral.ai/v1", keysURL: "console.mistral.ai"),
        .init(id: "deepseek", name: "DeepSeek", base: "https://api.deepseek.com/v1", keysURL: "platform.deepseek.com"),
        .init(id: "custom", name: "Custom (Ollama, LM Studio, …)", base: "", keysURL: ""),
    ]
    enum Failure: LocalizedError {
        case setup(String), http(Int, String), bad
        var errorDescription: String? {
            switch self {
            case .setup(let s): return s
            case .http(let c, let m): return "The AI service returned an error (\(c)): \(m)"
            case .bad: return "The answer couldn't be read. Try again."
            }
        }
    }
    struct Usage { var prompt = 0, completion = 0, cost: Double? = nil }

    @MainActor static var provider: Provider { providers.first { $0.id == Settings.shared.t.cloudProvider } ?? providers[0] }
    @MainActor static var base: String {
        let p = provider
        return (p.id == "custom" ? Settings.shared.t.cloudBase : p.base).trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }
    @MainActor static func key(_ id: String? = nil) -> String { Keychain.read("ai-key-" + (id ?? Settings.shared.t.cloudProvider)) ?? "" }
    @MainActor static func setKey(_ k: String, _ id: String? = nil) {
        let n = "ai-key-" + (id ?? Settings.shared.t.cloudProvider)
        if k.isEmpty { Keychain.delete(n) } else { Keychain.write(n, k) }
    }
    @MainActor static var ready: Bool { !Power.aiOff && !base.isEmpty && (!key().isEmpty || provider.id == "custom") && !Settings.shared.t.cloudModel.isEmpty }
    @MainActor static var spent: Double = 0
    /// Models you've picked lately (quick switching in the AI panel).
    @MainActor static var recent: [String] { UserDefaults.standard.stringArray(forKey: "sn.ai.recent") ?? [] }
    @MainActor static func remember(_ id: String) {
        guard !id.isEmpty else { return }
        UserDefaults.standard.set(Array(([id] + recent.filter { $0 != id }).prefix(6)), forKey: "sn.ai.recent")
    }          // this session, when the service reports cost

    /// One chat request (OpenAI format). Returns the assistant message and usage.
    static func chat(_ messages: [[String: Any]], tools: [[String: Any]]? = nil, json: Bool = false, maxTokens: Int = 4000, model: String? = nil, purpose: String = "Other") async throws -> ([String: Any], Usage) {
        // off is off, whatever asked
        if Power.aiOff { throw Failure.setup("AI is off in Settings.") }
        let (b, k, m, pid) = await MainActor.run { (base, key(), model ?? Settings.shared.t.cloudModel, provider.id) }
        guard !b.isEmpty else { throw Failure.setup("Choose an AI service in Settings → AI.") }
        guard !m.isEmpty else { throw Failure.setup("Choose a model in Settings → AI.") }
        guard !k.isEmpty || pid == "custom" else { throw Failure.setup("Add your \(pid == "openrouter" ? "OpenRouter" : "AI") key in Settings → AI.") }
        guard let u = URL(string: b + "/chat/completions") else { throw Failure.setup("The AI service's address in Settings → AI isn't a web address.") }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"; req.timeoutInterval = 240
        if !k.isEmpty { req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if pid == "openrouter" {
            req.setValue("https://github.com/rehankh67/67mango", forHTTPHeaderField: "HTTP-Referer")
            req.setValue("Superior Notes", forHTTPHeaderField: "X-Title")
        }
        var body: [String: Any] = ["model": m, "messages": messages, "max_tokens": maxTokens]
        if let tools, !tools.isEmpty { body["tools"] = tools }
        if json { body["response_format"] = ["type": "json_object"] }
        if pid == "openrouter" { body["usage"] = ["include": true] }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let et = Energy.begin(); defer { Energy.end("Cloud AI (waiting)", et) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else {
            let msg = ((j?["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? ""
            throw Failure.http(code, String(msg.prefix(300)))
        }
        guard let msg = ((j?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]) else { throw refused(j) ?? Failure.bad }
        let used = j?["usage"] as? [String: Any]
        let usage = Usage(prompt: (used?["prompt_tokens"] as? Int) ?? 0, completion: (used?["completion_tokens"] as? Int) ?? 0, cost: (used?["cost"] as? NSNumber)?.doubleValue)
        await MainActor.run {
            if let c = usage.cost { spent += c }
            Ledger.add(purpose, cost: usage.cost, tokens: usage.prompt + usage.completion)
        }
        return (msg, usage)
    }
    /// An error sent as an ordinary answer (OpenRouter does, when the model behind it fails or is out of credit).
    static func refused(_ j: [String: Any]?) -> Failure? {
        guard let e = j?["error"], !(e is NSNull) else { return nil }
        let o = e as? [String: Any], msg = (o?["message"] as? String) ?? (e as? String) ?? "No reason given"
        return .http((o?["code"] as? NSNumber)?.intValue ?? 0, String(msg.prefix(300)))
    }
    /// The same request, streamed: onText gets the reply as it's written. Tool calls are pieced together from
    /// the stream; returns the whole message at the end, like chat().
    static func stream(_ messages: [[String: Any]], tools: [[String: Any]]? = nil, maxTokens: Int = 4000, purpose: String = "Other",
                       onText: @escaping @MainActor (String) -> Void) async throws -> ([String: Any], Usage) {
        let (b, k, m, pid) = await MainActor.run { (base, key(), Settings.shared.t.cloudModel, provider.id) }
        guard !Power.aiOff, !b.isEmpty, !m.isEmpty, !k.isEmpty || pid == "custom", let u = URL(string: b + "/chat/completions") else { return try await chat(messages, tools: tools, maxTokens: maxTokens, purpose: purpose) }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"; req.timeoutInterval = 240
        if !k.isEmpty { req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if pid == "openrouter" { req.setValue("https://github.com/rehankh67/67mango", forHTTPHeaderField: "HTTP-Referer"); req.setValue("Superior Notes", forHTTPHeaderField: "X-Title") }
        var body: [String: Any] = ["model": m, "messages": messages, "max_tokens": maxTokens, "stream": true]
        if let tools, !tools.isEmpty { body["tools"] = tools }
        if pid == "openrouter" { body["usage"] = ["include": true] } else if pid == "openai" { body["stream_options"] = ["include_usage": true] }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let et = Energy.begin(); defer { Energy.end("Cloud AI (waiting)", et) }
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 {
            var all = ""; for try await l in bytes.lines { all += l; if all.count > 2000 { break } }
            let j = (try? JSONSerialization.jsonObject(with: Data(all.utf8))) as? [String: Any]
            throw Failure.http(code, String((((j?["error"] as? [String: Any])?["message"] as? String) ?? all).prefix(300)))
        }
        var text = "", calls: [Int: [String: Any]] = [:], usage = Usage()
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let d = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if d == "[DONE]" { break }
            guard let j = try? JSONSerialization.jsonObject(with: Data(d.utf8)) as? [String: Any] else { continue }
            if let why = refused(j) { throw why }
            if let u = j["usage"] as? [String: Any] {
                usage = Usage(prompt: (u["prompt_tokens"] as? Int) ?? 0, completion: (u["completion_tokens"] as? Int) ?? 0, cost: (u["cost"] as? NSNumber)?.doubleValue)
            }
            guard let delta = ((j["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any]) else { continue }
            if let t = delta["content"] as? String, !t.isEmpty { text += t; let snap = text; await onText(snap) }
            for tc in (delta["tool_calls"] as? [[String: Any]]) ?? [] {
                let i = (tc["index"] as? Int) ?? 0
                var c = calls[i] ?? ["type": "function", "function": ["name": "", "arguments": ""]]
                if let id = tc["id"] as? String { c["id"] = id }
                var f = c["function"] as? [String: Any] ?? [:]
                if let fn = tc["function"] as? [String: Any] {
                    if let n = fn["name"] as? String { f["name"] = ((f["name"] as? String) ?? "") + n }
                    if let a = fn["arguments"] as? String { f["arguments"] = ((f["arguments"] as? String) ?? "") + a }
                }
                c["function"] = f; calls[i] = c
            }
        }
        await MainActor.run {
            if let c = usage.cost { spent += c }
            Ledger.add(purpose, cost: usage.cost, tokens: usage.prompt + usage.completion)
        }
        var msg: [String: Any] = ["role": "assistant", "content": text]
        if !calls.isEmpty { msg["tool_calls"] = calls.keys.sorted().compactMap { calls[$0] } }
        return (msg, usage)
    }
    static func text(_ msg: [String: Any]) -> String {
        if let s = msg["content"] as? String { return s }
        return ((msg["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined()
    }
    /// Ask for JSON back; returns the parsed object.
    static func json(_ system: String, _ user: [Any], maxTokens: Int = 2000, purpose: String = "Other") async throws -> [String: Any] {
        let (msg, _) = try await chat([["role": "system", "content": system], ["role": "user", "content": user]], json: true, maxTokens: maxTokens, purpose: purpose)
        let t = text(msg)
        guard let a = t.firstIndex(of: "{"), let b = t.lastIndex(of: "}"),
              let o = try? JSONSerialization.jsonObject(with: Data(t[a...b].utf8)) as? [String: Any] else { throw Failure.bad }
        return o
    }
    static func image(_ img: UIImage, quality: CGFloat = 0.8) -> [String: Any]? {
        guard let d = img.jpegData(compressionQuality: quality) else { return nil }
        return ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(d.base64EncodedString())"]]
    }

    // MARK: models and balance
    struct Model: Identifiable, Hashable {
        let id: String; let name: String; let vision: Bool; let tools: Bool
        var inPrice: Double? = nil, outPrice: Double? = nil      // $ per million tokens
        var context: Int? = nil
        var about: String = ""
        var created: Double = 0
        var price: String {
            guard let i = inPrice else { return "" }
            if i == 0 && (outPrice ?? 0) == 0 { return "free" }
            return String(format: "$%.2f in · $%.2f out", i, outPrice ?? i)
        }
        var contextText: String? { context.map { $0 >= 1_000_000 ? String(format: "%.1fM", Double($0) / 1e6) : "\($0 / 1000)K" } }
        /// cost of a typical page check (≈ 2,500 tokens in with the picture, 400 out)
        var perPage: Double? { inPrice.map { ($0 * 2500 + (outPrice ?? $0) * 400) / 1_000_000 } }
    }
    @MainActor static var cachedModels: [String: [Model]] = [:]
    static func models() async -> [Model] {
        let (b, k) = await MainActor.run { (base, key()) }
        if let c = await MainActor.run(body: { cachedModels[b] }), !c.isEmpty { return c }
        guard !b.isEmpty, let u = URL(string: b + "/models") else { return [] }
        var req = URLRequest(url: u); req.timeoutInterval = 30
        if !k.isEmpty { req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization") }
        if await MainActor.run(body: { provider.id == "anthropic" }) { req.setValue(k, forHTTPHeaderField: "x-api-key"); req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        guard let (d, _) = try? await URLSession.shared.data(for: req), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let arr = (j["data"] as? [[String: Any]]) ?? (j["models"] as? [[String: Any]]) else { return [] }
        func num(_ v: Any?) -> Double? { if let s = v as? String { return Double(s) }; return (v as? NSNumber)?.doubleValue }
        let out = arr.compactMap { m -> Model? in
            guard var id = (m["id"] as? String) ?? (m["name"] as? String) else { return nil }
            if id.hasPrefix("models/") { id = String(id.dropFirst(7)) }
            let arch = m["architecture"] as? [String: Any]
            let ins = (arch?["input_modalities"] as? [String]) ?? []
            let params = (m["supported_parameters"] as? [String]) ?? []
            let pr = m["pricing"] as? [String: Any]
            var x = Model(id: id, name: (m["name"] as? String) ?? (m["display_name"] as? String) ?? id,
                          vision: arch == nil ? true : ins.contains("image"), tools: params.isEmpty ? true : params.contains("tools"))
            if let p = num(pr?["prompt"]), p >= 0 { x.inPrice = p * 1_000_000 }
            if let c = num(pr?["completion"]), c >= 0 { x.outPrice = c * 1_000_000 }
            x.context = (m["context_length"] as? NSNumber)?.intValue ?? ((m["top_provider"] as? [String: Any])?["context_length"] as? NSNumber)?.intValue
            x.about = (m["description"] as? String) ?? ""
            x.created = num(m["created"]) ?? 0
            return x
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        await MainActor.run { cachedModels[b] = out }
        return out
    }
    /// OpenRouter key usage: today / this week / this month and the key's limit.
    struct KeyUsage { var day: Double?, week: Double?, month: Double?, total: Double?, limit: Double?, left: Double?, label: String? }
    static func keyUsage() async -> KeyUsage? {
        let (pid, k) = await MainActor.run { (provider.id, key()) }
        guard pid == "openrouter", !k.isEmpty, let u = URL(string: "https://openrouter.ai/api/v1/key") else { return nil }
        var req = URLRequest(url: u); req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization")
        guard let (d, _) = try? await URLSession.shared.data(for: req), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let x = j["data"] as? [String: Any] else { return nil }
        func n(_ k: String) -> Double? { (x[k] as? NSNumber)?.doubleValue }
        return KeyUsage(day: n("usage_daily"), week: n("usage_weekly"), month: n("usage_monthly"), total: n("usage"), limit: n("limit"), left: n("limit_remaining"), label: x["label"] as? String)
    }
    /// Spending per day, from the steadiest number there is: this week's average, else this month's, else today.
    static func burnPerDay(_ u: KeyUsage) -> Double? {
        if let w = u.week, w > 0 { return w / 7 }
        if let m = u.month, m > 0 { return m / 30 }
        if let d = u.day, d > 0 { return d }
        return nil
    }
    static func runway(_ days: Double) -> String {
        if days > 365 { return "over a year at this pace" }
        if days >= 60 { return "about \(Int((days / 30).rounded())) months at this pace" }
        if days >= 2 { return "about \(Int(days.rounded())) days at this pace" }
        let h = days * 24
        return h >= 2 ? "about \(Int(h.rounded())) hours at this pace" : "under 2 hours at this pace"
    }
    /// OpenRouter: money left on the account and what's been spent.
    static func balance() async -> (left: Double, used: Double)? {
        let (pid, k) = await MainActor.run { (provider.id, key()) }
        guard pid == "openrouter", !k.isEmpty, let u = URL(string: "https://openrouter.ai/api/v1/credits") else { return nil }
        var req = URLRequest(url: u); req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization")
        guard let (d, _) = try? await URLSession.shared.data(for: req), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let data = j["data"] as? [String: Any] else { return nil }
        let total = (data["total_credits"] as? NSNumber)?.doubleValue ?? 0, used = (data["total_usage"] as? NSNumber)?.doubleValue ?? 0
        return (total - used, used)
    }
}

/// Reading handwriting with a cloud model that can see: the iPad reads the page first (fast, free, with positions),
/// then the model looks at the page and corrects each line. The iPad's guesses stay searchable.
enum CloudRead {
    static func check(_ p: Page, nb: Notebook, pkg: URL, _ lines: [OCRLine]) async -> [OCRLine] {
        guard !lines.isEmpty else { return lines }
        let img = PageRenderer.image(page: p, nb: nb, pkg: pkg, width: 1200, background: false)
        guard let part = AI.image(img, quality: 0.7) else { return lines }
        let listing = lines.enumerated().map { "\($0.offset + 1). [y \(Int($0.element.box[1]))–\(Int($0.element.box[3]))] \($0.element.text)" }.joined(separator: "\n")
        let sys = "You read handwriting. You get a page image and what a recognizer read on each line (with each line's vertical position, in units of 1/800 of the page width). Return exactly what is written on each line, fixing misreadings. Keep the same number of lines in the same order; use math symbols as written (e.g. τ, σ, ∫, °). Reply as JSON {\"lines\": [\"…\", …]}."
        guard let o = try? await AI.json(sys, [["type": "text", "text": listing], part], maxTokens: 3000, purpose: "Reading handwriting"),
              let ls = o["lines"] as? [String], ls.count == lines.count else { return lines }
        var out = lines
        for k in out.indices {
            let t = ls[k].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t != out[k].text else { continue }
            out[k].alts = (out[k].alts ?? []) + [out[k].text]
            out[k].text = t
            out[k].src = (out[k].src ?? "") + "+cloud"
        }
        return out
    }
}

/// What the app has spent on the AI service, by feature (kept on this iPad).
enum Ledger {
    struct Row: Codable { var cost = 0.0, tokens = 0, calls = 0 }
    static let key = "sn.ai.ledger"
    @MainActor static var rows: [String: Row] {
        get { (UserDefaults.standard.data(forKey: key)).flatMap { try? JSONDecoder().decode([String: Row].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
    @MainActor static func add(_ purpose: String, cost: Double?, tokens: Int) {
        var r = rows; var x = r[purpose] ?? Row()
        x.cost += cost ?? 0; x.tokens += tokens; x.calls += 1
        r[purpose] = x; rows = r
    }
    @MainActor static func reset() { rows = [:] }
}
