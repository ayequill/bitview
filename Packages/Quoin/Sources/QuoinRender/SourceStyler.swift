import AppKit
import BitViewKit
import QuoinCore

/// The active unit: its Markdown, character for character, with every mark
/// shown, leading marks hung left of the text, and text styled as it renders.
extension AttributedRenderer {

    /// The source of a top-level block that is not a list.
    func activeSource(
        _ source: String, unit: ActiveUnit, block: Block, preview: inout HeldPreview?
    ) -> NSMutableAttributedString {
        let lines: [Line]
        switch block.kind {
        case .codeBlock(let language, _):
            lines = codeSourceLines(source, language: language ?? "")
        case .htmlBlock:
            let texts = plainLines(source, color: theme[.syntaxPlain])
            lines = codeSourceBox(texts, fences: (false, false), label: "HTML")
        case .frontMatter:
            var texts = Self.splitLines(styledSource(source, style: theme[.codeBlock], color: theme[.frontMatter].color))
            let closed = texts.count > 1 && texts.last?.string.hasPrefix("---") == true
            if let first = texts.first { markWhole(first, style: theme[.codeBlock]) }
            if closed { markWhole(texts[texts.count - 1], style: theme[.codeBlock]) }
            if texts.isEmpty { texts = [NSMutableAttributedString()] }
            lines = codeSourceBox(texts, fences: (true, closed), label: nil)
        case .diagram(let diagram, let format):
            guard Self.diagramType(source: diagram, format: format).isSupported else {
                lines = codeSourceLines(source, language: "")
                break
            }
            var objectLines = objectSourceLines(source) { line, index, count in
                (index == 0 || index == count - 1) && Self.isFence(line)
            }
            attachPicture(
                to: &objectLines, origin: unit.range.offset, preview: &preview, gap: theme.blocks.diagram.sourceGap,
                minHeight: 0, make: { diagramPicture(diagram) },
                failure: { "Can’t read this diagram: the source is incomplete or has a mistake" })
            lines = objectLines
        case .mathBlock(let latex):
            var objectLines = objectSourceLines(source) { line, _, _ in
                line.trimmingCharacters(in: .whitespaces) == "$$" || Self.isFence(line)
            }
            // `$$x$$` on one line marks its own delimiters.
            for line in objectLines where line.text.string.hasPrefix("$$") && line.text.length > 2 {
                markRange(line.text, NSRange(location: 0, length: 2), font: theme[.objectSource].markFont)
                if line.text.string.hasSuffix("$$"), line.text.length >= 4 {
                    markRange(line.text, NSRange(location: line.text.length - 2, length: 2),
                              font: theme[.objectSource].markFont)
                }
            }
            attachPicture(
                to: &objectLines, origin: unit.range.offset, preview: &preview, gap: theme.blocks.math.sourceGap,
                minHeight: theme.blocks.math.minHeight, make: { formulaPicture(latex) },
                failure: {
                    let reason = EngineLimits.drawsFormula(latex)
                        ? MathParser.diagnostics(for: latex).first?.message ?? "the formula is incomplete"
                        : "it is too long"
                    return "Can’t read this formula: \(reason)"
                })
            lines = objectLines
        case .paragraph(let inlines) where Self.loneImage(inlines) != nil:
            lines = imageSourceLines(source, image: Self.loneImage(inlines)!)
        case .table(let header, let rows, let alignments):
            lines = tableSourceLines(source, header: header, rows: rows, alignments: alignments)
        case .thematicBreak:
            let text = styledSource(source, style: theme[.body], color: theme[.mark])
            lines = Self.splitLines(text).map {
                sourceLine($0, style: theme[.body], lineHeight: theme.blocks.rule.boxHeight)
            }
        default:
            lines = sourceLines(source, unit: unit, listDepth: 0, context: BlockContext(), looseSpace: 0)
        }
        let text = join(lines)
        text.addAttribute(QuoinAttribute.editableSource, value: NSNumber(value: true),
                          range: NSRange(location: 0, length: text.length))
        return text
    }

