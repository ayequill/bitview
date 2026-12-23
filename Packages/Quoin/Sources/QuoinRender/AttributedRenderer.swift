import AppKit
import Foundation
import MDViewerKit
import QuoinCore

/// A document drawn as one attributed string for TextKit 2.
public struct RenderedDocument {
    /// The page's text. After `AttributedRenderer.update` this is the text
    /// storage that was patched.
    public let attributed: NSAttributedString
    /// Each top-level block's characters, its separator included.
    public let blockRanges: [BlockID: NSRange]
    /// The unit that shows its Markdown.
    public let activeUnit: ActiveUnit?
    /// Where that Markdown is: `document.source` in `activeUnit.range`,
    /// character for character.
    public let activeEditableRange: NSRange?
    public let activeSourceText: String?

    public var activeBlockID: BlockID? { activeUnit?.blockID }

    let items: [PageItem]
}

/// One stretch of the page: a block, an active line that belongs to no block, or
/// the footnotes. It owns its text and the separator after it.
struct PageItem {
    struct Key: Equatable {
        var hash: Int
        var length: Int
        /// The active unit's Markdown, when it is in this item.
        var activeSource: String?
        var activeOffset: Int
    }

    enum Content {
        case block(Int)
        /// An active blank line or link definition.
        case line(ActiveUnit)
        case footnotes
    }

    var key: Key
    var content: Content
    var blockID: BlockID?
    var location = 0
    /// Characters before the separator.
    var length = 0
    var hasSeparator = false
    /// The editable run, from the item's start.
    var editable: NSRange?
    /// Holds an image that is still decoding.
    var isPending = false

    var range: NSRange { NSRange(location: location, length: length + (hasSeparator ? 1 : 0)) }
}

/// The last picture of the formula or diagram being edited, kept so that a
/// half-typed source does not blank it.
public struct HeldPreview {
    /// Set while the user types: the picture is not redrawn until it is cleared.
    public var isDeferred = false
    /// Where the unit starts, which names the editing session.
    var origin: Int
    var image: NSImage
    var size: CGSize
}

/// Renders a `QuoinDocument` with the app's theme. A value: make a new one when
/// the theme, the text size or the folder changes.
public struct AttributedRenderer: Sendable {

    public enum ImageResolution: Sendable {
        /// Decodes off the main thread and calls `onContentReady`.
        case async
        /// Decodes while rendering, for output made once.
        case synchronousAttachment
        /// Writes the image's name, for formats that hold no pictures.
        case textReference
    }

    public let theme: ResolvedTheme
    /// The open document's folder, for relative image paths.
    public let baseURL: URL?
    public let imageResolution: ImageResolution
    /// Called off the main thread when an image has decoded and the page should
    /// be rendered again.
    public let onContentReady: (@Sendable () -> Void)?
    /// Marks cached fragments with the theme they were made with.
    let stamp: ThemeStamp

    public init(
        theme: ResolvedTheme,
        baseURL: URL? = nil,
        imageResolution: ImageResolution = .async,
        onContentReady: (@Sendable () -> Void)? = nil
    ) {
        self.theme = theme
        stamp = ThemeStamp(theme)
        self.baseURL = baseURL
        self.imageResolution = imageResolution
        self.onContentReady = onContentReady
    }

    /// Attributes for text typed where there is none yet.
    public var typingAttributes: [NSAttributedString.Key: Any] {
        let style = theme[.body]
        return [
            .font: style.font,
            .foregroundColor: style.color,
            .paragraphStyle: paragraphStyle(lineHeight: style.lineHeight),
        ]
    }

    // MARK: - Whole page

    public func render(_ document: QuoinDocument, activeUnit: ActiveUnit? = nil) -> RenderedDocument {
        var cache: [BlockID: NSAttributedString] = [:]
        var preview: HeldPreview?
        return render(document, activeUnit: activeUnit, cache: &cache, preview: &preview)
    }

    /// `cache` keeps the rendered form of unchanged blocks between calls.
    public func render(
        _ document: QuoinDocument,
        activeUnit: ActiveUnit?,
        cache: inout [BlockID: NSAttributedString],
        preview: inout HeldPreview?
    ) -> RenderedDocument {
        var items = plan(document, activeUnit: activeUnit)
        let output = NSMutableAttributedString()
        var used: [BlockID: NSAttributedString] = [:]
        used.reserveCapacity(document.blocks.count)
        for index in items.indices {
            let fragment = fragment(for: items[index], in: document, activeUnit: activeUnit,
                                    cache: cache, preview: &preview)
            if let id = items[index].blockID, items[index].key.activeSource == nil, !fragment.isPending {
                used[id] = fragment.text
            }
            record(fragment, in: &items[index])
            items[index].location = output.length
            output.append(fragment.text)
            if index + 1 < items.count {
                items[index].hasSeparator = true
                output.append(separator(after: items[index], before: items[index + 1], in: document))
            }
        }
        cache = used
        return page(output, items: items, document: document, activeUnit: activeUnit)
    }

