import SwiftUI
import VisionKit

/// Document scanner and camera, plus turning pictures into a PDF notebook.
struct ScannerView: UIViewControllerRepresentable {
    let done: ([UIImage]) -> Void
    func makeCoordinator() -> C { C(done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let v = VNDocumentCameraViewController(); v.delegate = context.coordinator; return v
    }
    func updateUIViewController(_ v: VNDocumentCameraViewController, context: Context) {}
    final class C: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([UIImage]) -> Void
        init(_ d: @escaping ([UIImage]) -> Void) { done = d }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { done([]) }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError error: Error) { done([]) }
    }
}

struct CameraView: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> C { C(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let v = UIImagePickerController()
        v.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        v.delegate = context.coordinator
        return v
    }
    func updateUIViewController(_ v: UIImagePickerController, context: Context) {}
    final class C: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ d: @escaping (UIImage?) -> Void) { done = d }
        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.normalizedUp())
        }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { done(nil) }
    }
}

enum Capture {
    /// One PDF page per picture, sized to the picture's shape.
    static func pdf(_ imgs: [UIImage], name: String) -> URL? {
        guard !imgs.isEmpty else { return nil }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name).appendingPathExtension("pdf")
        let W: CGFloat = 612
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: 792))
        do {
            try r.writePDF(to: u) { ctx in
                for img in imgs where img.size.width > 0 {
                    let h = W * img.size.height / img.size.width
                    let b = CGRect(x: 0, y: 0, width: W, height: h)
                    ctx.beginPage(withBounds: b, pageInfo: [:])
                    img.draw(in: b)
                }
            }
            return u
        } catch { return nil }
    }
    static func stamp() -> String { Date().formatted(.dateTime.month(.abbreviated).day().hour().minute()) }
}
