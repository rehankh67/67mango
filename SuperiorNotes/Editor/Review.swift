import SwiftUI

// MARK: - study timer

/// Times each question: start, Next question (lap), Finish shows the stats.
@MainActor
final class StudySession: ObservableObject {
    @Published var running = false
    @Published var laps: [TimeInterval] = []
    @Published var finished = false
    @Published var target: Double = 0          // minutes per question (0 = none)
    private var start: Date?
    private var acc: TimeInterval = 0          // current question, before the running stretch

    var active: Bool { running || acc > 0 || !laps.isEmpty }
    func current(_ now: Date = Date()) -> TimeInterval { acc + (running ? now.timeIntervalSince(start ?? now) : 0) }
    func total(_ now: Date = Date()) -> TimeInterval { laps.reduce(0, +) + current(now) }

    func toggle() {
        let now = Date()
        if running { acc += now.timeIntervalSince(start ?? now); running = false }
        else { if finished { reset() }; start = now; running = true }
    }
    func lap() {
        let now = Date(), c = current(now)
        guard c >= 1 else { return }
        laps.append(c); acc = 0; start = now
    }
    func finish() {
        if current() >= 1 { laps.append(current()) }
        acc = 0; running = false; finished = true
    }
    func reset() { laps = []; acc = 0; running = false; finished = false; start = nil }

    static func fmt(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.down)), h = s / 3600, m = (s % 3600) / 60, ss = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, ss) : String(format: "%d:%02d", m, ss)
    }
}

struct StudyTimerView: View {
    @ObservedObject var s: StudySession
    var body: some View {
        VStack(spacing: 12) {
            if s.finished { stats } else { clock }
        }
    }

    var clock: some View {
        // ticks only while running (no work when paused)
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = s.running ? ctx.date : Date()
            let cur = s.current(now), over = s.target > 0 && cur > s.target * 60
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Question \(s.laps.count + 1)").font(.subheadline).foregroundStyle(.secondary)
                        Text(StudySession.fmt(cur)).font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(over ? Color.orange : Color.primary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Total").font(.subheadline).foregroundStyle(.secondary)
                        Text(StudySession.fmt(s.total(now))).font(.title3.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Button { s.toggle() } label: {
                        Label(s.running ? "Pause" : (s.active ? "Resume" : "Start"), systemImage: s.running ? "pause.fill" : "play.fill").frame(maxWidth: .infinity)
                    }.buttonStyle(.glassProminent).controlSize(.large)
                    Button { s.lap() } label: { Label("Next", systemImage: "arrow.right").frame(maxWidth: .infinity) }
                        .buttonStyle(.glass).controlSize(.large).disabled(!s.running)
                    Button { s.finish() } label: { Image(systemName: "flag.checkered").frame(width: 30) }
                        .buttonStyle(.glass).controlSize(.large).disabled(!s.active).accessibilityLabel("Finish")
                }
                HStack {
                    Text("Goal per question").font(.subheadline)
                    Spacer()
                    Text(s.target > 0 ? "\(Int(s.target)) min" : "None").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Stepper("", value: $s.target, in: 0...60, step: 1).labelsHidden().fixedSize()
                }
                if !s.laps.isEmpty {
                    VStack(spacing: 4) {
                        ForEach(Array(s.laps.enumerated().reversed()).prefix(4), id: \.offset) { i, t in
                            HStack {
                                Text("Q\(i + 1)").font(.subheadline).foregroundStyle(.secondary)
                                Spacer()
                                Text(StudySession.fmt(t)).font(.subheadline.monospacedDigit())
                                    .foregroundStyle(s.target > 0 && t > s.target * 60 ? Color.orange : Color.primary)
                            }
                        }
                    }
                }
            }
        }
    }

    var stats: some View {
        let L = s.laps, tot = L.reduce(0, +), avg = L.isEmpty ? 0 : tot / Double(L.count)
        let mx = L.max() ?? 1, fast = L.enumerated().min { $0.1 < $1.1 }, slow = L.enumerated().max { $0.1 < $1.1 }
        let onGoal = s.target > 0 ? L.filter { $0 <= s.target * 60 }.count : nil
        return VStack(alignment: .leading, spacing: 12) {
            Text("Done").font(.title3.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow { stat("Questions", "\(L.count)"); stat("Total", StudySession.fmt(tot)) }
                GridRow { stat("Average", StudySession.fmt(avg)); if let onGoal { stat("On goal", "\(onGoal) of \(L.count)") } else { stat("", "") } }
                if let f = fast, let sl = slow, L.count > 1 {
                    GridRow { stat("Fastest", "Q\(f.0 + 1) · \(StudySession.fmt(f.1))"); stat("Slowest", "Q\(sl.0 + 1) · \(StudySession.fmt(sl.1))") }
                }
            }
            VStack(spacing: 5) {
                ForEach(Array(L.enumerated()), id: \.offset) { i, t in
                    HStack(spacing: 8) {
                        Text("Q\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
                        GeometryReader { g in
                            Capsule().fill(s.target > 0 && t > s.target * 60 ? Color.orange : Color.accentColor)
                                .frame(width: max(6, g.size.width * CGFloat(t / max(mx, 1))))
                        }.frame(height: 10)
                        Text(StudySession.fmt(t)).font(.caption.monospacedDigit()).frame(width: 48, alignment: .trailing)
                    }
                }
            }
            Button { s.reset() } label: { Text("New session").frame(maxWidth: .infinity) }.buttonStyle(.glass).controlSize(.large)
        }
    }
    func stat(_ l: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(l).font(.caption).foregroundStyle(.secondary)
            Text(v).font(.headline.monospacedDigit())
        }
    }
}

