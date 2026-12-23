import AppKit
import MDViewerKit
import Testing
@testable import MDViewer

@MainActor
@Suite(.serialized)
struct WritingModeTests {
    /// The focus colour laid over the character at `index`, if any.
    private func dimmed(_ index: Int, on page: Page) throws -> Bool {
        let layout = try #require(page.textView.textLayoutManager)
        let content = try #require(layout.textContentManager)
        let location = try #require(content.location(content.documentRange.location, offsetBy: index))
        var colour: NSColor?
        layout.enumerateRenderingAttributes(from: location, reverse: false) { _, attributes, range in
            if range.contains(location) || range.location.compare(location) == .orderedSame {
                colour = attributes[.foregroundColor] as? NSColor
            }
            return false
        }
        return colour == page.editor.theme?[ColorRole.focusDim]
    }

    @Test func focusModeDimsOtherBlocks() async throws {
        let page = try await Page("first block\n\n- item one\n- item two\n\nlast block\n")
        defer { page.close() }
        page.editor.options.focusMode = true
        // Nothing is dimmed while reading.
        #expect(try !dimmed(page.index(of: "last"), on: page))

        try await page.act { try page.click("item one", offset: 1) }
        #expect(try !dimmed(page.index(of: "item one"), on: page))
        #expect(try dimmed(page.index(of: "first"), on: page))
        #expect(try dimmed(page.index(of: "item two"), on: page))
        #expect(try dimmed(page.index(of: "last"), on: page))

        try await page.act { try page.click("last", offset: 1) }
        #expect(try !dimmed(page.index(of: "last"), on: page))
        #expect(try dimmed(page.index(of: "item one"), on: page))

        page.editor.options.focusMode = false
        #expect(try !dimmed(page.index(of: "first"), on: page))
    }

    @Test func typewriterModeKeepsCaretLineCentred() async throws {
        let text = (1...80).map { "Line \($0).\n\n" }.joined()
        let page = try await Page(text)
        defer { page.close() }
        page.editor.options.typewriterMode = true
        try await settle()

        /// How far down the visible page the caret's line is, from 0 to 1.
        func position() throws -> CGFloat {
            let editor = page.editor
            let rect = try #require(editor.lineRect(at: page.textView.selectedRange().location))
            let inset = editor.visibleTopInset
            return (rect.midY - editor.clip.bounds.minY - inset) / (editor.clip.bounds.height - inset)
        }

        // The first line reaches it too.
        try await page.act { try page.click("Line 1.", offset: 1) }
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(try position() - 0.45) < 0.03)

        try await page.act { try page.click("Line 8.", offset: 1) }
        try await Task.sleep(for: .milliseconds(400))
        #expect(abs(try position() - 0.45) < 0.03)

        // Arrow keys and typing move the page at once.
        page.textView.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(abs(try position() - 0.45) < 0.03)
        try await page.press(#selector(NSResponder.insertNewline(_:)))
        #expect(abs(try position() - 0.45) < 0.03)
    }
}
