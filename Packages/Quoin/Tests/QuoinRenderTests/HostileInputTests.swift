import AppKit
import XCTest
@testable import QuoinCore
@testable import QuoinRender
@testable import VinculumLayout
import BitViewKit

/// Words, brackets and arrows taken from the sources of the formula and
/// diagram parsers, repeated in the shapes that make a parser recurse or slow
/// down, as many times as `EngineLimits` lets through. Each goes through the
/// whole document path (parse, layout, drawing, HTML with SVG) on a thread
/// with the stack background work gets. A stack overflow ends the run at the
/// name `HOSTILE_ALL` printed last.
///
/// Nothing is random, so a failure repeats. A normal run takes the words that
/// nest; `HOSTILE_FULL` takes every one, `HOSTILE_FROM` starts at a case number.
final class HostileInputTests: XCTestCase {

    private static let packages = URL(filePath: #filePath)
        .deletingLastPathComponent()  // QuoinRenderTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // Quoin
        .deletingLastPathComponent()  // Packages

    private struct Case {
        var name: String
        var markdown: String
    }

    /// The string literals of a source file that could be syntax.
    private static func literals(_ path: String, longest: Int = 14) -> [String] {
        let source = try! String(contentsOf: packages.appending(path: path), encoding: .utf8)
        let code = source.split(separator: "\n")
            .filter { !$0.drop(while: { $0 == " " }).hasPrefix("//") }
            .joined(separator: "\n")
        var found: Set<String> = []
        for match in code.matches(of: #/"((?:\\.|[^"\\\n])*)"/#) {
            let raw = String(match.1)
            guard !raw.isEmpty, raw.count <= longest, !raw.contains("\\(") else { continue }
            found.insert(raw.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
                .replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t"))
        }
        return found.sorted()
    }

    private static func repeated(_ text: String, _ count: Int) -> String {
        String(repeating: text, count: count)
    }

    private static let count = 5000
    private static let full = ProcessInfo.processInfo.environment["HOSTILE_FULL"] != nil

    /// The most repeats of `make` that `fits` lets through, up to `count`.
    private static func atCap(_ fits: (String) -> Bool, _ make: (Int) -> String) -> String {
        var n = count
        while n > 1 {
            let text = make(n)
            if fits(text) { return text }
            n = n * 9 / 10
        }
        return make(1)
    }

    // MARK: - Formulas

    private static func formulaCases() -> [Case] {
        // The names the parser treats one by one; the symbol table's all take one path.
        var words = Set(literals("Vinculum/Sources/VinculumLayout/MathParser.swift", longest: 20)
            .filter { $0.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "*") } })
        // A normal run takes those that once crashed, hung or recurse.
        if !full { words = ["over", "atop", "choose", "brace", "brack", "displaystyle", "color", "left", "begin", "sqrt", "text"] }
        if full { words.formUnion(MathParser.symbolTable.keys); words.formUnion(MathParser.functionNames) }
        var cases: [Case] = []
        func add(_ name: String, _ make: (Int) -> String) {
            let latex = atCap(EngineLimits.drawsFormula, make)
            cases.append(Case(name: "math \(name)", markdown: "```math\n\(latex)\n```\n"))
        }
        for word in words.sorted() {
            let command = "\\" + word
            add("\(word) chained") { "a" + repeated(" \(command) a", $0) }
            add("\(word) nested") { repeated(command + "{", $0) + "a" + repeated("}", $0) }
            if full {
                add("\(word) opened") { repeated(command + "{", $0) }
                add("\(word) alternating") { repeated(command + " \\sqrt ", $0) + "a" }
                add("\(word) environment") {
                    repeated("\\begin{\(word)}", $0) + "a" + repeated("\\end{\(word)}", $0)
                }
                add("\(word) rows") { "\\begin{\(word)}" + repeated("a & b \\\\ ", $0) + "\\end{\(word)}" }
            }
        }
        for delimiter in full ? ["(", "[", "\\{", "|", ".", "\\langle", "\\uparrow"] : ["("] {
            add("\\left \(delimiter) nested") {
                repeated("\\left\(delimiter) ", $0) + "a" + repeated("\\right\(delimiter) ", $0)
            }
            add("\\big \(delimiter) chained") { repeated("\\big\(delimiter) a ", $0) }
        }
        for mark in full ? ["{", "^", "_", "^{", "_{", "'", "&", "\\\\", "x^", "x_", "\\sqrt[", "\\text{$", "\\textcolor{red}{",
                            "\\color{red}", "\\frac", "\\sqrt", "\\tag{a}", "\\left.", "\\limits", "\\not"]
            : ["x^", "\\sqrt[", "\\text{$", "\\frac"] {
            add("\(mark) repeated") { repeated(mark, $0) }
            add("\(mark) chained") { "a" + repeated(" \(mark) a", $0) }
            add("\(mark) braced") { repeated("{" + mark, $0) + "a" + repeated("}", $0) }
        }
        add("scripts nested") { repeated("x^{", $0) + "y" + repeated("}", $0) }
        add("roots nested") { repeated("\\sqrt{", $0) + "y" + repeated("}", $0) }
        add("a long derivation") { _ in
            "\\begin{aligned}" + repeated("f(x) &= \\frac{a_1 x^2 + b}{\\sqrt{c}} - \\sum_{i=0}^{n} y_i \\\\ ", 40)
                + "\\end{aligned}"
        }
        add("macro doubling") { _ in "\\def\\a{\\a\\a} \\a" }
        add("macro tower") { _ in
            "\\def\\a{\\b\\b\\b\\b\\b\\b\\b\\b}\\def\\b{\\c\\c\\c\\c\\c\\c\\c\\c}"
                + "\\def\\c{\\d\\d\\d\\d\\d\\d\\d\\d}\\def\\d{\\e\\e\\e\\e\\e\\e\\e\\e}\\def\\e{\(repeated("xy ", 40))} \\a"
        }
        add("macro long body") { "\\newcommand{\\b}{\(repeated("\\sqrt ", $0))}" + repeated("\\b ", $0) }
        add("macro nesting") { _ in "\\def\\n{\\sqrt\\n} \\n" }
        add("definitions") { repeated("\\def\\q{", $0) + repeated("}", $0) }
        cases.append(Case(name: "math dollars", markdown: repeated("$a ", count) + "\n"))
        cases.append(Case(name: "math inline many", markdown: repeated("$a$ ", 1000) + "\n"))
        cases.append(Case(name: "math brackets", markdown: repeated("\\[", count) + "\n"))
        return cases
    }

