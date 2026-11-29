import SwiftUI
import Security

final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var appearance: String { didSet { d.set(appearance, forKey: "appearance") } }
    @Published var fingerDraws: Bool { didSet { d.set(fingerDraws, forKey: "fingerDraws") } }
    @Published var twoFingerUndo: Bool { didSet { d.set(twoFingerUndo, forKey: "twoFingerUndo") } }
    @Published var threeFingerRedo: Bool { didSet { d.set(threeFingerRedo, forKey: "threeFingerRedo") } }
    @Published var keepPDFCopies: Bool { didSet { d.set(keepPDFCopies, forKey: "keepPDFCopies") } }
    @Published var indexHandwriting: Bool { didSet { d.set(indexHandwriting, forKey: "indexHandwriting") } }
    @Published var defaultPaper: String { didSet { d.set(defaultPaper, forKey: "defaultPaper") } }
    @Published var claudeModel: String { didSet { d.set(claudeModel, forKey: "claudeModel") } }
    @Published var sortByName: Bool { didSet { d.set(sortByName, forKey: "sortByName") } }
    @Published var showTutorMarks: Bool { didSet { d.set(showTutorMarks, forKey: "showTutorMarks") } }

    init() {
        let d = UserDefaults.standard
        func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }
        appearance = d.string(forKey: "appearance") ?? "dark"
        fingerDraws = b("fingerDraws", false)
        twoFingerUndo = b("twoFingerUndo", true)
        threeFingerRedo = b("threeFingerRedo", true)
        keepPDFCopies = b("keepPDFCopies", true)
        indexHandwriting = b("indexHandwriting", true)
        defaultPaper = d.string(forKey: "defaultPaper") ?? PaperKind.engineering.rawValue
        claudeModel = d.string(forKey: "claudeModel") ?? "claude-sonnet-5-5"
        sortByName = b("sortByName", false)
        showTutorMarks = b("showTutorMarks", true)
    }

    var colorScheme: ColorScheme? { appearance == "light" ? .light : appearance == "dark" ? .dark : nil }

    // Claude API key lives in the Keychain, never in the notes.
    var apiKey: String {
        get { Keychain.read("claude-api-key") ?? "" }
        set { objectWillChange.send(); if newValue.isEmpty { Keychain.delete("claude-api-key") } else { Keychain.write("claude-api-key", newValue) } }
    }
}

enum Keychain {
    private static func q(_ k: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "SuperiorNotes", kSecAttrAccount as String: k] }
    static func read(_ k: String) -> String? {
        var query = q(k); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func write(_ k: String, _ v: String) {
        delete(k)
        var query = q(k); query[kSecValueData as String] = Data(v.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }
    static func delete(_ k: String) { SecItemDelete(q(k) as CFDictionary) }
}
