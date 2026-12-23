import XCTest
@testable import QuoinCore

final class SourceEditTests: XCTestCase {

    func testInsert() throws {
        let edit = SourceEdit(range: ByteRange(offset: 5, length: 0), replacement: "big ")
        let (result, inverse) = try edit.apply(to: "some text")
        XCTAssertEqual(result, "some big text")
        XCTAssertEqual(inverse, SourceEdit(range: ByteRange(offset: 5, length: 4), replacement: ""))
    }

    func testDelete() throws {
        let edit = SourceEdit(range: ByteRange(offset: 4, length: 4), replacement: "")
        let (result, inverse) = try edit.apply(to: "some big text")
        XCTAssertEqual(result, "some text")
        let (roundTrip, _) = try inverse.apply(to: result)
        XCTAssertEqual(roundTrip, "some big text")
    }

    func testReplaceWithUnicode() throws {
        let source = "café ☕️ time"
        let cafeLength = "café".utf8.count
        let edit = SourceEdit(range: ByteRange(offset: 0, length: cafeLength), replacement: "東京")
        let (result, inverse) = try edit.apply(to: source)
        XCTAssertEqual(result, "東京 ☕️ time")
        let (back, _) = try inverse.apply(to: result)
        XCTAssertEqual(back, source)
    }

    func testEditSplittingScalarRefused() {
        // Offset 1 lands inside the two-byte é in "é".
        XCTAssertThrowsError(
            try SourceEdit(range: ByteRange(offset: 1, length: 1), replacement: "x").apply(to: "é")
        )
    }

    func testOutOfBoundsRefused() {
        XCTAssertThrowsError(
            try SourceEdit(range: ByteRange(offset: 100, length: 1), replacement: "x").apply(to: "short")
        )
    }
}

final class EditMappingTests: XCTestCase {

    func testAsciiRoundTrip() {
        XCTAssertEqual(EditMapping.utf8Offset(inText: "hello", utf16Offset: 3), 3)
        XCTAssertEqual(EditMapping.utf16Offset(inText: "hello", utf8Offset: 3), 3)
    }

    func testMultibyteCharacters() {
        let text = "café x" // é = 2 UTF-8 bytes, 1 UTF-16 unit
        XCTAssertEqual(EditMapping.utf8Offset(inText: text, utf16Offset: 4), 5)
        XCTAssertEqual(EditMapping.utf16Offset(inText: text, utf8Offset: 5), 4)
    }

    func testEmoji() {
        let text = "a🎉b" // 🎉 = 4 UTF-8 bytes, 2 UTF-16 units
        XCTAssertEqual(EditMapping.utf8Offset(inText: text, utf16Offset: 3), 5)
        XCTAssertEqual(EditMapping.utf16Offset(inText: text, utf8Offset: 5), 3)
        // Offsets inside the emoji are not scalar boundaries.
        XCTAssertNil(EditMapping.utf8Offset(inText: text, utf16Offset: 2))
    }

    func testRangeConversion() {
        let text = "aé🎉z"
        // 1..<2 covers é exactly (2 UTF-8 bytes).
        XCTAssertEqual(
            EditMapping.utf8Range(inText: text, utf16Range: 1..<2),
            ByteRange(offset: 1, length: 2)
        )
        // 1..<3 would split the emoji's surrogate pair — refused.
        XCTAssertNil(EditMapping.utf8Range(inText: text, utf16Range: 1..<3))
        // 1..<4 covers é + the whole emoji (2 + 4 UTF-8 bytes).
        XCTAssertEqual(
            EditMapping.utf8Range(inText: text, utf16Range: 1..<4),
            ByteRange(offset: 1, length: 6)
        )
    }

    func testOutOfBounds() {
        XCTAssertNil(EditMapping.utf8Offset(inText: "ab", utf16Offset: 5))
        XCTAssertNil(EditMapping.utf16Offset(inText: "ab", utf8Offset: -1))
    }
}
