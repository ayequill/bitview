/// swift-markdown turns cmark's tree into its own by recursion, one set of
/// stack frames per level, as do the walks over the blocks afterwards. Nothing
/// in cmark limits the depth, so a few dozen levels overflow the 544 KB stack
/// of a background thread. Text nested too deeply therefore has its next
/// opening mark hidden from cmark behind a control character, which it reads
/// as a letter: the rest is plain text in the deepest level allowed. One byte
/// stands for one byte, so no source offset moves, and `restore` puts the mark
/// back in every string taken from the tree.
///
/// Both limits are decided from nearby text only, so that a part of a document
/// parsed alone is limited as the whole is.
enum NestingLimit {
    /// Quotes and lists, counted per line: each `>`, each list marker, and one
    /// for every two columns of indentation in front of them, which is the
    /// least an enclosing list item can take.
    static let containers = 16
    /// Emphasis, strikethrough and bracket openers still open at one point, in
    /// text that also has more closers than this: nothing nests without both.
    static let inlines = 10

    private static let marks = Array(">-+*.)_~[".utf8)
    private static let firstPlaceholder: UInt8 = 0x0E

    /// `input` with the marks that would nest too deeply hidden; nil if none.
    static func apply(to input: String) -> String? {
        var masked: [UInt8] = []
        input.withUTF8Buffer { bytes in
            var scanner = Scanner(bytes: bytes)
            var start = 0
            while start < bytes.count {
                let end = SourceLines.contentEnd(from: start, in: bytes)
                scanner.scan(from: start, to: end)
                start = SourceLines.next(after: end, in: bytes)
            }
            scanner.endStretch()
            masked = scanner.masked
        }
        return masked.isEmpty ? nil : String(decoding: masked, as: UTF8.self)
    }

    static func restore(_ text: String) -> String {
        let placeholders = firstPlaceholder..<(firstPlaceholder + UInt8(marks.count))
        guard text.utf8.contains(where: placeholders.contains) else { return text }
        return String(decoding: text.utf8.map { byte in
            placeholders.contains(byte) ? marks[Int(byte - firstPlaceholder)] : byte
        }, as: UTF8.self)
    }

    private struct Scanner {
        let bytes: UnsafeBufferPointer<UInt8>
        /// A copy of `bytes`, made at the first mark hidden.
        var masked: [UInt8] = []
        // In the current stretch of text: openers not yet closed, every
        // closer, and the openers past the limit.
        private var stars = 0, underscores = 0, tildes = 0, brackets = 0
        private var closers = 0
        private var excess: [Int] = []

        init(bytes: UnsafeBufferPointer<UInt8>) {
            self.bytes = bytes
        }

        private var open: Int { stars + underscores + tildes + brackets }

        private mutating func hide(_ index: Int) {
            guard let mark = NestingLimit.marks.firstIndex(of: bytes[index]) else { return }
            if masked.isEmpty { masked = Array(bytes) }
            masked[index] = NestingLimit.firstPlaceholder + UInt8(mark)
        }

        mutating func endStretch() {
            if closers > NestingLimit.inlines {
                for index in excess { hide(index) }
            }
            excess.removeAll(keepingCapacity: true)
            (stars, underscores, tildes, brackets, closers) = (0, 0, 0, 0, 0)
        }

        private func isSpace(_ index: Int, _ end: Int) -> Bool {
            index >= end || bytes[index] == 0x20 || bytes[index] == 0x09
        }

        /// Only `bytes[from]` and white space to the end of the line, three or
        /// more times: a thematic break, not a row of list markers.
        private func isBreak(from: Int, to end: Int) -> Bool {
            let mark = bytes[from]
            guard mark != UInt8(ascii: "+") else { return false }
            var count = 0
            for index in from..<end {
                if bytes[index] == mark { count += 1 } else if !isSpace(index, end) { return false }
            }
            return count >= 3
        }

        /// The last byte of the list marker at `index`, if there is one.
        private func listMarker(at index: Int, _ end: Int) -> Int? {
            var last = index
            switch bytes[index] {
            case UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*"):
                break
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                while last < end, last - index < 9, bytes[last] &- UInt8(ascii: "0") < 10 { last += 1 }
                guard last < end, bytes[last] == UInt8(ascii: ".") || bytes[last] == UInt8(ascii: ")")
                else { return nil }
            default:
                return nil
            }
            return isSpace(last + 1, end) ? last : nil
        }

