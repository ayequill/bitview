import AppKit
import MDViewerKit
import UniformTypeIdentifiers

/// The one Settings pane.
final class SettingsWindowController: NSWindowController {
    private let appearancePopUp = NSPopUpButton()
    private let themePopUp = NSPopUpButton()
    private let sizePopUp = NSPopUpButton()
    private let spellingSwitch = NSSwitch()
    private let defaultAppButton = NSButton(title: "Open Markdown Files with MD Viewer", target: nil, action: nil)
    private let defaultAppLabel = NSTextField(labelWithString: "MD Viewer opens Markdown files.")

    private static let markdown = UTType("net.daringfireball.markdown")!

    init() {
        let metrics = DesignTokens.shared.window.settings
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: metrics.width, height: 240),
            styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "Settings"
        window.isRestorable = false
        super.init(window: window)

        for choice in ["System", "Light", "Dark"] {
            appearancePopUp.addItem(withTitle: choice)
        }
        sizePopUp.addItems(withTitles: DesignTokens.shared.textSize.steps.map(String.init))
        themePopUp.autoenablesItems = false
        for (control, action) in [
            (appearancePopUp, #selector(chooseAppearance)), (themePopUp, #selector(chooseTheme)),
            (sizePopUp, #selector(chooseSize)), (spellingSwitch, #selector(toggleSpelling)),
            (defaultAppButton, #selector(makeDefault)),
        ] as [(NSControl, Selector)] {
            control.target = self
            control.action = action
        }

        let defaultApp = NSStackView(views: [defaultAppButton, defaultAppLabel])
        let rows: [(String, NSView)] = [
            ("Appearance", appearancePopUp), ("Theme", themePopUp), ("Text size", sizePopUp),
            ("Check spelling while typing", spellingSwitch), ("Default app", defaultApp),
        ]
        let grid = NSGridView(views: rows.map { title, control in
            control.setAccessibilityLabel(title)
            return [NSTextField(labelWithString: title), control]
        })
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: metrics.width),
            grid.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            grid.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: metrics.padding),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: metrics.padding),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -metrics.padding),
        ])
        window.contentView = content
        window.setContentSize(content.fittingSize)
        window.center()

        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(refresh), name: ThemeStore.didChangeNotification, object: Preferences.themes)
        center.addObserver(self, selector: #selector(refresh), name: Preferences.didChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: NSWindow.didBecomeKeyNotification, object: window)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func refresh() {
        let store = Preferences.themes
        appearancePopUp.selectItem(at: AppearanceChoice.allCases.firstIndex(of: store.appearanceChoice) ?? 0)
        themePopUp.removeAllItems()
        for entry in store.entries {
            let item = NSMenuItem(title: entry.menuTitle, action: nil, keyEquivalent: "")
            item.representedObject = entry.id
            item.isEnabled = entry.isEnabled
            themePopUp.menu?.addItem(item)
            if entry.id == store.selectedThemeID { themePopUp.select(item) }
        }
        sizePopUp.selectItem(withTitle: "\(store.textSize)")
        spellingSwitch.state = Preferences.checksSpelling ? .on : .off
        let isDefault = NSWorkspace.shared.urlForApplication(toOpen: Self.markdown)?.standardizedFileURL
            == Bundle.main.bundleURL.standardizedFileURL
        defaultAppButton.isHidden = isDefault
        defaultAppLabel.isHidden = !isDefault
    }

    @objc private func chooseAppearance() {
        Preferences.themes.appearanceChoice = AppearanceChoice.allCases[appearancePopUp.indexOfSelectedItem]
    }

    @objc private func chooseTheme() {
        if let id = themePopUp.selectedItem?.representedObject as? String { Preferences.themes.selectTheme(id) }
    }

    @objc private func chooseSize() {
        if let size = sizePopUp.titleOfSelectedItem.flatMap(Int.init) { Preferences.themes.textSize = size }
    }

    @objc private func toggleSpelling() {
        Preferences.checksSpelling = spellingSwitch.state == .on
    }

    @objc private func makeDefault() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: Self.markdown) { [weak self] error in
            Task { @MainActor in
                if let error, (error as? CocoaError)?.code != .userCancelled { self?.presentError(error) }
                self?.refresh()
            }
        }
    }
}
