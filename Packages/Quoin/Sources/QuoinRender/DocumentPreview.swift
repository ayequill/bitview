import AppKit
import MDViewerKit
import QuoinCore

/// A document drawn read-only, as Quick Look shows it: the default theme in the
/// system's appearance, the start of a large file first.
public final class DocumentPreviewView: NSView, NSTextViewDelegate {

    public enum PreviewError: Error {
        /// Quick Look then shows its generic preview.
        case notText
    }

    /// No more of a file is read: enough for the block limit in any real
    /// document, and little enough to lay out quickly.
    nonisolated static let byteLimit = 512 * 1024
    /// What is drawn before the rest.
    nonisolated static let firstPartLimit = 24 * 1024

    private let scrollView = NSScrollView()
    public let textView: NSTextView
    private let page: PreviewTextView

    private var source: (text: String, folder: URL, isTruncated: Bool)?
    /// Draws what follows the first part.
    public private(set) var remainder: Task<Void, Never>?

    public override init(frame frameRect: NSRect) {
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layout.textContainer = container
        page = PreviewTextView(frame: .zero, textContainer: container)
        textView = page
        super.init(frame: frameRect)

        page.minSize = .zero
        page.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        page.isVerticallyResizable = true
        page.isHorizontallyResizable = false
        page.autoresizingMask = [.width]
        page.isEditable = false
        page.isContinuousSpellCheckingEnabled = false
        page.delegate = self
        scrollView.hasVerticalScroller = true
        scrollView.documentView = page
        scrollView.frame = bounds
        scrollView.autoresizingMask = [.width, .height]
        page.frame = bounds
        addSubview(scrollView)
        applyTheme()
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Returns once the start of the document is on screen.
    public func load(contentsOf url: URL) async throws {
        remainder?.cancel()
        source = nil
        let folder = url.deletingLastPathComponent()
        let read = try await Self.onLargeStack { Result { try Self.read(url) } }.get()
        source = (read.text, folder, read.isTruncated)
        await draw()
    }

    private func draw() async {
        guard let source else { return }
        remainder?.cancel()
        let theme = applyTheme()
        let first = Self.firstPart(of: source.text)
        let isWhole = first.utf8.count == source.text.utf8.count
        await show(Substring(first), note: isWhole && source.isTruncated, folder: source.folder, theme: theme)
        guard !isWhole else { return }
        remainder = Task {
            guard !Task.isCancelled else { return }
            await show(Substring(source.text), note: source.isTruncated, folder: source.folder, theme: theme)
        }
    }

    private func show(_ text: Substring, note: Bool, folder: URL, theme: ResolvedTheme) async {
        let rendered = await Self.onLargeStack {
            Self.render(String(text), folder: folder, theme: theme, isTruncated: note)
        }
        guard !Task.isCancelled else { return }
        let origin = scrollView.contentView.bounds.origin
        page.textStorage?.setAttributedString(rendered)
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    @discardableResult
    private func applyTheme() -> ResolvedTheme {
        let tokens = DesignTokens.shared.quickLook
        let base = Theme.builtIn.first { $0.id == tokens.theme } ?? .standard
        let theme = base.adjusted(columnWidth: tokens.columnWidth, gutter: tokens.paddingX).resolved(
            appearance: Appearance(effectiveAppearance),
            increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        page.apply(theme)
        page.textContainerInset = NSSize(width: 0, height: (tokens.paddingTop + tokens.paddingBottom) / 2)
        return theme
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard page.theme?.appearance != Appearance(effectiveAppearance) else { return }
        applyTheme()
        Task { await draw() }
    }

    /// Links do nothing, and neither do checkboxes, which are links here.
    public func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool { true }

    // MARK: - Reading

    nonisolated static func read(_ url: URL) throws -> (text: String, isTruncated: Bool) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = try handle.read(upToCount: byteLimit + 1) ?? Data()
        let isTruncated = data.count > byteLimit
        var file: MarkdownFile?
        if isTruncated {
            // The cut can fall inside a character: step back until it does not.
            let unit = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
                || data.starts(with: [0, 0, 0xFE, 0xFF]) ? 2 : 1
            data = data.prefix(byteLimit)
            for _ in 0..<4 where file == nil {
                file = try? MarkdownFile(data: data)
                data = data.dropLast(unit)
            }
        } else {
            file = try? MarkdownFile(data: data)
        }
        guard var text = file?.text, !text.utf8.contains(0) else { throw PreviewError.notText }
        if isTruncated, let end = text.utf8.lastIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            text = String(text[..<end])
        }
        let tamed = tame(text)
        return (tamed ?? text, isTruncated || tamed != nil)
    }

    /// Cuts what no real document has and layout cannot bear: very long lines
    /// and very deep quoting. Nil when there is nothing to cut.
    nonisolated static func tame(_ text: String) -> String? {
        let lineLimit = 10_000
        let quoteLimit = 32
        func excess(_ line: Substring.UTF8View) -> Bool {
            if line.count > lineLimit { return true }
            var quotes = 0
            for byte in line {
                if byte == UInt8(ascii: ">") { quotes += 1 } else if byte != 0x20 { break }
            }
            return quotes > quoteLimit
        }
        let lines = text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false)
        guard lines.contains(where: excess) else { return nil }
        return lines.map { line in
            var line = Substring(line)
            var quotes = 0
            var index = line.startIndex
            while index < line.endIndex, line[index] == ">" || line[index] == " " {
                if line[index] == ">" { quotes += 1 }
                line.formIndex(after: &index)
            }
            if quotes > quoteLimit { line = line[index...] }
            return String(line.prefix(lineLimit))
        }.joined(separator: "\n")
    }

