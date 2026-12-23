import AppKit
import MDViewerKit
import UniformTypeIdentifiers

/// One window: the folder sidebar, the page and the outline. It normally shows one document,
/// and can show another one in place. Opened from a folder, it can start with none.
final class DocumentWindowController: NSWindowController {
    /// Builds the page.
    static var makeEditor: () -> any PageEditor = { LivePageEditor() }
    /// Windows with no document are not retained by one.
    private static var loose: Set<DocumentWindowController> = []

    private static var metrics: WindowTokens { DesignTokens.shared.window }
    private static let minimumPageWidth: CGFloat = 420

    let editor: any PageEditor
    let page: PageViewController
    let folderSidebar = FolderSidebarController()
    let outlineSidebar = OutlineSidebarController()
    let folderItem: NSSplitViewItem
    let outlineItem: NSSplitViewItem
    private let splitController = NSSplitViewController()

    private(set) var folder: URL?
    private var shownURL: URL?
    private var viewOptions: NSPopover?

    private var markdownDocument: MarkdownDocument? { document as? MarkdownDocument }

    init(editor: (any PageEditor)? = nil) {
        let editor = editor ?? Self.makeEditor()
        self.editor = editor
        page = PageViewController(editor: editor)
        folderItem = NSSplitViewItem(sidebarWithViewController: folderSidebar)
        outlineItem = NSSplitViewItem(inspectorWithViewController: outlineSidebar)

        let metrics = Self.metrics
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: metrics.defaultWidth, height: metrics.defaultHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        super.init(window: window)

        for (item, sidebar) in [(folderItem, metrics.folderSidebar), (outlineItem, metrics.outlineSidebar)] {
            item.minimumThickness = sidebar.minWidth
            item.maximumThickness = sidebar.maxWidth
            item.canCollapse = true
            item.collapseBehavior = .preferResizingSplitViewWithFixedSiblings
            item.isCollapsed = true
        }
        let pageItem = NSSplitViewItem(viewController: page)
        pageItem.minimumThickness = Self.minimumPageWidth
        pageItem.titlebarSeparatorStyle = .none
        splitController.splitViewItems = [folderItem, pageItem, outlineItem]
        window.contentViewController = splitController

        window.minSize = NSSize(width: metrics.minWidth, height: metrics.minHeight)
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.tabbingIdentifier = "document"
        let toolbar = NSToolbar(identifier: "document")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.delegate = self
        window.title = "MD Viewer"

        editor.delegate = self
        editor.options = Preferences.pageOptions
        folderSidebar.delegate = self
        outlineSidebar.onSelect = { [weak self] item in self?.editor.scroll(toHeadingAt: item.location) }
        page.appearanceDidChange = { [weak self] in self?.applyTheme() }

        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(themeDidChange), name: ThemeStore.didChangeNotification, object: Preferences.themes)
        center.addObserver(
            self, selector: #selector(preferencesDidChange), name: Preferences.didChangeNotification, object: nil)

        applyTheme()
        setFolder(FolderAccess.lastFolder)
        // New windows open the sidebars as the last one had them.
        folderItem.isCollapsed = !Preferences.showsFolderSidebar
        outlineItem.isCollapsed = !Preferences.showsOutline
        setDefaultFrame()
        page.showsEmptyPage(true)
        Self.loose.insert(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setDefaultFrame() {
        guard let window else { return }
        let metrics = Self.metrics
        var size = NSSize(width: metrics.defaultWidth, height: metrics.defaultHeight)
        let open = [folderItem, outlineItem].filter { !$0.isCollapsed }.count
        size.width += CGFloat(open) * metrics.folderSidebar.width
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            size.height = min(size.height, visible.height - 40)
            size.width = min(size.width, visible.width)
        }
        window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false)
        window.center()
        sizeSidebars()
    }

    private func sizeSidebars() {
        let splitView = splitController.splitView
        splitView.layoutSubtreeIfNeeded()
        if !folderItem.isCollapsed {
            splitView.setPosition(Self.metrics.folderSidebar.width, ofDividerAt: 0)
        }
        if !outlineItem.isCollapsed {
            splitView.setPosition(splitView.bounds.width - Self.metrics.outlineSidebar.width, ofDividerAt: 1)
        }
    }

