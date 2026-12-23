/// Line arithmetic over UTF-8 bytes. A line ends at `\n`, `\r\n` or a lone
/// `\r`, as in CommonMark.
enum SourceLines {
    typealias Bytes = UnsafeBufferPointer<UInt8>

    static func isLineStart(_ offset: Int, in bytes: Bytes) -> Bool {
        guard offset > 0 else { return true }
        let previous = bytes[offset - 1]
        if previous == 0x0A { return true }
        return previous == 0x0D && !(offset < bytes.count && bytes[offset] == 0x0A)
    }

    /// The start of the line holding `offset`.
    static func start(of offset: Int, in bytes: Bytes) -> Int {
        var index = min(max(offset, 0), bytes.count)
        while !isLineStart(index, in: bytes) { index -= 1 }
        return index
    }

    /// The end of the line's content: its terminator, or the end of the text.
    static func contentEnd(from offset: Int, in bytes: Bytes) -> Int {
        var index = offset
        while index < bytes.count, bytes[index] != 0x0A, bytes[index] != 0x0D { index += 1 }
        return index
    }

    /// The start of the line after the one holding `offset`.
    static func next(after offset: Int, in bytes: Bytes) -> Int {
        var index = contentEnd(from: offset, in: bytes)
        if index < bytes.count, bytes[index] == 0x0D { index += 1 }
        if index < bytes.count, bytes[index] == 0x0A { index += 1 }
        return index
    }

    /// The content end of the last line a byte range ending at `end` touches.
    static func contentEnd(ofRangeEnding end: Int, startingAt start: Int, in bytes: Bytes) -> Int {
        let end = min(end, bytes.count)
        guard end > start, isLineStart(end, in: bytes), bytes[end - 1] == 0x0A || bytes[end - 1] == 0x0D else {
            return contentEnd(from: end, in: bytes)
        }
        var index = end - 1
        if bytes[index] == 0x0A, index > start, bytes[index - 1] == 0x0D { index -= 1 }
        return index
    }

    static func isBlank(_ range: ByteRange, in bytes: Bytes) -> Bool {
        for index in range.offset..<range.upperBound {
            let byte = bytes[index]
            if byte != 0x20, byte != 0x09, byte != 0x0A, byte != 0x0D { return false }
        }
        return true
    }

    /// `end` moved back over the blank lines that close `start..<end`.
    static func trimmingBlankLines(from start: Int, to end: Int, in bytes: Bytes) -> Int {
        var end = end
        while end > start {
            let line = max(self.start(of: end, in: bytes), start)
            guard isBlank(ByteRange(offset: line, length: end - line), in: bytes) else { break }
            guard line > start else { return start }
            end = line - 1
            if bytes[end] == 0x0A, end > start, bytes[end - 1] == 0x0D { end -= 1 }
        }
        return end
    }
}

extension String {
    /// The string's UTF-8 bytes without copying them when it stores them.
    func withUTF8Buffer<Result>(_ body: (UnsafeBufferPointer<UInt8>) -> Result) -> Result {
        var copy = self
        return copy.withUTF8(body)
    }
}
