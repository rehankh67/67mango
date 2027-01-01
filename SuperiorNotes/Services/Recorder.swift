import SwiftUI
import AVFoundation

/// Sound recorded while you write. Every stroke written meanwhile notes when, so tapping your writing later plays what
/// was being said. Recording goes on when you switch tabs or the screen locks, until you stop it.
///
/// The sound goes to a file of its own while recording and joins the notebook when you stop, with a small note of
/// which notebook it's for: if the app is closed in between, it's added the next time it opens.
@MainActor
final class Recorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let shared = Recorder()
    @Published private(set) var item: String?           // the notebook being recorded for (its library id)
    @Published private(set) var began = Date()
    @Published private(set) var paused = false          // a call or another app took the microphone
    private var rec: AVAudioRecorder?
    struct Waiting: Codable { var item: String; var clip: AudioClip }

    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    override init() {
        super.init()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            let ended = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
            MainActor.assumeIsolated { Recorder.shared.interrupted(ended) }
        }
    }
    private func interrupted(_ ended: Bool) {
        guard let rec else { return }
        if ended {
            try? AVAudioSession.sharedInstance().setActive(true); paused = !rec.record()
            if !paused, let p = pausedAt { pausedAt = nil; note { $0.clip.gaps = ($0.clip.gaps ?? []) + [p, Date().timeIntervalSince1970 - p] } }
        } else { paused = true; pausedAt = pausedAt ?? Date().timeIntervalSince1970 }
    }
    private var pausedAt: Double?
    /// Changes the note kept next to the sound being recorded.
    private func note(_ f: (inout Waiting) -> Void) {
        guard let u = rec?.url.appendingPathExtension("json"), let d = try? Data(contentsOf: u), var w = try? JSONDecoder().decode(Waiting.self, from: d) else { return }
        f(&w)
        if let e = try? JSONEncoder().encode(w) { try? e.write(to: u, options: .atomic) }
    }
    func recording(_ id: String) -> Bool { item == id }

    func start(_ ed: EditorController) async {
        guard item == nil else { stop(); return }
        guard await AVAudioApplication.requestRecordPermission() else {
            UIState.shared.say("The microphone is off for Superior Notes", action: ("Settings", { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } })); return
        }
        ed.player.stop()
        let n = (ed.nb.audio ?? []).count + 1
        // AAC with no index at the end: what was recorded still plays if the app is stopped half-way
        let clip = AudioClip(file: UID.make() + ".aac", start: Date().timeIntervalSince1970, name: "Recording \(n)")
        let u = Self.dir.appendingPathComponent(clip.file)
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try s.setActive(true)
            let r = try AVAudioRecorder(url: u, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000])
            r.delegate = self
            guard r.record() else { throw CocoaError(.fileWriteUnknown) }
            rec = r
        } catch {
            UIState.shared.say("Couldn't start recording"); return
        }
        began = Date(timeIntervalSince1970: clip.start); paused = false; pausedAt = nil
        if let d = try? JSONEncoder().encode(Waiting(item: ed.itemID, clip: clip)) { try? d.write(to: u.appendingPathExtension("json"), options: .atomic) }
        withAnimation(.snappy) { item = ed.itemID; ed.audioOpen = true }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    func stop() {
        guard rec != nil else { return }
        rec?.stop(); rec = nil
        withAnimation(.snappy) { item = nil }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        Self.addWaiting()
    }
    /// The notebook was renamed or moved while recording.
    func moved(_ old: String, to new: String) {
        guard let i = item, i == old || i.hasPrefix(old + "/") else { return }
        let now = new + i.dropFirst(old.count)
        item = now
        note { $0.item = now }
    }
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in Recorder.shared.stop(); UIState.shared.say("Recording stopped: the iPad may be out of space") }
    }

    /// Finished recordings go into their notebooks (one for a locked notebook waits until it's unlocked).
    static func addWaiting() {
        let fm = FileManager.default, busy = shared.rec?.url.lastPathComponent
        for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            let sound = f.deletingPathExtension()
            guard sound.lastPathComponent != busy, let d = try? Data(contentsOf: f), let w = try? JSONDecoder().decode(Waiting.self, from: d) else { continue }
            guard let it = Library.shared.items[w.item] else { continue }          // (its notebook is gone, or in Recently Deleted: kept)
            guard !Vault.isSealed(it.url) || Vault.key != nil else { continue }
            guard let data = try? Data(contentsOf: sound, options: .alwaysMapped), let p = try? AVAudioPlayer(contentsOf: sound), p.duration > 0.5 else {
                // thrown away only when there's nothing in it. One that can't be opened right now is tried again later.
                let size = (try? fm.attributesOfItem(atPath: sound.path))?[.size] as? Int
                if (size ?? 0) < 2_000 { try? fm.removeItem(at: sound); try? fm.removeItem(at: f) }
                continue
            }
            var c = w.clip; c.dur = p.duration
            let folder = it.url.appendingPathComponent("audio", isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            guard Vault.write(data, to: folder.appendingPathComponent(c.file), in: it.url) else { UIState.shared.say("Couldn't save the recording yet. Free up space on this iPad."); continue }
            if let ed = UIState.shared.editors.allObjects.first(where: { $0.itemID == it.id && !$0.gone }) {
                ed.nb.audio = (ed.nb.audio ?? []).filter { $0.id != c.id } + [c]
                ed.changed(); ed.objectWillChange.send()
                ed.player.pick(c, ed)
                ed.flush()
                if NotebookFile.isUnsaved(it.url) { continue }       // not written yet: the waiting copy stays until it is
            } else if !NotebookFile.update(it.url, { nb in nb.audio = (nb.audio ?? []).filter { $0.id != c.id } + [c]; return true }) { continue }
            try? fm.removeItem(at: sound); try? fm.removeItem(at: f)
        }
    }
}

