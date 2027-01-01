import SwiftUI

/// The pens, highlighters, markers and paper your notes show you use most: pick which to keep.
struct HabitsSheet: View {
    /// Look through the whole library first (from Settings); otherwise what imports have shown.
    let scan: Bool
    @EnvironmentObject var ui: UIState
    @EnvironmentObject var set: Settings
    @State private var f: Habits.Found?
    @State private var off: Set<String> = []
    @State private var replace = false
    @State private var done = 0
    @State private var total = 0

    var body: some View {
        NavigationStack {
            Form {
                if let f {
                    if f.isEmpty {
                        ContentUnavailableView("Nothing new", systemImage: "pencil.and.scribble", description: Text("Either your presets match how you write already, or there isn't enough handwriting yet to tell."))
                    } else {
                        if !f.pens.isEmpty { Section("Pens") { ForEach(Array(f.pens.enumerated()), id: \.offset) { i, p in row("p\(i)", color: p.color, w: p.w, hl: false, dash: p.dash, flat: false, pen(p)) } } }
                        if !f.highlighters.isEmpty { Section("Highlighters") { ForEach(Array(f.highlighters.enumerated()), id: \.offset) { i, p in row("h\(i)", color: p.color, w: p.w, hl: true, dash: "solid", flat: p.cap == "flat", tip(p)) } } }
                        if !f.markers.isEmpty { Section("Markers") { ForEach(Array(f.markers.enumerated()), id: \.offset) { i, p in row("m\(i)", color: p.color, w: p.w, hl: true, dash: "solid", flat: p.cap == "flat", tip(p)) } } }
                        if f.paper != nil || f.size != nil {
                            Section("New notebooks") {
                                if let p = f.paper { Toggle("\(Ink.builtInPapers.first { $0.0 == p }?.1 ?? p) paper", isOn: on("paper")) }
                                if let s = f.size { Toggle("\(PaperSize.all.first { $0.id == s }?.name ?? s) pages", isOn: on("size")) }
                            }
                        }
                        if f.count > 0 {
                            Section {
                                Toggle("Replace the presets I have", isOn: $replace)
                            } footer: { Text(replace ? "Only for the tools listed here. Comment highlighters stay." : "They're added after the ones you have.") }
                        }
                    }
                } else {
                    HStack(spacing: 12) { ProgressView(); Text(total > 0 ? "Looking at how you write, \(done) of \(total)" : "Looking at how you write").foregroundStyle(.secondary).monospacedDigit() }
                }
            }
            .navigationTitle("What you use most").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(f?.isEmpty == true ? "Done" : "Not now") { ui.modal = nil } }
                if f?.isEmpty == false { ToolbarItem(placement: .confirmationAction) { Button("Use these") { use(); ui.modal = nil } } }
            }
        }
        .task { await look() }
    }

    private func on(_ k: String) -> Binding<Bool> { Binding(get: { !off.contains(k) }, set: { if $0 { off.remove(k) } else { off.insert(k) } }) }
    private func row(_ k: String, color: String, w: Double, hl: Bool, dash: String, flat: Bool, _ name: String) -> some View {
        Toggle(isOn: on(k)) {
            HStack(spacing: 14) {
                // a line as it writes
                Canvas { c, s in
                    let lw = min(20, hl ? w * 0.7 : w * 1.6)
                    var p = Path(); p.move(to: CGPoint(x: 12, y: s.height / 2)); p.addLine(to: CGPoint(x: s.width - 12, y: s.height / 2))
                    c.stroke(p, with: .color(Color(hex: color)), style: StrokeStyle(lineWidth: lw, lineCap: flat ? .butt : .round, dash: dash == "dash" ? [lw * 3, lw * 2.4] : dash == "dot" ? [0.1, lw * 2] : []))
                }
                .frame(width: 84, height: 30).background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.quaternary))
                .accessibilityHidden(true)
                Text(name)
            }
        }
    }
    private func pen(_ p: PenCfg) -> String { ColorWord.of(p.color) + String(format: ", %.1f", p.w) + (p.dash == "dash" ? ", dashed" : p.dash == "dot" ? ", dotted" : "") + (p.op.map { ", \(Int($0 * 100))%" } ?? "") }
    private func tip(_ p: HLCfg) -> String { ColorWord.of(p.color) + String(format: ", %.0f", p.w) + (p.cap == "flat" ? ", flat tip" : "") }

    private func look() async {
        let d = Presets()
        if !scan { f = Habits.load().new(set.t); replace = set.t.presets == d; return }
        let urls = Library.shared.allDocs.filter { !Locks.blocked($0.id) }.sorted { $0.modified > $1.modified }.map(\.url)
        total = min(80, urls.count)
        for e in ui.editors.allObjects where !e.gone { e.saveNow() }
        let h = await withTaskGroup(of: Habits.self) { g -> Habits in
            g.addTask(priority: .userInitiated) { NotebookFile.queue.sync {}; return Habits.read(urls) { n in Task { @MainActor in done = n } } }
            return await g.next() ?? Habits()
        }
        guard !Task.isCancelled else { return }
        h.save()
        withAnimation(.snappy(duration: 0.25)) { f = h.new(set.t); replace = set.t.presets == d }
    }
    private func use() {
        guard let f else { return }
        let pens = f.pens.enumerated().filter { !off.contains("p\($0.offset)") }.map(\.element), hls = f.highlighters.enumerated().filter { !off.contains("h\($0.offset)") }.map(\.element), mks = f.markers.enumerated().filter { !off.contains("m\($0.offset)") }.map(\.element)
        var t = set.t
        func join<T>(_ had: [T], _ new: [T]) -> [T] { new.isEmpty ? had : Array(((replace ? [] : had) + new).suffix(BrushMatch.maxPresets)) }
        t.presets.pen = join(t.presets.pen, pens)
        let comments = t.presets.hl.filter { $0.cm == true }
        t.presets.hl = join(t.presets.hl, hls) + (replace && !hls.isEmpty ? comments : [])
        t.presets.mk = join(t.presets.mk, mks)
        // their colours join the swatches, where they aren't there yet
        for p in pens + mks.map({ PenCfg(color: $0.color) }) where !(Ink.penColors + t.cpen).contains(where: { $0.lowercased() == p.color }) { t.cpen = Array((t.cpen + [p.color]).suffix(24)) }
        for p in hls where !(Ink.hlColors + t.chl).contains(where: { $0.lowercased() == p.color }) { t.chl = Array((t.chl + [p.color]).suffix(24)) }
        if let p = f.paper, !off.contains("paper") { t.lastPaper = p }
        if let s = f.size, !off.contains("size") { t.lastSize = s }
        set.t = t
        UIState.shared.say("Your presets are ready")
    }
}

