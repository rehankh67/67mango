import SwiftUI

/// Crop a picture right on the page: the whole picture shows faintly, drag the edges or corners of the kept part.
struct CropOverlay: View {
    @ObservedObject var ed: EditorController
    let obj: PageObject
    let rect: CGRect          // the picture's box on screen now
    let size: CGSize
    @State private var c: [Double] = [0, 0, 1, 1]     // kept part, fractions of the whole picture
    @State private var start: [Double]?
    @State private var full: UIImage?

    var body: some View {
        let o = obj.crop ?? [0, 0, 1, 1]
        let k = rect.width / max(obj.w, 1)                        // screen points per page unit
        let W = obj.w / max(o[2] - o[0], 0.01), H = obj.h / max(o[3] - o[1], 0.01)
        let F = CGRect(x: rect.minX - o[0] * W * k, y: rect.minY - o[1] * H * k, width: W * k, height: H * k)
        let C = CGRect(x: F.minX + c[0] * F.width, y: F.minY + c[1] * F.height, width: (c[2] - c[0]) * F.width, height: (c[3] - c[1]) * F.height)
        ZStack(alignment: .topLeading) {
            if let full {
                Image(uiImage: full).resizable().frame(width: F.width, height: F.height).opacity(0.35).offset(x: F.minX, y: F.minY)
                Image(uiImage: full).resizable().frame(width: F.width, height: F.height).offset(x: F.minX, y: F.minY)
                    .mask(Rectangle().frame(width: C.width, height: C.height).offset(x: C.minX, y: C.minY).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
            }
            Rectangle().stroke(Color.white, lineWidth: 2).shadow(color: .black.opacity(0.4), radius: 2)
                .frame(width: C.width, height: C.height).offset(x: C.minX, y: C.minY)
                .allowsHitTesting(false)
            // drag inside the frame to move it
            Color.clear.contentShape(Rectangle())
                .frame(width: max(0, C.width - 40), height: max(0, C.height - 40)).offset(x: C.minX + 20, y: C.minY + 20)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { g in move(g.translation, F) }
                    .onEnded { _ in start = nil })
            ForEach(handles(C), id: \.0) { h, p in
                handle(h).position(p)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { g in drag(h, g.translation, F) }
                        .onEnded { _ in start = nil })
            }
            // bar
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    HStack(spacing: 0) {
                        Button { c = [0, 0, 1, 1] } label: { Text("Reset").padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle()) }
                        Button { ed.cropping = nil } label: { Text("Cancel").padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle()) }
                    }
                    .buttonStyle(.plain).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                    .glassEffect(Glass.sn(interactive: true), in: Capsule())
                    Button { commit(W, H, o) } label: { Text("Done").fontWeight(.semibold).padding(.horizontal, 6).frame(height: 30) }
                        .buttonStyle(.glassProminent)
                }
            }
            .fixedSize()
            .environment(\.colorScheme, .light)
            .modifier(StickyPlace(key: obj.id, rect: rect.insetBy(dx: 0, dy: -14), size: size, tick: ed.viewTick))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .onAppear {
            c = o
            full = ImageCache.get(ed.pkg, obj.blob ?? "")
        }
    }

    func handle(_ h: String) -> some View {
        let edge = h.count == 1
        return ZStack {
            Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
            if edge {
                Capsule().fill(.white).frame(width: h == "t" || h == "b" ? 28 : 6, height: h == "t" || h == "b" ? 6 : 28).shadow(radius: 2)
            } else {
                Circle().fill(.white).frame(width: 18, height: 18).overlay(Circle().fill(Color.accentColor).frame(width: 8, height: 8)).shadow(radius: 2)
            }
        }
    }
    func handles(_ r: CGRect) -> [(String, CGPoint)] {
        [("tl", CGPoint(x: r.minX, y: r.minY)), ("t", CGPoint(x: r.midX, y: r.minY)), ("tr", CGPoint(x: r.maxX, y: r.minY)), ("r", CGPoint(x: r.maxX, y: r.midY)),
         ("br", CGPoint(x: r.maxX, y: r.maxY)), ("b", CGPoint(x: r.midX, y: r.maxY)), ("bl", CGPoint(x: r.minX, y: r.maxY)), ("l", CGPoint(x: r.minX, y: r.midY))]
    }
    func move(_ t: CGSize, _ F: CGRect) {
        let s = start ?? c; start = s
        let w = s[2] - s[0], h = s[3] - s[1]
        let x0 = min(max(s[0] + t.width / max(F.width, 1), 0), 1 - w), y0 = min(max(s[1] + t.height / max(F.height, 1), 0), 1 - h)
        c = [x0, y0, x0 + w, y0 + h]
    }
    func drag(_ h: String, _ t: CGSize, _ F: CGRect) {
        let s = start ?? c; start = s
        let dx = t.width / max(F.width, 1), dy = t.height / max(F.height, 1), m = 0.04
        var n = s
        if h.contains("l") { n[0] = min(max(s[0] + dx, 0), s[2] - m) }
        if h.contains("r") { n[2] = max(min(s[2] + dx, 1), s[0] + m) }
        if h.contains("t") { n[1] = min(max(s[1] + dy, 0), s[3] - m) }
        if h.contains("b") { n[3] = max(min(s[3] + dy, 1), s[1] + m) }
        c = n
    }
    /// The box shrinks or grows with the crop; the picture itself stays where it is on the page.
    func commit(_ W: Double, _ H: Double, _ o: [Double]) {
        let fx = obj.x - o[0] * W, fy = obj.y - o[1] * H
        ed.cropCommit(obj.id, frame: [fx + c[0] * W, fy + c[1] * H, (c[2] - c[0]) * W, (c[3] - c[1]) * H], crop: c)
    }
}
