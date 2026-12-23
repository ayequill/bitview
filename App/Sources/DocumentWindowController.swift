import AppKit

/// A plain window showing the raw text. A placeholder for the live editor.
final class DocumentWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
    /// TextKit 2 views only hold this weakly.
    private let contentStorage = NSTextContentStorage()

    init(textStorage: NSTextStorage) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.contentMinSize = NSSize(width: 360, height: 240)
        super.init(window: window)

        contentStorage.textStorage = textStorage
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 720, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.textContainer = container

        let textView = NSTextView(frame: window.contentLayoutRect, textContainer: container)
        textView.delegate = self
        textView.autoresizingMask = .width
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 16, height: 16)
        textView.typingAttributes = MarkdownDocument.textAttributes
        textView.allowsUndo = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        // Markdown source must stay exactly as typed.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false

        let scrollView = NSScrollView(frame: window.contentLayoutRect)
        scrollView.hasVerticalScroller = true
        scrollView.documentView = textView

        window.contentView = scrollView
        window.initialFirstResponder = textView
        window.delegate = self
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Sharing the document's undo manager is what marks it edited and drives autosave.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (document as? NSDocument)?.undoManager
    }

    /// Return inserts the file's own line ending, so a CRLF file stays CRLF.
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.insertNewline(_:)),
              let file = (document as? MarkdownDocument)?.file
        else { return false }
        textView.insertText(file.lineEnding.rawValue, replacementRange: textView.selectedRange())
        return true
    }

    /// Makes the tab bar's + button work.
    override func newWindowForTab(_ sender: Any?) {
        do {
            let controller = NSDocumentController.shared
            let document = try controller.openUntitledDocumentAndDisplay(false)
            document.makeWindowControllers()
            if let tab = document.windowControllers.first?.window {
                window?.addTabbedWindow(tab, ordered: .above)
            }
            document.showWindows()
        } catch {
            presentError(error)
        }
    }
}
