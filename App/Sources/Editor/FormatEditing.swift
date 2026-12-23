import Foundation
import QuoinCore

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

    /// Whether a run of this many marker characters opens or closes the format.
    /// One star is italic, two are bold, three are both.
    private static func matches(_ marker: String, run: Int) -> Bool {
        marker == "*" ? run % 2 == 1 : run >= marker.utf8.count
    }

    /// The emphasis or strikethrough runs of this format in the paragraphs around the
    /// selection, as source offsets. Escaped stars and stars between spaces are only text.
    private static func runs(of marker: String, in source: String, start: Int, end: Int) -> [Range<Int>] {
        guard marker != "`" else { return [] }
        var first = SourceLine(at: start, in: source)
        while let previous = first.previous(in: source), !previous.isBlank { first = previous }
        var last = SourceLine(at: end, in: source)
        while let next = last.next(in: source), !next.isBlank { last = next }
        let bytes = Array(source.slice(first.start, last.end).utf8)
        let character = marker.utf8.first!
        func isSpace(_ index: Int) -> Bool {
            !bytes.indices.contains(index) || [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index])
        }
        var runs: [Range<Int>] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "\\") {
                index += 2
                continue
            }
            guard bytes[index] == character else {
                index += 1
                continue
            }
            var after = index + 1
            while after < bytes.count, bytes[after] == character { after += 1 }
            if matches(marker, run: after - index), !(isSpace(index - 1) && isSpace(after)) {
                runs.append(first.start + index..<first.start + after)
            }
            index = after
        }
        return runs
    }

    /// Whether the marker already surrounds the selection, and where it sits.
    private static func surrounding(_ marker: String, in source: String, start: Int, end: Int) -> (open: Int, close: Int)? {
        let length = marker.utf8.count
        let selected = source.slice(start, end)
        let character = marker.first!
        // Markers with another of their kind between them are two pairs, not one.
        func single(_ open: Int, _ close: Int) -> (open: Int, close: Int)? {
            let inside = runs(of: marker, in: source, start: open, end: close)
                .contains { $0.lowerBound >= open + length && $0.upperBound <= close }
            return inside ? nil : (open, close)
        }
        // The selection may hold the markers itself, or sit inside them.
        let ownRun = min(selected.prefix { $0 == character }.count, selected.reversed().prefix { $0 == character }.count)
        if matches(marker, run: ownRun), selected.utf8.count >= 2 * length { return single(start, end - length) }
        let before = source.slice(SourceLine(at: start, in: source).start, start)
        let after = source.slice(end, SourceLine(at: end, in: source).end)
        let openRun = before.reversed().prefix { $0 == character }.count
        let closeRun = after.prefix { $0 == character }.count
        return matches(marker, run: min(openRun, closeRun)) ? single(start - length, end) : nil
    }

    /// Formats a selection that already holds runs of this format: they are taken out and
    /// one pair goes around the whole, so no marker is left without its partner.
    private static func merge(_ marker: String, in source: String, start: Int, end: Int) -> SourceChange? {
        let runs = runs(of: marker, in: source, start: start, end: end)
        let inside = runs.filter { $0.lowerBound >= start && $0.upperBound <= end }
        guard !inside.isEmpty else { return nil }
        var text = ""
        var from = start
        for run in inside {
            text += source.slice(from, run.lowerBound)
            from = run.lowerBound + marker.utf8.count
        }
        text += source.slice(from, end)
        // A pair cannot reach across a blank line, so there the format only comes off.
        var line = SourceLine(at: start, in: source)
        var isOneParagraph = true
        while let next = line.next(in: source), next.start < end {
            line = next
            if line.isBlank { isOneParagraph = false }
        }
        // A run left open before the selection, or closed after it, already is one end.
        let isOpen = runs.count { $0.upperBound <= start } % 2 == 1
        let isClosed = runs.count { $0.lowerBound >= end } % 2 == 1
        let open = isOneParagraph && !isOpen ? marker : ""
        let close = isOneParagraph && !isClosed ? marker : ""
        return SourceChange(
            ByteRange(offset: start, length: end - start), open + text + close,
            caret: open.utf8.count + text.utf8.count, selecting: text.utf8.count, keepsLineEndings: true)
    }

    static func toggle(_ marker: String, in source: String, start: Int, end: Int) -> SourceChange {
        let (from, to) = word(in: source, start: start, end: end)
        let length = marker.utf8.count
        if let pair = surrounding(marker, in: source, start: from, end: to) {
            let inner = source.slice(pair.open + length, pair.close)
            return SourceChange(
                ByteRange(offset: pair.open, length: pair.close + length - pair.open), inner,
                selecting: start == end ? 0 : inner.utf8.count, keepsLineEndings: true)
        }
        if start != end, let merged = merge(marker, in: source, start: from, end: to) { return merged }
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

    static func isFormatted(_ command: PageCommand, in source: String, start: Int, end: Int) -> Bool {
        guard let marker = marker(for: command) else { return false }
        let (from, to) = word(in: source, start: start, end: end)
        return surrounding(marker, in: source, start: from, end: to) != nil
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
