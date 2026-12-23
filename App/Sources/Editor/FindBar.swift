import AppKit
import MDViewerKit

/// The find bar over the page (spec, section 5): search field with the count inside, previous
/// and next, Replace and Done, and a second row for replacing.
final class FindBar: NSView {
    let searchField: NSSearchField = SearchField()
    let countLabel = NSTextField(labelWithString: "")
    let steps = NSSegmentedControl()
    let replaceToggle = NSButton(title: "Replace", target: nil, action: nil)
    let doneButton = NSButton(title: "Done", target: nil, action: nil)
    let replaceField: NSTextField = ReplaceField()
    let replaceButton = NSButton(title: "Replace", target: nil, action: nil)
    let replaceAllButton = NSButton(title: "Replace All", target: nil, action: nil)
    private let replaceRow = NSStackView()
    private let separator = NSBox()

    private static var metrics: WindowTokens.Bar { DesignTokens.shared.window.bar }

    var showsReplace = false {
        didSet { replaceRow.isHidden = !showsReplace }
    }

    var height: CGFloat {
        showsReplace ? Self.metrics.height + Self.metrics.replaceRowHeight : Self.metrics.height
    }

    init() {
        let metrics = Self.metrics
        super.init(frame: .zero)
        wantsLayer = true

        searchField.placeholderString = "Search"
        searchField.sendsSearchStringImmediately = true
        searchField.setAccessibilityLabel("Search")
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        searchField.addSubview(countLabel)

        steps.segmentCount = 2
        steps.trackingMode = .momentary
        for (index, (symbol, label)) in [("chevron.left", "Previous"), ("chevron.right", "Next")].enumerated() {
            steps.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: label), forSegment: index)
            steps.setToolTip(label, forSegment: index)
        }
        replaceField.placeholderString = "Replace with"
        replaceField.setAccessibilityLabel("Replace with")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let findRow = NSStackView(views: [searchField, steps, spacer, replaceToggle, doneButton])
        let replaceSpacer = NSView()
        replaceSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        replaceRow.setViews([replaceField, replaceButton, replaceAllButton, replaceSpacer], in: .leading)
        for row in [findRow, replaceRow] {
            row.spacing = metrics.itemGap
            row.edgeInsets = NSEdgeInsets(top: 0, left: metrics.paddingX, bottom: 0, right: metrics.paddingX)
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)
        }
        replaceRow.isHidden = true
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        let fieldWidths = [searchField, replaceField].map { field -> NSLayoutConstraint in
            let width = field.widthAnchor.constraint(equalToConstant: metrics.findFieldWidth)
            // A narrow window squeezes the fields before the buttons.
            width.priority = .defaultHigh
            return width
        }
        NSLayoutConstraint.activate(fieldWidths + [
            findRow.topAnchor.constraint(equalTo: topAnchor),
            findRow.heightAnchor.constraint(equalToConstant: metrics.height),
            findRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            findRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            replaceRow.topAnchor.constraint(equalTo: findRow.bottomAnchor),
            replaceRow.heightAnchor.constraint(equalToConstant: metrics.replaceRowHeight),
            replaceRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            replaceRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            countLabel.trailingAnchor.constraint(equalTo: searchField.trailingAnchor, constant: -22),
            countLabel.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// A field editor registers with the window's undo manager unless its field gives it
    /// another one. That one is the document's: searching would mark the file edited.
    private final class SearchField: NSSearchField {
        private let ownUndoManager = UndoManager()
        @objc func undoManagerForTextView(_ view: NSTextView) -> UndoManager? { ownUndoManager }
    }

    private final class ReplaceField: NSTextField {
        private let ownUndoManager = UndoManager()
        @objc func undoManagerForTextView(_ view: NSTextView) -> UndoManager? { ownUndoManager }
    }

    /// The count, inside the search field.
    func show(count text: String) {
        guard text != countLabel.stringValue else { return }
        countLabel.stringValue = text
        guard !text.isEmpty, let window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }
}
