import XCTest
@testable import QuoinCore

final class HTMLExporterTests: XCTestCase {

    private func export(_ markdown: String, baseURL: URL? = nil) -> HTMLExporter.Output {
        HTMLExporter.export(MarkdownConverter.parse(markdown), title: "My <Doc>", baseURL: baseURL)
    }

    func testStandaloneDocumentStructure() {
        let html = export("# Title\n\n5 < 6 & 7 > 2").html
        XCTAssertTrue(html.hasPrefix("<!doctype html>"))
        XCTAssertTrue(html.contains("<html lang=\"en\">"))
        XCTAssertTrue(html.contains("<title>My &lt;Doc&gt;</title>"))
        XCTAssertTrue(html.contains("default-src 'none'"))
        XCTAssertTrue(html.contains("<h1 id=\"title\" dir=\"auto\">Title</h1>"))
        XCTAssertTrue(html.contains("5 &lt; 6 &amp; 7 &gt; 2"))
    }

    func testTablesTasksCalloutsAndFootnotes() {
        let html = export("""
        > [!TIP]
        > useful

        | a | b |
        |:--|--:|
        | 1 | 2 |

        - [x] done task

        Claim.[^n]

        [^n]: Note text.
        """).html
        XCTAssertTrue(html.contains("callout-tip"))
        XCTAssertTrue(html.contains("<th scope=\"col\" style=\"text-align:left\">a</th>"))
        XCTAssertTrue(html.contains("<td style=\"text-align:right\">2</td>"))
        XCTAssertTrue(html.contains("aria-checked=\"true\" aria-disabled=\"true\" aria-label=\"Finished task\">✓</span>done task"))
        XCTAssertTrue(html.contains("<a href=\"#fn-n\">1</a>"))
        XCTAssertTrue(html.contains("id=\"fn-n\""))
        XCTAssertTrue(html.contains("Note text."))
    }

    func testRawHTMLNeverBecomesMarkup() {
        let html = export("""
        <script>steal()</script>

        <img src=x onerror=steal()>

        <div onclick="steal()"><iframe src="https://evil.example"></iframe></div>

        Text <span onmouseover="steal()">hover</span> and <kbd onfocus="steal()">k</kbd>, <kbd>⌘</kbd><br>
        <a href="javascript&#58;steal()">x</a>
        """).html.lowercased()
        for tag in ["<script", "<img", "<div onclick", "<iframe", "<span onmouseover", "<kbd on", "<a href=\"javascript"] {
            XCTAssertFalse(html.contains(tag), "\(tag) survived")
        }
        // Shown as source, so nothing is lost.
        XCTAssertTrue(html.contains("&lt;script&gt;steal()&lt;/script&gt;"))
        XCTAssertTrue(html.contains("<kbd>⌘"))
    }

    func testOnlyHarmlessAddressesBecomeLinks() {
        let html = export("""
        [a](javascript:alert(1)) [b](JaVaScRiPt:alert(1)) [c](<java\tscript:alert(1)>) [d](data:text/html,x)
        [e](file:///etc/passwd) [f](vbscript:x)
        [web](https://example.com) [mail](mailto:a@example.com) [here](#top) [near](other.md) [q](a.md?x=1:2)
        """).html
        for href in ["https://example.com", "mailto:a@example.com", "#top", "other.md", "a.md?x=1:2"] {
            XCTAssertTrue(html.contains("<a href=\"\(href)\">"), href)
        }
        XCTAssertEqual(html.components(separatedBy: "<a href=").count - 1, 5)
    }

    func testOnlineImagesAreNeverReferenced() {
        let output = export("""
        ![A cat](https://img.example.com/cat.png)

        [![build](//badges.example.com/b.svg)](https://ci.example.com) inline ![](http://x.example/y.gif)
        """)
        XCTAssertFalse(output.html.contains("<img"))
        XCTAssertFalse(output.html.contains("src="))
        XCTAssertTrue(output.html.contains("Online image, not loaded: img.example.com"))
        XCTAssertTrue(output.html.contains("href=\"https://img.example.com/cat.png\""))
        XCTAssertEqual(output.missingImages, [])
    }

    func testLocalImagesAreEmbeddedAndOtherFilesNeverAre() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "html-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A 1×1 PNG.
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        try png.write(to: folder.appending(path: "a b.png"))
        try Data("top secret".utf8).write(to: folder.appending(path: "key.png"))

        let output = export("![one](a%20b.png)\n\n![two](key.png)\n\n![three](gone.png)", baseURL: folder)
        XCTAssertTrue(output.html.contains("<img src=\"data:image/png;base64,\(png.base64EncodedString())\" alt=\"one\""))
        XCTAssertFalse(output.html.contains(Data("top secret".utf8).base64EncodedString()))
        XCTAssertTrue(output.html.contains("Image can’t be shown"))
        XCTAssertTrue(output.html.contains("Image not found"))
        XCTAssertEqual(output.missingImages, ["key.png", "gone.png"])
    }
}
