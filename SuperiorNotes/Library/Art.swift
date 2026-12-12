import SwiftUI

/// The prototype's folder icon (128×100 SVG) as a SwiftUI shape set.
struct FolderArt: View {
    let color: String?
    let symbol: String?
    var width: CGFloat = 128

    var body: some View {
        let base = Folder.hex(color)
        Canvas { ctx, size in
            let s = size.width / 128
            ctx.scaleBy(x: s, y: s)
            ctx.fill(Self.back, with: .linearGradient(Gradient(colors: [Color(hex: Hex.shade(base, 0.08)), Color(hex: Hex.shade(base, -0.12))]), startPoint: CGPoint(x: 0, y: 8), endPoint: CGPoint(x: 0, y: 92.5)))
            ctx.fill(Self.front, with: .linearGradient(Gradient(colors: [Color(hex: Hex.shade(base, 0.3)), Color(hex: base)]), startPoint: CGPoint(x: 0, y: 26), endPoint: CGPoint(x: 0, y: 92)))
            var l = Path(); l.move(to: CGPoint(x: 16, y: 26.6)); l.addLine(to: CGPoint(x: 112, y: 26.6))
            ctx.stroke(l, with: .color(.white.opacity(0.55)), lineWidth: 1.2)
        }
        .frame(width: width, height: width * 100 / 128)
        .overlay {
            if let symbol, symbol != "none" {
                Image(systemName: Icon.sf(symbol))
                    .font(.system(size: width * 0.215, weight: .medium))
                    .foregroundStyle(Color(hex: Hex.shade(base, -0.42)).opacity(0.62))
                    .offset(y: width * (60 - 50) / 128)
            }
        }
        .shadow(color: .black.opacity(0.28), radius: 8, y: 8)
    }

    static let back: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 8, y: 16))
        p.addArc(tangent1End: CGPoint(x: 8, y: 8), tangent2End: CGPoint(x: 16, y: 8), radius: 8)
        p.addLine(to: CGPoint(x: 44, y: 8))
        p.addCurve(to: CGPoint(x: 50.5, y: 11), control1: CGPoint(x: 47, y: 8), control2: CGPoint(x: 48.6, y: 9))
        p.addLine(to: CGPoint(x: 55.5, y: 16.5))
        p.addCurve(to: CGPoint(x: 60, y: 18.5), control1: CGPoint(x: 56.9, y: 18), control2: CGPoint(x: 58.1, y: 18.5))
        p.addLine(to: CGPoint(x: 112, y: 18.5))
        p.addArc(tangent1End: CGPoint(x: 120, y: 18.5), tangent2End: CGPoint(x: 120, y: 26.5), radius: 8)
        p.addLine(to: CGPoint(x: 120, y: 84.5))
        p.addArc(tangent1End: CGPoint(x: 120, y: 92.5), tangent2End: CGPoint(x: 112, y: 92.5), radius: 8)
        p.addLine(to: CGPoint(x: 16, y: 92.5))
        p.addArc(tangent1End: CGPoint(x: 8, y: 92.5), tangent2End: CGPoint(x: 8, y: 84.5), radius: 8)
        p.closeSubpath()
        return p
    }()
    static let front: Path = Path(roundedRect: CGRect(x: 8, y: 26, width: 112, height: 66), cornerRadius: 8)
}

/// A group: up to three stacked sheets with a paper clip.
struct GroupArt: View {
    let group: Item
    @EnvironmentObject var lib: Library

