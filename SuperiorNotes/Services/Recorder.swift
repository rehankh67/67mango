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
        guard rec != nil else { return }
        if ended { if !held { resume() } } else { paused = true; pausedAt = pausedAt ?? Date().timeIntervalSince1970 }
    }
    /// Pause and go on, by hand.
    private var held = false
    func hold() {
        guard let rec else { return }
        if paused { held = false; resume() } else { held = true; rec.pause(); paused = true; pausedAt = pausedAt ?? Date().timeIntervalSince1970 }
    }
    private func resume() {
        guard let rec else { return }
        try? AVAudioSession.sharedInstance().setActive(true); paused = !rec.record()
        if !paused, let p = pausedAt { pausedAt = nil; let len = Date().timeIntervalSince1970 - p; lost += len; note { $0.clip.gaps = ($0.clip.gaps ?? []) + [p, len] } }
    }
    private var lost = 0.0                              // time spent paused
    /// Seconds recorded so far.
    var elapsed: Double { max(0, (pausedAt ?? Date().timeIntervalSince1970) - began.timeIntervalSince1970 - lost) }
    @Published private(set) var marks: [Double] = []
    func mark() { let t = elapsed; marks.append(t); note { $0.clip.marks = ($0.clip.marks ?? []) + [t] } }
    // how loud it is, twice a second: the moving bars while recording and the picture of it afterwards
    @Published private(set) var level: [Int] = []
    private var peaks: [Int] = []
    private var meter: Timer?
    private func listen() {
        guard let rec, !paused else { return }
        rec.updateMeters()
        let v = Int(max(0, min(1, (Double(rec.averagePower(forChannel: 0)) + 50) / 45)) * 100)
        peaks.append(v)
        if peaks.count > 1200 { peaks = stride(from: 0, to: peaks.count, by: 2).map { max(peaks[$0], peaks[min($0 + 1, peaks.count - 1)]) } ; every *= 2 }
        if UIApplication.shared.applicationState == .active { level = Array((level + [v]).suffix(24)) }
    }
    private var every = 1, beat = 0                     // after an hour or so, one bar stands for more time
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
            let kb = Settings.shared.t.recRate
            let r = try AVAudioRecorder(url: u, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: kb <= 32 ? 24_000 : 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: kb * 1000])
            r.delegate = self; r.isMeteringEnabled = true
            guard r.record() else { throw CocoaError(.fileWriteUnknown) }
            rec = r
        } catch {
            UIState.shared.say("Couldn't start recording"); return
        }
        began = Date(timeIntervalSince1970: clip.start); paused = false; pausedAt = nil; held = false; lost = 0; marks = []; level = []; peaks = []; every = 1; beat = 0
        meter?.invalidate()
        let m = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { guard let self else { return }; self.beat += 1; if self.beat % self.every == 0 { self.listen() } } }
        m.tolerance = 0.1; RunLoop.main.add(m, forMode: .common); meter = m
        if let d = try? JSONEncoder().encode(Waiting(item: ed.itemID, clip: clip)) { try? d.write(to: u.appendingPathExtension("json"), options: .atomic) }
        withAnimation(.snappy) { item = ed.itemID; ed.audioOpen = true }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    func stop() {
        guard rec != nil else { return }
        meter?.invalidate(); meter = nil
        let p = AudioClip.squeeze(peaks, to: 160)
        note { $0.clip.peaks = p.isEmpty ? nil : p }
        rec?.stop(); rec = nil
        withAnimation(.snappy) { item = nil }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        Self.addWaiting()
    }
    /// The notebook was renamed or moved: the recording going on, and finished ones still waiting to go in (a locked
    /// notebook's, or one in Recently Deleted), go with it.
    func moved(_ old: String, to new: String) {
        func now(_ i: String) -> String? { i == old || i.hasPrefix(old + "/") ? new + String(i.dropFirst(old.count)) : nil }
        if let i = item, let n = now(i) { item = n }
        for f in (try? FileManager.default.contentsOfDirectory(at: Self.dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f), var w = try? JSONDecoder().decode(Waiting.self, from: d), let n = now(w.item) else { continue }
            w.item = n
            if let e = try? JSONEncoder().encode(w) { try? e.write(to: f, options: .atomic) }
        }
        Spoken.moved { now($0) ?? $0 }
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
            Spoken.added(c, to: it.id)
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
    private var p: AVAudioPlayer?
    private var tick: Timer?

    func pick(_ c: AudioClip, _ ed: EditorController) {
        stop(); clip = c; time = 0; self.ed = ed
        guard let d = Vault.read(ed.pkg.appendingPathComponent("audio").appendingPathComponent(c.file), in: ed.pkg), let a = try? AVAudioPlayer(data: d) else { p = nil; UIState.shared.say("That recording can't be played"); return }
        a.enableRate = true; a.prepareToPlay(); p = a
    }
    func toggle() { playing ? pause() : play() }
    func play() {
        guard let p, Recorder.shared.item == nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio); try? AVAudioSession.sharedInstance().setActive(true)
        p.rate = rate; playing = p.play(); trail = nil
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.p else { return }
                self.time = p.currentTime
                self.follow()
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
        seek(t - Settings.shared.t.recLead); play()
        return true
    }
    /// The clip changed in the notebook (a name, marks, its words): the player shows it.
    func refresh(_ c: AudioClip) { if clip?.id == c.id { clip = c } }

    // MARK: the page follows
    private weak var ed: EditorController?
    private struct Spot { let t: Double; let page: Int; let box: [Double] }
    private var trail: [Spot]?                           // what was written during this recording, in order
    private var shown: Spot?
    private func follow() {
        guard Settings.shared.t.recFollow, let c = clip, let ed, !ed.gone else { return }
        if trail == nil {
            trail = ed.nb.pages.enumerated().flatMap { i, p in p.strokes.compactMap { s in s.at.flatMap { c.at($0) }.map { Spot(t: $0, page: i, box: Geo.bb(s)) } } }.sorted { $0.t < $1.t }
            shown = nil
        }
        // written within the last half minute; quiet stretches leave the page alone
        guard let now = trail?.last(where: { $0.t <= time }), time - now.t < 30 else { return }
        // another page, or well away from what's been shown
        if let s = shown, s.page == now.page, abs(s.box[1] - now.box[1]) < 260 { return }
        shown = now
        ed.canvas?.show(page: now.page, box: now.box)
    }
}

