import Foundation
import MDViewerKit
import Testing
@testable import MDViewer

private let fixtures = URL(filePath: #filePath)
    .appending(path: "../../../Fixtures")
    .standardizedFileURL

private let markdownType = "net.daringfireball.markdown"

private let corpus: [String] = ((try? FileManager.default.contentsOfDirectory(
    atPath: fixtures.appending(path: "roundtrip").path
)) ?? []).filter { $0.hasSuffix(".md") }.sorted()

@MainActor
struct DocumentTests {
    /// Goes through the real document and its text storage, not only the decoder.
    @Test(arguments: corpus)
    func savingUneditedDocumentKeepsBytes(name: String) throws {
        let url = fixtures.appending(path: "roundtrip/\(name)")
        let document = try MarkdownDocument(contentsOf: url, ofType: markdownType)
        #expect(try document.data(ofType: markdownType) == Data(contentsOf: url))
    }

    @Test func openingUndecodableFileFailsAndLeavesItUntouched() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).md")
        let bytes = Data([0x23, 0x20, 0xE9, 0x0A])
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(throws: MarkdownFileError.self) {
            try MarkdownDocument(contentsOf: url, ofType: markdownType)
        }
        #expect(try Data(contentsOf: url) == bytes)
    }
}
