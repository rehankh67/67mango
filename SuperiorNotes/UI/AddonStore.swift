import SwiftUI
import UniformTypeIdentifiers

/// The add-on shop: what you have, what you can add, and making your own (or having Claude make one).
struct AddonStore: View {
    @ObservedObject var adds = Addons.shared
    @Environment(\.dismiss) var dismiss
    @State private var q = ""
    @State private var importing = false
    @State private var detail: Addon?
    @State private var idea = ""

    var catalog: [Addon] { (Addons.builtins + Addons.extras).filter { c in !adds.list.contains { $0.id == c.id } } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if adds.list.isEmpty { Text("Nothing installed yet — add one below.").foregroundStyle(.secondary) }
                    ForEach(adds.list) { a in
                        Button { detail = a } label: {
                            HStack { AddonRow(a: a, installed: true); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                        }
                        .swipeActions { Button("Delete", role: .destructive) { adds.remove(a.id); Remote.shared.announce() } }
                    }
                } header: { Text("Installed") }
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search add-ons", text: $q).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain) }
                    }
                    let found = catalog.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.about.localizedCaseInsensitiveContains(q) }
                    if found.isEmpty { Text(catalog.isEmpty ? "You have every add-on here — make your own below." : "Nothing matches “\(q)”.").foregroundStyle(.secondary) }
                    ForEach(found) { a in
                        HStack {
                            AddonRow(a: a, installed: false)
                            Button { withAnimation { adds.save(a) }; Remote.shared.announce(); UIState.shared.say("Added \(a.name)") } label: {
                                Image(systemName: "plus.circle.fill").font(.system(size: 30)).symbolRenderingMode(.hierarchical).foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain).accessibilityLabel("Add \(a.name)")
                        }
                    }
                } header: { Text("Discover") }
                Section {
                    TextField("Describe it… e.g. “chemistry bonds and benzene rings”", text: $idea, axis: .vertical).lineLimit(2...5)
                    Button { askClaude() } label: { Label("Make it with AI", systemImage: "sparkle") }.disabled(idea.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button { importing = true } label: { Label("Import from Files", systemImage: "square.and.arrow.down") }
                } header: { Text("Make your own") } footer: {
                    Text("Copies a request to paste into any AI app that has your Superior Notes connector; it writes and installs the add-on for you. Add-ons are small files — share one from its page and import it on another iPad.")
                }
            }
            .navigationTitle("Add-ons").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $detail) { a in AddonDetail(id: a.id) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data], allowsMultipleSelection: true) { r in
                guard case .success(let urls) = r else { return }
                var n = 0
                for u in urls {
                    let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                    if let d = try? Data(contentsOf: u), var a = try? JSONDecoder().decode(Addon.self, from: d) {
                        a.builtin = nil; a.id = Addons.slug(a.id.isEmpty ? a.name : a.id); adds.save(a); n += 1
                    }
                }
                Remote.shared.announce()
                UIState.shared.say(n == 0 ? "That isn’t an add-on file" : "Installed \(n) add-on\(n == 1 ? "" : "s")")
            }
        }
    }
    func askClaude() {
        let prompt = "Using my Superior Notes connector, make and install an add-on: \(idea). Read list_addons and get_addon for the built-in Circuits add-on to see how they work. Use handwrite for any labels."
        UIPasteboard.general.string = prompt
        UIState.shared.say("Request copied — paste it into your AI app (with the Superior Notes connector on)")
    }
}