    nonisolated static func firstPart(of text: String) -> String {
        let bytes = text.utf8
        guard let limit = bytes.index(bytes.startIndex, offsetBy: firstPartLimit, limitedBy: bytes.endIndex),
              let end = bytes[limit...].firstIndex(of: 0x0A)
        else { return text }
        return String(text[...end])
    }

    // MARK: - Rendering

    nonisolated static func render(
        _ text: String, folder: URL, theme: ResolvedTheme, isTruncated: Bool
    ) -> NSAttributedString {
        var document = MarkdownConverter.parse(text)
        var isTruncated = isTruncated
        let limit = DesignTokens.shared.quickLook.maxBlocks
        if document.blocks.count > limit {
            isTruncated = true
            document = QuoinDocument(
                source: document.source, blocks: Array(document.blocks.prefix(limit)), outline: [],
                footnotes: document.footnotes, stats: document.stats)
        }
        let renderer = AttributedRenderer(theme: theme, baseURL: folder, imageResolution: .synchronousAttachment)
        let output = NSMutableAttributedString(attributedString: renderer.render(document).attributed)
        renderer.makePlaceholdersStatic(in: output, unreadableDetail: "Open the file to see this image.")
        if isTruncated {
            let style = theme[.body]
            let paragraph = renderer.paragraphStyle(lineHeight: style.lineHeight)
            paragraph.paragraphSpacingBefore = style.lineHeight
            output.append(NSAttributedString(
                string: "\nThis is the first part of the file. Open it to read the rest.",
                attributes: [
                    .font: style.font, .foregroundColor: theme[.textSecondary], .paragraphStyle: paragraph,
                ]))
        }
        return output
    }

    /// Deeply nested Markdown recurses deeply, past a secondary thread's usual
    /// stack.
    nonisolated private static func onLargeStack<Value>(_ work: @escaping () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            let thread = Thread { continuation.resume(returning: work()) }
            thread.stackSize = 16 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
}

/// The page with Quick Look's space above the text.
private final class PreviewTextView: QuoinTextView {
    override var textContainerOrigin: NSPoint {
        NSPoint(x: super.textContainerOrigin.x, y: DesignTokens.shared.quickLook.paddingTop)
    }
}
