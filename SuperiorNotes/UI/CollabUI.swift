import SwiftUI
import CoreImage.CIFilterBuiltins
import UserNotifications

// MARK: - the bar at the top: your tabs, or (in a live notebook) the collaboration bar

struct TopBar: View {
    @EnvironmentObject var ui: UIState
    var body: some View {
        let _ = ui.focusTick
        if let e = ui.editor { BarSwitch(ed: e) } else { TabBar() }
    }
}
private struct BarSwitch: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var ui: UIState
    var body: some View {
        if let c = ed.collab, !ui.showTabs { CollabBar(ed: ed, c: c) } else { TabBar() }
    }
}

/// Where your notebook tabs are: who's here, follow, layers, activity, tasks, comments, share.
struct CollabBar: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var c: CollabClient
    @EnvironmentObject var ui: UIState
    @State private var pop: String?
    var body: some View {
        HStack(spacing: 8) {
            Button { ui.showTabs = true } label: { Label("Tabs", systemImage: "chevron.left").font(.system(size: 14, weight: .semibold)) }
                .buttonStyle(.plain).padding(.leading, 6)
            Text(Library.shared.items[ed.itemID]?.name ?? "Notebook").font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Text(c.connected ? "● Live" : "○ Offline").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.connected ? Color(hex: "#248a3d") : .secondary)
            if c.role == "view" { Text("View only").font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(Color.secondary.opacity(0.15), in: Capsule()) }
            people
            Spacer(minLength: 4)
            if let end = ed.nb.timer, end > Date().timeIntervalSince1970 { GroupTimer(end: end) }
            chip("Follow", on: ed.following != nil, id: "follow")
            chip("Layers", on: ed.onlyMine || !ed.layerHidden.isEmpty || !ed.layerFaded.isEmpty || ed.privateMode, id: "layers")
            chip(c.unseen > 0 ? "Activity \(c.unseen)" : "Activity", on: c.unseen > 0, id: "activity")
            chip("Tasks", on: false, id: "tasks")
            Button { withAnimation(Motion.panel) { ed.fly = ed.fly == "index" ? nil : "index" } } label: { chipLabel("Comments", on: false) }.buttonStyle(.plain)
            Button { ui.shareItem = ed.itemID } label: {
                Text("Share").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: 34).background(Color.accentColor, in: Capsule())
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 8).frame(height: 50)
        .glass(Capsule())
        .popover(isPresented: Binding(get: { pop != nil }, set: { if !$0 { pop = nil } })) {
            Group {
                switch pop {
                case "follow": FollowPanel(ed: ed, c: c)
                case "layers": LayersPanel(ed: ed)
                case "activity": ActivityPanel(ed: ed, c: c)
                default: TasksPanel(ed: ed, c: c)
                }
            }
            .frame(width: 340).presentationCompactAdaptation(.popover).popSurface()
        }
    }
    var people: some View {
        let on = c.members.filter { $0.online == true && $0.d != Me.id }
        let spots: [String] = on.prefix(2).map { m in
            let i = c.presence[m.d]?.page.flatMap { p in ed.nb.pages.firstIndex { $0.id == p } }
            return i.map { "\(m.n) p.\($0 + 1)" } ?? m.n
        }
        return HStack(spacing: 8) {
            HStack(spacing: -6) {
                Avatar(name: Me.name ?? "You", color: Me.color)
                ForEach(Array(on.prefix(5))) { m in Avatar(name: m.n, color: m.c) }
            }
            if !spots.isEmpty { Text(spots.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
        }
    }
    func chip(_ t: String, on: Bool, id: String) -> some View {
        Button { pop = id } label: { chipLabel(t, on: on) }.buttonStyle(.plain)
    }
    func chipLabel(_ t: String, on: Bool) -> some View {
        Text(t).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? Color.accentColor : Color.primary)
            .padding(.horizontal, 12).frame(height: 34).background(on ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07), in: Capsule())
    }
}

struct Avatar: View {
    let name: String, color: String
    var size: CGFloat = 28
    var body: some View {
        Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.43, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(Color(hex: color), in: Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .accessibilityLabel(name)
    }
}

struct GroupTimer: View {
    let end: Double
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = max(0, Int(end - ctx.date.timeIntervalSince1970))
            Label(String(format: "%d:%02d", left / 60, left % 60), systemImage: "timer").font(.system(size: 14, weight: .bold).monospacedDigit())
                .padding(.horizontal, 10).frame(height: 32).background(Color.primary.opacity(0.07), in: Capsule())
        }
    }
}

