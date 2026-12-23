import AppKit
import Testing
@testable import MDViewer

extension DocumentTests {
    @Test func autosaveWritesEditsToSameFile() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("one\r\ntwo\r\n", to: "plan.md")
        let (document, controller) = try openWithWindow(url)
        defer { document.close() }

        try await type("three", in: controller)
        #expect(document.isDocumentEdited)
        #expect(await autosave(document))

        #expect(try contents(of: url) == "one\r\ntwo\r\nthree")
        #expect(!document.isDocumentEdited)
    }
}

@MainActor
struct FileStateTests {
    @Test func externalChangeWithoutUnsavedEditsReloads() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("before\n", to: "plan.md")
        let (document, controller) = try openWithWindow(url)
        defer { document.close() }

        try folder.write("after\n", to: "plan.md")
        document.checkDisk()

        #expect(document.textStorage.string == "after\n")
        #expect(document.problem == nil)
        #expect(!document.isDocumentEdited)
        #expect(controller.window?.subtitle == "Updated just now")
        #expect(controller.page.bar == nil)
    }

    @Test func externalChangeWithUnsavedEditsIsNeverOverwritten() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("before\n", to: "plan.md")
        let (document, controller) = try openWithWindow(url)
        defer { document.close() }
        try await type("mine\n", in: controller)

        // Saving before any notice of the change has arrived must not overwrite it either.
        try folder.write("theirs\n", to: "plan.md")
        #expect(await autosave(document) == false)

        #expect(try contents(of: url) == "theirs\n")
        #expect(document.textStorage.string == "before\nmine\n")
        #expect(document.problem == .changedOnDisk)
        #expect(controller.page.bar?.message == "Another app changed this file while you were editing.")
        #expect(controller.page.bar?.buttons.map(\.title) == ["Use Version on Disk", "Keep Mine"])

        try await userAction(on: document) { document.useVersionOnDisk() }
        #expect(document.textStorage.string == "theirs\n")
        #expect(document.problem == nil)
        #expect(controller.page.bar == nil)

        document.undoManager?.undo()
        #expect(document.textStorage.string == "before\nmine\n")
    }

    @Test func keepMineSavesAndKeepsTheOtherVersion() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("before\n", to: "plan.md")
        let (document, controller) = try openWithWindow(url)
        defer { document.close() }
        try await type("mine\n", in: controller)
        try folder.write("theirs\n", to: "plan.md")
        document.checkDisk()

        document.keepMine()
        try await settle()

        #expect(try contents(of: url) == "before\nmine\n")
        #expect(document.problem == nil)
        let versions = NSFileVersion.otherVersionsOfItem(at: url) ?? []
        #expect(try versions.contains { try contents(of: $0.url) == "theirs\n" })
    }

    @Test func deletedFileIsNotRecreatedByAutosave() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("before\n", to: "plan.md")
        let (document, controller) = try openWithWindow(url)
        defer { document.close() }
        try await type("mine\n", in: controller)

        try FileManager.default.removeItem(at: url)
        #expect(await autosave(document) == false)

        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(document.problem == .deleted)
        #expect(controller.page.bar?.message == "This file was deleted. Your copy is still open.")
    }

    @Test func permissionMissingForSidebarFileKeepsTheEditAndAsks() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("before\n", to: "uploader/plan.md")
        let root = url.deletingLastPathComponent()
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }

        let controller = DocumentWindowController()
        controller.setFolder(root)
        controller.folderSidebar(open: url, inNewTab: false, focusPage: false)
        try await settle()
        let document = try #require(controller.document as? MarkdownDocument)
        defer { document.close() }

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        try await type("mine\n", in: controller)
        #expect(await autosave(document) == false)

        #expect(try contents(of: url) == "before\n")
        guard case .needsPermission(let asked) = document.problem else {
            Issue.record("expected the permission state, got \(String(describing: document.problem))")
            return
        }
        #expect(asked.lastPathComponent == "uploader")
        #expect(controller.window?.subtitle == "Edited, not saved")
        #expect(controller.page.bar?.message
            == "This change is not saved. MD Viewer needs access to “uploader”.")

        // What Allow Access… does once the folder is granted.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        document.retrySave()
        try await settle()
        #expect(try contents(of: url) == "before\nmine\n")
        #expect(document.problem == nil)
        #expect(controller.page.bar == nil)
    }

    /// A repository file: its permissions allow writing, the sandbox does not.
    @Test func sandboxRefusalKeepsTheTypingAndShowsThePermissionBar() async throws {
        let url = URL(filePath: #filePath).appending(path: "../../../../Fixtures/sample/sample.md").standardizedFileURL
        try #require(access(url.path, W_OK) != 0 && errno == EPERM, "the sandbox must refuse this write")
        let original = try contents(of: url)
        let (document, controller) = try openWithWindow(url)
        defer {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        controller.showWindow(nil)
        try await settle()

        try await type("mine", in: controller)
        // Long enough for AppKit's deferred lock check to raise its alert.
        try await Task.sleep(for: .seconds(1))
        #expect(controller.window?.attachedSheet == nil)
        #expect(document.isDocumentEdited)
        #expect(document.textStorage.string.hasSuffix("mine"))

        #expect(await autosave(document) == false)
        try await settle()
        #expect(controller.window?.attachedSheet == nil)
        #expect(controller.page.bar?.buttons.map(\.title) == ["Allow Access…"])
        #expect(controller.window?.subtitle == "Edited, not saved")

        // Save from the menu asks the same way, without an alert.
        document.save(nil)
        try await Task.sleep(for: .seconds(1))
        #expect(controller.window?.attachedSheet == nil)
        #expect(document.textStorage.string.hasSuffix("mine"))
        #expect(try contents(of: url) == original)

        document.undoManager?.undo()
        try await settle()
        #expect(document.textStorage.string == original)
    }
}
