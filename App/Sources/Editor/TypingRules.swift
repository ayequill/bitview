import Foundation
import QuoinCore

/// What one keystroke or command does to the source: one edit, then where the caret goes.
/// All positions are UTF-8 offsets.
struct SourceChange: Equatable {
    var edit: SourceEdit
    /// Offset within the replacement; `nil` puts the caret at its end.
    var caret: Int?
    /// When set, this many bytes before the caret are selected.
    var selecting = 0
    /// The replacement holds text copied from the source, so its line endings are final.
    /// Otherwise its newlines become the file's own.
    var keepsLineEndings = false

    init(
        _ range: ByteRange, _ replacement: String, caret: Int? = nil, selecting: Int = 0,
        keepsLineEndings: Bool = false
    ) {
        edit = SourceEdit(range: range, replacement: replacement)
        self.caret = caret
        self.selecting = selecting
        self.keepsLineEndings = keepsLineEndings
    }

    /// What the text view asks for. A command that rewrites a selection, such as Make Upper
    /// Case, hands back the same line endings it was given; those stay as they are.
    static func typed(_ replacement: String, over range: ByteRange, in source: String) -> SourceChange {
        let old = source.slice(range.offset, range.upperBound)
        let same = old.lazy.filter(\.isNewline).elementsEqual(replacement.lazy.filter(\.isNewline))
        return SourceChange(range, replacement, keepsLineEndings: same && !replacement.utf8.contains(0))
    }

    init(at offset: Int, insert replacement: String, caret: Int? = nil) {
        self.init(ByteRange(offset: offset, length: 0), replacement, caret: caret)
    }

    init(deleting start: Int, _ end: Int) {
        self.init(ByteRange(offset: start, length: end - start), "")
    }
}

/// One line of the source, without its terminator.
struct SourceLine {
    var start: Int
    var end: Int
    var text: String

    /// The line holding `offset`; a position at the end of a line belongs to that line.
    init(at offset: Int, in source: String) {
        var source = source
        (start, end, text) = source.withUTF8 { bytes in
            var start = min(max(offset, 0), bytes.count)
            while start > 0, !Self.startsLine(start, bytes) { start -= 1 }
            var end = start
            while end < bytes.count, bytes[end] != 0x0A, bytes[end] != 0x0D { end += 1 }
            return (start, end, String(decoding: bytes[start..<end], as: UTF8.self))
        }
    }

    private static func startsLine(_ offset: Int, _ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let previous = bytes[offset - 1]
        if previous == 0x0A { return true }
        return previous == 0x0D && !(offset < bytes.count && bytes[offset] == 0x0A)
    }

    var isBlank: Bool { text.allSatisfy { $0 == " " || $0 == "\t" } }

    /// The line before this one, if there is one.
    func previous(in source: String) -> SourceLine? {
        guard start > 0 else { return nil }
        // Step back over one terminator, which may be two bytes.
        var line = SourceLine(at: start - 1, in: source)
        if line.start == start { line = SourceLine(at: start - 2, in: source) }
        return line
    }

    /// The line after this one, if there is one.
    func next(in source: String) -> SourceLine? {
        let count = source.utf8.count
        guard end < count else { return nil }
        var offset = end + 1
        if offset < count, source.byte(at: end) == 0x0D, source.byte(at: offset) == 0x0A { offset += 1 }
        return SourceLine(at: offset, in: source)
    }
}

extension String {
    func byte(at offset: Int) -> UInt8 {
        utf8[utf8.index(utf8.startIndex, offsetBy: offset)]
    }

    /// The text between two UTF-8 offsets.
    func slice(_ start: Int, _ end: Int) -> String {
        let from = utf8.index(utf8.startIndex, offsetBy: max(0, start))
        let to = utf8.index(from, offsetBy: max(0, end - start), limitedBy: utf8.endIndex) ?? utf8.endIndex
        return String(decoding: utf8[from..<to], as: UTF8.self)
    }

    /// The UTF-8 offset of the UTF-16 offset `units`, rounded back to a whole character.
    func utf8Offset(utf16 units: Int) -> Int {
        var index = utf16.index(utf16.startIndex, offsetBy: min(max(units, 0), utf16.count))
        while index > startIndex, index.samePosition(in: unicodeScalars) == nil {
            index = utf16.index(before: index)
        }
        return utf8.distance(from: utf8.startIndex, to: index)
    }

