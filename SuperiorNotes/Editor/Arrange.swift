import SwiftUI
import UniformTypeIdentifiers

// Arranging toolbars by hand: hold any toolbar and everything becomes movable.
//  - drag a toolbar to move it, drag its corner to resize it
//  - hold a button, then drag it: into another toolbar (where you drop it), back to the tray to take it
//    off, or onto empty space to start a new toolbar there
//  - the tray at the bottom has every button that isn't on a toolbar

/// A toolbar button being dragged while arranging.
enum BarDrag {
    static let prefix = "sn-bar:"
    nonisolated(unsafe) static var started = Date.distantPast
    static func provider(_ k: String) -> NSItemProvider { started = Date(); return NSItemProvider(object: (prefix + k) as NSString) }
    static var recent: Bool { Date().timeIntervalSince(started) < 120 }
    static func read(_ info: DropInfo, _ act: @escaping @MainActor (String) -> Void) -> Bool {
        guard let p = info.itemProviders(for: [.plainText]).first else { return false }
        let pre = prefix
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, s.hasPrefix(pre) else { return }
            let k = String(s.dropFirst(pre.count))
            Task { @MainActor in act(k) }
        }
        return true
    }
}

/// Changes to which buttons sit on which toolbar.
@MainActor
enum BarEdit {
    /// Puts a button into a toolbar at a position (taking it off wherever it was).
    static func place(_ k: String, in barID: String, at i: Int) {
        let s = Settings.shared
        var list = s.t.barList
        guard let b = list.firstIndex(where: { $0.id == barID }) else { return }
        var at = i
        if let old = list[b].items.firstIndex(of: k), old < at { at -= 1 }
        for j in list.indices { list[j].items.removeAll { $0 == k } }
        list[b].items.insert(k, at: min(max(0, at), list[b].items.count))
        withAnimation(.snappy(duration: 0.2)) { s.t.toolbars = list }
    }
    /// Back to the tray. More holds menus nothing else reaches, so it always stays on some toolbar.
    static func remove(_ k: String) {
        let s = Settings.shared
        guard k != "more" else { UIState.shared.say("More stays on a toolbar"); return }
        var list = s.t.barList
        for j in list.indices { list[j].items.removeAll { $0 == k } }
        withAnimation(.snappy(duration: 0.2)) { s.t.toolbars = list }
    }
}

