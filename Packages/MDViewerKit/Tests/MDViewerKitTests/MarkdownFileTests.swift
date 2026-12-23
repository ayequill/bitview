import Foundation
import MDViewerKit
import Testing

private let fixtures = URL(filePath: #filePath)
    .appending(path: "../../../../../Fixtures")
    .standardizedFileURL

private func fixture(_ path: String) throws -> Data {
    try Data(contentsOf: fixtures.appending(path: path))
}

private func names(in directory: String) -> [String] {
    let contents = (try? FileManager.default.contentsOfDirectory(atPath: fixtures.appending(path: directory).path)) ?? []
    return contents.filter { $0.hasSuffix(".md") }.sorted().map { "\(directory)/\($0)" }
}

struct MarkdownFileTests {
    @Test(arguments: names(in: "roundtrip") + names(in: "sample"))
    func roundTripsByteForByte(path: String) throws {
        let data = try fixture(path)
        let file = try MarkdownFile(data: data)
        #expect(file.data(for: file.text) == data)
    }

    @Test(arguments: [
        ("roundtrip/crlf.md", MarkdownFile.Encoding.utf8, false, MarkdownFile.LineEnding.crlf),
        ("roundtrip/cr-only.md", .utf8, false, .cr),
        ("roundtrip/utf8-bom.md", .utf8, true, .lf),
        ("roundtrip/utf16le-bom.md", .utf16LittleEndian, true, .crlf),
        ("roundtrip/utf16be-bom.md", .utf16BigEndian, true, .lf),
        ("roundtrip/empty.md", .utf8, false, .lf),
    ])
    func detectsFormat(
        path: String, encoding: MarkdownFile.Encoding, hasMark: Bool, lineEnding: MarkdownFile.LineEnding
    ) throws {
        let file = try MarkdownFile(data: fixture(path))
        #expect(file.encoding == encoding)
        #expect(file.hasByteOrderMark == hasMark)
        #expect(file.lineEnding == lineEnding)
        #expect(!file.text.hasPrefix("\u{FEFF}"))
    }

    @Test func editedTextKeepsEncodingAndByteOrderMark() throws {
        let data = try fixture("roundtrip/utf16le-bom.md")
        let file = try MarkdownFile(data: data)
        #expect(file.data(for: file.text + "é") == data + Data([0xE9, 0x00]))
    }

    @Test(arguments: names(in: "invalid"))
    func rejectsUndecodableBytes(path: String) throws {
        let data = try fixture(path)
        #expect(throws: MarkdownFileError.self) { try MarkdownFile(data: data) }
    }

    @Test(arguments: [
        [0x23, 0x00, 0x20, 0x00],  // UTF-16 LE
        [0x00, 0x23, 0x00, 0x20],  // UTF-16 BE
        [0x23, 0x00, 0x00, 0x00],  // UTF-32 LE
        [0x00, 0x00, 0x00, 0x23],  // UTF-32 BE
    ] as [[UInt8]])
    func rejectsZeroBytesWithoutAByteOrderMark(bytes: [UInt8]) {
        #expect(throws: MarkdownFileError.self) { try MarkdownFile(data: Data(bytes)) }
    }

    @Test func corpusIsPresent() {
        #expect(names(in: "roundtrip").count >= 16)
        #expect(names(in: "invalid").count >= 3)
    }
}
