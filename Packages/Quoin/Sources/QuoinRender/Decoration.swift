import AppKit
import MDViewerKit

/// What one paragraph draws besides its text, and the room it keeps above and
/// below. Carried as an attribute on the whole paragraph, so only the
/// paragraphs being laid out are ever looked at.
final class LineDecoration: NSObject {

    /// A slice of a code box. The first and last paragraphs round the corners.
    struct Box: Equatable {
        var fill: NSColor
        var border: NSColor?
        var borderWidth: CGFloat
        var radius: CGFloat
        /// From the column's left edge; negative reaches into the gutter.
        var left: CGFloat
        /// Past the column's right edge.
        var right: CGFloat
        var isFirst: Bool
        var isLast: Bool
    }

    /// The line beside a quote or alert.
    struct Bar: Equatable {
        /// From the column's left edge.
        var x: CGFloat
        var width: CGFloat
        var color: NSColor
        /// Nesting level: a bar runs through the space below a paragraph only
        /// when that space is inside its quote.
        var depth: Int
    }

    struct Placeholder: Equatable {
        enum Action: Equatable {
            case copyLink(String)
            case allowAccess(URL)
        }

        var symbol: String
        var title: NSAttributedString
        var detail: NSAttributedString
        var button: String?
        var action: Action?
        var fill: NSColor
        var border: NSColor
        var symbolColor: NSColor
        var borderDash: [CGFloat]
        var borderWidth: CGFloat
        var radius: CGFloat
        var height: CGFloat
        var paddingX: CGFloat
        var iconSize: CGFloat
        var iconGap: CGFloat
        var buttonGap: CGFloat
    }

    enum Horizontal: Equatable {
        /// From the column's left edge.
        case column(CGFloat)
        case centred
    }

    enum Mark: Equatable {
        /// A list bullet; `y` is its top within the first line.
        case bullet(BlockTokens.BulletStyle, x: CGFloat, y: CGFloat, diameter: CGFloat, color: NSColor)
        case checkbox(checked: Bool, x: CGFloat, y: CGFloat, size: CGFloat, radius: CGFloat,
                      border: NSColor, borderWidth: CGFloat, fill: NSColor, tick: NSColor, tickWidth: CGFloat)
        /// A horizontal line. `y` is measured from the top of the paragraph, or
        /// up from the bottom of its own content. A nil width runs to the
        /// column's right edge.
        case rule(x: CGFloat, width: CGFloat?, y: CGFloat, fromBottom: Bool, thickness: CGFloat, color: NSColor)
        /// A line of text drawn outside the string, such as a code box label.
        case label(NSAttributedString, x: CGFloat, y: CGFloat)
        /// A picture above the source: a formula, diagram or image.
        case image(NSImage, x: Horizontal, y: CGFloat, size: CGSize)
        case placeholder(Placeholder, y: CGFloat)
        /// A whole-line fill behind a `diff` line.
        case lineFill(NSColor)
    }

    /// Room above the paragraph's lines, inside its block.
    var top: CGFloat = 0
    /// Room below, inside its block.
    var bottom: CGFloat = 0
    /// Room between this paragraph and the next one of its block, outside a
    /// code box.
    var spaceBelow: CGFloat = 0
    /// Glyphs are drawn this much higher, to sit in the middle of their line.
    var lift: CGFloat = 0
    var gutter: CGFloat
    var box: Box?
    var bars: [Bar] = []
    var marks: [Mark] = []
    /// The nesting level the bottom room belongs to.
    var bottomDepth = 0
    /// A line under the source, drawn in the bottom room: why a formula or
    /// diagram can't be read.
    var footer: NSAttributedString?
    /// The code a Copy button copies, on a code block's first paragraph.
    var copyText: String?

    init(gutter: CGFloat) {
        self.gutter = gutter
        super.init()
    }

    func copyDecoration() -> LineDecoration {
        let copy = LineDecoration(gutter: gutter)
        copy.top = top
        copy.bottom = bottom
        copy.spaceBelow = spaceBelow
        copy.lift = lift
        copy.box = box
        copy.bars = bars
        copy.marks = marks
        copy.bottomDepth = bottomDepth
        copy.footer = footer
        copy.copyText = copyText
        return copy
    }

    static let footerHeight: CGFloat = 16

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? LineDecoration else { return false }
        return top == other.top && bottom == other.bottom && spaceBelow == other.spaceBelow && lift == other.lift && gutter == other.gutter
            && box == other.box && bars == other.bars && marks == other.marks
            && bottomDepth == other.bottomDepth && footer == other.footer && copyText == other.copyText
    }

    override var hash: Int { Int(top) &* 31 &+ Int(bottom) &* 7 &+ marks.count &* 3 &+ bars.count }
}

