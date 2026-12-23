import AppKit
import MDViewerKit
import Testing
@testable import MDViewer

/// Receives the answer AppKit waits for when it asks a document whether it may close.
private final class CloseAnswer: NSObject {
    var answer: Bool?

    @objc func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        answer = shouldClose
    }

    @MainActor
    static func ask(_ document: NSDocument) async throws -> CloseAnswer {
        let answer = CloseAnswer()
        document.canClose(
            withDelegate: answer, shouldClose: #selector(document(_:shouldClose:contextInfo:)), contextInfo: nil)
        try await Task.sleep(for: .milliseconds(700))
        return answer
    }
}

/// Receives AppKit's "all documents closed" answer.
private final class CloseAll: NSObject {
    var closed: Bool?

    @objc func controller(_ controller: NSDocumentController, didCloseAll: Bool, contextInfo: UnsafeMutableRawPointer?) {
        closed = didCloseAll
    }
}

/// Presses a button of the sheet on `window`; false when there is no such button.
@MainActor
private func press(_ title: String, on window: NSWindow?) async throws -> Bool {
    func find(_ view: NSView?) -> NSButton? {
        if let button = view as? NSButton, button.title == title { return button }
        return view?.subviews.lazy.compactMap(find).first
    }
    guard let button = find(window?.attachedSheet?.contentView) else { return false }
    button.performClick(nil)
    try await Task.sleep(for: .milliseconds(700))
    return true
}

/// A file in the test bundle: its permissions allow writing, the sandbox does not. Suites run
/// side by side, so each opens a different one.
@MainActor
private func openRefused() async throws -> (MarkdownDocument, DocumentWindowController, URL) {
    let url = Fixture.url("roundtrip/setext-headings.md")
    try #require(access(url.path, W_OK) != 0 && errno == EPERM, "the sandbox must refuse this write")
    let (document, controller) = try openWithWindow(url)
    controller.showWindow(nil)
    try await settle()
    return (document, controller, url)
}

@MainActor
private func discard(_ document: MarkdownDocument, _ controller: DocumentWindowController) {
    if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet) }
    document.updateChangeCount(.changeCleared)
    document.close()
}

@MainActor
private func open(_ text: String, in folder: TemporaryFolder, at path: String = "plan.md") throws
    -> (MarkdownDocument, DocumentWindowController, URL) {
    let url = try folder.write(text, to: path)
    let (document, controller) = try openWithWindow(url)
    controller.showWindow(nil)
    return (document, controller, url)
}

