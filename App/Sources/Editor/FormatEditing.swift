import Foundation
import QuoinCore
import QuoinRender

/// The Format menu as source edits. Pure functions of the source; `start` and `end` are the
/// selection in UTF-8 offsets.
enum FormatEditing {
    // MARK: Inline formats

    static func marker(for command: PageCommand) -> String? {
        switch command {
        case .bold: "**"
        case .italic: "*"
        case .strikethrough: "~~"
        case .inlineCode: "`"
        default: nil
        }
    }

    /// The selection, or the word around a bare caret.
    private static func word(in source: String, start: Int, end: Int) -> (Int, Int) {
        guard start == end else { return (start, end) }
        let line = SourceLine(at: start, in: source)
        let split = source.slice(line.start, start)
        let rest = source.slice(start, line.end)
        let isWord: (Character) -> Bool = { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "’" }
        let before = String(split.reversed().prefix(while: isWord)).utf8.count
        let after = String(rest.prefix(while: isWord)).utf8.count
        return (start - before, end + after)
    }

    /// The two marks of one pair, as source offsets.
    private struct Pair {
        var open: Range<Int>
        var close: Range<Int>
    }

    /// The pairs of this format in the paragraphs around the selection, as the engine reads
    /// them: nothing in code, math, addresses, tags or escapes, and no marker on its own.
    private static func pairs(of marker: String, in source: String, start: Int, end: Int, blocks: [Block]) -> [Pair] {
        var first = SourceLine(at: start, in: source)
        while let previous = first.previous(in: source), !previous.isBlank { first = previous }
        var last = SourceLine(at: end, in: source)
        while let next = last.next(in: source), !next.isBlank { last = next }
        // From the top of the block, to know which lines a fence inside it holds.
        if let block = blocks.last(where: { $0.range.offset <= first.start }), block.range.upperBound > first.start {
            first = SourceLine(at: block.range.offset, in: source)
        }
        var segments: [(start: Int, end: Int)] = []
        var open: (start: Int, end: Int)?
        func close() {
            if let segment = open { segments.append(segment) }
            open = nil
        }
        var quote = ""
        var fence: String?
        var next: SourceLine? = first
        while let line = next, line.start <= last.start {
            next = line.next(in: source)
            let prefix = LinePrefix(line.text)
            let content = line.text.utf8.dropFirst(prefix.length)
            let block = blocks.last { $0.range.offset <= line.start }
            let kind = block.flatMap { line.start < $0.range.upperBound ? $0.kind : nil }
            switch kind {
            case .codeBlock, .mathBlock, .diagram, .htmlBlock, .frontMatter:
                close()
                continue
            default: break
            }
            if let opened = fence {
                if content.starts(with: opened.utf8) { fence = nil }
                continue
            }
            if let opened = ["```", "~~~"].first(where: { content.starts(with: $0.utf8) }) {
                close()
                fence = opened
                continue
            }
            var isTable = content.first == UInt8(ascii: "|")
            if case .table = kind { isTable = true }
            if isTable {
                // A pair does not reach from one cell into another.
                close()
                var from = line.start
                var escaped = false
                for (index, byte) in line.text.utf8.enumerated() {
                    if byte == UInt8(ascii: "|"), !escaped {
                        segments.append((from, line.start + index))
                        from = line.start + index + 1
                    }
                    escaped = byte == UInt8(ascii: "\\") && !escaped
                }
                segments.append((from, line.end))
            } else if line.start + prefix.length >= line.end {
                close()
            } else {
                if prefix.isList || !prefix.heading.isEmpty || prefix.quote != quote { close() }
                open = (open?.start ?? line.start + prefix.length, line.end)
                if !prefix.heading.isEmpty { close() }
            }
            quote = prefix.quote
        }
        close()

        let character = marker.utf16.first!
        return segments.flatMap { segment -> [Pair] in
            let text = source.slice(segment.start, segment.end)
            guard text.utf16.contains(character) else { return [] }
            let addresses = bareAddress.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
            return InlineMarks(text, masked: addresses.map(\.range)).pairs.compactMap { pair in
                guard pair.character == character, pair.open.length == marker.utf16.count else { return nil }
                func bytes(_ range: NSRange) -> Range<Int> {
                    let from = segment.start + text.utf8Offset(utf16: range.location)
                    return from..<from + range.length
                }
                return Pair(open: bytes(pair.open), close: bytes(pair.close))
            }
        }
    }

