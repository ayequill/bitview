import AppKit
import MDViewerKit

/// The inline Markdown of a source string: where its marks are and what the
/// text between them looks like. Unfinished marks stay plain text.
public struct InlineMarks {

    private(set) var marks: [NSRange] = []
    /// The marks that open and close one another: emphasis, strikethrough and code spans.
    /// A marker character that is in none of these is only text.
    public private(set) var pairs: [(open: NSRange, close: NSRange, character: unichar)] = []
    private(set) var bold: [NSRange] = []
    private(set) var italic: [NSRange] = []
    private(set) var struck: [NSRange] = []
    private(set) var highlighted: [NSRange] = []
    /// Code spans, backticks included.
    private(set) var code: [NSRange] = []
    /// Math between `$`s.
    private(set) var math: [NSRange] = []
    private(set) var linkLabels: [(range: NSRange, address: String)] = []
    /// `(address)` of a link or image.
    private(set) var destinations: [NSRange] = []
    private(set) var tags: [NSRange] = []
    /// Autolinks and footnote references.
    private(set) var linkText: [NSRange] = []
    private(set) var hardBreaks: [NSRange] = []

    private let characters: [unichar]
    private var masked: [Bool]

    /// `skip` holds ranges that are not inline text, such as leading marks.
    public init(_ source: String, masked skip: [NSRange] = []) {
        characters = Array(source.utf16)
        masked = [Bool](repeating: false, count: characters.count)
        for range in skip { mask(range.location, NSMaxRange(range)) }
        scanSpans()
        scanEmphasis()
        scanHardBreaks()
    }

    private mutating func mask(_ from: Int, _ to: Int) {
        for index in from..<min(to, masked.count) { masked[index] = true }
    }

    private func at(_ index: Int) -> unichar {
        index >= 0 && index < characters.count ? characters[index] : 0
    }

    private func isOpen(_ index: Int) -> Bool { index >= 0 && index < characters.count && !masked[index] }

