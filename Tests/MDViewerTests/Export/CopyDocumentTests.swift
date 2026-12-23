import AppKit
import Testing
@testable import MDViewer

private let samplePlainText = #"""
MD Viewer sample

Every feature the app promises, in one document.

Headings

Third level

Fourth level

Fifth level

Sixth level

Inline styles

Bold, italic, both, strikethrough and inline code.

A relative link, a web link and an autolink: https://example.com/autolink.

Lists

• First item
• Second item
  • Nested item
    1. Nested numbered item
• Third item

1. One
2. Two
3. Three

Tasks

☐ Open task
☑ Finished task
  ☐ Nested task

Quote

A blockquote with bold text.

A nested quote.

Code

struct Greeting {
    let name: String

    func text() -> String {
        "Hello, \(name)!" // a comment
    }
}

def fib(n: int) -> int:
    return n if n < 2 else fib(n - 1) + fib(n - 2)

{ "name": "MD Viewer", "offline": true, "version": 1 }

A block without a language.

Table

Feature\#tStatus\#tNotes
Tables\#t✓\#tleft, centre, right
Pipes\#t✓\#ta | b

Rule

Images

A local image, by relative path:

A gradient

A remote image, which shows a placeholder and is never fetched:

Remote image

Math

Inline math: e^{i\pi} + 1 = 0 and \sqrt{a^2 + b^2}.

\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}

\sum_{k=1}^{n} k = \frac{n(n+1)}{2} \qquad
\begin{pmatrix} a & b \\ c & d \end{pmatrix}

Diagrams

Flowchart

flowchart TD
    A[Open file] --> B{Markdown?}
    B -- yes --> C[Render]
    B -- no --> D[Show error]
    C --> E((Done))

Sequence

sequenceDiagram
    participant U as User
    participant A as App
    U->>A: Double-click file
    A-->>U: Rendered page
    Note over U,A: Editing is live

Class

classDiagram
    class Document {
        +String text
        +save() void
    }
    class MarkdownDocument
    Document <|-- MarkdownDocument
    MarkdownDocument --> "1" Window : shows

State

stateDiagram-v2
    [*] --> Rendered
    Rendered --> Editing: caret enters block
    Editing --> Rendered: caret leaves block
    Rendered --> [*]

Entity relationship