/// Serialised: these open sheets and ask the app to quit.
@MainActor
@Suite(.serialized)
struct FileSafetyTests {
    @Test func typingAfterAMidWordSaveIsStillUnsaved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, url) = try open("a\n", in: folder)
        defer { discard(document, controller) }
        try await type("hello", in: controller)
        #expect(await autosave(document))
        // Without moving the caret, as the next keystroke would.
        let editor = try #require(controller.editor as? LivePageEditor)
        try await userAction(on: document) {
            editor.textView.insertText("!", replacementRange: editor.textView.selectedRange())
        }
        #expect(document.isDocumentEdited)
        #expect(await autosave(document))
        #expect(try contents(of: url) == "a\nhello!")
    }

    @Test func undoAfterUseVersionOnDiskStaysUnsaved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, _) = try open("before\n", in: folder)
        defer { discard(document, controller) }
        try await type("mine", in: controller)
        try folder.write("theirs\n", to: "plan.md")
        document.checkDisk()
        try await userAction(on: document) { document.useVersionOnDisk() }
        document.undoManager?.undo()
        try await settle()
        #expect(document.textStorage.string == "before\nmine")
        #expect(document.isDocumentEdited)
    }

    @Test func theCopyOfADeletedFileIsNotDroppedSilently() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, url) = try open("only copy\n", in: folder)
        defer { discard(document, controller) }
        try FileManager.default.removeItem(at: url)
        document.checkDisk()
        #expect(document.hasUnsavedText)
        #expect(document.isDocumentEdited)
        let close = try await CloseAnswer.ask(document)
        #expect(try await press("Cancel", on: controller.window))
        #expect(close.answer == false)
        #expect(document.textStorage.string == "only copy\n")
    }

    @Test func closingBeforeAccessIsGivenAsksAndCancellingAnswers() async throws {
        let (document, controller, url) = try await openRefused()
        defer { discard(document, controller) }
        let original = try contents(of: url)
        try await type("mine", in: controller)

        // Before any save has failed.
        var close = try await CloseAnswer.ask(document)
        #expect(try await press("Cancel", on: controller.window))
        #expect(close.answer == false)

        // Save… then Cancel in the folder panel.
        close = try await CloseAnswer.ask(document)
        #expect(try await press("Save…", on: controller.window))
        let panel = controller.window?.attachedSheet as? NSSavePanel
        #expect(panel != nil)
        panel?.cancel(nil)
        try await Task.sleep(for: .milliseconds(700))
        #expect(close.answer == false)
        #expect(document.textStorage.string == original + "mine")
    }

    @Test(arguments: [false, true])
    func quittingWithABlockedDocumentAsks(outOfReach: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let document: MarkdownDocument
        let controller: DocumentWindowController
        if outOfReach {
            (document, controller, _) = try await openRefused()
            try await type("mine", in: controller)
        } else {
            (document, controller, _) = try open("before\n", in: folder)
            try await type("mine", in: controller)
            try folder.write("theirs\n", to: "plan.md")
            document.checkDisk()
        }
        NSDocumentController.shared.addDocument(document)
        defer { discard(document, controller) }
        let text = document.textStorage.string

        // From the run loop, not the main queue, which quitting would block.
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        try await Task.sleep(for: .seconds(2))

        #expect(try await press("Cancel", on: controller.window))
        #expect(document.textStorage.string == text)
    }

    @Test func autosaveNeverWritesIntoTheTrash() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, url) = try open("before\n", in: folder, at: ".Trash/plan.md")
        defer { discard(document, controller) }
        try await type("mine", in: controller)
        #expect(await autosave(document) == false)
        #expect(try contents(of: url) == "before\n")
        #expect(document.problem == .deleted)
    }

    @Test func aFileThatCannotBeReadAtSaveIsNotOverwritten() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, url) = try open("before\n", in: folder)
        defer { discard(document, controller) }
        try await type("mine", in: controller)
        try folder.write("theirs\n", to: "plan.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o200], ofItemAtPath: url.path)
        await withCheckedContinuation { continuation in
            document.save(to: url, ofType: shellMarkdownType, for: .saveOperation) { _ in continuation.resume() }
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        #expect(try contents(of: url) == "theirs\n")
    }

    @Test func keepMineStillWorksWhereVersionsCannotBeKept() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let keep = MarkdownDocument.keepVersion
        MarkdownDocument.keepVersion = { _ in throw CocoaError(.featureUnsupported) }
        defer { MarkdownDocument.keepVersion = keep }
        let (document, controller, url) = try open("before\n", in: folder)
        defer { discard(document, controller) }
        try await type("mine", in: controller)
        try folder.write("theirs\n", to: "plan.md")
        document.checkDisk()

        document.keepMine()
        try await Task.sleep(for: .milliseconds(700))
        // Nothing is replaced until the user agrees to lose the other version.
        #expect(try contents(of: url) == "theirs\n")
        #expect(try await press("Replace", on: controller.window))
        #expect(try contents(of: url) == "before\nmine")
    }

    @Test func theWrongFolderIsNotRemembered() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let needed = try folder.write("", to: "needed/plan.md").deletingLastPathComponent()
        let wrong = try folder.write("", to: "wrong/plan.md").deletingLastPathComponent()
        let stored = { Preferences.defaults.dictionary(forKey: "folderBookmarks") ?? [:] }

        #expect(!FolderAccess.accept(wrong, for: needed))
        #expect(stored()[wrong.standardizedFileURL.path] == nil)
        #expect(FolderAccess.accept(folder.url, for: needed))
        var bookmarks = stored()
        bookmarks[folder.url.standardizedFileURL.path] = nil
        Preferences.defaults.set(bookmarks, forKey: "folderBookmarks")
    }

    @Test func textStillBeingComposedIsNotReplacedByAReload() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, _) = try open("before\n", in: folder)
        defer { discard(document, controller) }
        let editor = try #require(controller.editor as? LivePageEditor)
        try await userAction(on: document) {
            editor.edit(anchor: 7, head: 7)
            editor.textView.setMarkedText(
                "か", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.textView.selectedRange())
        }
        try folder.write("theirs\n", to: "plan.md")
        try await userAction(on: document) { document.checkDisk() }
        #expect(document.textStorage.string == "before\nか")
        #expect(document.problem == .changedOnDisk)
    }

    @Test func allowingImageAccessKeepsUndo() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, _) = try open("before\n", in: folder)
        defer { discard(document, controller) }
        try await type("mine", in: controller)
        controller.imageAccessGranted()
        document.undoManager?.undo()
        #expect(document.textStorage.string == "before\n")
    }

    /// Quitting ends the test host, so this goes through AppKit's own close of every
    /// document, which autosaves the way quitting does.
    @Test func closingAllDocumentsStraightAfterTypingSaves() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, url) = try open("one\n", in: folder)
        NSDocumentController.shared.addDocument(document)
        try await type("typed", in: controller)

        let answer = CloseAll()
        NSDocumentController.shared.closeAllDocuments(
            withDelegate: answer, didCloseAllSelector: #selector(CloseAll.controller(_:didCloseAll:contextInfo:)),
            contextInfo: nil)
        try await Task.sleep(for: .seconds(1))

        #expect(answer.closed == true)
        #expect(try contents(of: url) == "one\ntyped")
    }

    @Test(arguments: [false, true])
    func editsRestoredAfterUseVersionOnDiskAreSavedOnClose(autosavedFirst: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, url) = try open("before\n", in: folder)
        defer { discard(document, controller) }
        try await type("mine", in: controller)
        try folder.write("theirs\n", to: "plan.md")
        document.checkDisk()
        try await userAction(on: document) { document.useVersionOnDisk() }
        if autosavedFirst { _ = await autosave(document) }
        document.undoManager?.undo()
        try await settle()
        #expect(document.hasUnautosavedChanges)

        let close = try await CloseAnswer.ask(document)
        #expect(close.answer == true)
        #expect(try contents(of: url) == "before\nmine")
    }

    /// Composes at the end of the text, as an input method does before the user confirms.
    private func compose(_ text: String, in controller: DocumentWindowController, at offset: Int) throws {
        let editor = try #require(controller.editor as? LivePageEditor)
        editor.edit(anchor: offset, head: offset)
        editor.textView.setMarkedText(
            text, selectedRange: NSRange(location: text.utf16.count, length: 0),
            replacementRange: editor.textView.selectedRange())
    }

    /// Opens a file with unsaved edits and a conflicting change, known to the app.
    private func blockedDocument(in folder: TemporaryFolder, named name: String) async throws
        -> (MarkdownDocument, DocumentWindowController) {
        let (document, controller, _) = try open("before\n", in: folder, at: name)
        try await type("mine", in: controller)
        try folder.write("theirs\n", to: name)
        document.checkDisk()
        NSDocumentController.shared.addDocument(document)
        return (document, controller)
    }

    private func quit() async throws {
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        try await Task.sleep(for: .seconds(2))
    }

    @Test func quittingWritesComposedTextIntoEveryDocumentFirst() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        // Something else to ask about, so that quitting stops at the question.
        let (other, otherController) = try await blockedDocument(in: folder, named: "other.md")
        defer { discard(other, otherController) }
        let (document, controller, _) = try open("one\n", in: folder)
        defer { discard(document, controller) }
        NSDocumentController.shared.addDocument(document)
        try compose("か", in: controller, at: 4)

        try await quit()

        #expect(document.textStorage.string == "one\nか")
        #expect(try await press("Cancel", on: otherController.window))
    }

    @Test func openingAnotherFileKeepsComposedText() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let second = try folder.write("two\n", to: "two.md")
        let (document, controller, url) = try open("one\n", in: folder)
        defer { document.close() }
        try compose("か", in: controller, at: 4)

        controller.folderSidebar(open: second, inNewTab: false, focusPage: false)
        try await Task.sleep(for: .seconds(1))

        let shown = try #require(controller.document as? MarkdownDocument)
        defer { shown.close() }
        #expect(shown.textStorage.string == "two\n")
        #expect(try contents(of: url) == "one\nか")
    }

    @Test func theUndoManagerNeverChangesWhenAFileMovesOutOfReach() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller, url) = try open("one\n", in: folder)
        defer { discard(document, controller) }
        try await type("mine", in: controller)
        let manager = try #require(document.undoManager)

        document.fileURL = Fixture.url("roundtrip/tabs.md")
        #expect(document.undoManager === manager)
        #expect(controller.window?.undoManager === manager)
        document.fileURL = url
    }

    @Test func aCancelledQuitMarksDiscardedTextEditedAgain() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (first, firstController) = try await blockedDocument(in: folder, named: "first.md")
        defer { discard(first, firstController) }
        let (second, secondController) = try await blockedDocument(in: folder, named: "second.md")
        defer { discard(second, secondController) }

        try await quit()
        let windows = [firstController.window, secondController.window]
        let asked = try #require(windows.first { $0?.attachedSheet != nil } ?? nil)
        #expect(try await press("Don’t Save", on: asked))
        let next = try #require(windows.first { $0 !== asked } ?? nil)
        #expect(try await press("Cancel", on: next))

        #expect(first.isDocumentEdited)
        #expect(second.isDocumentEdited)
    }
}