    // MARK: Document

    override var document: AnyObject? {
        didSet {
            if document !== oldValue, let document = document as? MarkdownDocument { show(content: document) }
        }
    }

    private func show(content document: MarkdownDocument) {
        Self.loose.remove(self)
        shownURL = document.fileURL
        page.showsEmptyPage(false)
        page.showBar(nil)
        document.chooseUndoManager()
        editor.show(PageContent(
            text: document.textStorage,
            undoManager: document.undoManager!,
            folder: document.fileURL?.deletingLastPathComponent(),
            lineEnding: document.file.lineEnding,
            startsEditing: document.fileURL == nil && document.textStorage.length == 0))

        guard let window else { return }
        if let url = document.fileURL {
            if !window.isVisible, let frame = Preferences.windowFrame(for: url) {
                window.setFrame(from: frame)
                shouldCascadeWindows = false
                sizeSidebars()
            }
            window.layoutIfNeeded()
            editor.scrollLocation = Preferences.scrollLocation(for: url)
        }
        window.initialFirstResponder = page.view
        if document.fileURL == nil {
            editor.beginEditing()
        }
        window.invalidateRestorableState()
        folderSidebar.reveal(document.fileURL)
        documentStateDidChange()
    }

    /// Text that belongs to no file, such as Help.
    func show(readOnly text: String, title: String) {
        window?.title = title
        window?.isRestorable = false
        folderItem.isCollapsed = true
        outlineItem.isCollapsed = true
        page.showsEmptyPage(false)
        editor.show(PageContent(
            text: NSTextStorage(string: text), undoManager: UndoManager(),
            folder: nil, lineEnding: .lf, isEditable: false))
    }

    /// Keeps the subtitle, the bar and the sidebar in step with the document.
    func documentStateDidChange() {
        guard let document = markdownDocument, let window else { return }
        window.subtitle = document.subtitle
        if document.fileURL != shownURL {
            shownURL = document.fileURL
            editor.documentFolder = document.fileURL?.deletingLastPathComponent()
            folderSidebar.reveal(document.fileURL)
        }
        page.showBar(barContent(for: document))
    }

    private func barContent(for document: MarkdownDocument) -> BarContent? {
        let symbols = Self.metrics.symbols
        switch document.problem {
        case nil:
            return nil
        case .changedOnDisk:
            return BarContent(
                symbol: symbols.changedOnDisk, message: "Another app changed this file while you were editing.",
                buttons: [
                    .init(title: "Use Version on Disk") { [weak document] in document?.useVersionOnDisk() },
                    .init(title: "Keep Mine") { [weak document] in document?.keepMine() },
                ])
        case .deleted:
            return BarContent(
                symbol: symbols.missingFile, message: "This file was deleted. Your copy is still open.",
                buttons: [.init(title: "Save As…") { [weak document] in document?.saveAs(nil) }])
        case .needsPermission(let folder):
            return BarContent(
                symbol: symbols.permission,
                message: "This change is not saved. MD Viewer needs access to “\(folder.lastPathComponent)”.",
                buttons: [
                    .init(title: "Allow Access…") { [weak self, weak document] in
                        guard let window = self?.window else { return }
                        FolderAccess.request(folder, for: window) { if $0 { document?.retrySave() } }
                    },
                ])
        }
    }

    override func synchronizeWindowTitleWithDocumentName() {
        super.synchronizeWindowTitleWithDocumentName()
        documentStateDidChange()
    }

    private func rememberPlace() {
        guard let window, let url = markdownDocument?.fileURL else { return }
        Preferences.setWindowFrame(window.frameDescriptor, for: url)
        Preferences.setScrollLocation(editor.scrollLocation, for: url)
    }

    // MARK: Appearance

    private func applyTheme() {
        guard let window else { return }
        let theme = Preferences.themes.resolved(for: page.viewIfLoaded?.effectiveAppearance ?? window.effectiveAppearance)
        window.backgroundColor = theme[ColorRole.page]
        page.apply(theme)
    }

