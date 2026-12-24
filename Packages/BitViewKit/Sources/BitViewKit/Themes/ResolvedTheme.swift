import AppKit

/// A theme resolved for one appearance, text size and contrast setting.
/// Immutable: every colour and font is made once, so reading it costs nothing.
public final class ResolvedTheme: Sendable, Equatable {
    public let id: String
    public let name: String
    public let appearance: Appearance
    public let textSize: Int
    public let increasedContrast: Bool
    public let colors: Palette
    /// Widest the text column gets. See also `page.gutterMin`.
    public let columnWidth: CGFloat
    /// Page metrics; `gutterMin` follows the text size.
    public let page: PageTokens
    /// Block metrics, scaled to the text size.
    public let blocks: BlockTokens
    /// List numbers: the list font with tabular figures.
    nonisolated(unsafe) public let listNumberFont: NSFont
    /// Function names in code blocks, at weight 600.
    nonisolated(unsafe) public let syntaxFunctionFont: NSFont

    private let styles: [TextStyle]

    public subscript(role: TextRole) -> TextStyle { styles[role.rawValue] }

    public subscript(role: ColorRole) -> NSColor { colors[role] }

    // Tokens that do not depend on the theme or the text size.
    public var focusMode: FocusModeTokens { DesignTokens.shared.focusMode }
    public var typewriterMode: TypewriterModeTokens { DesignTokens.shared.typewriterMode }
    public var window: WindowTokens { DesignTokens.shared.window }
    public var motion: MotionTokens { DesignTokens.shared.motion }
    public var quickLook: QuickLookTokens { DesignTokens.shared.quickLook }
    public var pdf: PDFTokens { DesignTokens.shared.pdf }
    public var html: HTMLTokens { DesignTokens.shared.html }

    init(_ theme: Theme, _ appearance: Appearance, _ textSize: Int, _ increasedContrast: Bool) {
        let tokens = DesignTokens.shared
        let scale = TextScale(factor: CGFloat(textSize) / CGFloat(tokens.textSize.default))
        let colors = theme.palette(appearance, increasedContrast: increasedContrast)
        let strongWeight = theme.typography[TextRole.strong.rawValue].weight
        let markWeight = tokens.blocks.marks.inlineMarkWeight

        let styles = TextRole.allCases.map { role in
            let style = theme.typography[role.rawValue]
            let source = theme.sources[role.rawValue]
            let size = scale.size(style.size)
            let boldWeight = max(style.weight, strongWeight)
            let colorRole = style.color ?? (role.isHeading ? .heading : .text)
            return TextStyle(
                font: source.font(size: size, weight: style.weight, italic: style.italic),
                markFont: source.font(size: size, weight: markWeight, italic: false),
                boldFont: source.font(size: size, weight: boldWeight, italic: style.italic),
                italicFont: source.font(size: size, weight: style.weight, italic: true),
                boldItalicFont: source.font(size: size, weight: boldWeight, italic: true),
                size: size,
                weight: style.weight,
                lineHeight: scale.space(style.lineHeight),
                letterSpacing: style.letterSpacing * scale.factor,
                spaceBefore: scale.space(style.spaceBefore),
                spaceAfter: scale.space(style.spaceAfter),
                isItalic: style.italic,
                colorRole: colorRole,
                color: colors[colorRole])
        }

        var page = tokens.page
        page.gutterMin = scale.space(theme.gutter ?? page.gutterMin)

        id = theme.id
        name = theme.name
        self.appearance = appearance
        self.textSize = textSize
        self.increasedContrast = increasedContrast
        self.colors = colors
        columnWidth = scale.size(theme.columnWidth)
        self.page = page
        blocks = tokens.blocks.scaled(by: scale)
        self.styles = styles
        listNumberFont = styles[TextRole.list.rawValue].font.withTabularFigures
        syntaxFunctionFont = theme.sources[TextRole.codeBlock.rawValue]
            .font(size: styles[TextRole.codeBlock.rawValue].size, weight: 600, italic: false)
    }

    public static func == (lhs: ResolvedTheme, rhs: ResolvedTheme) -> Bool {
        lhs === rhs
            || (lhs.id == rhs.id && lhs.name == rhs.name && lhs.appearance == rhs.appearance
                && lhs.textSize == rhs.textSize && lhs.increasedContrast == rhs.increasedContrast
                && lhs.columnWidth == rhs.columnWidth && lhs.colors == rhs.colors && lhs.styles == rhs.styles)
    }
}

