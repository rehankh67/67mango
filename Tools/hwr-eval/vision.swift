// Apple Vision text recognition: every render variant, with and without custom words, crops and whole pages.
import Foundation
import Vision
import AppKit

let root = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let words = ((try? String(contentsOfFile: root + "/words.txt", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
func cg(_ p: String) -> CGImage? { NSImage(contentsOfFile: p)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
func run(_ img: CGImage, custom: Bool, rev: Int) -> [VNRecognizedTextObservation] {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = true
    req.recognitionLanguages = ["en-US"]
    if rev > 0 { req.revision = rev }
    if custom { req.customWords = words }
    try? VNImageRequestHandler(cgImage: img).perform([req])
    return req.results ?? []
}
print("REVS|\(VNRecognizeTextRequest.supportedRevisions.map(String.init).joined(separator: ","))")
let fm = FileManager.default
let variants = ((try? fm.contentsOfDirectory(atPath: root + "/variants")) ?? []).sorted()
for v in variants {
    for custom in [false, true] {
        for f in ((try? fm.contentsOfDirectory(atPath: root + "/variants/" + v)) ?? []).sorted() where f.hasSuffix(".png") {
            guard let img = cg(root + "/variants/" + v + "/" + f) else { continue }
            let obs = run(img, custom: custom, rev: 0).sorted { $0.boundingBox.minY != $1.boundingBox.minY && abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.3 ? $0.boundingBox.midY > $1.boundingBox.midY : $0.boundingBox.minX < $1.boundingBox.minX }
            let top = obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            let alts = obs.map { $0.topCandidates(10).map(\.string).joined(separator: "/") }.joined(separator: " ")
            print("V-\(v)-\(custom ? "cw" : "no")|\(f.replacingOccurrences(of: ".png", with: ""))|\(top)|\(alts)")
        }
    }
}
// whole pages: print each line with its box (normalized, origin bottom-left)
for f in ((try? fm.contentsOfDirectory(atPath: root + "/pages")) ?? []).sorted() where f.hasSuffix(".png") {
    guard let img = cg(root + "/pages/" + f) else { continue }
    for custom in [false, true] {
        for o in run(img, custom: custom, rev: 0) {
            let b = o.boundingBox
            print("PAGE-\(f)-\(custom ? "cw" : "no")|\(b.minX),\(b.minY),\(b.maxX),\(b.maxY)|\(o.topCandidates(1).first?.string ?? "")|\(o.topCandidates(10).map(\.string).joined(separator: "/"))")
        }
    }
}
