import SwiftUI
import UniformTypeIdentifiers
import CoreSpotlight

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CrashReports.shared.start()
        AutoBackup.register()
        return true
    }
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.allowed
    }
    /// Settings → Look → Screen turns.
    @MainActor static var allowed: UIInterfaceOrientationMask {
        switch Settings.shared.t.turn { case "landscape": return .landscape; case "portrait": return [.portrait, .portraitUpsideDown]; default: return .all }
    }
    /// The setting changed: turn now if the screen is a way it isn't allowed to be.
    @MainActor static func turn() {
        for case let s as UIWindowScene in UIApplication.shared.connectedScenes {
            s.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            s.requestGeometryUpdate(.iOS(interfaceOrientations: allowed)) { _ in }
        }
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
            if UserDefaults.standard.string(forKey: "SNSnap") == "membare" {
                Color.white.onAppear { MemProfile.bare() }      // CI: the memory floor, with no screen built
            } else {
            RootView()
                .environmentObject(lib)
                .environmentObject(set)
                .environmentObject(ui)
                .environment(\.pal, set.pal)
                .environment(\.simpleUI, set.t.simpleUI)
                .preferredColorScheme(set.dark ? .dark : .light)
                .tint(set.pal.acc)
                .onAppear {
                    Snapshot.startIfNeeded()
                    Memory.start()
                    MarkerExport.on = Settings.shared.t.exportMarker
                    NotebookFile.keepDays = Settings.shared.t.keepDays
                    Memory.onLow { DocThumb.cache.removeAllObjects(); PageThumb.cache.removeAllObjects(); CanvasView.underCache.removeAllObjects(); ImageCache.clear(); PDFText.clear(); NotebookFile.forget(); SearchText.purge(); Exporter.forgetLast() }
                }
            }
        }
        .commands { KeyCommands() }
    }
}

/// Transient UI: modals, toasts, the current editor.
@MainActor
final class UIState: ObservableObject {
    static let shared = UIState()
    @Published var modal: ModalKind?
    @Published var toast: String?
    /// Share sheet. Presented by UIKit from whatever is on top, once any sheet that's closing has gone
    /// (SwiftUI silently drops a sheet opened while another is dismissing — that's what broke saving).
    var share: ShareItems? {
        get { nil }
        set { if let i = newValue?.items { Share.present(i) } }
    }
    var pendingClip: ClipData?
    @Published var crop: CropJob?
    weak var editor: EditorController? { didSet { if oldValue !== editor { focusTick &+= 1 } } }   // the one being used (last touched)
    @Published var focusTick = 0                        // the rail follows the side in use
    @Published var peek = false                         // quick view open
    @Published var peekOpen: String?                    // a notebook asked to show in the side window
    @Published var peekVideo: URL?                      // a video asked to show in the side window
    func openVideo(_ u: URL) { peekVideo = u; withAnimation(Motion.panel) { peek = true } }
    @Published var peekWeb: URL?                        // a web page asked to show in the side window
    @Published var restoreAsk: URL?
    @Published var peekWidth: CGFloat = 0
    @Published var mini: VideoModel?                    // a video in the floating mini player (kept alive here)               // how wide the side window is (the magnifier sits beside it)                     // a backup opened: restore it?
    func openWeb(_ u: URL) { peekWeb = u; withAnimation(Motion.panel) { peek = true } }
    @Published var pdfInto: String?                     // add a PDF's pages to this notebook (library menu): picker open
    @Published var tabTop: CGFloat = 0                  // room the floating tab bar takes at the top (or bottom)
    @Published var tabBottom: CGFloat = 0
    // library: choosing several items, renaming in place
    @Published var picking = false
    @Published var picked: Set<String> = []
    @Published var renaming: String?
    var groupPick: Set<String> = []                      // items to put in the group being made
    @Published var demo: String?                        // screenshots: a menu to open by itself
    @Published var arranging = false                     // moving and resizing bars on the grid
    @Published var aiOpen = false
    @Published var barFrames: [CGRect] = []               // where the bars are (screen coordinates): the page keeps clear
    @Published var rightPanel: CGFloat = 0                // width of a panel open on the right (AI, comments): corner readouts stay clear
    let editors = NSHashTable<EditorController>.weakObjects()   // every open editor (split screen has two)
    private var toastTask: Task<Void, Never>?

