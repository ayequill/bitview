import AppKit
import MDViewerKit

/// The headings of the open document.
final class OutlineSidebarController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    var onSelect: ((OutlineItem) -> Void)?
    var items: [OutlineItem] = [] {
        didSet {
            guard isViewLoaded, items != oldValue else { return }
            reload()
        }
    }
    var current: Int? {
        didSet { if isViewLoaded, current != oldValue { selectCurrent() } }
    }

    let tableView = SidebarListView()
    let emptyState = EmptyStateView()
    private let scrollView = NSScrollView()
    private var headerTop: NSLayoutConstraint?

    /// The inspector reports no safe area under the toolbar, so measure it.
    override func viewDidLayout() {
        super.viewDidLayout()
        guard let window = view.window else { return }
        let toolbar = window.frame.height - window.contentLayoutRect.maxY
        headerTop?.constant = toolbar + 8
    }

    override func loadView() {
        let metrics = DesignTokens.shared.window.sidebarRow
        view = NSView(frame: NSRect(x: 0, y: 0, width: DesignTokens.shared.window.outlineSidebar.width, height: 600))

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("title"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .inset
        tableView.backgroundColor = .clear
        tableView.rowSizeStyle = .custom
        tableView.rowHeight = metrics.height
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(clicked(_:))
        tableView.onReturn = { [weak self] in self?.choose(row: self?.tableView.selectedRow ?? -1) }
        tableView.setAccessibilityLabel("Outline")

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false

        let header = NSTextField(labelWithString: "Outline")
        header.font = .systemFont(ofSize: metrics.headerSize, weight: .semibold)
        header.textColor = .secondaryLabelColor

        for subview in [header, scrollView, emptyState] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        let top = header.topAnchor.constraint(equalTo: view.topAnchor, constant: 8)
        headerTop = top
        NSLayoutConstraint.activate([
            top,
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyState.topAnchor.constraint(equalTo: view.topAnchor),
            emptyState.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyState.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        emptyState.show(title: "No Headings", text: "Start a line with # to add one.")
        reload()
    }

    private func reload() {
        tableView.reloadData()
        emptyState.isHidden = !items.isEmpty
        scrollView.isHidden = items.isEmpty
        selectCurrent()
    }

    private func selectCurrent() {
        guard let current, items.indices.contains(current) else {
            tableView.deselectAll(nil)
            return
        }
        tableView.selectRowIndexes([current], byExtendingSelection: false)
        tableView.scrollRowToVisible(current)
    }

    @objc private func clicked(_ sender: Any?) {
        choose(row: tableView.clickedRow)
    }

    func choose(row: Int) {
        guard items.indices.contains(row) else { return }
        onSelect?(items[row])
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let identifier = NSUserInterfaceItemIdentifier("heading")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? OutlineCell ?? OutlineCell(identifier)
        cell.textField?.stringValue = item.title
        cell.indent?.constant = CGFloat(item.level - 1) * DesignTokens.shared.window.sidebarRow.indent + 2
        cell.toolTip = item.title
        return cell
    }

    private final class OutlineCell: NSTableCellView {
        var indent: NSLayoutConstraint?

        init(_ identifier: NSUserInterfaceItemIdentifier) {
            super.init(frame: .zero)
            self.identifier = identifier
            let text = NSTextField(labelWithString: "")
            text.font = .systemFont(ofSize: DesignTokens.shared.window.sidebarRow.textSize)
            text.lineBreakMode = .byTruncatingTail
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            text.translatesAutoresizingMaskIntoConstraints = false
            addSubview(text)
            textField = text
            let indent = text.leadingAnchor.constraint(equalTo: leadingAnchor)
            self.indent = indent
            NSLayoutConstraint.activate([
                indent,
                text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
                text.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }
    }
}

/// Return chooses the selected row.
final class SidebarListView: NSTableView {
    var onReturn: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            onReturn?()
        } else {
            super.keyDown(with: event)
        }
    }
}
