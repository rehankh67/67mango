import Foundation
import CoreGraphics

/// Hit testing and stroke surgery, ported from the prototype (hits, resample, splitBy, pip, isLoop, isScribble).
enum Geo {
    static func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double { max(a, min(b, v)) }

    static func bb(_ s: Stroke) -> [Double] {
        let P = s.pts
        var a = 1e9, c = 1e9, d = -1e9, e = -1e9, i = 0
        while i < P.count { a = min(a, P[i]); c = min(c, P[i + 1]); d = max(d, P[i]); e = max(e, P[i + 1]); i += 3 }
        let h = s.w / 2
        // a graph's numbers and a curve's equation reach past the lines
        if s.kind == "axes" || s.kind == "plot", let l = Shapes.labelBox(s) { return [min(a - h, l[0]), min(c - h, l[1]), max(d + h, l[2]), max(e + h, l[3])] }
        return [a - h, c - h, d + h, e + h]
    }

    /// The box around a loop of x, y pairs.
    static func polyBox(_ P: [Double]) -> [Double] {
        var a = 1e9, c = 1e9, d = -1e9, e = -1e9, i = 0
        while i + 1 < P.count { a = min(a, P[i]); c = min(c, P[i + 1]); d = max(d, P[i]); e = max(e, P[i + 1]); i += 2 }
        return [a, c, d, e]
    }
    static func ptsBox(_ P: [Double]) -> [Double] {
        var a = 1e9, c = 1e9, d = -1e9, e = -1e9, i = 0
        while i < P.count { a = min(a, P[i]); c = min(c, P[i + 1]); d = max(d, P[i]); e = max(e, P[i + 1]); i += 3 }
        return [a, c, d, e]
    }

    static func hits(_ s: Stroke, _ x: Double, _ y: Double, _ r: Double) -> Bool {
        let b = bb(s)
        if x < b[0] - r || x > b[2] + r || y < b[1] - r || y > b[3] + r { return false }
        let P = s.pts, n = P.count / 3, r2 = r * r
        guard n > 0 else { return false }
        func seg(_ i: Int, _ j: Int) -> Bool {
            let ax = P[i * 3], ay = P[i * 3 + 1], dx = P[j * 3] - ax, dy = P[j * 3 + 1] - ay, L = dx * dx + dy * dy
            var t = L > 0 ? ((x - ax) * dx + (y - ay) * dy) / L : 0
            t = clamp(t, 0, 1)
            let qx = ax + t * dx - x, qy = ay + t * dy - y
            return qx * qx + qy * qy < r2
        }
        if n == 1 { return (P[0] - x) * (P[0] - x) + (P[1] - y) * (P[1] - y) < r2 }
        for i in 0..<(n - 1) where P[(i + 1) * 3 + 2] >= 0 { if seg(i, i + 1) { return true } }
        return s.closed == true ? seg(n - 1, 0) : false
    }

    static func resample(_ P: [Double], _ step: Double) -> [Double] {
        guard P.count >= 3 else { return P }
        var out = [P[0], P[1], P[2]], i = 3
        while i < P.count {
            if P[i + 2] < 0 { out += [P[i], P[i + 1], P[i + 2]]; i += 3; continue }
            let x0 = P[i - 3], y0 = P[i - 2], x1 = P[i], y1 = P[i + 1], p0 = P[i - 1] < 0 ? P[i + 2] : P[i - 1]
            let n = max(1, Int(ceil(hypot(x1 - x0, y1 - y0) / step)))
            for j in 1...n { let t = Double(j) / Double(n); out += [x0 + (x1 - x0) * t, y0 + (y1 - y0) * t, p0 + (P[i + 2] - p0) * t] }
            i += 3
        }
        return out
    }

