import UIKit
import ImageIO

/// Paper and ink drawing, ported from the prototype's canvas code (paper, drawStroke, drawPencil, drawInk).
/// All drawing happens in page units (800 wide); `k` is device pixels per page unit, used for hairlines.
enum Paper {
    static let ENG = (g: 800.0 / 8.5 / 5.0, L: 94.1, R: 753.0, top: 66.0)

    static func grid(_ p: String) -> (gx: Double, gy: Double, ox: Double, oy: Double)? {
        if p == "eng" { return (ENG.g, ENG.g, ENG.L, ENG.top) }
        if p == "grid" || p == "dots" { return (32, 32, 0, 0) }
        return nil
    }

    static func draw(_ type: String, ctx: CGContext, H: CGFloat, k: CGFloat, template: UIImage? = nil) {
        let W = Ink.PW
        ctx.saveGState()
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        if type.hasPrefix("tpl:"), let template {
            template.draw(in: CGRect(x: 0, y: 0, width: W, height: H))
            ctx.restoreGState(); return
        }
        let G: CGFloat = 32
        func stroke(_ color: UIColor, _ lw: CGFloat, _ build: () -> Void) {
            ctx.beginPath(); build(); ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(lw); ctx.strokePath()
        }
        switch type {
        case "eng":
            let g = CGFloat(ENG.g), L = CGFloat(ENG.L), R = CGFloat(ENG.R), top = CGFloat(ENG.top)
            ctx.setFillColor(UIColor(hex: "#fdfcf2").cgColor); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
            let minor = max(0.6, 0.45 / k)
            stroke(UIColor(red: 150/255, green: 185/255, blue: 125/255, alpha: 0.11), minor) {
                var x = L; while x <= R + 0.1 { ctx.move(to: CGPoint(x: x, y: top)); ctx.addLine(to: CGPoint(x: x, y: H)); x += g }
                var y = top; while y <= H { ctx.move(to: CGPoint(x: L, y: y)); ctx.addLine(to: CGPoint(x: R, y: y)); y += g }
            }
            stroke(UIColor(red: 130/255, green: 175/255, blue: 110/255, alpha: 0.3), minor) {
                var x = L; while x <= R + 0.1 { ctx.move(to: CGPoint(x: x, y: top)); ctx.addLine(to: CGPoint(x: x, y: H)); x += g * 5 }
                var y = top; while y <= H { ctx.move(to: CGPoint(x: L, y: y)); ctx.addLine(to: CGPoint(x: R, y: y)); y += g * 5 }
            }
            stroke(UIColor(hex: "#8cc68a"), max(1.4, 0.8 / k)) {
                ctx.move(to: CGPoint(x: 0, y: top)); ctx.addLine(to: CGPoint(x: W, y: top))
                ctx.move(to: CGPoint(x: L, y: 0)); ctx.addLine(to: CGPoint(x: L, y: H))
                ctx.move(to: CGPoint(x: R, y: 0)); ctx.addLine(to: CGPoint(x: R, y: H))
                for x in [319.0, 530.0] { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: top)) }
            }
        case "lined":
            let lw = max(0.9, 0.7 / k)
            stroke(UIColor(hex: "#cfdaf0"), lw) { var y: CGFloat = 112; while y < H - 20 { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += G } }
            stroke(UIColor(hex: "#f1b9b4"), lw) { ctx.move(to: CGPoint(x: 84, y: 0)); ctx.addLine(to: CGPoint(x: 84, y: H)) }
        case "grid":
            stroke(UIColor(hex: "#e0e4eb"), max(0.9, 0.7 / k)) {
                var x = G; while x < W { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: H)); x += G }
                var y = G; while y < H { ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)); y += G }
            }
        case "dots":
            ctx.setFillColor(UIColor(hex: "#c3c8d0").cgColor)
            let dr = max(1.6, 1 / k)
            var x = G
            while x < W { var y = G; while y < H { ctx.addEllipse(in: CGRect(x: x - dr, y: y - dr, width: dr * 2, height: dr * 2)); y += G }; x += G }
            ctx.fillPath()
        default: break
        }
        ctx.restoreGState()
    }
}

