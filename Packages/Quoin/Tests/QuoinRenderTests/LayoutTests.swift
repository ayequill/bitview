import AppKit
import MDViewerKit
import QuoinCore
import Testing
@testable import QuoinRender

@MainActor
@Suite struct BlockHeightTests {
    private func height(_ source: String, active: String?) -> CGFloat {
        let theme = theme()
        let rendered = page(source, active: active, with: renderer(theme)).page
        return PageView(rendered.attributed, theme: theme).contentHeight
    }

    /// The kinds spec section 2 says must not move the page when they show
    /// their Markdown.
    @Test(arguments: [
        ("# Heading\n\nAfter.", "# Heading"),
        ("### Third\n\nAfter.", "### Third"),
        ("- one\n- two\n\nAfter.", "- two"),
        ("- one\n    - nested\n\nAfter.", "- nested"),
        ("1. one\n2. two\n\nAfter.", "1. one"),
        ("- [ ] open\n- [x] done\n\nAfter.", "- [x]"),
        ("> quoted\n\nAfter.", "> quoted"),
        ("> one\n>\n> two\n\nAfter.", "> one"),
        ("> [!NOTE]\n> Body.\n\nAfter.", "> Body"),
        ("Before.\n\n---\n\nAfter.", "---"),
        ("Before.\n\n```swift\nlet a = 1\nlet b = 2\n```\n\nAfter.", "let a"),
        ("Before.\n\n    indented\n    code\n\nAfter.", "indented"),
        ("---\ntitle: x\n---\n\nAfter.", "title"),
        ("Before.\n\n| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n\nAfter.", "| 1"),
        ("Before.\n\n![g](images/gradient.png)\n\nAfter.", "!["),
        ("Before.\n\nA short paragraph with **bold**.\n\nAfter.", "A short"),
    ])
    func keepsItsHeightWhenActive(source: String, marker: String) {
        #expect(height(source, active: marker) == height(source, active: nil), "\(source)")
    }

    /// A formula keeps its place and the source opens under it.
    @Test func formulaGrowsByItsSourceRows() {
        let source = "Before.\n\n$$\nx^2\n$$\n\nAfter."
        #expect(height(source, active: "x^2") == height(source, active: nil) + 3 * 22 + 5)
    }
}

@MainActor
@Suite struct ThemeSwitchTests {
    private static let source = "# Title\n\nText with `code` and a [link](a.md).\n\n```swift\nlet a = 1\n```\n"

    private func attributes(_ marker: String, _ theme: ResolvedTheme) -> (color: NSColor?, font: NSFont?) {
        let text = page(Self.source, with: renderer(theme)).page.attributed
        let at = (text.string as NSString).range(of: marker).location
        return (text.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor,
                text.attribute(.font, at: at, effectiveRange: nil) as? NSFont)
    }

    @Test func followsThemeAppearanceTextSizeAndContrast() {
        let base = attributes("Text", theme())
        #expect(base.color == theme()[.text])
        #expect(base.font?.pointSize == 17)
        #expect(attributes("Text", theme("board", .dark)).color != base.color)
        #expect(attributes("Text", theme("galley")).font?.familyName == "Charter")
        #expect(attributes("Text", theme(size: 24)).font?.pointSize == 24)
        #expect(attributes("link", theme()).color != attributes("link", theme(contrast: true)).color)
    }

    /// A cache filled under one theme must not serve another.
    @Test func cachedBlocksAreRemadeForANewTheme() {
        let document = MarkdownConverter.parse(Self.source)
        var cache: [BlockID: NSAttributedString] = [:]
        var preview: HeldPreview?
        let light = renderer(theme()).render(document, activeUnit: nil, cache: &cache, preview: &preview)
        let dark = renderer(theme("board", .dark)).render(
            document, activeUnit: nil, cache: &cache, preview: &preview)
        #expect(dark.attributed.isEqual(to: renderer(theme("board", .dark)).render(document).attributed)
            || dark.attributed.string == light.attributed.string)
        let color = dark.attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(color == theme("board", .dark)[.heading])
    }

    @Test func pageViewTakesTheThemeColours() {
        let dark = theme("board", .dark)
        let view = PageView(page("Text", with: renderer(dark)).page.attributed, theme: dark)
        #expect(view.textView.backgroundColor == dark[.page])
        #expect(view.textView.insertionPointColor == dark[.caret])
        #expect(view.textView.textContainerOrigin == NSPoint(x: (860 - 724) / 2, y: 60))
        #expect(view.textView.textContainer?.size.width == CGFloat(724))
    }
}

/// `update` must leave the storage as a full render would.
@MainActor
@Suite struct UpdateTests {
    private static let start = """
        # Title

        First paragraph.

        - one
        - two
            - nested
        - three

        > quoted

        ```swift
        let a = 1
        ```

        | a | b |
        |---|---|
        | 1 | 2 |

        Last[^1].

        [^1]: A note.
        """

    /// Edits in order, each with the text that marks where the caret then is.
    private static let steps: [(find: String, replace: String, caret: String?)] = [
        ("First", "First", "First"),                              // activate a paragraph
        ("First paragraph.", "First **paragraph**.", "First"),    // type in it
        ("First **paragraph**.", "First\n\n**paragraph**.", "**paragraph"), // split it
        ("First\n\n**paragraph**.", "First **paragraph**.", "First"),       // join it again
        ("First", "First", "- two"),                              // move into a list
        ("- two", "- two edited", "- two edited"),
        ("- two edited", "- two edited", "- nested"),             // item to item
        ("- three", "- three\n- four", "- four"),                 // new item
        ("> quoted", "> quoted more", "> quoted"),
        ("let a = 1", "let a = 1\nlet b = 2", "let b"),
        ("| 1 | 2 |", "| 10 | 2 |", "| 10"),
        ("# Title", "# Title", nil),                              // back to reading
        ("Last[^1].", "Last[^1].\n\nNew.", "New."),               // add a block
        ("New.", "", nil),                                        // and remove it
        ("# Title\n\n", "", "First"),                             // remove the first block
    ]