    /// Splits a stroke into the runs inside and outside a region (precision eraser and lasso).
    /// What's left of a stroke after cutting out a circle: the exact edge of the circle on each segment (no
    /// resampling of the rest, so the stroke keeps its shape and point count), pieces shorter than a dot dropped.
    static func cutCircle(_ s: Stroke, _ cx: Double, _ cy: Double, _ R: Double) -> [Stroke] {
        var P = s.pts
        if s.closed == true { P += P.prefix(3) }
        let n = P.count / 3
        let R2 = R * R
        func inside(_ k: Int) -> Bool { let dx = P[k * 3] - cx, dy = P[k * 3 + 1] - cy; return dx * dx + dy * dy < R2 }
        guard n >= 2 else { return n == 1 && inside(0) ? [] : [s] }
        var pieces: [[Double]] = [], run: [Double] = []
        func lerp(_ a: Int, _ t: Double) -> [Double] {
            let b = a + 1, pa = P[a * 3 + 2] < 0 ? P[b * 3 + 2] : P[a * 3 + 2]
            return [P[a * 3] + (P[b * 3] - P[a * 3]) * t, P[a * 3 + 1] + (P[b * 3 + 1] - P[a * 3 + 1]) * t, pa + (P[b * 3 + 2] - pa) * t]
        }
        if !inside(0) { run = Array(P[0..<3]) }
        for k in 0..<(n - 1) {
            // a jump (the pen lifted: the next line of a highlight, an arrowhead): nothing is drawn there, so nothing is cut
            if P[(k + 1) * 3 + 2] < 0 {
                let q = Array(P[(k + 1) * 3..<(k + 1) * 3 + 3])
                if inside(k + 1) { if !run.isEmpty { pieces.append(run); run = [] } }
                else if run.isEmpty { run = [q[0], q[1], k + 2 < n ? max(0, P[(k + 2) * 3 + 2]) : 0.5] }
                else { run += q }
                continue
            }
            // where segment k → k+1 crosses the circle: |a + t·d − c|² = R²
            let ax = P[k * 3] - cx, ay = P[k * 3 + 1] - cy
            let dx = P[(k + 1) * 3] - P[k * 3], dy = P[(k + 1) * 3 + 1] - P[k * 3 + 1]
            let A = dx * dx + dy * dy, B = 2 * (ax * dx + ay * dy), C = ax * ax + ay * ay - R2
            var ts: [Double] = []
            if A > 1e-12 {
                let disc = B * B - 4 * A * C
                if disc > 0 {
                    let q = disc.squareRoot()
                    for t in [(-B - q) / (2 * A), (-B + q) / (2 * A)] where t > 0 && t < 1 { ts.append(t) }
                }
            }
            var inNow = inside(k)
            for t in ts {
                let p = lerp(k, t)
                if inNow { run = p } else { run += p; pieces.append(run); run = [] }
                inNow.toggle()
            }
            if !inside(k + 1) {
                if run.isEmpty { run = lerp(k, 1) } else { run += Array(P[(k + 1) * 3..<(k + 1) * 3 + 3]) }
            } else if !run.isEmpty && ts.isEmpty {
                run = []        // numerically on the edge: drop
            }
        }
        if !run.isEmpty { pieces.append(run) }
        // nothing cut (no point inside, no segment crossing the ring): the same stroke, same id
        let cut = (0..<n).contains(where: inside) || pieces.count != 1 || pieces[0].count != P.count
        if !cut && s.closed != true { return [s] }
        return oneFiled(pieces.compactMap { pts -> Stroke? in
            var len = 0.0, j = 3
            while j + 1 < pts.count { len += hypot(pts[j] - pts[j - 3], pts[j + 1] - pts[j - 2]); j += 3 }
            guard pts.count >= 6, len > max(0.6, s.w * 0.25) else { return nil }
            var x = s; x.id = UID.make(); x.pts = pts; x.closed = false; x.kind = nil; x.geo = nil; x.tl = nil; x.raw = nil; x.orig = nil; x.cm = nil
            return x
        })
    }
    /// A filed highlight that was cut up is still one thing in the index: its longest piece keeps the category.
    static func oneFiled(_ l: [Stroke]) -> [Stroke] {
        guard l.count > 1, l[0].ix != nil else { return l }
        func long(_ s: Stroke) -> Double { let b = ptsBox(s.pts); return hypot(b[2] - b[0], b[3] - b[1]) }
        let sizes = l.map(long), top = sizes.indices.max { sizes[$0] < sizes[$1] } ?? 0
        return l.enumerated().map { k, s in var n = s; if k != top { n.ix = nil }; return n }
    }

