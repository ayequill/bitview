import AppKit
import BitViewKit
import QuoinCore
import VinculumRender

/// How the text around an inline element looks.
struct InlineStyle {
    var style: TextStyle
    var color: NSColor
    var bold = false
    var italic = false
    var isStruck = false
    var extra: [NSAttributedString.Key: Any] = [:]

    var font: NSFont {
        switch (bold, italic || style.isItalic) {
        case (true, true): style.boldItalicFont
        case (true, false): style.boldFont
        case (false, true): style.italicFont
        case (false, false): style.font
        }
    }

    var attributes: [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if style.letterSpacing != 0 { attributes[.kern] = style.letterSpacing }
        if isStruck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attributes.merging(extra) { _, new in new }
    }
}

extension AttributedRenderer {

    func render(_ inlines: [Inline], _ style: InlineStyle) -> NSMutableAttributedString {
        let output = NSMutableAttributedString()
        var html = HTMLState()
        append(inlines, style, html: &html, to: output)
        return output
    }

    /// Tags that change the text after them until they close.
    struct HTMLState {
        var keyboard = false
        var baseline = 0
    }

    private func append(
        _ inlines: [Inline], _ style: InlineStyle, html: inout HTMLState, to output: NSMutableAttributedString
    ) {
        for inline in inlines {
            var style = style
            if html.baseline != 0 {
                let size = (style.style.size * 0.75).rounded()
                style.extra[.font] = NSFont(descriptor: style.font.fontDescriptor, size: size) ?? style.font
                style.extra[.baselineOffset] = (style.style.size * (html.baseline > 0 ? 0.35 : -0.15)).rounded()
            }
            switch inline {
            case .text(let text):
                if html.keyboard {
                    appendCode(text, style, to: output)
                } else {
                    output.append(NSAttributedString(string: text, attributes: style.attributes))
                }
            case .code(let code):
                appendCode(code, style, to: output)
            case .emphasis(let children):
                style.italic = true
                append(children, style, html: &html, to: output)
            case .strong(let children):
                style.bold = true
                append(children, style, html: &html, to: output)
            case .strikethrough(let children):
                style.isStruck = true
                style.color = theme[.textSecondary]
                append(children, style, html: &html, to: output)
            case .link(let destination, let children):
                style.color = theme[.link]
                style.extra[.underlineStyle] = NSUnderlineStyle.single.rawValue
                style.extra[.underlineColor] = theme[.linkUnderline]
                if let destination, let url = Self.linkURL(destination) {
                    style.extra[.link] = url
                    style.extra[.toolTip] = "⌘-click to open \(Self.shortAddress(destination))"
                }
                append(children, style, html: &html, to: output)
            case .image(let source, let alt):
                output.append(inlineImage(source: source, alt: alt, style))
            case .math(let latex):
                output.append(inlineMath(latex, style))
            case .footnoteReference(let id, let index):
                var attributes = style.attributes
                attributes[.font] = NSFont.systemFont(ofSize: (style.style.size * 0.7).rounded())
                attributes[.baselineOffset] = (style.style.size * 0.35).rounded()
                attributes[.foregroundColor] = theme[.link]
                attributes[QuoinAttribute.footnoteID] = id
                attributes[.link] = QuoinLink.footnoteURL(id: id)
                output.append(NSAttributedString(string: "\(index)", attributes: attributes))
            case .softBreak:
                output.append(NSAttributedString(string: " ", attributes: style.attributes))
            case .lineBreak:
                // A line separator, so the paragraph stays one paragraph.
                output.append(NSAttributedString(string: "\u{2028}", attributes: style.attributes))
            case .html(let raw):
                switch raw.lowercased().filter({ $0 != " " }) {
                case "<br>", "<br/>": output.append(NSAttributedString(string: "\u{2028}", attributes: style.attributes))
                case "<kbd>": html.keyboard = true
                case "</kbd>": html.keyboard = false
                case "<sub>": html.baseline = -1
                case "<sup>": html.baseline = 1
                case "</sub>", "</sup>": html.baseline = 0
                default:
                    var attributes = style.attributes
                    attributes[.font] = codeFont(beside: style)
                    attributes[.foregroundColor] = theme[.textSecondary]
                    output.append(NSAttributedString(string: raw, attributes: attributes))
                }
            }
        }
    }

