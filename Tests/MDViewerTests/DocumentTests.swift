import Foundation
import MDViewerKit
import Testing
@testable import MDViewer

private let markdownType = "net.daringfireball.markdown"

@MainActor
struct DocumentTests {
    /// Goes through the real document and its text storage, not only the decoder.
    @Test(arguments: Fixture.roundTripNames)
    func savingUneditedDocumentKeepsBytes(name: String) throws {
        let url = Fixture.url("roundtrip/\(name)")
        let document = try MarkdownDocument(contentsOf: url, ofType: markdownType)
        #expect(try document.data(ofType: markdownType) == Data(contentsOf: url))
    }

    /// Without this, a bundle that lost the fixtures would pass the test above with no cases.
    @Test func fixturesAreInTheTestBundle() {
        #expect(Fixture.roundTripNames.count >= 16)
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
