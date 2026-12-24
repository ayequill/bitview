import Foundation

// Parsing only around an edit.
//
// The blocks the edit touches are parsed again together with one unchanged
// neighbour on each side (a "window"). If the neighbours come out exactly as
// they were, the parser was in the same state on both sides of the window, so
// everything outside it is still right. In every doubtful case the whole
// document is parsed instead.

extension MarkdownConverter {

    public struct IncrementalParseResult: Sendable {
        public let document: QuoinDocument
        public let inverse: SourceEdit
        public let strategy: ParseStrategy
        /// Units the parser produced for this edit: blocks, with each list
        /// item counted on its own.
        public let parsedUnits: Int
    }

    public static func parseAfterEdit(previous: QuoinDocument, edit: SourceEdit) throws -> IncrementalParseResult {
        var (newSource, inverse) = try edit.apply(to: previous.source)
        newSource.makeContiguousUTF8()
        var incremental = Incremental(previous: previous, edit: edit, source: newSource)
        if let document = incremental.document() {
            return IncrementalParseResult(
                document: document, inverse: inverse, strategy: .incremental,
                parsedUnits: incremental.parsedUnits)
        }
        let document = parse(newSource)
        return IncrementalParseResult(
            document: document, inverse: inverse, strategy: .full,
            parsedUnits: incremental.parsedUnits + unitCount(document.blocks))
    }
}

private func unitCount(_ blocks: [Block]) -> Int {
    blocks.reduce(0) { total, block in
        guard case .list(let items, _, _) = block.kind else { return total + 1 }
        return total + items.reduce(0) { $0 + 1 + unitCount($1.blocks.filter { if case .list = $0.kind { true } else { false } }) }
    }
}

/// A list longer than this is re-parsed item by item.
private let itemWindowThreshold = 2048

private struct Incremental {
    let previous: QuoinDocument
    let edit: SourceEdit
    /// The text after the edit, holding contiguous UTF-8.
    let source: String
    let delta: Int
    var parsedUnits = 0

    init(previous: QuoinDocument, edit: SourceEdit, source: String) {
        self.previous = previous
        self.edit = edit
        self.source = source
        delta = edit.replacement.utf8.count - edit.range.length
    }

    mutating func document() -> QuoinDocument? {
        guard !previous.blocks.isEmpty, previous.hasOrderedBlocks else { return nil }
        // Where macros reach the document's limit, what one formula becomes
        // depends on all those before it: only a full parse knows.
        guard previous.stats.expandedMacroBytes <= EngineLimits.expandedBytes else { return nil }
        return previous.source.withUTF8Buffer { old in
            source.withUTF8Buffer { new in
                guard frontMatterUnaffected(new) else { return nil }
                return inList(old, new) ?? amongBlocks(old, new)
            }
        }
    }

    /// Front matter is decided by the first line and any later closing line.
    private func frontMatterUnaffected(_ new: SourceLines.Bytes) -> Bool {
        let opens = new.count > 3 && new[0] == 0x2D && new[1] == 0x2D && new[2] == 0x2D
            && (new[3] == 0x0A || new[3] == 0x0D)
        guard let first = previous.blocks.first, case .frontMatter = first.kind else { return !opens }
        return opens && edit.range.offset >= first.range.upperBound
    }

    // MARK: - Windows

    /// A stretch of the text, parsed alone. Offsets are relative to its start.
    private struct Window {
        var blocks: [Block]
        var definitions: [(definition: FootnoteDefinition, text: String)]
        var footnoteBlocks: [String: [Block]]
        var references: [String]
        var links: [ReferenceDefinition]
        var stats: DocumentStats
    }

