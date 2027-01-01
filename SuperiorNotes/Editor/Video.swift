import SwiftUI
import WebKit
import AVFoundation
import Speech
import CryptoKit

/// One line of a video's transcript.
struct Cue: Codable, Equatable, Identifiable {
    var s: Double           // seconds from the start
    var t: String
    var id: Double { s }
}

/// Links to a moment of a video: YouTube takes ?t=123s, anything else #t=123.
enum VideoLinks {
    static func isYouTube(_ u: URL) -> Bool { let h = u.host() ?? ""; return h.hasSuffix("youtube.com") || h == "youtu.be" }
    static func at(_ u: URL, _ t: Double) -> URL {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        let s = max(0, Int(t))
        if isYouTube(u) {
            c.queryItems = (c.queryItems ?? []).filter { $0.name != "t" } + [URLQueryItem(name: "t", value: "\(s)s")]
            if c.fragment?.hasPrefix("t=") == true { c.fragment = nil }
        } else { c.fragment = "t=\(s)" }
        return c.url ?? u
    }
    /// The moment a link points at, if it has one.
    static func time(_ u: URL) -> Double? {
        let c = URLComponents(url: u, resolvingAgainstBaseURL: false)
        let raw = c?.queryItems?.first { $0.name == "t" }?.value ?? c?.fragment.flatMap { $0.hasPrefix("t=") ? String($0.dropFirst(2)) : nil }
        guard var r = raw, !r.isEmpty else { return nil }
        // 90, 90s, 1m30s, 1h2m3s
        if let v = Double(r) { return v }
        var total = 0.0, num = ""
        r = r.lowercased()
        for ch in r {
            if ch.isNumber || ch == "." { num.append(ch); continue }
            let v = Double(num) ?? 0; num = ""
            switch ch { case "h": total += v * 3600; case "m": total += v * 60; case "s": total += v; default: return nil }
        }
        if let v = Double(num) { total += v }
        return total
    }
    /// Without its moment: the same video.
    static func base(_ u: URL) -> String {
        guard var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u.absoluteString }
        c.queryItems = c.queryItems?.filter { $0.name != "t" }
        if c.queryItems?.isEmpty == true { c.queryItems = nil }
        if c.fragment?.hasPrefix("t=") == true { c.fragment = nil }
        return c.url?.absoluteString ?? u.absoluteString
    }
    static func clock(_ t: Double) -> String {
        let s = max(0, Int(t)), h = s / 3600, m = (s % 3600) / 60, x = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
    }
}

/// Transcripts already made, so a video is only transcribed once.
enum CueCache {
    static func file(_ key: String) -> URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("captions", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let h = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        return d.appendingPathComponent(h + ".json")
    }
    static func get(_ key: String) -> [Cue]? { (try? Data(contentsOf: file(key))).flatMap { try? JSONDecoder().decode([Cue].self, from: $0) } }
    static func put(_ key: String, _ c: [Cue]) { if let d = try? JSONEncoder().encode(c) { try? d.write(to: file(key), options: .atomic) } }
}

/// Passes the page's messages on without the page keeping the model alive.
final class VideoMsg: NSObject, WKScriptMessageHandler {
    weak var to: VideoModel?
    init(_ to: VideoModel) { self.to = to }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { to?.got(m) }
}

/// A web page with a video in it (YouTube, Moodle, anything): finds the biggest video, shows just it at its own
/// shape, reads its captions, and grabs frames.
@MainActor final class VideoModel: NSObject, ObservableObject, WKNavigationDelegate {
    let web: WKWebView
    @Published var aspect: CGFloat?
    @Published var time: Double = 0
    @Published var focus = true
    @Published var cues: [Cue] = []
    @Published var paused = true
    @Published var rate: Double = 1
    @Published var duration: Double = 0
    @Published var mini = false             // playing in the floating mini player
    @Published var status: String?
    @Published var busy = false
    private var frame: WKFrameInfo?
    private var frameKey = ""
    private var area = 0.0
    private var src = ""
    private var startAt: Double?
    private var focused = false
    private var triedCaps = false

