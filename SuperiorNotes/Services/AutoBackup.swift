import SwiftUI
import BackgroundTasks

/// A whole backup every night while the iPad charges, into a folder you pick (iCloud Drive, a USB drive…). The newest
/// three are kept. If the night's was missed, it's made the next time the app is open and charging.
enum AutoBackup {
    static let task = "com.rehankh67.superiornotes.backup"
    private static let kFolder = "sn.backupFolder", kLast = "sn.backupLast", kError = "sn.backupError"
    static let prefix = "Superior Notes auto "
    static var folder: URL? { UserDefaults.standard.string(forKey: kFolder).flatMap(EditorController.resolve) }
    static var name: String? { folder?.lastPathComponent }
    static var last: Date? { UserDefaults.standard.object(forKey: kLast) as? Date }
    static var error: String? { UserDefaults.standard.string(forKey: kError) }
    static func set(_ u: URL?) {
        let d = UserDefaults.standard
        if let u, let b = EditorController.bookmark(u) { d.set(b, forKey: kFolder) } else { d.removeObject(forKey: kFolder) }
        d.removeObject(forKey: kLast); d.removeObject(forKey: kError)
        schedule()
    }
    /// Called once, as the app launches.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: task, using: nil) { t in
            schedule()
            let w = Task.detached(priority: .utility) { let ok = await run(); if !Task.isCancelled { t.setTaskCompleted(success: ok) } }
            t.expirationHandler = { w.cancel(); t.setTaskCompleted(success: false) }
        }
        schedule()
    }
    static func schedule() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: task)
        guard UserDefaults.standard.string(forKey: kFolder) != nil else { return }
        let r = BGProcessingTaskRequest(identifier: task)
        r.requiresExternalPower = true
        r.earliestBeginDate = Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 2), matchingPolicy: .nextTime)
        try? BGTaskScheduler.shared.submit(r)
    }
    /// The app is open: catch up when a day has gone by without one (only while charging).
    @MainActor static func catchUp() {
        guard UserDefaults.standard.string(forKey: kFolder) != nil, [.charging, .full].contains(UIDevice.current.batteryState), Date().timeIntervalSince(last ?? .distantPast) > 26 * 3600 else { return }
        Task.detached(priority: .background) { _ = await run() }
    }
    nonisolated(unsafe) private static var busy = false
    private static let lock = NSLock()
    private static func take() -> Bool { lock.lock(); defer { lock.unlock() }; if busy { return false }; busy = true; return true }
    @discardableResult static func run() async -> Bool {
        guard take() else { return false }
        defer { lock.lock(); busy = false; lock.unlock() }
        await MainActor.run { Backup.flushOpen() }
        NotebookFile.queue.sync {}
        let settings = await MainActor.run { Backup.settingsData() }, root = await MainActor.run { Library.shared.root }
        let d = UserDefaults.standard, fm = FileManager.default
        func fail(_ s: String) -> Bool { d.set(s, forKey: kError); return false }
        guard let dest = folder else { return fail("The backup folder can't be found. Pick it again.") }
        // nothing written since the last one: it's still good
        if let l = last, d.string(forKey: kError) == nil, Backup.changed(root) < l { return true }
        let a = dest.startAccessingSecurityScopedResource(); defer { if a { dest.stopAccessingSecurityScopedResource() } }
        let need = Backup.size(root), free = (try? fm.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        guard free > need + need / 10 + 50_000_000 else { return fail("Not enough space on this iPad to make a backup.") }
        let began = Date(), f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HHmm"
        let tmp = fm.temporaryDirectory.appendingPathComponent("\(prefix)\(f.string(from: began)).snbackup")
        defer { try? fm.removeItem(at: tmp) }
        guard Backup.write(to: tmp, root: root, settings: settings), !Task.isCancelled else { return fail("The last backup didn't finish.") }
        let out = dest.appendingPathComponent(tmp.lastPathComponent)
        do { if fm.fileExists(atPath: out.path) { try fm.removeItem(at: out) }; try fm.moveItem(at: tmp, to: out) } catch { return fail("Couldn't write to “\(dest.lastPathComponent)”.") }
        for old in older(in: dest).dropFirst(3) { try? fm.removeItem(at: old) }
        d.set(began, forKey: kLast); d.removeObject(forKey: kError)
        if let m = Backup.missed.first { d.set("Backed up, but \(Backup.missed.count == 1 ? "one file" : "\(Backup.missed.count) files") couldn't be read: \(m)", forKey: kError) }
        return true
    }
    /// The automatic backups in a folder, newest first (never anything else that's there).
    static func older(in dest: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dest, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "snbackup" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}

/// Settings → Library: the automatic backup's row.
struct AutoBackupRow: View {
    @State private var pick = false
    @State private var name = AutoBackup.name
    @State private var busy = false
    @State private var tick = 0
    var state: String {
        let _ = tick
        if let e = AutoBackup.error { return e }
        if let l = AutoBackup.last { return "Last one \(l.formatted(.relative(presentation: .named)))" }
        return "The first one is made tonight while charging"
    }
    var body: some View {
        Button { pick = true } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack { Label("Back up every night", systemImage: "clock.arrow.circlepath"); Spacer(); Text(name ?? "Off").foregroundStyle(.secondary) }
                Text(name == nil ? "To a folder you pick, while the iPad charges. The newest three are kept" : state).font(.caption).foregroundStyle(AutoBackup.error == nil || name == nil ? Color.secondary : Color.red)
            }
        }
        .fileImporter(isPresented: $pick, allowedContentTypes: [.folder]) { r in
            guard case .success(let u) = r else { return }
            let root = Library.shared.root.resolvingSymlinksInPath().path, p = u.resolvingSymlinksInPath().path
            if p == root || p.hasPrefix(root + "/") { UIState.shared.say("Pick a folder outside Superior Notes"); return }
            AutoBackup.set(u); name = AutoBackup.name
        }
        if name != nil {
            Button(busy ? "Backing up…" : "Back up now", systemImage: "arrow.up.doc") {
                busy = true
                Task { let ok = await Task.detached { await AutoBackup.run() }.value; busy = false; tick += 1; UIState.shared.say(ok ? "Backed up" : AutoBackup.error ?? "Couldn't back up") }
            }.disabled(busy)
            Button("Stop backing up", systemImage: "xmark", role: .destructive) { AutoBackup.set(nil); name = nil }
        }
    }
}
