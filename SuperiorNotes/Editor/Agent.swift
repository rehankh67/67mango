import UIKit

struct AgentLine: Identifiable { let id = UUID(); var role: String; var text: String; var img: UIImage? = nil }   // user · assistant · tool · error · seen

/// The Assistant: a cloud model (Settings → AI service) that can use every tool the app has — the same ones the
/// Claude connector offers — reading pages, writing in ink, drawing, organizing, running add-ons.
extension EditorController {
    static let agentRules = """
    You are the assistant inside Superior Notes, a handwriting notes app on the user's iPad. You can use the app's tools to \
    read, search, organize and write on notebooks. Pages are 800 units wide (about 1035 tall); x grows right, y grows down. \
    You are shown the page on screen with every request. Read a page (read_page) before writing on it and only write in \
    empty space. Notes are handwritten: use handwrite (ink) rather than write_text unless asked for typed text. For \
    diagrams use draw_shape and the add-on place_part tools (circuits, statics, logic gates). Make your marks look natural. \
    Be brief in chat: say what you did in a sentence or two. Format chat replies in Markdown and write maths in LaTeX \
    ($…$ inline, $$…$$ for displayed equations) — the chat renders both. Never delete or erase unless asked.
    """
    var agentTools: [[String: Any]] {
        Tools.everything.map { ["type": "function", "function": ["name": $0.name, "description": $0.about,
                                                                 "parameters": ["type": "object", "properties": $0.params, "required": $0.required]]] }
    }
    func clearAgent() { agent = []; agentMsgs = [] }

    func runAgent(_ text: String, tools useTools: Bool = true) async {
        guard !agentBusy else { return }
        agent.append(AgentLine(role: "user", text: text))
        agentBusy = true
        defer { agentBusy = false; chatRev += 1 }
        if agentMsgs.isEmpty { agentMsgs = [["role": "system", "content": Self.agentRules]] }
        flush()
        var content: [Any] = [["type": "text", "text": "On screen: notebook \(itemID), page \(curPage + 1) of \(nb.pages.count).\n\n\(text)"]]
        if curPage < nb.pages.count {
            let shot = PageRenderer.image(page: nb.pages[curPage], nb: nb, pkg: pkg, width: 900)
            if let part = AI.image(shot, quality: 0.6) { content.append(part); agent.append(AgentLine(role: "seen", text: "Looking at page \(curPage + 1)", img: shot)) }
        }
        agentMsgs.append(["role": "user", "content": content])
        let tools = useTools ? agentTools : []
        do {
            for _ in 0..<14 {
                trimImages()
                // the answer appears as it's written
                final class Live { var at: Int?; var last = Date.distantPast }
                let lv = Live()
                let (msg, _) = try await AI.stream(agentMsgs, tools: tools, maxTokens: 3000, purpose: "Assistant") { [weak self] t in
                    guard let self else { return }
                    if lv.at == nil { self.agent.append(AgentLine(role: "assistant", text: t)); lv.at = self.agent.count - 1 }
                    else if let k = lv.at, k < self.agent.count { self.agent[k].text = t }
                    if Date().timeIntervalSince(lv.last) > 0.25 { lv.last = Date(); self.chatRev += 1 }
                }
                let live = lv.at
                let said = AI.text(msg).trimmingCharacters(in: .whitespacesAndNewlines)
                let calls = (msg["tool_calls"] as? [[String: Any]]) ?? []
                if said.isEmpty && calls.isEmpty {
                    // nothing came back: say so (an empty turn kept in the chat also made the next question fail)
                    agent.append(AgentLine(role: "error", text: "No answer came back. Try again, or pick another model.")); break
                }
                var keep: [String: Any] = ["role": "assistant", "content": said.isEmpty ? NSNull() : said]
                if !calls.isEmpty { keep["tool_calls"] = calls }
                agentMsgs.append(keep)
                if let k = live, k < agent.count { if said.isEmpty { agent.remove(at: k) } else { agent[k].text = said } }
                else if !said.isEmpty { agent.append(AgentLine(role: "assistant", text: said)) }
                if calls.isEmpty { break }
                var pics: [Any] = []
                for c in calls {
                    let id = c["id"] as? String ?? UUID().uuidString
                    let f = c["function"] as? [String: Any] ?? [:]
                    let name = f["name"] as? String ?? ""
                    let raw = f["arguments"] as? String ?? "{}"
                    let args = (try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]) ?? [:]
                    Tools.source = "Assistant"
                    let r = await Tools.runAsync(name, args)
                    Tools.source = nil
                    agent.append(AgentLine(role: r.isError ? "error" : "tool", text: Self.describe(name, args, r)))
                    agentMsgs.append(["role": "tool", "tool_call_id": id, "content": String(r.text.prefix(12000))])
                    if let im = r.image, let part = AI.image(im, quality: 0.55) { pics.append(part); agent.append(AgentLine(role: "seen", text: "Read " + (args["notebook"] as? String ?? "the page") + ((args["page"] as? NSNumber).map { ", page \($0)" } ?? ""), img: im)) }
                    chatRev += 1
                }
                if !pics.isEmpty { agentMsgs.append(["role": "user", "content": [["type": "text", "text": "(Pictures of the pages read above.)"]] + pics]) }
            }
        } catch {
            agent.append(AgentLine(role: "error", text: error.localizedDescription))
        }
    }
    /// Old page pictures are dropped from the conversation (only the latest two are kept), so it stays cheap.
    private func trimImages() {
        var seen = 0
        for k in agentMsgs.indices.reversed() {
            guard var parts = agentMsgs[k]["content"] as? [[String: Any]], parts.contains(where: { $0["type"] as? String == "image_url" }) else { continue }
            seen += 1
            if seen > 2 { parts = parts.map { $0["type"] as? String == "image_url" ? ["type": "text", "text": "[page picture removed]"] : $0 }; agentMsgs[k]["content"] = parts }
        }
    }
    static func describe(_ name: String, _ a: [String: Any], _ r: ToolResult) -> String {
        let page = (a["page"] as? NSNumber).map { " · page \($0)" } ?? ""
        let what: String
        switch name {
        case "read_page": what = "Read the page"
        case "read_notebook": what = "Read the notebook"
        case "search": what = "Searched “\(a["query"] as? String ?? "")”"
        case "handwrite": what = "Wrote “\((a["text"] as? String ?? "").prefix(40))”"
        case "write_text": what = "Typed “\((a["text"] as? String ?? "").prefix(40))”"
        case "draw": what = "Drew"
        case "draw_shape": what = "Drew a \(a["shape"] as? String ?? "shape")"
        case "highlight": what = "Highlighted"
        case "erase": what = "Erased"
        default: what = name.replacingOccurrences(of: "addon_", with: "").replacingOccurrences(of: "_", with: " ").capitalized
        }
        return what + page + (r.isError ? " — " + r.text.prefix(80) : "")
    }
}


/// Messages typed in the app for the connected AI (the MCP connector): it reads them with get_messages and can
/// answer with reply_message, which shows up in the AI panel.
enum Inbox {
    struct Msg: Codable { var id = UID.make(); var text: String; var notebook: String; var page: Int; var at = Date(); var read = false }
    static let key = "sn.inbox"
    static var all: [Msg] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Msg].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(Array(newValue.suffix(50))), forKey: key) }
    }
    static func add(_ t: String, notebook: String, page: Int) { all = all + [Msg(text: t, notebook: notebook, page: page)] }
}
