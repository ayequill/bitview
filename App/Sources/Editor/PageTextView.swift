import AppKit
import QuoinCore
import QuoinRender

/// The page view with the editor's input handling: nothing changes while the mouse is down,
/// reading keys scroll, typed text goes to the source, and the clipboard holds Markdown.
final class PageTextView: QuoinTextView {
    weak var page: LivePageEditor?

    /// True between mouse down and mouse up.
    private(set) var isTrackingMouse = false
    /// True while an input method's text sits in the view, not yet in the source.
    private(set) var isComposing = false
    /// AppKit calls `insertText` from inside its own marked text methods; these say when.
    private var isMarking = false
    private var isFinishingComposition = false
    /// True while `insertText` runs: typing, paste, dictation.
    private(set) var isInserting = false

    static func makeScrollable(_ scrollView: NSScrollView) -> PageTextView {
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layout.textContainer = container

        let textView = PageTextView(frame: .zero, textContainer: container)
        // Writing Tools rewrites the rendered page and need not ask before it does.
        textView.writingToolsBehavior = .none
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView
        return textView
    }

    // MARK: Layout

    /// Extra room above the first line and below the last, for typewriter mode.
    var extraSpace: (top: CGFloat, bottom: CGFloat) = (0, 0)

    /// Applies `extraSpace`, also after the theme has set the page's own padding.
    func layOutExtraSpace() {
        guard let page = theme?.page else { return }
        let height = (page.paddingTop + page.paddingBottom + extraSpace.top + extraSpace.bottom) / 2
        if textContainerInset.height != height { textContainerInset = NSSize(width: 0, height: height) }
        needsDisplay = true
    }

    override var textContainerOrigin: NSPoint {
        var origin = super.textContainerOrigin
        origin.y += extraSpace.top
        return origin
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let page, !hasPageButton(at: point) else { return super.mouseDown(with: event) }
        page.commitPendingText()
        if page.handleClick(at: point, command: event.modifierFlags.contains(.command)) { return }
        isTrackingMouse = true
        super.mouseDown(with: event)
        isTrackingMouse = false
        page.mouseDidFinish(down: event, at: point)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateLinkCursor(event.modifierFlags)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        updateLinkCursor(event.modifierFlags)
    }

    /// The hand shows over a link only while ⌘ is held.
    private func updateLinkCursor(_ modifiers: NSEvent.ModifierFlags) {
        guard modifiers.contains(.command), let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if visibleRect.contains(point), page?.hasLink(at: point) == true { NSCursor.pointingHand.set() }
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        guard let page, !page.isEditing else { return super.keyDown(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        // Shortcuts and focus movement keep working.
        if !modifiers.isEmpty || event.keyCode == 48 { return super.keyDown(with: event) }
        switch event.keyCode {
        case 36, 76: page.beginEditing()
        case 53: page.cancel()
        case 126: page.scroll(by: .line(-1))
        case 125: page.scroll(by: .line(1))
        case 116: page.scroll(by: .page(-1))
        case 121: page.scroll(by: .page(1))
        case 49: page.scroll(by: .page(event.modifierFlags.contains(.shift) ? -1 : 1))
        case 115: page.scroll(by: .top)
        case 119: page.scroll(by: .bottom)
        // Typing does nothing while reading, and makes no sound.
        default: break
        }
    }

    override func cancelOperation(_ sender: Any?) {
        page?.cancel()
    }

    // MARK: Input methods

    /// Throws marked text away.
    func discardComposition() {
        guard isComposing else { return }
        finishComposition(inserting: "")
        inputContext?.discardMarkedText()
    }

    /// Writes marked text as it stands.
    func commitComposition() {
        if isComposing { unmarkText() }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard !isFinishingComposition else { return }
        var replacement = replacementRange
        if !isComposing {
            guard let page, page.beginComposition(replacing: replacementRange) else { return }
            isComposing = true
            replacement = NSRange(location: NSNotFound, length: 0)
        }
        isMarking = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacement)
        isMarking = false
        // Cancelled: the view is back to what the source holds.
        if !hasMarkedText() { finishComposition(inserting: "") }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard !isFinishingComposition else { return }
        guard isComposing, !isMarking else {
            isInserting = true
            super.insertText(string, replacementRange: replacementRange)
            isInserting = false
            return
        }
        finishComposition(inserting: (string as? NSAttributedString)?.string ?? string as? String ?? "")
    }

    override func unmarkText() {
        guard !isFinishingComposition else { return }
        guard isComposing, hasMarkedText() else { return super.unmarkText() }
        finishComposition(inserting: (string as NSString).substring(with: markedRange()))
    }

    /// Takes the marked text out of the view again and writes `text` through the source.
    private func finishComposition(inserting text: String) {
        // Until the view matches the page again, its changes are not the user's. Meanwhile
        // the input method may call back with the text it thinks it is committing.
        page?.busy += 1
        isFinishingComposition = true
        if hasMarkedText() {
            super.setMarkedText(
                "", selectedRange: NSRange(location: 0, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        super.unmarkText()
        isFinishingComposition = false
        isComposing = false
        page?.busy -= 1
        page?.endComposition(inserting: text)
    }

    // MARK: Clipboard and drag

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.string, .rtf, .html]
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    override func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        page?.writeSelection(to: pasteboard) ?? false
    }

    override func paste(_ sender: Any?) {
        paste(from: .general)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        paste(from: .general)
    }

    func paste(from pasteboard: NSPasteboard) {
        guard let text = pasteboard.string(forType: .string) else { return }
        insertText(text, replacementRange: selectedRange())
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let page, let text = sender.draggingPasteboard.string(forType: .string) else { return false }
        // Composed text goes in first: it moves what follows it.
        page.commitPendingText()
        let point = convert(sender.draggingLocation, from: nil)
        let moves = sender.draggingSource as? NSTextView === self
            && sender.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option)
        return page.drop(text, at: characterIndexForInsertion(at: point), moving: moves)
    }

    // MARK: Rewriting the selection

    // Case changes and Services make new text out of what the page shows. They are offered
    // only where that is the source itself.

    private var selectionIsSource: Bool { page?.mapsExactly(selectedRange()) ?? false }

    override func uppercaseWord(_ sender: Any?) {
        if selectionIsSource { super.uppercaseWord(sender) }
    }

    override func lowercaseWord(_ sender: Any?) {
        if selectionIsSource { super.lowercaseWord(sender) }
    }

    override func capitalizeWord(_ sender: Any?) {
        if selectionIsSource { super.capitalizeWord(sender) }
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        let changesCase = [
            #selector(uppercaseWord(_:)), #selector(lowercaseWord(_:)), #selector(capitalizeWord(_:)),
        ].contains(item.action)
        if changesCase, !selectionIsSource { return false }
        return super.validateUserInterfaceItem(item)
    }

    override func validRequestor(
        forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?
    ) -> Any? {
        if returnType != nil, !selectionIsSource { return nil }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    /// A Service handing text back.
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        selectionIsSource && super.readSelection(from: pboard, type: type)
    }

    // MARK: Find

    override func performTextFinderAction(_ sender: Any?) {
        guard let tag = (sender as? NSValidatedUserInterfaceItem)?.tag,
              let action = NSTextFinder.Action(rawValue: tag) else { return }
        page?.perform(find: action)
    }
}