    /// Parses `bytes[start..<end]` as it reads inside the document: with the
    /// link definitions and footnote numbers from outside it.
    private mutating func window(
        _ bytes: SourceLines.Bytes, _ start: Int, _ end: Int, outside: (before: Int, after: Int)
    ) -> Window? {
        let slice = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)
        // Macro definitions apply to the whole document.
        if slice.utf8.contains(0x5C),
           slice.contains("\\newcommand") || slice.contains("\\renewcommand") || slice.contains("\\def") {
            return nil
        }
        var prefix = "", suffix = ""
        if slice.utf8.contains(UInt8(ascii: "[")) {
            let before = previous.referenceDefinitions.filter { $0.offset < outside.before }
            let after = previous.referenceDefinitions.filter { $0.offset >= outside.after }
            if !before.isEmpty { prefix = before.map(\.text).joined(separator: "\n") + "\n\n" }
            if !after.isEmpty { suffix = "\n\n" + after.map(\.text).joined(separator: "\n") }
        }
        var text = prefix + slice + suffix
        text.makeContiguousUTF8()
        var context = MarkdownConverter.Context()
        context.allowsFrontMatter = start == 0
        context.macros = previous.mathMacros
        for footnote in previous.footnotes { context.footnoteOrdinals[footnote.id] = footnote.index }
        var parsed = MarkdownConverter.convert(text, context: context)
        parsedUnits += unitCount(parsed.blocks)