    var body: some View {
        let gc = Color(hex: lib.groupColor(group))
        let ks = Array(lib.kids(group.id).filter { $0.isDoc }.sorted { a, b in
            let ra = a.type == .notebook ? 0 : 1, rb = b.type == .notebook ? 0 : 1
            return ra != rb ? ra < rb : a.modified > b.modified
        }.prefix(3))
        ZStack(alignment: .topLeading) {
            ForEach(Array(ks.enumerated().reversed()), id: \.element.id) { j, k in
                sheet(k).modifier(StackPos(j: j))
            }
            if ks.isEmpty { sheet(nil).modifier(StackPos(j: 0)) }
            ClipShape().stroke(gc, style: StrokeStyle(lineWidth: 3, lineCap: .round)).frame(width: 20, height: 44).offset(x: 124 - 26 - 20, y: 13)
            if let s = group.symbol, s != "none" {
                Image(systemName: Icon.sf(s)).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 26, height: 26).background(gc, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 2).offset(x: 4, y: 18)
            }
        }
        .frame(width: 124, height: 146, alignment: .topLeading)
    }

    @ViewBuilder func sheet(_ k: Item?) -> some View {
        ZStack {
            Color.white
            if let k {
                if k.type == .notebook || k.type == .pdf { DocThumb(item: k, height: 119) }
                else { LinkMini().frame(width: 58) }
            }
        }
        .frame(width: 92, height: 119)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
        .shadow(color: .black.opacity(0.3), radius: 9, y: 8)
    }

    struct StackPos: ViewModifier {
        let j: Int
        func body(content: Content) -> some View {
            let rot: Double = j == 2 ? -9 : j == 1 ? 6 : 0
            let dx: CGFloat = j == 2 ? -10 : j == 1 ? 8 : 0
            let dy: CGFloat = j == 2 ? 2 : 0
            content.brightness(j == 2 ? -0.12 : j == 1 ? -0.06 : 0)
                .rotationEffect(.degrees(rot)).offset(x: 16 + dx, y: 146 - 119 + dy)
        }
    }
}

struct ClipShape: Shape {
    func path(in r: CGRect) -> Path {
        let sx = r.width / 20, sy = r.height / 44
        var p = Path()
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * sx, y: r.minY + y * sy) }
        p.move(to: P(4, 4)); p.addLine(to: P(4, 30))
        p.addArc(center: P(10, 30), radius: 6 * sx, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: P(16, 8))
        p.addArc(center: P(12, 8), radius: 4 * sx, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: P(8, 28))
        return p
    }
}

struct LinkMini: View {
    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 110; ctx.scaleBy(x: s, y: s)
            let c = Color(hex: "#2b6fe0")
            ctx.stroke(Path(ellipseIn: CGRect(x: 25, y: 25, width: 60, height: 60)), with: .color(c), lineWidth: 5)
            var p = Path(); p.move(to: CGPoint(x: 25, y: 55)); p.addLine(to: CGPoint(x: 85, y: 55))
            p.move(to: CGPoint(x: 55, y: 25)); p.addCurve(to: CGPoint(x: 55, y: 85), control1: CGPoint(x: 45, y: 34), control2: CGPoint(x: 45, y: 76))
            p.move(to: CGPoint(x: 55, y: 25)); p.addCurve(to: CGPoint(x: 55, y: 85), control1: CGPoint(x: 65, y: 34), control2: CGPoint(x: 65, y: 76))
            ctx.stroke(p, with: .color(c), lineWidth: 5)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

struct LinkArt: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24 * 128 / 110, style: .continuous).fill(Color(hex: "#2b6fe0")).padding(6 * 128 / 110)
            Canvas { ctx, size in
                let s = size.width / 110; ctx.scaleBy(x: s, y: s)
                ctx.stroke(Path(ellipseIn: CGRect(x: 29, y: 29, width: 52, height: 52)), with: .color(.white), lineWidth: 4)
                var p = Path(); p.move(to: CGPoint(x: 29, y: 55)); p.addLine(to: CGPoint(x: 81, y: 55))
                p.move(to: CGPoint(x: 55, y: 29)); p.addCurve(to: CGPoint(x: 55, y: 81), control1: CGPoint(x: 46, y: 37), control2: CGPoint(x: 46, y: 73))
                p.move(to: CGPoint(x: 55, y: 29)); p.addCurve(to: CGPoint(x: 55, y: 81), control1: CGPoint(x: 64, y: 37), control2: CGPoint(x: 64, y: 73))
                ctx.stroke(p, with: .color(.white), lineWidth: 4)
            }
        }
        .frame(width: 128, height: 128)
        .shadow(color: .black.opacity(0.28), radius: 8, y: 8)
    }
}

