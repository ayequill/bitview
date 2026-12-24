import XCTest
@testable import QuoinCore

/// An edit parsed only around itself must give what a full parse of the new
/// text gives. References defined elsewhere may lag until the next full
/// parse; nothing else may.
final class IncrementalParseTests: XCTestCase {

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let blocks = [
        "Plain words with nothing special here.",
        "Some **bold** and *italic*, `code` and ~~gone~~ text.\nSecond line of it.",
        "Emoji 🎉👨‍👩‍👧 and accents e\u{301} a\u{30A} na\u{EF}ve.",
        "A [link](https://example.com) and ![image](pics/a.png).",
        "See [the guide][g] and [g] for more.",
        "A claim[^one] with support[^two].",
        "A short note[^solo].",
        "Inline $a_b + c$ math.",
        "# Title",
        "## Title",
        "### Another *heading* ###",
        "Setext heading\n===",
        "Second setext\n---",
        "- one\n- two\n- three",
        "- [ ] open task\n- [x] done task\n  - nested **child**\n  - [ ] nested task\n- after",
        "1. first\n2. second\n\n3. loose third\n\n   with a second paragraph",
        "- item with code\n\n  ```swift\n  let a = 1\n\n  let b = 2\n  ```\n- next",
        "- outer\n  - inner\n\n  trailing text of outer\n- last",
        "> quoted line\n> and another",
        "> - [ ] quoted task\n> > nested quote\nlazy continuation",
        "> [!NOTE]\n> Something to know.",
        "```swift\nlet x = 1\n\nfunc f() {}\n```",
        "~~~\nplain fence\n~~~",
        "```mermaid\nflowchart LR\n  A --> B\n```",
        "    indented code\n\n    more of it",
        "| a | b |\n|---|--:|\n| 1 | 2 |\n| 3 | 4 |",
        "---",
        "***",
        "<div>\n<b>raw</b>\n</div>",
        "<!-- a comment\n\nover a blank line -->",
        "<pre>\n\nkept\n</pre>",
        "$$\nE = mc^2\n$$",
        "\\[\n\\int_0^1 x\n\\]",
        "![alone](pics/b.png)",
        "Ends with two spaces  \nhard break.",
    ]

    private static let definitions = [
        "[g]: https://example.com/guide \"Guide\"",
        "[^one]: First note.",
        "[^solo]: Foot.",
        "[^two]: Second note with **bold**.\n    and more",
    ]

    private static let snippets = [
        "a", "word ", " ", "\n", "\n\n", "*", "**", "_", "`", "[", "]", "(", ")", "#", "# ", "-", "- ", "> ",
        "|", "$", "$$", "=", "===", "~", "<", "!", ".", "1. ", ":", "^", "\\", "\t", "    ", "🎉", "e\u{301}",
        "```", "```\n", "<!--", "-->", "|---|\n", "[g]", "[^one]", "[^new]", "[x] ", "- [ ] ", "\n- item", "\n\n## Title\n",
        "[h]: /other\n", "[^three]: Third.\n", "---", "\n---\n", "$$\n", "\\[\n",
    ]

    private func makeDocument(_ random: inout Random) -> String {
        var text = ""
        if Int.random(in: 0..<8, using: &random) == 0 { text += "---\ntitle: T\n---\n\n" }
        let count = Int.random(in: 1...14, using: &random)
        for index in 0..<count {
            text += Self.blocks.randomElement(using: &random)!
            if index < count - 1 {
                let roll = Int.random(in: 0..<10, using: &random)
                text += roll == 0 ? "\n" : roll == 1 ? "\n\n\n" : "\n\n"
            }
        }
        if Bool.random(using: &random) { text += "\n\n" + Self.definitions.shuffled(using: &random).joined(separator: "\n\n") }
        if Bool.random(using: &random) { text += "\n" }
        switch Int.random(in: 0..<10, using: &random) {
        case 0, 1: return text.replacingOccurrences(of: "\n", with: "\r\n")
        case 2: return text.replacingOccurrences(of: "\n", with: "\r")
        default: return text
        }
    }

    /// A list long enough to be parsed item by item.
    private func makeLongList(_ random: inout Random) -> String {
        let items = [
            "- a plain item with several words in it",
            "- [ ] a task with **bold** text",
            "- outer item\n  - nested one\n  - [x] nested two",
            "- two paragraphs\n\n  in one item",
            "- code\n\n  ```\n  x\n  ```",
            "- [the guide][g] and a claim[^one]",
            "- ## heading in an item",
            "- > quoted in an item\n  > - [ ] with a task",
        ]
        var list: [String] = []
        for _ in 0..<80 { list.append(items.randomElement(using: &random)!) }
        let text = "Before.\n\n" + list.joined(separator: "\n") + "\n\n## After\n\nTail.\n\n"
            + Self.definitions.joined(separator: "\n\n") + "\n"
        return Bool.random(using: &random) ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
    }

