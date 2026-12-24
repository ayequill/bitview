import Foundation
import Markdown
// Math parsing + macro expansion happen at parse time (unlike mermaid,
// which parses in QuoinRender), so this file uses VinculumLayout directly.
import VinculumLayout

/// Parses markdown source into an immutable `QuoinDocument`.
///
/// Pipeline: cmark-gfm (via swift-markdown) → `Block` tree with a UTF-8
/// source map → two post-passes folded into the walk: math extraction
/// (`$…$`, `$$…$$`, and ```math fences) and mermaid fence detection.
/// Editing re-parses only around the edit (`IncrementalParse.swift`).
public enum MarkdownConverter {

    public enum ParseStrategy: Equatable, Sendable {
        case full
        /// Only the blocks around the edit were parsed.
        case incremental
    }

    /// What surrounds the text being parsed, when it is part of a document.
    struct Context {
        var allowsFrontMatter = true
        /// Nil collects the macros from the text itself.
        var macros: MathMacroTable?
        /// Footnote numbers already given out.
        var footnoteOrdinals: [String: Int] = [:]
    }

    /// A parse before ids, outline and footnote numbering are fixed.
    struct Parsed {
        var blocks: [Block]
        /// Absolute ranges of `[^id]:` definitions, in source order.
        var definitions: [(definition: FootnoteDefinition, text: String)]
        var footnotes: FootnoteCollector
        /// Every footnote reference, in order.
        var references: [String]
        var linkDefinitions: [ReferenceDefinition]
        var macros: MathMacroTable
        /// Additive counters; `characterCount` and `footnoteCount` are unset.
        var stats: DocumentStats
    }

    public static func parse(_ source: String) -> QuoinDocument {
        var source = source
        source.makeContiguousUTF8()
        var watch = PhaseTrace.parseEnabled ? PhaseTrace.Stopwatch() : nil
        var parsed = convert(source, context: Context())
        watch?.lap("parse")
        var slugger = Slugger()
        assignSlugs(&parsed.blocks, slugger: &slugger)
        var occurrences: [Int: Int] = [:]
        let blocks = parsed.blocks.map { identified($0, occurrences: &occurrences) }
        // Counted per note, so ids do not depend on the order of the notes.
        parsed.footnotes.definitions = parsed.footnotes.definitions.mapValues { definition in
            var occurrences: [Int: Int] = [:]
            return definition.map { identified($0, occurrences: &occurrences) }
        }
        let footnotes = parsed.footnotes.gather { id in
            let kind = BlockKind.paragraph(inlines: [.text("Missing footnote: \(id)")])
            let block = Block(id: BlockID(contentHash: 0, occurrence: 0), kind: kind,
                              range: ByteRange(offset: 0, length: 0))
            var occurrences: [Int: Int] = [:]
            return [identified(block, occurrences: &occurrences)]
        }
        var stats = parsed.stats
        stats.characterCount = source.count
        stats.footnoteCount = footnotes.count
        let outline = source.withUTF8Buffer { self.outline(of: blocks, in: $0) }
        watch?.lap("identity/outline")
        watch?.emit("parse.initial")
        return QuoinDocument(
            source: source,
            blocks: blocks,
            outline: outline,
            footnotes: footnotes,
            footnoteDefinitions: parsed.definitions.map(\.definition),
            stats: stats,
            referenceDefinitions: parsed.linkDefinitions,
            mathMacros: parsed.macros,
            hasOrderedBlocks: isOrdered(blocks)
        )
    }

    /// Every block has a place, after the one before it.
    static func isOrdered(_ blocks: [Block]) -> Bool {
        var previous = -1
        for block in blocks {
            guard block.range.length > 0, block.range.offset > previous else { return false }
            previous = block.range.offset
        }
        return true
    }

