import UIKit

/// Talks to the Anthropic API with your own key (Settings › Claude).
enum Claude {
    struct Reply { var text: String; var marks: [[String: Any]] }
    enum Failure: LocalizedError {
        case noKey, http(Int, String), bad
        var errorDescription: String? {
            switch self {
            case .noKey: return "Add your Claude API key in Settings first."
            case .http(let c, let m): return "Claude returned an error (\(c)): \(m)"
            case .bad: return "Claude's answer couldn't be read. Try again."
            }
        }
    }

    struct Mode: Identifiable { let id: String; let title: String }
    static let modes: [Mode] = [Mode(id: "check", title: "Check my work"), Mode(id: "hint", title: "Give me a hint"), Mode(id: "explain", title: "Explain the idea"), Mode(id: "solve", title: "Walk me through it")]

    static let rules = """
    You are a patient, precise engineering tutor looking at a student's handwritten page in a notes app. Teach like a good TA: point at exactly where the work goes wrong, say why in plain words, and let the student fix it before handing over answers. Solve with the same method and equations the student is using. Do not invent problems; if the work is right, say so.

    You can mark the page. Coordinates: x runs 0-1000 across the image width and y runs downward in the SAME unit size. For each spot you comment on, add a mark:
    kind: "error" (wrong), "warn" (risky, unclear, missing units or steps), "good" (a genuinely good step, at most 2), "note" (a spot your explanation refers to); shape: "circle" around a symbol or number, "box" around a line or step; box: [x0,y0,x1,y1] tight around exactly that handwriting; title (2-6 words); explain (1-2 sentences); hint (a guiding question); fix (the corrected step).

    Write math in readable Unicode, not LaTeX: v₀, θ, √2, x², Σ, ∫, ½, ·, ×. "reply" is the chat message: the direct verdict first, then what to look at. For a full walkthrough put numbered steps in "reply", each with the equation, the numbers substituted with units, and one line on why the step exists.
    Reply with only JSON: {"reply":"...","marks":[{"kind":"error","shape":"circle","box":[120,340,260,400],"title":"...","explain":"...","hint":"...","fix":"..."}]}
    """

    static let modePrompts: [String: String] = [
        "check": "Check this work. Mark every mistake and anything risky, starting with the first error. Keep each explain short; the student will ask if they want more.",
        "hint": "Give one hint toward the next step or the first mistake only. Mark that spot. Do not give the answer or the fix.",
        "explain": "Explain the key idea or method this problem relies on, tied to what the student wrote, in the reply. Mark the spots you refer to.",
        "solve": "Walk through a complete, correct solution step by step in the reply, and mark each place where the student's work departs from it."
    ]

    static func ask(image: UIImage, imageHeightUnits: Int, history: [TutorMessage], prompt: String) async throws -> Reply {
        let key = AppSettings.shared.apiKey
        guard !key.isEmpty else { throw Failure.noKey }
        guard let jpeg = image.jpegData(compressionQuality: 0.85) else { throw Failure.bad }
        var messages: [[String: Any]] = []
        for m in history.suffix(10) { messages.append(["role": m.role == "assistant" ? "assistant" : "user", "content": m.text]) }
        messages.append(["role": "user", "content": [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]],
            ["type": "text", "text": "The image is the student's page, 1000 x \(imageHeightUnits) units.\n\n\(prompt)"]
        ]])
        // The API needs alternating roles starting with user.
        var cleaned: [[String: Any]] = []
        for m in messages {
            if let last = cleaned.last, (last["role"] as? String) == (m["role"] as? String) { cleaned.removeLast() }
            cleaned.append(m)
        }
        while let first = cleaned.first, (first["role"] as? String) != "user" { cleaned.removeFirst() }
        let body: [String: Any] = ["model": AppSettings.shared.claudeModel, "max_tokens": 4096, "system": rules, "messages": cleaned]
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else {
            let msg = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? ""
            throw Failure.http(code, msg)
        }
        let text = ((json?["content"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined()
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"),
              let obj = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any] else {
            return Reply(text: text, marks: [])
        }
        return Reply(text: (obj["reply"] as? String) ?? "", marks: (obj["marks"] as? [[String: Any]]) ?? [])
    }
}