/// Small running clock over the page while a session runs (outside Review).
struct TimerPill: View {
    @ObservedObject var s: StudySession
    var tap: () -> Void
    var body: some View {
        if s.running {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Button(action: tap) {
                    Label("Q\(s.laps.count + 1) · \(StudySession.fmt(s.current(ctx.date)))", systemImage: "timer")
                        .font(.subheadline.monospacedDigit().weight(.semibold)).padding(.horizontal, 12).frame(height: 34)
                }
                .buttonStyle(.glass)
            }
        }
    }
}

// MARK: - review

/// Review: look, don't write. Pencil and finger scroll; the side panel has the index, pages, history and the timer,
/// plus two presets to jump straight back into writing.
struct ReviewPanel: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    @AppStorage("review.tab") private var tab = "index"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("Review").font(.title3.weight(.semibold))
                Spacer()
                ForEach(Array(set.t.presets.pen.prefix(2).enumerated()), id: \.offset) { _, p in
                    Button { set.t.pen = p; set.t.tool = "pen" } label: {
                        Circle().fill(Color(hex: p.color)).frame(width: min(26, 8 + p.w * 2.4), height: min(26, 8 + p.w * 2.4))
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Write with this pen")
                }
            }
            StudyTimerView(s: ed.study)
                .padding(14)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Picker("Show", selection: $tab) {
                Text("Index").tag("index"); Text("Pages").tag("pages"); Text("History").tag("hist")
            }
            .pickerStyle(.segmented)
            ScrollView {
                switch tab {
                case "pages": pages
                case "hist": HistFly(ed: ed)
                default: IndexFly(ed: ed)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(16)
        .frame(width: 340)
        .frame(maxHeight: .infinity)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    var pages: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
            ForEach(Array(ed.nb.pages.enumerated()), id: \.element.id) { i, p in
                Button { ed.canvas?.jump(page: i, y: nil) } label: {
                    RefPage(page: p, nb: ed.nb, pkg: ed.pkg, width: 90, n: i + 1)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(i == ed.curPage ? Color.accentColor : .clear, lineWidth: 3).padding(-3))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
    }
}