/// The thin bar while a shared notebook catches up with everyone's changes.
struct SyncLine: View {
    @ObservedObject var c: CollabClient
    var body: some View {
        if c.syncing {
            ProgressView().progressViewStyle(.linear).tint(.accentColor).frame(maxWidth: 260).frame(maxWidth: .infinity)
                .transition(.opacity)
                .accessibilityLabel("Getting the latest changes")
        }
    }
}

// MARK: - panels

struct FollowPanel: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var c: CollabClient
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Follow").font(.headline)
            let on = c.members.filter { $0.online == true && $0.d != Me.id }
            if on.isEmpty { Text("No one else is here right now.").foregroundStyle(.secondary) }
            ForEach(on) { m in
                Button { ed.following = ed.following == m.d ? nil : m.d; ed.lookAround = false } label: {
                    HStack { Avatar(name: m.n, color: m.c); Text(m.n); Spacer(); if ed.following == m.d { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) } }
                }.buttonStyle(.plain)
            }
            if ed.following != nil { Button("Stop following") { ed.following = nil; ed.lookAround = true } }
            Divider()
            if ed.nb.isBoard {
                Button(ed.presenting != nil ? "Stop presenting" : "Present (everyone follows you)", systemImage: "person.wave.2") {
                    if ed.presenting != nil { ed.present(nil) } else if ed.presentCount > 0 { ed.present(0) } else { ed.presenting = 0; ed.sendPresence() }
                    ed.collab?.sendPresence(ed.myPresence(), force: true)
                }
                Menu("Group timer", systemImage: "timer") {
                    ForEach([3.0, 5, 10, 15, 25], id: \.self) { m in Button("\(Int(m)) minutes") { ed.startTimer(minutes: m) } }
                    if ed.nb.timer != nil { Button("Stop", role: .destructive) { ed.startTimer(minutes: nil) } }
                }
            }
        }
        .padding(16)
    }
}

struct LayersPanel: View {
    @ObservedObject var ed: EditorController
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Layers").font(.headline)
            ForEach(ed.layerPeople, id: \.id) { p in
                HStack(spacing: 10) {
                    Avatar(name: p.name, color: p.color, size: 22)
                    Text(p.name)
                    Spacer()
                    Menu {
                        Button("Shown") { ed.setLayer(p.id, hidden: false, faded: false) }
                        Button("Faded") { ed.setLayer(p.id, faded: true) }
                        Button("Hidden") { ed.setLayer(p.id, hidden: true) }
                    } label: {
                        Text(ed.layerHidden.contains(p.id) ? "Hidden" : ed.layerFaded.contains(p.id) ? "Faded" : "Shown").font(.subheadline.weight(.semibold))
                    }
                }
                .frame(minHeight: 36)
            }
            Divider()
            Toggle("Show only mine", isOn: Binding(get: { ed.onlyMine }, set: { ed.onlyMine = $0; ed.canvas?.rebuild() }))
            Toggle(isOn: $ed.privateMode) { VStack(alignment: .leading) { Text("Write privately"); Text("Only you see what you write while this is on.").font(.caption).foregroundStyle(.secondary) } }
            Text("Undo only takes back your own changes.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
    }
}

struct ActivityPanel: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var c: CollabClient
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("Since you last looked").font(.headline); Spacer(); Button("Seen") { c.markSeen(); ed.seeNewInk() }.font(.subheadline.weight(.semibold)) }
            let seen = c.rec?.seen ?? .distantPast
            if c.activity.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(c.activity.prefix(60)) { a in
                        Button {
                            if let p = a.page { ed.canvas?.jump(page: p, y: a.box?[1]) }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Avatar(name: a.name, color: a.color, size: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.text).font(.subheadline).fontWeight(a.at > seen ? .semibold : .regular).foregroundStyle(Color.primary)
                                    Text(a.at.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 7)
                        }.buttonStyle(.plain)
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 360)
        }
        .padding(16)
    }
}