    @objc private func themeDidChange(_ notification: Notification) {
        applyTheme()
    }

    @objc private func preferencesDidChange(_ notification: Notification) {
        editor.options = Preferences.pageOptions
    }

    // MARK: Folder and sidebars

    func setFolder(_ folder: URL?) {
        self.folder = folder
        folderSidebar.show(folder: folder)
        folderSidebar.reveal(markdownDocument?.fileURL)
        if document == nil { window?.title = folder?.lastPathComponent ?? "MD Viewer" }
    }

    @objc func openFolder(_ sender: Any?) {
        guard let window else { return }
        let panel = Self.folderPanel()
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            adopt(folder: url)
        }
    }

    static func folderPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open"
        return panel
    }

    /// Shows a folder the user just chose.
    func adopt(folder url: URL) {
        FolderAccess.remember(url)
        FolderAccess.lastFolder = url
        setFolder(url)
        setSidebar(folderItem, open: true)
    }

    @objc func toggleFolderSidebar(_ sender: Any?) {
        setSidebar(folderItem, open: folderItem.isCollapsed)
    }

    @objc func toggleOutline(_ sender: Any?) {
        setSidebar(outlineItem, open: outlineItem.isCollapsed)
    }

    func setSidebar(_ item: NSSplitViewItem, open: Bool) {
        guard let window else { return }
        let other = item === folderItem ? outlineItem : folderItem
        // Too narrow for both and a readable page: the other one gives way.
        if open, !other.isCollapsed, let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            let width = Self.metrics.folderSidebar.width
            let room = min(visible.width, window.frame.width + width) - other.viewController.view.frame.width - width
            if room < Self.minimumPageWidth {
                other.isCollapsed = true
                remember(other)
            }
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !window.isVisible {
            item.isCollapsed = !open
        } else {
            let motion = DesignTokens.shared.motion.sidebar
            NSAnimationContext.runAnimationGroup { context in
                context.duration = (open ? motion.duration : motion.exit) ?? 0
                item.animator().isCollapsed = !open
            }
        }
        if item === folderItem { Preferences.showsFolderSidebar = open } else { Preferences.showsOutline = open }
        updateToolbar(folderOpen: item === folderItem ? open : !folderItem.isCollapsed,
                      outlineOpen: item === outlineItem ? open : !outlineItem.isCollapsed)
    }

    private func remember(_ item: NSSplitViewItem) {
        if item === folderItem {
            Preferences.showsFolderSidebar = !item.isCollapsed
        } else {
            Preferences.showsOutline = !item.isCollapsed
        }
    }

    private func updateToolbar(folderOpen: Bool, outlineOpen: Bool) {
        for item in window?.toolbar?.items ?? [] {
            if item.itemIdentifier == .folderSidebar {
                item.toolTip = folderOpen ? "Hide Folder" : "Show Folder"
            } else if item.itemIdentifier == .outlineSidebar {
                item.toolTip = outlineOpen ? "Hide Outline" : "Show Outline"
            }
        }
    }

    // MARK: Opening in this window

    /// Shows `next` here. Edits to the current document are saved first; if they cannot be,
    /// `next` opens in a new tab instead.
    func show(_ next: MarkdownDocument, inNewTab: Bool, then shown: @escaping @MainActor (DocumentWindowController) -> Void) {
        if let existing = next.windowControllers.first as? DocumentWindowController {
            next.showWindows()
            return shown(existing)
        }
        guard let current = markdownDocument else {
            next.addWindowController(self)
            return shown(self)
        }
        if inNewTab {
            return shown(addTab(next))
        }
        current.commitPendingText()
        guard current.isDocumentEdited || current.hasUnsavedText else {
            replace(current, with: next)
            return shown(self)
        }
        guard current.problem == nil, current.fileURL != nil else { return shown(addTab(next)) }
        current.autosave(withImplicitCancellability: false) { [self] error in
            MainActor.assumeIsolated {
                if error == nil, !current.hasUnsavedText {
                    replace(current, with: next)
                    shown(self)
                } else {
                    shown(addTab(next))
                }
            }
        }
    }

    private func replace(_ current: MarkdownDocument, with next: MarkdownDocument) {
        rememberPlace()
        current.removeWindowController(self)
        next.addWindowController(self)
        if current.windowControllers.isEmpty { current.close() }
    }

    @discardableResult
    private func addTab(_ document: MarkdownDocument) -> DocumentWindowController {
        document.makeWindowControllers()
        let controller = document.windowControllers.first as! DocumentWindowController
        controller.setFolder(folder)
        if let tab = controller.window {
            window?.addTabbedWindow(tab, ordered: .above)
        }
        document.showWindows()
        return controller
    }

    /// Makes the tab bar's + button work.
    override func newWindowForTab(_ sender: Any?) {
        do {
            guard let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(false) as? MarkdownDocument
            else { return }
            addTab(document)
        } catch {
            presentError(error)
        }
    }

    // MARK: Links

    /// Follows a link from the page. Nothing but web and mail links leaves the app, and no
    /// file is ever run.
    func follow(_ destination: String) {
        if destination.hasPrefix("#") {
            let wanted = Self.slug(String(destination.dropFirst()).removingPercentEncoding ?? "")
            if let heading = outlineSidebar.items.first(where: { Self.slug($0.title) == wanted }) {
                editor.scroll(toHeadingAt: heading.location)
            }
            return
        }
        if let url = URL(string: destination), let scheme = url.scheme?.lowercased(), scheme != "file" {
            if ["http", "https", "mailto"].contains(scheme) { NSWorkspace.shared.open(url) }
            return
        }
        let path = String(destination.prefix { $0 != "#" })
        let folder = markdownDocument?.fileURL?.deletingLastPathComponent()
        let target = URL(string: destination).flatMap { $0.isFileURL ? $0 : nil }
            ?? URL(filePath: path.removingPercentEncoding ?? path, relativeTo: folder).standardizedFileURL
        guard FileManager.default.fileExists(atPath: target.path) else {
            let alert = NSAlert()
            alert.messageText = "“\(target.lastPathComponent)” can’t be found"
            alert.informativeText = "The link points to a file that is not there."
            alert.addButton(withTitle: "OK")
            if let window { alert.beginSheetModal(for: window) }
            return
        }
        if FolderNode.markdownExtensions.contains(target.pathExtension.lowercased()) {
            NSDocumentController.shared.openDocument(withContentsOf: target, display: true) { _, _, _ in }
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([target])
        }
    }

    private static func slug(_ title: String) -> String {
        String(title.lowercased().compactMap { character in
            if character == " " || character == "-" { return "-" }
            return character.isLetter || character.isNumber || character == "_" ? character : nil
        })
    }

    // MARK: Commands

    @objc func performFormat(_ sender: NSMenuItem) {
        editor.perform(MainMenu.formatCommands[sender.tag])
    }

    @objc func insertImage(_ sender: Any?) {
        guard let window, let folder = markdownDocument?.fileURL?.deletingLastPathComponent() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.directoryURL = folder
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            editor.perform(.insertImage(path: Self.relativePath(of: url, from: folder)))
        }
    }

    /// A link destination for `file`, relative to `folder` and percent-encoded.
    static func relativePath(of file: URL, from folder: URL) -> String {
        let base = folder.standardizedFileURL.pathComponents
        let target = file.standardizedFileURL.pathComponents
        let shared = zip(base, target).prefix { $0 == $1 }.count
        let parts = Array(repeating: "..", count: base.count - shared) + target.dropFirst(shared)
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))
        let path = parts.joined(separator: "/")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    @objc func performPageFind(_ sender: NSMenuItem) {
        guard let action = NSTextFinder.Action(rawValue: sender.tag) else { return }
        editor.perform(find: action)
    }

    private func headingIndex(step: Int) -> Int? {
        let next = outlineSidebar.current.map { $0 + step } ?? (step > 0 ? 0 : -1)
        return outlineSidebar.items.indices.contains(next) ? next : nil
    }

    @objc func nextHeading(_ sender: Any?) {
        if let index = headingIndex(step: 1) { goToHeading(index) }
    }

    @objc func previousHeading(_ sender: Any?) {
        if let index = headingIndex(step: -1) { goToHeading(index) }
    }

    private func goToHeading(_ index: Int) {
        outlineSidebar.current = index
        editor.scroll(toHeadingAt: outlineSidebar.items[index].location)
    }

    @objc func showInFinder(_ sender: Any?) {
        guard let url = markdownDocument?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc func exportPDF(_ sender: Any?) {
        export(.pdf, type: .pdf)
    }

    @objc func exportHTML(_ sender: Any?) {
        export(.html, type: .html)
    }

    private func export(_ format: PageExport, type: UTType) {
        guard let window, let document = markdownDocument else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        let name = document.fileURL?.deletingPathExtension().lastPathComponent ?? document.displayName ?? "Untitled"
        panel.nameFieldStringValue = name + ".\(format.rawValue)"
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                let alert = NSAlert()
                alert.addButton(withTitle: "OK")
                do {
                    let missing = try await editor.export(format, to: url)
                    guard !missing.isEmpty else { return }
                    alert.messageText = "Exported without \(missing.count) image\(missing.count == 1 ? "" : "s")"
                    alert.informativeText = missing.joined(separator: "\n")
                } catch {
                    alert.messageText = "“\(url.lastPathComponent)” can’t be saved"
                    alert.informativeText = error.localizedDescription
                }
                await alert.beginSheetModal(for: window)
            }
        }
    }

    @objc func showViewOptions(_ sender: Any?) {
        if let viewOptions, viewOptions.isShown { return viewOptions.performClose(sender) }
        guard let item = window?.toolbar?.items.first(where: { $0.itemIdentifier == .viewOptions }) else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = ViewOptionsController()
        popover.show(relativeTo: item)
        viewOptions = popover
    }

    /// F6 and ⇧F6 move between the folder, the page, the outline and the bar.
    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 97, let window else { return super.keyDown(with: event) }
        var stops: [(container: NSView, focus: () -> Void)] = []
        if !folderItem.isCollapsed {
            stops.append((folderSidebar.view, { window.makeFirstResponder(self.folderSidebar.outlineView) }))
        }
        stops.append((editor.view, { self.editor.takeFocus() }))
        if !outlineItem.isCollapsed {
            stops.append((outlineSidebar.view, { window.makeFirstResponder(self.outlineSidebar.tableView) }))
        }
        if let bar = page.bar, let button = bar.buttons.first {
            stops.append((bar, { window.makeFirstResponder(button) }))
        }
        let focused = window.firstResponder as? NSView
        let step = event.modifierFlags.contains(.shift) ? -1 : 1
        let current = stops.firstIndex { focused?.isDescendant(of: $0.container) == true }
        let next = current.map { ($0 + step + stops.count) % stops.count } ?? 0
        stops[next].focus()
    }
}

