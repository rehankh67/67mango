import SwiftUI
import EventKit
import UniformTypeIdentifiers

/// Whiteboard design tools: sticky notes, templates, icons, connectors, align / distribute / group / lock,
/// SVG in and out, presenting frames, and timeline dates into Calendar.
extension EditorController {
    /// The open board's scale (1 on a notebook page): new things are sized to look right on screen.
    var bu: Double { unit(curPage) }
    var boardCenter: (Double, Double) { let v = canvas?.visibleCenter(page: curPage); return (v?.x ?? 400, v?.y ?? 300) }
    static let stickyColors = ["#fff3a8", "#ffd6e0", "#cdeefd", "#d8f5d0", "#e8dcff", "#ffe2c4"]
    static let fillColors = ["#fff3a8", "#ffd6e0", "#cdeefd", "#d8f5d0", "#e8dcff", "#ffe2c4", "#ffffff", "#e5e5ea"]

    // MARK: sticky notes, text, icons
    func sticky(_ color: String, x: Double, y: Double, w: Double, text: String = "") -> PageObject {
        let u = bu
        var o = PageObject(kind: "text", x: x, y: y, w: w, h: w * 0.62, text: text, size: 15 / u, color: "#1d1d1f")
        o.fill = color; o.pad = 10 / u
        o.h = TextStyle.height(o)
        return o
    }
    /// A sticky note in the middle of the screen, ready to type on.
    func addSticky(_ color: String) {
        let i = curPage, (cx, cy) = boardCenter, w = 150 / bu
        guard i < nb.pages.count else { return }
        canvas?.endTextEditing()
        let before = snap(i)
        let o = sticky(color, x: cx - w / 2, y: cy - w * 0.31, w: w)
        nb.pages[i].images.append(o)
        push(i, before, "Sticky note")
        canvas?.refresh(i)
        textEditing = (i, o); canvas?.editText(i, o)
    }
    /// An SF Symbol as a picture.
    func addIcon(_ symbol: String) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 160, weight: .regular)
        guard let im = UIImage(systemName: symbol, withConfiguration: cfg)?.withTintColor(UIColor(hex: t.pen.color), renderingMode: .alwaysOriginal) else { return }
        let r = UIGraphicsImageRenderer(size: im.size).image { _ in im.draw(at: .zero) }
        let (cx, cy) = boardCenter
        addImage(r, page: curPage, at: CGPoint(x: cx, y: cy), width: 60 / bu)       // icons start small
    }

    // MARK: templates
    static let templates: [(String, String, String)] = [("timeline", "Timeline", "calendar.day.timeline.left"), ("kanban", "Kanban", "rectangle.split.3x1"),
                                                        ("mind", "Mind map", "point.3.connected.trianglepath.dotted"), ("gantt", "Gantt chart", "chart.bar.doc.horizontal"),
                                                        ("week", "Weekly planner", "calendar")]
    /// Puts a ready-made layout in the middle of the screen (all of it editable: shapes, text, sticky notes).
    func insertTemplate(_ kind: String) {
        let i = curPage
        guard i < nb.pages.count else { return }
        canvas?.endTextEditing(); clearSel(); closeShape()
        let made = Self.template(kind, center: boardCenter, u: bu, ink: t.pen.color)
        guard !(made.0.isEmpty && made.1.isEmpty) else { return }
        let before = snap(i)
        nb.pages[i].strokes += made.0; nb.pages[i].images += made.1
        fixConnectors(i)
        push(i, before, (Self.templates.first { $0.0 == kind }?.1 ?? "Template"))
        canvas?.refresh(i)
        tempLasso()
        select(i, Set(made.0.map(\.id)), Set(made.1.map(\.id)))
    }
    /// A template's shapes and text boxes, centred on `c`, sized for scale `u` (pure: no editor state).
    nonisolated static func template(_ kind: String, center c: (Double, Double), u: Double, ink: String) -> ([Stroke], [PageObject]) {
        let s = 1 / max(1, u), (cx, cy) = c
        var ss: [Stroke] = [], os: [PageObject] = []
        func shape(_ k: String, _ g: ShapeGeo, w: Double = 2, color: String? = nil, fill: String? = nil, dash: String? = nil) -> Stroke {
            var b = Stroke(); b.tool = "pen"; b.color = color ?? ink; b.w = w * s; b.dash = dash
            var n = Shapes.make(b, k, g); n.fl = fill; n.raw = nil; return n
        }
        func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, fill: String? = nil, color: String? = nil, w: Double = 1.6) -> Stroke {
            var g = ShapeGeo(); g.x0 = cx + x0 * s; g.y0 = cy + y0 * s; g.x1 = cx + x1 * s; g.y1 = cy + y1 * s; g.free = true
            return shape("rect", g, w: w, color: color, fill: fill)
        }
        func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, head: Bool = false, w: Double = 2, color: String? = nil, dash: String? = nil) -> Stroke {
            var g = ShapeGeo(); g.x0 = cx + x0 * s; g.y0 = cy + y0 * s; g.x1 = cx + x1 * s; g.y1 = cy + y1 * s; g.free = true
            if head { g.head = true; g.fs = 9 * s }
            return shape("line", g, w: w, color: color, dash: dash)
        }
        func text(_ t: String, _ x: Double, _ y: Double, _ w: Double, size: Double = 15, bold: Bool = false, color: String = "#1d1d1f") -> PageObject {
            var o = PageObject(kind: "text", x: cx + x * s, y: cy + y * s, w: w * s, h: size * 1.4 * s, text: t, size: size * s, color: color)
            o.bold = bold ? true : nil
            o.h = TextStyle.height(o); return o
        }
        func note(_ t: String, _ x: Double, _ y: Double, _ w: Double, _ color: String) -> PageObject {
            var o = PageObject(kind: "text", x: cx + x * s, y: cy + y * s, w: w * s, h: w * 0.62 * s, text: t, size: 14 * s, color: "#1d1d1f")
            o.fill = color; o.pad = 9 * s; o.h = TextStyle.height(o); return o
        }
        switch kind {
        case "timeline":
            ss.append(line(-380, 0, 380, 0, head: true, w: 2.5))
            let names = ["Start", "Milestone", "Milestone", "Finish"], cols = stickyColors
            for k in 0..<4 {
                let x = -300 + Double(k) * 200
                var g = ShapeGeo(); g.cx = cx + x * s; g.cy = cy; g.rx = 7 * s; g.ry = 7 * s; g.free = true
                ss.append(shape("ellipse", g, w: 2, fill: ink))
                os.append(text("Date", x - 40, -42, 80, size: 13, bold: true, color: "#6e6e73"))
                os.append(note(names[k], x - 70, 24, 140, cols[k % cols.count]))
            }
        case "kanban":
            let cols = [("To do", "#e5e5ea"), ("Doing", "#cdeefd"), ("Done", "#d8f5d0")]
            for (k, c) in cols.enumerated() {
                let x = -390 + Double(k) * 265
                ss.append(rect(x, -230, x + 245, 230, fill: c.1 == "#e5e5ea" ? "#f2f2f7" : c.1 == "#cdeefd" ? "#eaf6fe" : "#eefaea", color: "#c7c7cc"))
                os.append(text(c.0, x + 16, -216, 200, size: 17, bold: true))
                for j in 0..<2 { os.append(note(k == 2 && j == 1 ? "" : "Task", x + 22, -170 + Double(j) * 120, 200, stickyColors[(k + j) % 6])) }
            }
        case "mind":
            var g = ShapeGeo(); g.cx = cx; g.cy = cy; g.rx = 95 * s; g.ry = 48 * s; g.free = true
            let hub = shape("ellipse", g, w: 2.2, fill: "#fff3a8")
            ss.append(hub)
            os.append(text("Main idea", -70, -12, 140, size: 18, bold: true))
            let spots: [(Double, Double)] = [(-300, -170), (300, -170), (-320, 150), (320, 150), (0, 230)]
            for (k, p) in spots.enumerated() {
                let n = note("Idea", p.0 - 65, p.1 - 40, 130, stickyColors[(k + 1) % 6])
                os.append(n)
                var l = line(0, 0, 1, 1, head: false, w: 1.8, color: "#8e8e93")
                l.geo?.from = hub.id; l.geo?.to = n.id
                ss.append(l)
            }
        case "gantt":
            let tasks = ["Research", "Design", "Build", "Test", "Launch"], weeks = 6
            let x0 = -260.0, cw = 100.0, rh = 52.0, y0 = -170.0
            for w in 0..<weeks { os.append(text("Week \(w + 1)", x0 + Double(w) * cw + 10, y0 - 34, cw - 10, size: 12, bold: true, color: "#6e6e73")) }
            for w in 0...weeks { ss.append(line(x0 + Double(w) * cw, y0 - 6, x0 + Double(w) * cw, y0 + Double(tasks.count) * rh, w: 1, color: "#d1d1d6")) }
            for (k, t) in tasks.enumerated() {
                let y = y0 + Double(k) * rh
                os.append(text(t, x0 - 150, y + 14, 140, size: 14))
                let start = Double(k), len = Double([2, 2, 3, 1, 1][k])
                ss.append(rect(x0 + start * cw + 6, y + 10, x0 + min(Double(weeks), start + len) * cw - 6, y + rh - 10, fill: stickyColors[k % 6], color: "#8e8e93", w: 1))
            }
        case "week":
            let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], cw = 118.0, x0 = -413.0
            ss.append(rect(x0, -240, x0 + cw * 7, 240, color: "#c7c7cc", w: 1.4))
            for (k, d) in days.enumerated() {
                let x = x0 + Double(k) * cw
                if k > 0 { ss.append(line(x, -240, x, 240, w: 1, color: "#d1d1d6")) }
                os.append(text(d, x + 10, -230, cw - 16, size: 15, bold: true))
            }
            ss.append(line(x0, -196, x0 + cw * 7, -196, w: 1, color: "#d1d1d6"))
        default: break
        }
        return (ss, os)
    }

    // MARK: connectors
    /// An arrow joining the two selected items; it follows them when they move.
    func connectSelection() {
        guard let s = sel, s.strokes.count + s.objects.count == 2 else { UIState.shared.say("Select two things to connect"); return }
        let i = s.page
        // left to right (then top to bottom), so the arrow's direction doesn't depend on selection order
        let ids = (Array(s.strokes) + Array(s.objects)).sorted { p, q in
            let a = itemBox(i, p) ?? [0, 0, 0, 0], b = itemBox(i, q) ?? [0, 0, 0, 0]
            return abs(a[0] - b[0]) > 1 ? a[0] < b[0] : a[1] < b[1]
        }
        let before = snap(i), u = unit(i)
        var b = Stroke(); b.tool = "pen"; b.color = t.pen.color; b.w = 2 / u
        var g = ShapeGeo(); g.x0 = 0; g.y0 = 0; g.x1 = 1; g.y1 = 1; g.free = true; g.head = true; g.fs = 9 / u; g.from = ids[0]; g.to = ids[1]
        var l = Shapes.make(b, "line", g); l.raw = nil
        nb.pages[i].strokes.append(l)
        fixConnectors(i)
        push(i, before, "Connected")
        clearSel(); canvas?.refresh(i)
    }
    /// The box of an item on page `i` (a stroke or an object), by id.
    func itemBox(_ i: Int, _ id: String) -> [Double]? {
        if let o = nb.pages[i].images.first(where: { $0.id == id }) { return [o.x, o.y, o.x + o.w, o.y + o.h] }
        if let s = nb.pages[i].strokes.first(where: { $0.id == id }) {
            if s.kind == "axes", var g = s.geo { Shapes.normAxes(&g); return Shapes.box("axes", g) }
            return Geo.bb(s)
        }
        return nil
    }
    /// Moves every connector's ends onto the edges of the items it joins (and drops connectors whose items are gone).
    @discardableResult func fixConnectors(_ i: Int) -> Bool {
        guard i < nb.pages.count, nb.pages[i].strokes.contains(where: { $0.geo?.from != nil }) else { return false }
        var changed = false
        var out: [Stroke] = []
        for s in nb.pages[i].strokes {
            guard s.kind == "line", var g = s.geo, let a = g.from, let b = g.to else { out.append(s); continue }
            guard let ba = itemBox(i, a), let bb = itemBox(i, b) else { changed = true; continue }
            let e = Self.connect(ba, bb, gap: 4 / unit(i))
            if abs((g.x0 ?? 0) - e.0) + abs((g.y0 ?? 0) - e.1) + abs((g.x1 ?? 0) - e.2) + abs((g.y1 ?? 0) - e.3) > 1e-6 {
                g.x0 = e.0; g.y0 = e.1; g.x1 = e.2; g.y1 = e.3
                out.append(Shapes.withGeo(s, g)); changed = true
            } else { out.append(s) }
        }
        if changed { nb.pages[i].strokes = out }
        return changed
    }
    /// Where a line between two boxes leaves the first and meets the second (on the line between their centres).
    nonisolated static func connect(_ a: [Double], _ b: [Double], gap: Double) -> (Double, Double, Double, Double) {
        let ca = ((a[0] + a[2]) / 2, (a[1] + a[3]) / 2), cb = ((b[0] + b[2]) / 2, (b[1] + b[3]) / 2)
        func edge(_ box: [Double], _ c: (Double, Double), toward t: (Double, Double)) -> (Double, Double) {
            let dx = t.0 - c.0, dy = t.1 - c.1, hw = (box[2] - box[0]) / 2 + gap, hh = (box[3] - box[1]) / 2 + gap
            guard abs(dx) > 1e-9 || abs(dy) > 1e-9 else { return c }
            let k = min(abs(dx) > 1e-9 ? hw / abs(dx) : .infinity, abs(dy) > 1e-9 ? hh / abs(dy) : .infinity)
            return (c.0 + dx * min(k, 1), c.1 + dy * min(k, 1))
        }
        let p = edge(a, ca, toward: cb), q = edge(b, cb, toward: ca)
        return (p.0, p.1, q.0, q.1)
    }

    // MARK: align, distribute, group, lock
    /// What's selected, a graph counted once (its curves go where it goes).
    private func wholes(_ s: Selection) -> [String] {
        let ss = nb.pages[s.page].strokes.filter { s.strokes.contains($0.id) }
        let gids = Set(ss.filter { $0.kind == "axes" }.compactMap { $0.geo?.gid })
        return ss.filter { !(Plots.isPart($0) && gids.contains($0.geo?.gid ?? "")) }.map(\.id) + Array(s.objects)
    }
    /// Lines the selected items up: left, center, right, top, middle or bottom.
    func alignSel(_ how: String) {
        guard let s = sel, s.strokes.count + s.objects.count >= 2 else { return }
        let i = s.page, ids = wholes(s)
        let boxes = unitBoxes(i, ids)
        guard boxes.count >= 2 else { return }
        let L = boxes.map { $0.1[0] }.min()!, R = boxes.map { $0.1[2] }.max()!, T = boxes.map { $0.1[1] }.min()!, B = boxes.map { $0.1[3] }.max()!
        var moves: [String: (Double, Double)] = [:]
        for (id, b) in boxes {
            switch how {
            case "left": moves[id] = (L - b[0], 0)
            case "right": moves[id] = (R - b[2], 0)
            case "center": moves[id] = ((L + R) / 2 - (b[0] + b[2]) / 2, 0)
            case "top": moves[id] = (0, T - b[1])
            case "bottom": moves[id] = (0, B - b[3])
            default: moves[id] = (0, (T + B) / 2 - (b[1] + b[3]) / 2)
            }
        }
        moveItems(i, withGroups(i, moves), label: "Aligned")
    }
    /// The boxes of some items, a group counting as one thing (its first member stands for it): lining up two groups
    /// used to line up every piece inside them, which took the groups apart.
    private func unitBoxes(_ i: Int, _ ids: [String]) -> [(String, [Double])] {
        let g = groupsOn(i)
        var at: [String: Int] = [:], out: [(String, [Double])] = []
        for id in ids {
            guard let b = itemBox(i, id) else { continue }
            if let k = g[id], let n = at[k] {
                let a = out[n].1; out[n].1 = [min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3])]
            } else { if let k = g[id] { at[k] = out.count }; out.append((id, b)) }
        }
        return out
    }
    /// Everything in a group moves like the member that stands for it.
    private func withGroups(_ i: Int, _ moves: [String: (Double, Double)]) -> [String: (Double, Double)] {
        let g = groupsOn(i)
        var by: [String: (Double, Double)] = [:], out = moves
        for (id, m) in moves { if let k = g[id] { by[k] = m } }
        guard !by.isEmpty else { return moves }
        for (id, k) in g { if let m = by[k] { out[id] = m } }
        return out
    }
    /// Which group each grouped thing on a page is in (not the locked ones: they don't move).
    private func groupsOn(_ i: Int) -> [String: String] {
        var g: [String: String] = [:]
        for s in nb.pages[i].strokes where s.lk != true { if let k = s.grp { g[s.id] = k } }
        for o in nb.pages[i].images where o.lk != true { if let k = o.grp { g[o.id] = k } }
        return g
    }
    /// Even gaps between the selected items, across or down.
    func distributeSel(horizontal: Bool) {
        guard let s = sel, s.strokes.count + s.objects.count >= 3 else { UIState.shared.say("Select three or more"); return }
        let i = s.page, ids = wholes(s)
        let boxes = unitBoxes(i, ids).sorted { horizontal ? $0.1[0] < $1.1[0] : $0.1[1] < $1.1[1] }
        guard boxes.count >= 3 else { return }
        let a = horizontal ? 0 : 1, total = boxes.reduce(0) { $0 + $1.1[a + 2] - $1.1[a] }
        let span = boxes.last!.1[a + 2] - boxes.first!.1[a], gap = (span - total) / Double(boxes.count - 1)
        var at = boxes.first!.1[a], moves: [String: (Double, Double)] = [:]
        for (id, b) in boxes {
            let d = at - b[a]
            moves[id] = horizontal ? (d, 0) : (0, d)
            at += b[a + 2] - b[a] + gap
        }
        moveItems(i, withGroups(i, moves), label: "Spaced evenly")
    }
    /// Moves items by their offsets (curves move with their graph), as one Undo step; the selection follows.
    func moveItems(_ i: Int, _ moves: [String: (Double, Double)], label: String) {
        guard i < nb.pages.count, !moves.isEmpty else { return }
        let before = snap(i)
        var byGid: [String: (Double, Double)] = [:]
        for s in nb.pages[i].strokes where s.kind == "axes" { if let m = moves[s.id], let gid = s.geo?.gid { byGid[gid] = m } }
        nb.pages[i].strokes = nb.pages[i].strokes.map { s in
            let m = moves[s.id] ?? (s.kind == "plot" || s.kind == "fill" || s.kind == "pts" ? s.geo?.gid.flatMap { byGid[$0] } : nil)
            guard let (dx, dy) = m, dx != 0 || dy != 0 else { return s }
            return Geo.xf(s, { ($0 + dx, $1 + dy) }, sc: 1, scaleWidth: false)
        }
        nb.pages[i].images = nb.pages[i].images.map { o in
            guard let (dx, dy) = moves[o.id] else { return o }
            var n = o; n.x += dx; n.y += dy; return n
        }
        syncPlots(i); fixConnectors(i)
        push(i, before, label)
        if let s = sel { select(i, s.strokes, s.objects) }
        canvas?.refresh(i)
    }
    func groupSel() {
        guard let s = sel, s.strokes.count + s.objects.count >= 2 else { return }
        let i = s.page, g = UID.make(), before = snap(i)
        nb.pages[i].strokes = nb.pages[i].strokes.map { var x = $0; if s.strokes.contains(x.id) { x.grp = g }; return x }
        nb.pages[i].images = nb.pages[i].images.map { var x = $0; if s.objects.contains(x.id) { x.grp = g }; return x }
        push(i, before, "Grouped"); UIState.shared.say("Grouped")
    }
    func ungroupSel() {
        guard let s = sel else { return }
        let i = s.page, before = snap(i)
        nb.pages[i].strokes = nb.pages[i].strokes.map { var x = $0; if s.strokes.contains(x.id) { x.grp = nil }; return x }
        nb.pages[i].images = nb.pages[i].images.map { var x = $0; if s.objects.contains(x.id) { x.grp = nil }; return x }
        push(i, before, "Ungrouped")
    }
    var selGrouped: Bool {
        guard let s = sel, let p = nb.pages[safe: s.page] else { return false }
        return p.strokes.contains { s.strokes.contains($0.id) && $0.grp != nil } || p.images.contains { s.objects.contains($0.id) && $0.grp != nil }
    }
    /// Locks the selection: it can't be selected, moved or erased until unlocked from the page menu.
    func lockSel() {
        guard let s = sel else { return }
        let i = s.page, before = snap(i)
        nb.pages[i].strokes = nb.pages[i].strokes.map { var x = $0; if s.strokes.contains(x.id) { x.lk = true }; return x }
        nb.pages[i].images = nb.pages[i].images.map { var x = $0; if s.objects.contains(x.id) { x.lk = true }; return x }
        push(i, before, "Locked")
        clearSel(); UIState.shared.say("Locked. Unlock from the page menu")
    }
    func unlockAll(_ i: Int) {
        guard i < nb.pages.count, hasLocked(i) else { return }
        let before = snap(i)
        nb.pages[i].strokes = nb.pages[i].strokes.map { var x = $0; x.lk = nil; return x }
        nb.pages[i].images = nb.pages[i].images.map { var x = $0; x.lk = nil; return x }
        push(i, before, "Unlocked")
    }
    func hasLocked(_ i: Int) -> Bool { guard let p = nb.pages[safe: i] else { return false }; return p.strokes.contains { $0.lk == true } || p.images.contains { $0.lk == true } }
    /// What a selection really holds: whole groups, and nothing locked.
    nonisolated static func widen(_ p: Page, _ ss: Set<String>, _ os: Set<String>) -> (Set<String>, Set<String>) {
        // (the locked ones first: looking each id up in the page took seconds for Select all on a full page)
        var s2 = ss.subtracting(p.strokes.filter { $0.lk == true }.map(\.id)), o2 = os.subtracting(p.images.filter { $0.lk == true }.map(\.id))
        // a graph is one thing: its curves, points and shading come with its axes
        let gids = Set(p.strokes.filter { $0.kind == "axes" && s2.contains($0.id) }.compactMap { $0.geo?.gid })
        if !gids.isEmpty { for s in p.strokes where Plots.isPart(s) { if let g = s.geo?.gid, gids.contains(g) { s2.insert(s.id) } } }
        let groups = Set(p.strokes.filter { s2.contains($0.id) }.compactMap(\.grp) + p.images.filter { o2.contains($0.id) }.compactMap(\.grp))
        if !groups.isEmpty {
            for s in p.strokes where s.lk != true { if let g = s.grp, groups.contains(g) { s2.insert(s.id) } }
            for o in p.images where o.lk != true { if let g = o.grp, groups.contains(g) { o2.insert(o.id) } }
        }
        return (s2, o2)
    }

    // MARK: colours used on this board
    var boardColors: [String] {
        guard let p = nb.pages[safe: curPage] else { return [] }
        var seen: [String] = []
        for c in p.strokes.map(\.color) + p.strokes.compactMap { $0.fl.map { String($0.prefix(7)) } } + p.images.compactMap(\.fill) {
            let k = c.lowercased(); if !seen.contains(k) { seen.append(k) }; if seen.count >= 16 { break }
        }
        return seen
    }

    // MARK: presenting frames
    /// Shows frame `k` of the open board full screen (steps through them in order).
    func present(_ k: Int?) {
        let fr = (nb.frames ?? []).filter { ($0.page ?? 0) == curPage }
        guard let k, k >= 0, k < fr.count else { presenting = nil; return }
        presenting = k
        canvas?.show(frame: fr[k])
    }
    var presentCount: Int { (nb.frames ?? []).filter { ($0.page ?? 0) == curPage }.count }

    // MARK: dates into Calendar
    /// Dates written in typed text on the open board (sticky notes, labels), with the words beside them.
    func boardDates() -> [(Date, String)] {
        guard let p = nb.pages[safe: curPage], let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        var out: [(Date, String)] = []
        let texts = p.images.filter { $0.kind == "text" }.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        for (k, o) in texts.enumerated() {
            let t = o.text ?? ""
            for m in det.matches(in: t, range: NSRange(location: 0, length: (t as NSString).length)) {
                guard let d = m.date else { continue }
                var title = (t as NSString).replacingCharacters(in: m.range, with: "").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                // a date on its own (a timeline's label): the nearest note under it names it
                if title.isEmpty, let near = texts.enumerated().filter({ $0.offset != k && ($0.element.text ?? "").count > 0 && det.firstMatch(in: $0.element.text ?? "", range: NSRange(location: 0, length: (($0.element.text ?? "") as NSString).length)) == nil })
                    .min(by: { hypot($0.element.x - o.x, $0.element.y - o.y) < hypot($1.element.x - o.x, $1.element.y - o.y) }) { title = near.element.text ?? "" }
                out.append((d, title.isEmpty ? "From your whiteboard" : String(title.prefix(80))))
            }
        }
        return out
    }
    /// Adds the board's dates to Calendar as all-day events (asks for permission to add events, not to read them).
    func addDatesToCalendar() async {
        let ds = boardDates()
        guard !ds.isEmpty else { UIState.shared.say("No dates found. Type dates on the board, like Mar 3"); return }
        let store = EKEventStore()
        guard (try? await store.requestWriteOnlyAccessToEvents()) == true else { UIState.shared.say("Calendar access is off in Settings"); return }
        var n = 0
        for (d, title) in ds {
            let e = EKEvent(eventStore: store)
            e.title = title; e.startDate = Calendar.current.startOfDay(for: d); e.endDate = e.startDate; e.isAllDay = true
            e.calendar = store.defaultCalendarForNewEvents
            if (try? store.save(e, span: .thisEvent, commit: false)) != nil { n += 1 }
        }
        try? store.commit()
        UIState.shared.say(n == 1 ? "Added 1 date to Calendar" : "Added \(n) dates to Calendar")
    }
}