    // MARK: - Diagrams

    /// The app draws these five kinds and shows every other as its source.
    private static func diagramCases() -> [Case] {
        let headers = ["flowchart TD", "sequenceDiagram", "stateDiagram-v2", "classDiagram", "erDiagram"]
        // The nesting each dialect really has, besides what the literals give.
        let blocks = [("subgraph s\n", "end\n"), ("state s {\n", "}\n"), ("loop l\n", "end\n"), ("alt a\n", "end\n"),
                      ("par p\n", "end\n"), ("rect r\n", "end\n"), ("box b\n", "end\n"), ("namespace n {\n", "}\n"),
                      ("class c {\n", "}\n"), ("e {\n", "}\n")]
        let all = literals("MermaidKit/Sources/MermaidLayout/MermaidParser.swift")
        // Arrows and brackets; every literal when `full`.
        let tokens = full ? all : ["-->", "[", "((", "&", "{", "end"]
        var cases: [Case] = []
        for header in headers {
            func add(_ name: String, _ make: (Int) -> String) {
                let body = atCap(EngineLimits.drawsDiagram) { header + "\n" + make($0) }
                cases.append(Case(name: "\(header) \(name.debugDescription)", markdown: "```mermaid\n\(body)\n```\n"))
            }
            for token in tokens {
                add("\(token) chained") { "a" + repeated(" \(token) a", $0) }
                add("\(token) linked") { (0..<$0).map { "a\($0) \(token) a\($0 + 1)\n" }.joined() }
                if full {
                    add("\(token) lines") { repeated("\(token) a\n", $0) }
                    add("\(token) run") { repeated(token, $0) }
                    add("\(token) indented") { (0..<min(300, $0)).map { repeated(" ", $0) + "\(token) n\($0)\n" }.joined() }
                }
            }
            for (open, close) in full ? blocks : Array(blocks.prefix(3)) {
                add("\(open) nested") { repeated(open, $0) + "a\n" + repeated(close, $0) }
                add("\(open) opened") { repeated(open, $0) }
            }
            // As deep as is still drawn, and one past it.
            for depth in [32, 33] {
                for (open, close) in blocks.prefix(2) {
                    add("\(open) \(depth) deep") { _ in
                        (0..<depth).map { open.replacingOccurrences(of: "s", with: "s\($0)", options: .backwards) }.joined()
                            + "a --> b\n" + repeated(close, depth)
                    }
                }
            }
            // Blocks reopened inside one another nest without being written so.
            add("subgraphs chained by reopening") {
                (0..<$0).map { "subgraph g\($0)\nsubgraph g\($0 + 1)\nend\nend\n" }.reversed().joined()
            }
            add("a long chain") { _ in (0..<150).map { "n\($0)[Step \($0)] --> n\($0 + 1)\n" }.joined() }
            add("wide") { (0..<$0).map { "  r --> n\($0)\n" }.joined() }
        }
        return cases
    }

