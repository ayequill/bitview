import AppKit
import MDViewerKit

/// Words the "can't be opened" alerts.
struct OpenFailure: Equatable {
    static let sizeLimit = 50_000_000

    let title: String
    let message: String
    let canReveal: Bool

    private init(_ url: URL, _ message: String, canReveal: Bool = true) {
        title = "“\(url.lastPathComponent)” can’t be opened"
        self.message = message
        self.canReveal = canReveal
    }

    /// What can be told before reading the file.
    init?(checking url: URL) {
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > Self.sizeLimit else { return nil }
            let megabytes = Int((Double(size) / 1_000_000).rounded())
            self.init(url, "The file is \(megabytes) MB. MD Viewer opens files up to 50 MB.")
        } catch CocoaError.fileReadNoSuchFile {
            self.init(url, "The file was moved or deleted.", canReveal: false)
        } catch {
            return nil
        }
    }

    init(_ url: URL, error: any Error) {
        var current: NSError? = error as NSError
        while let error = current {
            if error as any Error is MarkdownFileError {
                self.init(url, "The file is not text, or it uses an encoding MD Viewer does not know. The file has not been changed.")
                return
            }
            if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError {
                self.init(url, "You do not have permission to read this file.")
                return
            }
            current = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        self.init(url, (error as NSError).localizedFailureReason ?? error.localizedDescription)
    }

    @MainActor
    func present(for url: URL) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if canReveal { alert.addButton(withTitle: "Show in Finder") }
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

/// Replaces AppKit's open errors with the app's own.
final class DocumentController: NSDocumentController {
    /// Files the tests open stay out of the user's Open Recent.
    override func noteNewRecentDocumentURL(_ url: URL) {
        if !Preferences.isHostingTests { super.noteNewRecentDocumentURL(url) }
    }

    override func openDocument(
        withContentsOf url: URL, display displayDocument: Bool,
        completionHandler: @escaping (NSDocument?, Bool, (any Error)?) -> Void
    ) {
        if let failure = OpenFailure(checking: url) {
            failure.present(for: url)
            return completionHandler(nil, false, CocoaError(.userCancelled))
        }
        super.openDocument(withContentsOf: url, display: displayDocument) { document, alreadyOpen, error in
            guard let error, (error as? CocoaError)?.code != .userCancelled else {
                return completionHandler(document, alreadyOpen, error)
            }
            OpenFailure(url, error: error).present(for: url)
            completionHandler(document, alreadyOpen, CocoaError(.userCancelled))
        }
    }
}