    @Test func patchedPageMatchesAFullRender() throws {
        let renderer = renderer()
        var source = Self.start
        var cache: [BlockID: NSAttributedString] = [:]
        var preview: HeldPreview?
        var document = MarkdownConverter.parse(source)
        var page = renderer.render(document, activeUnit: nil, cache: &cache, preview: &preview)
        let storage = NSTextStorage(attributedString: page.attributed)

        for step in Self.steps {
            let found = try #require(source.range(of: step.find))
            source.replaceSubrange(found, with: step.replace)
            document = MarkdownConverter.parse(source)
            let unit = try step.caret.map { marker in
                let at = try #require(source.range(of: marker)).lowerBound.utf16Offset(in: source)
                return document.activeUnit(at: try #require(
                    EditMapping.utf8Offset(inText: source, utf16Offset: at)))
            }
            page = try #require(renderer.update(
                storage, page: page, document: document, activeUnit: unit, cache: &cache, preview: &preview))
            let full = renderer.render(document, activeUnit: unit)
            let expected = NSTextStorage(attributedString: full.attributed)
            #expect(storage.string == expected.string, "\(step)")
            #expect(differences(storage, expected).isEmpty, "\(step): \(differences(storage, expected))")
            #expect(page.blockRanges == full.blockRanges, "\(step)")
            #expect(page.activeEditableRange == full.activeEditableRange, "\(step)")
        }
    }

    /// Where the two differ in anything that is drawn or laid out. Pictures are
    /// new objects each render, so only their sizes are compared.
    private func differences(_ a: NSAttributedString, _ b: NSAttributedString) -> [String] {
        guard a.length == b.length else { return ["length \(a.length) \(b.length)"] }
        var found: [String] = []
        for index in 0..<a.length {
            let left = a.attributes(at: index, effectiveRange: nil)
            let right = b.attributes(at: index, effectiveRange: nil)
            for key in [NSAttributedString.Key.font, .foregroundColor, .paragraphStyle, QuoinAttribute.lineDecoration,
                        QuoinAttribute.blockGap, QuoinAttribute.inlineBox, QuoinAttribute.editableSource] {
                if !((left[key] as? NSObject)?.isEqual(right[key]) ?? (right[key] == nil)) {
                    found.append("\(key.rawValue) at \(index)")
                }
            }
            if found.count > 3 { break }
        }
        return found
    }

    /// Return leaves the caret on an empty line, which no block holds.
    @Test func anEmptyLineIsEditable() throws {
        let renderer = renderer()
        var cache: [BlockID: NSAttributedString] = [:]
        var preview: HeldPreview?
        var document = MarkdownConverter.parse("")
        var page = renderer.render(
            document, activeUnit: document.activeUnit(at: 0), cache: &cache, preview: &preview)
        #expect(page.activeEditableRange == NSRange(location: 0, length: 0))

        document = MarkdownConverter.parse("A.\n\n\n\nB.")
        page = renderer.render(document, activeUnit: document.activeUnit(at: 4), cache: &cache, preview: &preview)
        let editable = try #require(page.activeEditableRange)
        #expect(editable.length == 0 && editable.location == 3)
        let storage = NSTextStorage(attributedString: page.attributed)

        document = MarkdownConverter.parse("A.\n\nx\n\nB.")
        page = try #require(renderer.update(
            storage, page: page, document: document, activeUnit: document.activeUnit(at: 4),
            cache: &cache, preview: &preview))
        #expect(storage.string == renderer.render(document, activeUnit: document.activeUnit(at: 4)).attributed.string)
        #expect(page.activeEditableRange == NSRange(location: 3, length: 1))
        #expect(page.blockRanges.count == 3)
    }

    @Test func aKeystrokeReplacesOnlyTheEditedBlock() throws {
        let renderer = renderer()
        var cache: [BlockID: NSAttributedString] = [:]
        var preview: HeldPreview?
        let before = "Alpha.\n\nBravo.\n\nCharlie."
        let after = "Alpha.\n\nBravo!.\n\nCharlie."
        var document = MarkdownConverter.parse(before)
        let page = renderer.render(
            document, activeUnit: document.activeUnit(at: 8), cache: &cache, preview: &preview)
        let storage = NSTextStorage(attributedString: page.attributed)
        let observer = EditObserver()
        storage.delegate = observer
        document = MarkdownConverter.parse(after)
        _ = try #require(renderer.update(
            storage, page: page, document: document, activeUnit: document.activeUnit(at: 8),
            cache: &cache, preview: &preview))
        let edited = try #require(observer.edited)
        // Nothing of the other two paragraphs' text is replaced.
        #expect(edited.location >= 6 && NSMaxRange(edited) <= storage.length - 8)
    }
}

private final class EditObserver: NSObject, NSTextStorageDelegate {
    var edited: NSRange?

    func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange, changeInLength delta: Int
    ) {
        if editedMask.contains(.editedCharacters) { edited = editedRange }
    }
}