    // MARK: - Patching

    /// Brings `storage`, which holds `page`, up to date by replacing only the
    /// blocks that changed: after a keystroke, or when another unit becomes
    /// active. Nil means render the page again.
    public func update(
        _ storage: NSTextStorage,
        page old: RenderedDocument,
        document: QuoinDocument,
        activeUnit: ActiveUnit?,
        cache: inout [BlockID: NSAttributedString],
        preview: inout HeldPreview?
    ) -> RenderedDocument? {
        let oldItems = old.items
        guard let last = oldItems.last, NSMaxRange(last.range) == storage.length else { return nil }
        var items = plan(document, activeUnit: activeUnit)
        guard !items.isEmpty else { return nil }

        // Stretches of items to replace, as (old, new) index ranges.
        var regions: [(old: Range<Int>, new: Range<Int>)] = []
        if items.count == oldItems.count {
            for index in items.indices where oldItems[index].isPending || oldItems[index].key != items[index].key {
                // Neighbouring regions share a separator, so they are one.
                if let previous = regions.last, previous.new.upperBound >= index {
                    regions[regions.count - 1] = (previous.old.lowerBound..<index + 1,
                                                  previous.new.lowerBound..<index + 1)
                } else {
                    regions.append((index..<index + 1, index..<index + 1))
                }
            }
        } else {
            var head = 0
            while head < min(items.count, oldItems.count), items[head].key == oldItems[head].key,
                  !oldItems[head].isPending { head += 1 }
            var tail = 0
            while tail < min(items.count, oldItems.count) - head,
                  items[items.count - 1 - tail].key == oldItems[oldItems.count - 1 - tail].key,
                  !oldItems[oldItems.count - 1 - tail].isPending { tail += 1 }
            regions = [(head..<oldItems.count - tail, head..<items.count - tail)]
        }

        // Items outside the regions keep what they were measured with.
        let shift = items.count - oldItems.count
        func keep(_ index: Int, from oldIndex: Int) {
            items[index].length = oldItems[oldIndex].length
            items[index].editable = oldItems[oldIndex].editable
            items[index].isPending = oldItems[oldIndex].isPending
        }
        var next = 0
        for region in regions {
            for index in next..<region.new.lowerBound {
                keep(index, from: index < (regions.first?.new.lowerBound ?? 0) ? index : index - shift)
            }
            next = region.new.upperBound
        }
        for index in next..<items.count { keep(index, from: index - shift) }

        var patches: [(range: NSRange, text: NSAttributedString)] = []
        for region in regions {
            let replacement = NSMutableAttributedString()
            let first = region.new.lowerBound
            if first > 0, first < items.count {
                replacement.append(separator(after: items[first - 1], before: items[first], in: document))
            }
            for index in region.new {
                let fragment = fragment(for: items[index], in: document, activeUnit: activeUnit,
                                        cache: cache, preview: &preview)
                if let id = items[index].blockID, items[index].key.activeSource == nil, !fragment.isPending {
                    cache[id] = fragment.text
                }
                record(fragment, in: &items[index])
                replacement.append(fragment.text)
                if index + 1 < items.count {
                    replacement.append(separator(after: items[index], before: items[index + 1], in: document))
                }
            }
            let start: Int
            if region.old.lowerBound > 0 {
                let previous = oldItems[region.old.lowerBound - 1]
                start = previous.location + previous.length
            } else {
                start = 0
            }
            let end = region.old.upperBound < oldItems.count
                ? oldItems[region.old.upperBound].location : storage.length
            patches.append((NSRange(location: start, length: end - start), replacement))
        }

        var location = 0
        for index in items.indices {
            items[index].location = location
            items[index].hasSeparator = index + 1 < items.count
            location += items[index].range.length
        }

        if !patches.isEmpty {
            storage.beginEditing()
            for patch in patches.reversed() {
                storage.replaceCharacters(in: patch.range, with: patch.text)
            }
            storage.endEditing()
        }
        return page(storage, items: items, document: document, activeUnit: activeUnit)
    }

    // MARK: - Positions