struct TasksPanel: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var c: CollabClient
    @State private var title = ""
    @State private var page = 0
    static let statuses: [(String, String, Color)] = [("todo", "Not started", .gray), ("doing", "Working", .blue), ("stuck", "Stuck", .orange), ("done", "Done", .green)]
    var body: some View {
        let ts = ed.nb.tasks ?? []
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Tasks").font(.headline); Spacer(); Text("\(ts.filter { $0.status == "done" }.count) of \(ts.count) done").font(.caption).foregroundStyle(.secondary) }
            if !ts.isEmpty {
                GeometryReader { g in
                    HStack(spacing: 0) {
                        ForEach(Self.statuses.reversed(), id: \.0) { s in
                            Rectangle().fill(s.0 == "todo" ? Color.clear : s.2).frame(width: g.size.width * CGFloat(ts.filter { $0.status == s.0 }.count) / CGFloat(ts.count))
                        }
                    }
                }
                .frame(height: 6).background(Color.secondary.opacity(0.2)).clipShape(Capsule())
            }
            ForEach(ts) { t in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.title).font(.subheadline.weight(.semibold))
                        if let p = t.page { Text("Page \(p + 1)").font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 4)
                    Menu {
                        Button("Nobody") { ed.setTask(t.id) { $0.who = nil } }
                        Button("Me") { ed.setTask(t.id) { $0.who = Me.id } }
                        ForEach(c.members.filter { $0.d != Me.id }) { m in Button(m.n) { ed.setTask(t.id) { $0.who = m.d } } }
                    } label: {
                        if let w = t.who { Avatar(name: w == Me.id ? (Me.name ?? "Me") : c.member(w)?.n ?? "?", color: w == Me.id ? Me.color : c.member(w)?.c ?? "#8e8e93", size: 24) }
                        else { Image(systemName: "person.crop.circle.badge.plus").foregroundStyle(.secondary) }
                    }
                    Menu {
                        ForEach(Self.statuses, id: \.0) { s in Button(s.1) { ed.setTask(t.id) { $0.status = s.0 } } }
                        Divider()
                        Button("Remove", role: .destructive) { ed.removeTask(t.id) }
                    } label: {
                        let s = Self.statuses.first { $0.0 == t.status } ?? Self.statuses[0]
                        Text(s.1).font(.caption.weight(.bold)).foregroundStyle(s.2).padding(.horizontal, 8).frame(height: 24).background(s.2.opacity(0.15), in: Capsule())
                    }
                }
            }
            Divider()
            HStack {
                TextField("A problem, like #3–5", text: $title).textFieldStyle(.roundedBorder)
                Picker("Page", selection: $page) {
                    Text("Any page").tag(-1)
                    ForEach(0..<ed.nb.pages.count, id: \.self) { Text("Page \($0 + 1)").tag($0) }
                }.labelsHidden()
                Button("Add") { ed.addTask(title.isEmpty && page >= 0 ? "Page \(page + 1)" : title, page: page >= 0 ? page : nil); title = "" }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty && page < 0)
            }
            Text("Marking something Stuck lets the group know.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .onAppear { page = -1 }
    }
}

// MARK: - share and join

