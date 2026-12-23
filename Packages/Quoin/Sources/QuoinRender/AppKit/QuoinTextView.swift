import AppKit
import MDViewerKit

/// The page: a TextKit 2 text view that lays a centred column, draws block
/// decorations through its layout fragments, and hosts the page's buttons.
open class QuoinTextView: NSTextView {

    private let fragments = FragmentProvider()
    private var columnWidth: CGFloat = 580
    private var gutter: CGFloat = 72
    private var paddingTop: CGFloat = 60
    public private(set) var theme: ResolvedTheme?

    /// A scroll view holding a page view, both set up for TextKit 2.
    public static func makeScrollable() -> (NSScrollView, QuoinTextView) {
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layout.textContainer = container

        let textView = QuoinTextView(frame: .zero, textContainer: container)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        return (scrollView, textView)
    }

    public override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        textLayoutManager?.delegate = fragments
        isRichText = true
        allowsUndo = false
        drawsBackground = true
        // Substitutions would change the bytes of the file.
        isAutomaticTextReplacementEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        smartInsertDeleteEnabled = false
        isContinuousSpellCheckingEnabled = true
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Takes the page's colours and measures from the theme.
    public func apply(_ theme: ResolvedTheme) {
        self.theme = theme
        columnWidth = theme.columnWidth
        gutter = theme.gutter
        paddingTop = theme.page.paddingTop
        backgroundColor = theme[.page]
        enclosingScrollView?.backgroundColor = theme[.page]
        insertionPointColor = theme[.caret]
        selectedTextAttributes = [.backgroundColor: theme[.selection], .foregroundColor: theme[.text]]
        // Links keep the text's own colours and the I-beam: a click places the caret.
        linkTextAttributes = [:]
        fragments.dimColor = theme[.focusDim]
        textContainerInset = NSSize(width: 0, height: (theme.page.paddingTop + theme.page.paddingBottom) / 2)
        layoutColumn()
        hideCopyButton()
    }

    // MARK: - Column

    open override var textContainerOrigin: NSPoint {
        let width = textContainer?.size.width ?? bounds.width
        return NSPoint(x: max(0, ((bounds.width - width) / 2).rounded(.down)), y: paddingTop)
    }

    private func layoutColumn() {
        guard let container = textContainer, bounds.width > 0 else { return }
        let width = min(bounds.width, columnWidth + 2 * gutter)
        if container.size.width != width {
            container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        }
        needsDisplay = true
    }

    // MARK: - Focus mode

    /// Decorations outside this range are dimmed. The text itself is dimmed by
    /// whoever owns focus mode.
    public var focusRange: NSRange? {
        get { fragments.focusRange }
        set {
            guard newValue != fragments.focusRange else { return }
            fragments.focusRange = newValue
            guard let layout = textLayoutManager,
                  let visible = layout.textViewportLayoutController.viewportRange else { return }
            layout.invalidateLayout(for: visible)
            layout.textViewportLayoutController.layoutViewport()
        }
    }

    // MARK: - Keys and clipboard

    /// ⇧Return in prose inserts a hard line break; the closure says whether the
    /// caret is in prose.
    public var shiftReturnMakesHardBreak: (() -> Bool)?

    open override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .shift,
           shiftReturnMakesHardBreak?() == true {
            doCommand(by: #selector(NSTextView.insertLineBreak(_:)))
            return
        }
        super.keyDown(with: event)
    }

    /// Turns a pasted address over a selection into a link, and tabular text
    /// into a table. Returning false pastes as usual.
    public var onSmartPaste: (() -> Bool)?
    /// Saves a pasted image beside the document and inserts its Markdown.
    public var onPasteImage: (() -> Bool)?

    open override func paste(_ sender: Any?) {
        if onPasteImage?() == true { return }
        if onSmartPaste?() == true { return }
        super.paste(sender)
    }

    public var onContextMenu: ((Int, NSMenu) -> Void)?

