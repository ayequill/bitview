import XCTest
@testable import QuoinCore

/// Deep nesting once overflowed the stack of the thread that parsed it.
final class NestingLimitTests: XCTestCase {

    private static func repeated(_ text: String, _ count: Int) -> String {
        String(repeating: text, count: count)
    }

    /// Every shape that recurses, far past the limits.
    static let hostile: [String: String] = [
        "quotes": repeated(">", 2000) + " needle\n",
        "spaced quotes": repeated("> ", 2000) + "needle\n",
        "bullets on one line": repeated("- ", 2000) + "needle\n",
        "numbers on one line": repeated("1. ", 2000) + "needle\n",
        "mixed on one line": repeated("> - 1) + * ", 400) + "needle\n",
        "indented list": (0..<300).map { repeated("  ", $0) + "- level \($0)\n" }.joined(),
        "tabbed list": (0..<300).map { repeated("\t", $0) + "- level \($0)\n" }.joined(),
        "quoted list": (0..<200).map { "> " + repeated("  ", $0) + "* level \($0)\n" }.joined(),
        "stars": repeated("*", 3000) + "a" + repeated("*", 3000) + "\n",
        "nested emphasis": repeated("*a **b ", 1000) + "x" + repeated(" b** a*", 1000) + "\n",
        "punctuated emphasis": repeated(".**a ", 1000) + "x" + repeated(" a**.", 1000) + "\n",
        "underscores": repeated("_a __b ", 1000) + "x" + repeated(" b__ a_", 1000) + "\n",
        "strikethrough": repeated("~a ~~b ", 1000) + "x" + repeated(" b~~ a~", 1000) + "\n",
        "images": repeated("![", 2000) + "x" + repeated("](u)", 2000) + "\n",
        "brackets": repeated("[", 3000) + "x" + repeated("]", 3000) + "\n",
        "emphasis over lines": repeated("*a\n", 2000) + "x" + repeated("\na*", 2000) + "\n",
        "emphasis in quotes and math": repeated(">", 100) + " $x$ " + repeated("*a ", 500) + "y" + repeated(" a*", 500) + "\n",
        "emphasis in a footnote": "note[^1]\n\n[^1]: " + repeated("*a ", 500) + "y" + repeated(" a*", 500) + "\n",
        "everything at once": repeated("> ", NestingLimit.containers) + "# " + repeated("*![", NestingLimit.inlines)
            + "x" + repeated("](u)*", NestingLimit.inlines) + "\n",
        "deepest allowed": (0..<NestingLimit.containers).map {
            repeated("  ", $0) + "- " + repeated("**a ", 4) + "[b](u)" + repeated(" a**", 4) + "\n"
        }.joined(),
    ]

    /// Background threads have 544 KB, and this is a Debug build in `swift test`.
    func testHostileNestingParsesOnASmallStack() {
        for (name, source) in Self.hostile {
            let done = DispatchSemaphore(value: 0)
            let thread = Thread {
                let document = MarkdownConverter.parse(source)
                XCTAssertEqual(document.source, source, name)
                _ = document.activeUnit(at: document.source.utf8.count / 2)
                for index in document.blocks.indices { _ = document.units(inBlock: index) }
                _ = document.hasSameContent(as: MarkdownConverter.parse(source))
                done.signal()
            }
            thread.stackSize = 448 * 1024
            thread.start()
            done.wait()
        }
    }

    private func text(_ source: String) -> String {
        func inline(_ value: Inline) -> String { [value].plainText }
        func walk(_ blocks: [Block]) -> String {
            blocks.map { block in
                switch block.kind {
                case .paragraph(let inlines): inlines.map(inline).joined()
                case .blockQuote(let children), .callout(_, let children): walk(children)
                case .list(let items, _, _): items.map { walk($0.blocks) }.joined()
                case .codeBlock(_, let code): code
                default: ""
                }
            }.joined(separator: "\n")
        }
        return walk(MarkdownConverter.parse(source).blocks)
    }

    func testDeeperMarksAreTextInTheDeepestLevel() {
        let limit = NestingLimit.containers
        XCTAssertEqual(text(Self.repeated(">", limit + 3) + " needle"), ">>> needle")
        XCTAssertEqual(text(Self.repeated(">", limit) + " needle"), "needle")
        XCTAssertEqual(text(Self.repeated("- ", limit + 2) + "needle"), "- - needle")
        XCTAssertEqual(text(Self.repeated("1. ", limit + 1) + "needle"), "1. needle")
    }

    func testCodeAndRulesAreUntouched() {
        let code = Self.repeated(">", 40) + " " + Self.repeated("- ", 40) + Self.repeated("*a ", 40) + "[[[["
        XCTAssertNotNil(NestingLimit.apply(to: code))
        XCTAssertEqual(text("```\n\(code)\n```\n"), code)
        XCTAssertEqual(text("    \(code)\n"), code)
        for rule in [Self.repeated("- ", 60), Self.repeated("* ", 60), Self.repeated("_", 60), Self.repeated("*", 60)] {
            XCTAssertEqual(MarkdownConverter.parse(rule).blocks.map(\.kind), [.thematicBreak], rule)
        }
    }

    func testOrdinaryTextIsNotMasked() {
        let source = """
            > > - one *two* **three** ~~four~~ [five](u)
            >
            - a
              - b
                1. c `*p = *q` ![d](e.png) snake_case_name 2 * 3

            \(Self.repeated("**bold** and *italic*, [link](u). ", 40))
            \(Self.repeated("- [ ] *open task\n", 40))
            """
        XCTAssertNil(NestingLimit.apply(to: source))
        // Openers that nothing closes cannot nest, however many there are.
        XCTAssertNil(NestingLimit.apply(to: Self.repeated("_id *p [x ", 40) + "then **bold**."))
    }
}