/// Copies of things on a page: new ids, and whatever refers to another thing (a group, an arrow between two things, a fit's
/// points) refers to the copies. A copied group kept its group, so picking the copy up took the original along; an arrow on
/// a duplicated page had nothing to hold on to and went at the next change.
enum Copies {       // (an add-on's part stays known as one, so wires still join its copy)
    static func of(_ ss: [Stroke], _ os: [PageObject]) -> ([Stroke], [PageObject]) {
        var ids: [String: String] = [:], groups: [String: String] = [:]
        for s in ss { ids[s.id] = UID.make(); if let g = s.grp, groups[g] == nil { groups[g] = (g.hasPrefix("ad-") ? "ad-" : "") + UID.make() } }
        for o in os { ids[o.id] = UID.make(); if let g = o.grp, groups[g] == nil { groups[g] = (g.hasPrefix("ad-") ? "ad-" : "") + UID.make() } }
        let strokes = ss.map { s -> Stroke in
            var n = s; n.id = ids[s.id] ?? UID.make(); n.grp = s.grp.flatMap { groups[$0] }
            if s.geo?.from != nil || s.geo?.to != nil {
                // an arrow copied without both of the things it joins is a plain arrow
                let a = s.geo?.from.flatMap { ids[$0] }, b = s.geo?.to.flatMap { ids[$0] }
                n.geo?.from = b == nil ? nil : a; n.geo?.to = a == nil ? nil : b
            }
            if let p = s.geo?.src, let q = ids[p] { n.geo?.src = q }
            return n
        }
        let objects = os.map { o -> PageObject in var n = o; n.id = ids[o.id] ?? UID.make(); n.grp = o.grp.flatMap { groups[$0] }; return n }
        return (strokes, objects)
    }
}