/// `textSize.rule`: line heights and spaces round to whole points, sizes to half points.
/// The default size is left exactly as the tokens give it.
struct TextScale {
    let factor: CGFloat

    func size(_ value: CGFloat) -> CGFloat {
        factor == 1 ? value : (value * factor * 2).rounded() / 2
    }

    func space(_ value: CGFloat) -> CGFloat {
        factor == 1 ? value : (value * factor).rounded()
    }
}

extension BlockTokens {
    /// Lengths scale; weights, column counts, durations and flags do not.
    func scaled(by scale: TextScale) -> BlockTokens {
        guard scale.factor != 1 else { return self }
        var b = self
        func size(_ paths: WritableKeyPath<BlockTokens, CGFloat>...) {
            for path in paths { b[keyPath: path] = scale.size(b[keyPath: path]) }
        }
        func space(_ paths: WritableKeyPath<BlockTokens, CGFloat>...) {
            for path in paths { b[keyPath: path] = scale.space(b[keyPath: path]) }
        }

        space(\.firstBlockSpaceBefore, \.adjacentHeadingSpaceBefore)
        space(\.list.textIndent, \.list.nestedIndent, \.list.markerGap, \.list.looseItemSpace, \.list.spaceAfterList)
        size(\.list.bulletDiameter)
        size(\.checkbox.size, \.checkbox.cornerRadius, \.checkbox.borderWidth, \.checkbox.tickWidth, \.checkbox.hitArea)
        space(\.checkbox.textGap)
        size(\.quote.ruleWidth)
        space(\.quote.textIndent, \.quote.ruleOffset, \.quote.nestedIndent)
        size(\.alert.ruleWidth, \.alert.iconSize)
        space(\.alert.textIndent, \.alert.iconGap, \.alert.labelSpaceAfter)
        size(\.inlineCode.paddingY, \.inlineCode.cornerRadius)
        space(\.inlineCode.paddingX)
        space(\.codeBlock.outset, \.codeBlock.paddingX, \.codeBlock.paddingTop, \.codeBlock.paddingBottom)
        space(\.codeBlock.fenceRowHeight, \.codeBlock.spaceBefore, \.codeBlock.spaceAfter)
        size(\.codeBlock.cornerRadius, \.codeBlock.borderWidth, \.codeBlock.copyButtonSize)
        space(\.table.cellPaddingY, \.table.columnGap, \.table.rawLineHeightMin, \.table.spaceBefore, \.table.spaceAfter)
        size(\.table.headerRuleWidth, \.table.rowRuleWidth, \.table.minColumnWidth, \.table.maxColumnWidth, \.table.wideWidth)
        size(\.rule.lineWidth)
        space(\.rule.boxHeight, \.rule.spaceBefore, \.rule.spaceAfter)
        size(\.image.cornerRadius, \.image.maxHeight)
        space(\.image.spaceBefore, \.image.spaceAfter, \.image.sourceRowHeight, \.image.sourceGap)
        size(\.imagePlaceholder.height, \.imagePlaceholder.cornerRadius, \.imagePlaceholder.borderWidth)
        size(\.imagePlaceholder.iconSize)
        space(\.imagePlaceholder.paddingX, \.imagePlaceholder.iconGap, \.imagePlaceholder.buttonGap)
        b.imagePlaceholder.borderDash = b.imagePlaceholder.borderDash.map(scale.size)
        size(\.math.minHeight)
        space(\.math.spaceBefore, \.math.spaceAfter, \.math.sourceGap)
        size(\.diagram.maxHeight, \.diagram.nodeCornerRadius, \.diagram.nodeStrokeWidth, \.diagram.edgeWidth)
        size(\.diagram.arrowSize)
        space(\.diagram.nodePaddingX, \.diagram.nodePaddingY, \.diagram.nodeGapX, \.diagram.nodeGapY)
        space(\.diagram.spaceBefore, \.diagram.spaceAfter, \.diagram.sourceGap)
        size(\.footnote.separatorWidth)
        space(\.footnote.spaceBefore)

        // Click areas stay large enough at small text (spec, Accessibility).
        b.checkbox.hitArea = max(b.checkbox.hitArea, 28)
        b.codeBlock.copyButtonSize = max(b.codeBlock.copyButtonSize, 24)
        return b
    }
}