    static func splitBy(_ s: Stroke, _ inside: (Double, Double) -> Bool) -> (ins: [Stroke], outs: [Stroke]) {
        var P = s.pts
        if s.closed == true { P += P.prefix(3) }
        P = resample(P, 1.5)
        var ins: [Stroke] = [], outs: [Stroke] = [], run: [Double] = []
        var state: Bool? = nil
        func flush() {
            if run.count >= 6 {
                var n = s; n.id = UID.make(); n.pts = run; n.closed = false; n.kind = nil; n.geo = nil; n.tl = nil; n.raw = nil; n.orig = nil; n.cm = nil
                if state == true { ins.append(n) } else { outs.append(n) }
            }
            run = []
        }
        var j = 0
        while j < P.count {
            let v = inside(P[j], P[j + 1])
            if state != nil && v != state { flush() }
            state = v
            run += [P[j], P[j + 1], run.isEmpty ? max(P[j + 2], 0) : P[j + 2]]
            j += 3
        }
        flush()
        let all = oneFiled(ins + outs)
        return (Array(all.prefix(ins.count)), Array(all.dropFirst(ins.count)))
    }

    static func pip(_ poly: [Double], _ x: Double, _ y: Double) -> Bool {
        guard poly.count >= 6 else { return false }
        var ins = false, i = 0, j = poly.count - 2
        while i < poly.count {
            let xi = poly[i], yi = poly[i + 1], xj = poly[j], yj = poly[j + 1]
            if (yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi { ins.toggle() }
            j = i; i += 2
        }
        return ins
    }

    static func isLoop(_ P: [Double]) -> Bool {
        let n = P.count / 3
        if n < 12 { return false }
        let b = ptsBox(P), w = b[2] - b[0], h = b[3] - b[1]
        if w < 30 || h < 20 { return false }
        var L = 0.0, j = 3
        while j < P.count { L += hypot(P[j] - P[j - 3], P[j + 1] - P[j - 2]); j += 3 }
        let gap = hypot(P[0] - P[P.count - 3], P[1] - P[P.count - 2])
        return gap < max(26, 0.18 * L) && L < 4.2 * (w + h)
    }

    /// A scratch-out: a back-and-forth in any direction — including a zigzag that travels along a word.
    /// Everything is relative to the stroke's own size (handwriting and scribbles come in every size).
    /// Tuned on real data (Tools/scribble-check): 83 scribbles, a page of handwriting that must never count,
    /// and ~48,500 strokes from the user's own notebooks (Dec 16).
    static func isScribble(_ P: [Double], least: Double = 10) -> Bool {
        guard let s = scribbleShape(P, least: least) else { return false }
        return !s.loopy
    }

    /// The shape half of a scratch-out test. `legs`: back-and-forth reversals; `loopy`: few legs that cross
    /// themselves a lot (cursive e, l, o loops look like this too), so `scribbleErase` only takes it on clear overlap.
    struct ScribbleShape { var legs: Int; var loopy: Bool; var selfCross: Int }
    /// `least`: the smallest scratch-out, in page units (a whiteboard's units are many times bigger on screen).
    static func scribbleShape(_ P: [Double], least: Double = 10) -> ScribbleShape? {
        let n = P.count / 3
        if n < 8 { return nil }
        let b = ptsBox(P), wd = b[2] - b[0], ht = b[3] - b[1], big = max(wd, ht), diag = hypot(wd, ht)
        if big < least { return nil }
        let step = max(0.05 * least, diag / 80)
        let R = resample(P, step)
        let m = R.count / 3
        guard m >= 8 else { return nil }
        var L = 0.0
        for k in 1..<m { L += hypot(R[k * 3] - R[k * 3 - 3], R[k * 3 + 1] - R[k * 3 - 2]) }
        guard L > 1.4 * big else { return nil }
        // back-and-forth along the main axis AND across it (a zigzag travelling along a word swings across it)
        var mx = 0.0, my = 0.0
        for k in 0..<m { mx += R[k * 3]; my += R[k * 3 + 1] }
        mx /= Double(m); my /= Double(m)
        var sxx = 0.0, syy = 0.0, sxy = 0.0
        for k in 0..<m { let dx = R[k * 3] - mx, dy = R[k * 3 + 1] - my; sxx += dx * dx; syy += dy * dy; sxy += dx * dy }
        let th = 0.5 * atan2(2 * sxy, sxx - syy)
        func reversals(_ ux: Double, _ uy: Double) -> Int {
            let pr = (0..<m).map { R[$0 * 3] * ux + R[$0 * 3 + 1] * uy }
            let span = (pr.max() ?? 0) - (pr.min() ?? 0)
            guard span >= 0.15 * big else { return 0 }
            let h = span * 0.35
            var dir = 0.0, ext = pr[0], count = 0
            for v in pr.dropFirst() {
                if dir == 0 { if abs(v - ext) > h { dir = v > ext ? 1 : -1; ext = v } else if abs(v - pr[0]) > abs(ext - pr[0]) { ext = v }; continue }
                if (v - ext) * dir > 0 { ext = v }
                else if abs(v - ext) > h { count += 1; dir = -dir; ext = v }
            }
            return count
        }
        let rv = max(reversals(cos(th), sin(th)), reversals(-sin(th), cos(th)))
        guard rv >= 3 || (rv >= 2 && L > 4 * big) else { return nil }
        // loopy (cursive: e, l, o loops crossing themselves) with only a few turns: maybe writing, maybe a scratch-out
        var sc = 0
        if rv <= 4 {
            var i = 0
            while i + 2 < m {
                let ax = R[i * 3], ay = R[i * 3 + 1], bx = R[min(i + 2, m - 1) * 3], by = R[min(i + 2, m - 1) * 3 + 1]
                var j = i + 4
                while j + 2 < m {
                    if segCross(ax, ay, bx, by, R[j * 3], R[j * 3 + 1], R[min(j + 2, m - 1) * 3], R[min(j + 2, m - 1) * 3 + 1]) { sc += 1 }
                    j += 2
                }
                i += 2
            }
        }
        return ScribbleShape(legs: rv, loopy: rv <= 4 && Double(sc) >= 1.2 * Double(max(rv, 1)), selfCross: sc)
    }

    /// Crossings of the scratch-out with this ink at a real angle (30°+). Going over your own line again to
    /// darken it crosses it often but at shallow angles; a scratch-out cuts across.
    static func steepCrossings(_ P: [Double], over strokes: [Stroke]) -> Int {
        let n = P.count / 3
        guard n >= 2 else { return 0 }
        let sinMin = sin(30 * Double.pi / 180)
        var count = 0
        for s in strokes {
            let q = bb(s), Q = s.pts, m = Q.count / 3
            guard m >= 2 else { continue }
            var i = 0
            while i + 2 < n {
                let ax = P[i * 3], ay = P[i * 3 + 1], j2 = min(i + 2, n - 1), bx = P[j2 * 3], by = P[j2 * 3 + 1]
                i += 2
                if max(ax, bx) < q[0] || min(ax, bx) > q[2] || max(ay, by) < q[1] || min(ay, by) > q[3] { continue }
                let ux = bx - ax, uy = by - ay, lu = hypot(ux, uy)
                guard lu > 1e-9 else { continue }
                for j in 0..<(m - 1) where segCross(ax, ay, bx, by, Q[j * 3], Q[j * 3 + 1], Q[j * 3 + 3], Q[j * 3 + 4]) {
                    let vx = Q[j * 3 + 3] - Q[j * 3], vy = Q[j * 3 + 4] - Q[j * 3 + 1], lv = hypot(vx, vy)
                    if lv > 1e-9 && abs(ux * vy - uy * vx) / (lu * lv) >= sinMin { count += 1 }
                }
            }
        }
        return count
    }

    /// The highlighter's centre line without the Pencil's jitter. Holding still or wiggling a little sends tiny
    /// back-and-forth points: a flat tip squared its end along the last tiny step (the end spun around), sharp
    /// little corners became spikes and gaps, and a round tip got lumpy. Points closer than a fraction of the
    /// width to the last one kept are dropped; the end keeps the direction of the last real movement.
    static func cleanHL(_ P: [Double], w: Double) -> [Double] {
        let n = P.count / 3
        guard n >= 3 else { return P }
        let step = max(1.0, 0.3 * w)
        var out = [P[0], P[1], P[2]]
        for i in 1..<n {
            let lx = out[out.count - 3], ly = out[out.count - 2]
            if hypot(P[i * 3] - lx, P[i * 3 + 1] - ly) >= step { out += [P[i * 3], P[i * 3 + 1], P[i * 3 + 2]] }
        }
        let fx = P[(n - 1) * 3], fy = P[(n - 1) * 3 + 1], m = out.count / 3
        let lx = out[out.count - 3], ly = out[out.count - 2]
        if hypot(fx - lx, fy - ly) >= 0.5 * step || m < 2 {
            if fx != lx || fy != ly { out += [fx, fy, P[(n - 1) * 3 + 2]] }
        } else {
            // the last bit was jitter: run on in the direction it was already going, as far as the pen got
            let px = out[out.count - 6], py = out[out.count - 5], dx = lx - px, dy = ly - py, L = hypot(dx, dy)
            if L > 1e-9 {
                let t = max(0, ((fx - lx) * dx + (fy - ly) * dy) / L)
                out[out.count - 3] = lx + dx / L * t; out[out.count - 2] = ly + dy / L * t
            }
        }
        return out
    }

    static func pathLength(_ P: [Double]) -> Double {
        var L = 0.0, i = 3
        while i + 1 < P.count { L += hypot(P[i] - P[i - 3], P[i + 1] - P[i - 2]); i += 3 }
        return L
    }

    /// Going over one stroke again (to darken or fix it): a single stroke underneath, about as long,
    /// that the new line follows nearly all the way. Never a scratch-out.
    static func isRetrace(_ P: [Double], over strokes: [Stroke]) -> Bool {
        guard strokes.count == 1, let u = strokes.first else { return false }
        let lp = pathLength(P), lu = pathLength(u.pts)
        guard lu >= 0.6 * lp else { return false }
        let r = max(2.5, 0.12 * scribbleScale(P)), r2 = r * r, n = P.count / 3
        guard n >= 2 else { return false }
        var near = 0, tot = 0, k = 0
        while k + 1 < u.pts.count {
            let x = u.pts[k], y = u.pts[k + 1]
            tot += 1
            for i in 0..<(n - 1) {
                let ax = P[i * 3], ay = P[i * 3 + 1], vx = P[i * 3 + 3] - ax, vy = P[i * 3 + 4] - ay
                let L = max(vx * vx + vy * vy, 1e-9), t = clamp(((x - ax) * vx + (y - ay) * vy) / L, 0, 1)
                let dx = ax + vx * t - x, dy = ay + vy * t - y
                if dx * dx + dy * dy < r2 { near += 1; break }
            }
            k += 3
        }
        return tot > 0 && Double(near) >= 0.8 * Double(tot)
    }
    static func segCross(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ cx: Double, _ cy: Double, _ dx: Double, _ dy: Double) -> Bool {
        let d = (bx - ax) * (dy - cy) - (by - ay) * (dx - cx)
        if abs(d) < 1e-12 { return false }
        let t = ((cx - ax) * (dy - cy) - (cy - ay) * (dx - cx)) / d
        let u = ((cx - ax) * (by - ay) - (cy - ay) * (bx - ax)) / d
        return t >= 0 && t <= 1 && u >= 0 && u <= 1
    }
    /// The scribble's own scale: its short side. Distances below are fractions of it, so tiny and huge writing behave the same.
    static func scribbleScale(_ P: [Double]) -> Double { let b = ptsBox(P); return max(1, min(b[2] - b[0], b[3] - b[1])) }

    /// How many times the scratch-out's line crosses this ink. Scribbling over a word crosses it again and again;
    /// a letter written next to other letters hardly ever crosses them.
    static func crossings(_ P: [Double], over strokes: [Stroke]) -> Int {
        let n = P.count / 3
        guard n >= 2 else { return 0 }
        var count = 0
        for s in strokes {
            let q = bb(s), Q = s.pts, m = Q.count / 3
            guard m >= 2 else { continue }
            var i = 0
            while i + 2 < n {
                let ax = P[i * 3], ay = P[i * 3 + 1], j2 = min(i + 2, n - 1), bx = P[j2 * 3], by = P[j2 * 3 + 1]
                i += 2
                if max(ax, bx) < q[0] || min(ax, bx) > q[2] || max(ay, by) < q[1] || min(ay, by) > q[3] { continue }
                for j in 0..<(m - 1) where segCross(ax, ay, bx, by, Q[j * 3], Q[j * 3 + 1], Q[j * 3 + 3], Q[j * 3 + 4]) { count += 1 }
            }
        }
        return count
    }

    /// How much of a scratch-out lies on the ink it would erase (0…1). Handwriting is written on empty paper,
    /// a scratch-out is drawn on top of ink — so this tells a fast "m" or "w" from a real scribble.
    static func coverage(_ P: [Double], over strokes: [Stroke]) -> Double {
        let n = P.count / 3
        guard n > 0, !strokes.isEmpty else { return 0 }
        let rad = min(10, 0.3 * scribbleScale(P))
        var on = 0
        for k in 0..<n {
            let x = P[k * 3], y = P[k * 3 + 1]
            // distance to the ink's line (not just its sample points)
            if strokes.contains(where: { hits($0, x, y, rad + $0.w / 2) }) { on += 1 }
        }
        return Double(on) / Double(n)
    }

    /// True when the scratch-out takes this stroke whole (not just a cut piece of it).
    static func scribbleWhole(_ s: Stroke, _ P: [Double]) -> Bool {
        let r = scribbleCut([s], P)
        return r.remove.contains(s.id) && r.add.isEmpty
    }

    /// What a scratch-out removes: anything mostly inside its outline goes whole (touched or not — the bits
    /// between zigzag legs too); a long stroke that's only partly under it loses just the covered part.
    static func scribbleCut(_ strokes: [Stroke], _ P: [Double]) -> (remove: Set<String>, add: [Stroke]) {
        let n = P.count / 3
        guard n >= 3 else { return ([], []) }
        let hull = convexHull((0..<n).map { (P[$0 * 3], P[$0 * 3 + 1]) })
        guard hull.count >= 3 else { return ([], []) }
        let sb = ptsBox(P), sz = scribbleScale(P), pad = min(4, 0.08 * sz), touch = min(8, 0.25 * sz)
        func inside(_ x: Double, _ y: Double) -> Bool {
            var c = false, j = hull.count - 1
            for i in 0..<hull.count {
                let (xi, yi) = hull[i], (xj, yj) = hull[j]
                if (yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / ((yj - yi) == 0 ? 1e-9 : (yj - yi)) + xi { c.toggle() }
                j = i
            }
            if c { return true }
            for i in 0..<hull.count {
                let a = hull[i], b = hull[(i + 1) % hull.count], vx = b.0 - a.0, vy = b.1 - a.1
                let L = max(vx * vx + vy * vy, 1e-9), t = clamp(((x - a.0) * vx + (y - a.1) * vy) / L, 0, 1)
                if hypot(a.0 + vx * t - x, a.1 + vy * t - y) < pad { return true }
            }
            return false
        }
        func near(_ px: Double, _ py: Double, _ r2: Double) -> Bool {
            var j = 0
            while j + 5 < P.count {
                let ax = P[j], ay = P[j + 1], vx = P[j + 3] - ax, vy = P[j + 4] - ay
                let L = max(vx * vx + vy * vy, 1e-9), t = clamp(((px - ax) * vx + (py - ay) * vy) / L, 0, 1)
                let dx = ax + vx * t - px, dy = ay + vy * t - py
                if dx * dx + dy * dy < r2 { return true }
                j += 3
            }
            return false
        }
        var remove = Set<String>(), add: [Stroke] = []
        for s in strokes {
            let b = bb(s)
            if b[2] < sb[0] - pad || b[0] > sb[2] + pad || b[3] < sb[1] - pad || b[1] > sb[3] + pad { continue }
            let Q = s.pts
            var touched = false, inB = 0, m = 0, j = 0
            let rr = touch + s.w / 2, r2 = rr * rr
            func visit(_ x: Double, _ y: Double) {
                m += 1
                if inside(x, y) { inB += 1; if !touched && near(x, y, r2) { touched = true } }
            }
            while j + 2 < Q.count {
                if Q[j + 2] >= 0 {
                    visit(Q[j], Q[j + 1])
                    // a fast stroke has few points far apart: count along the line between them too,
                    // or a letter whose points all fall just outside the scribble would survive it
                    if j + 5 < Q.count, Q[j + 5] >= 0 {
                        let dx = Q[j + 3] - Q[j], dy = Q[j + 4] - Q[j + 1], d = (dx * dx + dy * dy).squareRoot()
                        if d > 4 { let k = min(40, Int(d / 3)); for t in 1..<max(k, 2) { let f = Double(t) / Double(max(k, 2)); visit(Q[j] + dx * f, Q[j + 1] + dy * f) } }
                    }
                }
                j += 3
            }
            guard m > 0, inB > 0 else { continue }
            let f = Double(inB) / Double(m)
            if f >= 0.6 || (touched && f >= 0.45) { remove.insert(s.id); continue }
            // scribbling across a word or a letter takes the whole stroke, not a block out of it.
            // Only ink much bigger than the scribble (a long line, a big diagram edge) gets trimmed.
            let span = max(b[2] - b[0], b[3] - b[1])
            if touched && (span < 3.5 * max(sz, max(sb[2] - sb[0], sb[3] - sb[1])) || s.kind != nil || s.shape == true) { remove.insert(s.id); continue }
            // partly under it: cut away the covered part of freehand ink
            if touched, s.kind == nil, s.shape != true {
                let parts = splitBy(s, inside).outs
                remove.insert(s.id); add += parts
            }
        }
        return (remove, add)
    }

    static func convexHull(_ pts: [(Double, Double)]) -> [(Double, Double)] {
        let p = pts.sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        guard p.count > 2 else { return p }
        func cross(_ o: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double { (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0) }
        var lo: [(Double, Double)] = [], hi: [(Double, Double)] = []
        for q in p { while lo.count >= 2 && cross(lo[lo.count - 2], lo[lo.count - 1], q) <= 0 { lo.removeLast() }; lo.append(q) }
        for q in p.reversed() { while hi.count >= 2 && cross(hi[hi.count - 2], hi[hi.count - 1], q) <= 0 { hi.removeLast() }; hi.append(q) }
        return Array(lo.dropLast() + hi.dropLast())
    }

    static func bounds(_ ss: [Stroke], _ ims: [PageObject]) -> [Double] {
        var b = [1e9, 1e9, -1e9, -1e9]
        for s in ss { let q = bb(s); b = [min(b[0], q[0]), min(b[1], q[1]), max(b[2], q[2]), max(b[3], q[3])] }
        for m in ims { b = [min(b[0], m.x), min(b[1], m.y), max(b[2], m.x + m.w), max(b[3], m.y + m.h)] }
        return b
    }

    /// Moves/scales strokes and objects. `scaleWidth` follows the "Scale line width" setting.
    static func xf(_ s: Stroke, _ f: (Double, Double) -> (Double, Double), sc: Double, scaleWidth: Bool) -> Stroke {
        var n = s
        var i = 0
        while i < n.pts.count { let r = f(n.pts[i], n.pts[i + 1]); n.pts[i] = r.0; n.pts[i + 1] = r.1; i += 3 }
        if scaleWidth { n.w = s.w * sc }
        if let k = s.kind, let g = s.geo { n.geo = Shapes.xf(k, g, f, sc) }
        if var r = s.raw { var j = 0; while j < r.count { let q = f(r[j], r[j + 1]); r[j] = q.0; r[j + 1] = q.1; j += 3 }; n.raw = r }
        Graphite.forget(n.id)
        return n
    }
    static func xf(_ o: PageObject, _ f: (Double, Double) -> (Double, Double), sc: Double) -> PageObject {
        var n = o
        let r = f(o.x, o.y); n.x = r.0; n.y = r.1; n.w = o.w * sc; n.h = o.h * sc
        if let s = o.size { n.size = s * sc }
        if let p = o.pad { n.pad = p * sc }
        return n
    }

    /// Pen finishing: smooth shaky lines (moving average, ends kept) and taper the ends (pressure ramps).
    static func finishPen(_ P: [Double], smooth: Double, taper: Bool) -> [Double] {
        let n = P.count / 3
        guard n >= 4 else { return P }
        var o = P
        let passes = Int((max(0, min(1, smooth)) * 4).rounded())
        for _ in 0..<passes {
            var q = o
            for i in 1..<(n - 1) {
                q[i * 3] = (o[(i - 1) * 3] + 2 * o[i * 3] + o[(i + 1) * 3]) / 4
                q[i * 3 + 1] = (o[(i - 1) * 3 + 1] + 2 * o[i * 3 + 1] + o[(i + 1) * 3 + 1]) / 4
            }
            o = q
        }
        if taper {
            let m = min(8, n / 3)
            if m >= 2 {
                for j in 0..<m {
                    let f = 0.25 + 0.75 * Double(j) / Double(m)
                    if o[j * 3 + 2] >= 0 { o[j * 3 + 2] *= f }
                    let e = (n - 1 - j) * 3 + 2
                    if o[e] >= 0 { o[e] *= f }
                }
            }
        }
        return o
    }
}