    /// Prose source: headings, paragraphs, list items, quotes, alerts and
    /// footnotes.
    func sourceLines(
        _ source: String, unit: ActiveUnit, listDepth: Int, context: BlockContext, looseSpace: CGFloat
    ) -> [Line] {
        var style = theme[.body]
        var color: NSColor = style.color
        var alert: NSColor?
        switch unit.kind {
        case .heading(let level):
            style = theme[ResolvedTheme.headingRole(level)]
            color = style.color
        case .listItem(_, _, let task):
            style = theme[.list]
            color = task == .checked ? theme[theme.blocks.checkbox.checkedTextColor] : (context.color ?? style.color)
        case .quote:
            style = theme[.quote]
            color = style.color
        case .callout(let kind):
            style = theme[.quote]
            color = theme[.text]
            alert = theme[Self.alertColor(kind)]
        case .footnote:
            style = theme[.footnote]
            color = style.color
        default:
            break
        }

        let text = styledSource(source, style: style, color: color)
        let string = text.string as NSString
        var prefixes: [SourcePrefix] = []
        var masked: [NSRange] = []
        var location = 0
        while true {
            let newline = string.range(of: "\n", range: NSRange(location: location, length: string.length - location))
            let end = newline.location == NSNotFound ? string.length : newline.location
            let line = NSRange(location: location, length: end - location)
            let prefix = SourcePrefix(string, line: line, kind: unit.kind, isFirst: prefixes.isEmpty)
            prefixes.append(prefix)
            masked.append(NSRange(location: line.location, length: prefix.length))
            if prefix.isRule { masked.append(line) }
            if let label = prefix.label {
                masked.append(NSRange(location: line.location + label.location, length: label.length))
            }
            guard newline.location != NSNotFound else { break }
            location = newline.location + 1
        }
        InlineMarks(string as String, masked: masked).apply(to: text, style: style, renderer: self)
        text.addAttribute(QuoinAttribute.editableSource, value: NSNumber(value: true),
                          range: NSRange(location: 0, length: text.length))

        return Self.splitLines(text).enumerated().map { index, lineText in
            let prefix = prefixes[index]
            var textX = context.indent
            var lineContext = context
            var height = style.lineHeight
            var lineStyle = style

            switch unit.kind {
            case .listItem:
                textX += CGFloat(listDepth + 1) * theme.blocks.list.textIndent
                if lineText.length == 0 { height = looseSpace }
            case .quote, .callout:
                let depth = max(1, prefix.quoteDepth)
                for level in 0..<depth {
                    lineContext.bars.append(LineDecoration.Bar(
                        x: context.indent + CGFloat(level) * theme.blocks.quote.nestedIndent
                            + theme.blocks.quote.ruleOffset,
                        width: theme.blocks.quote.ruleWidth, color: alert ?? theme[.quoteRule], depth: level + 1))
                }
                lineContext.depth = depth
                textX += CGFloat(depth) * theme.blocks.quote.textIndent
                // A line that only continues the quote is the space between
                // its paragraphs.
                if prefix.length == lineText.length, index > 0 { height = theme[.quote].spaceAfter }
            default:
                break
            }
            lineContext.indent = textX

            let markFont = lineStyle.markFont
            if prefix.length > 0 {
                markRange(lineText, NSRange(location: 0, length: prefix.length), font: markFont)
            }
            if let label = prefix.label { markRange(lineText, label, font: markFont) }
            if prefix.isRule {
                // A setext underline, or a quoted rule: a row of marks.
                lineStyle = theme[.body]
                height = lineStyle.lineHeight
                markWhole(lineText, style: lineStyle)
            }
            // Nested markers stand exactly as far in as the text they nest under.
            if case .listItem = unit.kind, listDepth > 0, index == 0, prefix.spaces > 0 {
                let spaces = NSRange(location: 0, length: prefix.spaces)
                let natural = lineText.attributedSubstring(from: spaces).size().width
                let kern = (CGFloat(listDepth) * theme.blocks.list.nestedIndent - natural) / CGFloat(prefix.spaces)
                lineText.addAttribute(.kern, value: kern, range: spaces)
            }
            // A nested quote's outer marks each take one indent, so the inner
            // rules fall between the marks and not through them.
            if prefix.quoteDepth > 1 {
                let string = lineText.string as NSString
                let carets = (0..<prefix.length).filter { string.character(at: $0) == 0x3E }
                for (mark, next) in zip(carets, carets.dropFirst()) {
                    let pair = NSRange(location: mark, length: next - mark)
                    let natural = lineText.attributedSubstring(from: pair).size().width
                    lineText.addAttribute(.kern, value: theme.blocks.quote.nestedIndent - natural,
                                          range: NSRange(location: next - 1, length: 1))
                }
            }
            let hang = prefix.length == 0 ? 0 : lineText.attributedSubstring(
                from: NSRange(location: 0, length: prefix.length)).size().width
            let result = sourceLine(lineText, style: lineStyle, lineHeight: height, context: lineContext, hang: hang)
            // A line standing for a gap is no taller than the gap.
            if height < lineStyle.lineHeight { result.paragraph.maximumLineHeight = height }
            return result
        }
    }

