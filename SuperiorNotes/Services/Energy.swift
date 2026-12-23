import SwiftUI
import UIKit
import Darwin

/// Battery monitor: what the iPad's battery is doing, how much processor time the app uses, and where that time goes.
/// Costs nothing while off (one bool check per measured section). While on, it samples every 5 seconds.
final class Energy: ObservableObject {
    static let shared = Energy()
    static var on = false

    // MARK: timing sections (any thread)
    private let lock = NSLock()
    private var cpu: [String: Double] = [:]          // seconds of processor time per section this session
    private var calls: [String: Int] = [:]
    @inline(__always) static func threadCPU() -> Double {
        var ts = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &ts)
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1e9
    }
    /// Start timing a section: `let t = Energy.begin(); defer { Energy.end("Saving", t) }`
    @inline(__always) static func begin() -> Double { on && !Diag.off ? threadCPU() : -1 }
    @inline(__always) static func end(_ k: String, _ t0: Double) {
        guard t0 >= 0 else { return }
        let d = threadCPU() - t0
        shared.lock.lock(); shared.cpu[k, default: 0] += d; shared.calls[k, default: 0] += 1; shared.lock.unlock()
    }
    /// Seconds of processor time per section so far (for the performance profile).
    static func sectionTimes() -> [String: Double] { shared.lock.lock(); defer { shared.lock.unlock() }; return shared.cpu }
    static func sectionCalls() -> [String: Int] { shared.lock.lock(); defer { shared.lock.unlock() }; return shared.calls }
    static func resetSections() { shared.lock.lock(); shared.cpu = [:]; shared.calls = [:]; shared.lock.unlock() }
    static func processCPU() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(u.ru_utime) + s(u.ru_stime)
    }

    // MARK: samples
    struct Sample { let t: Date; let level: Float; let cpu: Double; let charging: Bool; let bright: CGFloat }
    @Published private(set) var samples: [Sample] = []
    @Published private(set) var sections: [(String, Double, Int)] = []
    @Published private(set) var cpuNow: Double = 0       // % of one core, last 5 s
    private var timer: Timer?
    private(set) var started = Date()
    private var cpu0 = 0.0

    @MainActor func set(_ enabled: Bool) {
        guard enabled != Self.on else { return }
        Self.on = enabled
        UIDevice.current.isBatteryMonitoringEnabled = true     // also used to read handwriting while charging
        timer?.invalidate(); timer = nil
        if enabled {
            reset()
            let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in self?.sample() }
            t.tolerance = 5
            RunLoop.main.add(t, forMode: .common); timer = t
        }
    }
    @MainActor func reset() {
        lock.lock(); cpu = [:]; calls = [:]; lock.unlock()
        samples = []; sections = []; cpuNow = 0
        started = Date(); cpu0 = Self.processCPU()
        sample()
    }
    @MainActor private func sample() {
        let d = UIDevice.current
        let s = Sample(t: Date(), level: d.batteryLevel, cpu: Self.processCPU(),
                       charging: d.batteryState == .charging || d.batteryState == .full, bright: UIScreen.main.brightness)
        if let last = samples.last { cpuNow = max(0, (s.cpu - last.cpu) / max(0.5, s.t.timeIntervalSince(last.t)) * 100) }
        samples.append(s)
        if samples.count > 2000 { samples.removeFirst(samples.count - 2000) }
        lock.lock(); let c = cpu, n = calls; lock.unlock()
        let measured = c.values.reduce(0, +), total = s.cpu - cpu0
        var l = c.map { ($0.key, $0.value, n[$0.key] ?? 0) }
        l.append(("Everything else", max(0, total - measured), 0))
        sections = l.sorted { $0.1 > $1.1 }
        appendLog(s)
    }

    // MARK: derived numbers
    var session: TimeInterval { Date().timeIntervalSince(started) }
    var appCPU: Double { guard let f = samples.first, let l = samples.last, l.t > f.t else { return 0 }; return (l.cpu - f.cpu) / l.t.timeIntervalSince(f.t) * 100 }
    /// Battery % per hour since the last time it was plugged in or the monitor was reset (needs a few minutes and a 1% drop).
    var drainPerHour: Double? {
        let run = samples.reversed().prefix { !$0.charging && $0.level >= 0 }
        guard let newest = run.first, let oldest = run.last else { return nil }
        let dt = newest.t.timeIntervalSince(oldest.t), dl = Double(oldest.level - newest.level) * 100
        guard dt > 300, dl >= 1 else { return nil }
        return dl / (dt / 3600)
    }
    var level: Float { samples.last?.level ?? UIDevice.current.batteryLevel }

    // MARK: log (CSV in a hidden folder, shared from the panel)
    let logURL: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".Energy")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("battery-log.csv")
    }()
    private func appendLog(_ s: Sample) {
        let f = ISO8601DateFormatter()
        let line = "\(f.string(from: s.t)),\(Int((s.level * 100).rounded())),\(s.charging ? 1 : 0),\(String(format: "%.1f", cpuNow)),\(String(format: "%.2f", s.bright)),\(ProcessInfo.processInfo.thermalState.rawValue),\(ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0)\n"
        if !FileManager.default.fileExists(atPath: logURL.path) {
            try? "time,battery_pct,charging,app_cpu_pct,brightness,thermal,low_power\n".write(to: logURL, atomically: true, encoding: .utf8)
        }
        if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); try? h.write(contentsOf: Data(line.utf8)); try? h.close() }
    }
}

