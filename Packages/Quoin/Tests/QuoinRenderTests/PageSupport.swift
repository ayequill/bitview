import AppKit
import MDViewerKit
import QuoinCore
@testable import QuoinRender

let repository = URL(filePath: #filePath)
    .deletingLastPathComponent()  // QuoinRenderTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // Quoin
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()

let sampleFolder = repository.appending(path: "Fixtures/sample")

func theme(
    _ id: String = "board", _ appearance: Appearance = .light, size: Int = 17, contrast: Bool = false
) -> ResolvedTheme {
    let theme = Theme.builtIn.first { $0.id == id }!
    return theme.resolved(appearance: appearance, textSize: size, increasedContrast: contrast)
}

func renderer(_ theme: ResolvedTheme = theme(), folder: URL? = sampleFolder) -> AttributedRenderer {
    AttributedRenderer(theme: theme, baseURL: folder, imageResolution: .synchronousAttachment)
}

/// A page view laid out in a window that is never shown.
@MainActor
struct PageView {
    let window: NSWindow
    let textView: QuoinTextView

    init(_ text: NSAttributedString, theme: ResolvedTheme, width: CGFloat = 860) {
        _ = NSApplication.shared
        let (_, textView) = QuoinTextView.makeScrollable()
        textView.enclosingScrollView?.documentView = nil
        textView.autoresizingMask = []
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: theme.appearance == .dark ? .darkAqua : .aqua)
        textView.frame = NSRect(x: 0, y: 0, width: width, height: 100)
        window.contentView = textView
        textView.apply(theme)
        textView.textStorage!.setAttributedString(text)
        self.textView = textView
        layOut(width: width)
    }

    private func layOut(width: CGFloat) {
        let layout = textView.textLayoutManager!
        layout.ensureLayout(for: layout.documentRange)
        let height = contentHeight + 220
        window.setContentSize(NSSize(width: width, height: height))
        textView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        layout.ensureLayout(for: layout.documentRange)
        layout.textViewportLayoutController.layoutViewport()
    }

    /// The height of all the text, margins and gaps included.
    var contentHeight: CGFloat {
        let layout = textView.textLayoutManager!
        layout.ensureLayout(for: layout.documentRange)
        var bottom: CGFloat = 0
        layout.enumerateTextLayoutFragments(
            from: layout.documentRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]
        ) { fragment in
            bottom = max(bottom, fragment.layoutFragmentFrame.maxY)
            return true
        }
        return bottom
    }

    func png(to url: URL) throws {
        textView.display()
        let bounds = textView.bounds
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * 2, pixelsHigh: Int(bounds.height) * 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = bounds.size
        textView.cacheDisplay(in: bounds, to: bitmap)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
}

/// The page for `source`, with the unit holding the first occurrence of
/// `active` showing its Markdown.
func page(
    _ source: String, active: String? = nil, with renderer: AttributedRenderer = renderer()
) -> (document: QuoinDocument, page: RenderedDocument) {
    let document = MarkdownConverter.parse(source)
    let unit = active.map { marker in
        let offset = source.range(of: marker)!.lowerBound.utf16Offset(in: source)
        return document.activeUnit(at: EditMapping.utf8Offset(inText: source, utf16Offset: offset)!)
    }
    return (document, renderer.render(document, activeUnit: unit))
}