/// The icon for a toolbar button, as it shows while arranging.
struct BarChip: View {
    let k: String
    var label = false
    var body: some View {
        VStack(spacing: 3) {
            Group {
                if ["timer", "addpage", "peek", "export", "addons", "ai", "presets"].contains(k) || RailItem.icon(k).contains(".") {
                    Image(systemName: RailItem.icon(k)).font(.system(size: 18, weight: .medium))
                } else { Ic(name: RailItem.icon(k), size: 20) }
            }
            .frame(width: 46, height: 40)
            .background(.fill.tertiary, in: Capsule())
            if label { Text(RailItem.label(k)).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .foregroundStyle(Color.primary)
        .contentShape(.dragPreview, Capsule())
        .accessibilityLabel(RailItem.label(k))
    }
}

/// A toolbar while arranging: its buttons as icons. Hold one to pick it up; drop buttons anywhere on it.
struct ArrangeBar: View {
    let barID: String
    var cols = 1, rows = 1
    var landed: () -> Void = {}
    @EnvironmentObject var set: Settings
    @State private var at: Int?
    var items: [String] { self.set.t.barList.first { $0.id == barID }?.items ?? [] }
    var body: some View {
        let list = items, cap = max(1, cols * rows)
        let shown = list.count > cap ? Array(list.prefix(cap - 1)) : list
        CellGrid(cols: cols, cell: BarGrid.cell) {
            ForEach(Array(shown.enumerated()), id: \.element) { i, k in
                BarChip(k: k)
                    .overlay(alignment: rows >= cols ? .top : .leading) {
                        if at == i { Capsule().fill(Color.accentColor).frame(width: rows >= cols ? 40 : 4, height: rows >= cols ? 4 : 36).offset(x: rows >= cols ? 0 : -5, y: rows >= cols ? -5 : 0) }
                    }
                    .onDrag { BarDrag.provider(k) } preview: { BarChip(k: k) }
            }
            if list.count > cap { Text("+\(list.count - cap + 1)").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.accentColor) }
        }
        .frame(width: CGFloat(cols) * BarGrid.cell - 4, height: CGFloat(rows) * BarGrid.cell - 4)
        .glassRect(UIK.bar)
        .overlay {
            RoundedRectangle(cornerRadius: UIK.bar).fill(Color.accentColor.opacity(at != nil ? 0.12 : 0)).allowsHitTesting(false)
            if list.isEmpty { Image(systemName: "plus").font(.system(size: 15, weight: .bold)).foregroundStyle(.secondary).allowsHitTesting(false) }
        }
        .contentShape(RoundedRectangle(cornerRadius: UIK.bar))
        .onDrop(of: [.plainText], delegate: BarDrop(cols: cols, count: list.count, at: $at) { k, i in BarEdit.place(k, in: barID, at: i); landed() })
    }
}

/// Where in a toolbar a dragged button lands: the cell under it.
struct BarDrop: DropDelegate {
    let cols: Int
    let count: Int
    @Binding var at: Int?
    let act: @MainActor (String, Int) -> Void
    func index(_ info: DropInfo) -> Int {
        let c = max(0, min(cols - 1, Int(info.location.x / BarGrid.cell))), r = max(0, Int(info.location.y / BarGrid.cell))
        return min(r * max(1, cols) + c, count)
    }
    func validateDrop(info: DropInfo) -> Bool { BarDrag.recent && info.hasItemsConforming(to: [.plainText]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { let i = index(info); if at != i { at = i }; return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { at = nil }
    func performDrop(info: DropInfo) -> Bool {
        let i = index(info); at = nil
        return BarDrag.read(info) { k in act(k, i) }
    }
}

/// Empty grid while arranging: dropping a button here starts a new toolbar.
struct GridDrop: DropDelegate {
    @Binding var over: CGPoint?
    let act: @MainActor (String, CGPoint) -> Void
    func validateDrop(info: DropInfo) -> Bool { BarDrag.recent && info.hasItemsConforming(to: [.plainText]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { over = info.location; return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { over = nil }
    func performDrop(info: DropInfo) -> Bool {
        let p = info.location; over = nil
        return BarDrag.read(info) { k in act(k, p) }
    }
}

/// The tray while arranging: every button that's on no toolbar, to drag onto one; drop a button here to take it off.
struct ArrangeTray: View {
    var done: () -> Void
    var reset: () -> Void
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var over = false
    var body: some View {
        let on = Set(set.t.barList.flatMap(\.items))
        let free = RailItem.all.map(\.0).filter { !on.contains($0) && (!set.t.aiOff || $0 != "ai") }
        VStack(spacing: 12) {
            if free.isEmpty {
                Text("Every button is on a toolbar").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).frame(height: 62)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(free, id: \.self) { k in BarChip(k: k, label: true).onDrag { BarDrag.provider(k) } preview: { BarChip(k: k) } }
                    }
                    .padding(.horizontal, 4)
                }
                .frame(height: 62)
            }
            HStack(spacing: 10) {
                Button { ui.modal = .toolbar } label: { Label("Pencil ring", systemImage: "circle.dashed") }.buttonStyle(.bordered)
                Button(role: .destructive) { reset() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }.buttonStyle(.bordered)
                Spacer(minLength: 8)
                Button { done() } label: { Label("Done", systemImage: "checkmark").fontWeight(.semibold) }.buttonStyle(.borderedProminent)
            }
            .font(.system(size: 15))
        }
        .padding(14)
        .frame(maxWidth: 720)
        .glassRect(UIK.panel)
        .overlay(RoundedRectangle(cornerRadius: UIK.panel).strokeBorder(Color.accentColor, lineWidth: over ? 2 : 0).allowsHitTesting(false))
        .padding(.horizontal, 24)
        .onDrop(of: [.plainText], delegate: TrayDrop(over: $over) { k in BarEdit.remove(k) })
    }
}
struct TrayDrop: DropDelegate {
    @Binding var over: Bool
    let act: @MainActor (String) -> Void
    func validateDrop(info: DropInfo) -> Bool { BarDrag.recent && info.hasItemsConforming(to: [.plainText]) }
    func dropEntered(info: DropInfo) { over = true }
    func dropExited(info: DropInfo) { over = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { over = false; return BarDrag.read(info, act) }
}
