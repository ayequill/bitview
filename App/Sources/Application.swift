import AppKit

/// Quitting has to ask about text that cannot be saved. AppKit reviews autosaving documents
/// inside `terminate`, before the delegate hears of it, and silently stops when one cannot be
/// saved, so the questions come first.
final class Application: NSApplication {
    /// Documents still to be asked about.
    private var blocked: [MarkdownDocument] = []
    private var quitSender: Any?

    override func terminate(_ sender: Any?) {
        // A second Quit while a question is open changes nothing.
        guard blocked.isEmpty else { return }
        blocked = NSDocumentController.shared.documents
            .compactMap { $0 as? MarkdownDocument }
            .filter(\.mustAskBeforeClosing)
        guard !blocked.isEmpty else { return super.terminate(sender) }
        quitSender = sender
        askNext()
    }

    /// The document stays in the list until it answers.
    private func askNext() {
        guard let document = blocked.last else { return super.terminate(quitSender) }
        document.showWindows()
        document.canClose(
            withDelegate: self, shouldClose: #selector(document(_:shouldClose:contextInfo:)), contextInfo: nil)
    }

    @objc private func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        guard shouldClose else {
            blocked = []
            return
        }
        blocked.removeLast()
        askNext()
    }
}