    open override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        if index >= 0 { onContextMenu?(index, menu) }
        return menu
    }

    // MARK: - Page buttons

    /// The image placeholder's `Allow Access…` button.
    public var onAllowImageAccess: ((URL) -> Void)?

    open override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let action = placeholderAction(at: point) {
            perform(action)
            return
        }
        super.mouseDown(with: event)
    }

    private func fragment(at point: NSPoint) -> (fragment: DecoratedFragment, origin: NSPoint)? {
        guard let layout = textLayoutManager else { return nil }
        let origin = textContainerOrigin
        let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard let fragment = layout.textLayoutFragment(
            for: NSPoint(x: gutter + 1, y: inContainer.y)) as? DecoratedFragment
        else { return nil }
        let frame = fragment.layoutFragmentFrame
        return (fragment, NSPoint(x: origin.x + frame.minX, y: origin.y + frame.minY))
    }

    /// True where a click (view coordinates) presses a button drawn on the page
    /// instead of placing the caret.
    public func hasPageButton(at point: NSPoint) -> Bool {
        placeholderAction(at: point) != nil
    }

    private func placeholderAction(at point: NSPoint) -> LineDecoration.Placeholder.Action? {
        guard let (fragment, origin) = fragment(at: point), let decoration = fragment.decoration else { return nil }
        let geometry = fragment.geometry(at: origin)
        for case let .placeholder(placeholder, y) in decoration.marks {
            if geometry.buttonRect(placeholder, y: y)?.contains(point) == true { return placeholder.action }
        }
        return nil
    }

    private func perform(_ action: LineDecoration.Placeholder.Action) {
        switch action {
        case .copyLink(let address): copy(address)
        case .allowAccess(let url): onAllowImageAccess?(url)
        }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    // MARK: - Copy Code

    private var copyButton: NSButton?
    private var copyCodeText = ""

    /// The code of the block holding `characterIndex`, and where its first line
    /// starts.
    private func codeBlock(holding characterIndex: Int) -> (code: String, start: Int)? {
        guard let storage = textStorage, characterIndex >= 0, characterIndex < storage.length else { return nil }
        var block = NSRange()
        guard storage.attribute(QuoinAttribute.blockID, at: characterIndex, longestEffectiveRange: &block,
                                in: NSRange(location: 0, length: storage.length)) != nil else { return nil }
        var found: (code: String, start: Int)?
        storage.enumerateAttribute(QuoinAttribute.lineDecoration, in: block) { value, range, stop in
            guard let code = (value as? LineDecoration)?.copyText, range.location <= characterIndex else { return }
            found = (code, range.location)
            if NSMaxRange(range) > characterIndex { stop.pointee = true }
        }
        return found
    }

    /// Copies the code block holding `characterIndex`, as its button does.
    @discardableResult
    public func copyCode(at characterIndex: Int) -> Bool {
        guard let block = codeBlock(holding: characterIndex) else { return false }
        copy(block.code)
        return true
    }

    private func updateCopyButton(at point: NSPoint) {
        if let copyButton, !copyButton.isHidden, copyButton.frame.contains(point) { return }
        guard let layout = textLayoutManager, let content = layout.textContentManager,
              let theme,
              let (hit, _) = fragment(at: point), hit.decoration?.box != nil
        else { return hideCopyButton() }
        let index = content.offset(from: content.documentRange.location, to: hit.rangeInElement.location)
        guard let block = codeBlock(holding: index),
              let location = content.location(content.documentRange.location, offsetBy: block.start),
              let first = layout.textLayoutFragment(for: location)
        else { return hideCopyButton() }

        let button = copyButton ?? makeCopyButton()
        copyCodeText = block.code
        button.contentTintColor = theme[.textSecondary]
        let side = theme.blocks.codeBlock.copyButtonSize
        let origin = textContainerOrigin
        let columnRight = origin.x + (textContainer?.size.width ?? 0) - gutter
        button.frame = NSRect(
            x: columnRight + (theme.blocks.codeBlock.outset - 7) - side,
            y: origin.y + first.layoutFragmentFrame.minY + theme.blocks.codeBlock.paddingTop - 1,
            width: side, height: side)
        button.isHidden = false
    }

    private func makeCopyButton() -> NSButton {
        let button = NSButton(title: "", target: self, action: #selector(copyHoveredCode(_:)))
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: "Copy Code")
        button.toolTip = "Copy Code"
        button.setAccessibilityLabel("Copy Code")
        addSubview(button)
        copyButton = button
        return button
    }

    @objc private func copyHoveredCode(_ sender: NSButton) {
        copy(copyCodeText)
        sender.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak sender] in
            sender?.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: "Copy Code")
        }
    }

    private func hideCopyButton() {
        copyButton?.isHidden = true
    }

    // MARK: - Hover

    /// The link under the pointer, nil when it leaves links.
    public var onLinkHover: ((URL?, NSRect) -> Void)?
    private var hoverTracking: NSTrackingArea?
    private var lastHoverIndex = -1

    open override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTracking = area
    }

    open override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        updateCopyButton(at: point)
        guard let onLinkHover else { return }
        let index = characterIndexForInsertion(at: point)
        guard index != lastHoverIndex else { return }
        lastHoverIndex = index
        guard index >= 0, let storage = textStorage, index < storage.length,
              let url = storage.attribute(.link, at: index, effectiveRange: nil) as? URL
        else { return onLinkHover(nil, .zero) }
        onLinkHover(url, NSRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4))
    }

    open override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        lastHoverIndex = -1
        hideCopyButton()
        onLinkHover?(nil, .zero)
    }

    // MARK: - Layout stability

    /// Finishes the viewport's layout before painting, keeping the caret's line
    /// where it is.
    open override func viewWillDraw() {
        settleViewportPreservingCaretLine()
        super.viewWillDraw()
    }

    private func settleViewportPreservingCaretLine() {
        guard let layoutManager = textLayoutManager else { return }
        if let anchor = widthReflowAnchor {
            widthReflowAnchor = nil
            restoreWidthAnchor(anchor, layoutManager: layoutManager)
            return
        }
        let clip = enclosingScrollView?.contentView
        let before = caretLineScreenY(clip: clip)
        layoutManager.textViewportLayoutController.layoutViewport()
        guard let clip, let before,
              let after = caretLineScreenY(clip: clip),
              abs(after - before) > 0.5 else { return }
        let target = max(0, clip.bounds.origin.y + (after - before))
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// A width change rewraps every line. The line that was on screen is noted
    /// before it and scrolled back after it.
    private var widthReflowAnchor: (location: Int, screenY: CGFloat)?

    private func captureWidthAnchor() -> (location: Int, screenY: CGFloat)? {
        guard let clip = enclosingScrollView?.contentView,
              let layoutManager = textLayoutManager,
              let contentStorage = textContentStorage else { return nil }
        if let y = caretLineScreenY(clip: clip) { return (selectedRange().location, y) }
        guard let viewport = layoutManager.textViewportLayoutController.viewportRange else { return nil }
        var anchor: (Int, CGFloat)?
        layoutManager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            let y = frame.minY + self.textContainerOrigin.y - clip.bounds.origin.y
            guard y + frame.height > 0 else { return true }
            anchor = (contentStorage.offset(
                from: contentStorage.documentRange.location, to: fragment.rangeInElement.location), y)
            return false
        }
        return anchor
    }

    private func restoreWidthAnchor(
        _ anchor: (location: Int, screenY: CGFloat), layoutManager: NSTextLayoutManager
    ) {
        layoutManager.textViewportLayoutController.layoutViewport()
        guard let clip = enclosingScrollView?.contentView,
              let contentStorage = textContentStorage,
              anchor.location <= (contentStorage.textStorage?.length ?? 0),
              let location = contentStorage.location(
                contentStorage.documentRange.location, offsetBy: anchor.location)
        else { return }
        layoutManager.ensureLayout(for: NSTextRange(location: location))
        guard let fragment = layoutManager.textLayoutFragment(for: location) else { return }
        let drift = fragment.layoutFragmentFrame.minY + textContainerOrigin.y - clip.bounds.origin.y - anchor.screenY
        guard abs(drift) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: max(0, clip.bounds.origin.y + drift)))
        enclosingScrollView?.reflectScrolledClipView(clip)
        layoutManager.textViewportLayoutController.layoutViewport()
    }

    /// The caret line's y on screen, or nil when it is off screen. Reads the
    /// layout there is without forcing more.
    private func caretLineScreenY(clip: NSClipView?) -> CGFloat? {
        guard let clip, let layoutManager = textLayoutManager, let contentStorage = textContentStorage
        else { return nil }
        let offset = selectedRange().location
        guard offset >= 0, offset <= (contentStorage.textStorage?.length ?? 0),
              let location = contentStorage.location(contentStorage.documentRange.location, offsetBy: offset),
              let fragment = layoutManager.textLayoutFragment(for: location)
        else { return nil }
        let y = fragment.layoutFragmentFrame.minY + textContainerOrigin.y - clip.bounds.origin.y
        guard y >= -fragment.layoutFragmentFrame.height, y <= clip.bounds.height else { return nil }
        return y
    }

    open override func setFrameSize(_ newSize: NSSize) {
        let widthChanges = abs(newSize.width - frame.width) > 0.5
        if widthChanges { widthReflowAnchor = captureWidthAnchor() ?? widthReflowAnchor }
        super.setFrameSize(newSize)
        if widthChanges {
            hideCopyButton()
            layoutColumn()
        }
    }

    // MARK: - Structure rotors

    private lazy var headingRotorDelegate = StructureRotorDelegate(owner: self)
    private lazy var landmarkRotorDelegate = StructureRotorDelegate(owner: self)
    private var rotorItemsStale = true
    private weak var observedRotorStorage: NSTextStorage?
    private var rotorStorageObserver: NSObjectProtocol?

    deinit {
        if let token = rotorStorageObserver {
            NotificationCenter.default.removeObserver(token)
        }
    }

    open override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        var rotors = super.accessibilityCustomRotors()
        refreshRotorItemsIfNeeded()
        if !headingRotorDelegate.items.isEmpty {
            rotors.append(NSAccessibilityCustomRotor(
                rotorType: .heading, itemSearchDelegate: headingRotorDelegate))
        }
        if !landmarkRotorDelegate.items.isEmpty {
            rotors.append(NSAccessibilityCustomRotor(
                label: "Landmarks", itemSearchDelegate: landmarkRotorDelegate))
        }
        return rotors
    }

    /// Scans the text for rotor items only after it has changed.
    private func refreshRotorItemsIfNeeded() {
        let storage = textContentStorage?.textStorage
        if storage !== observedRotorStorage {
            if let token = rotorStorageObserver {
                NotificationCenter.default.removeObserver(token)
                rotorStorageObserver = nil
            }
            observedRotorStorage = storage
            if let storage {
                rotorStorageObserver = NotificationCenter.default.addObserver(
                    forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil
                ) { [weak self] _ in self?.rotorItemsStale = true }
            }
            rotorItemsStale = true
        }
        guard rotorItemsStale else { return }
        rotorItemsStale = false
        scanRotorItems(from: storage)
    }

    private func scanRotorItems(from storage: NSTextStorage?) {
        guard let storage, storage.length > 0 else {
            headingRotorDelegate.items = []
            landmarkRotorDelegate.items = []
            return
        }
        var headings: [StructureRotor.Item] = []
        var landmarks: [StructureRotor.Item] = []
        let full = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(QuoinAttribute.headingLevel, in: full) { value, range, _ in
            guard let level = (value as? NSNumber)?.intValue else { return }
            let title = storage.attributedSubstring(from: range).string
                .replacingOccurrences(of: "\u{200B}", with: "")
            headings.append(StructureRotor.Item(
                location: range.location, length: range.length,
                label: BlockAccessibility.headingAnnouncement(level: level, title: title)))
        }
        storage.enumerateAttribute(QuoinAttribute.blockAccessibilityLabel, in: full) { value, range, _ in
            guard let label = value as? String else { return }
            landmarks.append(StructureRotor.Item(location: range.location, length: range.length, label: label))
        }
        headingRotorDelegate.items = headings.sorted { $0.location < $1.location }
        landmarkRotorDelegate.items = landmarks.sorted { $0.location < $1.location }
    }
}

/// Feeds a structure rotor from the items `QuoinTextView` scanned.
private final class StructureRotorDelegate: NSObject, NSAccessibilityCustomRotorItemSearchDelegate {
    private weak var owner: NSTextView?
    fileprivate var items: [StructureRotor.Item] = []

    init(owner: NSTextView) {
        self.owner = owner
    }

    func rotor(
        _ rotor: NSAccessibilityCustomRotor,
        resultFor parameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let owner else { return nil }
        let direction: StructureRotor.Direction
        switch parameters.searchDirection {
        case .next: direction = .next
        case .previous: direction = .previous
        @unknown default: return nil
        }
        guard let hit = StructureRotor.result(
            items: items,
            currentLocation: parameters.currentItem?.targetRange.location,
            direction: direction,
            filter: parameters.filterString
        ) else { return nil }

        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: owner)
        result.targetRange = NSRange(location: hit.location, length: hit.length)
        result.customLabel = hit.label
        return result
    }
}