    private static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0 }

    private static func isPunctuation(_ c: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(c) else { return false }
        let character = Character(scalar)
        return character.isPunctuation || character.isSymbol
    }

    private static func isASCIIPunctuation(_ c: unichar) -> Bool {
        (0x21...0x2F).contains(c) || (0x3A...0x40).contains(c) || (0x5B...0x60).contains(c)
            || (0x7B...0x7E).contains(c)
    }

    private func run(of c: unichar, at index: Int) -> Int {
        var count = 0
        while isOpen(index + count), characters[index + count] == c { count += 1 }
        return count
    }

    /// The `]` or `)` matching the opener at `index`, on the same paragraph.
    private func closer(of open: unichar, _ close: unichar, from index: Int) -> Int? {
        var depth = 0
        var i = index
        while i < characters.count {
            let c = characters[i]
            if c == 0x5C { i += 2; continue }
            if !masked[i] {
                if c == open { depth += 1 }
                if c == close {
                    depth -= 1
                    if depth == 0 { return i }
                }
            }
            if c == 0x0A, at(i + 1) == 0x0A { return nil }
            i += 1
        }
        return nil
    }

    private mutating func scanSpans() {
        var i = 0
        while i < characters.count {
            guard isOpen(i) else { i += 1; continue }
            switch characters[i] {
            case 0x5C: // backslash
                if Self.isASCIIPunctuation(at(i + 1)) || at(i + 1) == 0x0A {
                    marks.append(NSRange(location: i, length: 1))
                    mask(i, i + 2)
                    i += 2
                    continue
                }
            case 0x60: // `
                let count = run(of: 0x60, at: i)
                var j = i + count
                var found = false
                while j < characters.count {
                    if characters[j] == 0x60 {
                        let closing = run(of: 0x60, at: j)
                        if closing == count {
                            marks.append(NSRange(location: i, length: count))
                            marks.append(NSRange(location: j, length: count))
                            pairs.append((NSRange(location: i, length: count), NSRange(location: j, length: count), 0x60))
                            code.append(NSRange(location: i, length: j + count - i))
                            mask(i, j + count)
                            i = j + count
                            found = true
                            break
                        }
                        j += max(closing, 1)
                    } else {
                        j += 1
                    }
                }
                if !found { i += count }
                continue
            case 0x3C: // <
                var j = i + 1
                while j < characters.count, characters[j] != 0x3E, characters[j] != 0x3C, characters[j] != 0x0A { j += 1 }
                if j < characters.count, characters[j] == 0x3E, j > i + 1 {
                    let inner = String(decoding: characters[(i + 1)..<j], as: UTF16.self)
                    if !inner.contains(" "), inner.contains("://") || inner.hasPrefix("mailto:") || inner.contains("@") {
                        marks.append(NSRange(location: i, length: 1))
                        marks.append(NSRange(location: j, length: 1))
                        linkText.append(NSRange(location: i + 1, length: j - i - 1))
                        mask(i, j + 1)
                        i = j + 1
                        continue
                    }
                    if let first = inner.first, first.isLetter || first == "/" || first == "!" {
                        tags.append(NSRange(location: i, length: j + 1 - i))
                        mask(i, j + 1)
                        i = j + 1
                        continue
                    }
                }
            case 0x24: // $
                if at(i + 1) != 0x24, at(i - 1) != 0x24, !Self.isSpace(at(i + 1)) {
                    var j = i + 1
                    while j < characters.count, characters[j] != 0x0A {
                        if characters[j] == 0x5C { j += 2; continue }
                        if characters[j] == 0x24 { break }
                        j += 1
                    }
                    if j < characters.count, characters[j] == 0x24, !Self.isSpace(at(j - 1)),
                       !(0x30...0x39).contains(at(j + 1)) {
                        marks.append(NSRange(location: i, length: 1))
                        marks.append(NSRange(location: j, length: 1))
                        math.append(NSRange(location: i + 1, length: j - i - 1))
                        mask(i, j + 1)
                        i = j + 1
                        continue
                    }
                }
            case 0x21, 0x5B: // ! [
                let isImage = characters[i] == 0x21
                let bracket = isImage ? i + 1 : i
                guard at(bracket) == 0x5B, let end = closer(of: 0x5B, 0x5D, from: bracket) else { break }
                if at(bracket + 1) == 0x5E { // [^id]
                    marks.append(NSRange(location: bracket, length: 2))
                    marks.append(NSRange(location: end, length: 1))
                    linkText.append(NSRange(location: bracket + 2, length: max(0, end - bracket - 2)))
                    mask(i, end + 1)
                    i = end + 1
                    continue
                }
                var tail: Int?
                var address = ""
                if at(end + 1) == 0x28, let close = closer(of: 0x28, 0x29, from: end + 1) {
                    tail = close
                    address = String(decoding: characters[(end + 2)..<close], as: UTF16.self)
                } else if at(end + 1) == 0x5B, let close = closer(of: 0x5B, 0x5D, from: end + 1) {
                    tail = close
                }
                guard let tail else { break }
                marks.append(NSRange(location: i, length: bracket + 1 - i))
                marks.append(NSRange(location: end, length: 1))
                destinations.append(NSRange(location: end + 1, length: tail - end))
                if !isImage {
                    linkLabels.append((NSRange(location: bracket + 1, length: end - bracket - 1), address))
                }
                mask(i, bracket + 1)
                mask(end, tail + 1)
                i = bracket + 1
                continue
            default:
                break
            }
            i += 1
        }
    }

    /// CommonMark's delimiter runs, for `*`, `_`, `~~` and `==`.
    private mutating func scanEmphasis() {
        struct Opener {
            var character: unichar
            var start: Int
            var count: Int
        }
        var openers: [Opener] = []
        var i = 0
        while i < characters.count {
            guard isOpen(i) else { i += 1; continue }
            let c = characters[i]
            guard c == 0x2A || c == 0x5F || c == 0x7E || c == 0x3D else {
                // Marks don't reach across a blank line.
                if c == 0x0A, at(i + 1) == 0x0A { openers.removeAll() }
                i += 1
                continue
            }
            let length = run(of: c, at: i)
            let before = at(i - 1), after = at(i + length)
            let leftFlanking = !Self.isSpace(after)
                && (!Self.isPunctuation(after) || Self.isSpace(before) || Self.isPunctuation(before))
            let rightFlanking = !Self.isSpace(before)
                && (!Self.isPunctuation(before) || Self.isSpace(after) || Self.isPunctuation(after))
            var canOpen = leftFlanking
            var canClose = rightFlanking
            if c == 0x5F {
                canOpen = leftFlanking && (!rightFlanking || Self.isPunctuation(before))
                canClose = rightFlanking && (!leftFlanking || Self.isPunctuation(after))
            }
            let needsTwo = c == 0x7E || c == 0x3D
            var start = i
            var count = length
            while canClose, count > 0, let match = openers.lastIndex(where: { $0.character == c }) {
                let used = needsTwo || (count >= 2 && openers[match].count >= 2) ? 2 : 1
                guard count >= used, openers[match].count >= used else { break }
                let open = NSRange(location: openers[match].start + openers[match].count - used, length: used)
                marks.append(open)
                marks.append(NSRange(location: start, length: used))
                pairs.append((open, NSRange(location: start, length: used), c))
                let content = NSRange(location: NSMaxRange(open), length: start - NSMaxRange(open))
                switch c {
                case 0x7E: struck.append(content)
                case 0x3D: highlighted.append(content)
                default: if used == 2 { bold.append(content) } else { italic.append(content) }
                }
                openers[match].count -= used
                openers.removeSubrange((match + 1)...)
                if openers[match].count == 0 { openers.remove(at: match) }
                start += used
                count -= used
            }
            if canOpen, count > 0, !needsTwo || count == 2 {
                openers.append(Opener(character: c, start: start, count: count))
            }
            i += length
        }
    }

    /// Two or more spaces before a newline break the line.
    private mutating func scanHardBreaks() {
        for i in characters.indices where characters[i] == 0x0A {
            var start = i
            if at(start - 1) == 0x0D { start -= 1 }
            let end = start
            while at(start - 1) == 0x20 { start -= 1 }
            if end - start >= 2, start > 0, at(start - 1) != 0x0A {
                hardBreaks.append(NSRange(location: start, length: end - start))
            }
        }
    }

    // MARK: - Styling

    func apply(to text: NSMutableAttributedString, style: TextStyle, renderer: AttributedRenderer) {
        let theme = renderer.theme

        var traits = [UInt8](repeating: 0, count: text.length)
        for range in bold { for i in range.location..<NSMaxRange(range) { traits[i] |= 1 } }
        for range in italic { for i in range.location..<NSMaxRange(range) { traits[i] |= 2 } }
        var start = 0
        while start < traits.count {
            var end = start + 1
            while end < traits.count, traits[end] == traits[start] { end += 1 }
            if traits[start] != 0 {
                let inline = InlineStyle(style: style, color: style.color,
                                         bold: traits[start] & 1 != 0, italic: traits[start] & 2 != 0)
                text.addAttribute(.font, value: inline.font, range: NSRange(location: start, length: end - start))
            }
            start = end
        }
        for range in struck {
            text.addAttributes([
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                .foregroundColor: theme[.textSecondary],
            ], range: range)
        }
        for range in highlighted {
            text.addAttribute(.backgroundColor, value: theme[.findMatch], range: range)
        }

        let codeFont = renderer.codeFont(beside: InlineStyle(style: style, color: style.color))
        for range in code {
            text.addAttributes([
                .font: codeFont,
                QuoinAttribute.inlineBox: InlineBox(
                    color: theme[.inlineCodeBackground], font: codeFont, paddingX: 0,
                    paddingY: theme.blocks.inlineCode.paddingY, radius: theme.blocks.inlineCode.cornerRadius),
            ], range: range)
        }
        for range in math { text.addAttribute(.font, value: codeFont, range: range) }
        for label in linkLabels {
            text.addAttributes([
                .foregroundColor: theme[.link],
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: theme[.linkUnderline],
                .toolTip: "⌘-click to open \(AttributedRenderer.shortAddress(label.address))",
            ], range: label.range)
        }
        for range in linkText { text.addAttribute(.foregroundColor, value: theme[.link], range: range) }
        for range in tags {
            text.addAttributes([.font: codeFont, .foregroundColor: theme[.mark]], range: range)
        }
        for range in destinations {
            let destination = theme[.linkDestination]
            text.addAttributes([.font: destination.font, .foregroundColor: destination.color], range: range)
        }
        // Marks are upright, weight 400, and never struck or underlined.
        for range in marks {
            var inCode = false
            for span in code where NSLocationInRange(range.location, span) { inCode = true }
            text.addAttributes([
                .font: inCode ? codeFont : style.markFont, .foregroundColor: theme[.mark],
            ], range: range)
            text.removeAttribute(.strikethroughStyle, range: range)
        }
        if !hardBreaks.isEmpty {
            let dots = NSAttributedString(string: "··", attributes: [
                .font: style.markFont, .foregroundColor: theme[.mark],
            ])
            for range in hardBreaks { text.addAttribute(QuoinAttribute.hardBreakMarks, value: dots, range: range) }
        }
    }
}
