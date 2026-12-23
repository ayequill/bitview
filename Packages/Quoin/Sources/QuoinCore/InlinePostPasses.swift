import Foundation

/// Inline post-passes that run after cmark conversion, following the same
/// philosophy as `MathScanner`: cmark has no extension for these, so Quoin
/// recognizes them itself and degrades to literal text when unbalanced.
enum InlinePostPasses {

    // MARK: - [^id] footnote references

    /// Replaces `[^id]` occurrences in text runs with footnote references.
    /// `ordinals` assigns 1-based numbers in order of first appearance.
    static func spliceFootnoteReferences(
        into inlines: [Inline],
        ordinals: inout [String: Int]
    ) -> [Inline] {
        func ordinal(_ id: String) -> Int {
            if let existing = ordinals[id] { return existing }
            let next = ordinals.count + 1
            ordinals[id] = next
            return next
        }
        var result: [Inline] = []
        for inline in inlines {
            guard case .text(let text) = inline, text.contains("[^") else {
                result.append(inline)
                continue
            }
            var remainder = Substring(text)
            while let open = remainder.range(of: "[^") {
                guard let close = remainder[open.upperBound...].firstIndex(of: "]") else { break }
                let id = String(remainder[open.upperBound..<close])
                guard !id.isEmpty, !id.contains(where: \.isWhitespace) else {
                    // Not a footnote; emit through the bracket and continue.
                    result.append(.text(String(remainder[..<open.upperBound])))
                    remainder = remainder[open.upperBound...]
                    continue
                }
                let before = String(remainder[..<open.lowerBound])
                if !before.isEmpty { result.append(.text(before)) }
                result.append(.footnoteReference(id: id, index: ordinal(id)))
                remainder = remainder[remainder.index(after: close)...]
            }
            if !remainder.isEmpty { result.append(.text(String(remainder))) }
        }
        return result
    }

    // MARK: - Front matter

    /// Splits leading YAML front matter from the source: a bare `---` first
    /// line and a later `---` or `...` line. Unterminated front matter is
    /// ordinary content. Returns the YAML body and the byte length of the
    /// whole block, closing line and its terminator included.
    static func frontMatter(in source: String) -> (yaml: String, byteLength: Int)? {
        source.withUTF8Buffer { bytes in
            guard bytes.count > 3, bytes[0] == 0x2D, bytes[1] == 0x2D, bytes[2] == 0x2D,
                  bytes[3] == 0x0A || bytes[3] == 0x0D
            else { return nil }
            var yaml: [String] = []
            var start = SourceLines.next(after: 0, in: bytes)
            while start < bytes.count {
                let end = SourceLines.contentEnd(from: start, in: bytes)
                let line = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed == "---" || trimmed == "..." {
                    return (yaml.joined(separator: "\n"), SourceLines.next(after: start, in: bytes))
                }
                yaml.append(line)
                start = SourceLines.next(after: start, in: bytes)
            }
            return nil
        }
    }
}
