import AppKit
import MDViewerKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: SettingsWindowController?
    private weak var help: DocumentWindowController?
    private weak var acknowledgements: DocumentWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        FolderAccess.restore()
        Preferences.applyAppearance()
        MainMenu.install(in: NSApp, delegate: self)
        NotificationCenter.default.addObserver(
            self, selector: #selector(themeDidChange), name: ThemeStore.didChangeNotification, object: Preferences.themes)
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    @objc private func themeDidChange(_ notification: Notification) {
        Preferences.applyAppearance()
    }

    // MARK: Commands without a window

    @objc func showSettings(_ sender: Any?) {
        let controller = settings ?? SettingsWindowController()
        settings = controller
        controller.showWindow(sender)
    }

    /// Reached when no document window handles it.
    @objc func openFolder(_ sender: Any?) {
        let panel = DocumentWindowController.folderPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let controller = DocumentWindowController()
        controller.adopt(folder: url)
        controller.showWindow(sender)
    }

    @objc func showHelpDocument(_ sender: Any?) {
        show(bundled: "Help", titled: "MD Viewer Help", in: \.help, sender)
    }

    @objc func showAcknowledgements(_ sender: Any?) {
        show(bundled: "Acknowledgements", titled: "Acknowledgements", in: \.acknowledgements, sender)
    }

    /// Shows a bundled Markdown file as a read-only page, reusing its window while it is open.
    private func show(
        bundled name: String, titled title: String,
        in window: ReferenceWritableKeyPath<AppDelegate, DocumentWindowController?>, _ sender: Any?
    ) {
        if let open = self[keyPath: window] { return open.showWindow(sender) }
        guard let url = Bundle.main.url(forResource: name, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return }
        let controller = DocumentWindowController()
        controller.show(readOnly: text, title: title)
        controller.showWindow(sender)
        self[keyPath: window] = controller
    }

    // MARK: Theme, size and modes

    @objc func selectTheme(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { Preferences.themes.selectTheme(id) }
    }

    @objc func showThemesFolder(_ sender: Any?) {
        guard let folder = Preferences.themes.themesFolder else { return }
        do {
            try Preferences.themes.addSampleThemeIfEmpty()
        } catch {
            NSApp.presentError(error)
        }
        NSWorkspace.shared.open(folder)
    }

    @objc func selectAppearance(_ sender: NSMenuItem) {
        Preferences.themes.appearanceChoice = AppearanceChoice.allCases[sender.tag]
    }

    @objc func actualSize(_ sender: Any?) {
        Preferences.themes.textSize = DesignTokens.shared.textSize.default
    }

    @objc func zoomIn(_ sender: Any?) {
        Preferences.themes.textSize = DesignTokens.shared.textSize.larger(than: Preferences.themes.textSize)
    }

    @objc func zoomOut(_ sender: Any?) {
        Preferences.themes.textSize = DesignTokens.shared.textSize.smaller(than: Preferences.themes.textSize)
    }

    @objc func toggleFocusMode(_ sender: Any?) {
        Preferences.focusMode.toggle()
        ModeAnnouncement.post("Focus Mode", on: Preferences.focusMode)
    }

    @objc func toggleTypewriterMode(_ sender: Any?) {
        Preferences.typewriterMode.toggle()
        ModeAnnouncement.post("Typewriter Mode", on: Preferences.typewriterMode)
    }
}

extension AppDelegate: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let store = Preferences.themes
        let steps = DesignTokens.shared.textSize.steps
        switch menuItem.action {
        case #selector(selectTheme):
            let id = menuItem.representedObject as? String
            menuItem.state = id == store.selectedThemeID ? .on : .off
            return store.entries.contains { $0.id == id && $0.isEnabled }
        case #selector(selectAppearance):
            menuItem.state = AppearanceChoice.allCases[menuItem.tag] == store.appearanceChoice ? .on : .off
        case #selector(actualSize):
            return store.textSize != DesignTokens.shared.textSize.default
        case #selector(zoomIn):
            return store.textSize != steps.last
        case #selector(zoomOut):
            return store.textSize != steps.first
        case #selector(toggleFocusMode):
            menuItem.state = Preferences.focusMode ? .on : .off
        case #selector(toggleTypewriterMode):
            menuItem.state = Preferences.typewriterMode ? .on : .off
        default:
            break
        }
        return true
    }
}

extension AppDelegate: NSMenuDelegate {
    /// The View ▸ Theme list.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for entry in Preferences.themes.entries {
            let item = menu.addItem(withTitle: entry.menuTitle, action: #selector(selectTheme), keyEquivalent: "")
            item.representedObject = entry.id
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show Themes Folder", action: #selector(showThemesFolder), keyEquivalent: "")
    }
}
