import Markdown
import cmark_gfm
import cmark_gfm_extensions

/// swift-markdown turns cmark's tree into its own by recursion, one set of
/// stack frames per level, as do the walks over the blocks afterwards. Nothing
/// in cmark limits the depth, so a few dozen levels overflow the 544 KB stack
/// of a background thread.
///
/// cmark's own parser does not recurse per level, so it reads the text first
/// and the depth of its tree is measured. Where that is too great, the marks
/// that nest are hidden from it behind control characters, which it reads as
/// letters, and the tree is measured again. A block still too deep is taken
/// out and shown as plain text. swift-markdown therefore only ever sees text
/// whose measured depth is allowed. One byte stands for one byte, so no source
/// offset moves, and `restore` puts the marks back in every string taken from
/// the tree.
enum NestingLimit {
    /// Block quotes and list items around one another.
    static let containers = 18
    /// Emphasis, strikethrough, links and images around one another.
    static let inlines = 10

    struct Parse {
        var document: Markdown.Document
        /// Marks are hidden, so strings from the tree need `restore`.
        var hidden = false
        /// Stretches of the input, by byte offset, that are not in `document`
        /// and are to be shown as they are written.
        var plain: [ByteRange] = []
    }

    static func parse(_ input: String) -> Parse {
        guard mayExceed(input) else { return Parse(document: Markdown.Document(parsing: input)) }
        var excess = measure(input)
        guard !excess.isEmpty else { return Parse(document: Markdown.Document(parsing: input)) }

        var bytes = Array(input.utf8)
        let lines = lineStarts(bytes)
        let hidden = hide(excess, in: &bytes, lines: lines)
        var text = String(decoding: bytes, as: UTF8.self)
        excess = measure(text)
        var plain: [ByteRange] = []
        // Each pass blanks more of the text, so this ends.
        while !excess.isEmpty {
            var blanked = false
            for block in excess.blocks {
                let start = lines[min(block.first, lines.count) - 1]
                let end = block.last < lines.count ? lines[block.last] : bytes.count
                var last = start
                for index in start..<end where bytes[index] != 0x0A && bytes[index] != 0x0D {
                    if bytes[index] != 0x20 {
                        bytes[index] = 0x20
                        blanked = true
                        last = index + 1
                    }
                }
                if last > start { plain.append(ByteRange(offset: start, length: last - start)) }
            }
            // Never hand swift-markdown a tree that is still too deep.
            if !blanked {
                plain = [ByteRange(offset: 0, length: bytes.count)]
                text = ""
                break
            }
            text = String(decoding: bytes, as: UTF8.self)
            excess = measure(text)
        }
        plain.sort { $0.offset < $1.offset }
        return Parse(document: Markdown.Document(parsing: text), hidden: hidden, plain: plain)
    }

    // MARK: - Measuring