/// Where a paragraph's decoration is drawn, in the drawing context's space.
struct DecorationGeometry {
    /// The paragraph's top.
    var top: CGFloat
    /// Its height without the gap to the next block.
    var height: CGFloat
    var columnLeft: CGFloat
    var columnRight: CGFloat

    func placeholderRect(_ placeholder: LineDecoration.Placeholder, y: CGFloat) -> CGRect {
        CGRect(x: columnLeft, y: top + y, width: columnRight - columnLeft, height: placeholder.height)
    }

    func buttonRect(_ placeholder: LineDecoration.Placeholder, y: CGFloat) -> CGRect? {
        guard let button = placeholder.button else { return nil }
        let box = placeholderRect(placeholder, y: y)
        let width = ceil(NSFont.systemFont(ofSize: 13).width(of: button)) + 24
        return CGRect(x: box.maxX - placeholder.paddingX - width, y: box.midY - 14, width: width, height: 28)
    }
}

/// A paragraph's layout fragment: its margins and what it draws around its text.
final class DecoratedFragment: NSTextLayoutFragment {
    private(set) var decoration: LineDecoration?
    private(set) var gap: CGFloat = 0
    private weak var provider: FragmentProvider?

    init(paragraph: NSTextParagraph, provider: FragmentProvider) {
        super.init(textElement: paragraph, range: paragraph.elementRange)
        self.provider = provider
        let string = paragraph.attributedString
        guard string.length > 0 else { return }
        decoration = string.attribute(QuoinAttribute.lineDecoration, at: 0, effectiveRange: nil) as? LineDecoration
        gap = (string.attribute(QuoinAttribute.blockGap, at: string.length - 1, effectiveRange: nil)
            as? CGFloat) ?? 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var topMargin: CGFloat { decoration?.top ?? 0 }

    override var bottomMargin: CGFloat {
        (decoration?.bottom ?? 0) + (decoration?.spaceBelow ?? 0) + gap
            + (decoration?.footer == nil ? 0 : LineDecoration.footerHeight)
    }

    private var containerWidth: CGFloat { textLayoutManager?.textContainer?.size.width ?? 0 }

    override var renderingSurfaceBounds: CGRect {
        let frame = layoutFragmentFrame
        return super.renderingSurfaceBounds.union(
            CGRect(x: -frame.minX, y: 0, width: containerWidth, height: frame.height))
    }

    func geometry(at point: CGPoint) -> DecorationGeometry {
        let frame = layoutFragmentFrame
        let gutter = decoration?.gutter ?? 0
        let originX = point.x - frame.minX
        return DecorationGeometry(
            top: point.y, height: frame.height - gap,
            columnLeft: originX + gutter, columnRight: originX + containerWidth - gutter)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        drawBackdrop(at: point, in: context)
        super.draw(at: CGPoint(x: point.x, y: point.y - (decoration?.lift ?? 0)), in: context)
        drawHardBreakMarks(at: point, in: context)
    }

    /// Everything drawn behind the text: the decoration and the inline boxes.
    func drawBackdrop(at point: CGPoint, in context: CGContext) {
        let geometry = geometry(at: point)
        let dimmed = provider?.isDimmed(self) == true ? provider?.dimColor : nil
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        context.saveGState()
        if let decoration {
            draw(decoration, geometry: geometry, dimmed: dimmed, in: context)
        }
        drawInlineBoxes(at: point, in: context)
        context.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func draw(
        _ decoration: LineDecoration, geometry g: DecorationGeometry, dimmed: NSColor?, in context: CGContext
    ) {
        func color(_ color: NSColor) -> NSColor { dimmed ?? color }

        if let box = decoration.box {
            let rect = CGRect(
                x: g.columnLeft + box.left, y: g.top,
                width: g.columnRight + box.right - g.columnLeft - box.left,
                height: g.height - decoration.spaceBelow)
            // Rounded ends come from a taller rounded rect clipped to the slice.
            var round = rect
            if !box.isFirst { round.origin.y -= box.radius * 2; round.size.height += box.radius * 2 }
            if !box.isLast { round.size.height += box.radius * 2 }
            context.saveGState()
            context.clip(to: rect)
            NSColor(cgColor: box.fill.cgColor)?.setFill()
            NSBezierPath(roundedRect: round, xRadius: box.radius, yRadius: box.radius).fill()
            if let border = box.border {
                color(border).setStroke()
                let inset = box.borderWidth / 2
                let path = NSBezierPath(
                    roundedRect: round.insetBy(dx: inset, dy: inset), xRadius: box.radius, yRadius: box.radius)
                path.lineWidth = box.borderWidth
                path.stroke()
            }
            context.restoreGState()
        }

        for bar in decoration.bars {
            color(bar.color).setFill()
            let height = bar.depth <= decoration.bottomDepth ? g.height : g.height - decoration.spaceBelow
            CGRect(x: g.columnLeft + bar.x, y: g.top, width: bar.width, height: height).fill()
        }

        let firstLine = g.top + decoration.top
        for mark in decoration.marks {
            switch mark {
            case let .bullet(style, x, y, diameter, fill):
                let rect = CGRect(x: g.columnLeft + x, y: firstLine + y, width: diameter, height: diameter)
                switch style {
                case .filledCircle:
                    color(fill).setFill()
                    NSBezierPath(ovalIn: rect).fill()
                case .openCircle:
                    color(fill).setStroke()
                    NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
                case .filledSquare:
                    color(fill).setFill()
                    rect.fill()
                }
            case let .checkbox(checked, x, y, size, radius, border, borderWidth, fill, tick, tickWidth):
                let rect = CGRect(x: g.columnLeft + x, y: firstLine + y, width: size, height: size)
                if checked {
                    color(fill).setFill()
                    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
                    let path = NSBezierPath()
                    let unit = size / 15
                    path.move(to: CGPoint(x: rect.minX + 3.5 * unit, y: rect.minY + 7.8 * unit))
                    path.line(to: CGPoint(x: rect.minX + 6.3 * unit, y: rect.minY + 10.5 * unit))
                    path.line(to: CGPoint(x: rect.minX + 11.5 * unit, y: rect.minY + 4.8 * unit))
                    path.lineWidth = tickWidth
                    path.lineCapStyle = .round
                    path.lineJoinStyle = .round
                    tick.setStroke()
                    path.stroke()
                } else {
                    color(border).setStroke()
                    let path = NSBezierPath(
                        roundedRect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2),
                        xRadius: radius, yRadius: radius)
                    path.lineWidth = borderWidth
                    path.stroke()
                }
            case let .rule(x, width, y, fromBottom, thickness, fill):
                color(fill).setFill()
                let top = fromBottom ? g.top + g.height - decoration.spaceBelow - y - thickness : g.top + y
                CGRect(x: g.columnLeft + x, y: top,
                       width: width ?? (g.columnRight - g.columnLeft - x), height: thickness).fill()
            case let .label(text, x, y):
                text.draw(at: CGPoint(x: g.columnLeft + x, y: g.top + y))
            case let .image(image, horizontal, y, size):
                let column = g.columnRight - g.columnLeft
                let fit = min(1, column / max(size.width, 1))
                let drawn = CGSize(width: size.width * fit, height: size.height * fit)
                let x: CGFloat
                switch horizontal {
                case .column(let offset): x = g.columnLeft + offset
                case .centred: x = g.columnLeft + (column - drawn.width) / 2
                }
                image.draw(in: CGRect(x: x, y: g.top + y, width: drawn.width, height: drawn.height),
                           from: .zero, operation: .sourceOver, fraction: dimmed == nil ? 1 : 0.45,
                           respectFlipped: true, hints: nil)
            case let .placeholder(placeholder, y):
                draw(placeholder, y: y, geometry: g, dimmed: dimmed)
            case let .lineFill(fill):
                let box = decoration.box
                fill.setFill()
                let line = textLineFragments.reduce(CGRect.null) { $0.union($1.typographicBounds) }
                CGRect(x: g.columnLeft + (box?.left ?? 0), y: g.top + line.minY,
                       width: g.columnRight + (box?.right ?? 0) - g.columnLeft - (box?.left ?? 0),
                       height: line.height).fill()
            }
        }

        if let footer = decoration.footer {
            footer.draw(at: CGPoint(x: g.columnLeft, y: g.top + g.height - decoration.spaceBelow - LineDecoration.footerHeight))
        }
    }

    private func draw(
        _ placeholder: LineDecoration.Placeholder, y: CGFloat, geometry g: DecorationGeometry, dimmed: NSColor?
    ) {
        let box = g.placeholderRect(placeholder, y: y)
        placeholder.fill.setFill()
        NSBezierPath(roundedRect: box, xRadius: placeholder.radius, yRadius: placeholder.radius).fill()
        let inset = placeholder.borderWidth / 2
        let border = NSBezierPath(
            roundedRect: box.insetBy(dx: inset, dy: inset), xRadius: placeholder.radius, yRadius: placeholder.radius)
        border.lineWidth = placeholder.borderWidth
        border.setLineDash(placeholder.borderDash, count: placeholder.borderDash.count, phase: 0)
        (dimmed ?? placeholder.border).setStroke()
        border.stroke()

        var x = box.minX + placeholder.paddingX
        if let icon = NSImage.symbol(placeholder.symbol, size: placeholder.iconSize * 0.8,
                                     color: dimmed ?? placeholder.symbolColor) {
            let size = icon.size
            icon.draw(in: CGRect(x: x + (placeholder.iconSize - size.width) / 2, y: box.midY - size.height / 2,
                                 width: size.width, height: size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        x += placeholder.iconSize + placeholder.iconGap
        var textRight = box.maxX - placeholder.paddingX
        if let button = placeholder.button, let rect = g.buttonRect(placeholder, y: y) {
            textRight = rect.minX - placeholder.buttonGap
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 14, yRadius: 14).fill()
            let label = NSAttributedString(string: button, attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: placeholder.title.attribute(
                    .foregroundColor, at: 0, effectiveRange: nil) as? NSColor ?? .labelColor,
            ])
            let size = label.size()
            label.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        }
        let titleHeight = placeholder.title.size().height
        let detailHeight = placeholder.detail.size().height
        let top = box.midY - (titleHeight + detailHeight) / 2
        placeholder.title.draw(
            with: CGRect(x: x, y: top, width: textRight - x, height: titleHeight),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        placeholder.detail.draw(
            with: CGRect(x: x, y: top + titleHeight, width: textRight - x, height: detailHeight),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // MARK: - Inline decorations

    /// Calls `body` once per line piece of each run carrying `key`.
    private func forRuns(
        of key: NSAttributedString.Key, _ body: (Any, NSTextLineFragment, _ minX: CGFloat, _ maxX: CGFloat) -> Void
    ) {
        guard let paragraph = textElement as? NSTextParagraph else { return }
        let string = paragraph.attributedString
        string.enumerateAttribute(key, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            guard let value else { return }
            for line in textLineFragments {
                let piece = NSIntersectionRange(line.characterRange, range)
                guard piece.length > 0 else { continue }
                let minX = line.locationForCharacter(at: piece.location).x
                var maxX = line.locationForCharacter(at: NSMaxRange(piece)).x
                if maxX <= minX { maxX = line.typographicBounds.width }
                body(value, line, minX, maxX)
            }
        }
    }

    private func drawInlineBoxes(at point: CGPoint, in context: CGContext) {
        let lift = decoration?.lift ?? 0
        forRuns(of: QuoinAttribute.inlineBox) { value, line, minX, maxX in
            guard let box = value as? InlineBox else { return }
            let bounds = line.typographicBounds
            let baseline = point.y + bounds.minY + line.glyphOrigin.y - lift
            let top = baseline - box.font.ascender - box.paddingY
            let rect = CGRect(
                x: point.x + bounds.minX + minX - box.paddingX, y: top,
                width: maxX - minX + box.paddingX,
                height: box.font.ascender - box.font.descender + 2 * box.paddingY)
            box.color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: box.radius, yRadius: box.radius).fill()
        }
    }

    /// Two spaces that break a line show as `··` while their block is active.
    private func drawHardBreakMarks(at point: CGPoint, in context: CGContext) {
        let lift = decoration?.lift ?? 0
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        forRuns(of: QuoinAttribute.hardBreakMarks) { value, line, minX, _ in
            guard let text = value as? NSAttributedString, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            else { return }
            let bounds = line.typographicBounds
            let baseline = point.y + bounds.minY + line.glyphOrigin.y - lift
            text.draw(at: CGPoint(x: point.x + bounds.minX + minX, y: baseline - font.ascender))
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// The rounded tint behind inline code, highlights and image badges.
final class InlineBox: NSObject {
    let color: NSColor
    let font: NSFont
    let paddingX, paddingY, radius: CGFloat

    init(color: NSColor, font: NSFont, paddingX: CGFloat, paddingY: CGFloat, radius: CGFloat) {
        self.color = color
        self.font = font
        self.paddingX = paddingX
        self.paddingY = paddingY
        self.radius = radius
        super.init()
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? InlineBox else { return false }
        return color == other.color && font == other.font && paddingX == other.paddingX
            && paddingY == other.paddingY && radius == other.radius
    }

    override var hash: Int { color.hash }
}

/// Gives every paragraph a decorated fragment.
final class FragmentProvider: NSObject, NSTextLayoutManagerDelegate {
    /// Focus mode: decorations outside this range are drawn in `dimColor`.
    var focusRange: NSRange?
    var dimColor: NSColor?

    func isDimmed(_ fragment: NSTextLayoutFragment) -> Bool {
        guard let focusRange, let content = fragment.textLayoutManager?.textContentManager,
              let element = fragment.textElement?.elementRange else { return false }
        let start = content.offset(from: content.documentRange.location, to: element.location)
        let end = content.offset(from: content.documentRange.location, to: element.endLocation)
        return end <= focusRange.location || start >= NSMaxRange(focusRange)
    }

    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager,
        textLayoutFragmentFor location: any NSTextLocation,
        in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        guard let paragraph = textElement as? NSTextParagraph else {
            return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
        }
        return DecoratedFragment(paragraph: paragraph, provider: self)
    }
}
