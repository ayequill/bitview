import AppKit
import QuickLookUI
import QuoinRender

/// The Finder preview: the app's renderer, read-only.
final class PreviewViewController: NSViewController, QLPreviewingController {
    private let preview = DocumentPreviewView(frame: NSRect(x: 0, y: 0, width: 720, height: 760))

    override func loadView() {
        view = preview
        preferredContentSize = preview.frame.size
    }

    /// Throwing falls back to the system's generic preview.
    func preparePreviewOfFile(at url: URL) async throws {
        try await preview.load(contentsOf: url)
    }
}
