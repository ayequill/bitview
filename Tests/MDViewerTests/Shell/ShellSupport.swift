import AppKit
import Testing
@testable import MDViewer

let shellMarkdownType = "net.daringfireball.markdown"

/// A throwaway folder inside the app's container.
struct TemporaryFolder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "shell-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    @discardableResult
    func write(_ text: String, to path: String) throws -> URL {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    func remove() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try? FileManager.default.removeItem(at: url)
    }
}

func contents(of url: URL) throws -> String {
    String(decoding: try Data(contentsOf: url), as: UTF8.self)
}

/// Lets main-queue work run.
@MainActor
func settle() async throws {
    try await Task.sleep(for: .milliseconds(100))
}

/// A document with a window, as the app opens it.
@MainActor
func openWithWindow(_ url: URL) throws -> (MarkdownDocument, DocumentWindowController) {
    let document = try MarkdownDocument(contentsOf: url, ofType: shellMarkdownType)
    document.makeWindowControllers()
    let controller = try #require(document.windowControllers.first as? DocumentWindowController)
    return (document, controller)
}

/// Runs one user action inside its own undo group. The app's event loop opens and closes that
/// group around a keystroke or click, which marks the document edited; a test sends no events.
@MainActor
func userAction(on document: MarkdownDocument, _ action: () -> Void) async throws {
    let undoManager = try #require(document.undoManager)
    undoManager.groupsByEvent = false
    undoManager.beginUndoGrouping()
    action()
    undoManager.endUndoGrouping()
    undoManager.groupsByEvent = true
    try await settle()
}

/// Types at the end of the document, the way the user would.
@MainActor
func type(_ text: String, in controller: DocumentWindowController) async throws {
    let editor = try #require(controller.editor as? LivePageEditor)
    let document = try #require(controller.document as? MarkdownDocument)
    try await userAction(on: document) {
        let end = document.textStorage.string.utf8.count
        editor.edit(anchor: end, head: end)
        for character in text {
            editor.textView.insertText(String(character), replacementRange: editor.textView.selectedRange())
        }
    }
}

/// Autosaves; false when the document refused.
@MainActor
func autosave(_ document: MarkdownDocument) async -> Bool {
    await withCheckedContinuation { continuation in
        document.autosave(withImplicitCancellability: false) { error in continuation.resume(returning: error == nil) }
    }
}