struct PDFArt: View {
    var body: some View {
        Canvas { ctx, size in
            let s = size.width / 100; ctx.scaleBy(x: s, y: s)
            var page = Path()
            page.move(to: CGPoint(x: 8, y: 8)); page.addArc(tangent1End: CGPoint(x: 8, y: 2), tangent2End: CGPoint(x: 14, y: 2), radius: 6)
            page.addLine(to: CGPoint(x: 64, y: 2)); page.addLine(to: CGPoint(x: 92, y: 30)); page.addLine(to: CGPoint(x: 92, y: 116))
            page.addArc(tangent1End: CGPoint(x: 92, y: 122), tangent2End: CGPoint(x: 86, y: 122), radius: 6)
            page.addLine(to: CGPoint(x: 14, y: 122)); page.addArc(tangent1End: CGPoint(x: 8, y: 122), tangent2End: CGPoint(x: 8, y: 116), radius: 6); page.closeSubpath()
            ctx.fill(page, with: .color(.white))
            var fold = Path(); fold.move(to: CGPoint(x: 64, y: 2)); fold.addLine(to: CGPoint(x: 64, y: 24)); fold.addArc(tangent1End: CGPoint(x: 64, y: 30), tangent2End: CGPoint(x: 70, y: 30), radius: 6); fold.addLine(to: CGPoint(x: 92, y: 30)); fold.closeSubpath()
            ctx.fill(fold, with: .color(Color(hex: "#e3e6ec")))
            var ls = Path(); for (y, w) in [(50.0, 60.0), (60, 60), (70, 46)] { ls.move(to: CGPoint(x: 20, y: y)); ls.addLine(to: CGPoint(x: 20 + w, y: y)) }
            ctx.stroke(ls, with: .color(Color(hex: "#d5d9e1")), lineWidth: 3)
            ctx.fill(Path(roundedRect: CGRect(x: 18, y: 84, width: 40, height: 20), cornerRadius: 5), with: .color(Color(hex: "#e5372c")))
            ctx.draw(Text("PDF").font(.system(size: 12, weight: .bold)).foregroundColor(.white), at: CGPoint(x: 38, y: 94.5))
        }
        .frame(width: 128 * 0.82, height: 128 * 0.82 * 124 / 100)
        .shadow(color: .black.opacity(0.28), radius: 8, y: 8)
    }
}

/// First-page thumbnail of a notebook or PDF, from thumb.png (rendered on demand).
struct DocThumb: View {
    let item: Item
    var height: CGFloat = 150
    @State private var img: UIImage?
    /// Covers already decoded, so scrolling the library or coming back to it doesn't read and decode them again.
    static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 200; c.totalCostLimit = 24 << 20; return c }()

    @ObservedObject private var locks = Locks.shared
    var body: some View {
        Group {
            if Locks.blocked(item.id) {
                Color(hex: "#fdfcf2").overlay(Image(systemName: "lock.fill").font(.system(size: height * 0.18, weight: .semibold)).foregroundStyle(Color(hex: "#8e8e93")))
            }
            else if let img { Image(uiImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
            else { Color(hex: "#fdfcf2") }
        }
        .frame(width: (height * Ink.PW / Ink.PH).rounded(), height: height)
        .task(id: item.modified) {
            if Locks.blocked(item.id) { return }      // a locked notebook's preview isn't read or made
            let u = item.url, mod = item.modified
            let key = "\(u.path)|\(mod.timeIntervalSince1970)" as NSString
            if let c = DocThumb.cache.object(forKey: key) { img = c; return }
            // read, decode and (if stale) redraw off the main thread, so the library scrolls smoothly
            let made = await Task.detached(priority: .utility) { () -> UIImage? in
                let tu = NotebookFile.thumbURL(u)
                let fresh = (try? FileManager.default.attributesOfItem(atPath: tu.path))?[.modificationDate] as? Date
                if !(fresh.map { $0 >= mod.addingTimeInterval(-1) } ?? false) { NotebookFile.writeThumb(NotebookFile.load(u), at: u) }
                return UIImage(contentsOfFile: tu.path)?.preparingForDisplay()
            }.value
            if let made { DocThumb.cache.setObject(made, forKey: key) }
            img = made
        }
    }
}
