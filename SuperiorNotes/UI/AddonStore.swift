import SwiftUI
import UniformTypeIdentifiers

/// Add-ons: the ones you have, the ones you can add, and making your own.
struct AddonStore: View {
    @ObservedObject var adds = Addons.shared
    @Environment(\.dismiss) var dismiss
    @State private var importing = false
    @State private var detail: Addon?
    @State private var idea = ""
    @State private var making = false
    @State private var trouble: String?
    private static let fileTypes: [UTType] = [.json, .data]
    private var more: [Addon] { Addons.builtins.filter { c in !adds.list.contains { $0.id == c.id } } }

    var body: some View {
        NavigationStack {
            List {
                if !adds.waiting.isEmpty {
                    Section {
                        ForEach(adds.waiting) { a in Button { adds.review = a } label: { HStack { AddonRow(a: a); Text("Review").font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor) } } }
                            .onDelete { i in for k in i { adds.decline(adds.waiting[k]) } }
                    } header: { Text("Waiting for you") } footer: { Text("Nothing here runs until you add it.") }
                }
                Section {
                    ForEach(adds.list) { a in
                        HStack(spacing: 12) {
                            Button { detail = a } label: { AddonRow(a: a).contentShape(Rectangle()) }.buttonStyle(.plain)
                            Toggle("On", isOn: Binding(get: { a.on }, set: { _ in adds.toggle(a.id); Remote.shared.announce() })).labelsHidden()
                        }
                        .swipeActions { Button("Delete", role: .destructive) { adds.remove(a.id); Remote.shared.announce() } }
                    }
                } header: { Text("Yours") } footer: { Text("In a notebook they're under the puzzle piece in the toolbar. Tap one here for its settings.") }
                if !more.isEmpty {
                    Section("More") {
                        ForEach(more) { a in
                            HStack {
                                AddonRow(a: a)
                                Button { withAnimation { adds.save(a) }; Remote.shared.announce() } label: { Image(systemName: "plus.circle.fill").font(.system(size: 28)).symbolRenderingMode(.hierarchical).frame(width: 44, height: 44) }
                                    .buttonStyle(.plain).foregroundStyle(Color.accentColor).accessibilityLabel("Add \(a.name)")
                            }
                        }
                    }
                }
                Section {
                    TextField("What should it draw? Like “benzene rings and bonds”", text: $idea, axis: .vertical).lineLimit(2...5)
                    if making { HStack(spacing: 10) { ProgressView(); Text("Writing it…").foregroundStyle(.secondary) } }
                    else { Button { make() } label: { Label(AI.ready ? "Make it with AI" : "Copy a request for your AI app", systemImage: "sparkle") }.disabled(idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                    if let t = trouble { Text(t).font(.footnote).foregroundStyle(.secondary) }
                    Button { importing = true } label: { Label("Open an add-on file", systemImage: "square.and.arrow.down") }
                } header: { Text("Make or get one") } footer: {
                    Text(AI.ready ? "Uses your AI service. You see what it made before it's added." : "Paste the request into an AI app that has your Superior Notes connector. You see what it made before it's added.")
                }
                Section("Safe by design") {
                    Text("An add-on only gets what you allow on the page you're on, and can only hand back a drawing, which one Undo takes off.").font(.subheadline)
                    ForEach(AddonCan.never, id: \.self) { Label($0, systemImage: "xmark").font(.subheadline).foregroundStyle(.secondary) }.accessibilityHint("No add-on can do this")
                }
            }
            .navigationTitle("Add-ons").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $detail) { a in AddonDetail(id: a.id).presentationSizing(.page) }
            .sheet(item: $adds.review) { AddonReview(a: $0).presentationSizing(.page) }
            .fileImporter(isPresented: $importing, allowedContentTypes: Self.fileTypes) { r in if case .success(let u) = r { adds.open(u) } }
        }
        .onAppear { adds.storeOpen = true }
        .onDisappear { adds.storeOpen = false }
    }
    private func make() {
        let t = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        trouble = nil
        guard AI.ready else {
            UIPasteboard.general.string = "Using my Superior Notes connector, make me an add-on with install_addon: \(t)"
            trouble = "Copied. Paste it into your AI app."; return
        }
        making = true
        Task {
            do { adds.offer(try await AddonMaker.make(t), quiet: false); idea = "" }
            catch { trouble = (error as? LocalizedError)?.errorDescription ?? "That didn't work. Try again, or say it another way." }
            making = false
        }
    }
}