    private static let bareAddress = try! NSRegularExpression(pattern: #"(?<![(<\[])\bhttps?://[^\s<>)\]]+"#)

    /// The pair around the selection: held at its ends, or just outside them, with only
    /// more of the marker's character between (`***both***`).
    private static func surrounding(
        _ marker: String, among pairs: [Pair], in source: String, start: Int, end: Int
    ) -> Pair? {
        func onlyMarkers(_ from: Int, _ to: Int) -> Bool {
            source.slice(from, to).allSatisfy { $0 == marker.first }
        }
        return pairs.first { pair in
            let held = pair.open.lowerBound >= start && pair.close.upperBound <= end
                && onlyMarkers(start, pair.open.lowerBound) && onlyMarkers(pair.close.upperBound, end)
            let outside = pair.open.upperBound <= start && pair.close.lowerBound >= end
                && onlyMarkers(pair.open.upperBound, start) && onlyMarkers(end, pair.close.lowerBound)
            return held || outside
        }
    }

    /// The source from `from` to `to` without the marks in `removed`, which are in order.
    private static func text(of source: String, from: Int, to: Int, without removed: [Range<Int>]) -> String {
        var text = ""
        var at = from
        for mark in removed {
            text += source.slice(at, mark.lowerBound)
            at = mark.upperBound
        }
        return text + source.slice(at, to)
    }

    /// Formats a selection that already holds marks of this format: they are taken out and
    /// one pair goes around the whole, so no marker is left without its partner.
    private static func merge(
        _ marker: String, among pairs: [Pair], in source: String, start: Int, end: Int
    ) -> SourceChange? {
        func isSelected(_ mark: Range<Int>) -> Bool { mark.lowerBound >= start && mark.upperBound <= end }
        let inside = pairs.flatMap { [$0.open, $0.close] }.filter(isSelected)
            .sorted { $0.lowerBound < $1.lowerBound }
        guard !inside.isEmpty else { return nil }
        let text = text(of: source, from: start, to: end, without: inside)
        // A pair cannot reach across a blank line, so there the format only comes off.
        var line = SourceLine(at: start, in: source)
        var isOneParagraph = true
        while let next = line.next(in: source), next.start < end {
            line = next
            if line.isBlank { isOneParagraph = false }
        }
        // A pair that begins before the selection, or ends after it, already is one end.
        let isOpen = pairs.contains { $0.open.lowerBound < start && isSelected($0.close) }
        let isClosed = pairs.contains { isSelected($0.open) && $0.close.upperBound > end }
        let open = isOneParagraph && !isOpen ? marker : ""
        let close = isOneParagraph && !isClosed ? marker : ""
        return SourceChange(
            ByteRange(offset: start, length: end - start), open + text + close,
            caret: open.utf8.count + text.utf8.count, selecting: text.utf8.count, keepsLineEndings: true)
    }

    /// `blocks` are the document's, so that nothing inside code or math is taken for a mark.
    static func toggle(_ marker: String, in source: String, start: Int, end: Int, blocks: [Block] = []) -> SourceChange {
        let (from, to) = word(in: source, start: start, end: end)
        let length = marker.utf8.count
        let pairs = pairs(of: marker, in: source, start: from, end: to, blocks: blocks)
        if let pair = surrounding(marker, among: pairs, in: source, start: from, end: to) {
            let lower = min(pair.open.lowerBound, from)
            let rest = text(of: source, from: lower, to: max(pair.close.upperBound, to), without: [pair.open, pair.close])
            return SourceChange(
                ByteRange(offset: lower, length: max(pair.close.upperBound, to) - lower), rest,
                selecting: start == end ? 0 : rest.utf8.count, keepsLineEndings: true)
        }
        if start != end, let merged = merge(marker, among: pairs, in: source, start: from, end: to) { return merged }
        let inner = source.slice(from, to)
        let range = ByteRange(offset: from, length: to - from)
        if start == end {
            // Keep the caret where it was in the word, or between an empty pair.
            return SourceChange(range, marker + inner + marker, caret: length + start - from)
        }
        return SourceChange(
            range, marker + inner + marker, caret: length + inner.utf8.count, selecting: inner.utf8.count,
            keepsLineEndings: true)
    }

    static func isFormatted(_ command: PageCommand, in source: String, start: Int, end: Int, blocks: [Block] = []) -> Bool {
        guard let marker = marker(for: command) else { return false }
        let (from, to) = word(in: source, start: start, end: end)
        let pairs = pairs(of: marker, in: source, start: from, end: to, blocks: blocks)
        return surrounding(marker, among: pairs, in: source, start: from, end: to) != nil
    }

    /// `[selection](|)`, with a web address from the pasteboard filled in and selected.
    static func link(in source: String, start: Int, end: Int, address: String?) -> SourceChange {
        let (from, to) = word(in: source, start: start, end: end)
        let text = source.slice(from, to)
        let range = ByteRange(offset: from, length: to - from)
        let address = address ?? ""
        let replacement = "[\(text)](\(address))"
        if text.isEmpty, address.isEmpty { return SourceChange(range, replacement, caret: 1) }
        return SourceChange(
            range, replacement, caret: replacement.utf8.count - 1, selecting: address.utf8.count,
            keepsLineEndings: true)
    }

    // MARK: Block formats

    /// The lines the selection touches.
    private static func lines(in source: String, start: Int, end: Int) -> [SourceLine] {
        var line = SourceLine(at: start, in: source)
        var lines = [line]
        while let next = line.next(in: source), next.start < end {
            line = next
            lines.append(line)
        }
        return lines
    }

    /// Rewrites each line's marks, keeping the caret at its place in the text.
    private static func rewrite(
        in source: String, lines: [SourceLine], caret: Int,
        _ marks: (Int, LinePrefix) -> (old: Int, new: String)
    ) -> SourceChange {
        var replacement = ""
        var newCaret: Int?
        var previousEnd = lines[0].start
        var number = 0
        for line in lines {
            replacement += source.slice(previousEnd, line.start)
            previousEnd = line.end
            if line.isBlank, lines.count > 1 {
                replacement += line.text
                continue
            }
            let (old, new) = marks(number, LinePrefix(line.text))
            number += 1
            let body = String(decoding: line.text.utf8.dropFirst(old), as: UTF8.self)
            if caret >= line.start, caret <= line.end {
                newCaret = replacement.utf8.count + new.utf8.count + max(0, caret - line.start - old)
            }
            replacement += new + body
        }
        return SourceChange(
            ByteRange(offset: lines[0].start, length: previousEnd - lines[0].start), replacement, caret: newCaret,
            keepsLineEndings: true)
    }

    /// `newline` is what a new line of this file ends with.
    static func block(
        _ command: PageCommand, in source: String, unit: ActiveUnit, start: Int, end: Int, newline: String
    ) -> SourceChange? {
        let selected = lines(in: source, start: start, end: max(start, end))
        let caret = end
        switch command {
        case .body:
            return rewrite(in: source, lines: selected, caret: caret) { _, prefix in (prefix.length, "") }
        case .heading(let level):
            let marks = String(repeating: "#", count: level) + " "
            let on = selected.allSatisfy { LinePrefix($0.text).heading.trimmingCharacters(in: .whitespaces).count == level }
            // A heading is one line.
            return rewrite(in: source, lines: [selected[0]], caret: min(caret, selected[0].end)) { _, prefix in
                (prefix.length, prefix.quote + (on ? "" : marks))
            }
        case .bulletedList, .numberedList, .taskList:
            let on = selected.filter { !$0.isBlank }.allSatisfy { line in
                let prefix = LinePrefix(line.text)
                guard prefix.isList else { return false }
                let isNumber = prefix.marker.first?.isNumber == true
                switch command {
                case .numberedList: return isNumber && prefix.task.isEmpty
                case .taskList: return !prefix.task.isEmpty
                default: return !isNumber && prefix.task.isEmpty
                }
            }
            return rewrite(in: source, lines: selected, caret: caret) { number, prefix in
                var new = prefix.quote + prefix.indent
                if !on {
                    switch command {
                    case .numberedList: new += "\(number + 1). "
                    case .taskList: new += (prefix.isList ? prefix.marker : "- ") + (prefix.task.isEmpty ? "[ ] " : prefix.task)
                    default: new += "- "
                    }
                }
                return (prefix.length, new)
            }
        case .quote:
            let on = selected.filter { !$0.isBlank }.allSatisfy { !LinePrefix($0.text).quote.isEmpty }
            return rewrite(in: source, lines: selected, caret: caret) { _, prefix in
                on ? (prefix.quote.utf8.count, "") : (0, "> ")
            }
        case .codeBlock:
            if unit.kind == .codeBlock {
                var block = lines(in: source, start: unit.range.offset, end: unit.range.upperBound)
                let isFence = { (line: SourceLine) in
                    let text = line.text.drop { $0 == " " }
                    return text.hasPrefix("```") || text.hasPrefix("~~~")
                }
                guard isFence(block[0]) else { return nil }
                let close = block[block.count - 1].end
                block.removeFirst()
                if let last = block.last, isFence(last) { block.removeLast() }
                // The code as it stands, each line with its own ending.
                let body = block.first.map { source.slice($0.start, block[block.count - 1].end) } ?? ""
                return SourceChange(
                    ByteRange(offset: unit.range.offset, length: close - unit.range.offset), body, caret: 0,
                    keepsLineEndings: true)
            }
            let from = selected[0].start
            let to = selected[selected.count - 1].end
            let text = source.slice(from, to)
            let open = "```" + newline
            return SourceChange(
                ByteRange(offset: from, length: to - from), open + text + newline + "```",
                caret: open.utf8.count + max(0, min(caret, to) - from), keepsLineEndings: true)
        default:
            return nil
        }
    }

    /// A new block on its own lines, after the caret's unit (or on its empty line).
    static func insert(_ block: String, in source: String, unit: ActiveUnit, caret: Int, at position: Int) -> SourceChange {
        let line = SourceLine(at: unit.kind == .blank ? position : unit.range.upperBound, in: source)
        var before = ""
        var after = ""
        let offset: Int
        var length = 0
        if unit.kind == .blank {
            offset = line.start
            length = line.end - line.start
            if let previous = line.previous(in: source), !previous.isBlank { before = "\n" }
        } else {
            offset = unit.range.upperBound
            before = "\n\n"
        }
        if let next = line.next(in: source), !next.isBlank { after = "\n" }
        return SourceChange(
            ByteRange(offset: offset, length: length), before + block + after, caret: before.utf8.count + caret)
    }
}

/// Finds the link or address around a position in the Markdown source.
enum SourceLinks {
    struct Link {
        /// The whole construct, in UTF-8 offsets of the source.
        var range: ByteRange
        /// The part the page shows.
        var label: ByteRange
        /// The part it hides, if any.
        var address: ByteRange?
        var destination: String
    }

