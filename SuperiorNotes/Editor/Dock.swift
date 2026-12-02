import SwiftUI

/// Where a bar sits: an edge, a lane (0 = against the edge, 1 = next to that, …), how far along the edge
/// (0 = top/left … 1 = bottom/right), and its size.
struct DockPos: Codable, Equatable, Hashable {
    var edge: String               // left · right · top · bottom
    var lane: Int = 0
    var at: Double = 0
    var scale: Double? = nil
    var vertical: Bool { edge == "left" || edge == "right" }
}

extension ToolState {
    /// A bar's spot (toolbars fall back to their older settings).
    func dockPos(_ id: String) -> DockPos {
        if let p = dock[id] { return p }
        switch id {
        case "rail0": return DockPos(edge: railPos, at: at(0))
        case "rail1": return DockPos(edge: railPos2, at: at(1))
        case "status": return DockPos(edge: "top", at: 1)
        case "hud": return DockPos(edge: "bottom", at: 1)
        default: return DockPos(edge: "bottom", at: 0.5)          // add-on bars
        }
    }
    /// How far the page should stay in from each edge (toolbar lanes, the AI panel).
    func dockInsets(ids: [String], panel: (String, Double)?) -> (l: CGFloat, r: CGFloat, t: CGFloat, b: CGFloat) {
        var lanes: [String: Int] = [:]
        for id in ids where id.hasPrefix("rail") || id.hasPrefix("addon:") { let p = dockPos(id); lanes[p.edge] = max(lanes[p.edge] ?? 0, p.lane + 1) }
        func w(_ e: String) -> CGFloat { CGFloat(lanes[e] ?? 0) * 70 + 20 + (panel?.0 == e ? CGFloat(panel!.1) + 12 : 0) }
        return (w("left"), w("right"), w("top") - 4, w("bottom"))
    }
}

struct DockKey: LayoutValueKey { static let defaultValue: DockPos? = nil }
struct DockPanelKey: LayoutValueKey { static let defaultValue: String? = nil }

/// Lays out every bar: lanes stack outward from each edge; bars sharing a lane line up without overlapping;
/// bars along the top and bottom fit between the side lanes; the AI panel takes the outer strip of its side.
struct DockLayout: Layout {
    var margin: CGFloat = 12, gap: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        struct It { let i: Int; let p: DockPos; let size: CGSize; let s: CGFloat }
        var items: [It] = []
        var panel: (Int, String)?
        for (i, v) in subviews.enumerated() {
            if let side = v[DockPanelKey.self] { panel = (i, side); continue }
            guard let p = v[DockKey.self] else { continue }
            let sz = v.sizeThatFits(.unspecified), s = CGFloat(p.scale ?? 1)
            items.append(It(i: i, p: p, size: CGSize(width: sz.width * s, height: sz.height * s), s: s))
        }
        // the AI panel: full height on its side
        var outer: [String: CGFloat] = ["left": margin, "right": margin, "top": margin - 2, "bottom": margin]
        if let (i, side) = panel {
            let w = subviews[i].sizeThatFits(ProposedViewSize(width: nil, height: b.height - 2 * margin)).width
            let x = side == "left" ? b.minX + margin : b.maxX - margin - w
            subviews[i].place(at: CGPoint(x: x, y: b.minY + margin), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: b.height - 2 * margin))
            outer[side, default: margin] += w + gap
        }
        // lane thickness per edge
        var lanesOf: [String: [Int: CGFloat]] = [:]
        for it in items { let t = it.p.vertical ? it.size.width : it.size.height; lanesOf[it.p.edge, default: [:]][it.p.lane] = max(lanesOf[it.p.edge]?[it.p.lane] ?? 0, t) }
        func laneOffset(_ e: String, _ lane: Int) -> CGFloat {
            let ls = lanesOf[e] ?? [:]
            var o = outer[e] ?? margin
            for l in 0..<lane { if let t = ls[l] { o += t + gap } }
            return o
        }
        func depth(_ e: String) -> CGFloat {      // how much room an edge's lanes take
            guard let ls = lanesOf[e], !ls.isEmpty else { return (outer[e] ?? margin) - margin }
            return laneOffset(e, (ls.keys.max() ?? 0) + 1) - gap - margin
        }
        let leftIn = b.minX + margin + depth("left") + (lanesOf["left"] == nil ? 0 : gap)
        let rightIn = b.maxX - margin - depth("right") - (lanesOf["right"] == nil ? 0 : gap)
        for (edge, lanes) in lanesOf {
            for lane in lanes.keys {
                let row = items.filter { $0.p.edge == edge && $0.p.lane == lane }.sorted { $0.p.at < $1.p.at }
                let vertical = edge == "left" || edge == "right"
                let s0 = vertical ? b.minY + margin : leftIn, s1 = vertical ? b.maxY - margin : rightIn
                // wanted starts, then push apart so nothing overlaps, then pull back inside the edge
                var starts = row.map { it -> CGFloat in let len = vertical ? it.size.height : it.size.width; return s0 + CGFloat(it.p.at) * max(0, s1 - s0 - len) }
                for k in 1..<max(1, row.count) { let pl = vertical ? row[k - 1].size.height : row[k - 1].size.width; starts[k] = max(starts[k], starts[k - 1] + pl + gap) }
                for k in stride(from: row.count - 1, through: 0, by: -1) {
                    let len = vertical ? row[k].size.height : row[k].size.width
                    let limit = k == row.count - 1 ? s1 : starts[k + 1] - gap
                    starts[k] = max(s0, min(starts[k], limit - len))
                }
                let off = laneOffset(edge, lane), thick = lanes[lane] ?? 0
                for (k, it) in row.enumerated() {
                    let t = vertical ? it.size.width : it.size.height
                    var pt: CGPoint
                    switch edge {
                    case "left": pt = CGPoint(x: b.minX + off + (thick - t) / 2, y: starts[k])
                    case "right": pt = CGPoint(x: b.maxX - off - thick + (thick - t) / 2, y: starts[k])
                    case "top": pt = CGPoint(x: starts[k], y: b.minY + off + (thick - t) / 2)
                    default: pt = CGPoint(x: starts[k], y: b.maxY - off - thick + (thick - t) / 2)
                    }
                    subviews[it.i].place(at: pt, anchor: .topLeading, proposal: ProposedViewSize(width: it.size.width / it.s, height: it.size.height / it.s))
                }
            }
        }
    }
}