struct AddonRow: View {
    let a: Addon
    var body: some View {
        HStack(spacing: 14) {
            AddonIcon(symbol: a.icon).font(.system(size: 20, weight: .medium)).foregroundStyle(Color.accentColor)
                .frame(width: 46, height: 46).background(.fill.tertiary, in: RoundedRectangle(cornerRadius: UIK.field, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(a.name).font(.headline).foregroundStyle(Color.primary)
                Text(a.about.isEmpty ? "No description" : a.about).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

/// What an add-on may do, each with a switch.
struct AddonAllow: View {
    let needs: [String]
    @Binding var allowed: [String]
    var body: some View {
        ForEach(AddonCan.all.filter { needs.contains($0.key) }) { c in
            Toggle(isOn: Binding(get: { allowed.contains(c.key) }, set: { v in allowed = v ? allowed + [c.key] : allowed.filter { $0 != c.key } })) {
                Label { VStack(alignment: .leading, spacing: 2) { Text(c.name); Text(c.about).font(.caption).foregroundStyle(.secondary) } } icon: { Image(systemName: c.symbol) }
            }
        }
    }
}

/// Before an add-on from outside is added: what it does, what it's asking for, and a try of it.
struct AddonReview: View {
    let a: Addon
    @ObservedObject var adds = Addons.shared
    @Environment(\.dismiss) var dismiss
    @State private var allowed: [String] = []
    @State private var tried: [(String, AddonDrawing)] = []
    @State private var showScript = false
    private var old: Addon? { adds.list.first { $0.id == a.id } }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    AddonRow(a: a)
                    LabeledContent("From", value: a.from ?? "Unknown")
                    if old != nil { Text("This replaces the “\(old?.name ?? "")” you have.").font(.subheadline) }
                }
                Section {
                    if tried.isEmpty { HStack(spacing: 10) { ProgressView(); Text("Trying it…").foregroundStyle(.secondary) } }
                    ForEach(Array(tried.enumerated()), id: \.offset) { _, t in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(t.0).font(.subheadline.weight(.medium))
                            if let e = t.1.error { Text(e).font(.footnote).foregroundStyle(.secondary) }
                            else if t.1.strokes.isEmpty { Text(t.1.say ?? "Draws nothing on an empty page").font(.footnote).foregroundStyle(.secondary) }
                            else { AddonPreview(strokes: t.1.strokes).padding(10).frame(height: 130).frame(maxWidth: .infinity).background(Color.white, in: RoundedRectangle(cornerRadius: UIK.field, style: .continuous)) }
                        }
                    }
                } header: { Text("What it draws") }
                Section {
                    if a.needs.isEmpty { Label("Only draws on the page", systemImage: "checkmark.circle") }
                    AddonAllow(needs: a.needs, allowed: $allowed)
                } header: { Text("What it can do") } footer: { Text("You can change these later. No add-on can use the internet, open your other notebooks, or change settings.") }
                Section {
                    Button(showScript ? "Hide the code" : "Show the code") { showScript.toggle() }
                    if showScript { Text(a.script).font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
                }
            }
            .navigationTitle(old == nil ? "Add this add-on?" : "Update this add-on?").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Don't add") { adds.decline(a); dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(old == nil ? "Add" : "Update") { adds.accept(a, allowed: allowed); dismiss() }.disabled(tried.isEmpty || tried.allSatisfy { $0.1.error != nil }) }
            }
            .task { allowed = a.needs; await tryOut() }
        }
    }
    private func tryOut() async { tried = await AddonMaker.tryOut(a) }
}