    /// The document position (UTF-8 offset) of a character on the page. Exact in
    /// the active unit and in code; in other rendered text, as close as the
    /// Markdown marks allow.
    public func sourceOffset(
        forCharacterAt index: Int, in page: RenderedDocument, document: QuoinDocument
    ) -> Int {
        if let editable = page.activeEditableRange, let unit = page.activeUnit, let text = page.activeSourceText,
           index >= editable.location, index <= NSMaxRange(editable) {
            let local = EditMapping.utf8Offset(inText: text, utf16Offset: index - editable.location)
            return unit.range.offset + (local ?? unit.range.length)
        }
        guard let item = page.item(at: index), case .block(let blockIndex) = item.content,
              blockIndex < document.blocks.count,
              let source = document.source.substring(in: document.blocks[blockIndex].range)
        else { return index <= 0 ? 0 : document.source.utf8.count }
        let block = document.blocks[blockIndex]
        let rendered = page.attributed.attributedSubstring(
            from: NSRange(location: item.location, length: item.length)).string
        let local = min(max(0, index - item.location), item.length)
        let inSource: Int
        if let code = Self.verbatimBody(of: block.kind),
           let body = source.range(of: code, options: .literal) {
            inSource = body.lowerBound.utf16Offset(in: source) + min(local, code.utf16.count)
        } else {
            inSource = EditMapping.sourceOffset(
                forRenderedOffset: local, renderedText: rendered, sourceText: source)
        }
        return block.range.offset + (EditMapping.utf8Offset(inText: source, utf16Offset: inSource) ?? 0)
    }

    /// The character on the page showing a document position.
    public func characterIndex(
        forSourceOffset offset: Int, in page: RenderedDocument, document: QuoinDocument
    ) -> Int {
        if let editable = page.activeEditableRange, let unit = page.activeUnit, let text = page.activeSourceText,
           offset >= unit.range.offset, offset <= unit.range.upperBound {
            return editable.location
                + (EditMapping.utf16Offset(inText: text, utf8Offset: offset - unit.range.offset) ?? editable.length)
        }
        guard let blockIndex = document.blocks.lastIndex(where: { $0.range.offset <= offset }),
              let item = page.items.first(where: {
                  if case .block(let index) = $0.content { return index == blockIndex }
                  return false
              }),
              let source = document.source.substring(in: document.blocks[blockIndex].range)
        else { return 0 }
        let block = document.blocks[blockIndex]
        let rendered = page.attributed.attributedSubstring(
            from: NSRange(location: item.location, length: item.length)).string
        let inSource = EditMapping.utf16Offset(
            inText: source, utf8Offset: min(offset - block.range.offset, source.utf8.count)) ?? source.utf16.count
        if let code = Self.verbatimBody(of: block.kind),
           let body = source.range(of: code, options: .literal) {
            let start = body.lowerBound.utf16Offset(in: source)
            return item.location + min(max(0, inSource - start), item.length)
        }
        let mapped = EditMapping.renderedOffsets(
            forSourceOffsets: [inSource], renderedText: rendered, sourceText: source)
        return item.location + min(mapped.first ?? 0, item.length)
    }

    /// The `[ ]` or `[x]` of the checkbox at `index`, for `TaskToggler`.
    public func taskMarkerRange(
        at index: Int, in page: RenderedDocument, document: QuoinDocument
    ) -> ByteRange? {
        guard index >= 0, index < page.attributed.length,
              let offset = page.attributed.attribute(
                QuoinAttribute.taskMarkerOffset, at: index, effectiveRange: nil) as? NSNumber,
              let item = page.item(at: index), case .block(let blockIndex) = item.content,
              blockIndex < document.blocks.count
        else { return nil }
        return ByteRange(offset: document.blocks[blockIndex].range.offset + offset.intValue, length: 3)
    }

    /// The text of a block that the page shows unchanged.
    private static func verbatimBody(of kind: BlockKind) -> String? {
        switch kind {
        case .codeBlock(_, let code): code.hasSuffix("\n") ? String(code.dropLast()) : code
        case .frontMatter(let yaml): yaml
        case .htmlBlock(let html): html.trimmingCharacters(in: .newlines)
        default: nil
        }
    }

    // MARK: - Items