struct AddonRow: View {
    let a: Addon
    let installed: Bool
    var body: some View {
        HStack(spacing: 14) {
            AddonIcon(symbol: a.symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(.white)
                .frame(width: 48, height: 48).background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(a.name).font(.headline).foregroundStyle(Color.primary)
                    if installed && !a.on { Text("Off").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2).background(.quaternary, in: Capsule()) }
                }
                Text(a.about.isEmpty ? "No description" : a.about).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                let n = (a.buttons ?? []).count + (a.button ? 1 : 0)
                Text([n > 0 ? "\(n) button\(n == 1 ? "" : "s")" : nil, a.watchesStrokes ? "reads your strokes" : nil, (a.tools ?? []).isEmpty ? nil : "tools for AI"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

struct AddonDetail: View {
    let id: String
    @ObservedObject var adds = Addons.shared
    @Environment(\.dismiss) var dismiss
    @State private var showScript = false
    var body: some View {
        NavigationStack {
            if let a = adds.list.first(where: { $0.id == id }) {
                List {
                    Section { AddonRow(a: a, installed: true) }
                    Section {
                        Toggle("On", isOn: Binding(get: { a.on }, set: { _ in adds.toggle(a.id); Remote.shared.announce() }))
                        if !(a.buttons ?? []).isEmpty {
                            Toggle("Show as a toolbar on the page", isOn: Binding(get: { a.toolbar == true }, set: { v in var x = a; x.toolbar = v; adds.save(x) }))
                        }
                    }
                    if let os = a.options, !os.isEmpty {
                        Section("Settings") {
                            ForEach(os, id: \.self) { o in
                                VStack(alignment: .leading) {
                                    HStack { Text(o.name); Spacer(); Text(String(format: "%.2f", a.option(o.key) ?? o.value)).monospacedDigit().foregroundStyle(.secondary) }
                                    Slider(value: Binding(get: { a.option(o.key) ?? o.value }, set: { adds.setValue(a.id, o.key, $0) }), in: o.min...o.max)
                                }
                            }
                        }
                    }
                    if let bs = a.buttons, !bs.isEmpty {
                        Section("Buttons (in a notebook: the puzzle piece in the toolbar)") {
                            ForEach(bs, id: \.self) { b in Label(b.name, systemImage: b.symbol) }
                        }
                    }
                    if let ts = a.tools, !ts.isEmpty {
                        Section("Tools for AI") { ForEach(ts, id: \.self) { t in VStack(alignment: .leading) { Text(t.name).font(.body.monospaced()); Text(t.about).font(.caption).foregroundStyle(.secondary) } } }
                    }
                    Section {
                        Button { share(a) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        Button { showScript.toggle() } label: { Label(showScript ? "Hide script" : "Show script", systemImage: "chevron.left.forwardslash.chevron.right") }
                        if showScript { Text(a.script).font(.system(size: 12, design: .monospaced)).textSelection(.enabled) }
                        if a.edited == true, let orig = Addons.builtins.first(where: { $0.id == a.id }) {
                            Button { var x = orig; x.on = a.on; x.values = a.values; x.store = a.store; adds.save(x); Remote.shared.announce(); dismiss() } label: {
                                Label("Restore the original", systemImage: "arrow.uturn.backward")
                            }
                        }
                        Button(role: .destructive) { adds.remove(a.id); Remote.shared.announce(); dismiss() } label: { Label("Delete", systemImage: "trash") }
                    }
                }
                .navigationTitle(a.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
        }
    }
    func share(_ a: Addon) {
        var x = a; x.store = nil; x.builtin = nil
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(a.id).json")
        if let d = try? JSONEncoder().encode(x) { try? d.write(to: u); Share.present([u]) }
    }
}

extension Addons {
    /// More to find in Discover (installed only when you tap Get).
    static let extras: [Addon] = [
        Addon(id: "checklist", name: "Checklist", symbol: "checklist", about: "Draws a column of checkboxes in ink, ready to write next to.", script: #"""
function run(ctx) {
  var r = app.call('read_page', { notebook: ctx.notebook, page: ctx.page }), m = /Lowest used y: (\d+)/.exec(r.text);
  var y = m ? +m[1] + 40 : 80, n = +(app.option('count') || 5);
  for (var i = 0; i < n; i++) app.call('draw_shape', { notebook: ctx.notebook, page: ctx.page, shape: 'rect', x1: 70, y1: y + i * 40, x2: 88, y2: y + i * 40 + 18 });
  app.say(n + ' checkboxes');
}
function onStroke(s) {
  // a tick inside a checkbox stays a tick; nothing else changes
}
"""#, button: true, builtin: true, options: [.init(key: "count", name: "Boxes", min: 1, max: 15, value: 5)]),
        Addon(id: "page_frame", name: "Page frame", symbol: "square.dashed", about: "A clean border around the page — good for diagrams and lab write-ups.", script: #"""
function run(ctx) { app.call('draw_shape', { notebook: ctx.notebook, page: ctx.page, shape: 'rect', x1: 30, y1: 30, x2: 770, y2: 1000, color: 'gray', width: 1.5 }); }
"""#, button: true, builtin: true),
        Addon(id: "graph_box", name: "Quick graph", symbol: "chart.xyaxis.line", about: "Draws labelled x/y axes with tick marks in free space, ready to sketch a curve on.", script: #"""
function run(ctx) {
  var r = app.call('read_page', { notebook: ctx.notebook, page: ctx.page }), m = /Lowest used y: (\d+)/.exec(r.text);
  var y0 = (m ? +m[1] + 40 : 80) + 220, x0 = 120, s = [];
  app.call('draw_shape', { notebook: ctx.notebook, page: ctx.page, shape: 'arrow', x1: x0, y1: y0, x2: x0 + 320, y2: y0 });
  app.call('draw_shape', { notebook: ctx.notebook, page: ctx.page, shape: 'arrow', x1: x0, y1: y0, x2: x0, y2: y0 - 220 });
  for (var i = 1; i <= 6; i++) { s.push([[x0 + i * 48, y0 - 5], [x0 + i * 48, y0 + 5]]); if (i <= 4) s.push([[x0 - 5, y0 - i * 48], [x0 + 5, y0 - i * 48]]); }
  app.call('draw', { notebook: ctx.notebook, page: ctx.page, strokes: s });
  app.call('handwrite', { notebook: ctx.notebook, page: ctx.page, x: x0 + 326, y: y0 - 8, text: 'x', size: 14 });
  app.call('handwrite', { notebook: ctx.notebook, page: ctx.page, x: x0 - 6, y: y0 - 250, text: 'y', size: 14 });
}
"""#, button: true, builtin: true),
    ]
}
