import MDViewerKit
import XCTest
@testable import QuoinCore

/// What one keystroke costs, counted: the units the parser produced and the
/// blocks whose id is new (what a renderer has to draw again).
final class KeystrokeWorkTests: XCTestCase {

    /// Repeats lists, quotes, tables and code with identical text, so that
    /// numbering of equal blocks is exercised too.
    private static func document(bytes: Int) -> String {
        var parts: [String] = []
        var size = 0, section = 0
        while size < bytes {
            section += 1
            let part = """
            ## Section \(section)

            Plain words in paragraph \(section) with nothing special.

            Some **bold** and *italic* with `code` and a [link](https://example.com/\(section)).

            - first item
            - [ ] a task
              - nested item
            - last item

            > A quoted line
            > and another.

            ```swift
            let value = \(section)
            ```

            | a | b |
            |---|---|
            | 1 | 2 |

            """
            parts.append(part)
            size += part.utf8.count + 1
        }
        return parts.joined(separator: "\n")
    }

    /// The text before the caret, inside the unit being typed in.
    private static let targets: [(kind: String, marker: String)] = [
        ("plain paragraph", "Plain words in"),
        ("formatted paragraph", "Some **bold** and"),
        ("heading", "## Section"),
        ("list item", "- first"),
        ("task item", "- [ ] a ta"),
        ("quote", "> A quoted"),
        ("code", "let value"),
        ("table", "| 1 | 2"),
    ]

    private func work(in document: QuoinDocument, after marker: String) throws -> (units: Int, blocks: Int) {
        let source = document.source
        let middle = source.utf8.index(source.utf8.startIndex, offsetBy: source.utf8.count / 2)
        let found = try XCTUnwrap(source.range(of: marker, range: middle..<source.endIndex))
        let offset = source.utf8.distance(from: source.utf8.startIndex, to: found.upperBound)
        let result = try MarkdownConverter.parseAfterEdit(
            previous: document, edit: SourceEdit(range: ByteRange(offset: offset, length: 0), replacement: "q"))
        XCTAssertEqual(result.strategy, .incremental, marker)
        let known = Set(document.blocks.map(\.id))
        return (result.parsedUnits, result.document.blocks.count { !known.contains($0.id) })
    }

    func testWorkPerKeystrokeDoesNotGrowWithTheDocument() throws {
        let small = MarkdownConverter.parse(Self.document(bytes: 100_000))
        let large = MarkdownConverter.parse(Self.document(bytes: 1_000_000))
        XCTAssertGreaterThan(large.blocks.count, small.blocks.count * 9)
        for target in Self.targets {
            let a = try work(in: small, after: target.marker)
            let b = try work(in: large, after: target.marker)
            print("WORK \(target.kind): units parsed \(a.units)/\(b.units), blocks changed \(a.blocks)/\(b.blocks)"
                + " (100 KB \(small.blocks.count) blocks / 1 MB \(large.blocks.count) blocks)")
            XCTAssertEqual(a.units, b.units, target.kind)
            XCTAssertEqual(a.blocks, b.blocks, target.kind)
            XCTAssertLessThanOrEqual(b.units, 20, target.kind)
            XCTAssertLessThanOrEqual(b.blocks, 1, target.kind)
        }
    }

    func testTypingInOneLongListParsesOnlyNearTheItem() throws {
        let items = (0..<2000).map { "- item number \($0)" }.joined(separator: "\n")
        let result = try MarkdownConverter.parseAfterEdit(
            previous: MarkdownConverter.parse(items),
            edit: SourceEdit(range: ByteRange(offset: items.utf8.count / 2, length: 0), replacement: "q"))
        XCTAssertEqual(result.strategy, .incremental)
        XCTAssertLessThanOrEqual(result.parsedUnits, 10)
    }
}

/// The session hands back the file's own bytes.
@MainActor
final class RoundTripTests: XCTestCase {

