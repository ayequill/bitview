import AppKit
import MDViewerKit
import PDFKit
import QuoinRender
import Testing
@testable import MDViewer

private let sampleFolder = URL(filePath: #filePath)
    .appending(path: "../../../../Fixtures/sample")
    .standardizedFileURL

/// A4, so the page breaks do not depend on the machine's region.
private let paper = CGSize(width: 595, height: 842)

@MainActor
struct ExportTests {

    private func export(_ markdown: String, folder: URL? = nil) async throws -> (PDFDocument, [String]) {
        let pdf = try await DocumentExport.pdf(
            text: markdown, folder: folder, title: "Sample", theme: .standard, paper: paper)
        return (try #require(PDFDocument(data: pdf.data)), pdf.missingImages)
    }

    private func pages(_ document: PDFDocument) -> [String] {
        (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }
    }

    /// The one page holding `text`.
    private func page(holding text: String, in pages: [String]) -> Int? {
        let found = pages.indices.filter { pages[$0].contains(text) }
        return found.count == 1 ? found[0] : nil
    }

    @Test func exportsPDF() async throws {
        let markdown = try String(contentsOf: sampleFolder.appending(path: "sample.md"), encoding: .utf8)
        let (document, missing) = try await export(markdown, folder: sampleFolder)
        #expect(missing == [])

        let text = pages(document).joined(separator: "\n")
        for expected in [
            "Every feature the app promises", "Sixth level", "Nested numbered item", "A nested quote.",
            "func text() -> String", "return n if n < 2", "left, centre, right", "a | b",
            "Online image, not loaded: example.com", "needle, Needle, NEEDLE",
        ] {
            #expect(text.contains(expected), "\(expected) is missing from the PDF's text")
        }
        #expect(!text.contains("**Bold**"))

        let annotations = (0..<document.pageCount).flatMap { document.page(at: $0)?.annotations ?? [] }
        #expect(annotations.contains { $0.url?.absoluteString == "https://example.com" })
        #expect(document.outlineRoot?.numberOfChildren == 1)
        #expect(document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Sample")
        #expect(pages(document).last?.contains("\(document.pageCount) of \(document.pageCount)") == true)
    }

    @Test func pageBreaksKeepRowsLinesHeadingsAndShortCodeWhole() async throws {
        var markdown = ""
        for section in 0..<12 {
            markdown += "## Heading-\(section)x\n\n"
            markdown += "Opening-\(section)x " + String(repeating: "filler words here ", count: section * 4) + "\n\n"
            markdown += "```\n" + (0..<9).map { "code-\(section)x-\($0)x\n" }.joined() + "```\n\n"
        }
        markdown += "| Name | Note |\n|---|---|\n"
        for row in 0..<90 {
            markdown += "| row-\(row)x | " + String(repeating: "long cell ", count: 12) + "end-\(row)x |\n"
        }
        markdown += "\n" + (0..<1500).map { "word\($0)x" }.joined(separator: " ") + "\n"

        let (document, _) = try await export(markdown)
        let pages = pages(document)
        #expect(pages.count > 5)

        for section in 0..<12 {
            let heading = page(holding: "Heading-\(section)x", in: pages)
            #expect(heading != nil && heading == page(holding: "Opening-\(section)x", in: pages))
            let code = Set((0..<9).map { page(holding: "code-\(section)x-\($0)x", in: pages) })
            #expect(code.count == 1 && code.first != .some(nil), "code block \(section) is split")
        }
        for row in 0..<90 {
            let start = page(holding: "row-\(row)x", in: pages)
            #expect(start != nil && start == page(holding: "end-\(row)x", in: pages), "row \(row) is split")
        }
        for index in pages.indices where pages[index].contains("row-") {
            #expect(pages[index].contains("Name"), "page \(index + 1) lost the table's header")
        }
        for word in 0..<1500 {
            #expect(page(holding: "word\(word)x ", in: pages.map { $0.replacingOccurrences(of: "\n", with: " ") + " " }) != nil,
                    "word \(word) is missing or drawn twice")
        }

        // Nothing is cut by an edge: every glyph is inside the margins, or is
        // the page number below them.
        for index in pages.indices {
            let page = try #require(document.page(at: index))
            for character in 0..<page.numberOfCharacters {
                let bounds = page.characterBounds(at: character)
                guard bounds.height > 0, bounds.maxY > 45 else { continue }
                #expect(bounds.minY >= 62 && bounds.maxY <= paper.height - 60, "page \(index + 1): \(bounds)")
            }
        }
    }

    @Test func reportsImagesItCannotInclude() async throws {
        let (document, missing) = try await export("![a](gone.png)\n\n![b](https://example.com/b.png)", folder: sampleFolder)
        #expect(missing == ["gone.png"])
        #expect(document.pageCount == 1)
        #expect(document.string?.contains("Image not found") == true)
        #expect(document.string?.contains("1 of 1") == false)
    }
}
