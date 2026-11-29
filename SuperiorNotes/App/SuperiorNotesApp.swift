import SwiftUI

@main
struct SuperiorNotesApp: App {
    @StateObject private var store = LibraryStore()
    @StateObject private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(store)
                .environmentObject(settings)
                .preferredColorScheme(settings.colorScheme)
        }
    }
}

struct OpenNotebook: Identifiable {
    let id = UUID()
    let doc: NotebookDocument
}
