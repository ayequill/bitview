import AppKit
import Testing
@testable import MDViewer

@MainActor
struct ZProbe {
    @Test func probe() async throws {
        let url = URL(filePath: #filePath).appending(path: "../../../../.scratch/shell/refused/plan.md").standardizedFileURL
        Swift.print("DBG access=\(access(url.path, W_OK)) errno=\(errno)")
        let (document, controller) = try openWithWindow(url)
        controller.showWindow(nil)
        try await settle()
        Swift.print("DBG opened locked=\(document.isLocked) subtitle=\(controller.window?.subtitle ?? "")")
        let editor = try #require(controller.editor as? LivePageEditor)
        editor.edit(anchor: 7, head: 7)
        try await userAction(on: document) { editor.textView.insertText("x", replacementRange: editor.textView.selectedRange()) }
        try await Task.sleep(for: .seconds(1))
        Swift.print("DBG typed locked=\(document.isLocked) sheet=\(controller.window?.attachedSheet != nil) text=\(document.textStorage.string.debugDescription) edited=\(document.isDocumentEdited)")
        if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet) }
        document.updateChangeCount(.changeCleared)
        document.close()
    }
}