/// Plays a notebook's recordings.
@MainActor
final class ClipPlayer: ObservableObject {
    @Published private(set) var clip: AudioClip?
    @Published private(set) var playing = false
    @Published private(set) var time = 0.0
    @Published var rate: Float = 1 { didSet { p?.rate = rate } }
    @Published private(set) var reading = false           // making its transcript
    private var p: AVAudioPlayer?
    private var tick: Timer?

    func pick(_ c: AudioClip, _ ed: EditorController) {
        stop(); clip = c; time = 0
        guard let d = Vault.read(ed.pkg.appendingPathComponent("audio").appendingPathComponent(c.file), in: ed.pkg), let a = try? AVAudioPlayer(data: d) else { p = nil; UIState.shared.say("That recording can't be played"); return }
        a.enableRate = true; a.prepareToPlay(); p = a
    }
    func toggle() { playing ? pause() : play() }
    func play() {
        guard let p, Recorder.shared.item == nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio); try? AVAudioSession.sharedInstance().setActive(true)
        p.rate = rate; playing = p.play()
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.p else { return }
                self.time = p.currentTime
                if !p.isPlaying { self.pause() }
            }
        }
    }
    func pause() { p?.pause(); playing = false; tick?.invalidate(); tick = nil }
    func stop() {
        pause()
        if p != nil, Recorder.shared.item == nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }      // music that was playing goes on
        p = nil; clip = nil
    }
    func seek(_ t: Double) { guard let p else { return }; p.currentTime = max(0, min(p.duration - 0.05, t)); time = p.currentTime }
    /// From a little before this was written.
    func hear(_ at: Double, _ ed: EditorController) -> Bool {
        guard let c = (ed.nb.audio ?? []).first(where: { $0.at(at) != nil }), let t = c.at(at) else { return false }
        if clip?.id != c.id || p == nil { pick(c, ed) }
        seek(t - 4); play()
        return true
    }
    /// What was said, read on the iPad and kept with the recording (search finds it).
    func transcribe(_ ed: EditorController) async {
        guard let c = clip, !reading else { return }
        reading = true; defer { reading = false }
        guard let d = Vault.read(ed.pkg.appendingPathComponent("audio").appendingPathComponent(c.file), in: ed.pkg) else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UID.make() + ".aac")
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try d.write(to: tmp, options: .completeFileProtection)
            let cues = try await OnDevice.file(tmp) { s in UIState.shared.say(s) }
            guard let k = ed.nb.audio?.firstIndex(where: { $0.id == c.id }) else { return }
            let text = cues.map { VideoLinks.clock($0.s) + "  " + $0.t }.joined(separator: "\n")
            guard !text.isEmpty else { UIState.shared.say("No speech found in it"); return }
            ed.nb.audio![k].text = text; clip = ed.nb.audio![k]
            ed.changed(); ed.objectWillChange.send()
        } catch { UIState.shared.say("Couldn't read it: \(error.localizedDescription)") }
    }
}

