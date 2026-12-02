import XCTest
import MLKit

/// Google ML Kit Digital Ink on the real handwriting page: strokes in the order they were written.
final class EvalTests: XCTestCase {
    struct Region: Decodable { let name: String; let truth: String; let box: [Double]; let strokes: [Int] }
    func load<T: Decodable>(_ n: String) -> T {
        let u = Bundle(for: EvalTests.self).url(forResource: n, withExtension: "json")!
        return try! JSONDecoder().decode(T.self, from: Data(contentsOf: u))
    }
    func testRecognize() throws {
        let strokes: [[[Double]]] = load("strokes")
        let regions: [Region] = load("regions")
        let id = DigitalInkRecognitionModelIdentifier(forLanguageTag: "en-US")!
        let model = DigitalInkRecognitionModel(modelIdentifier: id)
        // can the simulator reach Google at all?
        let net = expectation(description: "net")
        URLSession.shared.dataTask(with: URL(string: "https://dl.google.com/")!) { _, r, e in
            print("MLKIT-DL|net|\((r as? HTTPURLResponse)?.statusCode ?? -1)|\(e.map { "\($0)" } ?? "")"); net.fulfill()
        }.resume()
        wait(for: [net], timeout: 30)
        let mm = ModelManager.modelManager()
        if !mm.isModelDownloaded(model) {
            for n in [NSNotification.Name.mlkitModelDownloadDidSucceed, .mlkitModelDownloadDidFail] {
                NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { note in
                    print("MLKIT-DL|\(n.rawValue)|\(note.userInfo ?? [:])")
                }
            }
            let prog = mm.download(model, conditions: ModelDownloadConditions(allowsCellularAccess: true, allowsBackgroundDownloading: false))
            let start = Date()
            while !mm.isModelDownloaded(model) && Date().timeIntervalSince(start) < 400 {
                RunLoop.current.run(until: Date().addingTimeInterval(5))
                print("MLKIT-DL|progress|\(prog.fractionCompleted)|\(Int(Date().timeIntervalSince(start)))s")
            }
        }
        XCTAssertTrue(mm.isModelDownloaded(model), "model download")
        let rec = DigitalInkRecognizer.digitalInkRecognizer(options: DigitalInkRecognizerOptions(model: model))
        for withArea in [false, true] {
            for r in regions {
                var t = 0
                let ink = Ink(strokes: r.strokes.map { i in
                    t += 150
                    return Stroke(points: strokes[i].map { p in t += 8; return StrokePoint(x: Float(p[0]), y: Float(p[1]), t: t) })
                })
                let ex = expectation(description: r.name)
                var line = ""
                let done: (DigitalInkRecognitionResult?, Error?) -> Void = { res, err in
                    let c = res?.candidates.prefix(5).map(\.text) ?? []
                    line = "MLKIT-\(withArea ? "area" : "plain")|\(r.name)|\(c.first ?? "")|\(c.joined(separator: "/"))|\(err.map { "\($0)" } ?? "")"
                    ex.fulfill()
                }
                if withArea {
                    let w = Float(r.box[2] - r.box[0]), h = Float(r.box[3] - r.box[1])
                    rec.recognize(ink: ink, context: DigitalInkRecognitionContext(preContext: "", writingArea: WritingArea(width: w, height: h)), completion: done)
                } else {
                    rec.recognize(ink: ink, completion: done)
                }
                wait(for: [ex], timeout: 60)
                print(line)
            }
        }
    }
}