    private static let patterns: [(NSRegularExpression, label: Int, destination: Int)] = [
        // [text](address "title") and ![alt](address)
        (#"!?\[((?:\\.|[^\[\]]|\[[^\[\]]*\])*)\]\(\s*<?((?:\\.|[^\s()<>]|\([^\s()]*\))*)>?[^)]*\)"#, 1, 2),
        // <https://…> and <name@host>
        (#"<((?:[a-zA-Z][a-zA-Z0-9+.-]{1,31}:[^<>\s]*)|[^<>\s@]+@[^<>\s]+)>"#, 1, 1),
        // A bare address.
        (#"(?<![(<\[])\bhttps?://[^\s<>)\]]+"#, 0, 0),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1, $0.2) }

    /// The links on the line holding `offset`.
    static func links(on offset: Int, in source: String) -> [Link] {
        let line = SourceLine(at: offset, in: source)
        let text = line.text as NSString
        var links: [Link] = []
        func bytes(_ range: NSRange) -> ByteRange {
            let start = line.start + line.text.utf8Offset(utf16: range.location)
            let end = line.start + line.text.utf8Offset(utf16: NSMaxRange(range))
            return ByteRange(offset: start, length: end - start)
        }
        let full = NSRange(location: 0, length: text.length)
        for (pattern, label, destination) in patterns {
            for match in pattern.matches(in: line.text, range: full) {
                let range = bytes(match.range)
                if links.contains(where: { NSIntersectionRange(NSRange(location: $0.range.offset, length: $0.range.length), NSRange(location: range.offset, length: range.length)).length > 0 }) { continue }
                links.append(Link(
                    range: range, label: bytes(match.range(at: label)),
                    address: destination == label ? nil : bytes(match.range(at: destination)),
                    destination: text.substring(with: match.range(at: destination))))
            }
        }
        // [text][reference], resolved against its definition.
        let reference = try! NSRegularExpression(pattern: #"\[([^\[\]]+)\]\[([^\[\]]*)\]"#)
        for match in reference.matches(in: line.text, range: full) {
            var name = text.substring(with: match.range(at: 2))
            if name.isEmpty { name = text.substring(with: match.range(at: 1)) }
            guard let destination = definition(of: name, in: source) else { continue }
            links.append(Link(
                range: bytes(match.range), label: bytes(match.range(at: 1)), address: nil, destination: destination))
        }
        return links
    }

    static func link(at offset: Int, in source: String) -> Link? {
        links(on: offset, in: source).first { offset >= $0.range.offset && offset <= $0.range.upperBound }
    }

    private static func definition(of name: String, in source: String) -> String? {
        let pattern = #"(?m)^ {0,3}\["# + NSRegularExpression.escapedPattern(for: name) + #"\]:\s*<?([^\s>]+)"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let text = source as NSString
        guard let match = expression.firstMatch(in: source, range: NSRange(location: 0, length: text.length))
        else { return nil }
        return text.substring(with: match.range(at: 1))
    }
}