erDiagram
    FOLDER ||--o{ DOCUMENT : contains
    DOCUMENT ||--|{ BLOCK : has
    DOCUMENT {
        string path
        int size
    }

The end

Press ⌘F and search for “needle”: needle, Needle, NEEDLE.
"""#

@MainActor
struct CopyDocumentTests {
    /// A pasteboard of its own, so that a test run leaves the user's clipboard alone.
    private let pasteboard = NSPasteboard.withUniqueName()

    private func copied(_ format: CopyFormat, from controller: DocumentWindowController) async -> String? {
        await controller.copyDocument(as: format, to: pasteboard)?.value
        return pasteboard.string(forType: .string)
    }

    private func copyItem(in controller: DocumentWindowController) throws -> CopyDocumentItem {
        try #require(controller.window?.toolbar?.items.lazy.compactMap { $0 as? CopyDocumentItem }.first)
    }

    @Test func markdownCopyIsTheSourceWithUnsavedAndComposingText() async throws {
        defer { pasteboard.releaseGlobally() }
        let original = "---\r\ntitle: 🇬🇭\r\n---\r\n\r\n# Héllo 👩‍👩‍👧\r\n\r\nlast"
        let page = try await Page(original)
        defer { page.close() }
        try await type(" edit 🙂", in: page.controller)
        let typed = original + " edit 🙂"
        let first = await copied(.markdown, from: page.controller)
        #expect(Array(try #require(first).utf8) == Array(typed.utf8))
        let types = pasteboard.types ?? []
        #expect(!types.contains(.rtf) && !types.contains(.html))

        page.textView.setMarkedText(
            "にほん", selectedRange: NSRange(location: 3, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        let marked = page.textView.markedRange()
        let composing = await copied(.markdown, from: page.controller)
        #expect(Array(try #require(composing).utf8) == Array((typed + "にほん").utf8))
        // Still composing: nothing was committed.
        #expect(page.textView.markedRange() == marked)
        #expect(page.source == typed)
    }

    @Test func copiesPlainTextAsAReaderSeesIt() async throws {
        defer { pasteboard.releaseGlobally() }
        let page = try await Page(data: Data(contentsOf: Fixture.url("sample/sample.md")))
        defer { page.close() }
        let text = await copied(.plainText, from: page.controller)
        #expect(text == samplePlainText)
    }

    @Test func plainTextKeepsNumbersIndentsAndFootnotes() async throws {
        defer { pasteboard.releaseGlobally() }
        let page = try await Page(
            "Note[^a] here<br>next.\r\n\r\n9. nine\r\n10. ten\r\n\r\n    more\r\n\r\n> [!TIP]\r\n> Try.\r\n\r\n```\r\na\r\nb\r\n```\r\n\r\n[^a]: The note.\r\n")
        defer { page.close() }
        let text = await copied(.plainText, from: page.controller)
        #expect(text == "Note[1] here\nnext.\n\n9. nine\n10. ten\n\n    more\n\nTip\nTry.\n\na\nb\n\n[1] The note.")
    }

    @Test func copyingChangesNothingOnThePage() async throws {
        defer { pasteboard.releaseGlobally() }
        let page = try await Page((0..<80).map { "Paragraph **\($0)**." }.joined(separator: "\n\n"))
        defer { page.close() }
        page.editor.clip.scroll(to: NSPoint(x: 0, y: 600))
        page.textView.setSelectedRange(NSRange(location: 4, length: 30))
        try await settle()
        let selection = page.textView.selectedRange()
        let origin = page.editor.clip.bounds.origin
        let shown = page.shown

        _ = await copied(.markdown, from: page.controller)
        _ = await copied(.plainText, from: page.controller)
        try await settle()

        #expect(!page.document.isDocumentEdited)
        #expect(!page.editor.isEditing)
        #expect(page.textView.selectedRange() == selection)
        #expect(page.editor.clip.bounds.origin == origin)
        #expect(page.shown == shown)
    }

    @Test func largeFileCopiedWhileLoadingIsComplete() async throws {
        defer { pasteboard.releaseGlobally() }
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let source = String(repeating: "Some **filler** text on a line.\n\n", count: 20_000) + "The very end.\n"
        let (document, controller) = try openWithWindow(try folder.write(source, to: "large.md"))
        defer { document.close() }
        let editor = try #require(controller.editor as? LivePageEditor)
        try #require(editor.loading != nil)

        let markdown = await copied(.markdown, from: controller)
        #expect(markdown == source)
        let plain = await copied(.plainText, from: controller)
        #expect(plain?.hasSuffix("Some filler text on a line.\n\nThe very end.") == true)
        #expect(plain?.utf8.count == 20_000 * "Some filler text on a line.\n\n".utf8.count + "The very end.".utf8.count)
    }

    @Test func toolbarAndMenuFollowTheDocument() async throws {
        defer { pasteboard.releaseGlobally() }
        let page = try await Page("")
        defer { page.close() }
        let item = try copyItem(in: page.controller)
        let identifiers = try #require(page.controller.window?.toolbar?.items.map(\.itemIdentifier.rawValue))
        let place = try #require(identifiers.firstIndex(of: "copyDocument"))
        #expect(identifiers[place + 1] == "viewOptions")
        let commands = try #require(MainMenu.build(delegate: AppDelegate()).item(withTitle: "Edit")?.submenu?.items)
            .filter { $0.title.hasPrefix("Copy Document") }
        #expect(commands.count == 2)

        item.validate()
        #expect(!item.isEnabled)
        #expect(commands.allSatisfy { !page.controller.validateMenuItem($0) })

        try await type("a", in: page.controller)
        item.validate()
        #expect(item.isEnabled)
        #expect(commands.allSatisfy { page.controller.validateMenuItem($0) })

        _ = await copied(.markdown, from: page.controller)
        #expect(item.image?.accessibilityDescription == "Copied")
        try await Task.sleep(for: .milliseconds(1600))
        #expect(item.image?.accessibilityDescription == "Copy Document")
    }
}