        let skip = prefix.utf8.count
        let length = end - start
        func moved(_ range: ByteRange) -> ByteRange {
            ByteRange(offset: range.offset - skip, length: range.length)
        }
        func moved(_ block: Block) -> Block {
            Block(id: block.id, kind: block.kind, range: moved(block.range))
        }
        let earlierHeadings = previous.outline.prefix { $0.range.offset < start }
        var slugger = Slugger()
        slugger.earlier = { base in
            earlierHeadings.count { $0.slug.hasPrefix(base) && Slugger.base(for: $0.title) == base }
        }
        MarkdownConverter.assignSlugs(&parsed.blocks, slugger: &slugger)
        var occurrences: [Int: Int] = [:]
        let blocks = parsed.blocks.map { moved(MarkdownConverter.identified($0, occurrences: &occurrences)) }
        guard MarkdownConverter.isOrdered(parsed.blocks),
              blocks.allSatisfy({ $0.range.offset >= 0 && $0.range.upperBound <= length })
        else { return nil }
        return Window(
            blocks: blocks,
            definitions: parsed.definitions.map {
                (FootnoteDefinition(id: $0.definition.id, range: moved($0.definition.range)), $0.text)
            },
            footnoteBlocks: parsed.footnotes.definitions.mapValues { blocks in
                var occurrences: [Int: Int] = [:]
                return blocks.map { moved(MarkdownConverter.identified($0, occurrences: &occurrences)) }
            },
            references: parsed.references,
            links: parsed.linkDefinitions.compactMap {
                let offset = $0.offset - skip
                return offset >= 0 && offset < length ? ReferenceDefinition(offset: offset, text: $0.text) : nil
            },
            stats: parsed.stats)
    }

    /// True when `block` of a window starting at `start` is `old`, moved by `shift`.
    private func matches(_ block: Block, at start: Int, _ old: Block, shift: Int) -> Bool {
        block.range.offset + start == old.range.offset + shift
            && block.range.length == old.range.length
            && block.kind == old.kind
    }

    // MARK: - Block windows

    /// Whether the window could be read differently alone than in the
    /// document. A display formula may run from an opener above to a closer
    /// below, as far as a blank line; and formulas are not claimed inside a
    /// code fence, which the formula pre-pass follows from the first line.
    private func formulasMayDiffer(
        _ old: SourceLines.Bytes, _ new: SourceLines.Bytes, _ start: Int, _ end: Int
    ) -> Bool {
        func isDelimiter(_ bytes: SourceLines.Bytes, _ line: Int, _ stop: Int) -> Bool {
            var stop = stop
            while stop > line, bytes[stop - 1] == 0x20 || bytes[stop - 1] == 0x09 { stop -= 1 }
            guard stop - line == 2 else { return false }
            let (a, b) = (bytes[line], bytes[line + 1])
            return (a == UInt8(ascii: "$") && b == UInt8(ascii: "$"))
                || (a == UInt8(ascii: "\\") && (b == UInt8(ascii: "[") || b == UInt8(ascii: "]")))
        }
        /// Calls `body` with each line of `from..<to` until it returns false.
        func lines(_ bytes: SourceLines.Bytes, _ from: Int, _ to: Int, _ body: (Int, Int) -> Bool) {
            var line = from
            while line < to {
                guard body(line, SourceLines.contentEnd(from: line, in: bytes)) else { return }
                line = SourceLines.next(after: line, in: bytes)
            }
        }
        func blank(_ line: Int, _ stop: Int, _ bytes: SourceLines.Bytes) -> Bool {
            SourceLines.isBlank(ByteRange(offset: line, length: stop - line), in: bytes)
        }

        // Delimiters outside the window but with no blank line between.
        var position = start
        while position > 0 {
            let line = SourceLines.start(of: position - 1, in: old)
            let stop = SourceLines.contentEnd(from: line, in: old)
            if blank(line, stop, old) { break }
            if isDelimiter(old, line, stop) { return true }
            position = line
        }
        var found = false
        lines(old, end, old.count) { line, stop in
            found = isDelimiter(old, line, stop)
            return !found && !blank(line, stop, old)
        }
        if found { return true }

        // Inside the window, only a delimiter or a changed fence line matters.
        var delimiters = false
        var fenceLines: [[[UInt8]]] = [[], []]
        for (index, (bytes, stop)) in [(old, end), (new, end + delta)].enumerated() {
            lines(bytes, start, stop) { line, stop in
                if isDelimiter(bytes, line, stop) { delimiters = true }
                var fence = DisplayMathPrescan.Fence()
                let text = UnsafeBufferPointer(rebasing: bytes[line..<stop])
                if fence.consume(text) { fenceLines[index].append(Array(text)) }
                return true
            }
        }
        guard delimiters || (fenceLines[0] != fenceLines[1] && hasFormulas()) else { return false }

        var before = DisplayMathPrescan.Fence()
        lines(old, 0, start) { line, stop in
            _ = before.consume(UnsafeBufferPointer(rebasing: old[line..<stop]))
            return true
        }
        if delimiters, before.isOpen { return true }
        var after = [before, before]
        for (index, (bytes, stop)) in [(old, end), (new, end + delta)].enumerated() {
            lines(bytes, start, stop) { line, stop in
                _ = after[index].consume(UnsafeBufferPointer(rebasing: bytes[line..<stop]))
                return true
            }
        }
        return after[0] != after[1] && hasFormulas()
    }

    private func hasFormulas() -> Bool {
        source.utf8Contains([0x24, 0x24]) || source.utf8Contains([0x5C, 0x5B])
    }

    private mutating func amongBlocks(_ old: SourceLines.Bytes, _ new: SourceLines.Bytes) -> QuoinDocument? {
        let blocks = previous.blocks
        let count = blocks.count
        func lineStart(_ index: Int) -> Int { SourceLines.start(of: blocks[index].range.offset, in: old) }
        /// The last block starting on a line at or before `position`.
        func block(at position: Int) -> Int {
            var low = 0, high = count
            while low < high {
                let mid = (low + high) / 2
                if lineStart(mid) <= position { low = mid + 1 } else { high = mid }
            }
            return max(0, low - 1)
        }
        let first = block(at: edit.range.offset)
        let last = block(at: edit.range.upperBound)
        // The unchanged neighbours, each on lines of its own.
        var before = first - 1
        while before >= 0, lineStart(before) == lineStart(first) { before -= 1 }
        var after = last + 1
        while after < count, lineStart(after) == lineStart(last) { after += 1 }
        while after + 1 < count, lineStart(after + 1) == lineStart(after) { after += 1 }

        let lower = max(before, 0)
        let upper = min(after, count - 1)
        let start = lower == 0 ? 0 : lineStart(lower)
        let end = upper + 1 < count ? lineStart(upper + 1) : old.count
        let newEnd = end + delta
        guard start <= edit.range.offset, edit.range.upperBound <= end,
              newEnd == new.count || SourceLines.isLineStart(newEnd, in: new),
              !formulasMayDiffer(old, new, start, end),
              let oldWindow = window(old, start, end, outside: (start, end)),
              oldWindow.blocks.count == upper - lower + 1,
              zip(oldWindow.blocks, blocks[lower...upper]).allSatisfy({ matches($0, at: start, $1, shift: 0) }),
              let newWindow = window(new, start, newEnd, outside: (start, end))
        else { return nil }

        let hasBefore = before >= 0
        let hasAfter = after < count
        guard newWindow.blocks.count >= (hasBefore ? 1 : 0) + (hasAfter ? 1 : 0) else { return nil }
        if hasBefore, !matches(newWindow.blocks[0], at: start, blocks[lower], shift: 0) { return nil }
        if hasAfter, !matches(newWindow.blocks[newWindow.blocks.count - 1], at: start, blocks[upper], shift: delta) {
            return nil
        }

        var result: [Block] = []
        result.reserveCapacity(count - (upper - lower + 1) + newWindow.blocks.count)
        result.append(contentsOf: blocks[..<lower])
        for block in newWindow.blocks {
            result.append(Block(
                id: block.id, kind: block.kind,
                range: ByteRange(offset: block.range.offset + start, length: block.range.length)))
        }
        for block in blocks[(upper + 1)...] {
            result.append(Block(
                id: block.id, kind: block.kind,
                range: ByteRange(offset: block.range.offset + delta, length: block.range.length)))
        }
        renumber(&result, from: lower, hashes: Set(blocks[lower...upper].map(\.id.contentHash))
            .union(newWindow.blocks.map(\.id.contentHash)))

        return document(
            blocks: result, changed: lower..<(lower + newWindow.blocks.count), region: (start, end),
            window: (start, end), old: oldWindow, new: newWindow, bytes: (old, new))
    }

    /// Occurrences count the blocks before with the same content.
    private func renumber(_ blocks: inout [Block], from: Int, hashes: Set<Int>) {
        var seen: [Int: Int] = [:]
        for index in blocks.indices {
            let id = blocks[index].id
            guard hashes.contains(id.contentHash) else { continue }
            let occurrence = seen[id.contentHash, default: 0]
            seen[id.contentHash] = occurrence + 1
            guard index >= from, occurrence != id.occurrence else { continue }
            blocks[index] = Block(
                id: BlockID(contentHash: id.contentHash, occurrence: occurrence),
                kind: blocks[index].kind, range: blocks[index].range)
        }
    }

    // MARK: - Item windows

    /// The same idea inside one long list: parse the edited items with one
    /// unchanged item on each side.
    private mutating func inList(_ old: SourceLines.Bytes, _ new: SourceLines.Bytes) -> QuoinDocument? {
        let blocks = previous.blocks
        var low = 0, high = blocks.count
        while low < high {
            let mid = (low + high) / 2
            if blocks[mid].range.offset <= edit.range.offset { low = mid + 1 } else { high = mid }
        }
        guard low > 0 else { return nil }
        let index = low - 1
        let list = blocks[index]
        guard list.range.length > itemWindowThreshold, edit.range.upperBound <= list.range.upperBound,
              case .list(let items, let ordered, let first) = list.kind, items.count >= 4
        else { return nil }

        let listStart = SourceLines.start(of: list.range.offset, in: old)
        var starts: [Int] = []
        starts.reserveCapacity(items.count)
        var position = listStart
        for item in items {
            starts.append(position)
            position += item.length
        }
        func item(at position: Int) -> Int {
            var low = 0, high = starts.count
            while low < high {
                let mid = (low + high) / 2
                if starts[mid] <= position { low = mid + 1 } else { high = mid }
            }
            return low - 1
        }
        let from = item(at: edit.range.offset)
        let to = item(at: edit.range.upperBound)
        guard from >= 1, to + 2 < items.count else { return nil }

        let start = starts[from - 1]
        let end = starts[to + 2]
        let newEnd = end + delta
        guard SourceLines.isLineStart(newEnd, in: new),
              !formulasMayDiffer(old, new, start, end),
              let oldWindow = window(old, start, end, outside: (start, end)),
              let oldItems = listItems(of: oldWindow, ordered: ordered),
              oldItems.count == to - from + 3,
              oldItems.dropLast().elementsEqual(items[(from - 1)...to]),
              same(oldItems[oldItems.count - 1], items[to + 1]),
              let newWindow = window(new, start, newEnd, outside: (start, end)),
              let newItems = listItems(of: newWindow, ordered: ordered),
              newItems.count >= 2,
              newItems[0] == items[from - 1],
              same(newItems[newItems.count - 1], items[to + 1]),
              start + newItems.dropLast().reduce(0, { $0 + $1.length }) == starts[to + 1] + delta
        else { return nil }

        var spliced = Array(items[..<from])
        spliced.append(contentsOf: newItems[1..<(newItems.count - 1)])
        spliced.append(contentsOf: items[(to + 1)...])
        let kind = BlockKind.list(items: spliced, ordered: ordered, start: first)
        var result = blocks
        result[index] = Block(
            id: BlockID(contentHash: MarkdownConverter.contentHash(for: kind), occurrence: 0), kind: kind,
            range: ByteRange(offset: list.range.offset, length: list.range.length + delta))
        for later in (index + 1)..<result.count {
            let block = result[later]
            result[later] = Block(
                id: block.id, kind: block.kind,
                range: ByteRange(offset: block.range.offset + delta, length: block.range.length))
        }
        renumber(&result, from: index, hashes: [list.id.contentHash, result[index].id.contentHash])

        return document(
            blocks: result, changed: index..<(index + 1), region: (listStart, list.range.upperBound),
            window: (start, end), old: oldWindow, new: newWindow, bytes: (old, new))
    }

    private func listItems(of window: Window, ordered: Bool) -> [ListItem]? {
        guard window.blocks.count == 1,
              case .list(let items, ordered, _) = window.blocks[0].kind
        else { return nil }
        return items
    }

    /// Equal apart from the length, which the end of a window cuts short.
    private func same(_ a: ListItem, _ b: ListItem) -> Bool {
        a.blocks == b.blocks && a.task == b.task && a.taskMarkerRange == b.taskMarkerRange
    }

    // MARK: - Assembly

    /// Joins the new window with what the previous document knew outside it.
    /// `region` is the old bytes the `changed` blocks replace; `window` is the
    /// old bytes that were parsed.
    private func document(
        blocks: [Block], changed: Range<Int>, region: (start: Int, end: Int),
        window: (start: Int, end: Int), old: Window, new: Window,
        bytes: (old: SourceLines.Bytes, new: SourceLines.Bytes)
    ) -> QuoinDocument? {
        // Footnote numbers follow the order of references, and the notes
        // follow their definitions; neither may change here. The text of a
        // note may, when its id is defined once.
        let noted = new.definitions.map(\.definition.id)
        let definedOnce = Set(noted).count == noted.count && noted.allSatisfy { id in
            previous.footnoteDefinitions.count { $0.id == id } == 1
        }
        guard old.references == new.references,
              old.definitions.map(\.definition.id) == noted,
              definedOnce || old.definitions.map(\.text) == new.definitions.map(\.text)
        else { return nil }

        let replaced = previous.outline.filter { $0.range.offset >= region.start && $0.range.offset < region.end }
        let added = MarkdownConverter.outline(of: blocks[changed], in: bytes.new)
        // A heading added or removed renumbers later ones with the same slug.
        var balance: [String: Int] = [:]
        for heading in replaced { balance[Slugger.base(for: heading.title), default: 0] += 1 }
        for heading in added { balance[Slugger.base(for: heading.title), default: 0] -= 1 }
        let moved = Set(balance.filter { $0.value != 0 }.keys)
        if !moved.isEmpty,
           previous.outline.contains(where: {
               $0.range.offset >= window.end && moved.contains(Slugger.base(for: $0.title))
           }) {
            return nil
        }
        var outline = previous.outline.filter { $0.range.offset < region.start }
        outline.append(contentsOf: added)
        for heading in previous.outline where heading.range.offset >= region.end {
            outline.append(HeadingInfo(
                id: heading.id, level: heading.level, title: heading.title, slug: heading.slug,
                range: ByteRange(offset: heading.range.offset + delta, length: heading.range.length)))
        }

        func shifted(_ range: ByteRange, by amount: Int) -> ByteRange {
            ByteRange(offset: range.offset + amount, length: range.length)
        }
        let footnotes = previous.footnotes.map { footnote in
            if definedOnce, noted.contains(footnote.id) {
                let blocks = (new.footnoteBlocks[footnote.id] ?? []).map {
                    Block(id: $0.id, kind: $0.kind, range: shifted($0.range, by: window.start))
                }
                return Footnote(id: footnote.id, index: footnote.index, blocks: blocks)
            }
            let first = footnote.blocks.first?.range
            // A placeholder for a missing note is nowhere.
            guard let first, first.length > 0, first.offset >= window.start else { return footnote }
            let blocks: [Block]
            if first.offset >= window.end {
                blocks = footnote.blocks.map {
                    Block(id: $0.id, kind: $0.kind, range: shifted($0.range, by: delta))
                }
            } else {
                blocks = new.footnoteBlocks[footnote.id]?.map {
                    Block(id: $0.id, kind: $0.kind, range: shifted($0.range, by: window.start))
                } ?? footnote.blocks
            }
            return Footnote(id: footnote.id, index: footnote.index, blocks: blocks)
        }
        var definitions = previous.footnoteDefinitions.filter { $0.range.offset < window.start }
        definitions += new.definitions.map {
            FootnoteDefinition(id: $0.definition.id, range: shifted($0.definition.range, by: window.start))
        }
        definitions += previous.footnoteDefinitions.filter { $0.range.offset >= window.end }.map {
            FootnoteDefinition(id: $0.id, range: shifted($0.range, by: delta))
        }
        var links = previous.referenceDefinitions.filter { $0.offset < window.start }
        links += new.links.map { ReferenceDefinition(offset: $0.offset + window.start, text: $0.text) }
        links += previous.referenceDefinitions.filter { $0.offset >= window.end }.map {
            ReferenceDefinition(offset: $0.offset + delta, text: $0.text)
        }

        var stats = previous.stats
        stats.add(new.stats)
        stats.subtract(old.stats)
        guard stats.expandedMacroBytes <= EngineLimits.expandedBytes else { return nil }
        // Both ends of a window are line boundaries, so no character spans them.
        func characters(_ bytes: SourceLines.Bytes, _ end: Int) -> Int {
            String(decoding: UnsafeBufferPointer(rebasing: bytes[window.start..<end]), as: UTF8.self).count
        }
        stats.characterCount += characters(bytes.new, window.end + delta) - characters(bytes.old, window.end)

        return QuoinDocument(
            source: source, blocks: blocks, outline: outline, footnotes: footnotes,
            footnoteDefinitions: definitions, stats: stats,
            referenceDefinitions: links, mathMacros: previous.mathMacros, hasOrderedBlocks: true)
    }
}

extension DocumentStats {
    /// The counters that add up over parts of a document.
    private static var additive: [WritableKeyPath<DocumentStats, Int>] {
        [\.headingCount, \.paragraphCount, \.linkCount, \.imageCount, \.codeBlockCount,
         \.tableCount, \.mathCount, \.diagramCount, \.taskTotal, \.taskDone, \.expandedMacroBytes]
    }

    mutating func add(_ other: DocumentStats) {
        for path in Self.additive { self[keyPath: path] += other[keyPath: path] }
    }

    mutating func subtract(_ other: DocumentStats) {
        for path in Self.additive { self[keyPath: path] -= other[keyPath: path] }
    }
}