struct AddonDetail: View {
    let id: String
    @ObservedObject var adds = Addons.shared
    @Environment(\.dismiss) var dismiss
    @State private var showScript = false
    @State private var asking = false
    var body: some View {
        NavigationStack {
            if let a = adds.list.first(where: { $0.id == id }) {
                List {
                    Section {
                        AddonRow(a: a)
                        Toggle("On", isOn: Binding(get: { a.on }, set: { _ in adds.toggle(a.id); Remote.shared.announce() }))
                        if !(a.buttons ?? []).isEmpty { Toggle("Show as a toolbar on the page", isOn: Binding(get: { a.toolbar == true }, set: { v in adds.change(a.id) { $0.toolbar = v } })) }
                    } footer: { if id == "circuits" || id == "circuits2" { Text("The two Circuits read the same pen strokes, so turning one on turns the other off.") } }
                    if !(a.options ?? []).isEmpty { Section("Settings") { AddonOptions(a: a) } }
                    Section {
                        Label("Draws on the page you're on", systemImage: "pencil.and.scribble")
                        AddonAllow(needs: a.needs, allowed: Binding(get: { a.allowed ?? a.needs }, set: { v in adds.change(a.id) { $0.allowed = v } }))
                    } header: { Text("What it can do") } footer: { Text(a.trusted ? "Made by Superior Notes." : "From \((a.from ?? "an older version").lowercased()). It runs sealed off from the rest of the app.") }
                    if !(a.buttons ?? []).isEmpty {
                        Section {
                            ForEach(a.buttons ?? [], id: \.self) { b in
                                let shown = a.barButtons.map(\.function)
                                Toggle(isOn: Binding(get: { shown.contains(b.function) }, set: { v in adds.change(a.id) { $0.bar = v ? shown + [b.function] : shown.filter { $0 != b.function } } })) {
                                    Label { Text(b.name) } icon: { AddonIcon(symbol: a.icon(b)).foregroundStyle(Color.primary) }
                                }
                            }
                        } header: { Text("Buttons on its toolbar") }
                    }
                    Section {
                        if !(a.store ?? [:]).isEmpty || !(a.forms ?? [:]).isEmpty { Button("Forget what it remembers") { adds.change(a.id) { $0.store = nil; $0.forms = nil } } }
                        if !a.trusted { Button("Share") { share(a) } }
                        Button(showScript ? "Hide the code" : "Show the code") { showScript.toggle() }
                        if showScript { Text(a.script).font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
                        Button("Delete", role: .destructive) { asking = true }
                            .confirmationDialog("Delete \(a.name)?", isPresented: $asking, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) { adds.remove(a.id); Remote.shared.announce(); dismiss() }
                            } message: { Text(a.trusted ? "You can add it again from the list. What it drew stays." : "What it drew stays on your pages.") }
                    }
                }
                .navigationTitle(a.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
        }
    }
    private func share(_ a: Addon) {
        // what it remembers about you stays here
        var x = a; x.store = nil; x.builtin = nil; x.forms = nil; x.values = nil; x.allowed = nil; x.from = nil; x.bar = nil; x.toolbar = nil
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(a.id).snaddon")
        if let d = try? JSONEncoder().encode(x) { try? d.write(to: u); Share.present([u]) }
    }
}

/// Shows an add-on waiting to be looked at, from wherever you are (the add-on list shows its own).
struct AddonReviewHost: ViewModifier {
    @ObservedObject private var adds = Addons.shared
    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { adds.storeOpen ? nil : adds.review }, set: { if $0 == nil, !adds.storeOpen { adds.review = nil } })) { AddonReview(a: $0).presentationSizing(.page) }
    }
}
