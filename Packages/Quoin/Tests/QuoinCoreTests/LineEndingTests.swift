import Testing
@testable import QuoinCore

@MainActor
struct LineEndingTests {
    @Test(arguments: [("\n", "\r\n"), ("\n", "\r"), ("\r\n", "\n")])
    func lineEndingFollowsReloadedText(old: String, new: String) throws {
        let session = DocumentSession(text: "a\(old)b\(old)")
        session.replaceText("a\(new)b\(new)")
        try session.apply(SourceEdit(range: ByteRange(offset: 1, length: 0), replacement: "\n"))
        #expect(session.text.utf8.elementsEqual("a\(new)\(new)b\(new)".utf8))
    }
}