    private func fixtures() throws -> [(name: String, data: Data)] {
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let folder = root.appendingPathComponent("Fixtures/roundtrip")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".md") }
        XCTAssertGreaterThan(names.count, 10)
        return try names.sorted().map { ($0, try Data(contentsOf: folder.appendingPathComponent($0))) }
    }

    func testUneditedAndVisitedTextIsUnchanged() throws {
        for (name, data) in try fixtures() {
            let file = try MarkdownFile(data: data)
            let session = DocumentSession(text: file.text)
            for offset in 0...file.text.utf8.count { _ = session.document.activeUnit(at: offset) }
            XCTAssertEqual(file.data(for: session.text), data, name)
        }
    }

    func testOneEditChangesOnlyTheEditedBytes() throws {
        for (name, data) in try fixtures() {
            let file = try MarkdownFile(data: data)
            let session = DocumentSession(text: file.text)
            // The end of the first paragraph, or of the text.
            let paragraph = session.document.blocks.first {
                if case .paragraph = $0.kind { true } else { false }
            }
            let offset = paragraph?.range.upperBound ?? file.text.utf8.count
            try session.apply(SourceEdit(range: ByteRange(offset: offset, length: 0), replacement: "Q"))
            var expected = Array(file.text.utf8)
            expected.insert(UInt8(ascii: "Q"), at: offset)
            XCTAssertTrue(session.text.utf8.elementsEqual(expected), name)
            let saved = file.data(for: session.text)
            XCTAssertEqual(saved.count - data.count, file.data(for: "Q").count - file.data(for: "").count, name)
            XCTAssertNotNil(session.undo(), name)
            XCTAssertEqual(file.data(for: session.text), data, name)
        }
    }

    func testReturnInsertsTheFilesLineEnding() throws {
        for ending in ["\n", "\r\n", "\r"] {
            let session = DocumentSession(text: "one\(ending)\(ending)two\(ending)")
            let result = try session.apply(SourceEdit(range: ByteRange(offset: 3, length: 0), replacement: "\n\n"))
            XCTAssertEqual(
                Array(session.text.utf8), Array("one\(ending)\(ending)\(ending)\(ending)two\(ending)".utf8))
            XCTAssertEqual(result.caret, 3 + 2 * ending.utf8.count)
        }
    }

    func testCheckboxToggleChangesOneByte() throws {
        let source = "- [ ] a\r\n  - [x] b\r\n\r\n> - [ ] c\r\n"
        let session = DocumentSession(text: source)
        for (line, expected) in [("b", "- [ ] a\r\n  - [ ] b\r\n\r\n> - [ ] c\r\n"),
                                 ("c", "- [ ] a\r\n  - [ ] b\r\n\r\n> - [x] c\r\n")] {
            let text = session.text
            let found = try XCTUnwrap(text.range(of: line))
            try session.toggleTask(at: text.utf8.distance(from: text.startIndex, to: found.lowerBound))
            XCTAssertEqual(session.text, expected)
        }
    }

    func testTheParseAfterAPauseSettlesALaterDefinition() async throws {
        let session = DocumentSession(text: "See [a].\n\nMiddle.\n\nTail.\n")
        session.reparseDelay = .seconds(60)
        let end = session.text.utf8.count
        try session.apply(SourceEdit(range: ByteRange(offset: end, length: 0), replacement: "\n[a]: /x\n"))
        var settled: QuoinDocument?
        session.onReparse = { settled = $0 }
        await session.reparseNow()
        XCTAssertTrue(session.document.hasSameContent(as: MarkdownConverter.parse(session.text)))
        XCTAssertTrue(settled == nil || settled?.blocks == session.document.blocks)
    }
}

/// Spec section 2: what counts as one block.
final class ActiveUnitTests: XCTestCase {

    func testEveryKindOfUnitHasItsOwnLines() {
        let source = [
            "---", "a: 1", "---", "",
            "# Head", "",
            "- one", "  more", "  - nested", "- [x] two", "",
            "> quote", "> still", "",
            "![alone](a.png)", "",
            "<div>", "x", "</div>", "",
            "Ref[^1].", "",
            "[^1]: Foot.",
        ].joined(separator: "\r\n")
        let document = MarkdownConverter.parse(source)
        func unit(_ needle: String) -> (ActiveUnit.Kind, String) {
            let found = source.range(of: needle)!
            let unit = document.activeUnit(at: source.utf8.distance(from: source.startIndex, to: found.lowerBound))
            return (unit.kind, source.substring(in: unit.range)!)
        }
        func expect(_ needle: String, _ kind: ActiveUnit.Kind, _ text: String, line: UInt = #line) {
            let actual = unit(needle)
            XCTAssertEqual(actual.0, kind, line: line)
            XCTAssertEqual(Array(actual.1.utf8), Array(text.utf8), line: line)
        }
        expect("a: 1", .frontMatter, "---\r\na: 1\r\n---")
        expect("Head", .heading(level: 1), "# Head")
        expect("more", .listItem(ordered: false, number: 1, task: nil), "- one\r\n  more")
        expect("nested", .listItem(ordered: false, number: 1, task: nil), "  - nested")
        expect("two", .listItem(ordered: false, number: 2, task: .checked), "- [x] two")
        expect("still", .quote, "> quote\r\n> still")
        expect("alone", .image, "![alone](a.png)")
        expect("x\r\n</div>", .html, "<div>\r\nx\r\n</div>")
        expect("Foot", .footnote(id: "1"), "[^1]: Foot.")
    }
}