    /// Parses `source` without giving its blocks identity. `source` must hold
    /// contiguous UTF-8.
    static func convert(_ source: String, context: Context) -> Parsed {
        var parseInput = source
        var baseOffset = 0
        var frontMatterYAML: String?
        // YAML front matter is split off before cmark sees the source; all
        // ranges downstream are shifted back to absolute source offsets.
        if context.allowsFrontMatter, let front = InlinePostPasses.frontMatter(in: source) {
            frontMatterYAML = front.yaml
            baseOffset = front.byteLength
            parseInput = String(decoding: Array(source.utf8)[baseOffset...], as: UTF8.self)
        }
        var builder = Builder(source: source, parseInput: parseInput, baseOffset: baseOffset)
        builder.footnotes.ordinals = context.footnoteOrdinals
        // A macro used before its definition still resolves (document scope).
        // Every definition begins with a backslash.
        if let macros = context.macros {
            builder.macroTable = macros
        } else if source.utf8.contains(0x5C) {
            builder.macroTable = MathMacros.collectDefinitions(from: source)
        }

        var blocks: [Block] = []
        if let frontMatterYAML {
            blocks.append(builder.makeBlock(
                kind: .frontMatter(yaml: frontMatterYAML),
                range: ByteRange(offset: 0, length: baseOffset)
            ))
        }
        // Standalone display-math spans are claimed from the raw source
        // BEFORE cmark: a setext-lookalike interior line (bare `=`, `---`)
        // would otherwise tear the span into paragraph + phantom heading +
        // orphan tail. cmark sees each span as a paragraph of `x`s of the
        // same size, so it still reads one document and every offset holds.
        var spans = DisplayMathPrescan.spans(in: parseInput)
        // cmark reads a one-word footnote definition as a link definition and
        // would then turn every `[^id]` into a link, so it gets to see no
        // colon there. The builder puts back any it took for text.
        let noteInput = maskingNotes(in: parseInput)
        builder.hasMaskedColons = noteInput != nil
        var document: Markdown.Document
        var plain: [ByteRange]
        while true {
            let base = noteInput ?? parseInput
            let input = spans.isEmpty ? base : masking(spans, in: base)
            (document, plain) = builder.parse(input)
            if spans.isEmpty { break }
            // A span cmark reads as part of something else is not claimed.
            let lines = LineIndex(source: input)
            let paragraphs = Set(document.children.compactMap { child in
                child is Markdown.Paragraph ? lines.byteRange(of: child.range) : nil
            })
            let claimed = spans.filter { paragraphs.contains($0.range) }
            if claimed.count == spans.count { break }
            spans = claimed
        }
        for span in spans { builder.formulas[baseOffset + span.range.offset] = span.latex }
        blocks.append(contentsOf: builder.convert(children: document.children))
        if !plain.isEmpty {
            for range in plain {
                blocks.append(builder.plainBlock(ByteRange(offset: baseOffset + range.offset, length: range.length)))
            }
            blocks.sort { $0.range.offset < $1.range.offset }
        }
        source.withUTF8Buffer { bytes in
            // cmark can end a setext heading past the line the next block
            // starts on.
            for index in blocks.indices.dropLast() {
                let block = blocks[index]
                let next = SourceLines.start(of: blocks[index + 1].range.offset, in: bytes)
                guard block.range.upperBound > next, next > block.range.offset else { continue }
                let end = SourceLines.contentEnd(ofRangeEnding: next, startingAt: block.range.offset, in: bytes)
                blocks[index] = Block(
                    id: block.id, kind: block.kind,
                    range: ByteRange(offset: block.range.offset, length: end - block.range.offset))
            }
            // Ranges inside a quote are relative to its first line.
            for index in blocks.indices {
                let block = blocks[index]
                switch block.kind {
                case .blockQuote, .callout:
                    let start = SourceLines.start(of: block.range.offset, in: bytes)
                    blocks[index] = Block(
                        id: block.id, kind: shifted(block.kind, by: -start, quoted: false), range: block.range)
                default:
                    break
                }
            }
        }
        let linkDefinitions = scanDefinitions(source, blocks: blocks)
        return Parsed(
            blocks: blocks, definitions: builder.definitions, footnotes: builder.footnotes,
            references: builder.references, linkDefinitions: linkDefinitions,
            macros: builder.macroTable, stats: builder.stats)
    }

