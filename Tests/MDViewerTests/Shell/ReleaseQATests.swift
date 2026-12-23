import AppKit
import Testing
@testable import MDViewer

@MainActor
private func openShown(_ url: URL) throws -> (MarkdownDocument, DocumentWindowController) {
    let (document, controller) = try openWithWindow(url)
    controller.showWindow(nil)
    return (document, controller)
}

@MainActor
@Suite(.serialized)
struct ReleaseQATests {
    @Test func typingAfterAnotherProgramWroteTheSameTextIsStillUnsaved() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("a\n", to: "plan.md")
        let (document, controller) = try openShown(url)
        defer { document.close() }
        try await type("X", in: controller)
        try folder.write("a\nX", to: "plan.md")
        document.checkDisk()
        #expect(!document.isDocumentEdited)
        // The next keystroke, without moving the caret.
        let editor = try #require(controller.editor as? LivePageEditor)
        editor.textView.insertText("Y", replacementRange: editor.textView.selectedRange())
        // A registered step is what marks the document edited. It opens a group that a real
        // keystroke's event would close; an explicit group would mark the document by itself.
        #expect(document.undoManager?.groupingLevel == 1)
        #expect(document.textStorage.string == "a\nXY")
        document.updateChangeCount(.changeCleared)
    }

    @Test func renamingTheEnclosingFolderIsFollowed() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("text\n", to: "outer/inner/plan.md")
        let (document, controller) = try openShown(url)
        defer { document.close() }
        try await Task.sleep(for: .seconds(1))

        // An ancestor, not only the parent.
        try FileManager.default.moveItem(
            at: folder.url.appending(path: "outer"), to: folder.url.appending(path: "renamed"))
        try await Task.sleep(for: .seconds(2))

        #expect(document.problem == nil)
        #expect(document.fileURL?.resolvingSymlinksInPath().path.hasSuffix("renamed/inner/plan.md") == true)
        try await type("more", in: controller)
        #expect(await autosave(document))
        #expect(try contents(of: folder.url.appending(path: "renamed/inner/plan.md")) == "text\nmore")
    }

    /// The tests run inside the app, so what they remember must not be the user's.
    @Test func testsDoNotTouchTheAppsPreferences() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller) = try openShown(try folder.write("text\n", to: "plan.md"))
        try await settle()
        let path = try #require(document.fileURL?.path)
        controller.window?.performClose(nil)
        try await Task.sleep(for: .milliseconds(500))

        let app = try #require(UserDefaults.standard.persistentDomain(forName: "com.ayequill.mdviewer") ?? [:])
        #expect(!app.keys.contains { $0.contains(path) })
        #expect(!String(describing: app["scrollLocations"] ?? "").contains(folder.url.lastPathComponent))
        let windows = String(describing: app["windowFrames"] ?? "")
        #expect(!windows.contains(folder.url.lastPathComponent))
        #expect(Preferences.defaults !== UserDefaults.standard)
    }

    @Test func clickingAnotherFileStraightAfterTypingKeepsTheText() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let first = try folder.write("one\n", to: "one.md")
        let second = try folder.write("two\n", to: "two.md")
        let (document, controller) = try openShown(first)
        defer { document.close() }
        let editor = try #require(controller.editor as? LivePageEditor)
        let undoManager = try #require(document.undoManager)
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        editor.edit(anchor: 4, head: 4)
        editor.textView.insertText("typed", replacementRange: editor.textView.selectedRange())
        undoManager.endUndoGrouping()
        undoManager.groupsByEvent = true
        // No pause between the keystroke and the click.
        controller.folderSidebar(open: second, inNewTab: false, focusPage: false)
        try await Task.sleep(for: .seconds(1))

        let shown = try #require(controller.document as? MarkdownDocument)
        defer { shown.close() }
        #expect(shown.textStorage.string == "two\n")
        #expect(try contents(of: first) == "one\ntyped")
    }
}
