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

    /// Whether the marker already surrounds the selection, and where it sits.
    private static func surrounding(_ marker: String, in source: String, start: Int, end: Int) -> (open: Int, close: Int)? {
        let length = marker.utf8.count
        let line = SourceLine(at: start, in: source)
        let selected = source.slice(start, end)
        let character = marker.first!
        if selected.hasPrefix(marker), selected.hasSuffix(marker), selected.utf8.count >= 2 * length {
            return (start, end - length)
        }
        let before = source.slice(line.start, start)
        let after = source.slice(end, max(end, line.end))
        let openRun = before.reversed().prefix { $0 == character }.count
        let closeRun = after.prefix { $0 == character }.count
        let run = min(openRun, closeRun)
        // One star is italic, two are bold, three are both.
        let matches = character == "*" ? (length == 2 ? run >= 2 : run % 2 == 1) : run >= length
        return matches ? (start - length, end) : nil
    }

    static func toggle(_ marker: String, in source: String, start: Int, end: Int) -> SourceChange {
        let (from, to) = word(in: source, start: start, end: end)
        let length = marker.utf8.count
        if let pair = surrounding(marker, in: source, start: from, end: to) {
            let inner = source.slice(pair.open + length, pair.close)
            return SourceChange(
                ByteRange(offset: pair.open, length: pair.close + length - pair.open), inner,
                selecting: start == end ? 0 : inner.utf8.count)
        }
        let inner = source.slice(from, to)
        let range = ByteRange(offset: from, length: to - from)
        if start == end {
            // Keep the caret where it was in the word, or between an empty pair.
            return SourceChange(range, marker + inner + marker, caret: length + start - from)
        }
        return SourceChange(range, marker + inner + marker, caret: length + inner.utf8.count, selecting: inner.utf8.count)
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
            range, replacement, caret: replacement.utf8.count - 1, selecting: address.utf8.count)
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
            ByteRange(offset: lines[0].start, length: previousEnd - lines[0].start), replacement, caret: newCaret)
    }

    static func block(_ command: PageCommand, in source: String, unit: ActiveUnit, start: Int, end: Int) -> SourceChange? {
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
                let text = source.slice(unit.range.offset, unit.range.upperBound)
                var body = text.split(separator: "\n", omittingEmptySubsequences: false)
                let isFence = { (line: Substring) in line.drop { $0 == " " }.hasPrefix("```") || line.hasPrefix("~~~") }
                guard let first = body.first, isFence(first) else { return nil }
                body.removeFirst()
                if let last = body.last, isFence(last) { body.removeLast() }
                return SourceChange(unit.range, body.joined(separator: "\n"), caret: 0)
            }
            let from = selected[0].start
            let to = selected[selected.count - 1].end
            let text = source.slice(from, to)
            return SourceChange(
                ByteRange(offset: from, length: to - from), "```\n\(text)\n```", caret: 4 + max(0, min(caret, to) - from))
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