    init(url: URL) {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: .zero, configuration: cfg)
        startAt = VideoLinks.time(url)
        super.init()
        cfg.userContentController.addUserScript(WKUserScript(source: Self.js, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        cfg.userContentController.add(VideoMsg(self), name: "vid")
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: url))
    }

    var focusing: Bool { focus && aspect != nil }
    var title: String { (web.title ?? "").replacingOccurrences(of: " - YouTube", with: "") }
    var pageURL: URL? { web.url }

    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) {
        // another page: start over finding its video
        frame = nil; frameKey = ""; area = 0; aspect = nil; focused = false; triedCaps = false; cues = []; status = nil
    }

    func got(_ m: WKScriptMessage) {
        guard let d = m.body as? [String: Any] else { return }
        let w = d["w"] as? Double ?? 0, h = d["h"] as? Double ?? 0, a = d["a"] as? Double ?? 0
        let key = (m.frameInfo.isMainFrame ? "main " : "") + (m.frameInfo.request.url?.absoluteString ?? "")
        // follow the biggest video on the page
        guard key == frameKey || a > area || frame == nil else { return }
        if key != frameKey { frameKey = key; frame = m.frameInfo; triedCaps = false }
        area = max(a, 1)
        time = d["t"] as? Double ?? time
        src = d["src"] as? String ?? src
        paused = d["p"] as? Bool ?? paused
        rate = d["r"] as? Double ?? rate
        if let du = d["d"] as? Double, du > 0 { duration = du }
        if w > 0, h > 0 {
            let r = CGFloat(w / h)
            if aspect == nil || abs((aspect ?? 0) - r) > 0.01 { aspect = r }
            if focus && !focused { applyFocus() }
            if let s = startAt, (d["d"] as? Double ?? 0) > 0 { startAt = nil; seek(s) }
            if !triedCaps { triedCaps = true; Task { await captions() } }
        }
    }

    func setFocus(_ on: Bool) { focus = on; applyFocus() }
    private func applyFocus() {
        focused = focus
        let js = "window.__snvFocus && window.__snvFocus(\(focus))"
        web.evaluateJavaScript(js, completionHandler: nil)
        if let f = frame, !f.isMainFrame { Task { _ = try? await web.callAsyncJavaScript(js, in: f, in: .page) } }
    }

    func cmd(_ c: String, _ x: Double = 0) {
        Task { _ = try? await web.callAsyncJavaScript("return window.__snvCmd ? window.__snvCmd(c, x) : false", arguments: ["c": c, "x": x], in: frame, in: .page) }
    }
    func seek(_ t: Double) {
        Task { _ = try? await web.callAsyncJavaScript("const v = window.__snvVideo && window.__snvVideo(); if (v) { v.currentTime = t; if (v.paused) v.play() }",
                                                         arguments: ["t": t], in: frame, in: .page) }
        time = t
    }

    // MARK: captions
    var key: String { pageURL.map(VideoLinks.base) ?? "" }
    func captions() async {
        if let c = CueCache.get(key), !c.isEmpty { cues = c; status = nil; return }
        busy = true; status = "Looking for captions…"
        defer { busy = false }
        let r = try? await web.callAsyncJavaScript("return window.__snvCaps ? await window.__snvCaps() : null", in: frame, in: .page) as? [String: Any]
        if let list = r?["cues"] as? [[String: Any]] {
            let c = Self.tidy(list.compactMap { d in (d["t"] as? String).map { Cue(s: d["s"] as? Double ?? 0, t: $0) } })
            if !c.isEmpty { cues = c; status = nil; CueCache.put(key, c); return }
        }
        let s = (r?["src"] as? String) ?? src
        guard Settings.shared.t.videoTranscribe else { status = "No captions. Settings › Video can make them on this iPad."; return }
        guard let u = URL(string: s), u.scheme == "https" || u.scheme == "http" else {
            status = "No captions, and this video streams in pieces, so it can't be transcribed here."; return
        }
        await transcribe(u)
    }
    func transcribe(_ u: URL) async {
        busy = true; status = "Transcribing on this iPad…"
        defer { busy = false }
        let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
        do {
            let c = Self.tidy(try await OnDevice.transcribe(u, cookies: cookies) { [weak self] s in self?.status = s })
            if c.isEmpty { status = "Couldn't hear any speech."; return }
            cues = c; status = nil; CueCache.put(key, c)
        } catch { status = "Couldn't transcribe it: \(error.localizedDescription)" }
    }
    /// One line per caption, without the repeats some caption files have.
    static func tidy(_ c: [Cue]) -> [Cue] {
        var out: [Cue] = []
        for x in c.sorted(by: { $0.s < $1.s }) {
            let t = x.t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if t.isEmpty || out.last?.t == t { continue }
            out.append(Cue(s: x.s, t: t))
        }
        return out
    }

    // MARK: frames
    /// The frame on screen now, or nil if the site won't give it up (protected video comes out black).
    func grab() async -> UIImage? {
        if let r = try? await web.callAsyncJavaScript("return window.__snvGrab ? window.__snvGrab() : null", in: frame, in: .page) as? [String: Any],
           let s = r["img"] as? String, let comma = s.firstIndex(of: ","),
           let d = Data(base64Encoded: String(s[s.index(after: comma)...])), let img = UIImage(data: d), !Self.blank(img) { return img }
        // the page won't hand the picture over: take it off the screen instead (the video fills the view)
        guard focusing, let a = aspect, web.bounds.width > 0 else { return nil }
        let b = web.bounds
        let w = min(b.width, b.height * a), h = w / a
        let cfg = WKSnapshotConfiguration()
        cfg.rect = CGRect(x: (b.width - w) / 2, y: (b.height - h) / 2, width: w, height: h)
        if let img = try? await web.takeSnapshot(configuration: cfg), !Self.blank(img) { return img }
        return nil
    }
    /// All one colour: the video was blanked out (DRM) or nothing is showing.
    nonisolated static func blank(_ img: UIImage) -> Bool {
        guard let cg = img.cgImage else { return true }
        let n = 12
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { p in
            guard let ctx = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n)); return true
        }
        guard ok else { return true }
        var lo = 255, hi = 0
        for k in stride(from: 0, to: px.count, by: 4) { let l = (Int(px[k]) + Int(px[k + 1]) + Int(px[k + 2])) / 3; lo = min(lo, l); hi = max(hi, l) }
        return hi - lo < 6
    }

    // MARK: onto the page
    var link: URL? { pageURL.map { VideoLinks.at($0, time) } }
    var label: String {
        let t = title.count > 34 ? String(title.prefix(32)) + "…" : title
        return "▶ " + VideoLinks.clock(time) + (t.isEmpty ? "" : " · " + t)
    }
    func addMoment(frame: Bool) {
        guard let ed = UIState.shared.editor else { UIState.shared.say("Open a notebook first"); return }
        guard let u = link else { return }
        let lbl = label
        if !frame { ed.addVideoMoment(u, label: lbl, frame: nil); return }
        Task {
            guard let img = await grab() else { UIState.shared.say("This video won't give up its frames (it's protected). Added the link."); ed.addVideoMoment(u, label: lbl, frame: nil); return }
            ed.addVideoMoment(u, label: lbl, frame: img)
        }
    }
    func addLine(_ c: Cue) {
        guard let ed = UIState.shared.editor, let p = pageURL else { UIState.shared.say("Open a notebook first"); return }
        ed.addVideoMoment(VideoLinks.at(p, c.s), label: "▶ " + VideoLinks.clock(c.s) + " " + c.t, frame: nil)
    }

    // The page side: find the biggest video, report it, show just it, read its captions, grab its frame.
    static let js = #"""
    (function(){
      if (window.__snv) return; window.__snv = 1;
      const top = window === window.top;
      function best(){
        let b = null, a = -1;
        document.querySelectorAll('video').forEach(v => { const r = v.getBoundingClientRect(); const x = r.width * r.height + (v.videoWidth > 0 ? 1e7 : 0); if (x > a) { a = x; b = v } });
        return b;
      }
      window.__snvVideo = best;
      let last = 0;
      function report(v, force){
        const now = Date.now(); if (!force && now - last < 700) return; last = now;
        const r = v.getBoundingClientRect();
        window.webkit.messageHandlers.vid.postMessage({w: v.videoWidth, h: v.videoHeight, t: v.currentTime, d: isFinite(v.duration) ? v.duration : 0,
          a: Math.max(r.width * r.height, v.videoWidth * v.videoHeight / 100), src: v.currentSrc || '', p: v.paused, r: v.playbackRate});
      }
      function hook(v){
        if (v.__snvh) return; v.__snvh = 1;
        ['loadedmetadata','play','pause','seeked','resize','ratechange','durationchange'].forEach(e => v.addEventListener(e, () => report(v, true)));
        v.addEventListener('timeupdate', () => report(v, false));
        report(v, true);
      }
      setInterval(() => { const v = best(); if (v) hook(v) }, 1000);
      window.__snvFocus = function(on){
        let s = document.getElementById('__snvs');
        document.querySelectorAll('[data-snv]').forEach(e => e.removeAttribute('data-snv'));
        if (!on) { if (s) s.remove(); return }
        if (!s) { s = document.createElement('style'); s.id = '__snvs'; document.documentElement.appendChild(s) }
        const v = best(); let el = v;
        if (!el && top) { let a = 0; document.querySelectorAll('iframe').forEach(f => { const r = f.getBoundingClientRect(); if (r.width * r.height > a) { a = r.width * r.height; el = f } }) }
        if (!el) { s.textContent = ''; return }
        el.setAttribute('data-snv', '1');
        s.textContent = '[data-snv]{position:fixed!important;left:0!important;top:0!important;right:auto!important;bottom:auto!important;width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;z-index:2147483647!important;background:#000!important;object-fit:contain!important;margin:0!important;transform:none!important;border:0!important} html,body{overflow:hidden!important}';
      };
      window.__snvCmd = function(c, x){
        const v = best(); if (!v) return false;
        if (c === 'toggle') { if (v.paused) v.play(); else v.pause() }
        else if (c === 'skip') { v.currentTime = Math.max(0, Math.min((v.duration || 1e9), v.currentTime + x)) }
        else if (c === 'seek') { v.currentTime = x }
        else if (c === 'rate') { v.playbackRate = x }
        report(v, true); return true;
      };
      window.__snvGrab = function(){
        const v = best(); if (!v || !v.videoWidth) return {err: 'none'};
        try {
          const c = document.createElement('canvas'), k = Math.min(1, 1920 / v.videoWidth);
          c.width = Math.round(v.videoWidth * k); c.height = Math.round(v.videoHeight * k);
          c.getContext('2d').drawImage(v, 0, 0, c.width, c.height);
          return {img: c.toDataURL('image/jpeg', 0.88)};
        } catch (e) { return {err: 'blocked'} }
      };
      window.__snvCaps = async function(){
        const v = best();
        // captions the page gives the video (WebVTT tracks: Moodle, most players)
        if (v && v.textTracks && v.textTracks.length) {
          let tr = null;
          for (const t of v.textTracks) if (t.kind === 'subtitles' || t.kind === 'captions') { if (!tr || (t.language || '').startsWith('en')) tr = t }
          if (tr) {
            if (tr.mode === 'disabled') tr.mode = 'hidden';
            for (let k = 0; k < 30 && (!tr.cues || !tr.cues.length); k++) await new Promise(r => setTimeout(r, 200));
            if (tr.cues && tr.cues.length) { const out = []; for (const c of tr.cues) out.push({s: c.startTime, t: (c.text || '').replace(/<[^>]+>/g, '')}); return {cues: out} }
          }
        }
        // YouTube's own captions
        if (/(^|\.)youtube\.com$/.test(location.hostname)) {
          let pr = null;
          try { const mp = document.getElementById('movie_player'); pr = mp && mp.getPlayerResponse && mp.getPlayerResponse() } catch (e) {}
          pr = pr || window.ytInitialPlayerResponse;
          const tl = pr && pr.captions && pr.captions.playerCaptionsTracklistRenderer, tracks = tl && tl.captionTracks;
          if (tracks && tracks.length) {
            const en = t => (t.languageCode || '').startsWith('en');
            const pick = tracks.find(t => en(t) && t.kind !== 'asr') || tracks.find(en) || tracks[0];
            try {
              const r = await fetch(pick.baseUrl + '&fmt=json3', {credentials: 'include'}); const j = await r.json(); const out = [];
              for (const e of (j.events || [])) { if (!e.segs) continue; const t = e.segs.map(s => s.utf8 || '').join('').replace(/\n/g, ' ').trim(); if (t) out.push({s: (e.tStartMs || 0) / 1000, t}) }
              if (out.length) return {cues: out};
            } catch (e) {}
          }
        }
        return {src: v ? (v.currentSrc || '') : ''};
      };
    })();
    """#
}

/// Speech to text on the iPad, for videos with no captions (a setting; the video is downloaded once to do it).
enum OnDevice {
    enum Fail: LocalizedError {
        case audio, language, denied
        var errorDescription: String? {
            switch self {
            case .audio: return "no sound track found"
            case .language: return "this iPad can't transcribe its language"
            case .denied: return "speech recognition is off for Superior Notes in Settings"
            }
        }
    }
    @MainActor static func transcribe(_ remote: URL, cookies: [HTTPCookie], status: @escaping @MainActor (String) -> Void) async throws -> [Cue] {
        let host = remote.host() ?? ""
        var req = URLRequest(url: remote)
        let mine = cookies.filter { c in let d = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain; return host == d || host.hasSuffix("." + d) }
        req.allHTTPHeaderFields = HTTPCookie.requestHeaderFields(with: mine)
        status("Downloading the video to transcribe it…")
        let (tmp, _) = try await URLSession.shared.download(for: req)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tx-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let video = dir.appendingPathComponent("v." + (remote.pathExtension.isEmpty ? "mp4" : remote.pathExtension))
        try FileManager.default.moveItem(at: tmp, to: video)
        // just the sound
        let audio = dir.appendingPathComponent("a.m4a")
        guard let ex = AVAssetExportSession(asset: AVURLAsset(url: video), presetName: AVAssetExportPresetAppleM4A) else { throw Fail.audio }
        try await ex.export(to: audio, as: .m4a)
        return try await file(audio, status: status)
    }
    /// Speech recognition was allowed before, so it can be used without asking.
    static var allowed: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized }
    /// What's said in a sound file, with when.
    @MainActor static func file(_ audio: URL, status: @escaping @MainActor (String) -> Void) async throws -> [Cue] {
        // permission (asked once)
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            _ = await withCheckedContinuation { (k: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in SFSpeechRecognizer.requestAuthorization { k.resume(returning: $0) } }
        }
        if [.denied, .restricted].contains(SFSpeechRecognizer.authorizationStatus()) { throw Fail.denied }
        guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { throw Fail.language }
        let tr = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let get = try await AssetInventory.assetInstallationRequest(supporting: [tr]) {
            status("Getting the speech model (once)…")
            try await get.downloadAndInstall()
        }
        status("Transcribing on this iPad…")
        let an = SpeechAnalyzer(modules: [tr])
        let collect = Task { () throws -> [Cue] in
            var out: [Cue] = []
            for try await r in tr.results {
                let s = r.range.start.seconds
                out.append(Cue(s: s.isFinite ? s : 0, t: String(r.text.characters)))
            }
            return out
        }
        let file = try AVAudioFile(forReading: audio)
        if let end = try await an.analyzeSequence(from: file) { try await an.finalizeAndFinish(through: end) } else { await an.cancelAndFinishNow() }
        return try await collect.value
    }
}

/// The side window's video view: just the video at its own shape with its own controls, the transcript under it,
/// buttons to put the moment (and its frame) on your page, and a mini player that floats over your notes.
struct VideoRef: View {
    @StateObject private var m: VideoModel
    @EnvironmentObject var ui: UIState
    @State private var follow = true
    @State private var find = ""
    @State private var page = false
    init(url: URL) { _m = StateObject(wrappedValue: VideoModel(url: url)) }
    var shown: [Cue] { find.isEmpty ? m.cues : m.cues.filter { $0.t.localizedCaseInsensitiveContains(find) } }
    var now: Double? { m.cues.last { $0.s <= m.time + 0.25 }?.s }
    var found: Bool { m.aspect != nil }
    var body: some View {
        VStack(spacing: 8) {
            if m.mini {
                // the video is floating over the notes
                HStack {
                    Label("Playing in the mini player", systemImage: "pip").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Button("Bring back") { withAnimation(.snappy) { ui.mini = nil; m.mini = false } }.buttonStyle(.bordered)
                }
                .padding(.horizontal, 6).frame(height: 44)
            } else {
                VideoWeb(web: m.web)
                    .aspectRatio(found && !page ? m.aspect : nil, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: found && !page ? 520 : .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .top) {
                        if !found {
                            Label("No video found yet. Sign in or open the video, then play it.", systemImage: "play.slash")
                                .font(.caption.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 6)
                                .surface(in: Capsule()).padding(8)
                        }
                    }
            }
            if found { controls }
            else {
                HStack(spacing: 6) {
                    Button { m.web.goBack() } label: { Image(systemName: "chevron.backward").frame(width: 30, height: 30) }
                        .appButton(circle: true).accessibilityLabel("Back")
                    Spacer()
                    Button { m.web.reload() } label: { Image(systemName: "arrow.clockwise").frame(width: 30, height: 30) }
                        .appButton(circle: true).accessibilityLabel("Reload")
                }
            }
            if found && !page { transcript }
        }
        .onChange(of: page) { _, p in m.setFocus(!p) }
        .onDisappear { if m.mini { /* the mini player keeps it */ } }
    }
    var controls: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(get: { min(m.time, max(m.duration, 1)) }, set: { m.seek($0) }), in: 0...max(m.duration, 1))
                .controlSize(.small)
            HStack(spacing: 8) {
                Text(VideoLinks.clock(m.time) + (m.duration > 0 ? " / " + VideoLinks.clock(m.duration) : ""))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 80, alignment: .leading)
                Spacer(minLength: 0)
                Button { m.cmd("skip", -10) } label: { Image(systemName: "gobackward.10") }.accessibilityLabel("Back 10 seconds")
                Button { m.cmd("toggle") } label: { Image(systemName: m.paused ? "play.fill" : "pause.fill").frame(width: 22) }.accessibilityLabel(m.paused ? "Play" : "Pause")
                Button { m.cmd("skip", 10) } label: { Image(systemName: "goforward.10") }.accessibilityLabel("Forward 10 seconds")
                Menu {
                    ForEach([0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { r in Button((r == 1 ? "Normal" : String(format: "%g×", r)) + (abs(m.rate - r) < 0.01 ? " ✓" : "")) { m.cmd("rate", r) } }
                } label: { Text(String(format: "%g×", m.rate)).font(.subheadline.monospacedDigit().weight(.semibold)).frame(minWidth: 34) }
                Spacer(minLength: 0)
                Button { m.addMoment(frame: false) } label: { Image(systemName: "link.badge.plus") }.accessibilityLabel("Add a link to this moment")
                Button { m.addMoment(frame: true) } label: { Image(systemName: "camera.viewfinder") }.accessibilityLabel("Add this frame")
                Menu {
                    Button(page ? "Just the video" : "Show the whole page", systemImage: page ? "play.rectangle" : "safari") { page.toggle() }
                    Button("Mini player", systemImage: "pip.enter") { withAnimation(.snappy) { page = false; m.mini = true; ui.mini = m } }
                    Button("Copy link to this moment", systemImage: "link") { if let l = m.link { UIPasteboard.general.url = l } }
                } label: { Image(systemName: "ellipsis.circle") }
            }
            .font(.system(size: 17, weight: .semibold))
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    @ViewBuilder var transcript: some View {
        VStack(spacing: 4) {
            if let s = m.status {
                HStack(spacing: 6) {
                    if m.busy { ProgressView().controlSize(.small) }
                    Text(s).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4)
            }
            if !m.cues.isEmpty {
                TextField("Find in transcript", text: $find).textFieldStyle(.roundedBorder).font(.subheadline)
                ScrollViewReader { pr in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(shown) { c in
                                Button { m.seek(c.s); follow = true } label: {
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(VideoLinks.clock(c.s)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                                        Text(c.t).font(.subheadline).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.vertical, 3).padding(.horizontal, 4)
                                    .background(now == c.s ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain).id(c.s)
                                .contextMenu {
                                    Button("Add to page", systemImage: "text.badge.plus") { m.addLine(c) }
                                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = c.t }
                                }
                            }
                        }
                    }
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in follow = false })
                    .onChange(of: now) { _, n in if follow, find.isEmpty, let n { withAnimation(.easeOut(duration: 0.25)) { pr.scrollTo(n, anchor: .center) } } }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The video floating over your notes: drag it anywhere, tap for play/pause, close or send it back.
struct MiniPlayer: View {
    @ObservedObject var m: VideoModel
    @EnvironmentObject var ui: UIState
    @State private var at = CGSize.zero
    @GestureState private var drag = CGSize.zero
    var body: some View {
        let w: CGFloat = 340, h = w / max(m.aspect ?? 16.0 / 9, 0.3)
        VStack(spacing: 0) {
            VideoWeb(web: m.web).frame(width: w, height: min(h, 400)).background(Color.black)
            HStack(spacing: 14) {
                Button { m.cmd("skip", -10) } label: { Image(systemName: "gobackward.10") }
                Button { m.cmd("toggle") } label: { Image(systemName: m.paused ? "play.fill" : "pause.fill") }
                Button { m.cmd("skip", 10) } label: { Image(systemName: "goforward.10") }
                Text(VideoLinks.clock(m.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button { m.addMoment(frame: false) } label: { Image(systemName: "link.badge.plus") }.accessibilityLabel("Add a link to this moment")
                Button { withAnimation(.snappy) { m.mini = false; ui.mini = nil } } label: { Image(systemName: "pip.exit") }.accessibilityLabel("Back to the side window")
            }
            .font(.system(size: 15, weight: .semibold)).buttonStyle(.borderless)
            .padding(.horizontal, 12).frame(height: 40)
        }
        .frame(width: w)
        .surface(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .offset(x: at.width + drag.width, y: at.height + drag.height)
        .gesture(DragGesture().updating($drag) { v, s, _ in s = v.translation }.onEnded { v in at.width += v.translation.width; at.height += v.translation.height })
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
}

struct VideoWeb: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