    private func plan(_ document: QuoinDocument, activeUnit: ActiveUnit?) -> [PageItem] {
        var items: [PageItem] = []
        items.reserveCapacity(document.blocks.count + 2)
        let activeSource = activeUnit.map { document.source.substring(in: $0.range) ?? "" }
        for (index, block) in document.blocks.enumerated() {
            var key = PageItem.Key(hash: block.id.contentHash, length: block.range.length, activeOffset: 0)
            if let activeUnit, activeUnit.blockIndex == index {
                key.activeSource = activeSource
                key.activeOffset = activeUnit.range.offset - block.range.offset
            }
            items.append(PageItem(key: key, content: .block(index), blockID: block.id))
        }
        if let activeUnit, activeUnit.blockIndex == nil {
            switch activeUnit.kind {
            case .footnote:
                break
            default:
                let position = document.blocks.firstIndex { $0.range.offset > activeUnit.range.offset }
                    ?? document.blocks.count
                items.insert(PageItem(
                    key: PageItem.Key(hash: -1, length: 0, activeSource: activeSource, activeOffset: 0),
                    content: .line(activeUnit)), at: position)
            }
        }
        if !document.footnotes.isEmpty {
            var hasher = Hasher()
            for footnote in document.footnotes {
                hasher.combine(footnote.id)
                hasher.combine(footnote.index)
                for block in footnote.blocks { hasher.combine(block.kind) }
            }
            var key = PageItem.Key(hash: hasher.finalize(), length: -1, activeOffset: 0)
            if let activeUnit, case .footnote = activeUnit.kind {
                key.activeSource = activeSource
                key.activeOffset = activeUnit.range.offset
            }
            items.append(PageItem(key: key, content: .footnotes))
        }
        return items
    }

    struct Fragment {
        var text: NSAttributedString
        var editable: NSRange?
        var isPending = false
    }

    private func record(_ fragment: Fragment, in item: inout PageItem) {
        item.length = fragment.text.length
        item.editable = fragment.editable
        item.isPending = fragment.isPending
    }

    private func fragment(
        for item: PageItem, in document: QuoinDocument, activeUnit: ActiveUnit?,
        cache: [BlockID: NSAttributedString], preview: inout HeldPreview?
    ) -> Fragment {
        switch item.content {
        case .block(let index):
            let block = document.blocks[index]
            let active = item.key.activeSource == nil ? nil : activeUnit
            if active == nil, let cached = cache[block.id], cached.length > 0,
               (cached.attribute(QuoinAttribute.theme, at: 0, effectiveRange: nil) as? ThemeStamp)?.theme == theme {
                return Fragment(text: cached)
            }
            return tagged(blockFragment(block, at: index, in: document, activeUnit: active, preview: &preview),
                          block: block)
        case .line(let unit):
            return lineFragment(for: unit, in: document)
        case .footnotes:
            return footnotesFragment(document, activeUnit: item.key.activeSource == nil ? nil : activeUnit)
        }
    }

    private func tagged(_ fragment: Fragment, block: Block) -> Fragment {
        let text = NSMutableAttributedString(attributedString: fragment.text)
        let whole = NSRange(location: 0, length: text.length)
        text.addAttributes([
            QuoinAttribute.blockID: block.id.description,
            QuoinAttribute.theme: stamp,
        ], range: whole)
        if let level = BlockAccessibility.headingLevel(for: block.kind) {
            text.addAttribute(QuoinAttribute.headingLevel, value: NSNumber(value: level), range: whole)
        } else if let announcement = BlockAccessibility.announcement(for: block.kind) {
            text.addAttribute(QuoinAttribute.blockAccessibilityLabel, value: announcement, range: whole)
        }
        var result = fragment
        result.text = text
        return result
    }

    private func page(
        _ text: NSAttributedString, items: [PageItem], document: QuoinDocument, activeUnit: ActiveUnit?
    ) -> RenderedDocument {
        var ranges: [BlockID: NSRange] = [:]
        ranges.reserveCapacity(items.count)
        var editable: NSRange?
        for item in items {
            if let id = item.blockID { ranges[id] = item.range }
            if let run = item.editable, item.key.activeSource != nil {
                editable = NSRange(location: item.location + run.location, length: run.length)
            }
        }
        return RenderedDocument(
            attributed: text,
            blockRanges: ranges,
            activeUnit: editable == nil ? nil : activeUnit,
            activeEditableRange: editable,
            activeSourceText: editable == nil ? nil : activeUnit.flatMap { document.source.substring(in: $0.range) },
            items: items)
    }

    // MARK: - Spacing

