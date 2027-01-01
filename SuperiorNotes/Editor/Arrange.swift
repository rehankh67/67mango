import SwiftUI

// Arranging toolbars by hand: hold any toolbar and everything becomes movable.
//  - drag a button: onto a toolbar (the line shows where it goes), onto the panel to take it off, or anywhere else
//    to start a new toolbar there. − takes it off too; tapping a button in the panel puts it on a toolbar
//  - drag a toolbar by its handle; tap the handle to turn it or take it away. Drag its corner to resize it
//  - toolbars land in the nearest free place, and grow and shrink with their buttons. Everything can be undone

/// Changes to which buttons sit on which toolbar. Each works on a copy, so the whole change is saved (and undone) at once.
enum BarEdit {
    /// Puts a button into a toolbar at a gap (taking it off wherever it was).
    static func place(_ k: String, in barID: String, at i: Int, _ list: [Toolbar]) -> [Toolbar] {
        var list = list
        guard let b = list.firstIndex(where: { $0.id == barID }) else { return list }
        var at = i
        if let old = list[b].items.firstIndex(of: k), old < at { at -= 1 }
        for j in list.indices { list[j].items.removeAll { $0 == k } }
        list[b].items.insert(k, at: min(max(0, at), list[b].items.count))
        return list.filter { !$0.items.isEmpty }
    }
    /// A toolbar of its own, with a name no other has.
    static func new(_ k: String, _ list: [Toolbar]) -> (list: [Toolbar], id: String) {
        var n = 0; while list.contains(where: { $0.id == "rail\(n)" }) { n += 1 }
        return (place(k, in: "rail\(n)", at: 0, list + [Toolbar(id: "rail\(n)", items: [])]), "rail\(n)")
    }
    /// Off every toolbar. More opens menus nothing else does, so it stays (nil = not allowed).
    static func remove(_ k: String, _ list: [Toolbar]) -> [Toolbar]? {
        guard k != "more" else { return nil }
        return list.map { b in var b = b; b.items.removeAll { $0 == k }; return b }.filter { !$0.items.isEmpty }
    }
    /// A whole toolbar away: its buttons go back to the panel, More moves to another one (nil = it's the last toolbar).
    static func drop(_ id: String, _ list: [Toolbar]) -> [Toolbar]? {
        guard let b = list.first(where: { $0.id == id }), list.count > 1 else { return nil }
        var rest = list.filter { $0.id != id }
        if b.items.contains("more") { rest[rest.count - 1].items.append("more") }
        return rest
    }
}

