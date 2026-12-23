import Foundation

/// The part of a document that shows its Markdown while the caret is in it
/// (design spec section 2, "What counts as one block"). A list item without
/// its nested items is one unit; so is a footnote definition, the front
/// matter, an image alone in its paragraph and a run of raw HTML. Everything
/// else is one unit per block.
///
/// Every line of the source belongs to exactly one unit.
public struct ActiveUnit: Equatable, Sendable {

    public enum Kind: Equatable, Sendable {
        case paragraph
        case heading(level: Int)
        /// `number` is the item's ordinal, meaningful when `ordered`.
        case listItem(ordered: Bool, number: Int, task: TaskState?)
        case quote
        case callout(CalloutKind)
        case codeBlock
        case diagram
        case mathBlock
        case table
        case thematicBreak
        /// A paragraph that holds only an image.
        case image
        case html
        case frontMatter
        case footnote(id: String)
        /// Source that renders as nothing: a link reference definition.
        case linkDefinition
        /// An empty line between blocks.
        case blank
    }

    public let kind: Kind
    /// Absolute UTF-8 bytes: whole lines, without the last line terminator.
    /// Nested ranges in the model are relative to `range.offset`.
    public let range: ByteRange
    /// The top-level block holding the unit; nil for a footnote definition, a
    /// link definition and a blank line, which are in no block.
    public let blockID: BlockID?
    public let blockIndex: Int?
    /// For a list item, the item's index in each list from the outermost in.
    public let itemPath: [Int]

    public init(kind: Kind, range: ByteRange, blockID: BlockID? = nil, blockIndex: Int? = nil, itemPath: [Int] = []) {
        self.kind = kind
        self.range = range
        self.blockID = blockID
        self.blockIndex = blockIndex
        self.itemPath = itemPath
    }
}

extension QuoinDocument {

    /// The unit holding a source position (a UTF-8 byte offset; a position at
    /// the end of a line belongs to that line).
    public func activeUnit(at offset: Int) -> ActiveUnit {
        source.withUTF8Buffer { bytes in
            let position = min(max(offset, 0), bytes.count)
            let lineStart = SourceLines.start(of: position, in: bytes)
            let lineEnd = SourceLines.contentEnd(from: lineStart, in: bytes)

            // The last block that starts on or before this line.
            var low = 0, high = blocks.count
            while low < high {
                let mid = (low + high) / 2
                if blocks[mid].range.offset <= lineEnd { low = mid + 1 } else { high = mid }
            }
            if low > 0 {
                let block = blocks[low - 1]
                if lineStart < block.range.upperBound || block.range.offset >= lineStart {
                    for unit in units(of: block, at: low - 1, in: bytes)
                    where unit.range.offset <= lineStart && lineStart <= unit.range.upperBound {
                        return unit
                    }
                }
            }

            if let definition = footnoteDefinitions.first(where: {
                $0.range.offset <= lineStart && lineStart <= $0.range.upperBound
            }) {
                return ActiveUnit(kind: .footnote(id: definition.id), range: definition.range)
            }

            let line = ByteRange(offset: lineStart, length: lineEnd - lineStart)
            if SourceLines.isBlank(line, in: bytes) {
                return ActiveUnit(kind: .blank, range: line)
            }
            return ActiveUnit(kind: .linkDefinition, range: line)
        }
    }

    /// Every unit of one top-level block, in source order.
    public func units(inBlock index: Int) -> [ActiveUnit] {
        source.withUTF8Buffer { units(of: blocks[index], at: index, in: $0) }
    }

    private func units(of block: Block, at index: Int, in bytes: UnsafeBufferPointer<UInt8>) -> [ActiveUnit] {
        let start = SourceLines.start(of: block.range.offset, in: bytes)
        var units: [ActiveUnit] = []

        func append(_ kind: ActiveUnit.Kind, from: Int, to end: Int, trimming: Bool, path: [Int]) {
            var end = SourceLines.contentEnd(ofRangeEnding: end, startingAt: from, in: bytes)
            if trimming {
                end = SourceLines.trimmingBlankLines(from: from, to: end, in: bytes)
            }
            guard end > from || !trimming else { return }
            units.append(ActiveUnit(
                kind: kind, range: ByteRange(offset: from, length: max(0, end - from)),
                blockID: block.id, blockIndex: index, itemPath: path))
        }

        func walk(_ items: [ListItem], ordered: Bool, first: Int, from listStart: Int, to listEnd: Int, path: [Int]) {
            var itemStart = listStart
            for (position, item) in items.enumerated() {
                let itemEnd = position == items.count - 1 ? listEnd : itemStart + item.length
                let kind = ActiveUnit.Kind.listItem(ordered: ordered, number: first + position, task: item.task)
                var cursor = itemStart
                for child in item.blocks {
                    guard case .list(let nested, let nestedOrdered, let nestedFirst) = child.kind else { continue }
                    let nestedStart = SourceLines.start(of: itemStart + child.range.offset, in: bytes)
                    let nestedEnd = itemStart + child.range.upperBound
                    if nestedStart > cursor {
                        append(kind, from: cursor, to: nestedStart, trimming: true, path: path + [position])
                    }
                    walk(nested, ordered: nestedOrdered, first: nestedFirst,
                         from: nestedStart, to: nestedEnd, path: path + [position])
                    cursor = max(cursor, SourceLines.next(after: max(nestedStart, nestedEnd - 1), in: bytes))
                }
                if itemEnd > cursor {
                    append(kind, from: cursor, to: itemEnd, trimming: true, path: path + [position])
                }
                itemStart += item.length
            }
        }

        let end = block.range.upperBound
        switch block.kind {
        case .list(let items, let ordered, let first):
            walk(items, ordered: ordered, first: first, from: start, to: end, path: [])
        case .heading(let level, _, _):
            append(.heading(level: level), from: start, to: end, trimming: true, path: [])
        case .paragraph(let inlines):
            append(inlines.isLoneImage ? .image : .paragraph, from: start, to: end, trimming: true, path: [])
        case .blockQuote:
            append(.quote, from: start, to: end, trimming: true, path: [])
        case .callout(let kind, _):
            append(.callout(kind), from: start, to: end, trimming: true, path: [])
        case .table:
            append(.table, from: start, to: end, trimming: true, path: [])
        case .thematicBreak:
            append(.thematicBreak, from: start, to: end, trimming: true, path: [])
        case .codeBlock:
            append(.codeBlock, from: start, to: end, trimming: false, path: [])
        case .diagram:
            append(.diagram, from: start, to: end, trimming: false, path: [])
        case .mathBlock:
            append(.mathBlock, from: start, to: end, trimming: false, path: [])
        case .htmlBlock:
            append(.html, from: start, to: end, trimming: false, path: [])
        case .frontMatter:
            append(.frontMatter, from: start, to: end, trimming: false, path: [])
        }
        return units
    }
}

extension Array where Element == Inline {
    /// Only an image, apart from white space around it.
    var isLoneImage: Bool {
        var images = 0
        for inline in self {
            switch inline {
            case .image: images += 1
            case .text(let text) where text.allSatisfy(\.isWhitespace): continue
            case .softBreak: continue
            default: return false
            }
        }
        return images == 1
    }
}
