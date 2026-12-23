import AppKit
import MDViewerKit
import QuoinCore
import Testing
import XCTest
@testable import MDViewer
@testable import QuoinRender

/// Records what the editor asks of the window.
@MainActor
final class DelegateSpy: PageEditorDelegate {
    var links: [String] = []
    var outline: [OutlineItem] = []
    var heading: Int?

    func pageEditor(_ editor: any PageEditor, didUpdateOutline items: [OutlineItem]) { outline = items }
    func pageEditor(_ editor: any PageEditor, didChangeCurrentHeading index: Int?) { heading = index }
    func pageEditor(_ editor: any PageEditor, openLink destination: String) { links.append(destination) }
    func pageEditor(_ editor: any PageEditor, needsAccessTo folder: URL) {}
}

extension Page {
    /// The attributes of the first character of `text` on the page.
    func attributes(of text: String) throws -> [NSAttributedString.Key: Any] {
        try #require(textView.textStorage).attributes(at: index(of: text), effectiveRange: nil)
    }

    func font(of text: String) throws -> NSFont {
        try #require(try attributes(of: text)[.font] as? NSFont)
    }

    /// The caret at `offset`, as if clicked there.
    func place(at text: String, plus offset: Int = 0) async throws {
        let range = (source as NSString).range(of: text)
        try #require(range.location != NSNotFound)
        let at = source.utf8Offset(utf16: range.location + offset)
        try await act { editor.edit(anchor: at, head: at) }
    }
}

