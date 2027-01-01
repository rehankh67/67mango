import SwiftUI
import LocalAuthentication

/// Locked notebooks and folders: they open with Face ID (or the iPad passcode). While locked, nothing of them
/// shows anywhere else: the library shows a lock instead of a preview and description, search and Claude skip
/// them, and no PDF copy or preview is written. Unlocking lasts until the app goes to the background.
@MainActor final class Locks: ObservableObject {
    static let shared = Locks()
    /// Locked items unlocked in this session (their own ids, as in the settings list).
    @Published private(set) var unlocked: Set<String> = []

    /// The lock that covers this item: itself, or the folder it's in.
    nonisolated static func lockOf(_ id: String, in list: [String]) -> String? {
        list.first { id == $0 || id.hasPrefix($0 + "/") }
    }
    static func isLocked(_ id: String) -> Bool { lockOf(id, in: Settings.shared.t.locked) != nil }
    /// Locked and not unlocked yet: keep it hidden.
    static func blocked(_ id: String) -> Bool {
        guard let l = lockOf(id, in: Settings.shared.t.locked) else { return false }
        return !shared.unlocked.contains(l)
    }

    /// Face ID, or the passcode when Face ID isn't set up or fails. The context it passed with (it reads the key
    /// without asking again); nil when it didn't pass.
    func prove(_ why: String) async -> LAContext? {
        let ctx = LAContext()
        var err: NSError?
        // no passcode on this iPad at all: there's nothing to check, so the lock only hides and encrypts
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return ctx }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why)) == true ? ctx : nil
    }
    private func key(_ ctx: LAContext) -> Bool {
        if Vault.key == nil { Vault.key = Vault.fetch(ctx) }
        return Vault.key != nil
    }
    /// Notebooks under an item (itself, or everything in a folder).
    private func docs(under id: String) -> [Item] {
        Library.shared.allDocs.filter { $0.id == id || $0.id.hasPrefix(id + "/") }
    }
    /// Open editors on these notebooks save now (before their files are encrypted, decrypted or locked away).
    private func flush(_ ds: [Item]) {
        let ids = Set(ds.map(\.id))
        for e in UIState.shared.editors.allObjects where ids.contains(e.itemID) && !e.gone { e.flush() }
    }

    func unlock(_ id: String) async -> Bool {
        guard let l = Self.lockOf(id, in: Settings.shared.t.locked) else { return true }
        if unlocked.contains(l) && Vault.key != nil { return true }
        guard let ctx = await prove("Unlock \(Library.shared.items[l]?.name ?? "this notebook")"), key(ctx) else { return false }
        unlocked.insert(l)
        reconcile()
        Recorder.addWaiting()
        return true
    }
    /// Locks an item: its notebooks are encrypted, their search index, AI notes, previews and PDF copies go.
    /// It stays open for now, until you leave the app.
    func lock(_ id: String) async {
        guard !Settings.shared.t.locked.contains(id), let it = Library.shared.items[id] else { return }
        guard let ctx = await prove("Lock \(it.name)") else { return }
        guard key(ctx) else { UIState.shared.say("Couldn't lock it: the Keychain isn't available"); return }
        let ds = docs(under: id)
        flush(ds)
        var ok = true
        NotebookFile.queue.sync { for d in ds where !Vault.sealPackage(d.url) { ok = false } }
        let fm = FileManager.default
        for d in ds { try? fm.removeItem(at: d.url.pdfCopy) }
        AutoExport.forget(ds.map(\.id))
        Settings.shared.t.locked.append(id)
        unlocked.insert(id)
        AICache.shared.reloadAll()
        Spotlight.forget(ds.map(\.id))
        UIState.shared.say(ok ? "Locked" : "Locked, but some files couldn't be encrypted")
    }
    /// Takes a lock off (after proving it's you): its notebooks are decrypted again.
    func removeLock(_ id: String) async {
        guard Settings.shared.t.locked.contains(id), let ctx = await prove("Remove the lock"), key(ctx) else { return }
        Settings.shared.t.locked.removeAll { $0 == id }
        unlocked.remove(id)
        let ds = docs(under: id).filter { !Self.isLocked($0.id) }     // still under another lock: stays encrypted
        flush(ds)
        NotebookFile.queue.sync { for d in ds { _ = Vault.unsealPackage(d.url) } }
        UIState.shared.say("Lock removed")
    }
    /// Leaving the app locks everything again: open locked notebooks save first, then the key is forgotten.
    func relock() {
        guard !unlocked.isEmpty || Vault.key != nil else { return }
        flush(Library.shared.allDocs.filter { Self.isLocked($0.id) })
        NotebookFile.queue.sync {}
        for d in Library.shared.allDocs where Self.isLocked(d.id) { NotebookFile.forget(d.url) }
        Vault.key = nil
        ImageCache.clear()          // decoded pictures of locked notebooks don't stay in memory
        unlocked = []
    }
    /// Every notebook is encrypted exactly when it's under a lock (one made in a locked folder, moved in or out,
    /// or copied, catches up). Needs the key, so it runs while something is unlocked.
    func reconcile() {
        guard Vault.key != nil, !Settings.shared.t.locked.isEmpty || Library.shared.allDocs.contains(where: { Vault.isSealed($0.url) }) else { return }
        let all = Library.shared.allDocs
        let seal = all.filter { Self.isLocked($0.id) && !Vault.isSealed($0.url) }
        let open = all.filter { !Self.isLocked($0.id) && Vault.isSealed($0.url) }
        guard !seal.isEmpty || !open.isEmpty else { return }
        flush(seal + open)
        NotebookFile.queue.sync {
            for d in seal { _ = Vault.sealPackage(d.url) }
            for d in open { _ = Vault.unsealPackage(d.url) }
        }
        if !seal.isEmpty { Spotlight.forget(seal.map(\.id)) }
    }
    /// A rename or move: the lock follows the item.
    static func moved(_ old: String, to new: String) {
        let l = Settings.shared.t.locked
        let n = l.map { $0 == old ? new : $0.hasPrefix(old + "/") ? new + String($0.dropFirst(old.count)) : $0 }
        if n != l { Settings.shared.t.locked = n }
        let u = shared.unlocked
        shared.unlocked = Set(u.map { $0 == old ? new : $0.hasPrefix(old + "/") ? new + String($0.dropFirst(old.count)) : $0 })
    }
}

/// What a locked notebook shows until it's unlocked.
struct LockedView: View {
    let id: String
    var compact = false
    @ObservedObject private var locks = Locks.shared
    @State private var asked = false
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: compact ? 30 : 44, weight: .semibold)).foregroundStyle(.secondary)
            Text(Library.shared.items[id]?.name ?? "Locked").font(compact ? .headline : .title3.weight(.semibold))
            Button("Unlock", systemImage: "faceid") { Task { _ = await locks.unlock(id) } }
                .appButton(prominent: true).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { if !asked { asked = true; try? await Task.sleep(for: .milliseconds(350)); _ = await locks.unlock(id) } }
    }
}
