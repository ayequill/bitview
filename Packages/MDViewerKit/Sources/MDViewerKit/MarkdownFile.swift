import Foundation

/// The contents of a Markdown file, decoded so that nothing is lost.
///
/// `text` keeps every code unit of the file apart from the byte order mark: line endings are
/// not normalised and accents are not recomposed. `data(for: text)` therefore returns `data`
/// byte for byte.
///
/// Swift's `String ==` treats composed and decomposed accents as equal, so compare
/// `utf8` or `utf16` views when you need to know whether the bytes would change.
public struct MarkdownFile: Sendable {
    public enum Encoding: Sendable {
        case utf8
        case utf16LittleEndian
        case utf16BigEndian
        case utf32LittleEndian
        case utf32BigEndian
    }

    public enum LineEnding: String, Sendable {
        case lf = "\n"
        case crlf = "\r\n"
        case cr = "\r"
    }

    /// The bytes as read.
    public let data: Data
    public let text: String
    public let encoding: Encoding
    public let hasByteOrderMark: Bool

    /// An empty UTF-8 file, for a new document.
    public init() {
        data = Data()
        text = ""
        encoding = .utf8
        hasByteOrderMark = false
    }

    /// Throws `MarkdownFileError.undecodable` rather than substituting or dropping anything.
    public init(data: Data) throws(MarkdownFileError) {
        let encoding: Encoding
        let markLength: Int
        // UTF-32 LE starts with the UTF-16 LE mark, so it has to be tested first.
        if data.starts(with: Encoding.utf32LittleEndian.byteOrderMark) {
            (encoding, markLength) = (.utf32LittleEndian, 4)
        } else if data.starts(with: Encoding.utf32BigEndian.byteOrderMark) {
            (encoding, markLength) = (.utf32BigEndian, 4)
        } else if data.starts(with: Encoding.utf8.byteOrderMark) {
            (encoding, markLength) = (.utf8, 3)
        } else if data.starts(with: Encoding.utf16LittleEndian.byteOrderMark) {
            (encoding, markLength) = (.utf16LittleEndian, 2)
        } else if data.starts(with: Encoding.utf16BigEndian.byteOrderMark) {
            (encoding, markLength) = (.utf16BigEndian, 2)
        } else {
            // UTF-16 and UTF-32 without a mark are often also valid UTF-8, with zero bytes
            // between the letters. One edit would then misalign everything after it.
            guard !data.contains(0) else { throw .undecodable }
            (encoding, markLength) = (.utf8, 0)
        }
        guard let text = encoding.decode(data.dropFirst(markLength)) else {
            throw .undecodable
        }
        self.data = data
        self.text = text
        self.encoding = encoding
        hasByteOrderMark = markLength > 0
    }

    /// The most frequent line ending in the file, for newly typed lines. LF when there is none.
    public var lineEnding: LineEnding {
        var lf = 0, crlf = 0, cr = 0
        var afterCR = false
        for byte in text.utf8 {
            if byte == 0x0A {
                if afterCR {
                    crlf += 1
                    cr -= 1
                } else {
                    lf += 1
                }
            } else if byte == 0x0D {
                cr += 1
            }
            afterCR = byte == 0x0D
        }
        if crlf > lf, crlf >= cr { return .crlf }
        if cr > lf, cr > crlf { return .cr }
        return .lf
    }

    /// Encodes `text` with this file's encoding and byte order mark.
    public func data(for text: String) -> Data {
        var output = Data()
        if hasByteOrderMark {
            output.append(contentsOf: encoding.byteOrderMark)
        }
        switch encoding {
        case .utf8:
            var text = text
            text.withUTF8 { output.append($0) }
        case .utf16LittleEndian:
            for unit in text.utf16 { output.append(unit.littleEndian) }
        case .utf16BigEndian:
            for unit in text.utf16 { output.append(unit.bigEndian) }
        case .utf32LittleEndian:
            for scalar in text.unicodeScalars { output.append(scalar.value.littleEndian) }
        case .utf32BigEndian:
            for scalar in text.unicodeScalars { output.append(scalar.value.bigEndian) }
        }
        return output
    }
}

public enum MarkdownFileError: LocalizedError {
    case undecodable

    public var errorDescription: String? {
        "The file could not be opened."
    }

    public var failureReason: String? {
        "It is not valid UTF-8, UTF-16 or UTF-32 text, so MD Viewer cannot keep its contents unchanged. The file has not been modified."
    }
}

private extension MarkdownFile.Encoding {
    var byteOrderMark: [UInt8] {
        switch self {
        case .utf8: [0xEF, 0xBB, 0xBF]
        case .utf16LittleEndian: [0xFF, 0xFE]
        case .utf16BigEndian: [0xFE, 0xFF]
        case .utf32LittleEndian: [0xFF, 0xFE, 0x00, 0x00]
        case .utf32BigEndian: [0x00, 0x00, 0xFE, 0xFF]
        }
    }

    /// Strict decoding: `nil` for any ill-formed input.
    func decode(_ bytes: Data) -> String? {
        switch self {
        case .utf8:
            String(validating: bytes, as: UTF8.self)
        case .utf16LittleEndian:
            units(of: bytes, UInt16.init(littleEndian:)).flatMap { String(validating: $0, as: UTF16.self) }
        case .utf16BigEndian:
            units(of: bytes, UInt16.init(bigEndian:)).flatMap { String(validating: $0, as: UTF16.self) }
        case .utf32LittleEndian:
            units(of: bytes, UInt32.init(littleEndian:)).flatMap { String(validating: $0, as: UTF32.self) }
        case .utf32BigEndian:
            units(of: bytes, UInt32.init(bigEndian:)).flatMap { String(validating: $0, as: UTF32.self) }
        }
    }

    private func units<Unit: FixedWidthInteger>(of bytes: Data, _ fromStored: (Unit) -> Unit) -> [Unit]? {
        let size = MemoryLayout<Unit>.size
        guard bytes.count.isMultiple(of: size) else { return nil }
        return bytes.withUnsafeBytes { raw in
            stride(from: 0, to: raw.count, by: size).map {
                fromStored(raw.loadUnaligned(fromByteOffset: $0, as: Unit.self))
            }
        }
    }
}

private extension Data {
    mutating func append<Unit: FixedWidthInteger>(_ unit: Unit) {
        Swift.withUnsafeBytes(of: unit) { append(contentsOf: $0) }
    }
}
