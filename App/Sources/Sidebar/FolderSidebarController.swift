import AppKit
import MDViewerKit

@MainActor
protocol FolderSidebarDelegate: AnyObject {
    func folderSidebar(open file: URL, inNewTab: Bool, focusPage: Bool)
    func folderSidebarChooseFolder()
}

/// The source list of a folder's Markdown files.
final class FolderSidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    weak var delegate: (any FolderSidebarDelegate)?
    private(set) var folder: URL?
    private(set) var root: FolderNode?
    /// The scan in progress, if any.
    private(set) var scanTask: Task<Void, Never>?

    let outlineView = SidebarOutlineView()
    let emptyState = EmptyStateView()
    private let header = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private var watcher: TreeWatcher?
    private var currentFile: URL?

    override func loadView() {
        let metrics = DesignTokens.shared.window.sidebarRow
        view = NSView(frame: NSRect(x: 0, y: 0, width: DesignTokens.shared.window.folderSidebar.width, height: 600))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.rowSizeStyle = .custom
        outlineView.rowHeight = metrics.height
        outlineView.intercellSpacing = NSSize(width: 0, height: 0)
        outlineView.indentationPerLevel = metrics.indent
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(clicked(_:))
        outlineView.onReturn = { [weak self] in self?.openSelection() }
        outlineView.setAccessibilityLabel("Folder")
        let menu = NSMenu()
        menu.delegate = self
        outlineView.menu = menu

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        header.font = .systemFont(ofSize: metrics.headerSize, weight: .semibold)
        header.textColor = .secondaryLabelColor
        header.lineBreakMode = .byTruncatingMiddle
        header.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for subview in [header, scrollView, emptyState] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            header.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyState.topAnchor.constraint(equalTo: view.topAnchor),
            emptyState.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyState.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        update()
    }

    // MARK: Folder

    func show(folder: URL?) {
        _ = view
        guard folder != self.folder else { return }
        self.folder = folder
        root = nil
        outlineView.reloadData()
        watcher = folder.flatMap { folder in
            TreeWatcher(folder) { [weak self] in self?.rescan() }
        }
        update()
        rescan()
    }

    private func rescan() {
        scanTask?.cancel()
        guard let folder else { return }
        scanTask = Task { [weak self] in
            let scan = Task.detached(priority: .userInitiated) { FolderNode.scan(folder) }
            let node = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            guard !Task.isCancelled, let self else { return }
            show(node)
        }
    }

    private func show(_ node: FolderNode?) {
        let expanded = expandedPaths
        let selected = (outlineView.item(atRow: outlineView.selectedRow) as? FolderNode)?.url
        root = node
        outlineView.reloadData()
        expand(expanded, under: node)
        reveal(currentFile ?? selected)
        update()
    }

    private var expandedPaths: Set<String> {
        var paths: Set<String> = []
        for row in 0..<outlineView.numberOfRows {
            if let node = outlineView.item(atRow: row) as? FolderNode, outlineView.isItemExpanded(node) {
                paths.insert(node.url.path)
            }
        }
        return paths
    }

    private func expand(_ paths: Set<String>, under node: FolderNode?) {
        guard !paths.isEmpty else { return }
        for child in node?.children ?? [] where child.isFolder && paths.contains(child.url.path) {
            outlineView.expandItem(child)
            expand(paths, under: child)
        }
    }

    private func update() {
        let name = folder?.lastPathComponent ?? ""
        header.stringValue = name
        header.isHidden = folder == nil
        let choose = #selector(chooseFolder(_:))
        var isEmpty = false
        if folder == nil {
            isEmpty = true
            emptyState.show(
                title: "No Folder Open", text: "Open a folder to see its Markdown files here.",
                button: ("Open Folder…", self, choose))
        } else if let root, root.children?.isEmpty == true {
            isEmpty = true
            emptyState.show(
                title: "No Markdown Files", text: "“\(name)” has no files ending in .md.",
                button: ("Open Another Folder…", self, choose))
        } else if root == nil, let folder, !FileManager.default.fileExists(atPath: folder.path) {
            isEmpty = true
            emptyState.show(
                title: "Folder Not Found", text: "“\(name)” was moved or deleted.",
                button: ("Open Another Folder…", self, choose))
        }
        emptyState.isHidden = !isEmpty
        scrollView.isHidden = isEmpty
    }

    @objc private func chooseFolder(_ sender: Any?) {
        delegate?.folderSidebarChooseFolder()
    }

    // MARK: Selection

    /// Keeps the open file selected, with its folders expanded.
    func reveal(_ file: URL?) {
        currentFile = file
        guard let file, let path = root?.path(to: file), let node = path.last else {
            outlineView.deselectAll(nil)
            return
        }
        for folder in path.dropLast() { outlineView.expandItem(folder) }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else { return }
        outlineView.selectRowIndexes([row], byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
    }

    @objc private func clicked(_ sender: Any?) {
        guard let node = outlineView.item(atRow: outlineView.clickedRow) as? FolderNode, !node.isFolder else { return }
        let newTab = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        delegate?.folderSidebar(open: node.url, inNewTab: newTab, focusPage: false)
    }

    private func openSelection() {
        guard let node = outlineView.item(atRow: outlineView.selectedRow) as? FolderNode else { return }
        if node.isFolder {
            outlineView.isItemExpanded(node) ? outlineView.collapseItem(node) : outlineView.expandItem(node)
        } else {
            delegate?.folderSidebar(open: node.url, inNewTab: false, focusPage: true)
        }
    }

    // MARK: Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let node = outlineView.item(atRow: outlineView.clickedRow) as? FolderNode else { return }
        var actions: [(String, Selector)] = [
            ("Show in Finder", #selector(showInFinder(_:))), ("Copy Path", #selector(copyPath(_:))),
        ]
        if !node.isFolder { actions.insert(("Open in New Tab", #selector(openInNewTab(_:))), at: 0) }
        for (title, action) in actions {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = node.url
        }
    }

    @objc private func openInNewTab(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderSidebar(open: url, inNewTab: true, focusPage: false)
    }

    @objc private func showInFinder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func copyPath(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    // MARK: Outline view

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        ((item as? FolderNode) ?? root)?.children?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? FolderNode) ?? root)!.children![index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FolderNode)?.isFolder == true
    }

    func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String? {
        (item as? FolderNode)?.name
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FolderNode else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("cell")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView
            ?? Self.makeCell(identifier)
        let symbols = DesignTokens.shared.window.symbols
        cell.textField?.stringValue = node.name
        cell.imageView?.image = NSImage(
            systemSymbolName: node.isFolder ? symbols.folder : symbols.file, accessibilityDescription: nil)
        cell.toolTip = node.name
        return cell
    }

    private static func makeCell(_ identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let metrics = DesignTokens.shared.window.sidebarRow
        let cell = NSTableCellView()
        cell.identifier = identifier
        let image = NSImageView()
        image.contentTintColor = .secondaryLabelColor
        image.symbolConfiguration = .init(pointSize: metrics.textSize, weight: .regular)
        let text = NSTextField(labelWithString: "")
        text.font = .systemFont(ofSize: metrics.textSize)
        text.lineBreakMode = .byTruncatingMiddle
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for subview in [image, text] as [NSView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(subview)
        }
        cell.imageView = image
        cell.textField = text
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            image.widthAnchor.constraint(equalToConstant: metrics.iconSize),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// Return opens the selected row. Arrows and type select are the system's.
final class SidebarOutlineView: NSOutlineView {
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
        } else {
            super.keyDown(with: event)
        }
    }
}
