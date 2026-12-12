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

    /// Face ID, or the passcode when Face ID isn't set up or fails.
    func prove(_ why: String) async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            // no passcode on this iPad at all: a lock can't be checked, so it doesn't lock anything
            return true
        }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why)) ?? false
    }
    func unlock(_ id: String) async -> Bool {
        guard let l = Self.lockOf(id, in: Settings.shared.t.locked) else { return true }
        if unlocked.contains(l) { return true }
        guard await prove("Unlock \(Library.shared.items[l]?.name ?? "this notebook")") else { return false }
        unlocked.insert(l)
        return true
    }
    /// Locks an item (it stays open for now, until you leave the app). Its PDF copy in Files goes.
    func lock(_ id: String) {
        var l = Settings.shared.t.locked
        guard !l.contains(id) else { return }
        l.append(id); Settings.shared.t.locked = l
        unlocked.insert(id)
        if let it = Library.shared.items[id] {
            let fm = FileManager.default
            let docs = it.isDoc ? [it] : Library.shared.allDocs.filter { $0.id.hasPrefix(id + "/") }
            for d in docs { try? fm.removeItem(at: d.url.deletingPathExtension().appendingPathExtension("pdf")) }
        }
        UIState.shared.say("Locked")
    }
    /// Takes a lock off, after proving it's you.
    func removeLock(_ id: String) async {
        guard Settings.shared.t.locked.contains(id), await prove("Remove the lock") else { return }
        Settings.shared.t.locked.removeAll { $0 == id }
        unlocked.remove(id)
        UIState.shared.say("Lock removed")
    }
    /// Leaving the app locks everything again.
    func relock() { if !unlocked.isEmpty { unlocked = [] } }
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
                .buttonStyle(.glassProminent).controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { if !asked { asked = true; try? await Task.sleep(for: .milliseconds(350)); _ = await locks.unlock(id) } }
    }
}
