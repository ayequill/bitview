import AppKit
import MDViewerKit

/// What the app remembers. Theme, text size and appearance live in `ThemeStore`.
@MainActor
enum Preferences {
    /// Posted when a mode or the spelling setting changes.
    static let didChangeNotification = Notification.Name("MDViewerPreferencesDidChange")

    static let defaults = UserDefaults.standard

    static let themes = ThemeStore(
        defaults: defaults,
        themesFolder: URL.applicationSupportDirectory.appending(path: "MD Viewer/Themes", directoryHint: .isDirectory))

    static var focusMode: Bool {
        get { defaults.bool(forKey: "focusMode") }
        set { set(newValue, forKey: "focusMode") }
    }

    static var typewriterMode: Bool {
        get { defaults.bool(forKey: "typewriterMode") }
        set { set(newValue, forKey: "typewriterMode") }
    }

    static var checksSpelling: Bool {
        get { defaults.object(forKey: "checksSpelling") as? Bool ?? true }
        set { set(newValue, forKey: "checksSpelling") }
    }

    static var pageOptions: PageOptions {
        PageOptions(focusMode: focusMode, typewriterMode: typewriterMode, checksSpelling: checksSpelling)
    }

    // Read by new windows only, so no notification.

    static var showsFolderSidebar: Bool {
        get { defaults.bool(forKey: "showsFolderSidebar") }
        set { defaults.set(newValue, forKey: "showsFolderSidebar") }
    }

    static var showsOutline: Bool {
        get { defaults.bool(forKey: "showsOutline") }
        set { defaults.set(newValue, forKey: "showsOutline") }
    }

    /// Where each document was last scrolled to.
    static func scrollLocation(for url: URL) -> Int {
        (defaults.dictionary(forKey: "scrollLocations") as? [String: Int])?[url.path] ?? 0
    }

    static func setScrollLocation(_ location: Int, for url: URL) {
        var all = defaults.dictionary(forKey: "scrollLocations") as? [String: Int] ?? [:]
        // Dropping the lot now and then keeps the list bounded.
        if all.count > 500 { all = [:] }
        all[url.path] = location == 0 ? nil : location
        defaults.set(all, forKey: "scrollLocations")
    }

    /// Applies the light or dark choice to the whole app.
    static func applyAppearance() {
        NSApp.appearance = switch themes.appearanceChoice {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    private static func set(_ value: Bool, forKey key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }
}