struct ShareSheet: View {
    let itemID: String
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.dismiss) var dismiss
    @ObservedObject var store = ShareStore.shared
    @State private var busy = false
    @State private var err: String?
    @State private var viewLink = false
    @State private var askName = false
    var item: Item? { lib.items[itemID] }
    var rec: ShareRec? { store.recs.values.first { $0.item == itemID } }
    var editor: EditorController? { UIState.shared.editors.allObjects.first { $0.itemID == itemID && !$0.gone } }
    var body: some View {
        NavigationStack {
            Form {
                if let r = rec {
                    if r.role == "owner", let u = CollabWire.link(r, view: viewLink) {
                        Section {
                            HStack(alignment: .center, spacing: 16) {
                                QRCode(text: u.absoluteString).frame(width: 140, height: 140)
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(u.absoluteString).font(.system(size: 12, design: .monospaced)).lineLimit(3).textSelection(.enabled)
                                    HStack {
                                        Button("Copy link") { UIPasteboard.general.url = u; ui.say("Link copied") }.buttonStyle(.borderedProminent)
                                        ShareLink(item: u) { Text("Send…") }.buttonStyle(.bordered)
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                            Picker("People with this link", selection: $viewLink) { Text("Can edit").tag(false); Text("View only").tag(true) }.pickerStyle(.segmented)
                        } footer: { Text("Anyone with the link can join, no account needed. What's written is encrypted: only people with the link can read it.") }
                    } else {
                        Section { Label(r.role == "view" ? "You can view this" : "You can edit this", systemImage: "person.2.fill") }
                    }
                    if let c = editor?.collab {
                        Section("Here") {
                            ForEach(c.members) { m in
                                HStack {
                                    Avatar(name: m.n, color: m.c, size: 26)
                                    Text(m.d == Me.id ? "\(m.n) (you)" : m.n)
                                    Spacer()
                                    Text(m.role == "owner" ? "Owner" : m.role == "view" ? "View only" : "Can edit").font(.caption).foregroundStyle(.secondary)
                                    if r.role == "owner", m.d != Me.id { Button("Remove", role: .destructive) {
                                        c.admin(["t": "kick", "d": m.d])
                                        c.members.removeAll { $0.d == m.d }
                                        ui.say("Removed. To stop them joining again with the link, turn it off below.")
                                    }.font(.caption) }
                                }
                            }
                        }
                    }
                    if r.role == "owner" {
                        Section {
                            Button("Turn off the \(viewLink ? "view" : "edit") link (makes a new one)") { editor?.collab?.admin(["t": "revoke", "which": viewLink ? "view" : "edit"]) }
                                .disabled(editor?.collab?.connected != true)
                            Button("Stop sharing", role: .destructive) { CollabShare.stop(editor, room: r.room); dismiss() }
                        }
                    } else {
                        Section { Button("Leave", role: .destructive) { if let e = editor { e.detachCollab(); e.nb.share = nil; e.changed() }; store.remove(r.room); dismiss() } }
                    }
                } else {
                    Section {
                        NameFields()
                    } header: { Text("How others see you") }
                    Section {
                        Button {
                            Task { await start() }
                        } label: { HStack { Text(item?.type == .folder ? "Share this folder" : "Share this notebook").fontWeight(.semibold); Spacer(); if busy { ProgressView() } } }
                        .disabled(busy || (Me.name ?? "").isEmpty)
                    } footer: { Text(item?.type == .folder ? "Every notebook in it is shared; people who join get the whole folder." : "You'll get a link and a QR code. People can join free, with no account.") }
                    if let err { Section { Text(err).foregroundStyle(.red) } }
                }
            }
            .navigationTitle(item?.name ?? "Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationSizing(.form)
    }
    func start() async {
        busy = true; err = nil
        defer { busy = false }
        do {
            if item?.type == .folder {
                _ = try await CollabShare.shareFolder(itemID) { id in lib.items[id].map { EditorController(item: $0) } }
            } else {
                let ed = editor ?? lib.items[itemID].map { EditorController(item: $0) }
                guard let ed else { return }
                _ = try await CollabShare.share(ed)
                if editor == nil { ed.detachCollab(); ed.flush() }
            }
        } catch let e as CollabShare.Fail { err = e.why == "name" ? "Add your name first." : e.why } catch { err = "Something went wrong. Try again." }
    }
}

/// Your name and colour, as others see them (asked once).
struct NameFields: View {
    @State private var name = Me.name ?? ""
    @State private var color = Me.color
    var body: some View {
        TextField("Your name", text: $name).textContentType(.givenName)
            .onChange(of: name) { _, n in Me.name = n.trimmingCharacters(in: .whitespaces).isEmpty ? nil : String(n.prefix(30)) }
        HStack(spacing: 10) {
            ForEach(Me.colors, id: \.self) { c in
                Button { color = c; Me.color = c } label: {
                    Circle().fill(Color(hex: c)).frame(width: 28, height: 28).overlay(Circle().stroke(Color.primary, lineWidth: color == c ? 2.5 : 0).padding(-3))
                }.buttonStyle(.plain).accessibilityLabel(c)
            }
        }
        .padding(.vertical, 4)
    }
}

struct JoinSheet: View {
    let invite: CollabShare.Invite
    @EnvironmentObject var lib: Library
    @Environment(\.dismiss) var dismiss
    @State private var busy = false
    @State private var progress = 0.0
    @State private var err: String?
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(invite.kind == "f" ? "A shared folder" : invite.kind == "v" ? "A shared notebook (view only)" : "A shared notebook", systemImage: "person.2.fill").font(.headline)
                    Text("Joining is free. Your name and colour stay on this iPad.").font(.subheadline).foregroundStyle(.secondary)
                }
                Section("How others see you") { NameFields() }
                Section {
                    Button {
                        Task {
                            busy = true; err = nil
                            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
                            do {
                                let id = try await CollabShare.join(invite) { p in Task { @MainActor in progress = p } }
                                dismiss()
                                if lib.items[id]?.type == .folder { lib.go(.library(id)) } else { lib.openDoc(id) }
                            } catch let e as CollabShare.Fail { err = e.why } catch { err = "Couldn't join. Try again." }
                            busy = false
                        }
                    } label: { Text("Join").fontWeight(.semibold).frame(maxWidth: .infinity) }
                    .disabled(busy || (Me.name ?? "").isEmpty)
                    if busy { ProgressView(value: progress).progressViewStyle(.linear) }
                }
                if let err { Section { Text(err).foregroundStyle(.red) } }
            }
            .navigationTitle("Join").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationSizing(.form)
    }
}

struct QRCode: View {
    let text: String
    var body: some View {
        if let img = Self.make(text) { Image(uiImage: img).interpolation(.none).resizable().scaledToFit().accessibilityLabel("QR code for the link") }
    }
    static func make(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(s.utf8); f.correctionLevel = "M"
        guard let o = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)), let cg = CIContext().createCGImage(o, from: o.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