/// The small readout in the corner. Tap for the full panel.
struct EnergyHUD: View {
    @ObservedObject var e = Energy.shared
    var detail = true          // drain rate (battery monitor on); the CPU figure stays in the full panel
    var clock = false          // full screen: the time too, since the status bar is hidden
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 8) {
                if clock {
                    TimelineView(.everyMinute) { c in Text(c.date, format: .dateTime.hour().minute()) }
                }
                Image(systemName: symbol)
                Text("\(Int((level * 100).rounded()))%")
                if detail, let d = e.drainPerHour { Text("−\(String(format: "%.1f", d))%/h").foregroundStyle(.secondary) }
            }
            .font(.system(size: 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12).frame(height: 32)
            .surface(in: Capsule())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open) { StatusSheet().presentationSizing(.form) }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in tick += 1 }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in tick += 1 }
    }
    @State private var tick = 0
    var level: Float { let _ = tick; let l = detail ? e.level : UIDevice.current.batteryLevel; return max(0, l) }
    var symbol: String {
        let _ = tick
        if [.charging, .full].contains(UIDevice.current.batteryState) { return "battery.100.bolt" }
        let l = level
        return l > 0.88 ? "battery.100" : l > 0.62 ? "battery.75" : l > 0.37 ? "battery.50" : l > 0.12 ? "battery.25" : "battery.0"
    }
}

