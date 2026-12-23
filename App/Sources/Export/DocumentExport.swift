import AppKit
import MDViewerKit
import QuoinCore
import QuoinRender

/// Export as PDF and HTML, and Print, for the page editor to call with the
/// document's text and folder. The work runs off the main thread.
@MainActor
enum DocumentExport {

    /// Writes the document to `url`, in the current theme. A slow export shows a
    /// progress sheet on `window`; after Cancel nothing is written.
    ///
    /// - Returns: The images that could not be included, as written.
    static func export(
        _ format: PageExport, text: String, folder: URL?, to url: URL, window: NSWindow?
    ) async throws -> [String] {
        let title = url.deletingPathExtension().lastPathComponent
        let theme = Preferences.themes.current
        // The system's default paper.
        let paper = NSPrintInfo.shared.paperSize
        let work = Task.detached(priority: .userInitiated) {
            let output: (data: Data, missing: [String])
            switch format {
            case .pdf:
                let pdf = try await Self.pdf(text: text, folder: folder, title: title, theme: theme, paper: paper)
                output = (pdf.data, pdf.missingImages)
            case .html:
                let page = await Self.html(text: text, folder: folder, title: title, theme: theme)
                output = (Data(page.html.utf8), page.missingImages)
            }
            try Task.checkCancellation()
            try output.data.write(to: url, options: .atomic)
            return output.missing
        }
        let progress = window.map { ProgressSheet(on: $0, name: url.lastPathComponent) { work.cancel() } }
        defer { progress?.close() }
        do {
            return try await work.value
        } catch is CancellationError {
            return []
        }
    }

    @concurrent
    nonisolated static func pdf(
        text: String, folder: URL?, title: String, theme: Theme, paper: CGSize
    ) async throws -> DocumentExporters.PDF {
        try DocumentExporters.pdf(markdown: text, folder: folder, title: title, theme: theme, paper: paper)
    }

    @concurrent
    nonisolated static func html(
        text: String, folder: URL?, title: String, theme: Theme
    ) async -> HTMLExporter.Output {
        DocumentExporters.html(markdown: text, folder: folder, title: title, theme: theme)
    }

    /// Prints the same pages the PDF has, on the paper chosen in Page Setup.
    static func printOperation(
        text: String, folder: URL?, title: String, info: NSPrintInfo
    ) -> NSPrintOperation? {
        guard let view = try? DocumentExporters.printView(
            markdown: text, folder: folder, theme: Preferences.themes.current, paper: info.paperSize)
        else { return nil }
        // The pages carry their own margins.
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        return operation
    }
}

/// The system sheet for an export that takes longer than half a second.
@MainActor
private final class ProgressSheet {
    private var task: Task<Void, Never>?
    private var alert: NSAlert?

    init(on window: NSWindow, name: String, cancel: @escaping @MainActor () -> Void) {
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            let alert = NSAlert()
            alert.messageText = "Exporting “\(name)”"
            let bar = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 228, height: 20))
            bar.isIndeterminate = true
            bar.startAnimation(nil)
            alert.accessoryView = bar
            alert.addButton(withTitle: "Cancel")
            self?.alert = alert
            if await alert.beginSheetModal(for: window) == .alertFirstButtonReturn { cancel() }
        }
    }

    func close() {
        task?.cancel()
        guard let sheet = alert?.window, let parent = sheet.sheetParent else { return }
        parent.endSheet(sheet, returnCode: .abort)
    }
}
