import AppKit

/// Folders the user has given access to, kept as security-scoped bookmarks.
@MainActor
enum FolderAccess {
    private static let key = "folderBookmarks"
    private static let lastKey = "lastFolder"

    /// Starts access to every remembered folder, once, at launch.
    static func restore() {
        var bookmarks = stored
        for (path, data) in bookmarks {
            var stale = false
            guard let url = try? URL(
                resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
                url.startAccessingSecurityScopedResource()
            else { continue }
            if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope) {
                bookmarks[path] = fresh
            }
        }
        Preferences.defaults.set(bookmarks, forKey: key)
    }

    /// Call with a folder the user just chose in an open panel.
    static func remember(_ folder: URL) {
        guard let data = try? folder.bookmarkData(options: .withSecurityScope) else { return }
        var bookmarks = stored
        bookmarks[folder.standardizedFileURL.path] = data
        Preferences.defaults.set(bookmarks, forKey: key)
    }

    /// Remembers the folder the user chose, if it gives access to the one that was asked for.
    @discardableResult
    static func accept(_ chosen: URL, for folder: URL) -> Bool {
        let chosenPath = chosen.resolvingSymlinksInPath().path
        let needed = folder.resolvingSymlinksInPath().path
        guard needed == chosenPath || needed.hasPrefix(chosenPath.hasSuffix("/") ? chosenPath : chosenPath + "/")
        else { return false }
        remember(chosen)
        return true
    }

    /// The folder new windows show in their sidebar.
    static var lastFolder: URL? {
        get { Preferences.defaults.string(forKey: lastKey).map { URL(filePath: $0, directoryHint: .isDirectory) } }
        set { Preferences.defaults.set(newValue?.path, forKey: lastKey) }
    }

    private static var stored: [String: Data] {
        Preferences.defaults.dictionary(forKey: key) as? [String: Data] ?? [:]
    }

    /// The system panel for giving access to one folder, already there. `answered` always
    /// runs, with whether access was given.
    static func request(_ folder: URL, for window: NSWindow, then answered: @escaping @MainActor (Bool) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        panel.message = "Choose “\(folder.lastPathComponent)” to let MD Viewer save files in it."
        panel.prompt = "Allow"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let chosen = panel.url else { return answered(false) }
            answered(accept(chosen, for: folder))
        }
    }
}
