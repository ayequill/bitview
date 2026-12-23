import AppKit

/// One row of the theme list.
public struct ThemeEntry: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    /// For a broken file, its last good version, or `nil` if it never loaded.
    public let theme: Theme?
    /// Why the file cannot be used.
    public let problem: ThemeError?

    public var isEnabled: Bool { problem == nil }

    /// The name, followed by what is wrong with the file.
    public var menuTitle: String {
        let notes = problem.map { [$0.reason] } ?? theme?.warnings ?? []
        return notes.isEmpty ? name : "\(name) (\(notes.joined(separator: ", ")))"
    }
}

/// Built-in and custom themes, and the saved theme, text size and appearance choices.
/// Uses nothing from `NSApp`, so the app and the Quick Look extension can both own one.
@MainActor
public final class ThemeStore {
    /// Posted by the store after the list, the current theme, the text size or the appearance
    /// choice changes.
    public static let didChangeNotification = Notification.Name("MDViewerThemeStoreDidChange")

    private enum Key {
        static let theme = "theme"
        static let textSize = "textSize"
        static let appearance = "appearance"
    }

    private let defaults: UserDefaults
    public let themesFolder: URL?
    private var watcher: FolderWatcher?

    /// Built-in themes first, then custom themes by name.
    public private(set) var entries: [ThemeEntry]
    /// The theme to draw with.
    public private(set) var current: Theme = .standard

    private var files: [String: (data: Data?, entry: ThemeEntry)] = [:]
    private var cache: [CacheKey: ResolvedTheme] = [:]

    private struct CacheKey: Hashable {
        let appearance: Appearance
        let increasedContrast: Bool
    }

    private static let builtInEntries = Theme.builtIn.map {
        ThemeEntry(id: $0.id, name: $0.name, theme: $0, problem: nil)
    }

    /// - Parameter themesFolder: Holds `.mdtheme` files. It is created if missing and watched.
    public init(defaults: UserDefaults, themesFolder: URL? = nil) {
        self.defaults = defaults
        self.themesFolder = themesFolder
        entries = Self.builtInEntries
        if let themesFolder {
            try? FileManager.default.createDirectory(at: themesFolder, withIntermediateDirectories: true)
            // Watch before the first read so nothing saved in between is missed.
            watcher = FolderWatcher(themesFolder) { [weak self] in self?.reload() }
        }
        load()
        updateCurrent()
    }

    // MARK: Choices

    /// The saved choice. It can name a theme that is broken or gone; `current` is what to draw.
    public var selectedThemeID: String {
        defaults.string(forKey: Key.theme) ?? Theme.standard.id
    }

    /// Chooses a theme. A disabled or unknown one is ignored.
    public func selectTheme(_ id: String) {
        guard entries.contains(where: { $0.id == id && $0.isEnabled }), id != selectedThemeID else { return }
        defaults.set(id, forKey: Key.theme)
        updateCurrent()
        changed()
    }

    public var textSize: Int {
        get {
            let tokens = DesignTokens.shared.textSize
            return (defaults.object(forKey: Key.textSize) as? Int).map(tokens.nearest) ?? tokens.default
        }
        set {
            let size = DesignTokens.shared.textSize.nearest(newValue)
            guard size != textSize else { return }
            defaults.set(size, forKey: Key.textSize)
            cache.removeAll()
            changed()
        }
    }

    public var appearanceChoice: AppearanceChoice {
        get { defaults.string(forKey: Key.appearance).flatMap(AppearanceChoice.init) ?? .system }
        set {
            guard newValue != appearanceChoice else { return }
            defaults.set(newValue.rawValue, forKey: Key.appearance)
            changed()
        }
    }

    // MARK: Resolving

    /// The current theme for how the system looks now. Made once and reused until something changes.
    public func resolved(system: Appearance, increasedContrast: Bool) -> ResolvedTheme {
        let key = CacheKey(appearance: appearanceChoice.appearance(system: system), increasedContrast: increasedContrast)
        if let theme = cache[key] { return theme }
        let theme = current.resolved(appearance: key.appearance, textSize: textSize, increasedContrast: increasedContrast)
        cache[key] = theme
        return theme
    }

    /// The same, for a view's `effectiveAppearance` and the system's Increase Contrast setting.
    /// Redraw on `NSWorkspace.accessibilityDisplayOptionsDidChangeNotification`.
    public func resolved(for appearance: NSAppearance) -> ResolvedTheme {
        resolved(
            system: Appearance(appearance),
            increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }

    // MARK: Folder

    /// Puts `Harbour.mdtheme` in the themes folder if it holds nothing, hidden files aside.
    /// - Returns: The new file, or `nil` if the folder already had something.
    @discardableResult
    public func addSampleThemeIfEmpty() throws -> URL? {
        guard let themesFolder else { return nil }
        let manager = FileManager.default
        try manager.createDirectory(at: themesFolder, withIntermediateDirectories: true)
        let contents = try manager.contentsOfDirectory(
            at: themesFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        guard contents.isEmpty else { return nil }
        let url = themesFolder.appendingPathComponent("Harbour.mdtheme")
        try DesignTokens.resource("Harbour", "mdtheme").write(to: url, options: .withoutOverwriting)
        reload()
        return url
    }

    /// Reads the folder again. The watcher calls this; it posts only if something changed.
    public func reload() {
        let before = entries
        load()
        guard entries != before else { return }
        updateCurrent()
        changed()
    }

    private func load() {
        guard let themesFolder else { return }
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: themesFolder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        var found: [String: (data: Data?, entry: ThemeEntry)] = [:]
        let wanted = DesignTokens.shared.customTheme.fileExtension
        for url in urls where url.pathExtension.lowercased() == wanted {
            let id = url.lastPathComponent
            let data = try? Data(contentsOf: url)
            let old = files[id]
            // Unchanged files are not parsed again.
            if let old, let data, old.data == data {
                found[id] = old
                continue
            }
            let entry: ThemeEntry
            do {
                let theme = try Theme(contentsOf: url)
                entry = ThemeEntry(id: id, name: theme.name, theme: theme, problem: nil)
            } catch {
                entry = ThemeEntry(
                    id: id, name: old?.entry.name ?? url.deletingPathExtension().lastPathComponent,
                    theme: old?.entry.theme, problem: error)
            }
            found[id] = (data, entry)
        }
        files = found
        entries = Self.builtInEntries + found.values.map(\.entry).sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private func updateCurrent() {
        let next: Theme
        if let entry = entries.first(where: { $0.id == selectedThemeID }) {
            // A file that has never loaded does not replace what is on screen.
            guard let theme = entry.theme else { return }
            next = theme
        } else {
            next = .standard
        }
        guard next != current else { return }
        current = next
        cache.removeAll()
    }

    private func changed() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}

/// File-level FSEvents for one folder, so both atomic saves and writes in place are seen.
private final class FolderWatcher {
    private final class Handler: Sendable {
        let call: @MainActor @Sendable () -> Void
        init(_ call: @escaping @MainActor @Sendable () -> Void) { self.call = call }
    }

    private let stream: FSEventStreamRef

    init?(_ folder: URL, onChange: @escaping @MainActor @Sendable () -> Void) {
        let handler = Unmanaged.passRetained(Handler(onChange))
        var context = FSEventStreamContext(
            version: 0, info: handler.toOpaque(), retain: nil,
            release: { info in
                if let info { Unmanaged<Handler>.fromOpaque(info).release() }
            },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            // The stream delivers on the main queue.
            MainActor.assumeIsolated { handler.call() }
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [folder.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer))
        else {
            handler.release()
            return nil
        }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
