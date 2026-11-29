import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var s: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $s.appearance) {
                        Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }
                Section("Apple Pencil & touch") {
                    Toggle("Draw with finger", isOn: $s.fingerDraws)
                    Toggle("Two-finger tap to undo", isOn: $s.twoFingerUndo)
                    Toggle("Three-finger tap to redo", isOn: $s.threeFingerRedo)
                }
                Section("Paper") {
                    Picker("Default paper", selection: $s.defaultPaper) {
                        ForEach(PaperKind.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                }
                Section("Library") {
                    Picker("Sort by", selection: $s.sortByName) { Text("Recent").tag(false); Text("Name").tag(true) }
                }
                Section("Files") {
                    Toggle("Keep a PDF next to each notebook", isOn: $s.keepPDFCopies)
                    Toggle("Index handwriting for search", isOn: $s.indexHandwriting)
                }
                Section("Claude") {
                    SecureField("API key", text: $key)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit { s.apiKey = key }
                    Picker("Model", selection: $s.claudeModel) {
                        Text("Sonnet 5.5").tag("claude-sonnet-5-5")
                        Text("Opus 5.5").tag("claude-opus-5-5")
                        Text("Haiku 5.5").tag("claude-haiku-5-5")
                    }
                    Toggle("Show Claude marks on pages", isOn: $s.showTutorMarks)
                }
                Section {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { s.apiKey = key; dismiss() }.buttonStyle(.glassProminent)
                }
            }
        }
        .onAppear { key = s.apiKey }
    }
}