enum StrokeDraw {
    static let HLA: CGFloat = 0.38
    static func pw(_ s: Stroke, _ p: Double) -> CGFloat { CGFloat(s.w * (0.35 + 0.9 * p)) }
    static func avgP(_ s: Stroke) -> Double {
        var a = 0.0, n = 0.0, i = 2
        while i < s.pts.count { if s.pts[i] >= 0 { a += s.pts[i]; n += 1 }; i += 3 }
        return n > 0 ? a / n : 0.5
    }

    static func trace(_ s: Stroke, _ path: CGMutablePath) {
        let P = s.pts, n = P.count / 3
        guard n > 0 else { return }
        path.move(to: CGPoint(x: P[0], y: P[1]))
        if n == 1 { path.addLine(to: CGPoint(x: P[0] + 0.01, y: P[1])); return }
        if s.shape == true {
            for i in 1..<n { let pt = CGPoint(x: P[i * 3], y: P[i * 3 + 1]); if P[i * 3 + 2] < 0 { path.move(to: pt) } else { path.addLine(to: pt) } }
            if s.closed == true { path.closeSubpath() }
            return
        }
        if n > 2 { for i in 1..<(n - 1) { path.addQuadCurve(to: CGPoint(x: (P[i * 3] + P[i * 3 + 3]) / 2, y: (P[i * 3 + 1] + P[i * 3 + 4]) / 2), control: CGPoint(x: P[i * 3], y: P[i * 3 + 1])) } }
        path.addLine(to: CGPoint(x: P[(n - 1) * 3], y: P[(n - 1) * 3 + 1]))
    }