    // MARK: - Code and Markdown

    private static func codeCases() -> [Case] {
        let marks = ["\"", "'", "`", "\"\"\"", "/*", "*/", "//", "#", "--", "<!--", "-->", "\\", "\"\\", "{", "(", "[",
                     "<", "${", "@", "$", "=", ":", "- ", "a ", "1.", "0x", "a.", "r\"", "#\"", "<<EOF\n"]
        var cases: [Case] = []
        for language in ["swift", "python", "js", "go", "rust", "ruby", "c", "java", "sh", "sql", "yaml", "json",
                         "html", "unknown"] {
            for mark in full ? marks : language == "swift" ? ["\"", "/*", "${"] : [] {
                cases.append(Case(name: "code \(language) \(mark.debugDescription)",
                                  markdown: "```\(language)\n\(repeated(mark, count))\n```\n"))
                cases.append(Case(name: "code \(language) \(mark.debugDescription) lines",
                                  markdown: "```\(language)\n\(repeated(mark + "a\n", count))\n```\n"))
            }
        }
        return cases
    }

    private static func markdownCases() -> [Case] {
        let n = full ? count : 1500
        let numbers = 0..<n
        let all: [(String, String)] = [
            ("front matter", "---\n" + repeated("a: [\n", n) + "---\n\ntext\n"),
            ("front matter nested", "---\n" + numbers.map { repeated(" ", $0 % 300) + "k:\n" }.joined() + "---\n"),
            ("front matter open", "---\n" + repeated("- ", n) + "\n"),
            ("html blocks", repeated("<div>", n) + "\n"),
            ("html lines", repeated("<div>\n\n", n)),
            ("html comments", repeated("<!--", n) + "\n"),
            ("html inline", "a " + repeated("<b>", n) + "x" + repeated("</b>", n) + "\n"),
            ("footnote chain", "a[^0]\n\n" + numbers.map { "[^\($0)]: see[^\($0 + 1)]\n\n" }.joined()),
            ("footnote self", "a[^x]\n\n[^x]: b[^x] c[^x]\n"),
            ("footnote cycle", "a[^x]\n\n[^x]: [^y]\n\n[^y]: [^x]\n"),
            ("footnote open", repeated("[^", n) + "\n"),
            ("footnote definitions", repeated("[^a]: [^a]\n", n)),
            ("table wide", "|" + repeated("a|", n) + "\n|" + repeated("-|", n) + "\n|" + repeated("b|", n) + "\n"),
            ("table tall", "|a|b|\n|-|-|\n" + repeated("|c|d|\n", n)),
            ("table pipes", repeated("|", n) + "\n" + repeated("|-", n) + "\n"),
            ("table of math", "|a|\n|-|\n" + repeated("|$x$|\n", n)),
            ("reference links", repeated("[a][b] ", n) + "\n\n[b]: u\n"),
            ("reference definitions", numbers.map { "[l\($0)] " }.joined() + "\n\n"
                + numbers.map { "[l\($0)]: u\n" }.joined()),
            ("reference chain", numbers.map { "[l\($0)]: [l\($0 + 1)]\n" }.joined() + "\n[l0]\n"),
            ("reference open", repeated("[a][", n) + "\n"),
            ("autolinks", repeated("<http://a.b> ", n) + "\n"),
            ("entities", repeated("&amp;&#x41;", n) + "\n"),
            ("backslashes", repeated("\\", n) + "\n"),
            ("backticks", repeated("` `` ", n) + "\n"),
            ("headings", repeated("# a\n", n)),
            ("same headings", repeated("## a\n\nb\n\n", n)),
            ("tasks", repeated("- [ ] a\n", n)),
            ("images", repeated("![a](x.png) ", n) + "\n"),
            ("rules", repeated("***\n", n)),
            ("quotes", repeated("> a\n", n)),
            ("callouts", repeated("> [!NOTE]\n> a\n\n", n)),
            ("fences", repeated("```\n", n)),
            ("diagrams", repeated("```mermaid\ngraph TD\n a-->b\n```\n", full ? 300 : 40)),
            ("one long line", repeated("word ", full ? 40_000 : 10_000) + "\n"),
        ]
        return all.map { Case(name: "markdown \($0.0)", markdown: $0.1) }
    }

    // MARK: - Running