    private func randomEdit(of source: String, _ random: inout Random) -> SourceEdit {
        let bytes = Array(source.utf8)
        func boundary(_ offset: Int) -> Int {
            var offset = min(max(offset, 0), bytes.count)
            while offset < bytes.count, bytes[offset] & 0xC0 == 0x80 { offset += 1 }
            return offset
        }
        let at = boundary(Int.random(in: 0...bytes.count, using: &random))
        let snippet = Self.snippets.randomElement(using: &random)!
        func edit(_ start: Int, _ end: Int, _ replacement: String) -> SourceEdit {
            SourceEdit(range: ByteRange(offset: start, length: max(0, end - start)), replacement: replacement)
        }
        switch Int.random(in: 0..<20, using: &random) {
        case 0..<9: return edit(at, at, snippet)
        case 9: return edit(at, at, Self.blocks.randomElement(using: &random)!)
        case 10: return edit(at, at, "\n\n" + Self.blocks.randomElement(using: &random)! + "\n\n")
        case 11..<15: return edit(at, boundary(at + 1), "")
        case 15: return edit(at, boundary(at + Int.random(in: 1...60, using: &random)), "")
        case 16: return edit(at, boundary(at + Int.random(in: 1...30, using: &random)), snippet)
        case 17:
            // Join two lines.
            guard let newline = bytes[at...].firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) else {
                return edit(at, at, snippet)
            }
            return edit(newline, newline + 1, Bool.random(using: &random) ? "" : " ")
        case 18: return edit(bytes.count, bytes.count, "\n\n" + snippet)
        default: return edit(0, 0, snippet)
        }
    }

    private func checkRun(seed: UInt64, steps: Int, document make: (inout Random) -> String) throws -> (Int, Int) {
        var random = Random(state: seed)
        var previous = MarkdownConverter.parse(make(&random))
        var incremental = 0, total = 0
        for step in 0..<steps {
            let edit = randomEdit(of: previous.source, &random)
            let result: MarkdownConverter.IncrementalParseResult
            do {
                result = try MarkdownConverter.parseAfterEdit(previous: previous, edit: edit)
            } catch SourceEdit.EditError.rangeNotOnCharacterBoundary {
                continue
            }
            total += 1
            if result.strategy == .incremental { incremental += 1 }
            let document = result.document
            let full = MarkdownConverter.parse(document.source)
            func context() -> String {
                "seed \(seed) step \(step) edit \(edit) on \(previous.source.debugDescription)"
            }

            XCTAssertEqual(
                document.referenceDefinitions, full.referenceDefinitions, "definitions: \(context())")
            let definitionsChanged =
                previous.referenceDefinitions.map(\.text) != full.referenceDefinitions.map(\.text)
            if definitionsChanged, document.blocks != full.blocks {
                // Only text that could name a definition may lag.
                XCTAssertEqual(document.blocks.map(\.range), full.blocks.map(\.range), "ranges: \(context())")
                for (mine, theirs) in zip(document.blocks, full.blocks) where mine.kind != theirs.kind {
                    XCTAssertTrue(
                        document.source.substring(in: mine.range)?.contains("[") == true, "stale block: \(context())")
                }
                previous = full
                continue
            }
            XCTAssertEqual(document.blocks, full.blocks, "blocks: \(context())")
            XCTAssertEqual(document.outline, full.outline, "outline: \(context())")
            XCTAssertEqual(document.footnotes, full.footnotes, "footnotes: \(context())")
            XCTAssertEqual(document.footnoteDefinitions, full.footnoteDefinitions, "notes: \(context())")
            XCTAssertEqual(document.stats, full.stats, "stats: \(context())")
            XCTAssertEqual(document.mathMacros, full.mathMacros, "macros: \(context())")
            if !document.hasSameContent(as: full) { break }
            // Keep the incremental document, so errors would accumulate.
            previous = document.source.utf8.count > 6000 && make(&random).utf8.count < 2000
                ? MarkdownConverter.parse(make(&random)) : document
        }
        return (incremental, total)
    }

    /// Nesting below, at and above each of the parser's limits.
    private static let nested: [String] = {
        func repeated(_ text: String, _ count: Int) -> String { String(repeating: text, count: count) }
        return [-2, 0, 3].flatMap { past -> [String] in
            let containers = NestingLimit.containers + past, inlines = NestingLimit.inlines + past
            return [
                repeated(">", containers) + " quoted deep\nlazy continuation",
                repeated("> ", containers - 1) + "- item in quotes",
                repeated("- ", containers) + "bullets on one line",
                (0..<containers).map { repeated("  ", $0) + "- level \($0)" }.joined(separator: "\n"),
                (0..<containers / 2 + 1).map { repeated("\t", $0) + "1. tabbed \($0)" }.joined(separator: "\n"),
                repeated("*a ", inlines) + "x" + repeated(" a*", inlines),
                repeated("![", inlines) + "x" + repeated("](u)", inlines),
                repeated(">", containers) + " " + repeated("**a ", 4) + "[g] $x$[^one]" + repeated(" a**", 4),
                "```\n" + repeated(">", containers) + " " + repeated("- ", containers) + repeated("*a ", inlines) + "\n```",
            ]
        }
    }()

    func testRandomEditsInDeepNestingMatchAFullParse() throws {
        for seed in first + 2000..<first + 2040 {
            _ = try checkRun(seed: seed, steps: 10) { random in
                var parts = (1...Int.random(in: 1...5, using: &random)).map { _ in
                    Bool.random(using: &random)
                        ? Self.nested.randomElement(using: &random)!
                        : Self.blocks.randomElement(using: &random)!
                }
                if Bool.random(using: &random) { parts.append(Self.definitions.joined(separator: "\n\n")) }
                return parts.joined(separator: "\n\n") + "\n"
            }
            if testRun?.failureCount ?? 0 > 0 { return }
        }
    }

    /// The macro limit counts over the whole document, so an edit near it must
    /// give what a full parse gives, from below it, across it and above.
    func testEditsAroundTheExpansionLimitMatchAFullParse() throws {
        let body = String(repeating: "x", count: 9_000)
        let limit = EngineLimits.expandedBytes / body.count
        for uses in [limit - 1, limit, limit + 3] {
            var document = MarkdownConverter.parse(
                "$\\def\\a{\(body)}$\n\n" + String(repeating: "A $\\a$ use.\n\n", count: uses) + "tail\n")
            for text in [" $\\a$", " word", " $\\a$"] {
                for offset in [document.source.utf8.count - 1, document.source.utf8.count - 100] {
                    let at = document.source.utf8.prefix(offset).lastIndex(of: UInt8(ascii: "\n"))!
                    let edit = SourceEdit(
                        range: ByteRange(offset: document.source.utf8.distance(from: document.source.startIndex, to: at),
                                         length: 0),
                        replacement: text)
                    document = try MarkdownConverter.parseAfterEdit(previous: document, edit: edit).document
                    let full = MarkdownConverter.parse(document.source)
                    XCTAssertEqual(document.blocks, full.blocks, "\(uses) uses, \(text)")
                    XCTAssertEqual(document.stats, full.stats, "\(uses) uses, \(text)")
                }
            }
            let expandedBytes = document.blocks.reduce(0) { total, block in
                guard case .paragraph(let inlines) = block.kind else { return total }
                return total + inlines.reduce(0) { if case .math(let latex) = $1 { $0 + latex.utf8.count } else { $0 } }
            }
            XCTAssertLessThanOrEqual(expandedBytes, EngineLimits.expandedBytes + 100 * uses)
        }
    }

    /// Fixed, so a failure repeats. Set QUOIN_FUZZ_SEED to look elsewhere.
    private var first: UInt64 {
        ProcessInfo.processInfo.environment["QUOIN_FUZZ_SEED"].flatMap { UInt64($0) } ?? 0
    }

    func testRandomEditsMatchAFullParse() throws {
        var incremental = 0, total = 0
        for seed in first..<first + 40 {
            let counts = try checkRun(seed: seed, steps: 10) { self.makeDocument(&$0) }
            incremental += counts.0
            total += counts.1
            if testRun?.failureCount ?? 0 > 0 { return }
        }
        print("incremental \(incremental) of \(total) random edits")
        // Random edits break structure far more often than typing does; most
        // must still be handled without a full parse.
        XCTAssertGreaterThan(incremental * 2, total)
    }

    func testRandomEditsInALongListMatchAFullParse() throws {
        var incremental = 0, total = 0
        for seed in first + 1000..<first + 1002 {
            let counts = try checkRun(seed: seed, steps: 20) { self.makeLongList(&$0) }
            incremental += counts.0
            total += counts.1
            if testRun?.failureCount ?? 0 > 0 { return }
        }
        print("incremental \(incremental) of \(total) random edits in long lists")
        XCTAssertGreaterThan(incremental * 2, total)
    }
}
