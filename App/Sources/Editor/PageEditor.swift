import AppKit
import MDViewerKit

/// The seam between the document window and the view controller that draws one document's page.
/// The window owns everything around the page; the editor owns the page.

/// One heading, for the outline.
struct OutlineItem: Equatable, Sendable {
    var level: Int
    /// The heading with its marks and formatting removed.
    var title: String
    /// UTF-16 offset of the heading's first line in the source.
    var location: Int
}

/// What a page shows.
struct PageContent {
    /// The Markdown source. The document saves exactly `text.string`, so edit it in place.
    let text: NSTextStorage
    /// Register every edit the user makes here: that is what marks the document edited and
    /// drives autosave.
    let undoManager: UndoManager
    /// For relative images and links. `nil` until the document has a file.
    var folder: URL?
    /// What Return inserts.
    let lineEnding: MarkdownFile.LineEnding
    /// A new document opens in editing and shows `Start writing` while it is empty.
    var startsEditing = false
    var isEditable = true
}

/// The modes set outside the page.
struct PageOptions: Equatable {
    var focusMode = false
    var typewriterMode = false
    var checksSpelling = true
}

/// Format menu commands.
enum PageCommand: Equatable {
    case body, heading(Int)
    case bold, italic, strikethrough, inlineCode, link, openLink
    case bulletedList, numberedList, taskList, toggleTask, quote, codeBlock
    /// The path is relative to the document.
    case insertTable, insertImage(path: String), insertFormula, insertRule
}

enum PageExport: String {
    case pdf, html
}

@MainActor
protocol PageEditor: NSViewController {
    var delegate: (any PageEditorDelegate)? { get set }

    /// Shows another document, or the first one.
    func show(_ content: PageContent)
    /// Replaces the source after the file changed, keeping the reader's place where it can.
    /// It registers no undo: the document does that where undo is wanted.
    func replaceText(_ text: String)
    /// Call when the text is taken for saving, so that typing afterwards is registered as a
    /// new change and marks the document edited again.
    func endTypingRun()
    /// Writes input method text that is still being composed, registered like typing. Call
    /// before comparing, replacing or closing. True when there was any.
    @discardableResult func commitPendingText() -> Bool
    /// The source as it is now, with any input method text still being composed. Reading it
    /// commits nothing. Complete even while only the top of a large document is on the page.
    var currentSource: String { get }
    /// Whether `currentSource` has any text, without building it.
    var hasSource: Bool { get }
    /// Draws the page again so that images can be read, keeping text and undo history.
    func reloadImages()
    /// Follows Save As, moves and renames.
    var documentFolder: URL? { get set }

    func apply(_ theme: ResolvedTheme)
    var options: PageOptions { get set }
    /// How much of the top a bar covers. The page does not move; it gains this much scrolling room.
    var topInset: CGFloat { get set }
    /// UTF-16 offset of the line at the top of the page, restored when a document is reopened.
    var scrollLocation: Int { get set }

    /// Gives the page the keyboard without entering editing.
    func takeFocus()
    var isEditing: Bool { get }
    func beginEditing()
    func endEditing()

    /// Scrolls a heading to 60 below the toolbar and leaves the caret alone.
    func scroll(toHeadingAt location: Int)

    func canPerform(find action: NSTextFinder.Action) -> Bool
    func perform(find action: NSTextFinder.Action)

    /// `nil` when the command cannot be used now (no caret, for one); otherwise its menu tick.
    func state(of command: PageCommand) -> NSControl.StateValue?
    func perform(_ command: PageCommand)

    /// Whether Export and Print can be offered.
    var canExport: Bool { get }
    /// Returns the paths of images that could not be included.
    func export(_ format: PageExport, to url: URL) async throws -> [String]
    func printOperation(with info: NSPrintInfo) -> NSPrintOperation?
}

@MainActor
protocol PageEditorDelegate: AnyObject {
    /// The headings, after a document is shown and 200 ms after typing stops.
    func pageEditor(_ editor: any PageEditor, didUpdateOutline items: [OutlineItem])
    /// The last heading at or above the caret, or above the top third of the page when reading.
    func pageEditor(_ editor: any PageEditor, didChangeCurrentHeading index: Int?)
    /// A link was followed: an anchor, a web address or a path relative to the document.
    func pageEditor(_ editor: any PageEditor, openLink destination: String)
    /// An image could not be read; ask for its folder.
    func pageEditor(_ editor: any PageEditor, needsAccessTo folder: URL)
}