    private func spacing(
        of item: PageItem, in document: QuoinDocument
    ) -> (before: CGFloat, after: CGFloat, isHeading: Bool) {
        let blocks = theme.blocks
        switch item.content {
        case .line:
            return (theme[.body].spaceBefore, theme[.body].spaceAfter, false)
        case .footnotes:
            return (blocks.footnote.spaceBefore, 0, false)
        case .block(let index):
            switch document.blocks[index].kind {
            case .heading(let level, _, _):
                let style = theme[ResolvedTheme.headingRole(level)]
                return (style.spaceBefore, style.spaceAfter, true)
            case .paragraph(let inlines):
                if Self.loneImage(inlines) != nil {
                    return (blocks.image.spaceBefore, blocks.image.spaceAfter, false)
                }
                return (theme[.body].spaceBefore, theme[.body].spaceAfter, false)
            case .codeBlock, .htmlBlock, .frontMatter:
                return (blocks.codeBlock.spaceBefore, blocks.codeBlock.spaceAfter, false)
            case .diagram(let source, let format):
                return Self.diagramType(source: source, format: format).isSupported
                    ? (blocks.diagram.spaceBefore, blocks.diagram.spaceAfter, false)
                    : (blocks.codeBlock.spaceBefore, blocks.codeBlock.spaceAfter, false)
            case .mathBlock:
                return (blocks.math.spaceBefore, blocks.math.spaceAfter, false)
            case .table:
                return (blocks.table.spaceBefore, blocks.table.spaceAfter, false)
            case .list:
                return (theme[.list].spaceBefore, blocks.list.spaceAfterList, false)
            case .blockQuote, .callout:
                return (theme[.quote].spaceBefore, theme[.quote].spaceAfter, false)
            case .thematicBreak:
                return (blocks.rule.spaceBefore, blocks.rule.spaceAfter, false)
            }
        }
    }

    /// The space between two neighbours: the larger of the two, not their sum.
    private func gap(after first: PageItem, before second: PageItem, in document: QuoinDocument) -> CGFloat {
        let above = spacing(of: first, in: document)
        let below = spacing(of: second, in: document)
        var gap = max(above.after, above.isHeading && below.isHeading
            ? theme.blocks.adjacentHeadingSpaceBefore : below.before)
        // An image's source row sits in the space under the picture.
        if first.key.activeSource != nil, case .block(let index) = first.content,
           case .paragraph(let inlines) = document.blocks[index].kind, Self.loneImage(inlines) != nil {
            gap = max(0, gap - theme.blocks.image.sourceRowHeight - theme.blocks.image.sourceGap)
        }
        return gap
    }

    /// The newline ending an item. It carries the space before the next one.
    private func separator(
        after first: PageItem, before second: PageItem, in document: QuoinDocument
    ) -> NSAttributedString {
        // Its own paragraph style counts only where it makes a line of its own.
        let style = NSMutableParagraphStyle()
        style.maximumLineHeight = 0.001
        return NSAttributedString(string: "\n", attributes: [
            .font: theme[.body].font,
            .foregroundColor: theme[.body].color,
            .paragraphStyle: style,
            QuoinAttribute.blockGap: gap(after: first, before: second, in: document),
        ])
    }

    /// An active blank line or link definition. The zero-width space keeps an
    /// empty line its height and is outside the editable text.
    private func lineFragment(for unit: ActiveUnit, in document: QuoinDocument) -> Fragment {
        let source = document.source.substring(in: unit.range) ?? ""
        let style = theme[.body]
        let text = NSMutableAttributedString(
            attributedString: join([line(
                NSMutableAttributedString(string: source.isEmpty ? "\u{200B}" : source, attributes: [
                    .font: style.font, .foregroundColor: style.color,
                ]), style: style)]))
        let editable = NSRange(location: 0, length: (source as NSString).length)
        text.addAttribute(QuoinAttribute.editableSource, value: NSNumber(value: true), range: editable)
        text.addAttribute(QuoinAttribute.theme, value: stamp, range: NSRange(location: 0, length: text.length))
        return Fragment(text: text, editable: editable)
    }
}

/// A theme as an attribute value.
final class ThemeStamp: NSObject, @unchecked Sendable {
    let theme: ResolvedTheme

    init(_ theme: ResolvedTheme) {
        self.theme = theme
        super.init()
    }

    override func isEqual(_ object: Any?) -> Bool { (object as? ThemeStamp)?.theme == theme }
    override var hash: Int { theme.id.hashValue }
}

extension RenderedDocument {
    /// The item holding a character, its separator included.
    func item(at index: Int) -> PageItem? {
        var low = 0, high = items.count
        while low < high {
            let middle = (low + high) / 2
            if items[middle].location <= index { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? items[low - 1] : nil
    }
}