    /// The code face sized to sit in the surrounding text.
    func codeFont(beside style: InlineStyle) -> NSFont {
        let code = theme[.inlineCode]
        let base = style.bold ? code.boldFont : code.font
        let size = (style.style.size * code.size / theme[.body].size * 2).rounded() / 2
        return size == code.size ? base : NSFont(descriptor: base.fontDescriptor, size: size) ?? base
    }

    private func appendCode(_ code: String, _ style: InlineStyle, to output: NSMutableAttributedString) {
        let metrics = theme.blocks.inlineCode
        let font = codeFont(beside: style)
        var attributes = style.attributes
        attributes[.font] = font
        attributes[.kern] = nil
        attributes[QuoinAttribute.inlineBox] = InlineBox(
            color: theme[.inlineCodeBackground], font: font,
            paddingX: metrics.paddingX, paddingY: metrics.paddingY, radius: metrics.cornerRadius)
        padBefore(output, by: metrics.paddingX)
        let run = NSMutableAttributedString(string: code, attributes: attributes)
        padBefore(run, by: metrics.paddingX)
        output.append(run)
    }

    /// Widens the last character, making room beside a tinted box.
    private func padBefore(_ text: NSMutableAttributedString, by width: CGFloat) {
        guard text.length > 0 else { return }
        let last = (text.string as NSString).rangeOfComposedCharacterSequence(at: text.length - 1)
        let kern = text.attribute(.kern, at: last.location, effectiveRange: nil) as? CGFloat ?? 0
        text.addAttribute(.kern, value: kern + width, range: last)
    }

    /// An image inside a line of text: at its own size on the baseline, or
    /// its alt text as a badge when it can't be shown.
    private func inlineImage(source: String?, alt: String, _ style: InlineStyle) -> NSAttributedString {
        let found = locate(source)
        if case .file(let url) = found, imageResolution != .textReference,
           let size = Self.imageSize(at: url),
           let image = AsyncImageStore.shared.imageSynchronously(at: url, maxDimension: theme.columnWidth * 2) {
            let fit = min(1, theme.columnWidth / max(size.width, 1))
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
            image.accessibilityDescription = alt
            let text = NSMutableAttributedString(attachment: attachment)
            text.addAttributes(style.attributes, range: NSRange(location: 0, length: text.length))
            return text
        }
        var attributes = style.attributes
        attributes[.foregroundColor] = theme[.textSecondary]
        attributes[QuoinAttribute.inlineBox] = InlineBox(
            color: theme[.inlineCodeBackground], font: style.font, paddingX: theme.blocks.inlineCode.paddingX,
            paddingY: 0, radius: theme.blocks.inlineCode.cornerRadius)
        return NSAttributedString(string: alt.isEmpty ? "Image" : alt, attributes: attributes)
    }

    private func inlineMath(_ latex: String, _ style: InlineStyle) -> NSAttributedString {
        if EngineLimits.drawsFormula(latex), let formula = MathImageRenderer.attachmentString(
            latex: latex, display: false, mathTheme: theme.mathTheme(ink: style.color),
            baseSize: style.style.size) {
            let text = NSMutableAttributedString(attributedString: formula)
            var attributes = style.attributes
            attributes[.font] = nil
            text.addAttributes(attributes, range: NSRange(location: 0, length: text.length))
            return text
        }
        var attributes = style.attributes
        attributes[.font] = codeFont(beside: style)
        attributes[.foregroundColor] = theme[.textSecondary]
        return NSAttributedString(string: "$\(latex)$", attributes: attributes)
    }

    static func linkURL(_ destination: String) -> URL? {
        destination.hasPrefix("#")
            ? QuoinLink.anchorURL(slug: String(destination.dropFirst()))
            : URL(string: destination)
    }

    /// A link's address without its scheme, for its tooltip.
    static func shortAddress(_ destination: String) -> String {
        guard let range = destination.range(of: "://") else { return destination }
        return String(destination[range.upperBound...])
    }
}