extension EditorController {
    /// The writing under a tap that was written during a recording.
    func heardAt(_ i: Int, _ x: Double, _ y: Double) -> Double? {
        guard i < nb.pages.count, !(nb.audio ?? []).isEmpty else { return nil }
        let near = nb.pages[i].strokes.filter { $0.at != nil }.map { s -> (Double, Double) in
            let b = Geo.bb(s), dx = max(b[0] - x, 0, x - b[2]), dy = max(b[1] - y, 0, y - b[3]); return (hypot(dx, dy), s.at!)
        }.min { $0.0 < $1.0 }
        return near.flatMap { $0.0 <= 14 / unit(i) ? $0.1 : nil }
    }
    func deleteClip(_ c: AudioClip) {
        player.stop()
        nb.audio?.removeAll { $0.id == c.id }; if nb.audio?.isEmpty == true { nb.audio = nil }
        try? FileManager.default.removeItem(at: pkg.appendingPathComponent("audio").appendingPathComponent(c.file))
        changed(); objectWillChange.send()
        if nb.audio == nil { audioOpen = false }
    }
}

/// The recording and playing bar, at the bottom of the notebook.
struct AudioBar: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var player: ClipPlayer
    @ObservedObject private var rec = Recorder.shared
    @State private var words = false
    @State private var deleting = false
    var clips: [AudioClip] { ed.nb.audio ?? [] }
    var body: some View {
        HStack(spacing: 12) {
            if rec.recording(ed.itemID) {
                Circle().fill(.red).frame(width: 10, height: 10).opacity(rec.paused ? 0.3 : 1)
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    Text(rec.paused ? "Paused" : VideoLinks.clock(max(0, c.date.timeIntervalSince(rec.began)))).font(.subheadline.weight(.semibold)).monospacedDigit().frame(minWidth: 54, alignment: .leading)
                }
                Button("Stop") { rec.stop() }.buttonStyle(.borderedProminent).tint(.red)
            } else {
                Menu {
                    ForEach(clips) { c in Button("\(c.name) · \(VideoLinks.clock(c.dur))") { player.pick(c, ed) } }
                    Divider()
                    Button("New recording", systemImage: "mic") { Task { await rec.start(ed) } }
                } label: { Label(player.clip?.name ?? "Recordings", systemImage: "waveform").lineLimit(1).frame(maxWidth: 150, alignment: .leading) }
                Button { player.seek(player.time - 10) } label: { Image(systemName: "gobackward.10") }.accessibilityLabel("Back 10 seconds")
                Button { if player.clip == nil, let c = clips.last { player.pick(c, ed) }; player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 24) }
                    .accessibilityLabel(player.playing ? "Pause" : "Play")
                Slider(value: Binding(get: { player.time }, set: { player.seek($0) }), in: 0...max(player.clip?.dur ?? 1, 1)).frame(width: 180).disabled(player.clip == nil)
                Text(VideoLinks.clock(player.time)).font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 46)
                Menu {
                    Picker("Speed", selection: $player.rate) { ForEach([Float(1), 1.25, 1.5, 2], id: \.self) { Text(String(format: "%g×", $0)).tag($0) } }
                    if let c = player.clip {
                        if c.text != nil { Button("Show the words", systemImage: "text.quote") { words = true } }
                        else { Button(player.reading ? "Reading…" : "Write down what was said", systemImage: "text.quote") { Task { await player.transcribe(ed) } }.disabled(player.reading) }
                        Divider()
                        Button("Delete recording", systemImage: "trash", role: .destructive) { deleting = true }
                    }
                } label: { Image(systemName: "ellipsis") }
                .popover(isPresented: $words) {
                    ScrollView { Text(player.clip?.text ?? "").font(.subheadline).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16) }
                        .frame(width: 380, height: 420).presentationCompactAdaptation(.popover).popSurface()
                }
                .confirmationDialog("Delete this recording? This can't be undone.", isPresented: $deleting, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { if let c = player.clip { ed.deleteClip(c) } }
                }
                Button { player.stop(); withAnimation(.snappy) { ed.audioOpen = false } } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }.accessibilityLabel("Close")
            }
        }
        .font(.system(size: 16, weight: .semibold)).buttonStyle(.borderless)
        .padding(.horizontal, 16).frame(height: 50)
        .surface(in: Capsule())
        .fixedSize()
    }
}
