import XCTest
@testable import QuoinCore

/// #21: a run of single-character, contiguous, same-direction, non-whitespace
/// edits collapses into ONE undo group, so ⌘Z undoes a word (or backspaced
/// run), not a letter. Whitespace, a caret jump, or a non-typing edit breaks it.
@MainActor
final class UndoCoalescingTests: XCTestCase {

    private func type(_ text: String, into s: DocumentSession, at start: Int = 0) throws {
        for (i, ch) in text.enumerated() {
            _ = try s.apply(
                SourceEdit(range: ByteRange(offset: start + i, length: 0), replacement: String(ch)))
        }
    }

    func testTypingAWordIsOneUndo() throws {
        let s = DocumentSession(text: "")
        try type("hello", into: s)
        let undone = s.undo()
        XCTAssertEqual(undone?.document.source, "", "one undo removes the whole word")
        let canUndo = s.canUndo
        XCTAssertFalse(canUndo)
    }

    func testWhitespaceBreaksTheGroup() throws {
        let s = DocumentSession(text: "")
        try type("ab cd", into: s)
        let u1 = s.undo(); XCTAssertEqual(u1?.document.source, "ab ")
        let u2 = s.undo(); XCTAssertEqual(u2?.document.source, "ab")
        let u3 = s.undo(); XCTAssertEqual(u3?.document.source, "")
    }

    func testBackspaceRunIsOneUndo() throws {
        let s = DocumentSession(text: "abc")
        for offset in [2, 1, 0] {   // backspace c, b, a
            _ = try s.apply(SourceEdit(range: ByteRange(offset: offset, length: 1), replacement: ""))
        }
        let undone = s.undo()
        XCTAssertEqual(undone?.document.source, "abc", "one undo restores the whole backspaced run")
        let canUndo = s.canUndo
        XCTAssertFalse(canUndo)
    }

    func testCaretJumpBreaksTheGroup() throws {
        let s = DocumentSession(text: "xy")
        _ = try s.apply(SourceEdit(range: ByteRange(offset: 0, length: 0), replacement: "a")) // axy
        _ = try s.apply(SourceEdit(range: ByteRange(offset: 3, length: 0), replacement: "b")) // axyb
        let u1 = s.undo(); XCTAssertEqual(u1?.document.source, "axy", "removes only 'b'")
        let u2 = s.undo(); XCTAssertEqual(u2?.document.source, "xy", "then 'a'")
    }

    func testMultiCharEditIsItsOwnUndo() throws {
        let s = DocumentSession(text: "")
        try type("hi", into: s)                                   // one group
        _ = try s.apply(SourceEdit(range: ByteRange(offset: 2, length: 0), replacement: " world")) // paste
        try type("!", into: s, at: 8)                             // new group after the paste
        let u1 = s.undo(); XCTAssertEqual(u1?.document.source, "hi world", "the typed '!' undoes alone")
        let u2 = s.undo(); XCTAssertEqual(u2?.document.source, "hi", "the paste undoes as one")
        let u3 = s.undo(); XCTAssertEqual(u3?.document.source, "", "the typed word undoes as one")
    }
}