    /// The UTF-16 offset of the UTF-8 offset `bytes`, rounded back to a whole character.
    func utf16Offset(utf8 bytes: Int) -> Int {
        var index = utf8.index(utf8.startIndex, offsetBy: min(max(bytes, 0), utf8.count))
        while index > startIndex, index.samePosition(in: unicodeScalars) == nil {
            index = utf8.index(before: index)
        }
        return utf16.distance(from: utf16.startIndex, to: index)
    }
}

/// The marks at the start of a line: quote marks, then a list marker with its task box, or a
/// heading's hashes. Lengths are bytes; every mark is ASCII.
struct LinePrefix: Equatable {
    /// `> > `, with any space before it.
    var quote = ""
    var indent = ""
    /// `-`, `*`, `+`, `3.` or `3)`, with the space after it.
    var marker = ""
    /// `[ ] `, after a list marker.
    var task = ""
    /// `## `.
    var heading = ""

    var length: Int { quote.utf8.count + indent.utf8.count + marker.utf8.count + task.utf8.count + heading.utf8.count }
    var isList: Bool { !marker.isEmpty }

    init(_ line: String) {
        var rest = Substring(line)
        func take(_ count: Int) -> String {
            let taken = String(rest.prefix(count))
            rest = rest.dropFirst(count)
            return taken
        }
        func spaces() -> Int { rest.prefix { $0 == " " || $0 == "\t" }.count }

        while rest.drop(while: { $0 == " " }).first == ">" {
            quote += take(rest.prefix { $0 == " " }.count + 1)
            if rest.first == " " { quote += take(1) }
        }
        indent = take(spaces())

        let digits = rest.prefix { $0.isASCII && $0.isNumber }.count
        var markerLength = 0
        if let first = rest.first, "-*+".contains(first) {
            markerLength = 1
        } else if (1...9).contains(digits), let punctuation = rest.dropFirst(digits).first, ".)".contains(punctuation) {
            markerLength = digits + 1
        }
        if markerLength > 0, rest.dropFirst(markerLength).first.map({ $0 == " " || $0 == "\t" }) ?? false {
            marker = take(markerLength)
            marker += take(spaces())
            let box = rest.prefix(3)
            // `[x](address)` right after the marker is a link, not a task box.
            if box == "[ ]" || box == "[x]" || box == "[X]",
               rest.dropFirst(3).first.map({ $0 == " " || $0 == "\t" }) ?? true {
                task = take(3)
                task += take(spaces())
            }
            return
        }
        let hashes = rest.prefix { $0 == "#" }.count
        if (1...6).contains(hashes), rest.dropFirst(hashes).first.map({ $0 == " " || $0 == "\t" }) ?? false {
            heading = take(hashes)
            heading += take(spaces())
        }
    }

    /// The marker the next item gets: numbers count up, task boxes start empty.
    var nextMarker: String {
        var next = marker
        if let number = Int(marker.prefix { $0.isNumber }) {
            next = String(number + 1) + marker.drop { $0.isNumber }
        }
        return next + (task.isEmpty ? "" : "[ ] ")
    }
}

/// Return, Tab and Backspace as source edits (spec, section 2, "Typing"). Pure functions of
/// the source, so they can be tested without a view. New lines are written `\n`; the engine
/// turns them into the file's own ending, unless the change keeps its line endings.
enum TypingRules {
    // MARK: Return

    static func newline(in source: String, unit: ActiveUnit, from start: Int, to end: Int) -> SourceChange {
        let selection = ByteRange(offset: start, length: end - start)
        let line = SourceLine(at: start, in: source)
        switch unit.kind {
        case .listItem, .quote, .callout:
            return continued(in: source, line: line, caret: start, selection: selection)
        case .table:
            if start == end, start == line.end, line.start > unit.range.offset {
                let header = SourceLine(at: unit.range.offset, in: source)
                let cells = TableRow(header).cells.count
                if cells > 0 { return SourceChange(selection, "\n|" + String(repeating: "  |", count: cells), caret: 3) }
            }
            return SourceChange(selection, "\n")
        case .codeBlock, .mathBlock, .diagram, .html, .frontMatter:
            // After a closing fence the block is over, so Return leaves it.
            if start == end, start == unit.range.upperBound, start > unit.range.offset, isClosingLine(line.text) {
                return paragraphBreak(in: source, selection: selection)
            }
            return SourceChange(selection, "\n")
        case .blank:
            return SourceChange(selection, "\n")
        case .paragraph, .heading, .image, .thematicBreak, .footnote, .linkDefinition:
            return paragraphBreak(in: source, selection: selection)
        }
    }

