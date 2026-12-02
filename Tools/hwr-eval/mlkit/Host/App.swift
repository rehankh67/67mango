import SwiftUI
import MLKit
// Linked here so the test bundle (hosted in this app) can use ML Kit.
enum Keep { static let r = DigitalInkRecognizerOptions.self }
@main struct HostApp: App { var body: some Scene { WindowGroup { Text("HWR eval host") } } }
