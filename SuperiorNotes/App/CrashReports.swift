import Foundation
import MetricKit

/// Saves crash and hang diagnostics from iOS to Documents/Crash Reports (visible in the Files app).
/// iOS hands these over on the next launch after a crash.
final class CrashReports: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashReports()
    static var dir: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Crash Reports", isDirectory: true) }

    func start() {
        MXMetricManager.shared.add(self)
        // Also keep any payloads iOS already queued.
        didReceive(MXMetricManager.shared.pastDiagnosticPayloads)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        guard !payloads.isEmpty else { return }
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        for p in payloads {
            let kinds = [(p.crashDiagnostics?.isEmpty == false ? "Crash" : nil), (p.hangDiagnostics?.isEmpty == false ? "Hang" : nil)].compactMap { $0 }
            guard !kinds.isEmpty else { continue }
            var info = ""
            for c in p.crashDiagnostics ?? [] {
                info += "Crash  \(c.applicationVersion)  signal \(c.signal?.stringValue ?? "?")  exception \(c.exceptionType?.stringValue ?? "?")  \(c.terminationReason ?? "")\n"
                if let m = c.exceptionReason?.composedMessage { info += "Reason: \(m)\n" }
            }
            let name = "\(kinds.joined(separator: "+")) \(f.string(from: p.timeStampEnd)).json"
            var data = p.jsonRepresentation()
            if !info.isEmpty, var obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                obj["summary"] = info
                data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])) ?? data
            }
            try? data.write(to: Self.dir.appendingPathComponent(name))
        }
    }
}
