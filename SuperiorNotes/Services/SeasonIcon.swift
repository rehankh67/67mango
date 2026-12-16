import UIKit

/// The app icon follows the season: the tree with Christmas lights from Dec 1 through Christmas Day, then back to
/// the pencil tree. Checked each time the app comes to the front (iOS shows a short note when the icon changes).
/// Icons: Assets.xcassets/AppIcon (Tools/icon-pencil.svg) and AppIconChristmas (Tools/icon-christmas.svg).
enum SeasonIcon {
    static let christmas = "AppIconChristmas"

    /// Which alternate icon a day wants (nil: the main one).
    nonisolated static func wanted(_ d: Date, calendar: Calendar = .current) -> String? {
        let c = calendar.dateComponents([.month, .day], from: d)
        return c.month == 12 && (c.day ?? 99) <= 25 ? christmas : nil
    }

    @MainActor static func apply() {
        // a moment after coming to the front: iOS refuses to change the icon while the app is still activating
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let app = UIApplication.shared
            guard app.supportsAlternateIcons, app.applicationState == .active else { return }
            let w = wanted(Date())
            guard app.alternateIconName != w else { return }
            app.setAlternateIconName(w) { _ in }
        }
    }
}
