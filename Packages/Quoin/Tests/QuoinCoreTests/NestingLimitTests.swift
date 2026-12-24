import Markdown
import XCTest
@testable import QuoinCore

/// Deep nesting once overflowed the stack of the thread that parsed it.
final class NestingLimitTests: XCTestCase {

    private static func repeated(_ text: String, _ count: Int) -> String {
        String(repeating: text, count: count)
    }

    private static let repository = URL(filePath: #filePath)
        .deletingLastPathComponent()  // QuoinCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // Quoin
        .deletingLastPathComponent()  // Packages
        .deletingLastPathComponent()

    /// Every shape that recurses, `count` times over, including those that
    /// once slipped past a guard which guessed at what cmark would do.
    private static func hostile(_ count: Int) -> [String: String] {
        func around(_ open: String, _ close: String, middle: String = "y\n") -> String {
            repeated(open, count) + middle + repeated(close, count)
        }
        var cases: [String: String] = [
            "quotes": repeated(">", count) + " needle\n",
            "spaced quotes": repeated("> ", count) + "needle\n",
            "quotes over lines": repeated(repeated(">", 40) + " line\n", count / 10),
            "bullets on one line": repeated("- ", count) + "needle\n",
            "numbers on one line": repeated("1. ", count) + "needle\n",
            "mixed on one line": repeated("> - 1) + * ", count / 5) + "needle\n",
            "stars": around("*", "*", middle: "a") + "\n",
            "nested emphasis": around("*a **b ", " b** a*", middle: "x") + "\n",
            "punctuated emphasis": around(".**a ", " a**.", middle: "x") + "\n",
            "underscores": around("_a __b ", " b__ a_", middle: "x") + "\n",
            "strikethrough": around("~a ~~b ", " b~~ a~", middle: "x") + "\n",
            "images": around("![", "](u)", middle: "x") + "\n",
            "heading look-alike between openers": around("*a\n#x\n", "b*\n"),
            "row look-alike between openers": around("*a\n|x\n", "b*\n"),
            "number look-alike between openers": around("*a\n2. x\n", "b*\n"),
            "closer inside a link": around("*a [b*](u)\n", "c*\n"),
            "no-break spaces": around("\u{A0}*a ", " a*\u{A0}", middle: "x") + "\n",
            "ideographic spaces": around("*a\u{3000}*b ", " c*", middle: "x") + "\n",
            "code span over lines": around("*a `q\nr` ", " c*") + "\n",
            "heading": "# " + around("*a ", " a*", middle: "x") + "\n",
            "table": "| a |\n|---|\n| " + around("*a ", " a*", middle: "x") + " |\n",
            "in quotes and math": repeated(">", 100) + " $x$ " + around("*a ", " a*", middle: "y") + "\n",
            "in a footnote": "note[^1]\n\n[^1]: " + around("*a ", " a*", middle: "y") + "\n",
            "everything at once": repeated("> ", NestingLimit.containers) + "# " + repeated("*![", count)
                + "x" + repeated("](u)*", count) + "\n",
            "deepest allowed": (0..<NestingLimit.containers).map {
                repeated("  ", $0) + "- " + repeated("**a ", NestingLimit.inlines) + "[b](u)"
                    + repeated(" a**", NestingLimit.inlines) + "\n"
            }.joined(),
        ]
        // Indentation makes the text grow with the square of the depth.
        let depth = min(count, 300)
        cases["indented list"] = (0..<depth).map { repeated("  ", $0) + "- level \($0)\n" }.joined()
        cases["tabbed list"] = (0..<depth).map { repeated("\t", $0) + "- level \($0)\n" }.joined()
        cases["quoted list"] = (0..<depth).map { "> " + repeated("  ", $0) + "* level \($0)\n" }.joined()
        return cases
    }

    /// The deepest nesting swift-markdown was given.
    private func depth(of source: String) -> (containers: Int, inlines: Int) {
        var deepest = (containers: 0, inlines: 0)
        func walk(_ markup: any Markup, _ containers: Int, _ inlines: Int) {
            var containers = containers, inlines = inlines
            if markup is Markdown.BlockQuote || markup is Markdown.ListItem { containers += 1 }
            if markup is any Markdown.InlineMarkup, markup.childCount > 0 { inlines += 1 }
            deepest = (max(deepest.containers, containers), max(deepest.inlines, inlines))
            guard containers <= NestingLimit.containers, inlines <= NestingLimit.inlines else { return }
            for child in markup.children { walk(child, containers, inlines) }
        }
        walk(NestingLimit.parse(source).document, 0, 0)
        return deepest
    }

    /// Checks on a background thread's small stack; `swift test` builds for Debug.
    private func check(_ source: String, _ name: String) {
        let done = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            defer { done.signal() }
            let deepest = depth(of: source)
            XCTAssertLessThanOrEqual(deepest.containers, NestingLimit.containers, name)
            XCTAssertLessThanOrEqual(deepest.inlines, NestingLimit.inlines, name)
            let document = MarkdownConverter.parse(source)
            XCTAssertEqual(document.source, source, name)
            _ = document.activeUnit(at: document.source.utf8.count / 2)
            for index in document.blocks.indices { _ = document.units(inBlock: index) }
            _ = document.hasSameContent(as: MarkdownConverter.parse(source))
        }
        thread.stackSize = 448 * 1024
        thread.start()
        done.wait()
    }

