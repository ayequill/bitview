import Foundation
import Testing
@testable import MDViewer

private let sampleFolder = URL(filePath: #filePath)
    .appending(path: "../../../../Fixtures/sample")
    .standardizedFileURL

@MainActor
struct HTMLExportTests {

    @Test func exportsHTML() async throws {
        let sample = try String(contentsOf: sampleFolder.appending(path: "sample.md"), encoding: .utf8)
        let hostile = """

        <script>fetch("https://evil.example")</script>

        <img src="https://evil.example/pixel.png" onerror="alert(1)">

        Text <a href="javascript:alert(1)" onclick="alert(2)">raw</a> [link](javascript:alert(3))
        """
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: url) }
        let missing = try await DocumentExport.export(
            .html, text: sample + hostile, folder: sampleFolder, to: url, window: nil)
        #expect(missing == [])
        let html = try String(contentsOf: url, encoding: .utf8)

        #expect(html.contains("default-src 'none'"))
        // Nothing that would be fetched or run.
        // The hostile markup is still readable as text, so look inside tags only.
        for forbidden in [
            "<(script|link|iframe|object|embed|base)\\b", #"<[^>]*\s(src|srcset|poster|data)="(https?:)?//"#,
            #"<[^>]*href="javascript"#, #"<[^>]*\son[a-z]+="#, "url\\((\"|')?(https?:)?//", "@import",
        ] {
            #expect(html.range(of: forbidden, options: [.regularExpression, .caseInsensitive]) == nil,
                    "\(forbidden) is in the file")
        }

        // The local picture is inside the file, the online one is words.
        let png = try Data(contentsOf: sampleFolder.appending(path: "images/gradient.png"))
        #expect(html.contains("<img src=\"data:image/png;base64,\(png.base64EncodedString())\" alt=\"A gradient\""))
        #expect(html.contains("Online image, not loaded: example.com"))

        // Math is drawn as outlines, so it needs no font, with words for it.
        let math = html.components(separatedBy: "<div class=\"math\">").dropFirst()
        #expect(math.count == 2)
        for formula in math {
            let svg = String(formula.prefix(upTo: formula.range(of: "</svg>")?.lowerBound ?? formula.endIndex))
            #expect(svg.contains("aria-label=\"") && svg.contains("<path") && !svg.contains("<text"))
        }
        #expect(html.components(separatedBy: "<span class=\"math-inline\"><svg").count == 3)

        // All five diagrams, for light and dark.
        #expect(html.components(separatedBy: "<div class=\"diagram\"><svg class=\"light\"").count == 6)
        #expect(html.components(separatedBy: "<svg class=\"dark\"").count == 6)
        #expect(html.contains("Open file"))

        #expect(html.contains("<th scope=\"col\""))
        #expect(html.contains("<h2 id=\"the-end\""))
    }
}