struct EnergySheet: View {
    @ObservedObject var e = Energy.shared
    @Environment(\.dismiss) var dismiss
    func dur(_ t: TimeInterval) -> String { t < 3600 ? "\(Int(t / 60)) min" : String(format: "%.1f h", t / 3600) }
    var thermal: String { ["Normal", "Warm", "Hot", "Critical"][min(3, ProcessInfo.processInfo.thermalState.rawValue)] }
    var body: some View {
        NavigationStack {
            Form {
                Section("Battery") {
                    LabeledContent("Level", value: "\(Int((e.level * 100).rounded()))%\(e.samples.last?.charging == true ? " (charging)" : "")")
                    LabeledContent("Drain", value: e.drainPerHour.map { String(format: "%.1f%% per hour", $0) } ?? "Measuring…")
                    if let d = e.drainPerHour, d > 0, e.samples.last?.charging != true {
                        LabeledContent("Time left at this rate", value: dur(Double(e.level) * 100 / d * 3600))
                    }
                    LabeledContent("Screen brightness", value: "\(Int(((e.samples.last?.bright ?? UIScreen.main.brightness) * 100).rounded()))%")
                    LabeledContent("Low Power Mode", value: ProcessInfo.processInfo.isLowPowerModeEnabled ? "On" : "Off")
                    LabeledContent("Temperature", value: thermal)
                }
                Section {
                    LabeledContent("Right now", value: String(format: "%.1f%%", e.cpuNow))
                    LabeledContent("Average", value: String(format: "%.1f%%", e.appCPU))
                    LabeledContent("Measured for", value: dur(e.session))
                } header: { Text("App processor use") } footer: { Text("Percent of one processor core. Idle should sit near 0%.") }
                Section("Where the time goes") {
                    let total = max(1e-6, e.sections.reduce(0) { $0 + $1.1 })
                    ForEach(e.sections, id: \.0) { s in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(s.0)
                                Spacer()
                                Text(String(format: "%.2f s", s.1)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            GeometryReader { g in
                                Capsule().fill(Color.accentColor.opacity(0.25))
                                    .overlay(alignment: .leading) { Capsule().fill(Color.accentColor).frame(width: g.size.width * s.1 / total) }
                            }
                            .frame(height: 5)
                        }
                        .padding(.vertical, 2)
                    }
                }
                Section {
                    Button("Reset") { e.reset() }
                    Button("Share Log") { Share.present([e.logURL]) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Battery").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}


/// Keeps a small readout in a corner of the screen (bottom right to start). Drag it and it settles in the
/// nearest corner, which is remembered.
struct MovableCorner<C: View>: View {
    @ViewBuilder var content: C
    @EnvironmentObject var ui: UIState
    @EnvironmentObject var set: Settings
    /// a toolbar sits on that edge (only matters inside a notebook)
    func edgeBusy(_ e: String) -> Bool { if case .doc = Library.shared.view { return set.t.onSide(e) }; return false }
    @AppStorage("sn.hudCorner") private var corner = "br"
    @State private var drag: CGSize = .zero
    var body: some View {
        GeometryReader { g in
            let a: Alignment = ["tl": .topLeading, "tr": .topTrailing, "bl": .bottomLeading][corner] ?? .bottomTrailing
            content
                .offset(drag)
                .scaleEffect(drag == .zero ? 1 : 1.04)
                .gesture(
                    DragGesture(minimumDistance: 6, coordinateSpace: .named("hud"))
                        .onChanged { drag = $0.translation }
                        .onEnded { v in
                            let p = v.location
                            let c = (p.y < g.size.height / 2 ? "t" : "b") + (p.x < g.size.width / 2 ? "l" : "r")
                            withAnimation(.snappy) { corner = c; drag = .zero }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                )
                .padding(corner.hasSuffix("l") ? .leading : .trailing, 16 + (edgeBusy(corner.hasSuffix("l") ? "left" : "right") ? 76 : 0) + (corner.hasSuffix("r") ? ui.rightPanel : 0))
                .padding(corner.hasPrefix("t") ? .top : .bottom, (corner.hasPrefix("t") ? 70 : 20) + (edgeBusy(corner.hasPrefix("t") ? "top" : "bottom") ? 68 : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: a)
                .opacity(ui.railMoving ? 0 : 1)
                .animation(.easeOut(duration: 0.15), value: ui.railMoving)
        }
        .coordinateSpace(name: "hud")
    }
}


/// Tap the clock/battery readout: what's running right now — add-ons, the AI service and its money, the AI
/// connector, and the battery.
struct StatusSheet: View {
    @ObservedObject var e = Energy.shared
    @ObservedObject var adds = Addons.shared
    @ObservedObject var remote = Remote.shared
    @EnvironmentObject var set: Settings
    @Environment(\.dismiss) var dismiss
    @State private var battery = false
    @State private var bal: (left: Double, used: Double)?
    @State private var day: Double?
    @State private var rate: Double?
    func money(_ v: Double) -> String { v > 0 && v < 0.01 ? String(format: "$%.4f", v) : String(format: "$%.2f", v) }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Battery", value: "\(Int((e.level * 100).rounded()))%" + (e.drainPerHour.map { String(format: " · −%.1f%%/h", $0) } ?? ""))
                    LabeledContent("CPU", value: String(format: "%.0f%%", e.cpuNow))
                    Button("Battery details") { battery = true }
                } header: { Text("This iPad") }
                Section {
                    let on = adds.list.filter(\.on)
                    if on.isEmpty { Text("No add-ons on").foregroundStyle(.secondary) }
                    ForEach(on) { a in
                        HStack(spacing: 10) {
                            AddonIcon(symbol: a.symbol).frame(width: 24).foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name)
                                Text([a.watchesHold ? "turns held strokes into parts" : nil, a.watchesStrokes ? "reads every stroke" : nil,
                                      (a.buttons ?? []).isEmpty ? nil : "\((a.buttons ?? []).count) buttons", a.edited == true ? "changed by you or an AI" : nil,
                                      adds.drawMode == a.id ? "drawing mode on" : nil].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { a.on }, set: { _ in adds.toggle(a.id); Remote.shared.announce() })).labelsHidden()
                        }
                    }
                } header: { Text("Add-ons running") }
                Section {
                    LabeledContent("Service", value: AI.ready ? AI.provider.name + " · " + set.t.cloudModel : "Not set up")
                    if let b = bal {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { Text("Credit"); Spacer(); Text(money(b.left) + " left").foregroundStyle(.secondary).monospacedDigit() }
                            Meter(used: b.used, total: b.left + b.used)
                        }
                    }
                    if let d = day { LabeledContent("Spent today", value: money(d)) }
                    if let b = bal, let r = rate, r > 0 { LabeledContent("Runs out in", value: AI.runway(b.left / r)) }
                    if AI.spent > 0 { LabeledContent("This session", value: money(AI.spent)) }
                    let l = Ledger.rows
                    if !l.isEmpty { LabeledContent("All time (this iPad)", value: money(l.values.reduce(0) { $0 + $1.cost }) + " · \(l.values.reduce(0) { $0 + $1.calls }) requests") }
                } header: { Text("AI") }
                Section {
                    LabeledContent("AI connector", value: set.t.remoteOn ? remote.state : "Off")
                    if let c = remote.lastCall { LabeledContent("Last thing it did", value: c.replacingOccurrences(of: "_", with: " ")) }
                }
            }
            .navigationTitle("Status").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $battery) { EnergySheet().presentationSizing(.form) }
            .task { bal = await AI.balance(); let u = await AI.keyUsage(); day = u?.day; rate = u.flatMap(AI.burnPerDay) }
        }
    }
}