    private static func isClosingLine(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") || trimmed == "$$" || trimmed == "---"
    }

    /// Ends the paragraph at the caret: a blank line, with the caret on a line of its own.
    private static func paragraphBreak(in source: String, selection: ByteRange) -> SourceChange {
        let line = SourceLine(at: selection.offset, in: source)
        if line.isBlank { return SourceChange(selection, "\n") }
        let last = SourceLine(at: selection.upperBound, in: source)
        // Text on the very next line would swallow what is typed next, so keep it apart.
        if selection.upperBound == last.end, let next = last.next(in: source), !next.isBlank {
            return SourceChange(selection, "\n\n\n", caret: 2)
        }
        return SourceChange(selection, "\n\n")
    }

    private static func continued(in source: String, line: SourceLine, caret: Int, selection: ByteRange) -> SourceChange {
        let prefix = LinePrefix(line.text)
        let contentStart = line.start + prefix.length
        guard caret >= contentStart else { return SourceChange(selection, "\n") }
        let isEmpty = contentStart >= line.end

        if isEmpty, selection.length == 0 {
            if prefix.isList, !prefix.indent.isEmpty,
               let outdented = indent(in: source, at: caret, outdent: true) {
                return outdented
            }
            if prefix.isList || !prefix.quote.isEmpty {
                // Drop the innermost mark and leave an empty line that is not a continuation.
                var kept = ""
                if prefix.isList {
                    kept = prefix.quote
                } else if let innermost = prefix.quote.lastIndex(of: ">") {
                    kept = String(prefix.quote[..<innermost])
                }
                let separated = line.previous(in: source).map { !$0.isBlank } ?? false
                let replacement = separated && kept.isEmpty ? "\n" : kept
                return SourceChange(ByteRange(offset: line.start, length: line.end - line.start), replacement)
            }
        }
        if prefix.isList { return SourceChange(selection, "\n" + prefix.quote + prefix.indent + prefix.nextMarker) }
        if !prefix.quote.isEmpty {
            var quote = prefix.quote
            if !quote.hasSuffix(" ") { quote += " " }
            return SourceChange(selection, "\n" + quote)
        }
        // A continuation line of a list item keeps its indent.
        return SourceChange(selection, "\n" + prefix.indent)
    }

    /// ⇧Return in prose: an explicit hard line break.
    static func hardBreak(from start: Int, to end: Int) -> SourceChange {
        SourceChange(ByteRange(offset: start, length: end - start), "\\\n")
    }

    // MARK: Backspace

    /// Backspace just after a heading, list or quote mark removes the whole mark.
    /// `nil` when the caret is anywhere else.
    static func removingMark(in source: String, unit: ActiveUnit, caret: Int) -> SourceChange? {
        switch unit.kind {
        case .heading, .listItem, .quote, .callout: break
        default: return nil
        }
        let line = SourceLine(at: caret, in: source)
        let prefix = LinePrefix(line.text)
        let column = caret - line.start
        let quote = prefix.quote.utf8.count
        if column == prefix.length, prefix.length > quote, prefix.isList || !prefix.heading.isEmpty {
            return SourceChange(deleting: line.start + quote, caret)
        }
        if column == quote, quote > 0, let innermost = prefix.quote.lastIndex(of: ">") {
            return SourceChange(deleting: line.start + prefix.quote[..<innermost].utf8.count, caret)
        }
        return nil
    }

    // MARK: Tab