    private static func masking(_ spans: [DisplayMathPrescan.Span], in source: String) -> String {
        var bytes = Array(source.utf8)
        for span in spans {
            for index in span.range.offset..<span.range.upperBound
            where bytes[index] != 0x0A && bytes[index] != 0x0D {
                bytes[index] = UInt8(ascii: "x")
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // MARK: - Definitions

    /// Stands in for the colon of a footnote definition while cmark reads it.
    private static let maskedColon: UInt8 = 0x1A

    /// `input` with the colon of every `[^id]:` line masked; nil if none is.
    private static func maskingNotes(in input: String) -> String? {
        guard input.utf8Contains([UInt8(ascii: "["), UInt8(ascii: "^")]) else { return nil }
        var colons: [Int] = []
        input.withUTF8Buffer { bytes in
            var start = 0
            while start < bytes.count {
                let end = SourceLines.contentEnd(from: start, in: bytes)
                defer { start = SourceLines.next(after: start, in: bytes) }
                var cursor = start
                while cursor < end, cursor - start < 3, bytes[cursor] == 0x20 { cursor += 1 }
                guard cursor + 1 < end, bytes[cursor] == UInt8(ascii: "["), bytes[cursor + 1] == UInt8(ascii: "^")
                else { continue }
                var close = cursor + 2
                while close < end, bytes[close] != UInt8(ascii: "]") { close += 1 }
                if close + 1 < end, bytes[close + 1] == UInt8(ascii: ":") { colons.append(close + 1) }
            }
        }
        guard !colons.isEmpty else { return nil }
        var bytes = Array(input.utf8)
        for colon in colons { bytes[colon] = maskedColon }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Link reference definitions, which cmark consumes without a trace.
    private static func scanDefinitions(_ source: String, blocks: [Block]) -> [ReferenceDefinition] {
        var links: [ReferenceDefinition] = []
        source.withUTF8Buffer { bytes in
            var lineStart = 0
            var blockIndex = 0
            // Inside a paragraph that has only had definitions so far.
            var leading = -1
            while lineStart < bytes.count {
                let end = SourceLines.contentEnd(from: lineStart, in: bytes)
                var next = SourceLines.next(after: lineStart, in: bytes)
                defer { lineStart = next }
                // The last block starting on or before this line.
                while blockIndex + 1 < blocks.count, blocks[blockIndex + 1].range.offset <= end {
                    blockIndex += 1
                }
                var covered = false
                var opensParagraph = false
                if blockIndex < blocks.count, blocks[blockIndex].range.offset <= end,
                   blocks[blockIndex].range.upperBound > lineStart || blocks[blockIndex].range.offset >= lineStart {
                    covered = true
                    // Definitions can lead a paragraph, or what a setext
                    // underline then makes a heading.
                    switch blocks[blockIndex].kind {
                    case .paragraph, .heading:
                        opensParagraph = blocks[blockIndex].range.offset >= lineStart || leading == blockIndex
                    default:
                        break
                    }
                }
                guard !covered || opensParagraph else { continue }
                var cursor = lineStart
                while cursor < end, cursor - lineStart < 3, bytes[cursor] == 0x20 { cursor += 1 }
                guard cursor < end, bytes[cursor] == UInt8(ascii: "[") else { continue }
                var close = cursor + 1
                while close < end, bytes[close] != UInt8(ascii: "]") {
                    close += bytes[close] == UInt8(ascii: "\\") ? 2 : 1
                }
                guard close > cursor + 1, close + 1 < end, bytes[close] == UInt8(ascii: "]"),
                      bytes[close + 1] == UInt8(ascii: ":")
                else { continue }
                // A footnote definition is not a link definition.
                if bytes[cursor + 1] == UInt8(ascii: "^") { continue }
                func line(_ from: Int, _ to: Int) -> String {
                    String(decoding: UnsafeBufferPointer(rebasing: bytes[from..<to]), as: UTF8.self)
                }
                func firstByte(from: Int) -> UInt8? {
                    var index = from
                    let stop = SourceLines.contentEnd(from: from, in: bytes)
                    while index < stop, bytes[index] == 0x20 || bytes[index] == 0x09 { index += 1 }
                    return index < stop ? bytes[index] : nil
                }
                var text = line(cursor, end)
                // The address, then a title, may each take the next line.
                var rest = close + 2
                while rest < end, bytes[rest] == 0x20 || bytes[rest] == 0x09 { rest += 1 }
                if rest == end, next < bytes.count, firstByte(from: next) != nil {
                    text += "\n" + line(next, SourceLines.contentEnd(from: next, in: bytes))
                    next = SourceLines.next(after: next, in: bytes)
                }
                if next < bytes.count, let byte = firstByte(from: next),
                   byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") || byte == UInt8(ascii: "(") {
                    text += "\n" + line(next, SourceLines.contentEnd(from: next, in: bytes))
                    next = SourceLines.next(after: next, in: bytes)
                }
                links.append(ReferenceDefinition(offset: lineStart, text: text))
                leading = covered ? blockIndex : -1
            }
        }
        return links
    }

    // MARK: - Identity

    static func contentHash(for kind: BlockKind) -> Int {
        var hasher = Hasher()
        hasher.combine(kind)
        return hasher.finalize()
    }

    /// Gives `block` and everything in it an id. Occurrences count blocks with
    /// equal content; the nested ones are counted within their unit.
    static func identified(_ block: Block, occurrences: inout [Int: Int]) -> Block {
        var nested: [Int: Int] = [:]
        let kind = identified(block.kind, occurrences: &nested)
        let hash = contentHash(for: kind)
        let occurrence = occurrences[hash, default: 0]
        occurrences[hash] = occurrence + 1
        return Block(id: BlockID(contentHash: hash, occurrence: occurrence), kind: kind, range: block.range)
    }

    private static func identified(_ kind: BlockKind, occurrences: inout [Int: Int]) -> BlockKind {
        switch kind {
        case .list(let items, let ordered, let start):
            return .list(items: identified(items), ordered: ordered, start: start)
        case .blockQuote(let children):
            return .blockQuote(children: children.map { identified($0, occurrences: &occurrences) })
        case .callout(let callout, let children):
            return .callout(kind: callout, children: children.map { identified($0, occurrences: &occurrences) })
        default:
            return kind
        }
    }

    private static func identified(_ items: [ListItem]) -> [ListItem] {
        items.map { item in
            var occurrences: [Int: Int] = [:]
            return ListItem(
                blocks: item.blocks.map { identified($0, occurrences: &occurrences) },
                task: item.task, taskMarkerRange: item.taskMarkerRange, length: item.length)
        }
    }

    // MARK: - Relative ranges

    /// Moves the ranges inside `kind` that belong to the same unit by `delta`.
    /// The items of a list are units of their own unless the list is `quoted`.
    static func shifted(_ kind: BlockKind, by delta: Int, quoted: Bool) -> BlockKind {
        func move(_ block: Block, quoted: Bool) -> Block {
            Block(id: block.id, kind: shifted(block.kind, by: delta, quoted: quoted),
                  range: shifted(block.range, by: delta))
        }
        switch kind {
        case .list(let items, let ordered, let start) where quoted:
            return .list(
                items: items.map { item in
                    ListItem(
                        blocks: item.blocks.map { move($0, quoted: true) },
                        task: item.task,
                        taskMarkerRange: item.taskMarkerRange.map {
                            ByteRange(offset: $0.offset + delta, length: $0.length)
                        },
                        length: item.length)
                },
                ordered: ordered, start: start)
        case .blockQuote(let children):
            return .blockQuote(children: children.map { move($0, quoted: true) })
        case .callout(let callout, let children):
            return .callout(kind: callout, children: children.map { move($0, quoted: true) })
        default:
            return kind
        }
    }

    /// cmark loses some blocks' positions; those stay at zero.
    static func shifted(_ range: ByteRange, by delta: Int) -> ByteRange {
        range.length == 0 ? ByteRange(offset: 0, length: 0) : ByteRange(offset: range.offset + delta, length: range.length)
    }

    // MARK: - Headings

    /// Gives every heading in `blocks` its slug, in document order.
    static func assignSlugs(_ blocks: inout [Block], slugger: inout Slugger) {
        for index in blocks.indices where mayHoldHeading(blocks[index].kind) {
            blocks[index] = Block(
                id: blocks[index].id, kind: slugged(blocks[index].kind, slugger: &slugger),
                range: blocks[index].range)
        }
    }

    private static func mayHoldHeading(_ kind: BlockKind) -> Bool {
        switch kind {
        case .heading, .list, .blockQuote, .callout: return true
        default: return false
        }
    }

    private static func slugged(_ kind: BlockKind, slugger: inout Slugger) -> BlockKind {
        func child(_ block: Block) -> Block {
            Block(id: block.id, kind: slugged(block.kind, slugger: &slugger), range: block.range)
        }
        switch kind {
        case .heading(let level, let inlines, _):
            let slug = slugger.slug(for: inlines.plainText.trimmingCharacters(in: .whitespaces))
            return .heading(level: level, inlines: inlines, slug: slug)
        case .list(let items, let ordered, let start):
            return .list(
                items: items.map { item in
                    ListItem(
                        blocks: item.blocks.map(child), task: item.task,
                        taskMarkerRange: item.taskMarkerRange, length: item.length)
                },
                ordered: ordered, start: start)
        case .blockQuote(let children):
            return .blockQuote(children: children.map(child))
        case .callout(let callout, let children):
            return .callout(kind: callout, children: children.map(child))
        default:
            return kind
        }
    }

    /// The headings in `blocks`, in order, with absolute ranges.
    static func outline<Blocks: Sequence<Block>>(
        of blocks: Blocks, in bytes: UnsafeBufferPointer<UInt8>
    ) -> [HeadingInfo] {
        var outline: [HeadingInfo] = []
        func visit(_ block: Block, range: ByteRange, unit: Int, quoted: Bool) {
            func child(_ block: Block, unit: Int, quoted: Bool) {
                visit(block, range: ByteRange(offset: unit + block.range.offset, length: block.range.length),
                      unit: unit, quoted: quoted)
            }
            switch block.kind {
            case .heading(let level, let inlines, let slug):
                outline.append(HeadingInfo(
                    id: block.id, level: level,
                    title: inlines.plainText.trimmingCharacters(in: .whitespaces),
                    slug: slug, range: range))
            case .list(let items, _, _):
                var itemStart = SourceLines.start(of: range.offset, in: bytes)
                for item in items {
                    for block in item.blocks { child(block, unit: quoted ? unit : itemStart, quoted: quoted) }
                    itemStart += item.length
                }
            case .blockQuote(let children), .callout(_, let children):
                for block in children { child(block, unit: unit, quoted: true) }
            default:
                break
            }
        }
        for block in blocks where mayHoldHeading(block.kind) {
            visit(block, range: block.range,
                  unit: SourceLines.start(of: block.range.offset, in: bytes), quoted: false)
        }
        return outline
    }

    // MARK: - Builder

    private struct Builder {
        let source: String
        let sourceBytes: [UInt8]
        let lineIndex: LineIndex
        /// Byte offset of the parsed text within the full source (nonzero
        /// when front matter was split off).
        let baseOffset: Int
        /// The latex of each display-math span, by its absolute offset.
        var formulas: [Int: String] = [:]
        var hasMaskedColons = false
        private var hasHiddenMarks = false
        var stats = DocumentStats()
        var footnotes = FootnoteCollector()
        var definitions: [(definition: FootnoteDefinition, text: String)] = []
        var references: [String] = []
        private var quoteDepth = 0
        /// Document-scoped math macros (`\newcommand`/`\def`), collected
        /// from the whole source before block conversion so a use resolves
        /// regardless of whether its definition came earlier or later.
        var macroTable = MathMacroTable()

        /// Expands math latex with the document's macros. A formula too long to
        /// be drawn once expanded, or past what the document may expand in all,
        /// is left as written.
        mutating func expanded(_ latex: String) -> String {
            guard stats.expandedMacroBytes <= EngineLimits.expandedBytes else { return latex }
            let result = MathMacros.expand(latex, with: macroTable)
            guard result != latex else { return latex }
            stats.expandedMacroBytes += result.utf8.count
            return result.utf8.count <= EngineLimits.formulaBytes
                && stats.expandedMacroBytes <= EngineLimits.expandedBytes ? result : latex
        }

        /// As `expanded`, but a definition-ONLY block keeps its raw source so
        /// the renderer can show a "macros defined" chip, not an empty box.
        mutating func expandMathBlock(_ raw: String) -> String {
            let result = expanded(raw)
            let definitionOnly = result.allSatisfy(\.isWhitespace)
                && ["\\newcommand", "\\def", "\\renewcommand"].contains(where: raw.contains)
            return definitionOnly ? raw : result
        }

        init(source: String, parseInput: String, baseOffset: Int) {
            self.source = source
            self.sourceBytes = Array(source.utf8)
            self.lineIndex = LineIndex(source: parseInput)
            self.baseOffset = baseOffset
        }

        /// Absolute byte range in the full source for a swift-markdown range
        /// (which is relative to the parsed remainder).
        func absoluteRange(of range: SourceRange?) -> ByteRange {
            let relative = lineIndex.byteRange(of: range)
            guard relative.length > 0 else { return ByteRange(offset: 0, length: 0) }
            return ByteRange(offset: relative.offset + baseOffset, length: relative.length)
        }

        /// A heading's swift-markdown range ends at its trimmed content, so the
        /// trailing whitespace on the heading LINE (which the parser strips) is
        /// left unowned. That orphaned gap is where a space typed at the end of
        /// a heading used to land: the block never grew, the caret couldn't
        /// advance past its content, and repeated spaces piled up at one offset,
        /// corrupting the layout below. Extend the range to own that trailing
        /// whitespace (spaces/tabs up to — never including — the newline) so
        /// end-of-heading editing behaves. Scoped to headings on purpose:
        /// paragraphs use two trailing spaces as a hard line break.
        func extendingTrailingLineSpaces(_ range: ByteRange) -> ByteRange {
            guard range.length > 0 else { return range }
            var end = range.upperBound
            while end < sourceBytes.count,
                  sourceBytes[end] == UInt8(ascii: " ") || sourceBytes[end] == UInt8(ascii: "\t") {
                end += 1
            }
            return ByteRange(offset: range.offset, length: end - range.offset)
        }

        // MARK: Identity

        /// The only way into swift-markdown, which must not see deep nesting.
        /// `plain` are the stretches of `input` it was not given.
        mutating func parse(_ input: String) -> (document: Markdown.Document, plain: [ByteRange]) {
            let parse = NestingLimit.parse(input)
            if parse.hidden { hasHiddenMarks = true }
            return (parse.document, parse.plain)
        }

        /// Text nested too deeply to be read, as it is written.
        static func plainInlines(_ text: String) -> [Inline] {
            var inlines: [Inline] = []
            for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                if !inlines.isEmpty { inlines.append(.softBreak) }
                inlines.append(.text(String(line)))
            }
            return inlines
        }

        mutating func plainBlock(_ range: ByteRange) -> Block {
            stats.paragraphCount += 1
            let text = source.substring(in: range) ?? ""
            return makeBlock(kind: .paragraph(inlines: Self.plainInlines(text)), range: range)
        }

        func restored(_ text: String) -> String {
            let text = hasHiddenMarks ? NestingLimit.restore(text) : text
            return hasMaskedColons ? text.replacingOccurrences(of: "\u{1A}", with: ":") : text
        }

        /// Ids are assigned once every range has its final value.
        func makeBlock(kind: BlockKind, range: ByteRange) -> Block {
            Block(id: BlockID(contentHash: 0, occurrence: 0), kind: kind, range: range)
        }

        // MARK: Block conversion

        mutating func convert(children: MarkupChildren) -> [Block] {
            var blocks: [Block] = []
            for child in children {
                blocks.append(contentsOf: convert(markup: child))
            }
            return blocks
        }

        mutating func convert(markup: Markup) -> [Block] {
            let range = absoluteRange(of: markup.range)

            if quoteDepth == 0, markup is Markdown.Paragraph, let latex = formulas[range.offset] {
                stats.mathCount += 1
                return [makeBlock(kind: .mathBlock(latex: expandMathBlock(latex)), range: range)]
            }
            switch markup {
            case let heading as Markdown.Heading:
                return [convertHeading(heading, range: extendingTrailingLineSpaces(range))]

            case let paragraph as Markdown.Paragraph:
                return convertParagraph(paragraph, range: range)

            case let code as Markdown.CodeBlock:
                return [convertCodeBlock(code, range: range)]

            case let table as Markdown.Table:
                return [convertTable(table, range: range)]

            case let list as Markdown.UnorderedList:
                return [convertList(items: list.children, ordered: false, start: 1, range: range)]

            case let list as Markdown.OrderedList:
                return [convertList(items: list.children, ordered: true, start: Int(list.startIndex), range: range)]

            case let quote as Markdown.BlockQuote:
                quoteDepth += 1
                let children = convert(children: quote.children)
                quoteDepth -= 1
                if let (kind, stripped) = calloutFrom(children) {
                    return [makeBlock(kind: .callout(kind: kind, children: stripped), range: range)]
                }
                return [makeBlock(kind: .blockQuote(children: children), range: range)]

            case is Markdown.ThematicBreak:
                return [makeBlock(kind: .thematicBreak, range: range)]

            case let html as Markdown.HTMLBlock:
                let raw = restored(html.rawHTML)
                return [makeBlock(kind: .htmlBlock(raw),
                                  range: repairedHTMLBlockRange(rawHTML: raw, reported: range))]

            default:
                // Unknown block-level construct: preserve it as literal source
                // rather than dropping content on the floor.
                if let slice = source.substring(in: range), !slice.isEmpty {
                    return [makeBlock(kind: .paragraph(inlines: [.text(slice)]), range: range)]
                }
                return []
            }
        }

        /// cmark reports an HTML block's source range one LINE short when
        /// the block is closed by a terminator on its own line (a comment's
        /// `-->`): `rawHTML` carries the full content but the range stops at
        /// the previous line — so the block's "1:1" slice lost its closing
        /// marker (the reveal showed `<!--` but never `-->`, and the missing
        /// final line capped the revealed height). Anchor the range to
        /// rawHTML instead: when the source bytes at the block's offset
        /// literally spell the raw content, that length is the truth. Any
        /// byte mismatch keeps the reported range — never worse than cmark's.
        func repairedHTMLBlockRange(rawHTML: String, reported: ByteRange) -> ByteRange {
            // Block ranges exclude the trailing line terminator by
            // convention; cmark appends one to rawHTML even when the file
            // lacks it.
            var expected = rawHTML
            if expected.hasSuffix("\n") { expected.removeLast() }
            if expected.hasSuffix("\r") { expected.removeLast() }
            let length = expected.utf8.count
            guard length > reported.length,
                  source.substring(in: ByteRange(offset: reported.offset, length: length)) == expected
            else { return reported }
            return ByteRange(offset: reported.offset, length: length)
        }

        /// The shared inline post-pass chain: math, then footnote references.
        /// Math goes first so `[^…]` inside it stays literal.
        mutating func postProcess(_ inlines: [Inline], math: Bool = true) -> [Inline] {
            var out = math ? spliceInlineMath(into: inlines) : inlines
            out = InlinePostPasses.spliceFootnoteReferences(into: out, ordinals: &footnotes.ordinals)
            for case .footnoteReference(let id, _) in out { references.append(id) }
            return out
        }

        mutating func convertHeading(_ heading: Markdown.Heading, range: ByteRange) -> Block {
            let inlines = postProcess(convertInlines(heading.children))
            stats.headingCount += 1
            return makeBlock(kind: .heading(level: heading.level, inlines: inlines, slug: ""), range: range)
        }

        mutating func convertParagraph(_ paragraph: Markdown.Paragraph, range: ByteRange) -> [Block] {
            let slice = source.substring(in: range)
            if let defs = footnoteDefinitionBlocks(slice: slice, range: range) { return defs }

            let inlines: [Inline]
            // Any `$` (even escaped) or a `\[` / `\(` LaTeX delimiter routes
            // through the raw-slice scanner: cmark unescapes `\$`→`$` and
            // `\[`→`[` in text nodes, so only the raw slice can tell a math
            // delimiter from an escaped literal.
            if let slice,
               slice.contains("$") || slice.contains("\\[") || slice.contains("\\("),
               isSafeForSliceReparse(slice) {
                // The robust path: scan the raw source slice so that cmark's
                // emphasis parsing can't mangle `$a_b + c_d$`.
                let segments = MathScanner.scan(slice)
                if segments.count == 1, case .displayMath(let latex) = segments[0] {
                    stats.mathCount += 1
                    return [makeBlock(kind: .mathBlock(latex: expandMathBlock(latex)), range: range)]
                }
                inlines = postProcess(assembleInlines(from: segments), math: false)
            } else {
                inlines = postProcess(convertInlines(paragraph.children))
            }
            stats.paragraphCount += 1
            return [makeBlock(kind: .paragraph(inlines: inlines), range: range)]
        }

        /// Footnote definitions (`[^id]: content`) are removed from the block
        /// flow and gathered at document end; returns `[]` when the paragraph
        /// WAS definitions (consecutive lines share one cmark paragraph, so the
        /// slice can hold several), or nil when it is ordinary prose.
        private mutating func footnoteDefinitionBlocks(slice: String?, range: ByteRange) -> [Block]? {
            guard var slice, slice.utf8.first == UInt8(ascii: "[") || slice.utf8.first == 0x20 else { return nil }
            // Link definitions cmark consumed still start the paragraph.
            var range = range
            while FootnoteCollector.parseDefinition(slice) == nil {
                guard slice.drop(while: { $0 == " " }).first == "[", slice.prefix(while: { !$0.isNewline }).contains("]:"),
                      let newline = slice.firstIndex(where: \.isNewline)
                else { return nil }
                let rest = String(slice[slice.index(after: newline)...])
                let skipped = slice.utf8.count - rest.utf8.count
                range = ByteRange(offset: range.offset + skipped, length: range.length - skipped)
                slice = rest
            }
            var lines: [ByteRange] = []
            source.withUTF8Buffer { bytes in
                var start = SourceLines.start(of: range.offset, in: bytes)
                var line = max(start, range.offset)
                while line < range.upperBound {
                    let end = min(SourceLines.contentEnd(from: line, in: bytes), range.upperBound)
                    let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[line..<end]), as: UTF8.self)
                    if FootnoteCollector.parseDefinition(text.trimmingCharacters(in: .whitespaces)) != nil {
                        lines.append(ByteRange(offset: start, length: end - start))
                    } else if let last = lines.indices.last {
                        lines[last] = ByteRange(offset: lines[last].offset, length: end - lines[last].offset)
                    }
                    line = SourceLines.next(after: line, in: bytes)
                    start = line
                }
            }
            addFootnoteDefinitions(slice, lines: lines, range: range)
            return []
        }

        private mutating func addFootnoteDefinitions(_ slice: String, lines: [ByteRange], range: ByteRange) {
            for (index, definition) in FootnoteCollector.parseDefinitions(slice).enumerated() {
                let (fragment, plain) = parse(definition.content)
                var blocks: [Block] = []
                if !plain.isEmpty {
                    blocks.append(makeBlock(
                        kind: .paragraph(inlines: Self.plainInlines(definition.content)), range: range))
                }
                for child in plain.isEmpty ? Array(fragment.children) : [] {
                    if let para = child as? Markdown.Paragraph {
                        let inlines = postProcess(convertInlines(para.children))
                        blocks.append(makeBlock(kind: .paragraph(inlines: inlines), range: range))
                    }
                }
                footnotes.definitions[definition.id] = blocks
                if index < lines.count {
                    definitions.append((
                        FootnoteDefinition(id: definition.id, range: lines[index]),
                        definition.content))
                }
            }
        }

        /// Detects a design-spec callout: block quote whose first paragraph
        /// begins with `[!KIND]`. Returns the kind and children with the
        /// marker stripped.
        mutating func calloutFrom(_ children: [Block]) -> (CalloutKind, [Block])? {
            guard let first = children.first,
                  case .paragraph(var inlines) = first.kind,
                  case .text(let text) = inlines.first,
                  text.hasPrefix("[!"),
                  let close = text.firstIndex(of: "]"),
                  let kind = CalloutKind(marker: String(text[text.index(text.startIndex, offsetBy: 2)..<close]))
            else { return nil }

            let remainder = String(text[text.index(after: close)...])
                .trimmingCharacters(in: .whitespaces)
            if remainder.isEmpty {
                inlines.removeFirst()
            } else {
                inlines[0] = .text(remainder)
            }
            // Drop leading soft break left behind by `[!NOTE]\n`.
            if case .softBreak = inlines.first { inlines.removeFirst() }

            var stripped = children
            if inlines.isEmpty {
                stripped.removeFirst()
            } else {
                stripped[0] = makeBlock(kind: .paragraph(inlines: inlines), range: first.range)
            }
            return (kind, stripped)
        }

        /// Slice re-parsing is only safe when the paragraph's raw lines are not
        /// decorated with container prefixes (`>` continuation inside block
        /// quotes) that would re-parse as different structure.
        func isSafeForSliceReparse(_ slice: String) -> Bool {
            guard slice.contains("\n") else { return true }
            for line in slice.split(separator: "\n", omittingEmptySubsequences: false).dropFirst() {
                if line.drop(while: { $0 == " " || $0 == "\t" }).first == ">" { return false }
            }
            return true
        }

        /// Mid-paragraph boundary whitespace as inlines: spaces/tabs stay
        /// text, a newline is a soft break (exactly what cmark would have
        /// emitted had the segment not been re-parsed in isolation).
        func boundaryWhitespace(_ run: Substring) -> [Inline] {
            var result: [Inline] = []
            var spaces = ""
            for ch in run {
                if ch == "\n" {
                    if !spaces.isEmpty { result.append(.text(spaces)); spaces = "" }
                    result.append(.softBreak)
                } else {
                    spaces.append(ch)
                }
            }
            if !spaces.isEmpty { result.append(.text(spaces)) }
            return result
        }

        /// Turns math-scanner segments into an inline list, re-parsing text
        /// segments as inline markdown.
        mutating func assembleInlines(from segments: [MathSegment]) -> [Inline] {
            var result: [Inline] = []
            for segment in segments {
                switch segment {
                case .inlineMath(let latex), .displayMath(let latex):
                    stats.mathCount += 1
                    result.append(.math(latex: expanded(latex)))
                case .text(let text):
                    // cmark trims a fragment's leading/trailing whitespace,
                    // but these segments are MID-PARAGRAPH boundaries (text
                    // around a math span) — dropping the spaces glued
                    // "a $x$ b" into "a$x$b". Re-attach them.
                    result.append(contentsOf: boundaryWhitespace(text.prefix(
                        while: { $0 == " " || $0 == "\t" || $0 == "\n" })))
                    let (fragment, plain) = parse(text)
                    if !plain.isEmpty { result.append(contentsOf: Self.plainInlines(text)) }
                    for child in plain.isEmpty ? Array(fragment.children) : [] {
                        if let para = child as? Markdown.Paragraph {
                            result.append(contentsOf: convertInlines(para.children))
                        } else {
                            let plain = restored(child.format())
                            if !plain.isEmpty { result.append(.text(plain)) }
                        }
                    }
                    let trailing = text.reversed().prefix(
                        while: { $0 == " " || $0 == "\t" || $0 == "\n" })
                    // Avoid double-counting a segment that is ALL whitespace.
                    if trailing.count < text.count {
                        result.append(contentsOf: boundaryWhitespace(String(trailing.reversed())[...]))
                    }
                }
            }
            return result
        }

        mutating func convertCodeBlock(_ code: Markdown.CodeBlock, range: ByteRange) -> Block {
            var body = restored(code.code)
            if body.hasSuffix("\n") { body.removeLast() }
            let language = code.language?.trimmingCharacters(in: .whitespaces).lowercased()

            switch language {
            case "math", "latex", "tex":
                stats.mathCount += 1
                return makeBlock(kind: .mathBlock(latex: expandMathBlock(body)), range: range)
            default:
                // Native diagram fences: mermaid, dot (Graphviz), dippin — all
                // rendered by MermaidKit. A non-diagram language is an ordinary
                // code block. (`sql`/`git` stay code blocks: those are far more
                // often literal code than a diagram, so we never hijack them.)
                if let language, let format = DiagramFormat(fenceLanguage: language) {
                    stats.diagramCount += 1
                    return makeBlock(kind: .diagram(source: body, format: format), range: range)
                }
                stats.codeBlockCount += 1
                return makeBlock(kind: .codeBlock(language: code.language.map(restored), code: body), range: range)
            }
        }

        mutating func convertTable(_ table: Markdown.Table, range: ByteRange) -> Block {
            let header = table.head.children.compactMap { $0 as? Markdown.Table.Cell }.map { convertCell($0) }
            var rows: [[TableCell]] = []
            for row in table.body.children {
                guard let row = row as? Markdown.Table.Row else { continue }
                rows.append(row.children.compactMap { $0 as? Markdown.Table.Cell }.map { convertCell($0) })
            }
            let alignments: [TableAlignment] = table.columnAlignments.map { alignment in
                switch alignment {
                case .left: return .left
                case .center: return .center
                case .right: return .right
                case nil: return .none
                }
            }
            stats.tableCount += 1
            return makeBlock(kind: .table(header: header, rows: rows, alignments: alignments), range: range)
        }

        mutating func convertCell(_ cell: Markdown.Table.Cell) -> TableCell {
            let inlines = postProcess(convertInlines(cell.children))
            return TableCell(inlines: inlines)
        }

        mutating func convertList(items: MarkupChildren, ordered: Bool, start: Int, range: ByteRange) -> Block {
            var converted: [(start: Int, blocks: [Block], task: TaskState?, marker: ByteRange?)] = []
            for item in items {
                guard let item = item as? Markdown.ListItem else { continue }
                let itemRange = absoluteRange(of: item.range)
                let blocks = convert(children: item.children)
                var task: TaskState?
                var marker: ByteRange?
                if let checkbox = item.checkbox {
                    task = checkbox == .checked ? .checked : .unchecked
                    marker = MarkdownConverter.taskMarker(in: itemRange, of: sourceBytes)
                    stats.taskTotal += 1
                    if task == .checked { stats.taskDone += 1 }
                }
                let lineStart = sourceBytes.withUnsafeBufferPointer {
                    SourceLines.start(of: itemRange.offset, in: $0)
                }
                converted.append((lineStart, blocks, task, marker))
            }
            var listItems: [ListItem] = []
            for (index, item) in converted.enumerated() {
                let end = index + 1 < converted.count ? converted[index + 1].start : range.upperBound
                var blocks = item.blocks
                var marker = item.marker
                // Outside a quote each item is a unit, and owns its ranges.
                if quoteDepth == 0 {
                    blocks = blocks.map { block in
                        Block(id: block.id,
                              kind: MarkdownConverter.shifted(block.kind, by: -item.start, quoted: false),
                              range: MarkdownConverter.shifted(block.range, by: -item.start))
                    }
                    marker = marker.map { ByteRange(offset: $0.offset - item.start, length: $0.length) }
                }
                listItems.append(ListItem(
                    blocks: blocks, task: item.task, taskMarkerRange: marker, length: end - item.start))
            }
            return makeBlock(kind: .list(items: listItems, ordered: ordered, start: start), range: range)
        }

        // MARK: Inline conversion

        mutating func convertInlines(_ children: MarkupChildren) -> [Inline] {
            var result: [Inline] = []
            for child in children {
                if let inline = convertInline(child) {
                    result.append(inline)
                }
            }
            return result
        }

        mutating func convertInline(_ markup: Markup) -> Inline? {
            switch markup {
            case let text as Markdown.Text:
                return .text(restored(text.string))
            case let code as Markdown.InlineCode:
                return .code(restored(code.code))
            case let emphasis as Markdown.Emphasis:
                return .emphasis(convertInlines(emphasis.children))
            case let strong as Markdown.Strong:
                return .strong(convertInlines(strong.children))
            case let strike as Markdown.Strikethrough:
                return .strikethrough(convertInlines(strike.children))
            case let link as Markdown.Link:
                stats.linkCount += 1
                return .link(destination: link.destination.map(restored), children: convertInlines(link.children))
            case let image as Markdown.Image:
                stats.imageCount += 1
                let alt = image.children.compactMap { ($0 as? Markdown.Text)?.string }.joined()
                return .image(source: image.source.map(restored), alt: restored(alt))
            case is Markdown.SoftBreak:
                return .softBreak
            case is Markdown.LineBreak:
                return .lineBreak
            case let html as Markdown.InlineHTML:
                return .html(restored(html.rawHTML))
            default:
                // Preserve anything unrecognized as its plain text.
                let text = restored(markup.format())
                return text.isEmpty ? nil : .text(text)
            }
        }

        /// The fallback math pass for contexts that can't use slice re-parsing
        /// (headings, table cells, block-quoted paragraphs): scans individual
        /// text runs for `$…$` spans.
        mutating func spliceInlineMath(into inlines: [Inline]) -> [Inline] {
            var result: [Inline] = []
            for inline in inlines {
                guard case .text(let text) = inline, MathScanner.containsMathDelimiter(text) else {
                    result.append(inline)
                    continue
                }
                for segment in MathScanner.scan(text) {
                    switch segment {
                    case .text(let t):
                        result.append(.text(t))
                    case .inlineMath(let latex), .displayMath(let latex):
                        stats.mathCount += 1
                        result.append(.math(latex: expanded(latex)))
                    }
                }
            }
            return result
        }

    }

    // MARK: - Task markers

    /// The `[ ]` / `[x]` marker of a task item: after any quote marks, the
    /// bullet or ordinal and white space. Nil when the source does not spell it.
    static func taskMarker<Bytes: Collection<UInt8>>(in range: ByteRange, of bytes: Bytes) -> ByteRange?
    where Bytes.Index == Int {
        var i = range.offset
        let end = min(range.upperBound, bytes.endIndex)
        func skipSpaces() {
            while i < end, bytes[i] == 0x20 || bytes[i] == 0x09 { i += 1 }
        }
        skipSpaces()
        while i < end, bytes[i] == UInt8(ascii: ">") {
            i += 1
            skipSpaces()
        }
        if i < end, [UInt8(ascii: "-"), UInt8(ascii: "+"), UInt8(ascii: "*")].contains(bytes[i]) {
            i += 1
        } else {
            var j = i
            while j < end, bytes[j] >= UInt8(ascii: "0"), bytes[j] <= UInt8(ascii: "9") { j += 1 }
            guard j > i, j < end, bytes[j] == UInt8(ascii: ".") || bytes[j] == UInt8(ascii: ")") else { return nil }
            i = j + 1
        }
        skipSpaces()
        guard i + 2 < end,
              bytes[i] == UInt8(ascii: "["),
              bytes[i + 2] == UInt8(ascii: "]"),
              [UInt8(ascii: " "), UInt8(ascii: "x"), UInt8(ascii: "X")].contains(bytes[i + 1])
        else { return nil }
        return ByteRange(offset: i, length: 3)
    }
}
