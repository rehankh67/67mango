import SwiftUI

/// The Pencil ring, edited by hand: the ring as it looks around the pencil tip, and below it everything that
/// can go in it. Drag an item onto the ring (it goes where you drop it), drag ring items around to reorder,
/// drag one off the ring to take it out. Tapping something below adds it to the end.
struct RingEditor: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal

    /// What's being dragged: the item, and where it sat in the ring (nil = from the tray).
    @State private var drag: (k: String, from: Int?)?
    @State private var at: CGPoint = .zero              // the finger, in the editor's space
    @State private var center: CGPoint = .zero          // the ring's centre, in the editor's space
    @GestureState private var live = false              // a drag is under way (resets itself if the touch is cancelled)

    static let space = "ringEditor"
    var ring: [String] { self.set.t.quickList.filter(valid) }
    var R: CGFloat { let n = max(shown.count, 1); return n <= 8 ? 104 : n <= 12 ? 126 : 146 }

    /// Where a drop at the finger would land in the ring (nil when the finger is off the ring).
    var slot: Int? {
        guard drag != nil else { return nil }
        let dx = at.x - center.x, dy = at.y - center.y, d = hypot(dx, dy)
        guard d > 30, d < R + 70 else { return nil }
        let rest = drag?.from.map { i in ring.enumerated().filter { $0.offset != i }.map(\.element) } ?? ring
        let m = rest.count
        guard m > 0 else { return 0 }
        var f = (atan2(dy, dx) + .pi / 2) / (2 * .pi); if f < 0 { f += 1 }
        return Int((f * Double(m + 1)).rounded(.down)) % (m + 1)
    }
    /// The ring as drawn right now: while dragging, the dragged item is lifted out and a gap opens where it'd go.
    var shown: [String] {
        guard let d = drag else { return ring }
        var r = ring
        if let i = d.from, i < r.count { r.remove(at: i) }
        if let s = slot { r.insert("·gap", at: min(s, r.count)) }
        return r
    }
    var tray: [(String, String)] {
        let have = Set(ring)
        var out = QuickItem.basics.filter { !have.contains($0.0) && !(set.t.aiOff && $0.0 == "ai") }
        for i in set.t.presets.pen.indices where !have.contains("pp\(i)") { out.append(("pp\(i)", QuickItem.label("pp\(i)"))) }
        for i in set.t.presets.hl.indices where !have.contains("hp\(i)") { out.append(("hp\(i)", QuickItem.label("hp\(i)"))) }
        for a in Addons.shared.list where a.on {
            for b in a.buttons ?? [] { let k = "addon:\(a.id):\(b.function)"; if !have.contains(k) { out.append((k, QuickItem.label(k))) } }
        }
        return out
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                ringView
                    .frame(width: 2 * 146 + 80, height: 2 * 146 + 80)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { center = CGPoint(x: $0.midX, y: $0.midY) }
                Divider()
                trayView
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if let d = drag {
                    item(d.k).scaleEffect(1.15).shadow(radius: 0)
                        .position(at).allowsHitTesting(false)
                }
            }
            .coordinateSpace(.named(Self.space))
            // a cancelled touch never reaches onEnded: drop the lifted item back where it was
            .onChange(of: live) { _, l in if !l { DispatchQueue.main.async { if drag != nil, !live { withAnimation(.snappy(duration: 0.2)) { drag = nil } } } } }
            .navigationTitle("Pencil ring").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Menu {
                        Button("Reset the ring", systemImage: "arrow.counterclockwise") { set.t.quickItems = nil }
                        Button("Reset toolbars", systemImage: "rectangle.3.group", role: .destructive) { set.t.toolbars = nil; set.t.railItems = nil; set.t.tallBars = nil; set.t.bars = [:] }
                    } label: { Image(systemName: "ellipsis") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { ui.modal = nil }.appButton(prominent: true) }
            }
        }
    }

    var ringView: some View {
        let list = shown, n = list.count, r = R, ringNow = ring
        return ZStack {
            Circle().strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 6])).foregroundStyle(slot != nil ? Color.accentColor : Color.secondary.opacity(0.35))
                .frame(width: 2 * r, height: 2 * r)
            Image(systemName: "applepencil.tip").font(.system(size: 22, weight: .medium)).foregroundStyle(Color.secondary)
            if ringNow.isEmpty && drag == nil { Text("Drag things here").font(.system(size: 14)).foregroundStyle(Color.secondary).offset(y: 30) }
            ForEach(Array(list.enumerated()), id: \.element) { i, k in
                let ang = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(max(n, 1))
                Group {
                    if k == "·gap" {
                        Circle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [4, 4])).frame(width: 50, height: 50)
                    } else {
                        item(k)
                            .gesture(dragGesture(k, from: ringNow.firstIndex(of: k)))
                            .contextMenu {
                                Text(QuickItem.label(k))
                                Button("Remove", systemImage: "minus.circle", role: .destructive) { set.t.quickItems = ringNow.filter { $0 != k } }
                            }
                    }
                }
                .offset(x: CGFloat(cos(ang)) * r, y: CGFloat(sin(ang)) * r)
            }
        }
        .animation(.snappy(duration: 0.2), value: list)
    }

    var trayView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tray.isEmpty ? "Everything is in the ring" : "Drag onto the ring, or tap to add").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary)
            FlowRow {
                ForEach(tray, id: \.0) { k, label in
                    HStack(spacing: 8) {
                        QuickFace(k: k).frame(width: 26, height: 26)
                        Text(label).font(.system(size: 14)).lineLimit(1)
                    }
                    .padding(.leading, 8).padding(.trailing, 12).frame(height: 40)
                    .background(Capsule().fill(.fill.tertiary))
                    .contentShape(Capsule())
                    .opacity(drag?.k == k ? 0.3 : 1)
                    .onTapGesture { set.t.quickItems = ring + [k] }
                    .gesture(dragGesture(k, from: nil))
                    .accessibilityLabel("Add \(label)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func item(_ k: String) -> some View {
        QuickFace(k: k).frame(width: 50, height: 50)
            .background(Circle().fill(.fill.tertiary))
            .contentShape(Circle())
            .accessibilityLabel(QuickItem.label(k))
    }

    func dragGesture(_ k: String, from: Int?) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.space))
            .updating($live) { _, st, _ in st = true }
            .onChanged { v in
                if drag == nil { drag = (k, from) }
                at = v.location
            }
            .onEnded { v in
                at = v.location
                drop()
            }
    }

    func drop() {
        guard let d = drag else { return }
        let s = slot
        var r = ring
        if let i = d.from, i < r.count { r.remove(at: i) }
        if let s { r.insert(d.k, at: min(s, r.count)) }
        // dropped off the ring: a ring item comes out, a tray item just goes back
        withAnimation(.snappy(duration: 0.2)) {
            if s != nil || d.from != nil { set.t.quickItems = r }
            drag = nil
        }
    }

    func valid(_ k: String) -> Bool {
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)) { return n < set.t.presets.pen.count }
        if k.hasPrefix("hp"), let n = Int(k.dropFirst(2)) { return n < set.t.presets.hl.count }
        if k.hasPrefix("addon:") { let b = k.split(separator: ":"); return b.count == 3 && Addons.shared.list.contains { $0.id == String(b[1]) && $0.on } }
        return true
    }
}