    /// Every level needs a mark of its own, so fewer marks than levels allowed
    /// cannot be too deep, and need no measuring.
    private static func mayExceed(_ input: String) -> Bool {
        var container = 0, inline = 0
        for byte in input.utf8 {
            switch byte {
            case UInt8(ascii: ">"), UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "."), UInt8(ascii: ")"):
                container += 1
            case UInt8(ascii: "*"):
                container += 1
                inline += 1
            case UInt8(ascii: "_"), UInt8(ascii: "~"), UInt8(ascii: "["):
                inline += 1
            default:
                continue
            }
            if container > containers || inline > inlines { return true }
        }
        return false
    }

    /// Lines of the text, counted from 1.
    private struct Lines: Hashable {
        var first: Int
        var last: Int
    }

    /// What is too deep in one parse.
    private struct Excess {
        /// The marker of every list item past the limit: line and byte column.
        var items: [(line: Int, column: Int)] = []
        /// Each outermost quote past the limit, with the quotes around it.
        var quotes: [(lines: Lines, around: Int)] = []
        /// Paragraphs, headings and tables with inlines past the limit.
        var leaves: [Lines] = []
        /// The top-level blocks holding any of the above, in order.
        var blocks: [Lines] = []

        var isEmpty: Bool { blocks.isEmpty }
    }

    private static func measure(_ text: String) -> Excess {
        // As swift-markdown sets cmark up, so both read the same tree.
        cmark_gfm_core_extensions_ensure_registered()
        let parser = cmark_parser_new(CMARK_OPT_TABLE_SPANS | CMARK_OPT_SMART | CMARK_OPT_SOURCEPOS)
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "tasklist"] {
            cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name))
        }
        var text = text
        text.withUTF8 { bytes in
            bytes.withMemoryRebound(to: CChar.self) { cmark_parser_feed(parser, $0.baseAddress, $0.count) }
        }
        let root = cmark_parser_finish(parser)
        defer { cmark_node_free(root) }
        let iterator = cmark_iter_new(root)
        defer { cmark_iter_free(iterator) }

        var excess = Excess()
        var container = 0, quote = 0, inline = 0
        var top = Lines(first: 1, last: 1), leaf = top
        func lines(_ node: UnsafeMutablePointer<cmark_node>) -> Lines {
            let first = max(1, Int(cmark_node_get_start_line(node)))
            return Lines(first: first, last: max(first, Int(cmark_node_get_end_line(node))))
        }
        func tooDeep() {
            if excess.blocks.last != top { excess.blocks.append(top) }
        }
        while true {
            let event = cmark_iter_next(iterator)
            guard event != CMARK_EVENT_DONE, let node = cmark_iter_get_node(iterator) else { break }
            let type = cmark_node_get_type(node)
            let entering = event == CMARK_EVENT_ENTER
            // An empty quote, item or link holds nothing, but is left all the same.
            let nests = cmark_node_first_child(node) != nil
            if entering, cmark_node_parent(node) == root { top = lines(node) }
            if type == CMARK_NODE_BLOCK_QUOTE || type == CMARK_NODE_ITEM {
                let isQuote = type == CMARK_NODE_BLOCK_QUOTE
                guard entering else {
                    if nests {
                        container -= 1
                        if isQuote { quote -= 1 }
                    }
                    continue
                }
                if container + 1 > containers {
                    tooDeep()
                    if !isQuote {
                        excess.items.append(
                            (Int(cmark_node_get_start_line(node)), Int(cmark_node_get_start_column(node))))
                    } else if container == containers {
                        excess.quotes.append((lines(node), quote))
                    }
                }
                if nests {
                    container += 1
                    if isQuote { quote += 1 }
                }
            } else if type.rawValue & UInt32(CMARK_NODE_TYPE_MASK) == UInt32(CMARK_NODE_TYPE_INLINE) {
                guard nests else { continue }
                guard entering else {
                    inline -= 1
                    continue
                }
                inline += 1
                if inline > inlines {
                    tooDeep()
                    if excess.leaves.last != leaf { excess.leaves.append(leaf) }
                }
            } else if entering, inline == 0, type != CMARK_NODE_LIST,
                      cmark_node_first_child(node).map({
                          cmark_node_get_type($0).rawValue & UInt32(CMARK_NODE_TYPE_MASK)
                              == UInt32(CMARK_NODE_TYPE_INLINE)
                      }) == true {
                // A paragraph, heading or table cell.
                let parent = cmark_node_parent(node)
                let row = parent.flatMap { cmark_node_parent($0) }
                if type == CMARK_NODE_PARAGRAPH || type == CMARK_NODE_HEADING {
                    leaf = lines(node)
                } else if let row, let table = cmark_node_parent(row), table != root {
                    leaf = lines(table)
                } else if let row {
                    leaf = lines(row)
                }
            }
        }
        return excess
    }

    // MARK: - Hiding

    private static let marks = Array(">-+*.)_~[".utf8)
    private static let firstPlaceholder: UInt8 = 0x0E

    static func restore(_ text: String) -> String {
        let placeholders = firstPlaceholder..<(firstPlaceholder + UInt8(marks.count))
        guard text.utf8.contains(where: placeholders.contains) else { return text }
        return String(decoding: text.utf8.map { byte in
            placeholders.contains(byte) ? marks[Int(byte - firstPlaceholder)] : byte
        }, as: UTF8.self)
    }

    private static func lineStarts(_ bytes: [UInt8]) -> [Int] {
        bytes.withUnsafeBufferPointer { bytes in
            var starts = [0]
            var start = 0
            while true {
                start = SourceLines.next(after: start, in: bytes)
                guard start < bytes.count else { return starts }
                starts.append(start)
            }
        }
    }

    /// True when anything was hidden.
    private static func hide(_ excess: Excess, in bytes: inout [UInt8], lines: [Int]) -> Bool {
        var hidden = false
        func hide(_ index: Int) {
            guard let mark = marks.firstIndex(of: bytes[index]) else { return }
            bytes[index] = firstPlaceholder + UInt8(mark)
            hidden = true
        }
        func isSpace(_ index: Int) -> Bool {
            index >= bytes.count || bytes[index] == 0x20 || bytes[index] == 0x09
                || bytes[index] == 0x0A || bytes[index] == 0x0D
        }
        /// The last byte of the list marker at `index`, if there is one.
        func listMarker(at index: Int) -> Int? {
            var last = index
            switch bytes[index] {
            case UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*"):
                break
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                while last < bytes.count - 1, bytes[last] &- UInt8(ascii: "0") < 10 { last += 1 }
                guard bytes[last] == UInt8(ascii: ".") || bytes[last] == UInt8(ascii: ")") else { return nil }
            default:
                return nil
            }
            return isSpace(last + 1) ? last : nil
        }
        /// Past the quote and list marks that start a line, calling `quote`
        /// for each `>`.
        func content(of line: Int, quote: (Int) -> Void = { _ in }) -> (start: Int, end: Int) {
            var index = lines[line - 1]
            let end = line < lines.count ? lines[line] : bytes.count
            while index < end {
                if bytes[index] == 0x20 || bytes[index] == 0x09 {
                    index += 1
                } else if bytes[index] == UInt8(ascii: ">") {
                    quote(index)
                    index += 1
                } else if let last = listMarker(at: index) {
                    index = last + 1
                } else {
                    break
                }
            }
            return (index, end)
        }

        for item in excess.items where item.line >= 1 && item.line <= lines.count {
            let index = lines[item.line - 1] + item.column - 1
            if index >= 0, index < bytes.count, let last = listMarker(at: index) { hide(last) }
        }
        for quote in excess.quotes {
            for line in quote.lines.first...min(quote.lines.last, lines.count) {
                var count = 0
                var found: Int?
                _ = content(of: line) { index in
                    if count == quote.around { found = index }
                    count += 1
                }
                if let found { hide(found) }
            }
        }
        for leaf in excess.leaves {
            for line in leaf.first...min(leaf.last, lines.count) {
                let content = content(of: line)
                for index in content.start..<content.end {
                    switch bytes[index] {
                    case UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"), UInt8(ascii: "["): hide(index)
                    default: break
                    }
                }
            }
        }
        return hidden
    }
}