    /// Indents or outdents the list item holding `caret`, with the items nested in it.
    /// `nil` when the caret is not on a list item.
    static func indent(in source: String, at caret: Int, outdent: Bool) -> SourceChange? {
        var first = SourceLine(at: caret, in: source)
        var prefix = LinePrefix(first.text)
        // From a continuation line, go up to the line with the marker.
        while !prefix.isList {
            guard !first.isBlank, let previous = first.previous(in: source) else { return nil }
            first = previous
            prefix = LinePrefix(first.text)
        }
        let quote = prefix.quote
        let width = columns(prefix.indent)

        var target: Int?
        var probe = first
        while let previous = probe.previous(in: source) {
            probe = previous
            if probe.isBlank { continue }
            let other = LinePrefix(probe.text)
            if other.quote != quote { break }
            if outdent {
                if other.isList, columns(other.indent) < width {
                    target = columns(other.indent)
                    break
                }
            } else if other.isList, columns(other.indent) <= width {
                // Nested under it: the item's text column.
                target = columns(other.indent + other.marker)
                break
            }
            if !other.isList, other.indent.isEmpty { break }
        }
        let newWidth = outdent ? target ?? 0 : target ?? columns(prefix.indent + prefix.marker)
        let delta = newWidth - width
        if delta == 0 || (outdent && width == 0) { return SourceChange(at: caret, insert: "") }

        var lines = [first]
        var last = first
        while let next = last.next(in: source) {
            let other = LinePrefix(next.text)
            if next.isBlank || other.quote != quote || columns(other.indent) <= width { break }
            lines.append(next)
            last = next
        }
        var replacement = ""
        var newCaret = caret - first.start
        var previousEnd = first.start
        for line in lines {
            replacement += source.slice(previousEnd, line.start)
            let body = line.text.dropFirst(quote.count)
            let old = body.prefix { $0 == " " || $0 == "\t" }
            var indent = String(old)
            if delta > 0 {
                // After the old indent: spaces before a tab would be swallowed by it.
                indent += String(repeating: " ", count: delta)
            } else {
                let wanted = max(0, columns(indent) + delta)
                while columns(indent) > wanted { indent.removeFirst() }
                // A tab may have taken more than was asked for.
                indent += String(repeating: " ", count: wanted - columns(indent))
            }
            let change = indent.utf8.count - old.utf8.count
            if caret >= line.start {
                let column = caret - line.start - quote.utf8.count
                newCaret += change < 0 ? -min(-change, max(0, column)) : (column >= 0 ? change : 0)
            }
            replacement += quote + indent + body.dropFirst(old.count)
            previousEnd = line.end
        }
        return SourceChange(
            ByteRange(offset: first.start, length: last.end - first.start), replacement, caret: max(0, newCaret),
            keepsLineEndings: true)
    }

    /// The column after `marks`, with tab stops every four as in CommonMark.
    private static func columns(_ marks: String) -> Int {
        marks.utf8.reduce(0) { $1 == UInt8(ascii: "\t") ? $0 + 4 - $0 % 4 : $0 + 1 }
    }

    /// Tab and ⇧Tab in a table: the next or previous cell, selected. Past the last cell a
    /// row is added. `nil` when there is nothing before the first cell.
    static func cell(in source: String, unit: ActiveUnit, caret: Int, forward: Bool) -> (select: ByteRange?, change: SourceChange?)? {
        var rows: [TableRow] = []
        var line: SourceLine? = SourceLine(at: unit.range.offset, in: source)
        var number = 0
        while let current = line, current.start <= unit.range.upperBound {
            // The second line is the dash row.
            if number != 1, !current.isBlank { rows.append(TableRow(current)) }
            number += 1
            line = current.next(in: source)
        }
        let cells = rows.flatMap(\.cells)
        guard !cells.isEmpty else { return nil }
        let index: Int
        if forward {
            // The first cell that starts after the caret.
            index = cells.firstIndex { $0.offset > caret } ?? cells.count
        } else {
            let current = cells.lastIndex { $0.offset <= caret } ?? 0
            index = current - 1
        }
        if index < 0 { return nil }
        if index < cells.count { return (cells[index], nil) }
        let columns = rows[0].cells.count
        return (nil, SourceChange(at: unit.range.upperBound, insert: "\n|" + String(repeating: "  |", count: columns), caret: 3))
    }
}

/// The cells of one table line, each the range of its text without the padding.
struct TableRow {
    var cells: [ByteRange] = []

    init(_ line: SourceLine) {
        let bytes = Array(line.text.utf8)
        var bounds: [Int] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "\\") {
                index += 2
                continue
            }
            if bytes[index] == UInt8(ascii: "|") { bounds.append(index) }
            index += 1
        }
        let trimmed = line.text.trimmingCharacters(in: .whitespaces)
        if !trimmed.hasPrefix("|") { bounds.insert(-1, at: 0) }
        if !trimmed.hasSuffix("|") || trimmed.hasSuffix("\\|") { bounds.append(bytes.count) }
        for (left, right) in zip(bounds, bounds.dropFirst()) {
            var start = left + 1
            var end = right
            while start < end, bytes[start] == 0x20 || bytes[start] == 0x09 { start += 1 }
            while end > start, bytes[end - 1] == 0x20 || bytes[end - 1] == 0x09 { end -= 1 }
            // An empty cell keeps one space of padding before the caret.
            if start == end { start = min(left + 2, right); end = start }
            cells.append(ByteRange(offset: line.start + start, length: end - start))
        }
    }
}