/// A colour in a word or two.
enum ColorWord {
    static func of(_ h: String) -> String {
        let (r, g, b) = Hex.rgb(h), mx = Double(max(r, g, b)) / 255, mn = Double(min(r, g, b)) / 255, d = mx - mn, l = (mx + mn) / 2
        if d < 0.09 { return l < 0.2 ? "Black" : l > 0.93 ? "White" : l < 0.5 ? "Dark gray" : "Gray" }
        let R = Double(r) / 255, G = Double(g) / 255, B = Double(b) / 255
        var a = mx == R ? (G - B) / d : mx == G ? 2 + (B - R) / d : 4 + (R - G) / d
        a = (a * 60).truncatingRemainder(dividingBy: 360); if a < 0 { a += 360 }
        let n: String
        switch a {
        case ..<15: n = l > 0.7 ? "pink" : "red"
        case ..<42: n = l < 0.35 ? "brown" : "orange"
        case ..<70: n = l < 0.35 ? "olive" : "yellow"
        case ..<165: n = "green"
        case ..<200: n = "teal"
        case ..<255: n = "blue"
        case ..<290: n = "purple"
        case ..<345: n = "pink"
        default: n = l > 0.7 ? "pink" : "red"
        }
        let s = l < 0.3 && n != "brown" && n != "olive" ? "Dark " + n : l > 0.78 && n != "pink" ? "Light " + n : n
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}