/// Makes a bar movable: hold it, drag it anywhere, let go — it docks to the nearest edge, in the lane you
/// dropped it in, wherever along the edge you let go. Only this bar redraws while it moves.
struct DockItem: ViewModifier {
    let id: String
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var drag: CGSize = .zero
    @State private var lifted = false
    @State private var frame: CGRect = .zero
    func body(content: Content) -> some View {
        let p = set.t.dockPos(id), s = CGFloat(p.scale ?? 1)
        content
            .scaleEffect(s, anchor: .topLeading)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("doc")) } action: { frame = $0 }
            .offset(drag)
            .scaleEffect(lifted ? 1.03 : 1)
            .shadow(color: .black.opacity(lifted ? 0.28 : 0), radius: 14)
            .zIndex(lifted ? 50 : 0)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.3)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("doc")))
                    .onChanged { v in
                        guard case .second(true, let d) = v else { return }
                        if !lifted { withAnimation(.easeOut(duration: 0.12)) { lifted = true } }
                        if let d { drag = d.translation }
                    }
                    .onEnded { _ in drop() }
            )
            .layoutValue(key: DockKey.self, value: p)
    }
    func drop() {
        let W = ui.docSize.width, H = ui.docSize.height
        defer { withAnimation(.snappy(duration: 0.25)) { drag = .zero; lifted = false } }
        guard W > 0, hypot(drag.width, drag.height) > 6 else { return }
        let sz = CGSize(width: frame.width * 1, height: frame.height)
        let c = CGPoint(x: frame.midX + drag.width, y: frame.midY + drag.height)
        let d: [(String, CGFloat)] = [("left", c.x), ("right", W - c.x), ("top", c.y), ("bottom", H - c.y)]
        let edge = d.min { $0.1 < $1.1 }!.0, dist = d.first { $0.0 == edge }!.1
        let old = set.t.dockPos(id)
        // a vertical bar turned horizontal (or back) swaps its width and height
        let along = (edge == "left" || edge == "right") ? (old.vertical ? sz.height : sz.width) : (old.vertical ? sz.width : sz.height)
        let thick = (edge == "left" || edge == "right") ? (old.vertical ? sz.width : sz.height) : (old.vertical ? sz.height : sz.width)
        let lane = max(0, min(3, Int(((dist - 12 - thick / 2) / max(thick + 8, 30)).rounded())))
        let span = (edge == "left" || edge == "right") ? H - 24 : W - 24
        let pos = (edge == "left" || edge == "right") ? c.y : c.x
        let at = span > along ? Double(min(1, max(0, (pos - 12 - along / 2) / (span - along)))) : 0
        var np = old; np.edge = edge; np.lane = lane; np.at = at
        withAnimation(.snappy(duration: 0.28)) { set.t.dock[id] = np }
    }
}

extension View {
    func dockItem(_ id: String) -> some View { modifier(DockItem(id: id)) }
    func dockPanel(_ side: String) -> some View { layoutValue(key: DockPanelKey.self, value: side) }
}
