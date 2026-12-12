import UIKit

/// The Claude connector, iPad side: while the app is on screen it keeps a WebSocket open to the cloud relay
/// (cloud/ — a Cloudflare Worker), receives Claude's tool calls, runs them here on the real notebooks, and answers.
@MainActor final class Remote: NSObject, ObservableObject, URLSessionWebSocketDelegate {
    static let shared = Remote()
    @Published private(set) var state = "Off"          // Off · Connecting… · Connected · Can't reach the server
    @Published private(set) var lastCall: String?
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var retry = 1.0
    private var pinger: Timer?
    private var wanted = false
    private var lastHeard = Date()
    /// Drops a link that stopped answering and starts a fresh one.
    private func reconnect() {
        guard wanted else { return }
        pinger?.invalidate(); pinger = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        session?.invalidateAndCancel(); session = nil
        start()
    }

    var settings: ToolState { Settings.shared.t }
    /// The secret that pairs this iPad with Claude. Made once, kept in settings.
    var key: String {
        if Settings.shared.t.remoteKey.isEmpty {
            let chars = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
            Settings.shared.t.remoteKey = String((0..<40).map { _ in chars.randomElement()! })
        }
        return Settings.shared.t.remoteKey
    }
    var base: String { settings.remoteURL.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
    var connectorURL: String { base.isEmpty ? "" : "\(base)/mcp/\(key)" }

    func start() {
        wanted = settings.remoteOn && !settings.aiOff && !base.isEmpty
        guard wanted, task == nil, let u = URL(string: base.replacingOccurrences(of: "https://", with: "wss://").replacingOccurrences(of: "http://", with: "ws://") + "/ipad/\(key)") else {
            if !wanted { state = "Off" }
            return
        }
        state = "Connecting…"
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
        session = s
        let t = s.webSocketTask(with: u)
        task = t
        t.resume()
        receive()
        announce()
        pinger?.invalidate()
        lastHeard = Date()
        // a link that went quiet (the iPad slept, the network changed) can look open but be dead: if nothing has
        // come back for over a minute, or a ping can't be sent, connect again instead of waiting forever
        pinger = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let t = self.task else { return }
                if Date().timeIntervalSince(self.lastHeard) > 70 { self.reconnect(); return }
                t.send(.string(#"{"type":"ping"}"#)) { e in if e != nil { Task { @MainActor in self.reconnect() } } }
            }
        }
    }
    func stop() {
        wanted = false
        pinger?.invalidate(); pinger = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        session?.invalidateAndCancel(); session = nil
        state = "Off"
    }
    func restart() { stop(); start() }

    /// Tells the relay which tools exist (built-in + add-ons), so Claude sees them even while the iPad is away.
    func announce() {
        guard let t = task else { return }
        let msg: [String: Any] = ["type": "hello", "tools": Tools.everything.map(\.schema), "guide": Tools.guide]
        if let d = try? JSONSerialization.data(withJSONObject: msg), let s = String(data: d, encoding: .utf8) { t.send(.string(s)) { _ in } }
    }

    private func receive() {
        let mine = task
        task?.receive { [weak self] r in
            Task { @MainActor in
                guard let self, self.task === mine else { return }     // an old link's last word: not this one's
                switch r {
                case .failure: self.dropped()
                case .success(let m):
                    self.state = "Connected"; self.retry = 1; self.lastHeard = Date()
                    if case .string(let s) = m { self.handle(s) }
                    self.receive()
                }
            }
        }
    }
    private func handle(_ s: String) {
        guard let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let id = o["id"] as? String, let name = o["name"] as? String else { return }
        let args = o["args"] as? [String: Any] ?? [:]
        lastCall = name
        Task { @MainActor in
            Tools.source = "AI"
            let r = await Tools.runAsync(name, args)
            Tools.source = nil
            let reply: [String: Any] = ["id": id, "result": ["content": r.content, "isError": r.isError]]
            if let d = try? JSONSerialization.data(withJSONObject: reply), let t = String(data: d, encoding: .utf8) { self.task?.send(.string(t)) { _ in } }
        }
    }
    private func dropped() {
        task = nil
        pinger?.invalidate(); pinger = nil
        guard wanted else { state = "Off"; return }
        state = "Can't reach the server"
        let wait = retry
        retry = min(30, retry * 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.wanted, self.task == nil, UIApplication.shared.applicationState == .active else { return }
            self.start()
        }
    }
    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        Task { @MainActor in self.state = "Connected"; self.retry = 1; self.announce() }
    }
    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        Task { @MainActor in if self.task === webSocketTask { self.dropped() } }
    }
}