    var toastAction: (String, () -> Void)?
    var renameText = ""
    @Published var recordAsk = false                     // a link asked to record
    @Published var renameAsk: String?                    // rename through Apple's own alert
    // sharing
    @Published var shareItem: String?                    // the share sheet for this notebook or folder
    @Published var invite: CollabShare.Invite?           // a share link was opened: the join sheet
    @Published var updatingShared = false                // shared folders are checking for new notebooks: a thin bar in the library
    @Published var showTabs = false                      // a live notebook: your tabs instead of the collaboration bar
    @Published var topic: String?                        // library filtered to one #topic
    func say(_ s: String, action: (String, () -> Void)? = nil) {
        toastAction = action
        toast = s
        toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(for: .seconds(action == nil ? 2.2 : 5)); if !Task.isCancelled { toast = nil; toastAction = nil } }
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
    case toolbar                            // customize the toolbar
    case moveMany([String])
    case deleteMany([String])
    case trash                              // recently deleted
    case place(String)                      // choose a folder for something just imported, then open it
    case versions(String)                   // earlier copies of a notebook
    case habits(scan: Bool)                 // the pens your notes show you use most
    var id: String {
        switch self {
        case .snippet(let e): return "sn\(e ?? "")"
        case .toolbar: return "tb"
        case .habits(let s): return "hb\(s)"
        case .moveMany(let l): return "mm" + l.joined()
        case .deleteMany(let l): return "dm" + l.joined()
        case .trash: return "tr"
        case .place(let i): return "pl" + i
        case .versions(let i): return "v" + i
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
    @State private var tabZone: String?          // where a dragged tab is over the page: "close" | "side"
    @State private var docW: CGFloat = 1000

    var body: some View {
        ZStack {
            DeskBackground()
            // the tab bar floats over the page (the paper scrolls under it, like Apple's own bars); tabs only
            // while a notebook is open — the library is home
            ZStack(alignment: set.t.tabsPos == "bottom" ? .bottom : .top) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if inDoc {
                    TopBar().padding(.horizontal, 8).padding(set.t.tabsPos == "bottom" ? .bottom : .top, 8)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height + 8 } action: { h in
                            let top = set.t.tabsPos != "bottom"
                            if top { if ui.tabTop != h || ui.tabBottom != 0 { ui.tabTop = h; ui.tabBottom = 0 } }
                            else if ui.tabBottom != h || ui.tabTop != 0 { ui.tabBottom = h; ui.tabTop = 0 }
                        }
                }
            }
            .sheet(item: $ui.modal) { m in
                ModalHost(kind: m)
                    .environmentObject(set).environmentObject(ui).environmentObject(lib)
                    .environment(\.pal, pal)
            }
            // in a notebook the readout is docked with the toolbars instead
            if set.t.energy || set.t.fullScreen, !inDoc {
                MovableCorner { EnergyHUD(detail: set.t.energy, clock: set.t.fullScreen) }
            }
            if let t = ui.toast {
                VStack {
                    Spacer()
                    HStack(spacing: 14) {
                        Text(t).font(.system(size: 15, weight: .semibold))
                        if let a = ui.toastAction {
                            Button(a.0) { a.1(); ui.toast = nil; ui.toastAction = nil }
                                .font(.system(size: 15, weight: .bold)).foregroundStyle(Color.accentColor).buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .surface(in: Capsule())
                    .padding(.bottom, 28)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(ui.toastAction != nil)
            }
        }
        .animation(.snappy(duration: 0.2), value: ui.toast)
        .onAppear {
            lib.resume()
            Energy.shared.set(set.t.energy)
            UIDevice.current.isBatteryMonitoringEnabled = true
            HW.prepare()
            AICache.shared.reloadAll()
            Recorder.addWaiting(); AutoBackup.catchUp(); Spotlight.soon()
            if [.charging, .full].contains(UIDevice.current.batteryState) { OCR.catchUp() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in Remote.shared.start(); SeasonIcon.apply() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in lib.resumed(); Remote.shared.stop(); Locks.shared.relock() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in
            if [.charging, .full].contains(UIDevice.current.batteryState) { OCR.catchUp(); AutoBackup.catchUp() }
        }
        .onChange(of: set.t.energy) { _, on in Energy.shared.set(on) }
        .onChange(of: set.t.turn) { AppDelegate.turn() }
        // a save that couldn't be written (no room left): say so, and say when it's fine again
        .onReceive(NotificationCenter.default.publisher(for: NotebookFile.saveTrouble).receive(on: DispatchQueue.main)) { n in
            if let u = n.object as? URL {
                ui.say("Couldn't save “\(u.deletingPathExtension().lastPathComponent)”. Free up space on this iPad and keep the app open.",
                       action: ("Try again", { NotebookFile.queue.async { NotebookFile.retryUnsaved() } }))
            } else { ui.say("Everything is saved again") }
        }
        .foregroundStyle(Color.primary)
        .statusBarHidden(set.t.fullScreen)
        // an import running in the background shows its progress wherever you are
        .overlay(alignment: .top) { BenchmarkBar() }
        .overlay(alignment: .bottom) { ImportBar().padding(.bottom, 28) }
        .persistentSystemOverlays(set.t.fullScreen ? .hidden : .automatic)
        .fullScreenCover(item: $ui.crop) { CropView(job: $0).environmentObject(ui) }
        .alert("Restore this backup?", isPresented: Binding(get: { ui.restoreAsk != nil }, set: { if !$0 { ui.restoreAsk = nil } })) {
            Button("Restore") { if let u = ui.restoreAsk { Backup.restore(u) }; ui.restoreAsk = nil }
            Button("Cancel", role: .cancel) { ui.restoreAsk = nil }
        } message: { Text("Its notebooks go into a new folder. Nothing you have now is replaced.") }
        .alert("Record a new note?", isPresented: $ui.recordAsk) {
            Button("Record") { Quick.newNote(record: true) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(get: { ui.renameAsk != nil }, set: { if !$0 { ui.renameAsk = nil } })) {
            TextField("Name", text: Binding(get: { ui.renameText }, set: { ui.renameText = $0 }))
            Button("Cancel", role: .cancel) { ui.renameAsk = nil }
            Button("Rename") {
                let n = ui.renameText.trimmingCharacters(in: .whitespaces)
                if let id = ui.renameAsk, !n.isEmpty { _ = lib.rename(id, to: n) }
                ui.renameAsk = nil
            }
        }
        .onOpenURL { url in
            if let inv = CollabShare.invite(url) { ui.invite = inv; return }
            if Quick.handle(url) { return }
            if url.pathExtension == "snote" { lib.scan(); let at = url.resolvingSymlinksInPath().path; if let it = lib.items.values.first(where: { $0.url.resolvingSymlinksInPath().path == at }) { lib.openDoc(it.id) }
                // one from somewhere else (AirDrop, iCloud Drive): a copy comes in, then ask where it should live
                else if let id = lib.bringIn(url, to: lib.currentFolder) { ui.modal = .place(id) } else { ui.say("That notebook couldn't be opened") } }
            // a PDF from another app: put it where you are, then ask where it should live
            else if url.pathExtension.lowercased() == "pdf", let id = lib.importPDF(url, in: lib.currentFolder) {
                // the copy iOS put in Documents/Inbox isn't needed once imported
                if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
                ui.modal = .place(id)
            }
            else if ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff"].contains(url.pathExtension.lowercased()) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: url), let id = try? Importer.file(d, name: url.deletingPathExtension().lastPathComponent, ext: url.pathExtension, folder: lib.currentFolder) {
                    if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
                    ui.modal = .place(id)
                }
            }
            else if url.pathExtension.lowercased() == "snbackup" { Backup.askRestore(url) }
            // an add-on someone sent: you see what it does before it's added
            else if url.pathExtension.lowercased() == "snaddon" { Addons.shared.open(url); if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) } }
            // Word, PowerPoint, Excel, text, another app's notes, ZIPs… shared from another app
            else if url.isFileURL { ImportAny.run([url], into: lib.currentFolder) }
            else if url.scheme == "https" || url.scheme == "http" { Importer.link(url.absoluteString, folder: lib.currentFolder, open: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in lib.scan(); Task { await CollabShare.refreshFolders() }; LiveProfile.sendPending(); Recorder.addWaiting(); Spotlight.soon(); AutoBackup.catchUp() }
        // a notebook picked in the iPad's search
        .onContinueUserActivity(CSSearchableItemActionType) { a in if let id = a.userInfo?[CSSearchableItemActivityIdentifier] as? String { Quick.open(id) } }
        .onReceive(NotificationCenter.default.publisher(for: .snIndexed)) { _ in Spotlight.soon() }
        .modifier(AddonReviewHost())
        .sheet(item: $ui.invite) { inv in JoinSheet(invite: inv).environmentObject(lib).environmentObject(ui) }
        .sheet(isPresented: Binding(get: { ui.shareItem != nil }, set: { if !$0 { ui.shareItem = nil } })) {
            if let id = ui.shareItem { ShareSheet(itemID: id).environmentObject(lib).environmentObject(ui) }
        }
    }

    @ViewBuilder var content: some View {
        switch lib.view {
        case .library(let f): LibraryView(folder: f)
        case .doc(let id):
            if let it = lib.items[id] {
                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        DocGate(item: it).id(id)
                        if let s = lib.split, lib.items[s] != nil {
                            Rectangle().fill(.separator).frame(width: 1)
                            SplitPane(left: id, right: s)
                        }
                    }
                    // the bars sit on one grid over the whole screen (below the floating tab bar), so split view doesn't move them
                    BarGrid(docID: id).padding(.top, ui.tabTop).padding(.bottom, ui.tabBottom)
                    PeekLayer().padding(.top, ui.tabTop).padding(.bottom, ui.tabBottom)
                    if let mv = ui.mini { MiniPlayer(m: mv).padding(.top, ui.tabTop).padding(.bottom, ui.tabBottom) }
                    DocDropZones(zone: tabZone)
                }
                // a tab dragged down onto the page: close it, or (right side) open it in the side window
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { docW = $0 }
                .onDrop(of: [.plainText], delegate: DocTabDrop(zone: $tabZone, width: docW, lib: lib))
                .animation(.easeOut(duration: 0.15), value: tabZone)
                // swipe in from the right edge for quick view
                .overlay(alignment: .trailing) {
                    if !ui.peek {
                        Color.clear.frame(width: 18).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 20).onEnded { g in if g.translation.width < -40 { withAnimation(.snappy) { ui.peek = true } } })
                    }
                }
            } else { LibraryView(folder: nil) }
        }
    }
}

