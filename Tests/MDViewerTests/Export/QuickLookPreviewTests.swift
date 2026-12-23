import AppKit
import QuoinRender
import Testing

private let sampleFolder = URL(filePath: #filePath)
    .appending(path: "../../../../Fixtures/sample")
    .standardizedFileURL

private let note = "This is the first part of the file. Open it to read the rest."

@MainActor
struct QuickLookPreviewTests {

    private func preview(_ url: URL) async throws -> DocumentPreviewView {
        let view = DocumentPreviewView(frame: NSRect(x: 0, y: 0, width: 720, height: 760))
        try await view.load(contentsOf: url)
        await view.remainder?.value
        return view
    }

    private func withFile(_ data: Data, _ body: (URL) async throws -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).md")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        try await body(url)
    }

    @Test func previewRendersMarkdown() async throws {
        let view = try await preview(sampleFolder.appending(path: "sample.md"))
        let text = view.textView.string
        #expect(text.contains("MD Viewer sample") && text.contains("needle, Needle, NEEDLE"))
        #expect(!text.contains("**Bold**") && !text.contains("```"))
        #expect(!text.contains(note))
        #expect(!view.textView.isEditable)
    }

    /// As in the sandbox, which lets the preview read the document and nothing beside it.
    @Test func anImageThatMayNotBeReadAsksForTheFileToBeOpened() async throws {
        let image = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        try Data().write(to: image)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: image.path)
        defer { try? FileManager.default.removeItem(at: image) }
        try await withFile(Data("![a cat](\(image.lastPathComponent))".utf8)) { url in
            let text = try await preview(url).textView.string
            #expect(text == "Image")
        }
    }

    @Test(arguments: [Data([0x23, 0x20, 0xE9, 0x0A]), Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 13])])
    func aFileThatIsNotTextFails(bytes: Data) async throws {
        try await withFile(bytes) { url in
            await #expect(throws: (any Error).self) { try await preview(url) }
        }
    }

    @Test func aLargeFileShowsItsStartAndSaysSo() async throws {
        var markdown = "# Start here\n\n"
        var section = 0
        while markdown.utf8.count < 1 << 20 {
            section += 1
            markdown += "## Section \(section)\n\nText with **bold**, `code` and é.\n\n- one\n- two\n\n"
        }
        try await withFile(Data(markdown.utf8)) { url in
            let text = try await preview(url).textView.string
            #expect(text.hasPrefix("Start here"))
            #expect(text.hasSuffix(note))
            // 1500 blocks: the title and 500 headings, paragraphs and lists but one.
            #expect(text.contains("Section 499") && !text.contains("Section 501"))
        }
    }

    @Test(arguments: [
        String(repeating: ">", count: 200_000),
        String(repeating: "a long line ", count: 90_000),
        String(repeating: "*a **b ", count: 5_000) + String(repeating: " b** a*", count: 5_000),
        "```mermaid\nflowchart TD\n    A --> \n```\n\n$$\n\\frac{\n$$\n\n![x](nowhere.png)\n\n| a |\n",
        "",
    ])
    func brokenAndHostileFilesStillPreview(markdown: String) async throws {
        try await withFile(Data(markdown.utf8)) { url in
            _ = try await preview(url)
        }
    }
}