/// What is really drawn, so a test cannot pass on attributes that nothing paints.
extension Page {
    /// Where `text` sits, in the text view.
    func frame(of text: String) throws -> NSRect {
        let range = NSRange(location: try index(of: text), length: (text as NSString).length)
        let screen = textView.firstRect(forCharacterRange: range, actualRange: nil)
        return textView.convert(try #require(textView.window).convertFromScreen(screen), from: nil)
    }

    /// The points of `rect` that differ from its most common colour, relative to its corner.
    func ink(in rect: NSRect) throws -> [(x: Int, y: Int)] {
        let bitmap = try #require(textView.bitmapImageRepForCachingDisplay(in: rect))
        textView.cacheDisplay(in: rect, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / CGFloat(bitmap.size.width)
        var colours: [(x: Int, y: Int, colour: [Int])] = []
        var counts: [[Int]: Int] = [:]
        for y in 0..<Int(bitmap.size.height) {
            for x in 0..<Int(bitmap.size.width) {
                let pixel = try #require(bitmap.colorAt(x: Int(CGFloat(x) * scale), y: Int(CGFloat(y) * scale)))
                let colour = [pixel.redComponent, pixel.greenComponent, pixel.blueComponent].map { Int($0 * 255) }
                colours.append((x, y, colour))
                counts[colour, default: 0] += 1
            }
        }
        let page = try #require(counts.max { $0.value < $1.value }?.key)
        return colours.filter { zip($0.colour, page).contains { abs($0 - $1) > 6 } }.map { ($0.x, $0.y) }
    }
}

/// The most inked points that any one column, or row, of the points has.
private func longestColumn(_ ink: [(x: Int, y: Int)]) -> Int {
    Dictionary(grouping: ink, by: \.x).values.map(\.count).max() ?? 0
}

private func longestRow(_ ink: [(x: Int, y: Int)]) -> Int {
    Dictionary(grouping: ink, by: \.y).values.map(\.count).max() ?? 0
}

@MainActor
@Suite(.serialized)
struct LiveEditingTests {
    private static let sample = """
        # Title here

        Some **bold** and a [web link](https://example.com/a) in prose.

        - first item
        - second *item*

        > quoted `code` text

        ```swift
        let value = 1
        ```

        | Name | Count |
        |------|------:|
        | pear | 3 |

        The end.

        """

    // MARK: Revealing

    @Test func revealsSourceOnlyForBlockHoldingCaret() async throws {
        let page = try await Page(Self.sample)
        defer { page.close() }
        #expect(page.active == nil)
        #expect(!page.shown.contains("**") && !page.shown.contains("# Title") && !page.shown.contains("```"))

        // What to click, and the Markdown that must appear for it alone.
        let blocks: [(click: String, source: String)] = [
            ("Title", "# Title here"),
            ("prose", "Some **bold** and a [web link](https://example.com/a) in prose."),
            ("first", "- first item"),
            ("second", "- second *item*"),
            ("quoted", "> quoted `code` text"),
            ("value", "```swift\nlet value = 1\n```"),
            ("pear", "| Name | Count |\n|------|------:|\n| pear | 3 |"),
            ("The end", "The end."),
        ]
        let marks = ["# Title", "**bold**", "](https", "- first", "*item*", "> quoted", "```", "|------"]
        for block in blocks {
            try await page.act { try page.click(block.click, offset: 2) }
            #expect(page.active == block.source, "clicked \(block.click)")
            for mark in marks {
                #expect(page.shown.contains(mark) == block.source.contains(mark), "\(mark) after clicking \(block.click)")
            }
        }
        // Leaving renders the last block again.
        try await page.escape()
        #expect(page.active == nil)
        for mark in marks { #expect(!page.shown.contains(mark)) }
        #expect(page.source == Self.sample)
    }

    @Test func clickPutsCaretAtClickedCharacter() async throws {
        let page = try await Page(Self.sample)
        defer { page.close() }
        for word in ["here", "bold", "link", "prose", "item", "code", "value", "pear", "end."] {
            try await page.act { try page.click(word, offset: 1) }
            let caret = page.source.utf16Offset(utf8: page.caret)
            let expected = (page.source as NSString).range(of: word).location + 1
            #expect(caret == expected, "clicked \(word): \(caret) not \(expected)")
        }
    }

    @Test func clickBelowTextPutsCaretAtEnd() async throws {
        let page = try await Page("one\n\ntwo\n")
        defer { page.close() }
        try await page.act { try page.click(at: NSPoint(x: page.textView.bounds.midX, y: 500)) }
        #expect(page.active == "two")
        #expect(page.caret == 8)
    }

    @Test func revealingKeepsClickedLineInPlace() async throws {
        let filler = (1...40).map { "Paragraph \($0) of plain text.\n\n" }.joined()
        let links = "See [one](https://example.com/a/very/long/address/that/wraps/the/line/when/shown) and "
            + "[two](https://example.com/another/very/long/address/that/wraps/too) then more words here."
        let page = try await Page(filler + links + "\n\n" + filler + "```\ncode\n```\n\n" + filler)
        defer { page.close() }
        for word in ["then more", "Paragraph 30", "code"] {
            page.textView.scrollRangeToVisible(NSRange(location: try page.index(of: word), length: 1))
            try await settle()
            let index = try page.index(of: word) + 1
            let point = try page.point(of: index)
            let before = point.y - page.editor.clip.bounds.minY
            try await page.act { try page.click(at: point) }
            let after = try #require(page.editor.screenY(ofSource: page.caret))
            let afterMiddle = after + (page.editor.lineRect(at: page.textView.selectedRange().location)?.height ?? 0) / 2
            #expect(abs(afterMiddle - before) <= 3, "\(word) moved by \(afterMiddle - before)")
            try await page.escape()
        }
    }

    // MARK: Rendering

    @Test func rendersHeadings() async throws {
        let page = try await Page("# One\n\n## Two\n\n###### Six\n\nbody\n")
        defer { page.close() }
        #expect(!page.shown.contains("#"))
        let body = try page.font(of: "body").pointSize
        let one = try page.font(of: "One").pointSize
        let two = try page.font(of: "Two").pointSize
        #expect(one > two && two > body)
    }

    @Test func rendersBold() async throws {
        let page = try await Page("a **strong** word\n")
        defer { page.close() }
        #expect(!page.shown.contains("*"))
        #expect(try page.font(of: "strong").fontDescriptor.symbolicTraits.contains(.bold))
    }

    @Test func rendersItalic() async throws {
        let page = try await Page("an *leaning* word\n")
        defer { page.close() }
        #expect(!page.shown.contains("*"))
        #expect(try page.font(of: "leaning").fontDescriptor.symbolicTraits.contains(.italic))
    }

    @Test func rendersStrikethrough() async throws {
        let page = try await Page("a ~~gone~~ word\n")
        defer { page.close() }
        #expect(!page.shown.contains("~"))
        #expect(try page.attributes(of: "gone")[.strikethroughStyle] != nil)
    }

    @Test func rendersInlineCode() async throws {
        let page = try await Page("a `call()` here\n")
        defer { page.close() }
        #expect(!page.shown.contains("`"))
        #expect(try page.font(of: "call").fontDescriptor.symbolicTraits.contains(.monoSpace))
    }

    @Test func rendersLinks() async throws {
        let page = try await Page("a [label](https://example.com/x) here\n")
        defer { page.close() }
        #expect(!page.shown.contains("example.com"))
        #expect(try (page.attributes(of: "label")[.link] as? URL)?.absoluteString == "https://example.com/x")
    }

    @Test func rendersLists() async throws {
        let page = try await Page("- alpha\n- beta\n\n1. uno\n2. dos\n")
        defer { page.close() }
        #expect(!page.shown.contains("- "))
        #expect(page.shown.contains("alpha") && page.shown.contains("beta"))
        #expect(page.shown.contains("1.") && page.shown.contains("2."))
        // A bullet or number is painted to the left of each item.
        for item in ["alpha", "beta", "uno", "dos"] {
            let text = try page.frame(of: item)
            let margin = NSRect(x: text.minX - 30, y: text.minY, width: 27, height: text.height)
            #expect(try page.ink(in: margin).count >= 4, "no marker beside \(item)")
        }
    }

    @Test func rendersBlockquotes() async throws {
        let page = try await Page("plain\n\n> said\n")
        defer { page.close() }
        #expect(!page.shown.contains(">"))
        let plain = try page.frame(of: "plain")
        let said = try page.frame(of: "said")
        #expect(said.minX > plain.minX + 8)
        // The bar stands between the column's edge and the quoted text.
        let beside = NSRect(x: plain.minX - 2, y: said.minY, width: said.minX - plain.minX, height: said.height)
        #expect(try longestColumn(page.ink(in: beside)) >= Int(said.height * 0.8))
    }

    @Test func rendersCodeBlocks() async throws {
        let page = try await Page("```swift\nlet x = 1\n```\n")
        defer { page.close() }
        #expect(!page.shown.contains("```"))
        #expect(try page.font(of: "let").fontDescriptor.symbolicTraits.contains(.monoSpace))
        // The button writes to the general pasteboard; put the user's clipboard back.
        let clipboard = NSPasteboard.general.string(forType: .string)
        defer {
            NSPasteboard.general.clearContents()
            if let clipboard { NSPasteboard.general.setString(clipboard, forType: .string) }
        }
        #expect(page.textView.copyCode(at: try page.index(of: "let")))
        #expect(NSPasteboard.general.string(forType: .string) == "let x = 1")
    }

    @Test func rendersTables() async throws {
        let page = try await Page("| apple pie | b |\n|---|---|\n| c | d |\n")
        defer { page.close() }
        #expect(!page.shown.contains("|") && !page.shown.contains("---"))
        let (a, b) = (try page.frame(of: "apple pie"), try page.frame(of: "b"))
        let (c, d) = (try page.frame(of: "c"), try page.frame(of: "d"))
        #expect(abs(a.minX - c.minX) < 1 && abs(b.minX - d.minX) < 1)
        #expect(b.minX > a.maxX && abs(a.midY - b.midY) < 1 && c.midY > a.maxY)
        // A line runs between the header and the first row.
        let between = NSRect(x: a.minX, y: a.midY + 8, width: b.maxX - a.minX, height: c.midY - a.midY - 16)
        #expect(try longestRow(page.ink(in: between)) >= Int(between.width * 0.8))
    }

    @Test func rendersRules() async throws {
        let page = try await Page("above\n\n---\n\nbelow\n")
        defer { page.close() }
        #expect(!page.shown.contains("---"))
        let above = try page.frame(of: "above")
        let below = try page.frame(of: "below")
        let between = NSRect(x: above.minX, y: above.maxY, width: 400, height: below.minY - above.maxY)
        #expect(try longestRow(page.ink(in: between)) >= 390)
    }

    @Test func loadsImageByRelativePath() async throws {
        let page = try await Page(data: Data("![A gradient](images/gradient.png)\n".utf8)) { folder in
            let images = folder.url.appending(path: "images")
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            try FileManager.default.copyItem(
                at: Fixture.url("sample/images/gradient.png"),
                to: images.appending(path: "gradient.png"))
        }
        defer { page.close() }
        var size = CGSize.zero
        for _ in 0..<50 where size.width == 0 {
            let storage = try #require(page.textView.textStorage)
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
                if let attachment = value as? NSTextAttachment, attachment.image != nil {
                    size = attachment.bounds.size
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(size.width > 0 && size.height > 0)
    }

    @Test func showsPlaceholderForRemoteImage() async throws {
        let page = try await Page("![Remote picture](https://example.com/remote.png)\n")
        defer { page.close() }
        #expect(page.shown.contains("Remote picture"))
        #expect(!page.shown.contains("remote.png"))
        let decoration = try #require(try page.attributes(of: "Remote picture")[QuoinAttribute.lineDecoration] as? LineDecoration)
        let placeholder = try #require(decoration.marks.compactMap {
            if case .placeholder(let placeholder, _) = $0 { placeholder } else { nil }
        }.first)
        #expect(placeholder.title.string == "Remote picture")
        #expect(placeholder.detail.string == "Online image, not loaded: example.com")
        #expect(placeholder.action == .copyLink("https://example.com/remote.png"))
        // Both lines of text are painted inside the box, past its icon and clear of its border.
        let box = try page.frame(of: "Remote picture")
        let left = box.minX + placeholder.paddingX + placeholder.iconSize + placeholder.iconGap
        for top in [box.minY + 4, box.minY + placeholder.height / 2] {
            let line = NSRect(x: left, y: top, width: 260, height: placeholder.height / 2 - 4)
            #expect(try page.ink(in: line).count > 40)
        }
    }

    // MARK: Editing

    @Test func togglingCheckboxEditsSource() async throws {
        let page = try await Page("para\n\n- [ ] open task\n- [x] done task\n")
        defer { page.close() }
        try await page.place(at: "para")
        let caret = page.caret
        let storage = try #require(page.textView.textStorage)
        var box = NSRange()
        storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            guard value != nil else { return }
            box = range
            stop.pointee = true
        }
        try #require(box.length > 0)
        let point = try page.point(of: box.location)
        try await page.edit { try? page.click(at: NSPoint(x: point.x + 4, y: point.y)) }
        #expect(page.source == "para\n\n- [x] open task\n- [x] done task\n")
        // The caret did not move and the task stayed rendered.
        #expect(page.caret == caret && page.active == "para")
        try await page.undo()
        #expect(page.source == "para\n\n- [ ] open task\n- [x] done task\n")
    }

    @Test func undoAndRedoRestoreText() async throws {
        let page = try await Page("alpha beta\n\ngamma\n")
        defer { page.close() }
        try await page.place(at: "beta")
        try await page.type("new ")
        try await page.act { try page.click("gamma", offset: 5) }
        try await page.type("!")
        #expect(page.source == "alpha new beta\n\ngamma!\n")
        try await page.undo()
        #expect(page.source == "alpha new beta\n\ngamma\n")
        #expect(page.caret == 21 && page.active == "gamma")
        try await page.undo()
        try await page.undo()
        #expect(page.source == "alpha beta\n\ngamma\n")
        #expect(page.caret == 6 && page.active == "alpha beta")
        try await page.redo()
        try await page.redo()
        #expect(page.source == "alpha new beta\n\ngamma!\n")
    }

    @Test(arguments: Fixture.roundTripNames)
    func typingLeavesEveryOtherByteAlone(name: String) async throws {
        let original = try Data(contentsOf: Fixture.url("roundtrip/\(name)"))
        let file = try MarkdownFile(data: original)
        let page = try await Page(data: original)
        defer { page.close() }
        if page.textView.string.isEmpty {
            try await page.act { page.editor.beginEditing() }
        } else {
            try await page.act { try page.click(at: page.point(of: page.textView.string.utf16.count / 2)) }
        }
        let at = page.source.utf16Offset(utf8: page.caret)
        try await page.type("x")
        var expected = file.text
        expected.insert("x", at: String.Index(utf16Offset: at, in: expected))
        #expect(try await page.save() == file.data(for: expected))
    }

    @Test func returnWritesTheFilesLineEnding() async throws {
        let page = try await Page("alpha\r\n\r\nbeta\r\n\r\n- item\r\n")
        defer { page.close() }
        try await page.act { try page.click("alpha", offset: 5) }
        try await page.press(#selector(NSResponder.insertNewline(_:)))
        try await page.type("new")
        #expect(page.source == "alpha\r\n\r\nnew\r\n\r\nbeta\r\n\r\n- item\r\n")
        try await page.place(at: "item", plus: 4)
        try await page.press(#selector(NSResponder.insertNewline(_:)))
        try await page.type("two")
        #expect(page.source == "alpha\r\n\r\nnew\r\n\r\nbeta\r\n\r\n- item\r\n- two\r\n")
    }

    @Test func returnContinuesAndEndsLists() async throws {
        let page = try await Page("1. one\n")
        defer { page.close() }
        try await page.place(at: "one", plus: 3)
        try await page.press(#selector(NSResponder.insertNewline(_:)))
        #expect(page.source == "1. one\n2. \n")
        try await page.press(#selector(NSResponder.insertNewline(_:)))
        try await page.type("after")
        #expect(page.source == "1. one\n\nafter\n")
    }

    @Test(arguments: [("## Title", "Title"), ("- item", "item"), ("3. item", "item"), ("- [ ] task", "task"), ("> said", "said")])
    func backspaceAfterAMarkRemovesIt(source: String, result: String) async throws {
        let page = try await Page(source + "\n")
        defer { page.close() }
        try await page.place(at: result)
        try await page.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(page.source == result + "\n")
    }

    @Test func backspaceAtBlockStartJoinsTheLines() async throws {
        let page = try await Page("one\n\ntwo\n")
        defer { page.close() }
        try await page.place(at: "two")
        try await page.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(page.source == "one\ntwo\n")
    }

    @Test func tabIndentsListItemsAndMovesThroughTables() async throws {
        let page = try await Page("- a\n- b\n\n| c | d |\n|---|---|\n| e | f |\n")
        defer { page.close() }
        try await page.place(at: "b")
        try await page.press(#selector(NSResponder.insertTab(_:)))
        #expect(page.source.hasPrefix("- a\n  - b\n"))
        try await page.press(#selector(NSResponder.insertBacktab(_:)))
        #expect(page.source.hasPrefix("- a\n- b\n"))
        try await page.place(at: "c")
        try await page.act { page.textView.doCommand(by: #selector(NSResponder.insertTab(_:))) }
        #expect((page.textView.string as NSString).substring(with: page.textView.selectedRange()) == "d")
        try await page.act { page.textView.doCommand(by: #selector(NSResponder.insertTab(_:))) }
        #expect((page.textView.string as NSString).substring(with: page.textView.selectedRange()) == "e")
    }

    @Test func markedTextReachesTheFileOnlyWhenCommitted() async throws {
        let page = try await Page("say \n\nend\n")
        defer { page.close() }
        try await page.place(at: "say", plus: 4)
        let none = NSRange(location: NSNotFound, length: 0)
        try await page.act {
            page.textView.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
        }
        #expect(page.textView.hasMarkedText())
        #expect(page.source == "say \n\nend\n")
        try await page.edit {
            page.textView.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
            page.textView.insertText("日本", replacementRange: none)
        }
        #expect(!page.textView.hasMarkedText())
        #expect(page.source == "say 日本\n\nend\n")
        #expect(page.shown.hasPrefix("say 日本\n"))
        try await page.undo()
        #expect(page.source == "say \n\nend\n")
    }

    @Test func pasteTakesPlainTextWithTheFilesLineEnding() async throws {
        let page = try await Page("start \r\nnext\r\n")
        defer { page.close() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("a\nb", forType: .string)
        try await page.place(at: "start", plus: 6)
        try await page.edit { page.textView.paste(from: pasteboard) }
        #expect(page.source == "start a\r\nb\r\nnext\r\n")
    }

    @Test func copyPutsMarkdownAndRichTextOnThePasteboard() async throws {
        let page = try await Page("# Head\n\nwith **bold** text\n")
        defer { page.close() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try await page.act { page.textView.selectAll(nil) }
        #expect(page.editor.writeSelection(to: pasteboard))
        #expect(pasteboard.string(forType: .string) == "# Head\n\nwith **bold** text\n")
        #expect(pasteboard.string(forType: .html)?.contains("<strong>bold</strong>") == true)
        let rtf = try #require(pasteboard.data(forType: .rtf))
        let rich = try #require(NSAttributedString(rtf: rtf, documentAttributes: nil))
        #expect(rich.string.contains("bold") && !rich.string.contains("**"))
    }

    @Test func droppedTextMovesAsOneUndoStep() async throws {
        let page = try await Page("one two\n")
        defer { page.close() }
        try await page.place(at: "one")
        try await page.act { page.textView.setSelectedRange(NSRange(location: 0, length: 4)) }
        let end = (page.textView.string as NSString).range(of: "two").location + 3
        try await page.edit { _ = page.editor.drop("one ", at: end, moving: true) }
        #expect(page.source == "twoone \n")
        try await page.undo()
        #expect(page.source == "one two\n")
    }

    @Test func clickingALinkEditsAndCommandClickOpensIt() async throws {
        let page = try await Page("go [there](other.md) now\n\nrest\n")
        defer { page.close() }
        let spy = DelegateSpy()
        page.editor.delegate = spy
        let point = try page.point(of: page.index(of: "there") + 2)
        try await page.act { try page.click(at: point, modifiers: .command) }
        #expect(spy.links == ["other.md"])
        #expect(page.active == nil)
        try await page.act { try page.click(at: point) }
        #expect(spy.links == ["other.md"])
        #expect(page.active == "go [there](other.md) now")
    }

    @Test func formatCommandsToggle() async throws {
        let page = try await Page("a word here\n")
        defer { page.close() }
        #expect(page.editor.state(of: .bold) == nil)
        try await page.place(at: "word", plus: 2)
        try await page.edit { page.editor.perform(.bold) }
        #expect(page.source == "a **word** here\n")
        #expect(page.editor.state(of: .bold) == .on)
        try await page.edit { page.editor.perform(.bold) }
        #expect(page.source == "a word here\n")
        try await page.edit { page.editor.perform(.heading(2)) }
        #expect(page.source == "## a word here\n")
        try await page.edit { page.editor.perform(.heading(2)) }
        #expect(page.source == "a word here\n")
        try await page.edit { page.editor.perform(.taskList) }
        #expect(page.source == "- [ ] a word here\n")
    }

    @Test func selectionAcrossBlocksActivatesItsMovingEnd() async throws {
        let page = try await Page("alpha one\n\nbeta two\n")
        defer { page.close() }
        try await page.place(at: "one")
        try await page.act { page.textView.doCommand(by: #selector(NSResponder.moveDownAndModifySelection(_:))) }
        #expect(page.active == "beta two")
        #expect(page.editor.anchor == 6)
        try await page.type("!")
        #expect(page.source.hasPrefix("alpha !"))
        try await page.undo()
        #expect(page.source == "alpha one\n\nbeta two\n")
    }

    @Test func arrowsMoveFromBlockToBlock() async throws {
        let page = try await Page("one\n\ntwo\n")
        defer { page.close() }
        try await page.place(at: "one", plus: 3)
        try await page.act { page.textView.doCommand(by: #selector(NSResponder.moveRight(_:))) }
        #expect(page.active == "two" && page.caret == 5)
        try await page.act { page.textView.doCommand(by: #selector(NSResponder.moveLeft(_:))) }
        #expect(page.active == "one" && page.caret == 3)
    }

    @Test func newEmptyDocumentOpensInEditing() async throws {
        let document = MarkdownDocument()
        document.makeWindowControllers()
        let controller = try #require(document.windowControllers.first as? DocumentWindowController)
        defer { document.updateChangeCount(.changeCleared); document.close() }
        controller.showWindow(nil)
        try await settle()
        let editor = try #require(controller.editor as? LivePageEditor)
        #expect(editor.isEditing)
        try await userAction(on: document) {
            editor.textView.insertText("#", replacementRange: editor.textView.selectedRange())
            editor.textView.insertText(" ", replacementRange: editor.textView.selectedRange())
            editor.textView.insertText("Hi", replacementRange: editor.textView.selectedRange())
        }
        #expect(document.textStorage.string == "# Hi")
        #expect(editor.textView.string == "# Hi")
    }

    // MARK: Outline

    @Test func reportsOutlineAndCurrentHeading() async throws {
        let filler = String(repeating: "line\n\n", count: 60)
        let page = try await Page("# One\n\n\(filler)## Two\n\n\(filler)")
        defer { page.close() }
        let spy = DelegateSpy()
        page.editor.delegate = spy
        try await page.place(at: "## Two")
        try await Task.sleep(for: .milliseconds(300))
        #expect(spy.heading == 1)
        try await page.type("x")
        try await Task.sleep(for: .milliseconds(300))
        #expect(spy.outline.map(\.level) == [1] || spy.outline.map(\.level) == [1, 2])
        try await page.undo()
        try await Task.sleep(for: .milliseconds(300))
        #expect(spy.outline.map(\.title) == ["One", "Two"])
        try await page.escape()
        page.editor.scroll(toHeadingAt: 0)
        try await Task.sleep(for: .milliseconds(400))
        #expect(spy.heading == 0)
    }

    // MARK: Find

    @Test func findLocatesTextInRenderedBlocks() async throws {
        let page = try await Page("Needle first.\n\nA **needle** again [link](https://example.com/needle).\n")
        defer { page.close() }
        page.editor.perform(find: .showFindInterface)
        page.editor.search(for: "needle")
        let editor = page.editor
        #expect(editor.find.matches.count == 3)
        #expect(editor.find.bar?.countLabel.stringValue == "1 of 3")
        let shown = page.textView.string as NSString
        let ranges = editor.find.matches.compactMap { editor.pageRange(of: $0) }
        #expect(ranges.map { shown.substring(with: $0) } == ["Needle", "needle", "link"])
        // Finding does not activate a block.
        #expect(page.active == nil)
        /// What is highlighted on the page, and whether as the current hit.
        func highlights() throws -> [(NSRange, Bool)] {
            let layout = try #require(page.textView.textLayoutManager)
            let content = try #require(layout.textContentManager)
            let theme = try #require(editor.theme)
            var found: [(NSRange, Bool)] = []
            layout.enumerateRenderingAttributes(from: layout.documentRange.location, reverse: false) { _, attributes, range in
                if let colour = attributes[.backgroundColor] as? NSColor {
                    let start = content.offset(from: content.documentRange.location, to: range.location)
                    let length = content.offset(from: range.location, to: range.endLocation)
                    found.append((NSRange(location: start, length: length), colour == theme[ColorRole.findCurrent]))
                }
                return true
            }
            return found
        }
        #expect(try highlights().map(\.0) == ranges)
        #expect(try highlights().map(\.1) == [true, false, false])
        editor.findNext(forward: true)
        #expect(editor.find.bar?.countLabel.stringValue == "2 of 3")
        #expect(try highlights().map(\.1) == [false, true, false])
        editor.search(for: "Needle")
        #expect(editor.find.bar?.countLabel.stringValue == "1 of 1")
        editor.search(for: "absent")
        #expect(editor.find.bar?.countLabel.stringValue == "Not found")
    }

    @Test func doneSelectsTheCurrentHit() async throws {
        let page = try await Page("intro\n\nsome **word** here\n")
        defer { page.close() }
        page.editor.perform(find: .showFindInterface)
        page.editor.search(for: "word")
        try await page.act { page.editor.find.bar?.doneButton.performClick(nil) }
        #expect(page.editor.find.bar == nil)
        #expect(page.active == "some **word** here")
        #expect((page.textView.string as NSString).substring(with: page.textView.selectedRange()) == "word")
    }

    @Test func replaceAllIsOneUndoStep() async throws {
        let page = try await Page("cat and cat\n\n[cat](cat.md)\n")
        defer { page.close() }
        page.editor.perform(find: .showReplaceInterface)
        page.editor.search(for: "cat")
        let bar = try #require(page.editor.find.bar)
        bar.replaceField.stringValue = "dog"
        try await page.edit { bar.replaceAllButton.performClick(nil) }
        #expect(page.source == "dog and dog\n\n[dog](dog.md)\n")
        #expect(page.active == nil)
        try await page.undo()
        #expect(page.source == "cat and cat\n\n[cat](cat.md)\n")
        #expect(page.document.undoManager?.canUndo == false)
    }
}

/// Faults that changed or lost text the user had not touched.
@MainActor
@Suite(.serialized)
struct TextFaultTests {
    @Test(arguments: [
        ("```\r\nlet a\r\nlet b\r\n```\r\n", "let a\r\nlet b\r\n"),
        ("```\rlet a\rlet b\r```\r", "let a\rlet b\r"),
        ("~~~\r\nlet a\nlet b\r\n~~~\r\n", "let a\nlet b\r\n"),
    ])
    func turningCodeBlockOffKeepsTheCode(source: String, result: String) async throws {
        let page = try await Page(source)
        defer { page.close() }
        try await page.place(at: "let a")
        try await page.edit { page.editor.perform(.codeBlock) }
        #expect(page.source.utf8.elementsEqual(result.utf8))
    }

    @Test func replaceAllKeepsTheEndingsBetweenHits() async throws {
        let page = try await Page("cat\r\none\ntwo\rthree\r\ncat\r\nend\r\n")
        defer { page.close() }
        page.editor.perform(find: .showReplaceInterface)
        page.editor.search(for: "cat")
        let bar = try #require(page.editor.find.bar)
        bar.replaceField.stringValue = "dog"
        try await page.edit { bar.replaceAllButton.performClick(nil) }
        #expect(page.source.utf8.elementsEqual("dog\r\none\ntwo\rthree\r\ndog\r\nend\r\n".utf8))
    }

    @Test func multiLineCommandsKeepEachLinesEnding() async throws {
        let page = try await Page("one\ntwo\r\nthree\r\n\r\nend\r\n")
        defer { page.close() }
        let last = page.source.utf8.count(upTo: "three") + 5
        try await page.act { page.editor.edit(anchor: 0, head: last) }
        try await page.edit { page.editor.perform(.bulletedList) }
        #expect(page.source.utf8.elementsEqual("- one\n- two\r\n- three\r\n\r\nend\r\n".utf8))
    }

    @Test func nestedTabKeepsEachLinesEnding() async throws {
        let page = try await Page("- a\r\n- b\n  - c\r\n- d\r\n")
        defer { page.close() }
        try await page.place(at: "b")
        try await page.press(#selector(NSResponder.insertTab(_:)))
        #expect(page.source.utf8.elementsEqual("- a\r\n  - b\n    - c\r\n- d\r\n".utf8))
    }

    @Test func draggedTextKeepsItsEndings() async throws {
        let page = try await Page("one\ntwo\r\nthree\r\n\r\nend\r\n")
        defer { page.close() }
        try await page.place(at: "one")
        try await page.act { page.textView.setSelectedRange(NSRange(location: 0, length: 4)) }
        let target = (page.textView.string as NSString).range(of: "three").location + 5
        try await page.edit { _ = page.editor.drop("one\n", at: target, moving: true) }
        #expect(page.source.utf8.elementsEqual("two\r\nthreeone\n\r\n\r\nend\r\n".utf8))
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func shiftTabOutdentsTabIndentedItems(ending: String) async throws {
        let page = try await Page("- a\(ending)\t- b\(ending)\t\t- c\(ending)")
        defer { page.close() }
        try await page.place(at: "b")
        try await page.press(#selector(NSResponder.insertBacktab(_:)))
        #expect(page.source.utf8.elementsEqual("- a\(ending)- b\(ending)\t- c\(ending)".utf8))
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func returnOnAnEmptyTabIndentedItemOutdentsIt(ending: String) async throws {
        let page = try await Page("- a\(ending)\t- \(ending)")
        defer { page.close() }
        try await page.place(at: "\t- ", plus: 3)
        try await page.press(#selector(NSResponder.insertNewline(_:)))
        #expect(page.source.utf8.elementsEqual("- a\(ending)- \(ending)".utf8))
    }

    @Test(arguments: [
        // Marker, text with the selection between the bars, result.
        ("*", "|**bold**|", "***bold***"),
        ("*", "**|bold|**", "***bold***"),
        ("**", "|*word*|", "***word***"),
        ("**", "*|word|*", "***word***"),
        ("*", "|***both***|", "**both**"),
        ("*", "***|both|***", "**both**"),
        ("**", "|***both***|", "*both*"),
        ("**", "***|both|***", "*both*"),
        ("*", "|*word*|", "word"),
        ("**", "|**bold**|", "bold"),
        // Selections that start and end on different lines.
        ("**", "**|a\r\nb|**", "a\r\nb"),
        ("*", "*|a\rb|*", "a\rb"),
        ("**", "|**a\nb**|", "a\nb"),
        // Two runs are not one pair.
        ("**", "|**a** and **b**|", "**a and b**"),
        ("**", "**|a** and **b|**", "**a and b**"),
        ("*", "|*a* and *b*|", "*a and b*"),
        ("**", "**a|a** x|", "**aa x**"),
        ("**", "|**a**\r\n\r\n**b**|", "a\r\n\r\nb"),
    ])
    func inlineFormatsCombine(marker: String, marked: String, result: String) throws {
        let parts = marked.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let source = parts.joined()
        let start = parts[0].utf8.count
        let change = FormatEditing.toggle(marker, in: source, start: start, end: start + parts[1].utf8.count)
        #expect(try change.edit.apply(to: source).result.utf8.elementsEqual(result.utf8))
    }

    @Test func nulCharactersNeverReachTheFile() async throws {
        let page = try await Page("x\r\n")
        defer { page.close() }
        try await page.place(at: "x", plus: 1)
        try await page.type("a\0")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("b\0c\n\0d", forType: .string)
        try await page.edit { page.textView.paste(from: pasteboard) }
        try await page.edit { _ = page.editor.drop("\0e", at: 0, moving: false) }
        #expect(page.source.utf8.elementsEqual("exabc\r\nd\r\n".utf8))
        _ = try MarkdownFile(data: try await page.save())
    }

    /// Focus dimming, find highlights and the selection all recolour text after it is drawn
    /// clear, so what is hidden has to have nothing to show in any colour.
    @Test func hiddenCharactersHaveNothingToShow() async throws {
        let page = try await Page("""
            # Head

            - bullet
              - nested
            - [ ] open
            - [x] done

            1. number

            > quote
            > > nested

            ![remote](https://example.com/x.png)

            last

            """)
        defer { page.close() }
        try await page.place(at: "last")
        page.editor.options.focusMode = true
        page.editor.perform(find: .showFindInterface)
        page.editor.search(for: "e")
        try await page.act { page.textView.selectAll(nil) }
        let storage = try #require(page.textView.textStorage)
        let text = storage.string as NSString
        var hidden = 0
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, range, _ in
            guard (attributes[.foregroundColor] as? NSColor)?.alphaComponent == 0 else { return }
            hidden += range.length
            let font = attributes[.font] as? NSFont
            let inked = text.substring(with: range).contains { !$0.isWhitespace }
            #expect(!inked || (font?.pointSize ?? 1) < 1, "\(text.substring(with: range)) would show")
        }
        #expect(hidden >= 8)
    }

    @Test func aHitThatIsNoLongerThereHasNoPlace() async throws {
        let page = try await Page("needle needle\n")
        defer { page.close() }
        page.editor.perform(find: .showFindInterface)
        page.editor.search(for: "needle")
        #expect(page.editor.pageRange(of: NSRange(location: 7, length: 6)) != nil)
        #expect(page.editor.pageRange(of: NSRange(location: 500, length: 6)) == nil)
        page.editor.replaceText("x\n")
        #expect(page.editor.find.matches.isEmpty)
        #expect(page.editor.pageRange(of: NSRange(location: 7, length: 6)) == nil)
    }

    @Test func aThemeChangeWhileComposingKeepsThePage() async throws {
        let page = try await Page("say \n\nend\n")
        defer { page.close() }
        try await page.place(at: "say", plus: 4)
        try await page.act {
            page.textView.setMarkedText(
                "にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let theme = try #require(page.editor.theme)
        let other = Preferences.themes.current.resolved(
            appearance: theme.appearance == .dark ? .light : .dark, textSize: theme.textSize, increasedContrast: false)
        try await page.edit { page.editor.apply(other) }
        #expect(page.source == "say にほ\n\nend\n")
        #expect(page.shown.contains("say にほ") && page.shown.contains("end"))
    }

    @Test(arguments: [
        ("*", "see `*args` here", "*see `*args` here*"),
        ("**", "use `**kwargs`", "**use `**kwargs`**"),
        ("*", "5* hotel", "*5* hotel*"),
    ])
    func literalMarkersSurviveAFormat(marker: String, source: String, result: String) throws {
        let change = FormatEditing.toggle(marker, in: source, start: 0, end: source.utf8.count)
        #expect(try change.edit.apply(to: source).result == result)
    }

    @Test func aLinkAfterAListMarkerIsNotATaskBox() {
        #expect(LinePrefix("- [x](a.md) note").task.isEmpty)
        #expect(LinePrefix("- [x] done").task == "[x] ")
    }

    /// Apart from the format's own paired markers, the text before and after is identical.
    @Test func formatsOnlyTouchTheirOwnPairedMarkers() throws {
        // Text no format may change, whatever is selected around it.
        let literal = [
            "`*args`", "`**kwargs`", "`a ~~ b`", "[x](http://a.example/*c*)", "![y](p/**q**.png)",
            "<http://a.example/~~z~~>", "http://a.example/*u*", "\\*", "\\~\\~", "$a*b*c$",
            "<i title=\"**t**\">", "x * y", "x ** y",
        ]
        let other = ["a", "word", " ", "*it*", "**bo**", "~~st~~", "*", "**", "5* ", "\n", "\r\n\r\n"]
        var seed: UInt64 = 0x5EED
        func random(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        var failures: [String] = []
        for _ in 0..<3000 {
            let tokens = (0..<(2 + random(6))).map { _ in
                random(2) == 0 ? literal[random(literal.count)] : other[random(other.count)]
            }
            // Spaces between, so that neighbouring tokens stay what they are.
            let pieces = tokens.flatMap { [$0, " "] }.dropLast()
            let source = pieces.joined()
            let from = random(pieces.count), to = from + 1 + random(pieces.count - from)
            let start = pieces.prefix(from).joined().utf8.count
            let end = pieces.prefix(to).joined().utf8.count
            let marker = ["*", "**", "~~"][random(3)]
            let result = try FormatEditing.toggle(marker, in: source, start: start, end: end)
                .edit.apply(to: source).result
            let character = marker.first!
            func count(_ text: String, in whole: String) -> Int { whole.components(separatedBy: text).count - 1 }
            let kept = literal.allSatisfy { count($0, in: result) >= count($0, in: source) }
            // Nothing but this format's marker character comes or goes.
            let same = source.filter { $0 != character }.utf8.elementsEqual(result.filter { $0 != character }.utf8)
            if !kept || !same { failures.append("\(marker) \(start)..<\(end) of \(source.debugDescription) gave \(result.debugDescription)") }
        }
        #expect(failures.isEmpty, "\(failures.count) of 3000, first: \(failures.prefix(3))")
    }

    private static let marked = "one **bold**\n\n[a link](Page.md) two\n"

    /// Selects from the first block into the second, one of which is rendered.
    private func selectAcrossBlocks() async throws -> Page {
        let page = try await Page(Self.marked)
        try await page.place(at: "one")
        try await page.act { page.textView.selectAll(nil) }
        return page
    }

    @Test func upperCaseAcrossBlocksLeavesTheMarks() async throws {
        let page = try await selectAcrossBlocks()
        defer { page.close() }
        try await page.edit { page.textView.uppercaseWord(nil) }
        #expect(page.source.utf8.elementsEqual(Self.marked.utf8))
    }

    @Test func servicesCannotWriteRenderedTextOverSource() async throws {
        let page = try await selectAcrossBlocks()
        defer { page.close() }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString(page.textView.string.uppercased(), forType: .string)
        try await page.edit { _ = page.textView.readSelection(from: pasteboard) }
        #expect(page.source.utf8.elementsEqual(Self.marked.utf8))
        // The same request made directly, as any other rewriting command would.
        try await page.edit {
            let range = page.textView.selectedRange()
            _ = page.textView.shouldChangeText(in: range, replacementString: page.textView.string.uppercased())
        }
        #expect(page.source.utf8.elementsEqual(Self.marked.utf8))
    }

    @Test func upperCaseKeepsEachLinesEnding() async throws {
        let page = try await Page("one\ntwo\r\nthree\r\n\r\nend\r\n")
        defer { page.close() }
        try await page.place(at: "one")
        try await page.act { page.textView.setSelectedRange(NSRange(location: 0, length: 14)) }
        try await page.edit { page.textView.uppercaseWord(nil) }
        #expect(page.source.utf8.elementsEqual("ONE\nTWO\r\nTHREE\r\n\r\nend\r\n".utf8))
    }
}

/// XCTest, so it runs apart from the Swift Testing suites: the theme is the whole app's.
@MainActor
final class CustomThemeApplicationTests: XCTestCase {
    func testChosenThemeColoursTheOpenPage() async throws {
        let store = Preferences.themes
        let folder = try XCTUnwrap(store.themesFolder)
        let chosen = Preferences.defaults.string(forKey: "theme")
        let file = folder.appending(path: "Test-\(UUID().uuidString).mdtheme")
        defer {
            Preferences.defaults.set(chosen, forKey: "theme")
            try? FileManager.default.removeItem(at: file)
            store.reload()
        }
        func save(page: String, text: String) throws {
            let palette = ##"{page:"\##(page)", text:"\##(text)", accent:"#0000AA"}"##
            try Data(##"{name:"Test", light:\##(palette), dark:\##(palette)}"##.utf8).write(to: file, options: .atomic)
        }
        func wait(for condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(5)
            while !condition(), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        func hex(_ colour: NSColor?) -> String {
            guard let colour = colour?.usingColorSpace(.sRGB) else { return "none" }
            return [colour.redComponent, colour.greenComponent, colour.blueComponent]
                .map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
        }

        let page = try await Page("plain words\n")
        defer { page.close() }
        func colours() -> [String] {
            let text = page.textView.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
            return [hex(page.textView.backgroundColor), hex(page.controller.window?.backgroundColor), hex(text)]
        }

        try save(page: "#FFE0E0", text: "#102030")
        try await wait { store.entries.contains { $0.id == file.lastPathComponent } }
        store.selectTheme(file.lastPathComponent)
        try await wait { colours() == ["FFE0E0", "FFE0E0", "102030"] }
        XCTAssertEqual(colours(), ["FFE0E0", "FFE0E0", "102030"])

        try save(page: "#E0E0FF", text: "#302010")
        try await wait { colours() == ["E0E0FF", "E0E0FF", "302010"] }
        XCTAssertEqual(colours(), ["E0E0FF", "E0E0FF", "302010"])
    }
}

extension String.UTF8View {
    /// The UTF-8 offset where `text` first starts.
    func count(upTo text: String) -> Int {
        let string = String(self)
        guard let range = string.range(of: text) else { return -1 }
        return string.utf8.distance(from: string.utf8.startIndex, to: range.lowerBound)
    }
}
