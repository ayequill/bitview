import AppKit
import Testing
@testable import MDViewer

/// Ways text could be lost or damaged without the user seeing it.
@MainActor
@Suite(.serialized)
struct DataSafetyTests {
    private let none = NSRange(location: NSNotFound, length: 0)

    private func compose(_ text: String, on page: Page) async throws {
        try await page.act {
            page.textView.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: none)
        }
    }

    @Test func typingAfterAMidWordSaveIsStillUnsaved() async throws {
        let page = try await Page("x \n")
        defer { page.close() }
        try await page.place(at: "x ", plus: 2)
        try await page.type("hel")
        _ = try await page.save()
        #expect(!page.document.isDocumentEdited)
        try await page.type("lo")
        #expect(page.document.isDocumentEdited)
        #expect(try await page.save() == Data("x hello\n".utf8))
    }

    @Test func reloadThatOnlyChangesAccentFormKeepsStorageInStep() async throws {
        let decomposed = "cafe\u{301} cre\u{300}me\n\nend\n"
        let composed = "caf\u{E9} cr\u{E8}me\n\nend\n"
        let page = try await Page(decomposed)
        defer { page.close() }
        try await page.act { page.editor.replaceText(composed) }
        #expect(Array(page.source.utf16) == Array(composed.utf16))
        try await page.place(at: "end", plus: 3)
        try await page.type("!")
        #expect(Array(page.source.utf16) == Array("caf\u{E9} cr\u{E8}me\n\nend!\n".utf16))
    }

    @Test func replaceAllWritesComposedTextFirst() async throws {
        let page = try await Page("ab ab\n")
        defer { page.close() }
        page.editor.perform(find: .showReplaceInterface)
        page.editor.search(for: "ab")
        try await page.place(at: "ab")
        try await compose("か", on: page)
        let bar = try #require(page.editor.find.bar)
        bar.replaceField.stringValue = "x"
        try await page.edit { bar.replaceAllButton.performClick(nil) }
        #expect(page.source == "かx x\n")
    }

    @Test func undoThrowsComposedTextAwayAndStaysUndoable() async throws {
        let page = try await Page("a\n")
        defer { page.close() }
        try await page.place(at: "a", plus: 1)
        try await page.type("bc")
        try await compose("か", on: page)
        try await page.undo()
        #expect(!page.textView.hasMarkedText())
        #expect(page.source == "a\n")
        #expect(page.shown == "a")
        try await page.redo()
        #expect(page.source == "abc\n")
    }

    @Test func committingPendingTextMarksTheDocumentEdited() async throws {
        let page = try await Page("a\n")
        defer { page.close() }
        try await page.place(at: "a", plus: 1)
        try await compose("か", on: page)
        #expect(page.source == "a\n")
        try await page.edit { #expect(page.editor.commitPendingText()) }
        #expect(page.source == "aか\n")
        #expect(page.document.isDocumentEdited)
    }

    @Test func reloadingImagesKeepsUndo() async throws {
        let page = try await Page("text\n")
        defer { page.close() }
        try await page.place(at: "text", plus: 4)
        try await page.type("!")
        try await page.act { page.editor.reloadImages() }
        #expect(page.shown == "text!")
        try await page.undo()
        #expect(page.source == "text\n")
    }

    @Test func exportWaitsForTheWholeOfALargeFile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let text = String(repeating: "A line of the body text.\n\n", count: 12_000) + "The very last line.\n"
        let url = try folder.write(text, to: "large.md")
        let (document, controller) = try openWithWindow(url)
        defer { document.close() }
        let editor = try #require(controller.editor as? LivePageEditor)
        // Only the top is on the page so far.
        #expect(!editor.canExport)
        #expect(editor.printOperation(with: NSPrintInfo()) == nil)
        await editor.waitUntilLoaded()
        #expect(editor.canExport)
        #expect(editor.textView.string.contains("The very last line."))
    }

    @Test func searchingLeavesTheDocumentAlone() async throws {
        let page = try await Page("some words\n")
        defer { page.close() }
        page.editor.perform(find: .showFindInterface)
        let bar = try #require(page.editor.find.bar)
        let field = try #require(bar.searchField.currentEditor() as? NSTextView)
        #expect(field.undoManager !== page.document.undoManager)
        try await page.act {
            field.insertText("words", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        }
        #expect(bar.searchField.stringValue == "words")
        #expect(page.document.undoManager?.canUndo == false)
        #expect(!page.document.isDocumentEdited)
    }
}
