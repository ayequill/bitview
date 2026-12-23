import AppKit
import MDViewerKit
import MermaidRender
import VinculumRender

extension ResolvedTheme {
    /// Text size relative to the size the tokens are written for.
    var scale: CGFloat { CGFloat(textSize) / CGFloat(DesignTokens.shared.textSize.default) }

    /// Room on each side of the column, where leading marks hang and boxes
    /// and wide tables reach out.
    public var gutter: CGFloat { page.gutterMin }

    /// Width of the text container at full column width.
    public var containerWidth: CGFloat { columnWidth + 2 * gutter }

    static func headingRole(_ level: Int) -> TextRole {
        switch level {
        case 1: .heading1
        case 2: .heading2
        case 3: .heading3
        case 4: .heading4
        case 5: .heading5
        default: .heading6
        }
    }

    /// The family of diagram labels, nil for the system font.
    private var diagramFontFamily: String? {
        let family = self[.body].font.familyName
        return family?.hasPrefix(".") == false ? family : nil
    }

    var diagramTheme: DiagramTheme {
        DiagramTheme(
            ink: self[.diagramText], secondaryTextColor: self[.textSecondary],
            tertiaryTextColor: self[.textSecondary], canvas: self[.page],
            accent: self[.diagramNodeStroke], hairline: self[.diagramGroupStroke],
            prefersDark: appearance == .dark,
            palette: [self[.diagramNodeStroke], self[.diagramEdge]],
            fontFamily: diagramFontFamily,
            parts: DiagramTheme.Parts(
                nodeFill: self[.diagramNodeFill], nodeStroke: self[.diagramNodeStroke],
                text: self[.diagramText], edge: self[.diagramEdge],
                groupFill: self[.diagramGroupFill], groupStroke: self[.diagramGroupStroke],
                accentFill: self[.diagramAccentFill]))
    }

    func mathTheme(ink: NSColor) -> MathTheme {
        MathTheme(ink: ink, prefersDark: appearance == .dark)
    }
}

extension NSFont {
    /// Height of one line set solid.
    var naturalLineHeight: CGFloat { ascender - descender + leading }

    /// Figures of equal width, so columns of numbers line up.
    var tabularFigures: NSFont {
        let descriptor = fontDescriptor.addingAttributes([
            .featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
            ]]
        ])
        return NSFont(descriptor: descriptor, size: pointSize) ?? self
    }

    func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: self]).width
    }
}

extension NSImage {
    /// An SF Symbol at `size` points, in one colour.
    static func symbol(_ name: String, size: CGFloat, color: NSColor, description: String? = nil) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(configuration)
        else { return nil }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            // A PDF or print context draws a tinted symbol as a solid block, so
            // it gets pixels, at about 300 to the printed inch.
            guard NSGraphicsContext.current?.isDrawingToScreen == false,
                  let pixels = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(rect.width * 6), pixelsHigh: Int(rect.height * 6),
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let bitmap = NSGraphicsContext(bitmapImageRep: pixels)
            else {
                symbol.draw(in: rect)
                return true
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = bitmap
            symbol.draw(in: CGRect(x: 0, y: 0, width: pixels.pixelsWide, height: pixels.pixelsHigh))
            NSGraphicsContext.restoreGraphicsState()
            pixels.draw(in: rect)
            return true
        }
        image.accessibilityDescription = description
        return image
    }
}