/// What was said in recordings, written down on the iPad. It's only text, so it takes no room to speak of, and the
/// reading is done when you ask, or by itself while the iPad charges.
@MainActor
final class Spoken: ObservableObject {
    static let shared = Spoken()
    @Published private(set) var busy: String?            // the recording being read
    private struct Job: Codable, Equatable { var item: String; var clip: String }
    private static let key = "sn.words.waiting"
    private static var waiting: [Job] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Job].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }
    /// Recordings waiting to be read stay with their notebooks.
    static func moved(_ f: (String) -> String) { let l = waiting, n = l.map { Job(item: f($0.item), clip: $0.clip) }; if n != l { waiting = n } }
    /// A recording was finished.
    static func added(_ c: AudioClip, to item: String) {
        let mode = Settings.shared.t.recWords
        guard mode != "ask", OnDevice.allowed else { return }          // it asks for speech recognition the first time you ask for the words, never by itself
        waiting = waiting.filter { $0.clip != c.id } + [Job(item: item, clip: c.id)]
        Task { await shared.run(now: mode == "stop") }
    }
    /// Reads what's waiting: right away, or only while charging.
    func run(now: Bool = false) async {
        guard busy == nil, now || BatteryWatch.shared.charging, Recorder.shared.item == nil else { return }
        while let j = Self.waiting.first {
            Self.waiting.removeFirst()
            guard let it = Library.shared.items[j.item] else { continue }
            _ = try? await make(it.url, item: j.item, clip: j.clip, say: false)
            guard now || BatteryWatch.shared.charging else { return }
        }
    }
    /// Reads one recording now.
    func read(_ c: AudioClip, _ ed: EditorController) async {
        guard busy == nil else { UIState.shared.say("One recording at a time"); return }
        do { if try await make(ed.pkg, item: ed.itemID, clip: c.id, say: true) == false { UIState.shared.say("No speech found in it") } }
        catch { UIState.shared.say("Couldn't read it: \(error.localizedDescription)") }
    }
    private func make(_ pkg: URL, item: String, clip id: String, say: Bool) async throws -> Bool {
        func open() -> EditorController? { UIState.shared.editors.allObjects.first { $0.itemID == item && !$0.gone } }
        guard !Vault.isSealed(pkg) || Vault.key != nil, let c = (open()?.nb ?? NotebookFile.load(pkg)).audio?.first(where: { $0.id == id }), c.text == nil,
              let d = Vault.read(pkg.appendingPathComponent("audio").appendingPathComponent(c.file), in: pkg) else { return true }
        busy = id; defer { busy = nil }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UID.make() + ".aac")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try d.write(to: tmp, options: .completeFileProtectionUnlessOpen)
        let cues = try await OnDevice.file(tmp) { s in if say { UIState.shared.say(s) } }
        let text = cues.map { VideoLinks.clock($0.s) + "  " + $0.t.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.hasSuffix("  ") }.joined(separator: "\n")
        guard !text.isEmpty else { return false }
        if let ed = open() { ed.editClip(id) { $0.text = text } }
        else { _ = NotebookFile.update(pkg, { nb in guard let k = nb.audio?.firstIndex(where: { $0.id == id }) else { return false }; nb.audio![k].text = text; return true }) }
        return true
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
    func editClip(_ id: String, _ f: (inout AudioClip) -> Void) {
        guard var c = nb.audio?.first(where: { $0.id == id }), let k = nb.audio?.firstIndex(where: { $0.id == id }) else { return }
        f(&c); nb.audio![k] = c
        player.refresh(c)
        changed(); objectWillChange.send()
    }
    func deleteClip(_ c: AudioClip) {
        player.stop()
        nb.audio?.removeAll { $0.id == c.id }; if nb.audio?.isEmpty == true { nb.audio = nil }
        try? FileManager.default.removeItem(at: pkg.appendingPathComponent("audio").appendingPathComponent(c.file))
        changed(); objectWillChange.send()
        if nb.audio == nil { audioOpen = false }
    }
}
