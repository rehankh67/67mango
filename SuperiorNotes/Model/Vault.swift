import Foundation
import CryptoKit
import LocalAuthentication
import Security

/// Encryption for locked notebooks. A locked notebook's package holds a `.sealed` marker, and its content files
/// (pages, journal, PDF, PDF text, pictures, versions) are AES-GCM encrypted with one key. The key lives in the
/// Keychain, synced through iCloud Keychain when that's on (so a new iPad or a restored backup can still open them;
/// a key only on this iPad would lose every locked notebook with the iPad). It's read after Face ID and kept in
/// memory only while something is unlocked. The search index, AI notes and preview of a sealed notebook are
/// deleted and never written.
///
/// Reading never depends on the marker being right: a sealed file decrypts, a plain one reads as it is, so a
/// lock or unlock interrupted half-way (some files done, some not) still opens. The marker decides how files are
/// written.
enum Vault {
    nonisolated(unsafe) static var key: SymmetricKey?
    static let marker = ".sealed"
    static let service = "superior-notes-vault", account = "notebooks"

    static func isSealed(_ pkg: URL) -> Bool { FileManager.default.fileExists(atPath: pkg.appendingPathComponent(marker).path) }

    // MARK: data
    /// Decrypted when it's encrypted and the key is here; otherwise the bytes as they are.
    static func open(_ d: Data, sealed: Bool) -> Data {
        guard sealed, let k = key, let box = try? AES.GCM.SealedBox(combined: d), let o = try? AES.GCM.open(box, using: k) else { return d }
        return o
    }
    static func seal(_ d: Data) -> Data? {
        guard let k = key else { return nil }
        return try? AES.GCM.seal(d, using: k).combined
    }
    static func read(_ file: URL, in pkg: URL) -> Data? {
        guard let d = try? Data(contentsOf: file) else { return nil }
        return open(d, sealed: isSealed(pkg))
    }
    /// Writes a content file: encrypted in a sealed package (and not at all without the key: never in plain).
    @discardableResult static func write(_ d: Data, to file: URL, in pkg: URL) -> Bool {
        if isSealed(pkg) { guard let s = seal(d) else { return false }; return (try? s.write(to: file, options: .atomic)) != nil }
        return (try? d.write(to: file, options: .atomic)) != nil
    }

    /// A content file copied from one notebook to another: decrypted from a locked one, encrypted into a locked one.
    static func copy(_ from: URL, in src: URL, to: URL, in dst: URL) {
        guard !FileManager.default.fileExists(atPath: to.path) else { return }
        if !isSealed(src) && !isSealed(dst) { try? FileManager.default.copyItem(at: from, to: to); return }
        if let d = read(from, in: src) { write(d, to: to, in: dst) }
    }

    // MARK: packages
    /// Files whose content is the notebook's (each encrypted when sealed).
    static func contentFiles(_ pkg: URL) -> [URL] {
        let fm = FileManager.default
        var out = ["notebook.json", "notebook.bak.json", "journal.json", "source.pdf", "text.json"].map { pkg.appendingPathComponent($0) }
        for sub in ["images", "audio"] {
            let d = pkg.appendingPathComponent(sub)
            out += ((try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
        }
        return out.filter { fm.fileExists(atPath: $0.path) }
    }
    /// Files that would give a sealed notebook away: removed when it's sealed, never written while it is.
    static let tellTales = ["ocr.json", "ai.json", "thumb.png"]

    /// Encrypts a notebook's files in place (marker first: an interruption leaves a mix that still reads).
    static func sealPackage(_ pkg: URL) -> Bool {
        guard key != nil else { return false }
        let fm = FileManager.default
        fm.createFile(atPath: pkg.appendingPathComponent(marker).path, contents: Data())
        for n in tellTales { try? fm.removeItem(at: pkg.appendingPathComponent(n)) }
        NotebookFile.forget(pkg); SearchText.forget(pkg); Exporter.forgetLast()
        for f in contentFiles(pkg) {
            guard let d = try? Data(contentsOf: f) else { continue }
            let plain = open(d, sealed: true)            // already encrypted ones stay as they are
            if plain != d { continue }
            guard let s = seal(plain), (try? s.write(to: f, options: .atomic)) != nil else { return false }
        }
        for v in NotebookFile.versions(pkg) {
            guard let z = try? Data(contentsOf: v.url), let d = try? (z as NSData).decompressed(using: .lzfse) as Data else { continue }
            if open(d, sealed: true) != d { continue }
            guard let s = seal(d), let zz = try? (s as NSData).compressed(using: .lzfse) as Data else { return false }
            try? zz.write(to: v.url, options: .atomic)
        }
        return true
    }
    /// Decrypts a notebook's files in place and takes the marker off last.
    static func unsealPackage(_ pkg: URL) -> Bool {
        guard key != nil else { return false }
        for f in contentFiles(pkg) {
            guard let d = try? Data(contentsOf: f) else { continue }
            let plain = open(d, sealed: true)
            if plain == d { continue }
            guard (try? plain.write(to: f, options: .atomic)) != nil else { return false }
        }
        for v in NotebookFile.versions(pkg) {
            guard let z = try? Data(contentsOf: v.url), let d = try? (z as NSData).decompressed(using: .lzfse) as Data else { continue }
            let plain = open(d, sealed: true)
            if plain == d { continue }
            if let zz = try? (plain as NSData).compressed(using: .lzfse) as Data { try? zz.write(to: v.url, options: .atomic) }
        }
        try? FileManager.default.removeItem(at: pkg.appendingPathComponent(marker))
        return true
    }

    // MARK: the key
    /// Reads the key (or makes one the first time). Call after Face ID passed, with that context.
    static func fetch(_ ctx: LAContext?) -> SymmetricKey? {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        if let ctx { q[kSecUseAuthenticationContext as String] = ctx }
        var out: CFTypeRef?
        let st = SecItemCopyMatching(q as CFDictionary, &out)
        if st == errSecSuccess, let d = out as? Data, d.count == 32 { return SymmetricKey(data: d) }
        guard st == errSecItemNotFound else { return nil }
        let k = SymmetricKey(size: .bits256)
        let raw = k.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
                                  kSecAttrSynchronizable as String: true, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock, kSecValueData as String: raw]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? k : nil
    }
}
