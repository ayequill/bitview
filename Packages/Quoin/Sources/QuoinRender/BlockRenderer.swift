import AppKit
import MDViewerKit
import QuoinCore

/// One paragraph of a rendered block, before the paragraphs are joined.
struct Line {
    var text: NSMutableAttributedString
    var paragraph: NSMutableParagraphStyle
    var decoration: LineDecoration
    var font: NSFont
    /// Source text, which must not gain or lose a character.
    var isSource = false
}

/// Where a block sits: how far in, inside which quotes, in what colour.
struct BlockContext {
    var indent: CGFloat = 0
    var bars: [LineDecoration.Bar] = []
    /// Quote nesting.
    var depth = 0
    var color: NSColor?
    var role: TextRole = .body
    /// Bytes from the block's start to the start of the unit being rendered,
    /// which task marker ranges are measured from.
    var unitOffset = 0
}

extension AttributedRenderer {

    // MARK: - Paragraph building

    func paragraphStyle(
        lineHeight: CGFloat, indent: CGFloat = 0, hang: CGFloat = 0
    ) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.headIndent = theme.gutter + indent
        style.firstLineHeadIndent = max(0, theme.gutter + indent - hang)
        style.tailIndent = -theme.gutter
        style.minimumLineHeight = lineHeight
        style.lineBreakStrategy = []
        style.tabStops = []
        return style
    }

    /// How far glyphs are lifted to sit in the middle of their line.
    func lift(_ font: NSFont, lineHeight: CGFloat) -> CGFloat {
        max(0, ((lineHeight - font.naturalLineHeight) / 2).rounded(.down))
    }

    func line(
        _ text: NSMutableAttributedString, style: TextStyle, lineHeight: CGFloat? = nil,
        context: BlockContext = BlockContext(), hang: CGFloat = 0
    ) -> Line {
        let height = lineHeight ?? style.lineHeight
        let decoration = LineDecoration(gutter: theme.gutter)
        decoration.lift = lift(style.font, lineHeight: height)
        decoration.bars = context.bars
        return Line(
            text: text, paragraph: paragraphStyle(lineHeight: height, indent: context.indent, hang: hang),
            decoration: decoration, font: style.font)
    }

    /// Joins paragraphs, each carrying its own style and decoration.
    func join(_ lines: [Line]) -> NSMutableAttributedString {
        let output = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            if line.text.length == 0, !line.isSource {
                line.text.append(NSAttributedString(string: "\u{200B}", attributes: [.font: line.font]))
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .paragraphStyle: line.paragraph, QuoinAttribute.lineDecoration: line.decoration,
            ]
            line.text.addAttributes(attributes, range: NSRange(location: 0, length: line.text.length))
            output.append(line.text)
            if index < lines.count - 1 {
                output.append(NSAttributedString(
                    string: "\n", attributes: attributes.merging([.font: line.font]) { a, _ in a }))
            }
        }
        return output
    }

    /// Adds the space between a paragraph and the next one of the same block.
    func addSpace(_ space: CGFloat, below lines: inout [Line], depth: Int) {
        guard let last = lines.indices.last else { return }
        lines[last].decoration.spaceBelow = max(lines[last].decoration.spaceBelow, space)
        lines[last].decoration.bottomDepth = depth
    }

    // MARK: - Blocks

    func blockFragment(
        _ block: Block, at index: Int, in document: QuoinDocument, activeUnit: ActiveUnit?,
        preview: inout HeldPreview?
    ) -> Fragment {
        var context = BlockContext()
        if case .list(let items, let ordered, let start) = block.kind {
            var state = ListState(
                block: block, units: document.units(inBlock: index), active: activeUnit, document: document)
            var lines: [Line] = []
            list(items, ordered: ordered, start: start, path: [], depth: 0, context: context,
                 state: &state, into: &lines, preview: &preview)
            let text = join(lines)
            var fragment = Fragment(text: text)
            text.enumerateAttribute(
                QuoinAttribute.editableSource, in: NSRange(location: 0, length: text.length)
            ) { value, range, _ in
                guard value != nil else { return }
                fragment.editable = fragment.editable.map { NSUnionRange($0, range) } ?? range
            }
            fragment.isPending = state.isPending
            return fragment
        }
        if let activeUnit, let source = document.source.substring(in: activeUnit.range) {
            let text = activeSource(source, unit: activeUnit, block: block, preview: &preview)
            return Fragment(text: text, editable: NSRange(location: 0, length: text.length))
        }
        var isPending = false
        if case .blockQuote = block.kind {
            context.unitOffset = document.units(inBlock: index).first.map { $0.range.offset - block.range.offset } ?? 0
        }
        let lines = lines(for: block.kind, context: context, isPending: &isPending)
        return Fragment(text: join(lines), isPending: isPending)
    }

    func lines(for kind: BlockKind, context: BlockContext, isPending: inout Bool) -> [Line] {
        switch kind {
        case .heading(let level, let inlines, _):
            let style = theme[ResolvedTheme.headingRole(level)]
            let text = render(inlines, InlineStyle(style: style, color: context.color ?? style.color))
            return [line(text, style: style, context: context)]
        case .paragraph(let inlines):
            if let image = Self.loneImage(inlines) {
                return [imageLine(source: image.source, alt: image.alt, context: context, isPending: &isPending)]
            }
            let style = theme[context.role]
            let text = render(inlines, InlineStyle(style: style, color: context.color ?? style.color))
            return [line(text, style: style, context: context)]
        case .codeBlock(let language, let code):
            return codeLines(language: language, code: code, context: context)
        case .frontMatter(let yaml):
            return codeBox(plainLines(yaml, color: theme[.frontMatter].color), label: "Front matter", context: context)
        case .htmlBlock(let html):
            return codeBox(plainLines(html, color: theme[.syntaxPlain]), label: "HTML", context: context)
        case .diagram(let source, let format):
            return diagramLines(source: source, format: format, context: context)
        case .mathBlock(let latex):
            return mathLines(latex: latex, context: context)
        case .table(let header, let rows, let alignments):
            return tableLines(header: header, rows: rows, alignments: alignments, context: context)
        case .list(let items, let ordered, let start):
            var state = ListState()
            var lines: [Line] = []
            var preview: HeldPreview?
            list(items, ordered: ordered, start: start, path: [], depth: 0, context: context,
                 state: &state, into: &lines, preview: &preview)
            isPending = isPending || state.isPending
            return lines
        case .blockQuote(let children):
            var inner = quoteContext(context, color: theme[.quoteRule])
            inner.color = theme[.quote].color
            inner.role = .quote
            return childLines(children, context: inner, isPending: &isPending)
        case .callout(let kind, let children):
            let color = theme[Self.alertColor(kind)]
            var inner = quoteContext(context, color: color)
            inner.color = theme[.text]
            inner.role = .quote
            var lines = [alertLabel(kind, color: color, context: inner)]
            lines += childLines(children, context: inner, isPending: &isPending)
            return lines
        case .thematicBreak:
            let style = theme[.body]
            let rule = line(NSMutableAttributedString(string: "\u{200B}", attributes: [.font: style.font]),
                            style: style, lineHeight: theme.blocks.rule.boxHeight, context: context)
            rule.decoration.marks.append(.rule(
                x: context.indent, width: nil, y: (theme.blocks.rule.boxHeight / 2).rounded(.down),
                fromBottom: false, thickness: theme.blocks.rule.lineWidth, color: theme[.rule]))
            return [rule]
        }
    }

    private func childLines(_ children: [Block], context: BlockContext, isPending: inout Bool) -> [Line] {
        var output: [Line] = []
        var previousSpace: CGFloat = 0
        for child in children {
            let space = childSpacing(child.kind, context: context)
            if !output.isEmpty {
                addSpace(max(previousSpace, space.before), below: &output, depth: context.depth)
            }
            output += lines(for: child.kind, context: context, isPending: &isPending)
            previousSpace = space.after
        }
        return output
    }

    private func childSpacing(_ kind: BlockKind, context: BlockContext) -> (before: CGFloat, after: CGFloat) {
        switch kind {
        case .heading(let level, _, _):
            let style = theme[ResolvedTheme.headingRole(level)]
            return (style.spaceBefore, style.spaceAfter)
        case .codeBlock, .htmlBlock, .frontMatter:
            return (theme.blocks.codeBlock.spaceBefore, theme.blocks.codeBlock.spaceAfter)
        case .list:
            return (0, theme.blocks.list.spaceAfterList)
        default:
            return (theme[context.role].spaceBefore, theme[context.role].spaceAfter)
        }
    }

    // MARK: - Quotes and alerts

    private func quoteContext(_ context: BlockContext, color: NSColor) -> BlockContext {
        var inner = context
        inner.depth += 1
        inner.bars.append(LineDecoration.Bar(
            x: context.indent + theme.blocks.quote.ruleOffset, width: theme.blocks.quote.ruleWidth,
            color: color, depth: inner.depth))
        inner.indent += theme.blocks.quote.textIndent
        return inner
    }

    static func alertColor(_ kind: CalloutKind) -> ColorRole {
        switch kind {
        case .note: .alertNote
        case .tip: .alertTip
        case .important: .alertImportant
        case .warning: .alertWarning
        case .caution, .danger: .alertCaution
        }
    }

    private func alertLabel(_ kind: CalloutKind, color: NSColor, context: BlockContext) -> Line {
        let style = theme[.alertLabel]
        let symbol: String
        let title: String
        switch kind {
        case .note: (symbol, title) = ("info.circle", "Note")
        case .tip: (symbol, title) = ("lightbulb", "Tip")
        case .important: (symbol, title) = ("exclamationmark.bubble", "Important")
        case .warning: (symbol, title) = ("exclamationmark.triangle", "Warning")
        case .caution, .danger: (symbol, title) = ("exclamationmark.octagon", "Caution")
        }
        let text = NSMutableAttributedString()
        if let icon = NSImage.symbol(symbol, size: theme.blocks.alert.iconSize * 0.85, color: color) {
            let attachment = NSTextAttachment()
            attachment.image = icon
            attachment.bounds = CGRect(
                x: 0, y: ((style.font.capHeight - icon.size.height) / 2).rounded(),
                width: icon.size.width, height: icon.size.height)
            text.append(NSAttributedString(attachment: attachment))
            text.addAttribute(.font, value: style.font, range: NSRange(location: 0, length: text.length))
            // A space widened to the gap the tokens give.
            text.append(NSAttributedString(string: " ", attributes: [
                .font: style.font, .kern: theme.blocks.alert.iconGap - style.font.width(of: " "),
            ]))
        }
        text.append(NSAttributedString(string: title, attributes: [.font: style.font, .foregroundColor: color]))
        let label = line(text, style: style, context: context)
        label.decoration.spaceBelow = theme.blocks.alert.labelSpaceAfter
        return label
    }

    // MARK: - Lists

    struct ListState {
        var block: Block?
        /// The list's units by item path, in source order.
        var units: [[Int]: [ActiveUnit]] = [:]
        var active: ActiveUnit?
        var document: QuoinDocument?
        var isLoose = false
        var isPending = false

        init() {}

        init(block: Block, units: [ActiveUnit], active: ActiveUnit?, document: QuoinDocument) {
            self.block = block
            for unit in units { self.units[unit.itemPath, default: []].append(unit) }
            self.active = active
            self.document = document
            isLoose = Self.isLoose(document.source.substring(in: block.range) ?? "")
        }

        /// A list with a blank line before one of its items.
        static func isLoose(_ source: String) -> Bool {
            var blank = false
            for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
                let body = line.drop { $0 == " " || $0 == "\t" }
                if body.isEmpty || body == "\r" { blank = true; continue }
                if blank, let first = body.first {
                    if "-*+".contains(first), body.dropFirst().first == " " { return true }
                    let digits = body.prefix(while: \.isNumber)
                    if !digits.isEmpty, let end = body.dropFirst(digits.count).first, ".)".contains(end) {
                        return true
                    }
                }
                blank = false
            }
            return false
        }
    }

    func list(
        _ items: [ListItem], ordered: Bool, start: Int, path: [Int], depth: Int, context: BlockContext,
        state: inout ListState, into output: inout [Line], preview: inout HeldPreview?
    ) {
        let metrics = theme.blocks.list
        let textX = context.indent + metrics.textIndent
        let space = state.isLoose ? metrics.looseItemSpace : theme[.list].spaceAfter

        for (position, item) in items.enumerated() {
            let itemPath = path + [position]
            let units = state.units[itemPath] ?? []
            var itemContext = context
            if let unit = units.first, let block = state.block {
                itemContext.unitOffset = unit.range.offset - block.range.offset
            }
            // The item's own text comes before its nested list, and any more of
            // it after: each part is its own unit.
            var part = 0
            var blocks = item.blocks[...]
            repeat {
                let ownCount = blocks.prefix { if case .list = $0.kind { false } else { true } }.count
                let own = blocks.prefix(ownCount)
                blocks = blocks.dropFirst(ownCount)
                let unit = part < units.count ? units[part] : nil

                if let unit, unit == state.active, let source = state.document?.source.substring(in: unit.range) {
                    if !output.isEmpty { addSpace(space, below: &output, depth: context.depth) }
                    output += sourceLines(source, unit: unit, listDepth: depth, context: context,
                                          looseSpace: space)
                } else if part == 0 || !own.isEmpty {
                    if !output.isEmpty { addSpace(space, below: &output, depth: context.depth) }
                    itemLines(item, own: own, hasMarker: part == 0, ordinal: ordered ? start + position : nil,
                              depth: depth, context: itemContext, space: space, state: &state, into: &output)
                }
                part += 1

                if let next = blocks.first, case .list(let nested, let nestedOrdered, let nestedStart) = next.kind {
                    var inner = context
                    inner.indent = textX
                    list(nested, ordered: nestedOrdered, start: nestedStart, path: itemPath, depth: depth + 1,
                         context: inner, state: &state, into: &output, preview: &preview)
                    blocks = blocks.dropFirst()
                }
            } while !blocks.isEmpty
        }
    }

    /// An item's marker and its own blocks, without nested lists.
    private func itemLines(
        _ item: ListItem, own: ArraySlice<Block>, hasMarker: Bool, ordinal: Int?, depth: Int,
        context: BlockContext, space: CGFloat, state: inout ListState, into output: inout [Line]
    ) {
        let style = theme[.list]
        let metrics = theme.blocks.list
        let textX = context.indent + metrics.textIndent
        let done = item.task == .checked
        let color = done ? theme[theme.blocks.checkbox.checkedTextColor] : (context.color ?? style.color)
        var textContext = context
        textContext.indent = textX
        textContext.color = color
        textContext.role = .list

        var rest = own
        var first = NSMutableAttributedString()
        if let block = own.first, case .paragraph(let inlines) = block.kind {
            first = render(inlines, InlineStyle(style: style, color: color))
            rest = own.dropFirst()
        }
        guard hasMarker else {
            if first.length > 0 { output.append(line(first, style: style, context: textContext)) }
            appendChildren(rest, context: textContext, space: space, state: &state, into: &output)
            return
        }

        let checkbox = theme.blocks.checkbox
        var hang = metrics.textIndent
        var tabs = [NSTextTab(textAlignment: .left, location: theme.gutter + textX)]
        let marker: NSMutableAttributedString
        var mark: LineDecoration.Mark?
        if let task = item.task {
            var attributes: [NSAttributedString.Key: Any] = [.font: style.font, .foregroundColor: NSColor.clear]
            if let range = item.taskMarkerRange {
                attributes[.link] = QuoinLink.taskURL
                attributes[QuoinAttribute.taskMarkerOffset] = NSNumber(value: context.unitOffset + range.offset)
                attributes[.toolTip] = task == .checked ? "Finished task" : "Open task"
            }
            // Two characters, so the whole 28 pt before the text takes the click.
            marker = NSMutableAttributedString(string: "\u{00A0}\t", attributes: attributes)
            mark = .checkbox(
                checked: task == .checked, x: textX - checkbox.textGap - checkbox.size,
                y: ((style.lineHeight - checkbox.size) / 2).rounded(.down), size: checkbox.size,
                radius: checkbox.cornerRadius, border: theme[.checkboxBorder], borderWidth: checkbox.borderWidth,
                fill: theme[.checkboxFill], tick: theme[.checkboxTick], tickWidth: checkbox.tickWidth)
        } else if let ordinal {
            let number = "\(ordinal)."
            let right = textX - (7 * theme.scale).rounded()
            hang = max(hang, textX - right + ceil(theme.listNumberFont.width(of: number)) + 1)
            tabs.insert(NSTextTab(textAlignment: .right, location: theme.gutter + right), at: 0)
            marker = NSMutableAttributedString(string: "\t\(number)\t", attributes: [
                .font: theme.listNumberFont, .foregroundColor: theme[metrics.numberColor],
            ])
        } else {
            // No glyph with ink: dimming recolours text, and would show one.
            marker = NSMutableAttributedString(string: "\u{00A0}\t", attributes: [
                .font: style.font, .foregroundColor: NSColor.clear,
            ])
            let styles = metrics.nestedBulletStyle
            mark = .bullet(
                styles[depth % styles.count], x: textX - metrics.markerGap - metrics.bulletDiameter,
                y: ((style.lineHeight - metrics.bulletDiameter) / 2).rounded(.down),
                diameter: metrics.bulletDiameter, color: theme[metrics.bulletColor])
        }
        marker.append(first)
        var itemLine = line(marker, style: style, context: textContext, hang: hang)
        itemLine.paragraph.tabStops = tabs
        if let mark { itemLine.decoration.marks.append(mark) }
        output.append(itemLine)
        appendChildren(rest, context: textContext, space: space, state: &state, into: &output)
    }

    private func appendChildren(
        _ blocks: ArraySlice<Block>, context: BlockContext, space: CGFloat, state: inout ListState,
        into output: inout [Line]
    ) {
        for block in blocks {
            addSpace(space, below: &output, depth: context.depth)
            output += lines(for: block.kind, context: context, isPending: &state.isPending)
        }
    }

    // MARK: - Footnotes

    func footnotesFragment(_ document: QuoinDocument, activeUnit: ActiveUnit?) -> Fragment {
        let style = theme[.footnote]
        let rule = line(NSMutableAttributedString(string: "\u{200B}", attributes: [.font: style.font]),
                        style: style, lineHeight: theme.blocks.rule.boxHeight)
        rule.decoration.marks.append(.rule(
            x: 0, width: theme.blocks.footnote.separatorWidth, y: 0, fromBottom: false,
            thickness: theme.blocks.rule.lineWidth, color: theme[.rule]))
        var lines = [rule]
        var isPending = false
        var activeID: String?
        if let activeUnit, case .footnote(let id) = activeUnit.kind { activeID = id }

        for footnote in document.footnotes {
            let first = lines.count
            if footnote.id == activeID, let activeUnit,
               let source = document.source.substring(in: activeUnit.range) {
                lines += sourceLines(source, unit: activeUnit, listDepth: 0, context: BlockContext(), looseSpace: 0)
            } else {
                var context = BlockContext()
                context.role = .footnote
                var body: [Line] = []
                for block in footnote.blocks {
                    body += self.lines(for: block.kind, context: context, isPending: &isPending)
                }
                let number = NSMutableAttributedString(string: "\(footnote.index). ", attributes: [
                    .font: style.font.tabularFigures, .foregroundColor: theme[.textSecondary],
                ])
                if body.isEmpty { body = [line(NSMutableAttributedString(), style: style)] }
                number.append(body[0].text)
                body[0].text = number
                lines += body
            }
            let range = first..<lines.count
            for index in range {
                lines[index].text.addAttribute(
                    QuoinAttribute.footnoteDefinitionID, value: footnote.id,
                    range: NSRange(location: 0, length: lines[index].text.length))
            }
            addSpace(style.spaceAfter, below: &lines, depth: 0)
        }
        let text = join(lines)
        text.addAttribute(QuoinAttribute.theme, value: stamp, range: NSRange(location: 0, length: text.length))
        var fragment = Fragment(text: text, isPending: isPending)
        text.enumerateAttribute(
            QuoinAttribute.editableSource, in: NSRange(location: 0, length: text.length)
        ) { value, range, _ in
            guard value != nil else { return }
            fragment.editable = fragment.editable.map { NSUnionRange($0, range) } ?? range
        }
        return fragment
    }
}
