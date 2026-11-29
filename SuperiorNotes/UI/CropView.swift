import SwiftUI

/// Something to crop, and what to do with the result.
struct CropJob: Identifiable {
    let id = UUID()
    let image: UIImage
    let done: (UIImage) -> Void
}

/// Crop (and rotate) a picture: drag the corners or edges, or move the whole frame.
struct CropView: View {
    let job: CropJob
    @EnvironmentObject var ui: UIState
    @State private var img: UIImage
    @State private var r = CGRect(x: 0, y: 0, width: 1, height: 1)   // crop, as a fraction of the picture
    @State private var start: CGRect?

    init(job: CropJob) { self.job = job; _img = State(initialValue: job.image.normalizedUp()) }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let fit = AVMakeRect(aspectRatio: img.size, insideRect: CGRect(origin: .zero, size: geo.size).insetBy(dx: 24, dy: 24))
                let cr = CGRect(x: fit.minX + r.minX * fit.width, y: fit.minY + r.minY * fit.height, width: r.width * fit.width, height: r.height * fit.height)
                ZStack(alignment: .topLeading) {
                    Image(uiImage: img).resizable().frame(width: fit.width, height: fit.height).offset(x: fit.minX, y: fit.minY)
                    // dim outside the crop
                    Path { p in p.addRect(fit); p.addRect(cr) }.fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                    Rectangle().stroke(.white, lineWidth: 2).frame(width: cr.width, height: cr.height).offset(x: cr.minX, y: cr.minY)
                        .contentShape(Rectangle())
                        .gesture(DragGesture().onChanged { g in
                            let s = start ?? r; start = s
                            r.origin.x = min(max(s.minX + g.translation.width / fit.width, 0), 1 - s.width)
                            r.origin.y = min(max(s.minY + g.translation.height / fit.height, 0), 1 - s.height)
                        }.onEnded { _ in start = nil })
                    ForEach(Array(handles(cr).enumerated()), id: \.offset) { _, h in
                        Circle().fill(.white).frame(width: 22, height: 22).shadow(radius: 2)
                            .position(h.1)
                            .gesture(DragGesture().onChanged { g in drag(h.0, g.translation, fit) }.onEnded { _ in start = nil })
                    }
                }
            }
            .background(Color.black)
            .navigationTitle("Crop").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { ui.crop = nil } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { img = img.rotated90(); r = CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width) } label: { Label("Rotate", systemImage: "rotate.right") }
                    Button("Reset") { r = CGRect(x: 0, y: 0, width: 1, height: 1) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { let out = img.cropped(to: r); ui.crop = nil; job.done(out) }
                }
            }
        }
    }

    func handles(_ c: CGRect) -> [(String, CGPoint)] {
        [("tl", CGPoint(x: c.minX, y: c.minY)), ("t", CGPoint(x: c.midX, y: c.minY)), ("tr", CGPoint(x: c.maxX, y: c.minY)), ("r", CGPoint(x: c.maxX, y: c.midY)),
         ("br", CGPoint(x: c.maxX, y: c.maxY)), ("b", CGPoint(x: c.midX, y: c.maxY)), ("bl", CGPoint(x: c.minX, y: c.maxY)), ("l", CGPoint(x: c.minX, y: c.midY))]
    }
    func drag(_ h: String, _ t: CGSize, _ fit: CGRect) {
        let s = start ?? r; start = s
        let dx = t.width / fit.width, dy = t.height / fit.height, m = 0.05
        var x0 = s.minX, y0 = s.minY, x1 = s.maxX, y1 = s.maxY
        if h.contains("l") { x0 = min(max(s.minX + dx, 0), x1 - m) }
        if h.contains("r") { x1 = max(min(s.maxX + dx, 1), x0 + m) }
        if h.contains("t") { y0 = min(max(s.minY + dy, 0), y1 - m) }
        if h.contains("b") { y1 = max(min(s.maxY + dy, 1), y0 + m) }
        r = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

import AVFoundation
extension UIImage {
    /// Pixels upright (photos often carry a rotation flag instead).
    func normalizedUp() -> UIImage {
        if imageOrientation == .up { return self }
        let f = UIGraphicsImageRendererFormat(); f.scale = scale
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }
    func rotated90() -> UIImage {
        let ns = CGSize(width: size.height, height: size.width)
        let f = UIGraphicsImageRendererFormat(); f.scale = scale
        return UIGraphicsImageRenderer(size: ns, format: f).image { c in
            c.cgContext.translateBy(x: ns.width, y: 0); c.cgContext.rotate(by: .pi / 2)
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
    func cropped(to r: CGRect) -> UIImage {
        guard let cg = cgImage else { return self }
        let W = CGFloat(cg.width), H = CGFloat(cg.height)
        let px = CGRect(x: r.minX * W, y: r.minY * H, width: r.width * W, height: r.height * H).integral
        guard px.width >= 2, px.height >= 2, let c = cg.cropping(to: px) else { return self }
        return UIImage(cgImage: c, scale: scale, orientation: .up)
    }
}