    // MARK: - Building blocks

    private func sourceLine(
        _ text: NSMutableAttributedString, style: TextStyle, lineHeight: CGFloat? = nil,
        context: BlockContext = BlockContext(), hang: CGFloat = 0
    ) -> Line {
        var result = line(text, style: style, lineHeight: lineHeight, context: context, hang: hang)
        result.isSource = true
        return result
    }

    private func styledSource(_ source: String, style: TextStyle, color: NSColor) -> NSMutableAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [.font: style.font, .foregroundColor: color]
        if style.letterSpacing != 0 { attributes[.kern] = style.letterSpacing }
        return NSMutableAttributedString(string: source, attributes: attributes)
    }

    private func markRange(_ text: NSMutableAttributedString, _ range: NSRange, font: NSFont) {
        text.addAttributes([.font: font, .foregroundColor: theme[.mark]], range: range)
    }

    private func markWhole(_ text: NSMutableAttributedString, style: TextStyle) {
        markRange(text, NSRange(location: 0, length: text.length), font: style.markFont)
    }

    static func isFence(_ line: String) -> Bool {
        let trimmed = line.drop { $0 == " " }
        return trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
    }

    private func codeSourceLines(_ source: String, language: String) -> [Line] {
        var texts = Self.splitLines(styledSource(source, style: theme[.codeBlock], color: theme[.syntaxPlain]))
        let opens = texts.first.map { Self.isFence($0.string) } ?? false
        let closes = opens && texts.count > 1 && Self.isFence(texts[texts.count - 1].string)
        let bodyRange = (opens ? 1 : 0)..<(texts.count - (closes ? 1 : 0))
        if !bodyRange.isEmpty {
            let name = language.split(separator: " ").first.map(String.init) ?? ""
            let body = texts[bodyRange].map(\.string).joined(separator: "\n")
            let colored = Self.splitLines(highlighted(body, language: name))
            if colored.count == bodyRange.count { texts.replaceSubrange(bodyRange, with: colored) }
            if ["diff", "patch"].contains(name.lowercased()) {
                for text in texts[bodyRange] {
                    let role: ColorRole? = text.string.first == "+" ? .diffAdded
                        : text.string.first == "-" ? .diffRemoved : nil
                    if let role {
                        text.addAttribute(.foregroundColor, value: theme[role],
                                          range: NSRange(location: 0, length: text.length))
                    }
                }
            }
        }
        if opens { markWhole(texts[0], style: theme[.codeBlock]) }
        if closes { markWhole(texts[texts.count - 1], style: theme[.codeBlock]) }
        return codeSourceBox(texts, fences: (opens, closes), label: nil)
    }

    /// A code box around source. A missing fence leaves its row empty, so the
    /// box keeps its rendered height.
    private func codeSourceBox(
        _ texts: [NSMutableAttributedString], fences: (opening: Bool, closing: Bool), label: String?
    ) -> [Line] {
        let metrics = theme.blocks.codeBlock
        let lines = texts.enumerated().map { index, text in
            var line = codeLine(text, isFirst: index == 0, isLast: index == texts.count - 1,
                                context: BlockContext(), border: theme[.codeActiveBorder])
            line.isSource = true
            return line
        }
        lines.first?.decoration.top = metrics.paddingTop + (fences.opening ? 0 : metrics.fenceRowHeight)
        lines.last?.decoration.bottom = metrics.paddingBottom + (fences.closing ? 0 : metrics.fenceRowHeight)
        if let label {
            let style = theme[.codeLabel]
            let text = NSAttributedString(string: label, attributes: [.font: style.font, .foregroundColor: style.color])
            lines.first?.decoration.marks.append(.label(
                text, x: 0, y: (metrics.paddingTop + (metrics.fenceRowHeight - text.size().height) / 2).rounded()))
        }
        return lines
    }

    /// The source under a formula or diagram.
    private func objectSourceLines(
        _ source: String, isMark: (String, Int, Int) -> Bool
    ) -> [Line] {
        let style = theme[.objectSource]
        let texts = Self.splitLines(styledSource(source, style: style, color: theme[.text]))
        return texts.enumerated().map { index, text in
            if isMark(text.string, index, texts.count) { markWhole(text, style: style) }
            return sourceLine(text, style: style)
        }
    }

    /// Draws the rendered formula or diagram above its source, keeping the last
    /// good one while the source can't be read.
    private func attachPicture(
        to lines: inout [Line], origin: Int, preview: inout HeldPreview?, gap: CGFloat, minHeight: CGFloat,
        make: () -> (image: NSImage, size: CGSize)?, failure: () -> String
    ) {
        guard let first = lines.first, let last = lines.last else { return }
        let held = preview?.origin == origin ? preview : nil
        var picture = held.map { (image: $0.image, size: $0.size) }
        if held?.isDeferred != true {
            if let fresh = make() {
                picture = fresh
                preview = HeldPreview(isDeferred: preview?.isDeferred ?? false, origin: origin,
                                      image: fresh.image, size: fresh.size)
            } else {
                last.decoration.footer = NSAttributedString(string: failure(), attributes: [
                    .font: NSFont.systemFont(ofSize: (12 * theme.scale * 2).rounded() / 2),
                    .foregroundColor: theme[.danger],
                ])
            }
        }
        guard let picture else { return }
        let height = max(minHeight, picture.size.height)
        first.decoration.marks.append(.image(
            picture.image, x: .centred, y: ((height - picture.size.height) / 2).rounded(.down), size: picture.size))
        first.decoration.top = height + gap
    }

    /// An image's source in the row under the picture.
    private func imageSourceLines(_ source: String, image: (source: String?, alt: String)) -> [Line] {
        let style = theme[.objectSource]
        let text = styledSource(source, style: style, color: theme[.text])
        let string = text.string as NSString
        let opening = string.range(of: "![")
        let middle = string.range(of: "](", options: .backwards)
        if opening.location != NSNotFound { markRange(text, opening, font: style.markFont) }
        if middle.location != NSNotFound {
            markRange(text, NSRange(location: middle.location, length: string.length - middle.location),
                      font: style.markFont)
        }
        let lines = Self.splitLines(text).map { sourceLine($0, style: style) }
        guard let first = lines.first else { return lines }
        let location = locate(image.source)
        if case .file(let url) = location, let picture = imagePicture(url, width: theme.columnWidth),
           let shown = picture.image {
            first.decoration.marks.append(.image(shown, x: .column(0), y: 0, size: picture.size))
            first.decoration.top = picture.size.height + theme.blocks.image.sourceGap
        } else {
            let placeholder = placeholder(for: location, alt: image.alt)
            first.decoration.marks.append(.placeholder(placeholder, y: 0))
            first.decoration.top = placeholder.height + theme.blocks.image.sourceGap
        }
        return lines
    }

    /// Table source as typed, its rows as tall as the rendered table's share.
    private func tableSourceLines(
        _ source: String, header: [TableCell], rows: [[TableCell]], alignments: [TableAlignment]
    ) -> [Line] {
        let rendered = tableLines(header: header, rows: rows, alignments: alignments, context: BlockContext())
        let height = rendered.reduce(CGFloat(0)) { total, line in
            let wrapped = line.text.string.utf16.reduce(into: 1) { if $1 == 0x2028 { $0 += 1 } }
            return total + CGFloat(wrapped) * line.paragraph.minimumLineHeight
                + line.decoration.top + line.decoration.bottom
        }
        let lineHeight = max(theme.blocks.table.rawLineHeightMin, height / CGFloat(rows.count + 2))
        let style = theme[.tableRaw]
        return Self.splitLines(styledSource(source, style: style, color: theme[.text])).enumerated().map { index, text in
            let string = text.string as NSString
            if index == 1 {
                markWhole(text, style: style)
            } else {
                for offset in 0..<string.length where string.character(at: offset) == 0x7C
                    && (offset == 0 || string.character(at: offset - 1) != 0x5C) {
                    markRange(text, NSRange(location: offset, length: 1), font: style.markFont)
                }
            }
            let result = sourceLine(text, style: style, lineHeight: lineHeight)
            result.paragraph.maximumLineHeight = lineHeight
            return result
        }
    }
}