    func testHostileNestingParsesOnASmallStack() {
        for count in [500, 5000] {
            for (name, source) in Self.hostile(count).sorted(by: { $0.key < $1.key }) {
                check(source, "\(name) x\(count)")
            }
        }
    }

    /// Marks, things that look like headings, tables or lists, links, code
    /// spans and odd spaces, repeated enough to nest if they can.
    func testRandomNestingStaysWithinTheLimits() {
        let pieces = [
            "*", "**", "***", "_", "__", "~", "~~", "[", "]", "](u)", "![", "(", ")", "<u>", ">", "> ", "- ", "+ ",
            "* ", "1. ", "2. ", "1) ", "#", "# ", "#x", "|", "|x", "|---|\n", "`", "``", "```\n", "\\", "$", "[^1]",
            ".", "!", "a", "word ", " ", "  ", "    ", "\t", "\u{A0}", "\u{3000}", "\n", "\r\n", "\n\n", "é",
        ]
        var state: UInt64 = 0
        func next(_ limit: Int) -> Int {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % UInt64(limit))
        }
        func motif() -> String { (0...next(5)).map { _ in pieces[next(pieces.count)] }.joined() }
        for seed in 0..<1500 {
            state = UInt64(seed)
            var source = ""
            for _ in 0...next(3) {
                let count = next(3) == 0 ? next(300) : next(60)
                source += Self.repeated(motif(), count) + motif() + Self.repeated(motif(), count)
            }
            check(source, "seed \(seed)")
            if testRun?.failureCount ?? 0 > 0 { return }
        }
    }

    private func text(_ source: String) -> String {
        func walk(_ blocks: [Block]) -> String {
            blocks.map { block in
                switch block.kind {
                case .paragraph(let inlines): inlines.plainText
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
        XCTAssertEqual(text("```\n\(code)\n```\n"), code)
        XCTAssertEqual(text("    \(code)\n"), code)
        // Beside a block that is too deep, too.
        XCTAssertEqual(text(Self.repeated(">", 40) + " a\n\n```\n\(code)\n```\n").suffix(code.count), code.suffix(code.count))
        for rule in [Self.repeated("- ", 60), Self.repeated("* ", 60), Self.repeated("_", 60), Self.repeated("*", 60)] {
            XCTAssertEqual(MarkdownConverter.parse(rule).blocks.map(\.kind), [.thematicBreak], rule)
        }
    }

    private func assertUnguarded(_ source: String, _ name: String) {
        let parse = NestingLimit.parse(source)
        XCTAssertFalse(parse.hidden, name)
        XCTAssertEqual(parse.plain, [], name)
    }

    func testOrdinaryTextIsNotMasked() throws {
        assertUnguarded(
            """
            > > - one *two* **three** ~~four~~ [five](u)

            1. c `*p = *q` ![d](e.png) snake_case_name 2 * 3

            \(Self.repeated("**bold** and *italic*, [link](u). ", 400))
            \(Self.repeated("- [ ] *open task\n", 400))
            """, "prose")
        // Marks that open nothing cannot nest, however many there are.
        assertUnguarded(Self.repeated("_id, _rev, *.md, [x ", 500) + "then **bold** and [a](u).", "lone marks")
        assertUnguarded(Self.repeated("_id\n", 500) + Self.repeated("**b** ", 50), "lone underscores")

        var checked = 0
        for folder in ["Fixtures/roundtrip", "Fixtures/sample", "Packages/Quoin/Fixtures"] {
            let root = Self.repository.appending(path: folder)
            for case let url as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) ?? .init()
            where url.pathExtension == "md" {
                guard let source = try? String(contentsOf: url, encoding: .utf8) else { continue }
                assertUnguarded(source, url.lastPathComponent)
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 5)
    }

    func testListsKeepSixteenLevelsWhateverTheIndent() {
        func levels(_ blocks: [Block]) -> Int {
            blocks.map { block in
                guard case .list(let items, _, _) = block.kind else { return 0 }
                return 1 + (items.map { levels($0.blocks) }.max() ?? 0)
            }.max() ?? 0
        }
        for (indent, marker) in [("\t", "-"), ("  ", "-"), ("   ", "1."), ("    ", "-"), ("    ", "1.")] {
            for count in [16, NestingLimit.containers] {
                let source = (0..<count).map { Self.repeated(indent, $0) + "\(marker) level \($0)\n" }.joined()
                assertUnguarded(source, "\(count) levels by \(indent.debugDescription)")
                XCTAssertEqual(levels(MarkdownConverter.parse(source).blocks), count, indent.debugDescription)
            }
        }
    }
}
