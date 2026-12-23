import AppKit
import MDViewerKit
import QuoinCore

extension AttributedRenderer {

    /// A table drawn with tab stops: each row is one paragraph, cells that are
    /// too wide wrap inside their column onto further lines of it.
    func tableLines(
        header: [TableCell], rows: [[TableCell]], alignments: [TableAlignment], context: BlockContext
    ) -> [Line] {
        let metrics = theme.blocks.table
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        guard columns > 0 else { return [] }

        let cells: [[NSAttributedString]] = ([header] + rows).enumerated().map { row, cells in
            let style = theme[row == 0 ? .tableHeader : .table]
            return (0..<columns).map { column in
                guard column < cells.count else { return NSAttributedString() }
                let text = render(cells[column].inlines, InlineStyle(style: style, color: context.color ?? style.color))
                text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, range, _ in
                    guard let font = font as? NSFont else { return }
                    text.addAttribute(.font, value: font.tabularFigures, range: range)
                }
                return text
            }
        }
        var widths = (0..<columns).map { column in
            let widest = cells.map { ceil($0[column].size().width) }.max() ?? 0
            return min(max(widest, metrics.minColumnWidth), metrics.maxColumnWidth)
        }

        // A wide table reaches into the margins; past that its widest columns give way.
        let gaps = metrics.columnGap * CGFloat(columns - 1)
        let room = min(metrics.wideWidth, theme.containerWidth - context.indent) - gaps
        if widths.reduce(0, +) > room {
            var low = metrics.minColumnWidth, high = metrics.maxColumnWidth
            while high - low > 1 {
                let cap = (low + high) / 2
                if widths.reduce(0, { $0 + min($1, cap) }) > room { high = cap } else { low = cap }
            }
            widths = widths.map { min($0, low.rounded(.down)) }
        }
        let total = widths.reduce(0, +) + gaps
        let overflow = max(0, total - (theme.columnWidth - context.indent))
        let left = theme.gutter + context.indent - (overflow / 2).rounded(.down)

        var tabs: [NSTextTab] = []
        var x = left
        for column in 0..<columns {
            switch column < alignments.count ? alignments[column] : .none {
            case .right: tabs.append(NSTextTab(textAlignment: .right, location: x + widths[column]))
            case .center: tabs.append(NSTextTab(textAlignment: .center, location: x + widths[column] / 2))
            case .left, .none: tabs.append(NSTextTab(textAlignment: .left, location: x))
            }
            x += widths[column] + metrics.columnGap
        }

        return cells.enumerated().map { row, cells in
            let style = theme[row == 0 ? .tableHeader : .table]
            let wrapped = cells.enumerated().map { column, cell in Self.wrap(cell, width: widths[column] + 1) }
            let count = wrapped.map(\.count).max() ?? 1
            let text = NSMutableAttributedString()
            let plain: [NSAttributedString.Key: Any] = [.font: style.font, .foregroundColor: style.color]
            for index in 0..<count {
                if index > 0 { text.append(NSAttributedString(string: "\u{2028}", attributes: plain)) }
                for column in wrapped {
                    text.append(NSAttributedString(string: "\t", attributes: plain))
                    if index < column.count { text.append(column[index]) }
                }
            }
            let rowLine = line(text, style: style, context: context)
            rowLine.paragraph.headIndent = 0
            rowLine.paragraph.firstLineHeadIndent = 0
            rowLine.paragraph.tailIndent = 0
            rowLine.paragraph.tabStops = tabs
            rowLine.paragraph.maximumLineHeight = style.lineHeight
            let thickness = row == 0 ? metrics.headerRuleWidth : metrics.rowRuleWidth
            rowLine.decoration.top = metrics.cellPaddingY
            rowLine.decoration.bottom = metrics.cellPaddingY + thickness
            rowLine.decoration.marks.append(.rule(
                x: left - theme.gutter, width: total, y: 0, fromBottom: true,
                thickness: thickness, color: theme[row == 0 ? .tableHeaderRule : .tableRowRule]))
            return rowLine
        }
    }

    /// A cell's lines at its column's width.
    private static func wrap(_ cell: NSAttributedString, width: CGFloat) -> [NSAttributedString] {
        guard cell.length > 0 else { return [] }
        let typesetter = CTTypesetterCreateWithAttributedString(cell)
        var lines: [NSAttributedString] = []
        var start = 0
        while start < cell.length {
            var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            if count <= 0 { count = cell.length - start }
            var piece = NSRange(location: start, length: count)
            // Trailing spaces would push a right-aligned line off its edge.
            while piece.length > 0,
                  (cell.string as NSString).character(at: NSMaxRange(piece) - 1) == 0x20 { piece.length -= 1 }
            lines.append(cell.attributedSubstring(from: piece))
            start += count
        }
        return lines
    }
}