        mutating func scan(from start: Int, to end: Int) {
            var index = start
            var depth = 0
            var column = 0, indent = 0
            var startsItem = false
            // Containers.
            while index < end {
                let byte = bytes[index]
                if byte == 0x20 || byte == 0x09 {
                    let width = byte == 0x09 ? 4 - column % 4 : 1
                    column += width
                    indent += width
                    index += 1
                    continue
                }
                if byte == UInt8(ascii: ">") {
                    depth += indent / 2 + 1
                    if depth > NestingLimit.containers {
                        hide(index)
                        break
                    }
                    index += 1
                    column += 1
                    // One space belongs to the marker.
                    if index < end, bytes[index] == 0x20 {
                        index += 1
                        column += 1
                    }
                } else if let last = listMarker(at: index, end), !isBreak(from: index, to: end) {
                    startsItem = true
                    depth += indent / 2 + 1
                    if depth > NestingLimit.containers {
                        hide(last)
                        break
                    }
                    column += last + 1 - index
                    index = last + 1
                    while index < end, bytes[index] == 0x20 || bytes[index] == 0x09 {
                        column += bytes[index] == 0x09 ? 4 - column % 4 : 1
                        index += 1
                    }
                } else {
                    break
                }
                indent = 0
            }
            scanInlines(from: index, to: end, startsItem: startsItem)
        }

        private mutating func scanInlines(from start: Int, to end: Int, startsItem: Bool) {
            guard start < end else { return endStretch() }
            let first = bytes[start]
            // Nothing inline runs from one list item, heading, table row or
            // code fence into the next.
            let heading = first == UInt8(ascii: "#")
            if startsItem || heading || first == UInt8(ascii: "|") { endStretch() }
            if first == UInt8(ascii: "`") || first == UInt8(ascii: "~"),
               start + 2 < end, bytes[start + 1] == first, bytes[start + 2] == first {
                return endStretch()
            }
            if first == UInt8(ascii: "*") || first == UInt8(ascii: "_"), isBreak(from: start, to: end) {
                return endStretch()
            }
            var index = start
            while index < end {
                let byte = bytes[index]
                switch byte {
                case UInt8(ascii: "\\"):
                    index += 2
                case UInt8(ascii: "`"):
                    index = afterCodeSpan(at: index, end)
                case UInt8(ascii: "["):
                    if open < NestingLimit.inlines { brackets += 1 } else { excess.append(index) }
                    index += 1
                case UInt8(ascii: "]"):
                    closers += 1
                    if brackets > 0 { brackets -= 1 }
                    index += 1
                case UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"):
                    var after = index + 1
                    while after < end, bytes[after] == byte { after += 1 }
                    delimiters(byte, index..<after, line: start, end)
                    index = after
                default:
                    index += 1
                }
            }
            if heading { endStretch() }
        }

        /// Past the closing backticks on this line, or past the opening ones.
        private func afterCodeSpan(at start: Int, _ end: Int) -> Int {
            var index = start
            while index < end, bytes[index] == UInt8(ascii: "`") { index += 1 }
            let opening = index - start
            let content = index
            while index < end {
                guard bytes[index] == UInt8(ascii: "`") else {
                    index += 1
                    continue
                }
                let run = index
                while index < end, bytes[index] == UInt8(ascii: "`") { index += 1 }
                if index - run == opening { return index }
            }
            return content
        }

        private mutating func delimiters(_ mark: UInt8, _ run: Range<Int>, line: Int, _ end: Int) {
            // Three or more tildes are never strikethrough.
            if mark == UInt8(ascii: "~"), run.count > 2 { return }
            func isPunctuation(_ index: Int) -> Bool {
                let byte = bytes[index]
                return (0x21...0x2F).contains(byte) || (0x3A...0x40).contains(byte)
                    || (0x5B...0x60).contains(byte) || (0x7B...0x7E).contains(byte)
            }
            let spaceBefore = run.lowerBound == line || isSpace(run.lowerBound - 1, end)
            let spaceAfter = isSpace(run.upperBound, end)
            let punctuationBefore = !spaceBefore && isPunctuation(run.lowerBound - 1)
            let punctuationAfter = !spaceAfter && isPunctuation(run.upperBound)
            let left = !spaceAfter && (!punctuationAfter || spaceBefore || punctuationBefore)
            let right = !spaceBefore && (!punctuationBefore || spaceAfter || punctuationAfter)
            let underscore = mark == UInt8(ascii: "_")
            let canOpen = left && (!underscore || !right || punctuationBefore)
            let canClose = right && (!underscore || !left || punctuationAfter)

            var count = mark == UInt8(ascii: "*") ? stars : underscore ? underscores : tildes
            var length = run.count
            var total = open
            if canClose {
                closers += length
                let closed = min(count, length)
                count -= closed
                total -= closed
                length -= closed
            }
            if canOpen, length > 0 {
                if total + length <= NestingLimit.inlines {
                    count += length
                } else {
                    excess.append(contentsOf: run)
                }
            }
            if mark == UInt8(ascii: "*") {
                stars = count
            } else if underscore {
                underscores = count
            } else {
                tildes = count
            }
        }
    }
}