    /// Everything the app does with a document: parse, the rendered page with
    /// its pictures drawn, the Markdown of a block being edited, and HTML.
    private static func run(_ markdown: String, theme resolved: ResolvedTheme) {
        let document = MarkdownConverter.parse(markdown)
        let page = renderer(resolved).render(document)
        if let first = document.blocks.first {
            _ = renderer(resolved).render(document, activeUnit: document.activeUnit(at: first.range.offset))
        }
        page.attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: page.attributed.length)) { value, _, _ in
            _ = (value as? NSTextAttachment)?.image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        _ = DocumentExporters.html(markdown: markdown, folder: sampleFolder, title: "t", theme: Theme.builtIn[0])
    }

    func testLargeOrdinaryDiagramAndDerivationAreDrawn() {
        let diagram = "flowchart TD\n" + (0..<150).map {
            "    n\($0)[Read the file] -->|then it is| n\($0 + 1)[Check every line]\n"
        }.joined()
        XCTAssertTrue(EngineLimits.drawsDiagram(diagram))
        XCTAssertNotNil(renderer().diagramPicture(diagram), "150 edges")
        let derivation = "\\begin{aligned}\n" + repeated(
            "f(x) &= \\frac{a_1 x^2 + b}{\\sqrt{c}} - \\sum_{i=0}^{n} y_i \\\\\n", 60) + "\\end{aligned}"
        XCTAssertTrue(EngineLimits.drawsFormula(derivation))
        XCTAssertNotNil(renderer().formulaPicture(derivation), "60 lines")
    }

    /// Macros are not expanded: a file that defines one and uses it thousands
    /// of times is as much work as its size, and shows what was written.
    func testMacrosShowAsSourceAtOnce() throws {
        let often = "$\\def\\a{\(repeated("x", 19_000))}$ " + repeated("$\\a$ ", 10_000) + "\n"
        let large = "$\\def\\a{\(repeated("x+", 1_990))}$\n\n"
            + (0..<500).map { "$$\n\\a + \($0)\n$$\n\n" }.joined() + "$$\n\\newcommand{\\b}{y}\n$$\n"
        let theme = theme()
        for (name, markdown, use) in [("used ten thousand times", often, "$\\a$"),
                                      ("at the limit on every use", large, "\\a + 499")] {
            let started = Date()
            let document = MarkdownConverter.parse(markdown)
            for page in [renderer(theme).render(document).attributed,
                         DocumentPreviewView.render(markdown, folder: sampleFolder, theme: theme, isTruncated: false)] {
                XCTAssertNil(Self.attachment(in: page), "\(name): nothing is drawn")
                XCTAssertTrue(page.string.contains("\\def"), name)
            }
            let html = DocumentExporters.html(markdown: markdown, folder: sampleFolder, title: "t", theme: Theme.builtIn[0])
            XCTAssertFalse(html.html.contains("<div class=\"math\">"), name)
            XCTAssertTrue(html.html.contains(use), name)
            let pdf = try DocumentExporters.pdf(
                markdown: markdown, folder: sampleFolder, title: "t", theme: Theme.builtIn[0],
                paper: CGSize(width: 595, height: 842))
            XCTAssertFalse(pdf.data.isEmpty, name)
            // What copy gives is the model's text, which is what was written.
            XCTAssertEqual(document.source, markdown, name)
            fputs("MACROS \(name) \(Date().timeIntervalSince(started)) s\n", stderr)
            XCTAssertLessThan(Date().timeIntervalSince(started), 20, name)
        }
    }

    private static func attachment(in text: NSAttributedString) -> Any? {
        var found: Any?
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if let value { (found, stop.pointee) = (value, true) }
        }
        return found
    }

    private func repeated(_ text: String, _ count: Int) -> String { String(repeating: text, count: count) }

    func testHostileInputNeitherOverflowsNorStalls() {
        let environment = ProcessInfo.processInfo.environment
        let first = environment["HOSTILE_FROM"].flatMap(Int.init) ?? 0
        let cases = Self.formulaCases() + Self.diagramCases() + Self.codeCases() + Self.markdownCases()
        fputs("HOSTILE \(cases.count) cases\n", stderr)
        let resolved = theme()
        for (number, each) in cases.enumerated().dropFirst(first) {
            if environment["HOSTILE_ALL"] != nil { fputs("CASE \(number) \(each.name)\n", stderr) }
            let done = DispatchSemaphore(value: 0)
            let started = Date()
            let thread = Thread {
                Self.run(each.markdown, theme: resolved)
                done.signal()
            }
            thread.stackSize = 544 * 1024
            thread.start()
            if done.wait(timeout: .now() + 20) == .timedOut {
                fputs("HANG \(number) \(each.name)\n", stderr)
                exit(3)
            }
            let seconds = Date().timeIntervalSince(started)
            if seconds > 0.25 {
                fputs("TIME \(number) \(String(format: "%.2f", seconds)) \(each.name)\n", stderr)
            }
            // Far above what the limits were set for, to hold on a loaded machine.
            if seconds > 5 {
                XCTFail("\(each.name) took \(seconds) s")
            }
        }
    }
}