// MARK: Validation

extension DocumentWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let hasDocument = document != nil
        switch menuItem.action {
        case #selector(toggleFolderSidebar):
            menuItem.title = folderItem.isCollapsed ? "Show Folder" : "Hide Folder"
            return true
        case #selector(toggleOutline):
            menuItem.title = outlineItem.isCollapsed ? "Show Outline" : "Hide Outline"
            return true
        case #selector(performFormat):
            let state = hasDocument ? editor.state(of: MainMenu.formatCommands[menuItem.tag]) : nil
            menuItem.state = state ?? .off
            return state != nil
        case #selector(insertImage):
            return markdownDocument?.fileURL != nil && editor.state(of: .insertImage(path: "")) != nil
        case #selector(performPageFind):
            guard hasDocument, let action = NSTextFinder.Action(rawValue: menuItem.tag) else { return false }
            return editor.canPerform(find: action)
        case #selector(nextHeading):
            return headingIndex(step: 1) != nil
        case #selector(previousHeading):
            return headingIndex(step: -1) != nil
        case #selector(copyDocumentAsMarkdown), #selector(copyDocumentAsPlainText):
            return editor.hasSource
        case #selector(exportPDF), #selector(exportHTML):
            return hasDocument && editor.canExport
        case #selector(showInFinder):
            return markdownDocument?.fileURL != nil
        default:
            return true
        }
    }
}