/// A notebook opening: straight away when it's small or was open a moment ago; a big one is read in the background
/// first, with the screen still working (reading it on the main thread was the stutter when switching tabs).
struct DocGate: View {
    let item: Item
    @State private var ready: Bool
    @State private var slow = false
    init(item: Item) {
        self.item = item
        _ready = State(initialValue: item.type == .link || Locks.blocked(item.id) || NotebookFile.quick(item.url))
    }
    var body: some View {
        if ready { DocHost(item: item) } else {
            ZStack { Color.clear; if slow { ProgressView().controlSize(.large) } }
                .task {
                    let u = item.url
                    let wait = Task { try? await Task.sleep(for: .milliseconds(180)); if !Task.isCancelled { slow = true } }
                    await Task.detached(priority: .userInitiated) { NotebookFile.preload(u) }.value
                    wait.cancel(); ready = true
                }
        }
    }
}

@MainActor enum Share {
    static func present(_ items: [Any], tries: Int = 0) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene.windows.first?.rootViewController else { return }
        var top = root
        while let p = top.presentedViewController { top = p }
        // something still closing: try again shortly
        if top.isBeingDismissed || top.isBeingPresented, tries < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { present(items, tries: tries + 1) }
            return
        }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = top.view
            pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        top.present(vc, animated: true)
    }
}
