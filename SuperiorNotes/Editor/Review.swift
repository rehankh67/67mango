import SwiftUI

/// A simple study timer: start / pause, next question, reset. Lives with the open notebook.
@MainActor
final class StudySession: ObservableObject {
    @Published var shown = false
    @Published var running = false
    @Published var laps: [TimeInterval] = []
    private var start: Date?
    private var acc: TimeInterval = 0

    func current(_ now: Date = Date()) -> TimeInterval { acc + (running ? now.timeIntervalSince(start ?? now) : 0) }
    func total(_ now: Date = Date()) -> TimeInterval { laps.reduce(0, +) + current(now) }
    func toggle() {
        let now = Date()
        if running { acc += now.timeIntervalSince(start ?? now); running = false } else { start = now; running = true }
    }
    func lap() { let now = Date(), c = current(now); guard c >= 1 else { return }; laps.append(c); acc = 0; start = now }
    func reset() { laps = []; acc = 0; running = false; start = nil }

    static func fmt(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.down)), h = s / 3600, m = (s % 3600) / 60, ss = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, ss) : String(format: "%d:%02d", m, ss)
    }
}

/// Watches the timer itself (the page doesn't redraw for it).
struct TimerSlot: View {
    @ObservedObject var s: StudySession
    var body: some View { if s.shown { TimerPill(s: s).transition(.opacity.combined(with: .scale(0.9))) } }
}

struct TimerPill: View {
    @ObservedObject var s: StudySession
    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    Button { s.toggle() } label: {
                        Image(systemName: s.running ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(s.running ? "Pause" : "Start")
                    // ticks only while running; paused, it's plain text (no work at all)
                    if s.running {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(StudySession.fmt(s.current(ctx.date))).font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit()).frame(minWidth: 52)
                        }
                    } else {
                        Text(StudySession.fmt(s.current())).font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit()).frame(minWidth: 52)
                    }
                    Menu {
                        Button("Next question", systemImage: "arrow.right") { s.lap() }.disabled(!s.running)
                        if !s.laps.isEmpty {
                            Section("Total \(StudySession.fmt(s.total())) · average \(StudySession.fmt(s.laps.reduce(0, +) / Double(s.laps.count)))") {
                                ForEach(Array(s.laps.enumerated().reversed()), id: \.offset) { i, t in Text("Question \(i + 1)   \(StudySession.fmt(t))") }
                            }
                        }
                        Divider()
                        Button("Reset", systemImage: "arrow.counterclockwise") { s.reset() }
                        Button("Hide timer", systemImage: "xmark") { s.shown = false }
                    } label: {
                        Text(s.laps.isEmpty ? "" : "Q\(s.laps.count + 1)").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(minWidth: s.laps.isEmpty ? 30 : 38, minHeight: 36)
                            .overlay { if s.laps.isEmpty { Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)) } }
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Timer options")
                }
                .padding(.horizontal, 6)
                .glassEffect(Glass.sn(), in: Capsule())
            }
        }
    }
}