// MARK: Window

extension DocumentWindowController: NSWindowDelegate {
    /// Sharing the document's undo manager is what marks it edited and drives autosave.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        markdownDocument?.undoManager
    }

    func windowDidBecomeKey(_ notification: Notification) {
        markdownDocument?.checkDisk()
    }

    func windowDidMove(_ notification: Notification) {
        if window?.isVisible == true { rememberPlace() }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        rememberPlace()
    }

    func windowWillClose(_ notification: Notification) {
        rememberPlace()
        viewOptions?.close()
        Self.loose.remove(self)
    }
}

// MARK: Toolbar

private extension NSToolbarItem.Identifier {
    static let folderSidebar = Self("folderSidebar")
    static let copyDocument = Self("copyDocument")
    static let viewOptions = Self("viewOptions")
    static let outlineSidebar = Self("outlineSidebar")
}

extension DocumentWindowController: NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // Items before the tracking separator sit in the folder sidebar, at its trailing edge.
        [.flexibleSpace, .folderSidebar, .sidebarTrackingSeparator, .flexibleSpace, .copyDocument, .viewOptions,
         .outlineSidebar, .inspectorTrackingSeparator]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        if identifier == .copyDocument { return CopyDocumentItem(identifier: identifier, target: self) }
        let symbols = Self.metrics.symbols
        let item = NSToolbarItem(itemIdentifier: identifier)
        let (symbol, label, tooltip, action): (String, String, String, Selector)
        switch identifier {
        case .folderSidebar:
            (symbol, label, action) = (symbols.folderSidebar, "Folder", #selector(toggleFolderSidebar))
            tooltip = folderItem.isCollapsed ? "Show Folder" : "Hide Folder"
        case .viewOptions:
            (symbol, label, action) = (symbols.viewOptions, "View Options", #selector(showViewOptions))
            tooltip = "View Options"
        case .outlineSidebar:
            (symbol, label, action) = (symbols.outline, "Outline", #selector(toggleOutline))
            tooltip = outlineItem.isCollapsed ? "Show Outline" : "Hide Outline"
        default:
            return nil
        }
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.label = label
        item.toolTip = tooltip
        item.target = self
        item.action = action
        item.isBordered = true
        return item
    }
}

// MARK: Sidebar and page

extension DocumentWindowController: FolderSidebarDelegate {
    func folderSidebar(open file: URL, inNewTab: Bool, focusPage: Bool) {
        if !inNewTab, markdownDocument?.fileURL?.standardizedFileURL == file.standardizedFileURL {
            if focusPage { editor.takeFocus() }
            return
        }
        NSDocumentController.shared.openDocument(withContentsOf: file, display: false) { document, _, _ in
            MainActor.assumeIsolated {
                guard let document = document as? MarkdownDocument else {
                    return self.folderSidebar.reveal(self.markdownDocument?.fileURL)
                }
                self.show(document, inNewTab: inNewTab) { controller in
                    if focusPage { controller.editor.takeFocus() }
                }
            }
        }
    }

    func folderSidebarChooseFolder() {
        openFolder(nil)
    }
}

extension DocumentWindowController: PageEditorDelegate {
    func pageEditor(_ editor: any PageEditor, didUpdateOutline items: [OutlineItem]) {
        outlineSidebar.items = items
    }

    func pageEditor(_ editor: any PageEditor, didChangeCurrentHeading index: Int?) {
        outlineSidebar.current = index
    }

    func pageEditor(_ editor: any PageEditor, openLink destination: String) {
        follow(destination)
    }

    func pageEditor(_ editor: any PageEditor, needsAccessTo folder: URL) {
        guard let window else { return }
        FolderAccess.request(folder, for: window) { [weak self] in if $0 { self?.imageAccessGranted() } }
    }

    func imageAccessGranted() {
        editor.reloadImages()
    }
}
