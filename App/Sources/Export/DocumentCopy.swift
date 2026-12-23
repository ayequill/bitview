import AppKit
import MDViewerKit
import QuoinCore

/// What Copy Document puts on the pasteboard.
enum CopyFormat {
    case markdown, plainText

    var announcement: String {
        switch self {
        case .markdown: "Copied as Markdown"
        case .plainText: "Copied as Plain Text"
        }
    }
}

/// The toolbar's split item: a click copies Markdown, the arrow offers both formats.
final class CopyDocumentItem: NSMenuToolbarItem {
    private var revert: Task<Void, Never>?

    init(identifier: NSToolbarItem.Identifier, target: DocumentWindowController) {
        super.init(itemIdentifier: identifier)
        label = "Copy Document"
        toolTip = "Copy Document"
        image = Self.image(DesignTokens.shared.window.symbols.copy, "Copy Document")
        self.target = target
        action = #selector(DocumentWindowController.copyDocumentAsMarkdown)
        isBordered = true
        let choices = NSMenu()
        for (title, action) in [
            ("Copy as Markdown", #selector(DocumentWindowController.copyDocumentAsMarkdown)),
            ("Copy as Plain Text", #selector(DocumentWindowController.copyDocumentAsPlainText)),
        ] {
            choices.addItem(withTitle: title, action: action, keyEquivalent: "").target = target
        }
        menu = choices
    }

    /// AppKit does not ask the target about a menu toolbar item.
    override func validate() {
        isEnabled = (target as? DocumentWindowController)?.editor.hasSource == true
    }

    /// The checkmark for 1.2 seconds, as on a code block's copy button.
    func showCopied() {
        let symbols = DesignTokens.shared.window.symbols
        image = Self.image(symbols.copied, "Copied")
        revert?.cancel()
        revert = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.image = Self.image(symbols.copy, "Copy Document")
        }
    }

    private static func image(_ symbol: String, _ description: String) -> NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: description)
    }
}

extension DocumentWindowController {
    @objc func copyDocumentAsMarkdown(_ sender: Any?) {
        copyDocument(as: .markdown, to: .general)
    }

    @objc func copyDocumentAsPlainText(_ sender: Any?) {
        copyDocument(as: .plainText, to: .general)
    }

    /// Puts the whole document on `pasteboard`, as plain text only. Plain text is worked out
    /// off the main thread; the returned task ends when it has been written.
    @discardableResult
    func copyDocument(as format: CopyFormat, to pasteboard: NSPasteboard) -> Task<Void, Never>? {
        guard editor.hasSource else { return nil }
        // Taken now: what is copied is the document as it was when asked for.
        let source = editor.currentSource
        if format == .markdown {
            write(source, format, to: pasteboard)
            return nil
        }
        let change = pasteboard.changeCount
        return Task {
            let text = await PlainText.render(source)
            // Whatever was copied in the meantime is newer.
            guard pasteboard.changeCount == change else { return }
            write(text, format, to: pasteboard)
        }
    }

    private func write(_ text: String, _ format: CopyFormat, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { return NSSound.beep() }
        for case let item as CopyDocumentItem in window?.toolbar?.items ?? [] {
            item.showCopied()
        }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: format.announcement,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

/// The document as a reader sees it, without Markdown marks, from the engine's model.
enum PlainText {
    @concurrent
    static func render(_ source: String) async -> String {
        let document = MarkdownConverter.parse(source)
        var parts = document.blocks.map { text(of: $0) }
        parts += document.footnotes.map { footnote in
            hanging("[\(footnote.index)] ", join(footnote.blocks))
        }
        let text = parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
        // Code and source blocks keep the file's line endings; the rest was joined with "\n".
        return text.replacingOccurrences(of: "\r\n", with: "\n")
    }

    private static func join(_ blocks: [Block]) -> String {
        blocks.map { text(of: $0) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func text(of block: Block) -> String {
        switch block.kind {
        case .heading(_, let inlines, _), .paragraph(let inlines):
            return text(of: inlines)
        case .codeBlock(_, let code):
            return trimmed(code)
        case .diagram(let source, _):
            return trimmed(source)
        case .mathBlock(let latex):
            return trimmed(latex)
        case .frontMatter(let yaml):
            return trimmed(yaml)
        case .htmlBlock(let html):
            return trimmed(html)
        case .table(let header, let rows, _):
            return ([header] + rows).map { row in
                // One row per line, whatever breaks a cell holds.
                row.map { text(of: $0.inlines).replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t")
            }.joined(separator: "\n")
        case .list(let items, let ordered, let start):
            return items.enumerated().map { index, item in
                let number = ordered ? "\(start + index). " : ""
                let marker = switch item.task {
                case .checked: number + "☑ "
                case .unchecked: number + "☐ "
                case nil: ordered ? number : "• "
                }
                var body = ""
                for child in item.blocks {
                    let part = text(of: child)
                    if part.isEmpty { continue }
                    if !body.isEmpty {
                        if case .list = child.kind { body += "\n" } else { body += "\n\n" }
                    }
                    body += part
                }
                return hanging(marker, body)
            }.joined(separator: "\n")
        case .blockQuote(let children):
            return join(children)
        case .callout(let kind, let children):
            let title = kind == .danger ? "Caution" : kind.title
            return [title, join(children)].filter { !$0.isEmpty }.joined(separator: "\n")
        case .thematicBreak:
            return ""
        }
    }

    /// `marker` before the first line, and the others indented to line up under it.
    private static func hanging(_ marker: String, _ body: String) -> String {
        let indent = String(repeating: " ", count: marker.count)
        return body.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            .map { index, line in
                if index == 0 { return marker + line }
                return line.isEmpty ? "" : indent + line
            }
            .joined(separator: "\n")
    }

    private static func text(of inlines: [Inline]) -> String {
        var out = ""
        for inline in inlines {
            switch inline {
            case .emphasis(let children), .strong(let children), .strikethrough(let children),
                 .link(_, let children):
                out += text(of: children)
            case .html(let raw):
                // As on the page: breaks break, the few styling tags vanish, the rest is shown.
                switch raw.lowercased().filter({ $0 != " " }) {
                case "<br>", "<br/>": out += "\n"
                case "<kbd>", "</kbd>", "<sub>", "</sub>", "<sup>", "</sup>": break
                default: out += raw
                }
            case .text, .code, .image, .math, .footnoteReference, .softBreak, .lineBreak:
                out += inline.plainText
            }
        }
        return out
    }

    private static func trimmed(_ source: String) -> String {
        source.trimmingCharacters(in: .newlines)
    }
}