/// The structural marks at the start of one source line.
struct SourcePrefix {
    /// UTF-16 length of the marks, their spaces included.
    var length = 0
    /// Leading spaces and tabs.
    var spaces = 0
    var quoteDepth = 0
    /// The line is all marks: a setext underline.
    var isRule = false
    /// An alert's `[!NOTE]`, which stays at the text edge but is a mark.
    var label: NSRange?

    init(_ string: NSString, line: NSRange, kind: ActiveUnit.Kind, isFirst: Bool) {
        let end = NSMaxRange(line)
        var index = line.location
        func character(_ offset: Int) -> unichar { offset < end ? string.character(at: offset) : 0 }
        func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 }
        func skipSpaces() { while index < end, isSpace(string.character(at: index)) { index += 1 } }

        skipSpaces()
        spaces = index - line.location
        switch kind {
        case .heading:
            if isFirst, character(index) == 0x23 {
                while character(index) == 0x23 { index += 1 }
                skipSpaces()
            } else if !isFirst {
                let rest = string.substring(with: NSRange(location: index, length: end - index))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty, rest.allSatisfy({ $0 == "=" }) || rest.allSatisfy({ $0 == "-" }) {
                    isRule = true
                }
            }
        case .listItem:
            guard isFirst else { break }
            if [0x2D, 0x2A, 0x2B].contains(character(index)) {
                index += 1
            } else {
                while (0x30...0x39).contains(character(index)) { index += 1 }
                if character(index) == 0x2E || character(index) == 0x29 { index += 1 }
            }
            skipSpaces()
            if character(index) == 0x5B, character(index + 2) == 0x5D,
               isSpace(character(index + 1)) || character(index + 1) == 0x78 || character(index + 1) == 0x58 {
                index += 3
                skipSpaces()
            }
        case .quote, .callout:
            while character(index) == 0x3E {
                quoteDepth += 1
                index += 1
                skipSpaces()
            }
            if case .callout = kind, character(index) == 0x5B, character(index + 1) == 0x21 {
                label = NSRange(location: index - line.location, length: end - index)
            }
        case .footnote:
            guard isFirst, character(index) == 0x5B else { break }
            while index < end, string.character(at: index) != 0x3A { index += 1 }
            if index < end { index += 1 }
            skipSpaces()
        default:
            break
        }
        length = index - line.location
    }
}
