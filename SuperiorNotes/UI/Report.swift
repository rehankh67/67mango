import SwiftUI
import UIKit

/// Report a problem: a small button in the library header and in the tab bar. It takes a screenshot of what's
/// on screen, the app's state (build, device, memory, what's open, how the page view is doing) and what you
/// write, and sends them to the connector server, where Claude reads every tester's reports.
enum Report {
    static let server = "https://superior-notes-mcp.rehan0kh.workers.dev"

    /// What's on screen right now (before the report sheet covers it), about 1200 px wide.
    @MainActor static func screenshot() -> UIImage? {
        guard let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return nil }
        let size = win.bounds.size, s = min(1, 1200 / max(size.width, 1))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = s
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in win.drawHierarchy(in: win.bounds, afterScreenUpdates: false) }
    }

    @MainActor static func state() -> [String: String] {
        let lib = Library.shared, ui = UIState.shared, t = Settings.shared.t
        var m = utsname(); uname(&m)
        let model = withUnsafeBytes(of: &m.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let info = Bundle.main.infoDictionary ?? [:]
        let free = ((try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage).map { "\($0 / 1_000_000) MB" } ?? "?"
        var d: [String: String] = [
            "build": "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))",
            "device": "\(model) · iPadOS \(UIDevice.current.systemVersion) · \(ProcessInfo.processInfo.physicalMemory / 1_000_000_000) GB",
            "memory": String(format: "%.0f MB used", MemTest.footprint()),
            "disk free": free,
            "battery": "\(Int(UIDevice.current.batteryLevel * 100))% \(UIDevice.current.batteryState == .charging ? "charging" : "")",
            "lighter mode": (Power.lite ? "on" : "off") + (Power.slowChip ? " (older iPad)" : "") + (Power.low ? ", Low Power Mode" : "") + (Power.hot ? ", hot" : "") + " · setting \(Power.liteSetting)",
            "ink timing": InkStats.shared.summary,
            "look": Power.simpleUI ? "simple (no glass)" : "glass",
            "tabs": "\(lib.tabs.count)",
            "arranging": "\(ui.arranging)", "side window": "\(ui.peek)",
            "modal": ui.modal.map { "\($0)" } ?? "none",
            "toolbars": t.barList.map { "\($0.id): \($0.items.joined(separator: ","))" }.joined(separator: " | "),
            "tool": "\(t.tool) pen \(t.pen.color) \(t.pen.w)",
        ]
        switch lib.view {
        case .library(let f): d["screen"] = "library \(f.flatMap { lib.items[$0]?.name } ?? "top")"
        case .doc(let id):
            let it = lib.items[id]
            d["screen"] = "notebook \(it?.name ?? id) (\(it?.type.rawValue ?? "?"))"
            if let e = Tools.editor(id) {
                d["notebook"] = "page \(e.curPage + 1)/\(e.nb.pages.count) · zoom \(e.zoom) · fly \(e.fly ?? "none") · quick \(e.quick != nil) · comments open \(e.cmOpens.count) · selection \(e.sel != nil) · shape \(e.shp != nil) · text \(e.textEditing != nil) · gone \(e.gone)"
                d["page view"] = e.canvas?.diagnostics ?? "no canvas"
            }
        }
        return d
    }

    /// Sends it; true when the server has it.
    static func send(text: String, state: [String: String], image: UIImage?, profile: String? = nil) async -> Bool {
        guard let url = URL(string: server + "/report") else { return false }
        var body: [String: Any] = ["text": text, "state": state, "at": Date().timeIntervalSince1970]
        if let jpg = image?.jpegData(compressionQuality: 0.55) { body["shot"] = jpg.base64EncodedString() }
        if let profile { body["profile"] = String(profile.prefix(3_000_000)) }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return false }
        var req = URLRequest(url: url); req.httpMethod = "POST"; req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type"); req.timeoutInterval = profile == nil ? 30 : 90
        guard let (_, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return true
    }
}

/// The small report button.
struct ReportButton: View {
    var size: CGFloat = 40
    /// What's sent along, captured the moment the button is tapped. `.sheet(item:)` hands this exact value to the
    /// sheet: with `.sheet(isPresented:)` the first sheet after the button appeared was built from the empty
    /// starting values (half the reports arrived with no screenshot and no app state).
    struct Capture: Identifiable { let id = UUID(); let shot: UIImage?; let state: [String: String] }
    @State private var cap: Capture?
    var body: some View {
        Button {
            cap = Capture(shot: Report.screenshot(), state: Report.state())
        } label: {
            Image(systemName: "ladybug").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(Color.secondary)
                .frame(width: size, height: size).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Report a problem")
        .sheet(item: $cap) { c in ReportSheet(shot: c.shot, state: c.state) { cap = nil } }
    }
}

struct ReportSheet: View {
    let shot: UIImage?
    let state: [String: String]
    let done: () -> Void
    @State private var text = ""
    @State private var withShot = true
    @State private var sending = false
    @State private var failed = false
    @FocusState private var focus: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Record 1 minute of use", systemImage: "record.circle") {
                        done()
                        Task { @MainActor in try? await Task.sleep(for: .seconds(0.7)); LiveProfile.shared.start() }
                    }
                } footer: { Text("For lag: use the app normally for a minute. It sends itself when done.") }
                Section {
                    TextEditor(text: $text).frame(minHeight: 120).focused($focus)
                        .overlay(alignment: .topLeading) { if text.isEmpty { Text("What happened? What were you doing?").foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false) } }
                }
                if let shot {
                    Section {
                        Toggle("Include screenshot", isOn: $withShot)
                        if withShot { Image(uiImage: shot).resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: UIK.field)) }
                    }
                }
                Section("Sent along") {
                    ForEach(state.keys.sorted(), id: \.self) { k in
                        LabeledContent(k) { Text(state[k] ?? "").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(3) }
                    }
                }
                if failed { Section { Text("Couldn't send — check the connection and try again.").foregroundStyle(.red) } }
            }
            .navigationTitle("Report a problem").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: done) }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() } else {
                        Button("Send") {
                            sending = true; failed = false
                            let t = text, s = state, img = withShot ? shot : nil
                            Task {
                                let ok = await Report.send(text: t, state: s, image: img)
                                sending = false
                                if ok { UIState.shared.say("Report sent — thanks"); done() } else { failed = true }
                            }
                        }
                        .fontWeight(.semibold).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .onAppear { focus = true }
        }
    }
}
