import AppKit
import QuoinCore
import Testing
@testable import MDViewer

/// A document open in a visible window, driven the way a user drives it.
@MainActor
struct Page {
    let folder: TemporaryFolder
    let url: URL
    let document: MarkdownDocument
    let controller: DocumentWindowController
    let editor: LivePageEditor

    var textView: PageTextView { editor.textView }
    /// What the page shows.
    var shown: String { textView.string }
    /// What would be saved.
    var source: String { document.textStorage.string }
    var active: String? { editor.isEditing ? editor.page?.activeSourceText : nil }

    init(_ markdown: String) async throws {
        try await self.init(data: Data(markdown.utf8))
    }

    init(data: Data, extra: (TemporaryFolder) throws -> Void = { _ in }) async throws {
        folder = try TemporaryFolder()
        try extra(folder)
        url = folder.url.appending(path: "page.md")
        try data.write(to: url)
        (document, controller) = try openWithWindow(url)
        editor = try #require(controller.editor as? LivePageEditor)
        let window = try #require(controller.window)
        controller.showWindow(nil)
        window.setContentSize(NSSize(width: 860, height: 760))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try await settle()
    }

    func close() {
        document.updateChangeCount(.changeCleared)
        document.close()
        folder.remove()
    }

    /// The character index of `text` on the page.
    func index(of text: String, after: String? = nil) throws -> Int {
        let page = shown as NSString
        var from = 0
        if let after {
            let found = page.range(of: after)
            try #require(found.location != NSNotFound, "\(after) is not on the page")
            from = NSMaxRange(found)
        }
        let found = page.range(of: text, range: NSRange(location: from, length: page.length - from))
        try #require(found.location != NSNotFound, "\(text) is not on the page")
        return found.location
    }

    /// The point just inside the left edge of a character, in the text view.
    func point(of index: Int) throws -> NSPoint {
        let window = try #require(textView.window)
        let screen = textView.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
        let rect = textView.convert(window.convertFromScreen(screen), from: nil)
        return NSPoint(x: rect.minX + 1, y: rect.midY)
    }

    /// A real mouse down and up through the view.
    func click(at point: NSPoint, modifiers: NSEvent.ModifierFlags = [], count: Int = 1) throws {
        let window = try #require(textView.window)
        let location = textView.convert(point, to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0))
        }
        NSApp.postEvent(try event(.leftMouseUp), atStart: false)
        textView.mouseDown(with: try event(.leftMouseDown))
        window.displayIfNeeded()
    }

    func click(_ text: String, after: String? = nil, offset: Int = 0) throws {
        let index = try index(of: text, after: after) + offset
        textView.scrollRangeToVisible(NSRange(location: index, length: 1))
        textView.window?.displayIfNeeded()
        try click(at: point(of: index))
    }

    /// An action that edits nothing: a click or a key.
    func act(_ action: () throws -> Void) async throws {
        try action()
        try await settle()
    }

    /// An action that edits, in its own undo group as one event of the app would be. That is
    /// also what marks the document edited.
    func edit(_ action: () -> Void) async throws {
        try await userAction(on: document, action)
    }

    func type(_ text: String) async throws {
        try await edit {
            for character in text {
                textView.insertText(String(character), replacementRange: textView.selectedRange())
            }
        }
    }

    func press(_ selector: Selector) async throws {
        try await edit { textView.doCommand(by: selector) }
    }

    func escape() async throws {
        try await act { textView.doCommand(by: #selector(NSResponder.cancelOperation(_:))) }
    }

    func undo() async throws {
        try await act { document.undoManager?.undo() }
    }

    func redo() async throws {
        try await act { document.undoManager?.redo() }
    }

    /// Saves the way autosave does and returns the bytes on disk.
    func save() async throws -> Data {
        #expect(await autosave(document))
        return try Data(contentsOf: url)
    }

    func filesInFolder() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted()
    }

    /// The source offset of the caret.
    var caret: Int { editor.head }
}