    /// Draws one stroke (not highlighters' shared layer; see `drawInk`).
    static func draw(_ s: Stroke, ctx: CGContext, k: CGFloat) {
        let P = s.pts, n = P.count / 3
        guard n > 0 else { return }
        if s.tool == "pencil" { Graphite.draw(s, ctx: ctx); return }
        let col = UIColor(hex: s.color).cgColor
        ctx.saveGState()
        ctx.setStrokeColor(col); ctx.setFillColor(col)
        ctx.setLineJoin(.round); ctx.setLineCap(.round)
        if s.tool == "hl" {
            if s.cap == "flat" { ctx.setLineCap(.butt); ctx.setLineJoin(.miter) }
            ctx.setLineWidth(CGFloat(s.w))
            let p = CGMutablePath(); trace(s, p); ctx.addPath(p); ctx.strokePath()
        } else if s.shape == true || (s.dash != nil && s.dash != "solid") {
            let lw = pw(s, avgP(s)); ctx.setLineWidth(lw)
            if s.dash == "dash" { ctx.setLineDash(phase: 0, lengths: [lw * 3, lw * 2.4]) }
            else if s.dash == "dot" { ctx.setLineDash(phase: 0, lengths: [0.001, lw * 2.2]) }
            ShapeDraw.underlay(s, ctx: ctx)
            let p = CGMutablePath(); trace(s, p); ctx.addPath(p); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ShapeDraw.overlay(s, ctx: ctx)
        } else if n < 3 {
            let r = pw(s, P[2]) / 2
            ctx.fillEllipse(in: CGRect(x: P[0] - r, y: P[1] - r, width: r * 2, height: r * 2))
            if n == 2 { ctx.setLineWidth(pw(s, P[5])); ctx.move(to: CGPoint(x: P[0], y: P[1])); ctx.addLine(to: CGPoint(x: P[3], y: P[4])); ctx.strokePath() }
        } else {
            var px = P[0], py = P[1]
            for i in 1..<(n - 1) {
                let mx = (P[i * 3] + P[i * 3 + 3]) / 2, my = (P[i * 3 + 1] + P[i * 3 + 4]) / 2
                ctx.setLineWidth(pw(s, P[i * 3 + 2]))
                ctx.move(to: CGPoint(x: px, y: py))
                ctx.addQuadCurve(to: CGPoint(x: mx, y: my), control: CGPoint(x: P[i * 3], y: P[i * 3 + 1]))
                ctx.strokePath()
                px = mx; py = my
            }
            let L = (n - 1) * 3
            ctx.setLineWidth(pw(s, P[L + 2])); ctx.move(to: CGPoint(x: px, y: py)); ctx.addLine(to: CGPoint(x: P[L], y: P[L + 1])); ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Highlighters share one translucent layer so overlaps never get darker; everything else on top.
    static func drawInk(_ strokes: [Stroke], ctx: CGContext, k: CGFloat, clip: CGRect? = nil) {
        let vis = clip.map { c in strokes.filter { $0.bounds.intersects(c) } } ?? strokes
        let hs = vis.filter { $0.tool == "hl" }
        if !hs.isEmpty {
            ctx.saveGState(); ctx.setAlpha(HLA); ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            for s in hs { draw(s, ctx: ctx, k: k) }
            ctx.endTransparencyLayer(); ctx.restoreGState()
        }
        for s in vis where s.tool != "hl" { draw(s, ctx: ctx, k: k) }
    }
}

/// The graphite pencil: a faint core line plus seeded grain streaks, with tilt shading.
enum Graphite {
    struct Grade { let c: String; let a: CGFloat; let d: Double }
    static let grades: [String: Grade] = ["2H": Grade(c: "#77797f", a: 0.5, d: 0.5), "HB": Grade(c: "#55575c", a: 0.62, d: 0.62), "2B": Grade(c: "#3b3c40", a: 0.74, d: 0.72), "4B": Grade(c: "#2a2b2e", a: 0.82, d: 0.8), "6B": Grade(c: "#1b1b1d", a: 0.9, d: 0.88), "8B": Grade(c: "#111112", a: 0.95, d: 0.94)]
    static let order = ["2H", "HB", "2B", "4B", "6B", "8B"]

    final class Built { var n = 0; let core = CGMutablePath(); let grain = CGMutablePath(); var rnd: UInt32; var carry = 0.0; var tsum = 0.0; var tn = 0.0; init(_ seed: UInt32) { rnd = seed } }
    private static var cache: [String: Built] = [:]
    private static let lock = NSLock()

    static func h2(_ x0: Double, _ y0: Double) -> Double {
        let x = x0.isFinite ? max(-1e9, min(1e9, x0)) : 0, y = y0.isFinite ? max(-1e9, min(1e9, y0)) : 0
        let xi = UInt32(bitPattern: Int32(truncatingIfNeeded: Int(x.rounded(.towardZero))))
        let yi = UInt32(bitPattern: Int32(truncatingIfNeeded: Int(y.rounded(.towardZero))))
        var n = (xi &* 374761393) &+ (yi &* 668265263)
        n = (n ^ (n >> 13)) &* 1274126177
        return Double(n ^ (n >> 16)) / 4294967295
    }
    static func rand(_ b: Built) -> Double {
        b.rnd = b.rnd &+ 0x6D2B79F5
        let a = b.rnd
        var t = (a ^ (a >> 15)) &* (1 | a)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4294967296
    }

    /// Paths for drawing, copied under the lock: tiles draw on several threads at once, and the shared
    /// paths may be growing on another thread while a tile draws.
    static func snapshot(_ s: Stroke) -> (core: CGPath, grain: CGPath, tilt: Double) {
        lock.lock(); defer { lock.unlock() }
        let b = buildLocked(s)
        return (b.core.copy() ?? CGMutablePath(), b.grain.copy() ?? CGMutablePath(), b.tn > 0 ? b.tsum / b.tn : 0)
    }
    static func build(_ s: Stroke) -> Built { lock.lock(); defer { lock.unlock() }; return buildLocked(s) }
    private static func buildLocked(_ s: Stroke) -> Built {
        let P = s.pts, n = P.count / 3
        var c = cache[s.id]
        if c == nil || c!.n > n {
            if cache.count > 600 { for k in Array(cache.keys.prefix(300)) { cache[k] = nil } }   // keep memory bounded
            c = Built(UInt32(truncatingIfNeeded: s.seed ?? 7)); cache[s.id] = c
        }
        let b = c!
        if n == 0 || b.n >= n { return b }
        let G = grades[s.grade ?? "HB"] ?? grades["HB"]!
        let blunt = s.tip == "blunt", step = max(0.22, s.w * 0.16), gk = blunt ? 1.5 : 2.1, tl = s.tl
        func emit(_ x: Double, _ y: Double, _ tx: Double, _ ty: Double, _ p: Double, _ alt: Double?) {
            let tilt = alt == nil ? 0 : max(0, min(1, 1 - alt! / (Double.pi / 2)))
            b.tsum += tilt; b.tn += 1
            let r = s.w * (blunt ? 0.75 : 0.5) * (0.7 + 0.5 * p) * (1 + tilt * 2.6)
            let dens = G.d * (0.5 + 0.5 * p) * (1 - tilt * 0.4)
            guard r.isFinite, x.isFinite, y.isFinite else { return }
            let cnt = min(400, Int(ceil(min(r, 1000) * 3.4)) + 2), nx = -ty, ny = tx
            for _ in 0..<cnt {
                let u = (rand(b) + rand(b) - 1) * r, v = (rand(b) - 0.5) * step * 1.6
                let px = x + nx * u + tx * v, py = y + ny * u + ty * v, edge = 1 - abs(u) / (r + 1e-6)
                if h2(px * gk, py * gk) < dens * (0.5 + 0.5 * edge) && rand(b) < 0.92 {
                    let L = (blunt ? 0.9 : 0.7) + rand(b) * 0.9, ja = (rand(b) - 0.5) * 0.5
                    let cx = tx * cos(ja) - ty * sin(ja), cy = tx * sin(ja) + ty * cos(ja)
                    b.grain.move(to: CGPoint(x: px - cx * L / 2, y: py - cy * L / 2))
                    b.grain.addLine(to: CGPoint(x: px + cx * L / 2, y: py + cy * L / 2))
                }
            }
        }
        if b.n == 0 {
            b.core.move(to: CGPoint(x: P[0], y: P[1]))
            if n == 1 { emit(P[0], P[1], 1, 0, P[2], tl?.first); b.n = 1; return b }
        }
        for j in max(1, b.n)..<n {
            let ax = P[j * 3 - 3], ay = P[j * 3 - 2], bx = P[j * 3], by = P[j * 3 + 1]
            if P[j * 3 + 2] < 0 { b.core.move(to: CGPoint(x: bx, y: by)); continue }
            if P[j * 3 - 1] < 0 { continue }
            b.core.addLine(to: CGPoint(x: bx, y: by))
            let dx = bx - ax, dy = by - ay, L = hypot(dx, dy)
            if L < 1e-6 || !L.isFinite || L > 3000 { continue }
            let tx = dx / L, ty = dy / L
            var d = b.carry
            while d < L {
                let f = d / L, p = P[j * 3 - 1] + (P[j * 3 + 2] - P[j * 3 - 1]) * f
                var alt: Double? = nil
                if let tl, tl.count > j { let a0 = tl[j - 1], a1 = tl[j]; alt = a0 + (a1 - a0) * f }
                emit(ax + dx * f, ay + dy * f, tx, ty, p, alt)
                d += step
            }
            b.carry = d - L
        }
        b.n = n
        return b
    }

    static func draw(_ s: Stroke, ctx: CGContext) {
        let G = grades[s.grade ?? "HB"] ?? grades["HB"]!
        let c = snapshot(s), tilt = c.tilt, blunt = s.tip == "blunt"
        let col = UIColor(hex: s.color.isEmpty ? G.c : s.color).cgColor
        ctx.saveGState()
        ctx.setStrokeColor(col); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.setAlpha(G.a * CGFloat(0.3 - tilt * 0.18))
        ctx.setLineWidth(CGFloat(s.w * (blunt ? 0.85 : 0.6) * (1 + tilt * 1.8)))
        ctx.addPath(c.core); ctx.strokePath()
        ctx.setAlpha(G.a)
        ctx.setLineWidth(blunt ? 0.62 : 0.46)
        ctx.addPath(c.grain); ctx.strokePath()
        ctx.restoreGState()
    }
    static func forget(_ id: String) { lock.lock(); cache[id] = nil; lock.unlock() }
}

/// Typed text and images on a page.
enum ObjectDraw {
    static func font(_ size: Double) -> UIFont { UIFont.systemFont(ofSize: CGFloat(size)) }
    static func draw(_ objs: [PageObject], pkg: URL, ctx: CGContext) {
        UIGraphicsPushContext(ctx)
        for m in objs {
            let r = CGRect(x: m.x, y: m.y, width: m.w, height: m.h)
            if m.kind == "text" {
                let ps = NSMutableParagraphStyle(); ps.lineHeightMultiple = 1.1
                let a: [NSAttributedString.Key: Any] = [.font: font(m.size ?? 18), .foregroundColor: UIColor(hex: m.color ?? "#1d1d1f"), .paragraphStyle: ps]
                (m.text ?? "").draw(with: CGRect(x: m.x, y: m.y, width: m.w, height: 10000), options: [.usesLineFragmentOrigin], attributes: a, context: nil)
            } else if let b = m.blob, let img = ImageCache.get(pkg, b) {
                img.draw(in: r)
            } else {
                ctx.setFillColor(UIColor.black.withAlphaComponent(0.05).cgColor); ctx.fill(r)
            }
        }
        UIGraphicsPopContext()
    }
    static func textHeight(_ m: PageObject) -> Double {
        let a: [NSAttributedString.Key: Any] = [.font: font(m.size ?? 18)]
        return Double((m.text ?? " ").boundingRect(with: CGSize(width: m.w, height: 10000), options: [.usesLineFragmentOrigin], attributes: a, context: nil).height) + 4
    }
}

enum ImageCache {
    private static var c: [String: UIImage] = [:]
    private static let lock = NSLock()
    private static var order: [String] = []
    /// Decoded pictures, downsized to at most 2400 px and capped in number so photos can't exhaust memory.
    static func get(_ pkg: URL, _ name: String) -> UIImage? {
        let key = pkg.path + "/" + name
        lock.lock(); if let i = c[key] { lock.unlock(); return i }; lock.unlock()
        let u = pkg.appendingPathComponent("images").appendingPathComponent(name)
        guard let i = downsample(u, max: 2400) else { return nil }
        lock.lock()
        if c[key] == nil { order.append(key) }
        c[key] = i
        while order.count > 40 { c[order.removeFirst()] = nil }
        lock.unlock()
        return i
    }
    static func downsample(_ u: URL, max px: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: px]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Whole-page rendering for thumbnails, export and Claude.
enum PageRenderer {
    static func drawBackground(page: Page, nb: Notebook, pdf: CGPDFDocument?, ctx: CGContext, k: CGFloat) {
        let H = CGFloat(page.height)
        if let i = page.pdf, let pdf, let p = pdf.page(at: i + 1) {
            ctx.setFillColor(UIColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: Ink.PW, height: H))
            PDFDraw.draw(p, in: CGRect(x: 0, y: 0, width: Ink.PW, height: H), ctx: ctx)
        } else {
            Paper.draw(page.paper ?? nb.paper, ctx: ctx, H: H, k: k)
        }
    }

    static func draw(page: Page, nb: Notebook, pkg: URL, pdf: CGPDFDocument?, ctx: CGContext, k: CGFloat, background: Bool = true) {
        if background { drawBackground(page: page, nb: nb, pdf: pdf, ctx: ctx, k: k) }
        ObjectDraw.draw(page.images, pkg: pkg, ctx: ctx)
        StrokeDraw.drawInk(page.strokes, ctx: ctx, k: k)
    }

    static func image(page: Page, nb: Notebook, pkg: URL, width: CGFloat, background: Bool = true) -> UIImage {
        let k = width / Ink.PW
        let size = CGSize(width: width, height: CGFloat(page.height) * k)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let pdf = page.pdf != nil ? NotebookFile.pdf(pkg) : nil
        return UIGraphicsImageRenderer(size: size, format: fmt).image { rc in
            let ctx = rc.cgContext
            ctx.setFillColor(UIColor.white.cgColor); ctx.fill(CGRect(origin: .zero, size: size))
            ctx.scaleBy(x: k, y: k)
            draw(page: page, nb: nb, pkg: pkg, pdf: pdf, ctx: ctx, k: k, background: background)
        }
    }
}
