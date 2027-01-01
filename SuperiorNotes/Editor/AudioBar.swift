import SwiftUI

/// Recording and playing sound, at the bottom of the notebook. While recording: how long, how loud, pause, mark and stop.
/// After: a picture of the sound to scrub through with your marks on it, the list of recordings, and the words.
struct AudioBar: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var player: ClipPlayer
    @ObservedObject private var rec = Recorder.shared
    @ObservedObject private var words = Spoken.shared
    @EnvironmentObject var set: Settings
    @State private var panel: Panel? = UIState.shared.demo == "words" ? .words : nil
    @State private var find = ""
    @State private var naming: AudioClip?
    @State private var name = ""
    @State private var deleting: AudioClip?
    enum Panel { case list, words }
    var clips: [AudioClip] { ed.nb.audio ?? [] }

    var body: some View {
        Group { if rec.recording(ed.itemID) { recording } else { playing } }
            .font(.system(size: 16, weight: .semibold)).buttonStyle(.borderless)
            .alert("Name this recording", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) { naming = nil }
                Button("Save") { if let c = naming, !name.trimmingCharacters(in: .whitespaces).isEmpty { let n = name; ed.editClip(c.id) { $0.name = n } }; naming = nil }
            }
            .alert("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Cancel", role: .cancel) { deleting = nil }
                Button("Delete", role: .destructive) { if let c = deleting { ed.deleteClip(c) }; deleting = nil }
            } message: { Text("This can't be undone.") }
            .onAppear { if player.clip == nil, rec.item == nil, let c = clips.last { player.pick(c, ed) } }
    }

    // MARK: recording

    var recording: some View {
        HStack(spacing: 14) {
            Circle().fill(.red).frame(width: 10, height: 10).opacity(rec.paused ? 0.3 : 1)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(VideoLinks.clock(rec.elapsed)).monospacedDigit().foregroundStyle(rec.paused ? Color.secondary : Color.primary).frame(minWidth: 54, alignment: .leading)
            }
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<24, id: \.self) { k in
                    let l = rec.level, v = k - (24 - l.count) >= 0 ? l[k - (24 - l.count)] : 0
                    Capsule().fill(rec.paused ? Color.secondary.opacity(0.4) : Color.red.opacity(0.8)).frame(width: 3, height: max(3, CGFloat(v) * 0.26))
                }
            }
            .frame(height: 28).accessibilityHidden(true)
            Button { rec.mark(); if set.t.haptics { UISelectionFeedbackGenerator().selectionChanged() } } label: {
                HStack(spacing: 4) { Image(systemName: "flag"); if !rec.marks.isEmpty { Text("\(rec.marks.count)").monospacedDigit() } }.frame(minWidth: 30, minHeight: 36)
            }
            .accessibilityLabel("Mark this moment")
            Button { rec.hold() } label: { Image(systemName: rec.paused ? "play.fill" : "pause.fill").frame(width: 30, height: 36) }.accessibilityLabel(rec.paused ? "Go on recording" : "Pause")
            Button("Stop") { rec.stop() }.buttonStyle(.borderedProminent).tint(.red)
        }
        .padding(.horizontal, 16).frame(height: 54)
        .surface(in: Capsule())
        .fixedSize()
    }

    // MARK: playing

    var playing: some View {
        VStack(spacing: 10) {
            switch panel {
            case .list: list
            case .words: text
            case nil: EmptyView()
            }
            HStack(spacing: 10) {
                Text(VideoLinks.clock(player.time)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 40, alignment: .leading)
                SoundStrip(clip: player.clip, time: player.time) { player.seek($0) }
                Text(VideoLinks.clock(player.clip?.dur ?? 0)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 40, alignment: .trailing)
            }
            HStack(spacing: 6) {
                key("list.bullet", "Recordings", on: panel == .list) { toggle(.list) }
                key("text.quote", "Words", on: panel == .words) { toggle(.words) }
                Spacer(minLength: 0)
                key(Self.skip("gobackward", set.t.recSkip), "Back \(set.t.recSkip) seconds") { player.seek(player.time - Double(set.t.recSkip)) }
                Button { player.toggle() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 22)).frame(width: 52, height: 40).contentShape(Rectangle())
                }
                .accessibilityLabel(player.playing ? "Pause" : "Play")
                key(Self.skip("goforward", set.t.recSkip), "Forward \(set.t.recSkip) seconds") { player.seek(player.time + Double(set.t.recSkip)) }
                Spacer(minLength: 0)
                Menu {
                    Picker("Speed", selection: $player.rate) { ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3], id: \.self) { Text(String(format: "%g×", $0)).tag($0) } }
                    Toggle("Page follows along", isOn: $set.t.recFollow)
                } label: { Text(String(format: "%g×", player.rate)).font(.system(size: 14, weight: .bold)).monospacedDigit().frame(width: 44, height: 40).contentShape(Rectangle()) }
                    .accessibilityLabel("Speed")
                key("xmark", "Close") { player.stop(); withAnimation(.snappy) { ed.audioOpen = false } }
            }
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
        .frame(maxWidth: 520)
        .glassRect(UIK.panel)
        .padding(.horizontal, 12)
    }
    static func skip(_ s: String, _ n: Int) -> String { [5, 10, 15, 30].contains(n) ? "\(s).\(n)" : s }
    func toggle(_ p: Panel) { withAnimation(.snappy) { panel = panel == p ? nil : p } }
    func key(_ icon: String, _ label: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).foregroundStyle(on ? Color.accentColor : Color.primary).frame(width: 42, height: 40)
                .background(on ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.clear), in: Capsule()).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    var list: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(clips.reversed()) { c in
                        let on = player.clip?.id == c.id
                        HStack(spacing: 10) {
                            Button { player.pick(c, ed); player.play() } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: on && player.playing ? "speaker.wave.2.fill" : "waveform").foregroundStyle(on ? Color.accentColor : Color.secondary).frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                        Text(info(c)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .foregroundStyle(Color.primary)
                            Menu {
                                Button("Rename", systemImage: "pencil") { name = c.name; naming = c }
                                Button("Share", systemImage: "square.and.arrow.up") { share(c) }
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = c }
                            } label: { Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 36, height: 40).contentShape(Rectangle()) }
                                .accessibilityLabel("More for \(c.name)")
                        }
                        .padding(.horizontal, 8).frame(height: 50)
                        .background(on ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: UIK.field))
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(CGFloat(max(1, clips.count)) * 52, 236))
            Button { panel = nil; Task { await rec.start(ed) } } label: { Label("New recording", systemImage: "mic").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 40) }
                .buttonStyle(.bordered).padding(.top, 8)
        }
    }
    func info(_ c: AudioClip) -> String {
        [Date(timeIntervalSince1970: c.start).formatted(.dateTime.month(.abbreviated).day().hour().minute()), VideoLinks.clock(c.dur), c.text != nil ? "words" : nil, c.marks.map { "\($0.count) marked" }].compactMap { $0 }.joined(separator: " · ")
    }
    func share(_ c: AudioClip) {
        guard let d = Vault.read(ed.pkg.appendingPathComponent("audio").appendingPathComponent(c.file), in: ed.pkg) else { return }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(Exporter.fsafe(c.name)).appendingPathExtension("aac")
        if (try? d.write(to: u)) != nil { Share.present([u]) }
    }

    /// The words: tap a line to hear it. The one being said is marked.
    @ViewBuilder var text: some View {
        if let c = player.clip, c.text != nil {
            let all = c.lines, now = all.last { $0.s <= player.time + 0.3 }?.s
            let lines = find.isEmpty ? all : all.filter { $0.t.localizedCaseInsensitiveContains(find) }
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(.secondary)
                        TextField("Find in the words", text: $find).font(.system(size: 15, weight: .regular)).autocorrectionDisabled()
                    }
                    .padding(.horizontal, 12).frame(height: 36).fieldBG(capsule: true)
                    Menu {
                        Button("Copy the words", systemImage: "doc.on.doc") { UIPasteboard.general.string = all.map(\.t).joined(separator: "\n"); UIState.shared.say("Copied") }
                        Button("Put them on the page", systemImage: "text.insert") { ed.dropText(all.map(\.t).joined(separator: " ")) }
                        Button("Share as text", systemImage: "square.and.arrow.up") { Share.present([c.text ?? ""]) }
                    } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36).contentShape(Rectangle()) }
                        .accessibilityLabel("More for the words")
                }
                ScrollViewReader { sc in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(lines.indices, id: \.self) { k in
                                let l = lines[k], on = l.s == now
                                Button { player.seek(l.s); player.play() } label: {
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        Text(VideoLinks.clock(l.s)).font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(on ? Color.accentColor : Color.secondary).frame(minWidth: 40, alignment: .leading)
                                        Text(l.t).font(.system(size: 15, weight: .regular)).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(on ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: UIK.field)).contentShape(Rectangle())
                                }
                                .id(l.s)
                            }
                        }
                    }
                    .frame(height: 236)
                    .onChange(of: now) { _, n in if player.playing, find.isEmpty, let n { withAnimation(.easeOut(duration: 0.25)) { sc.scrollTo(n, anchor: .center) } } }
                }
            }
        } else if let c = player.clip {
            let busy = words.busy == c.id
            VStack(spacing: 8) {
                Button { Task { await words.read(c, ed) } } label: {
                    HStack(spacing: 8) { if busy { ProgressView() }; Text(busy ? "Writing it down…" : "Write down what was said") }.frame(maxWidth: .infinity).frame(height: 40)
                }
                .buttonStyle(.bordered).disabled(words.busy != nil)
                Text("Done on this iPad and kept as text, so it takes almost no space").font(.system(size: 12, weight: .regular)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
    }
}

/// A recording as a row of bars: what's played is coloured, marks are flags. Drag anywhere on it.
struct SoundStrip: View {
    let clip: AudioClip?
    let time: Double
    let seek: (Double) -> Void
    @State private var drag: Double?
    var body: some View {
        let dur = max(clip?.dur ?? 1, 0.1), at = (drag ?? time) / dur, bars = clip?.peaks ?? []
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Canvas { c, s in
                let n = max(1, Int(s.width / 4)), l = bars.isEmpty ? Array(repeating: 12, count: n) : Self.fit(bars, n)
                for k in 0..<l.count {
                    let x = (Double(k) + 0.5) / Double(l.count) * s.width, t = max(3, CGFloat(l[k]) / 100 * (s.height - 8))
                    c.fill(Path(roundedRect: CGRect(x: x - 1.25, y: s.height / 2 - t / 2, width: 2.5, height: t), cornerRadius: 1.25),
                           with: .color(Double(k) / Double(l.count) < at ? .accentColor : .secondary.opacity(0.45)))
                }
                for m in clip?.marks ?? [] {
                    let x = m / dur * s.width
                    c.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: s.height)), with: .color(.orange))
                    c.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: 0, width: 7, height: 7)), with: .color(.orange))
                }
            }
            Capsule().fill(Color.primary).frame(width: 3, height: h).offset(x: min(max(0, at), 1) * w - 1.5)
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in drag = Self.snap(min(max(0, v.location.x / w), 1) * dur, clip?.marks ?? [], within: dur * 7 / max(w, 1)) }
                    .onEnded { _ in if let d = drag { seek(d) }; drag = nil })
        }
        .frame(height: 40)
        .opacity(clip == nil ? 0.4 : 1)
        .accessibilityElement().accessibilityLabel("Position").accessibilityValue(VideoLinks.clock(time))
        .accessibilityAdjustableAction { d in seek(time + (d == .increment ? 10 : -10)) }
    }
    /// The same number of bars at any width.
    static func fit(_ p: [Int], _ n: Int) -> [Int] { p.count > n ? AudioClip.squeeze(p, to: n) : (0..<n).map { p[min(p.count - 1, $0 * p.count / n)] } }
    /// Near a mark, it goes to the mark.
    static func snap(_ t: Double, _ marks: [Double], within d: Double) -> Double { marks.min { abs($0 - t) < abs($1 - t) }.flatMap { abs($0 - t) < d ? $0 : nil } ?? t }
}
