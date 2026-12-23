import XCTest
@testable import QuoinCore

final class SmartPairsTests: XCTestCase {

    func testAsteriskPairsAtWordStart() {
        let completion = SmartPairs.completion(typing: "*", inText: "hello ", caretUTF16: 6)
        XCTAssertEqual(completion, SmartPairs.Completion(insert: "**", caretOffset: 1))
    }

    func testBacktickPairs() {
        let completion = SmartPairs.completion(typing: "`", inText: "run ", caretUTF16: 4)
        XCTAssertEqual(completion, SmartPairs.Completion(insert: "``", caretOffset: 1))
    }

    func testTypeOverExistingCloser() {
        // Caret sits before the closer that pairing previously inserted.
        let completion = SmartPairs.completion(typing: "*", inText: "**bold**", caretUTF16: 6)
        XCTAssertEqual(completion, SmartPairs.Completion(insert: "", caretOffset: 1))
    }

    func testNoPairGluedOntoWord() {
        // Typing * directly before letters (e.g. fixing emphasis manually).
        XCTAssertNil(SmartPairs.completion(typing: "*", inText: "hello", caretUTF16: 0))
    }

    func testSingleEqualsIsPlainText() {
        XCTAssertNil(SmartPairs.completion(typing: "=", inText: "x ", caretUTF16: 2))
    }

    func testSuspendedInsideInlineCode() {
        // Caret inside `code span`
        let text = "see `let x "
        XCTAssertNil(SmartPairs.completion(typing: "*", inText: text, caretUTF16: text.utf16.count))
    }

    func testSuspendedInsideFence() {
        let text = "```swift\nlet a "
        XCTAssertNil(SmartPairs.completion(typing: "$", inText: text, caretUTF16: text.utf16.count))
    }

    func testDollarPairs() {
        let completion = SmartPairs.completion(typing: "$", inText: "math ", caretUTF16: 5)
        XCTAssertEqual(completion, SmartPairs.Completion(insert: "$$", caretOffset: 1))
    }

    // MARK: Wrap-selection

    func testWrapSelectionAsterisk() {
        // "hello world" with "world" selected (offsets 6..<11), type *.
        let wrap = SmartPairs.wrap(typing: "*", selection: "world", inText: "hello world", selectionStartUTF16: 6)
        // *world* — caret parks just before the closing * (offset 6).
        XCTAssertEqual(wrap, SmartPairs.Completion(insert: "*world*", caretOffset: 6))
    }

    func testWrapSelectionBacktick() {
        let wrap = SmartPairs.wrap(typing: "`", selection: "ls -la", inText: "run ls -la now", selectionStartUTF16: 4)
        XCTAssertEqual(wrap?.insert, "`ls -la`")
    }

    func testWrapSelectionEmptyIsNil() {
        XCTAssertNil(SmartPairs.wrap(typing: "*", selection: "", inText: "hi", selectionStartUTF16: 0))
    }

    func testWrapSelectionAcrossNewlineIsNil() {
        XCTAssertNil(SmartPairs.wrap(typing: "*", selection: "a\nb", inText: "a\nb", selectionStartUTF16: 0))
    }

    func testWrapSelectionNonPairCharIsNil() {
        XCTAssertNil(SmartPairs.wrap(typing: "x", selection: "word", inText: "word", selectionStartUTF16: 0))
    }

    func testWrapSelectionSuspendedInCode() {
        let text = "`let word "
        XCTAssertNil(SmartPairs.wrap(typing: "*", selection: "word", inText: text, selectionStartUTF16: 5))
    }
}

final class FormattingTests: XCTestCase {

    func testWrapBold() {
        let change = Formatting.toggleWrap(selection: "word", delimiter: "**")
        XCTAssertEqual(change.replacement, "**word**")
        XCTAssertEqual(change.selectionOffset, 2)
        XCTAssertEqual(change.selectionLength, 4)
    }

    func testUnwrapBold() {
        let change = Formatting.toggleWrap(selection: "**word**", delimiter: "**")
        XCTAssertEqual(change.replacement, "word")
        XCTAssertEqual(change.selectionLength, 4)
    }

    func testWrapEmptySelection() {
        let change = Formatting.toggleWrap(selection: "", delimiter: "**")
        XCTAssertEqual(change.replacement, "****")
        XCTAssertEqual(change.selectionOffset, 2)
        XCTAssertEqual(change.selectionLength, 0)
    }

    func testMakeLinkSelectsURLPlaceholder() {
        let change = Formatting.makeLink(selection: "Apple")
        XCTAssertEqual(change.replacement, "[Apple](url)")
        // Selection covers "url" so typing replaces it immediately.
        let start = change.replacement.index(change.replacement.startIndex, offsetBy: change.selectionOffset)
        let end = change.replacement.index(start, offsetBy: change.selectionLength)
        XCTAssertEqual(String(change.replacement[start..<end]), "url")
    }

    func testMakeLinkEmptySelection() {
        let change = Formatting.makeLink(selection: "")
        XCTAssertEqual(change.replacement, "[link](url)")
    }

    // MARK: Word-under-caret (⌘B with no selection)

    func testWordRangeMidWord() {
        // "the quick fox", caret at offset 6 (inside "quick").
        let range = Formatting.wordRange(in: "the quick fox", around: 6)
        XCTAssertEqual(range?.offset, 4)
        XCTAssertEqual(range?.length, 5)
    }

    func testWordRangeAtWordEnd() {
        // caret right after "quick" (offset 9) selects "quick" to the left.
        let range = Formatting.wordRange(in: "the quick fox", around: 9)
        XCTAssertEqual(range?.offset, 4)
        XCTAssertEqual(range?.length, 5)
    }

    func testWordRangeOnWhitespaceIsNil() {
        // "a  b" — caret between the two spaces has no adjacent word char.
        XCTAssertNil(Formatting.wordRange(in: "a  b", around: 2))
    }

    func testWordRangeEmptyTextIsNil() {
        XCTAssertNil(Formatting.wordRange(in: "", around: 0))
    }

    func testWordRangeIncludesUnderscore() {
        let range = Formatting.wordRange(in: "call snake_case now", around: 8)
        XCTAssertEqual(range?.offset, 5)
        XCTAssertEqual(range?.length, 10)
    }
}
