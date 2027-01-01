import Foundation

/// A bar's place on the screen grid, in cells. Counted from the right (r) or bottom (b) edge when it sits in that
/// half of the screen, so it stays put when the screen changes size (rotation, split view).
struct GridRect: Codable, Equatable, Hashable {
    var x: Int, y: Int, w: Int, h: Int
    var r = false, b = false
}

/// Where toolbars and their buttons go: plain arithmetic on cells, no UI.
enum BarPlan {
    // MARK: places

    static func overlap(_ a: GridRect, _ b: GridRect) -> Bool {
        a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
    }
    static func free(_ a: GridRect, cols: Int, rows: Int, taken: [GridRect]) -> Bool {
        a.w >= 1 && a.h >= 1 && a.x >= 0 && a.y >= 0 && a.x + a.w <= cols && a.y + a.h <= rows && !taken.contains { overlap(a, $0) }
    }
    /// The free place closest to where a bar was dragged (nil only when nothing its size is free anywhere).
    static func nearest(_ want: GridRect, cols: Int, rows: Int, taken: [GridRect]) -> GridRect? {
        var best: GridRect?, d = Int.max
        guard want.w <= cols, want.h <= rows else { return nil }
        for y in 0...(rows - want.h) {
            for x in 0...(cols - want.w) {
                let k = (x - want.x) * (x - want.x) + (y - want.y) * (y - want.y)
                guard k < d else { continue }
                var c = want; c.x = x; c.y = y
                if free(c, cols: cols, rows: rows, taken: taken) { best = c; d = k }
            }
        }
        return best
    }
    /// The free place closest to a bar, made smaller (its longer side first) when nothing its size is free.
    static func squeezed(_ a: GridRect, cols: Int, rows: Int, taken: [GridRect]) -> GridRect {
        var w = min(a.w, cols), h = min(a.h, rows)
        while true {
            if let n = nearest(GridRect(x: a.x, y: a.y, w: w, h: h), cols: cols, rows: rows, taken: taken) { return n }
            if w == 1 && h == 1 { return a }
            if w >= h { w -= 1 } else { h -= 1 }
        }
    }
    /// Resizing from one corner: `dw`/`dh` more cells, growing left and up when that corner is on the left or top.
    /// It stops where something is in the way.
    static func resized(_ a: GridRect, dw: Int, dh: Int, left: Bool, up: Bool, cols: Int, rows: Int, taken: [GridRect]) -> GridRect {
        var w = max(1, a.w + dw), h = max(1, a.h + dh)
        func at(_ w: Int, _ h: Int) -> GridRect { GridRect(x: left ? a.x + a.w - w : a.x, y: up ? a.y + a.h - h : a.y, w: w, h: h) }
        while !free(at(w, h), cols: cols, rows: rows, taken: taken) {
            // give back the side that was stretched further
            if w > a.w, w - a.w >= h - a.h || h <= a.h { w -= 1 } else if h > a.h { h -= 1 } else { return a }
        }
        return at(w, h)
    }
    /// A bar made to hold `need` cells by changing its length; it keeps the edge it sits against and grows as far as there's room.
    static func fitted(_ a: GridRect, need: Int, cols: Int, rows: Int, taken: [GridRect]) -> GridRect {
        let vertical = a.h >= a.w, side = max(1, vertical ? a.w : a.h)
        let length = max(1, (max(1, need) + side - 1) / side), now = vertical ? a.h : a.w
        func at(_ l: Int) -> GridRect {
            var n = a
            if vertical { n.h = l; if a.y + a.h / 2 >= rows / 2, a.y + a.h == rows { n.y = a.y + a.h - l } }
            else { n.w = l; if a.x + a.w / 2 >= cols / 2, a.x + a.w == cols { n.x = a.x + a.w - l } }
            return n
        }
        if length <= now { return at(length) }
        for l in stride(from: length, to: now, by: -1) {
            // first away from its edge, then sliding back along its own length
            for back in 0...(l - now) {
                var n = at(l)
                if n.x == a.x && n.y == a.y { if vertical { n.y -= back } else { n.x -= back } } else if back > 0 { continue }
                if free(n, cols: cols, rows: rows, taken: taken) { return n }
            }
        }
        return a
    }
    /// The same rectangle counted from the nearer edges.
    static func anchored(_ a: GridRect, cols: Int, rows: Int) -> GridRect {
        let r = 2 * a.x + a.w >= cols, b = 2 * a.y + a.h > rows
        return GridRect(x: r ? cols - a.x - a.w : a.x, y: b ? rows - a.y - a.h : a.y, w: a.w, h: a.h, r: r, b: b)
    }

    // MARK: buttons

    /// How many cells the presets take in a toolbar. It's the same for every tool (enough for the one with the most,
    /// and one to save in), so picking the highlighter never moves the buttons after it. They only use room the other
    /// buttons don't need.
    static func slots(counts: [Int], others: Int, cells: Int, chosen: Int = 0) -> Int {
        let want = chosen > 0 ? chosen : (counts.max() ?? 0) + 1
        return min(max(1, want), max(1, cells - others))
    }
    /// A toolbar's items, cell by cell ("presets" once per cell it takes).
    static func cells(_ items: [String], slots: Int) -> [String] {
        items.flatMap { $0 == "presets" ? Array(repeating: $0, count: max(1, slots)) : [$0] }
    }
    /// The gap between buttons nearest to a point (in cells from the toolbar's corner), as a position in `items`.
    static func gap(x: Double, y: Double, cols: Int, rows: Int, items: [String], slots: Int) -> Int {
        let list = cells(items, slots: slots), c = max(1, cols)
        let n: Int
        if c == 1 { n = Int(y.rounded()) }
        else { n = min(max(0, Int(y.rounded(.down))), max(0, rows - 1)) * c + min(max(0, Int(x.rounded())), c) }
        // cells → items: a gap inside the presets is before or after them, whichever is nearer
        var at = 0
        let k = min(max(0, n), list.count)
        for (i, it) in items.enumerated() {
            let len = it == "presets" ? max(1, slots) : 1
            if k < at + len { return k - at > len / 2 || (len > 1 && 2 * (k - at) >= len) ? i + 1 : i }
            at += len
        }
        return items.count
    }
    /// The cell where the gap before item `i` is.
    static func cell(before i: Int, items: [String], slots: Int) -> Int {
        items.prefix(i).reduce(0) { $0 + ($1 == "presets" ? max(1, slots) : 1) }
    }
}
