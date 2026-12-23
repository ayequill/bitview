import AppKit
import MDViewerKit
import QuickLookUI

/// Placeholder preview: shows the raw text until the shared renderer lands.
final class PreviewViewController: NSViewController, QLPreviewingController {
    private let scrollView = NSTextView.scrollableTextView()

    override func loadView() {
        view = scrollView
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let file = try MarkdownFile(data: Data(contentsOf: url))
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.isEditable = false
        textView.textContainerInset = NSSize(width: 16, height: 16)
        textView.string = file.text
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textColor = .textColor
    }
}
