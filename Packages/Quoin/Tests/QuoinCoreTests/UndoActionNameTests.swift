import XCTest
@testable import QuoinCore

/// #29: the Edit menu names the action it will reverse ("Undo Typing",
/// "Undo Move Block") and disables on an empty stack. These pin the naming
/// derivation and the way a name rides a step across undo→redo.
@MainActor
final class UndoActionNameTests: XCTestCase {

    // MARK: - Pure derivation

    func testSingleCharInsertIsTyping() {
        XCTAssertEqual(
            UndoActionName.inferred(replacementIsInsert: true, replacementCount: 1, deletedCount: 0),
            .typing)
    }

    func testSingleCharDeleteIsTyping() {
        XCTAssertEqual(
            UndoActionName.inferred(replacementIsInsert: false, replacementCount: 0, deletedCount: 1),
            .typing)
    }

    func testWhitespaceStillCountsAsTyping() {
        // The COALESCER treats whitespace as a boundary, but a space press is
        // still "Typing" as far as the menu label goes.
        XCTAssertEqual(
            UndoActionName.inferred(replacementIsInsert: true, replacementCount: 1, deletedCount: 0),
            .typing)
    }

    func testMultiCharInsertIsGenericEdit() {
        XCTAssertEqual(
            UndoActionName.inferred(replacementIsInsert: true, replacementCount: 6, deletedCount: 0),
            .edit)
    }

    func testReplacementIsGenericEdit() {
        // A one-char replacement of a one-char range (length 1) is not an
        // insert (replacementIsInsert=false) — it's an Edit, not Typing.
        XCTAssertEqual(
            UndoActionName.inferred(replacementIsInsert: false, replacementCount: 1, deletedCount: 1),
            .edit)
    }

    func testMenuTitles() {
        XCTAssertEqual(UndoActionName.typing.menuTitle, "Typing")
        XCTAssertEqual(UndoActionName.moveBlock.menuTitle, "Move Block")
        XCTAssertEqual(UndoActionName.toggleTask.menuTitle, "Toggle Task")
    }

    // MARK: - Session integration

    func testEmptyStacksHaveNoName() {
        let s = DocumentSession(text: "hi")
        let undo = s.undoActionName
        let redo = s.redoActionName
        XCTAssertNil(undo)
        XCTAssertNil(redo)
    }

    func testTypingNamesTheUndo() throws {
        let s = DocumentSession(text: "")
        _ = try s.apply(SourceEdit(range: ByteRange(offset: 0, length: 0), replacement: "a"))
        let name = s.undoActionName
        XCTAssertEqual(name, .typing)
    }

    func testExplicitNameSurvivesAndRidesToRedo() throws {
        let s = DocumentSession(text: "one\n\ntwo")
        // Simulate a Move Block edit: a whole-region replacement with an
        // explicit action name.
        _ = try s.apply(
            SourceEdit(range: ByteRange(offset: 0, length: 8), replacement: "two\n\none"),
            actionName: .moveBlock)
        let afterEdit = s.undoActionName
        XCTAssertEqual(afterEdit, .moveBlock)

        _ = s.undo()
        XCTAssertNil(s.undoActionName, "nothing left to undo")
        XCTAssertEqual(s.redoActionName, .moveBlock, "the step keeps its name on the redo stack")

        _ = s.redo()
        let afterRedo = s.undoActionName
        XCTAssertEqual(afterRedo, .moveBlock, "redoing restores the named step to the undo stack")
    }

    func testExplicitOneCharNameDoesNotCoalesceIntoTyping() throws {
        let s = DocumentSession(text: "")
        // A one-character insert that carries an explicit intent must start
        // its OWN named group, not extend an anonymous typing run.
        _ = try s.apply(SourceEdit(range: ByteRange(offset: 0, length: 0), replacement: "a"))
        _ = try s.apply(
            SourceEdit(range: ByteRange(offset: 1, length: 0), replacement: "b"),
            actionName: .replace)
        let named = s.undoActionName
        XCTAssertEqual(named, .replace)
        // Undo the named step; the earlier typing remains, correctly named.
        let afterFirstUndo = s.undo()
        XCTAssertEqual(afterFirstUndo?.document.source, "a")
        let remaining = s.undoActionName
        XCTAssertEqual(remaining, .typing)
    }

    func testCoalescedTypingStaysOneTypingGroup() throws {
        let s = DocumentSession(text: "")
        for (i, ch) in "word".enumerated() {
            _ = try s.apply(
                SourceEdit(range: ByteRange(offset: i, length: 0), replacement: String(ch)))
        }
        let name = s.undoActionName
        XCTAssertEqual(name, .typing)
        let undone = s.undo()
        XCTAssertEqual(undone?.document.source, "", "one Typing group")
        let after = s.undoActionName
        XCTAssertNil(after)
    }
}
