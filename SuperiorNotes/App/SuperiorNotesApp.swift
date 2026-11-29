import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CrashReports.shared.start()
        return true
    }
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        .landscape   // landscape-only app
    }
}

@main
struct SuperiorNotesApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var lib = Library.shared
    @StateObject private var set = Settings.shared
    @StateObject private var ui = UIState.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(lib)
                .environmentObject(set)
                .environmentObject(ui)
                .environment(\.pal, set.pal)
                .preferredColorScheme(set.dark ? .dark : .light)
                .tint(set.pal.acc)
                .onAppear { Snapshot.startIfNeeded() }
        }
    }
}

/// Transient UI: modals, toasts, the current editor.
@MainActor
final class UIState: ObservableObject {
    static let shared = UIState()
    @Published var modal: ModalKind?
    @Published var toast: String?
    @Published var share: ShareItems?
    var pendingClip: ClipData?
    @Published var crop: CropJob?
    weak var editor: EditorController?                 // the one being used (last touched)
    let editors = NSHashTable<EditorController>.weakObjects()   // every open editor (split screen has two)
    private var toastTask: Task<Void, Never>?

    func say(_ s: String) {
        toast = s
        toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(for: .seconds(2.2)); if !Task.isCancelled { toast = nil } }
    }
}

struct ShareItems: Identifiable { let id = UUID(); let items: [Any] }

enum ModalKind: Identifiable {
    case newNotebook(parent: String?)
    case folder(type: ItemType, parent: String?, edit: String?)
    case link(parent: String?)
    case rename(String)
    case move(String)
    case delete(String)
    case settings
    case notebookSettings(String)
    case export(String, page: Int?)
    case snippet(existing: String?)        // save / rename a snippet (the copy to save is UIState.pendingClip)
    var id: String {
        switch self {
        case .snippet(let e): return "sn\(e ?? "")"
        case .newNotebook(let p): return "nb\(p ?? "")"
        case .folder(let t, let p, let e): return "f\(t)\(p ?? "")\(e ?? "")"
        case .link(let p): return "l\(p ?? "")"
        case .rename(let i): return "r\(i)"
        case .move(let i): return "m\(i)"
        case .delete(let i): return "d\(i)"
        case .settings: return "s"
        case .notebookSettings(let i): return "ns\(i)"
        case .export(let i, let p): return "e\(i)\(p ?? -1)"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal

    var inDoc: Bool { if case .doc = lib.view { return true }; return false }

    var body: some View {
        ZStack {
            DeskBackground()
            VStack(spacing: 0) {
                // tabs only while a notebook is open; the library is home
                if inDoc && set.t.tabsPos != "bottom" { TabBar().padding(.horizontal, 8).padding(.top, 8) }
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if inDoc && set.t.tabsPos == "bottom" { TabBar().padding(.horizontal, 8).padding(.bottom, 8) }
            }
            .sheet(item: $ui.modal) { m in
                ModalHost(kind: m)
                    .environmentObject(set).environmentObject(ui).environmentObject(lib)
                    .environment(\.pal, pal)
            }
            if let t = ui.toast {
                VStack { Spacer(); Text(t).font(.system(size: 15, weight: .semibold)).padding(.horizontal, 18).padding(.vertical, 12).glassRect(16).padding(.bottom, 28) }
                    .transition(.move(edge: .bottom).combined(with: .opacity)).allowsHitTesting(false)
            }
        }
        .animation(.snappy(duration: 0.2), value: ui.toast)
        .foregroundStyle(pal.ink)
        .sheet(item: $ui.share) { ActivityView(items: $0.items).ignoresSafeArea() }
        .fullScreenCover(item: $ui.crop) { CropView(job: $0).environmentObject(ui) }
        .onOpenURL { url in
            if url.pathExtension == "snote" { lib.scan(); if let it = lib.items.values.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) { lib.openDoc(it.id) } }
            else if url.pathExtension.lowercased() == "pdf", let id = lib.importPDF(url, in: nil) { lib.openDoc(id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in lib.scan() }
    }

    @ViewBuilder var content: some View {
        switch lib.view {
        case .library(let f): LibraryView(folder: f)
        case .doc(let id):
            if let it = lib.items[id] {
                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        DocHost(item: it).id(id)
                        if let s = lib.split, lib.items[s] != nil {
                            Rectangle().fill(Color.black.opacity(0.5)).frame(width: 2)
                            SplitPane(left: id, right: s)
                        }
                    }
                    PeekLayer()
                }
            } else { LibraryView(folder: nil) }
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
