import AppKit
import MDViewerKit

final class MarkdownDocument: NSDocument {
    /// The format the document was read with; saving reuses it.
    private(set) var file = MarkdownFile()
    /// The text being edited.
    let textStorage = NSTextStorage()

    static var textAttributes: [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: NSColor.textColor,
        ]
    }

    override class var autosavesInPlace: Bool { true }

    override func makeWindowControllers() {
        addWindowController(DocumentWindowController(textStorage: textStorage))
    }

    // AppKit calls this on the main thread: concurrent reading is off (the default).
    override nonisolated func read(from data: Data, ofType typeName: String) throws {
        let file = try MarkdownFile(data: data)
        MainActor.assumeIsolated {
            self.file = file
            textStorage.setAttributedString(NSAttributedString(string: file.text, attributes: Self.textAttributes))
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        file.data(for: textStorage.string)
    }
}