/// The icon for a toolbar button, as it shows while arranging.
struct BarChip: View {
    let k: String
    var label = false
    var body: some View {
        VStack(spacing: 3) {
            Ic(name: RailItem.icon(k), size: 21)
            .frame(width: min(46, BarGrid.cell - 8), height: min(40, BarGrid.cell - 14))
            .background(.fill.tertiary, in: Capsule())
            if label { Text(RailItem.label(k)).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .foregroundStyle(Color.primary)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RailItem.label(k))
    }
}

/// A toolbar while arranging: its buttons as icons, each in the cell it has when you write.
struct ArrangeBar: View {
    let items: [String]
    var slots = 1
    var cols = 1, rows = 1
    var lifted: String?                       // the button under the finger
    var gap: Int?                             // where it would go
    let pick: (String) -> AnyGesture<DragGesture.Value>
    let remove: (String) -> Void
    let showAll: () -> Void
    var body: some View {
        let list = BarPlan.cells(items, slots: slots), cap = max(1, cols * rows), c = BarGrid.cell
        let shown = list.count > cap ? cap - 1 : list.count
        CellGrid(cols: cols, cell: c) {
            ForEach(0..<shown, id: \.self) { i in
                let k = list[i], first = i == 0 || list[i - 1] != k
                Group {
                    if first { BarChip(k: k) }
                    else { Circle().fill(.fill.secondary).frame(width: 26, height: 26).frame(width: 46, height: 40).contentShape(Rectangle()).accessibilityHidden(true) }     // the presets' other places
                }
                .opacity(lifted == k ? 0.25 : 1)
                .gesture(pick(k))
                .overlay(alignment: .topLeading) {
                    if first, k != "more", lifted == nil {
                        Button { remove(k) } label: {
                            Image(systemName: "minus").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                                .frame(width: 17, height: 17).background(Color(white: 0.45), in: Circle())
                                .frame(width: 26, height: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).offset(x: -6, y: -8)
                        .accessibilityLabel("Take off \(RailItem.label(k))")
                    }
                }
            }
            if list.count > cap {
                Button(action: showAll) { Text("+\(list.count - shown)").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.accentColor).frame(width: 46, height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Show all its buttons")
            }
        }
        .frame(width: CGFloat(cols) * c - 4, height: CGFloat(rows) * c - 4, alignment: .topLeading)
        .glassRect(UIK.bar)
        .overlay(alignment: .topLeading) {
            if let g = gap {
                let n = BarPlan.cell(before: g, items: items, slots: slots), down = cols == 1
                Capsule().fill(Color.accentColor).frame(width: down ? 40 : 4, height: down ? 4 : 40)
                    .position(x: down ? c / 2 - 2 : CGFloat(n % cols) * c - 2 + (n % cols == 0 ? 3 : 0), y: down ? min(CGFloat(n) * c - 2, CGFloat(rows) * c - 5) + (n == 0 ? 3 : 0) : (CGFloat(min(n / cols, rows - 1)) + 0.5) * c - 2)
                    .allowsHitTesting(false)
            }
        }
        .overlay { RoundedRectangle(cornerRadius: UIK.bar).fill(Color.accentColor.opacity(gap != nil ? 0.1 : 0)).allowsHitTesting(false) }
    }
}

/// What a toolbar's handle does when tapped.
struct BarHandle: View {
    let gesture: AnyGesture<DragGesture.Value>
    var turn: (() -> Void)?
    var showAll: (() -> Void)?
    var drop: (() -> Void)?
    @State private var open = false
    var body: some View {
        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
            .frame(width: 44, height: 24).background(Color.accentColor, in: Capsule())
            .frame(width: 54, height: 44).contentShape(Rectangle())
            .onTapGesture { if turn != nil || drop != nil { open = true } }
            .gesture(gesture)
            .popover(isPresented: $open) {
                VStack(alignment: .leading, spacing: 0) {
                    row("Turn", "rotate.right", turn)
                    row("Fit to its buttons", "arrow.up.left.and.arrow.down.right", showAll)
                    row("Take toolbar away", "trash", drop, red: true)
                }
                .padding(8).presentationCompactAdaptation(.popover).popSurface()
            }
            .accessibilityLabel("Move toolbar").accessibilityAddTraits(.isButton)
    }
    @ViewBuilder func row(_ t: String, _ icon: String, _ act: (() -> Void)?, red: Bool = false) -> some View {
        if let act {
            Button { open = false; act() } label: {
                Label(t, systemImage: icon).font(.system(size: 15)).foregroundStyle(red ? Color.red : Color.primary)
                    .frame(width: 200, height: 42, alignment: .leading).padding(.horizontal, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// The panel while arranging: every button that's on no toolbar. Drag one out or tap it; drop a button here to take it off.
/// Drag the panel by its top if it's in the way.
struct ArrangeTray: View {
    let pick: (String) -> AnyGesture<DragGesture.Value>
    let add: (String) -> Void
    var over = false
    var lifted: String?
    var canUndo = false
    @Binding var own: Bool                    // portrait has its own buttons
    let undo: () -> Void, reset: () -> Void, done: () -> Void
    let placed: (CGRect) -> Void              // where the panel is, in the grid's space
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var off: CGSize = .zero
    @State private var from: CGSize = .zero
    var body: some View {
        let on = Set(set.t.barList.flatMap(\.items))
        let free = RailItem.all.map(\.0).filter { !on.contains($0) && (!set.t.aiOff || $0 != "ai") }
        VStack(spacing: 12) {
            HStack {
                Text("Toolbars").font(.headline)
                Spacer()
                Button { undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 30, height: 26) }.buttonStyle(.bordered).disabled(!canUndo).accessibilityLabel("Undo")
                Button { done() } label: { Text("Done").fontWeight(.semibold) }.buttonStyle(.borderedProminent)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { v in off = CGSize(width: from.width + v.translation.width, height: from.height + v.translation.height) }
                .onEnded { _ in from = off })
            if free.isEmpty {
                Text("Every button is on a toolbar").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 62)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 10) {
                    ForEach(free, id: \.self) { k in
                        BarChip(k: k, label: true).opacity(lifted == k ? 0.25 : 1)
                            .onTapGesture { add(k) }
                            .gesture(pick(k))
                            .accessibilityAddTraits(.isButton)
                    }
                }
            }
            Toggle("Different buttons in portrait", isOn: $own).font(.system(size: 15))
            HStack(spacing: 10) {
                Button { ui.modal = .toolbar } label: { Label("Pencil ring", systemImage: "circle.dashed") }.buttonStyle(.bordered)
                Spacer(minLength: 8)
                Button(role: .destructive) { reset() } label: { Text("Reset") }.buttonStyle(.bordered)
            }
            .font(.system(size: 15))
        }
        .padding(16)
        .frame(maxWidth: 540)
        .glassRect(UIK.panel)
        .overlay(RoundedRectangle(cornerRadius: UIK.panel).strokeBorder(Color.accentColor, lineWidth: over ? 2 : 0).allowsHitTesting(false))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BarGrid.space)) } action: { placed($0) }
        .padding(.horizontal, 12)
        .offset(off)
    }
}

/// Holding a toolbar while writing: arranging starts and the toolbar follows the finger until it lifts. Buttons with a
/// hold of their own (undo, the eraser, presets) are left alone: `skip` says which.
struct HoldToArrange: UIGestureRecognizerRepresentable {
    let skip: (CGPoint) -> Bool
    let changed: (CGSize) -> Void
    let ended: (Bool) -> Void

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: CoordinateSpaceConverter
        var skip: (CGPoint) -> Bool = { _ in false }
        var start: CGPoint = .zero
        init(_ c: CoordinateSpaceConverter) { converter = c }
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { !skip(converter.localLocation) }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(converter) }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = Settings.shared.t.barHold; g.delegate = context.coordinator
        context.coordinator.skip = skip
        return g
    }
    func updateUIGestureRecognizer(_ g: UILongPressGestureRecognizer, context: Context) { context.coordinator.skip = skip; g.minimumPressDuration = Settings.shared.t.barHold }
    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let p = context.converter.location(in: .global), c = context.coordinator
        switch g.state {
        case .began: c.start = p; changed(.zero)
        case .changed: changed(CGSize(width: p.x - c.start.x, height: p.y - c.start.y))
        case .ended: ended(true)
        case .cancelled, .failed: ended(false)
        default: break
        }
    }
}
