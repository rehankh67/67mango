// Apple Vision text recognition on each crop (the same engine the app's search index uses today).
import Foundation
import Vision
import AppKit

let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "crops"
let files = (try? FileManager.default.contentsOfDirectory(atPath: dir))?.filter { $0.hasSuffix(".png") }.sorted() ?? []
for level in ["accurate", "fast"] {
    for f in files {
        guard let img = NSImage(contentsOfFile: dir + "/" + f), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = level == "accurate" ? .accurate : .fast
        req.usesLanguageCorrection = true
        req.recognitionLanguages = ["en-US"]
        try? VNImageRequestHandler(cgImage: cg).perform([req])
        let obs = (req.results ?? []).sorted { $0.boundingBox.minX < $1.boundingBox.minX }
        let top = obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        let alts = obs.map { $0.topCandidates(3).map(\.string).joined(separator: "/") }.joined(separator: " ")
        print("VISION-\(level)|\(f.replacingOccurrences(of: ".png", with: ""))|\(top)|\(alts)")
    }
}
