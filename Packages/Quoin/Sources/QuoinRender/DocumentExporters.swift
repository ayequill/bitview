import AppKit
import CoreGraphics
import Foundation
import BitViewKit
import MermaidRender
import NaturalLanguage
import QuoinCore
import VinculumLayout
import VinculumRender

/// PDF, print and HTML output from a document's text. Everything here can run
/// off the main thread, apart from building the print view.
public enum DocumentExporters {

    public enum ExportError: Error {
        case conversionFailed
    }

    public struct PDF: Sendable {
        public var data: Data
        /// Images that could not be included, as written in the document.
        public var missingImages: [String]
    }

    // MARK: - PDF

    /// Always light, in `theme`'s fonts, with the PDF's colour overrides.
    /// Relative image paths resolve against `folder`. Checks for cancellation
    /// between pages.
    public static func pdf(
        markdown: String, folder: URL?, title: String, theme: Theme, paper: CGSize
    ) throws -> PDF {
        let pages = try PrintedPages(markdown: markdown, folder: folder, theme: theme, paper: paper)
        return PDF(data: try pages.pdfData(title: title), missingImages: pages.missingImages)
    }

    /// The same pages in a view, for `NSPrintOperation`.
    @MainActor
    public static func printView(
        markdown: String, folder: URL?, theme: Theme, paper: CGSize
    ) throws -> NSView {
        PrintPagesView(try PrintedPages(markdown: markdown, folder: folder, theme: theme, paper: paper))
    }

    // MARK: - HTML

    /// One file that opens anywhere, in `theme`'s colours for both appearances.
    public static func html(
        markdown: String, folder: URL?, title: String, theme: Theme
    ) -> HTMLExporter.Output {
        let document = MarkdownConverter.parse(markdown)
        let light = AttributedRenderer(theme: theme.resolved(appearance: .light), baseURL: folder)
        let dark = AttributedRenderer(theme: theme.resolved(appearance: .dark), baseURL: folder)
        let rendering = HTMLExporter.Rendering(
            styles: stylesheet(light: light.theme, dark: dark.theme),
            language: language(of: markdown),
            diagram: { diagramSVG($0, format: $1, light: light, dark: dark) },
            math: { mathSVG($0, display: $1, theme: light.theme) },
            languageName: { AttributedRenderer.languageNames[$0.lowercased()] })
        return HTMLExporter.export(document, title: title, baseURL: folder, rendering: rendering)
    }

    private static func language(of text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(4000)))
        return recognizer.dominantLanguage.map(\.rawValue) ?? "en"
    }

    /// Both appearances' drawings; the stylesheet shows one.
    private static func diagramSVG(
        _ source: String, format: DiagramFormat, light: AttributedRenderer, dark: AttributedRenderer
    ) -> HTMLExporter.Picture {
        let type = AttributedRenderer.diagramType(source: source, format: format)
        guard type.isSupported else {
            let name = format == .mermaid ? "Mermaid \(type.name)" : type.name
            return .source(label: "\(name), shown as source because this diagram type is not supported")
        }
        guard EngineLimits.drawsDiagram(source) else {
            return .source(label: "Diagram, shown as source because it can’t be read")
        }
        let input = light.diagramInput(source)
        let label = HTMLExporter.escapeAttribute(BlockAccessibility.diagramLabel(
            narration: MermaidRenderer.altText(source: input.source)))
        var out = ""
        for (name, renderer) in [("light", light), ("dark", dark)] {
            guard let svg = MermaidRenderer.svg(
                source: input.source, theme: renderer.theme.diagramTheme, spacing: input.spacing),
                  svg.hasPrefix("<svg ")
            else { return .source(label: "Diagram, shown as source because it can’t be read") }
            out += "<svg class=\"\(name)\" role=\"img\" aria-label=\"\(label)\" " + svg.dropFirst(5)
        }
        return .svg(out)
    }

    /// A formula as SVG outlines, so no font is needed to read it. Sized in
    /// `em`, so it follows the text around it, and inked in the text's colour.
    private static func mathSVG(_ latex: String, display: Bool, theme: ResolvedTheme) -> HTMLExporter.Picture {
        guard EngineLimits.drawsFormula(latex) else {
            return .source(label: "Math, shown as source because it can’t be read")
        }
        let font = MathFont.system
        let node = MathParser.parse(latex)
        let size = theme[display ? .mathDisplay : .body].size
        var scene: MathScene?
        if font.isAvailable, MathParser.isFullySupported(node) {
            scene = MathLayoutEngine.make(font: font, baseSize: size).layout(node, display: display)
        }
        guard var scene, scene.width > 0, scene.height > 0 else {
            return .source(label: "Math, shown as source because it can’t be read")
        }
        scene.elements = scene.elements.flatMap { outlined($0, font: font) }
        let padding: CGFloat = 1
        var svg = MathSVGRenderer.svg(
            for: scene, ink: "currentColor",
            outlines: CoreTextGlyphOutlineProvider.make(font: font), padding: padding)
        // Replace the point size with one relative to the text.
        func em(_ value: CGFloat) -> String { String(format: "%.3fem", value / size) }
        let width = scene.width + 2 * padding
        let height = scene.height + 2 * padding
        if let attributes = svg.range(of: #"width="[^"]*" height="[^"]*" role="img""#, options: .regularExpression) {
            svg.replaceSubrange(attributes, with: """
                width="\(em(width))" height="\(em(height))" role="img" \
                aria-label="\(HTMLExporter.escapeAttribute(MathSpeech.describe(node)))" \
                style="vertical-align:-\(em(scene.descent + padding))"
                """)
        }
        return .svg(svg)
    }

    /// A run of characters as the glyphs CoreText would draw.
    private static func outlined(_ element: MathElement, font: MathFont) -> [MathElement] {
        guard case let .glyphs(text, size, false, origin, color) = element,
              let mathFont = font.ctFont(size: size)
        else { return [element] }
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: mathFont]))
        var glyphs: [MathElement] = []
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            // A fallback font's glyph numbers mean nothing in the math font.
            guard let used = attributes[kCTFontAttributeName] as! CTFont?,
                  CTFontCopyPostScriptName(used) == CTFontCopyPostScriptName(mathFont)
            else { return [element] }
            let count = CTRunGetGlyphCount(run)
            var ids = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &ids)
            CTRunGetPositions(run, CFRange(), &positions)
            for index in 0..<count {
                glyphs.append(.glyph(
                    id: ids[index], size: size,
                    origin: CGPoint(x: origin.x + positions[index].x, y: origin.y + positions[index].y),
                    color: color))
            }
        }
        return glyphs
    }

    private static func stylesheet(light: ResolvedTheme, dark: ResolvedTheme) -> String {
        func colors(_ theme: ResolvedTheme) -> String {
            ColorRole.allCases.map { role in
                let color = theme[role].usingColorSpace(.sRGB) ?? .black
                func byte(_ value: CGFloat) -> Int { Int((value * 255).rounded()) }
                return "--\(role):rgba(\(byte(color.redComponent)),\(byte(color.greenComponent)),"
                    + "\(byte(color.blueComponent)),\(String(format: "%.3f", color.alphaComponent)))"
            }.joined(separator: ";")
        }
        func family(_ font: NSFont, generic: String) -> String {
            guard let name = font.familyName, !name.hasPrefix(".") else {
                return generic == "monospace"
                    ? "ui-monospace,\"SF Mono\",Menlo,Consolas,monospace"
                    : "-apple-system,system-ui,\"Segoe UI\",Roboto,sans-serif"
            }
            // Only the characters a family name has, so a theme file cannot
            // write into the page.
            let safe = name.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }
            return "\"\(safe)\",\(generic)"
        }
        func px(_ value: CGFloat) -> String { "\(value == value.rounded() ? String(Int(value)) : String(Double(value)))px" }
        func type(_ role: TextRole) -> String {
            let style = light[role]
            return "font-size:\(px(style.size));line-height:\(px(style.lineHeight));font-weight:\(Int(style.weight))"
        }
        let body = light[.body]
        let blocks = light.blocks
        let tokens = light.html
        let bodyFamily = family(body.font, generic: "serif")
        let codeFamily = family(light[.codeBlock].font, generic: "monospace")
        let headings = (1...6).map { level in
            let role = ResolvedTheme.headingRole(level)
            let style = light[role]
            return "h\(level){\(type(role));margin:\(px(style.spaceBefore)) 0 \(px(style.spaceAfter))}"
        }.joined(separator: "\n")

        return """
        :root{\(colors(light));color-scheme:\(tokens.colorScheme)}
        @media (prefers-color-scheme:dark){:root{\(colors(dark))}}
        *{box-sizing:border-box}
        body{margin:0;background:var(--page);color:var(--text);font-family:\(bodyFamily);\(type(.body))}
        main{max-width:\(px(tokens.columnWidth + 2 * tokens.paddingX));margin:0 auto;padding:\(px(tokens.paddingY)) \(px(tokens.paddingX));overflow-wrap:break-word}
        h1,h2,h3,h4,h5,h6{color:var(--heading)}
        h6{color:var(--textSecondary)}
        \(headings)
        main>:first-child{margin-top:0}
        p,blockquote,aside{margin:0 0 \(px(max(body.spaceAfter, body.spaceBefore)))}
        a{color:var(--link);text-decoration-color:var(--linkUnderline);text-underline-offset:3px}
        strong{font-weight:\(Int(light[.strong].weight))}
        del{color:var(--textSecondary)}
        code,kbd,pre{font-family:\(codeFamily)}
        code,kbd{font-size:.9em;background:var(--inlineCodeBackground);border-radius:\(px(blocks.inlineCode.cornerRadius));padding:0 \(px(blocks.inlineCode.paddingX))}
        code.html{color:var(--textSecondary)}
        figure.code{margin:\(px(blocks.codeBlock.spaceBefore)) -\(px(blocks.codeBlock.outset)) \(px(blocks.codeBlock.spaceAfter));padding:\(px(blocks.codeBlock.paddingTop + 8)) \(px(blocks.codeBlock.outset)) \(px(blocks.codeBlock.paddingBottom + 8));background:var(--codeBackground);border-radius:\(px(blocks.codeBlock.cornerRadius))}
        figcaption{\(type(.codeLabel));color:var(--textSecondary);font-family:\(bodyFamily);margin-bottom:4px}
        pre{margin:0;white-space:pre-wrap;\(type(.codeBlock));color:var(--syntaxPlain);tab-size:4}
        pre code{font-size:inherit;background:none;padding:0}
        .keyword{color:var(--syntaxKeyword)}.string{color:var(--syntaxString)}.number{color:var(--syntaxNumber)}
        .comment{color:var(--syntaxComment)}.type{color:var(--syntaxType)}.property{color:var(--syntaxProperty)}
        .function{color:var(--syntaxFunction);font-weight:600}
        .added,.removed{display:inline-block;width:100%}
        .added{color:var(--diffAdded);background:var(--diffAddedBackground)}
        .removed{color:var(--diffRemoved);background:var(--diffRemovedBackground)}
        ul,ol{margin:0 0 \(px(blocks.list.spaceAfterList));padding-left:\(px(blocks.list.textIndent))}
        li{margin-bottom:\(px(light[.list].spaceAfter))}
        li>ul,li>ol{margin:\(px(light[.list].spaceAfter)) 0 0}
        li::marker{color:var(--textSecondary);font-variant-numeric:tabular-nums}
        li.task{list-style:none;position:relative}
        li.task>.checkbox{position:absolute;left:-\(px(blocks.list.textIndent));top:\(px((body.lineHeight - blocks.checkbox.size) / 2));width:\(px(blocks.checkbox.size));height:\(px(blocks.checkbox.size));border:\(px(blocks.checkbox.borderWidth)) solid var(--checkboxBorder);border-radius:\(px(blocks.checkbox.cornerRadius));background:var(--checkboxFill);color:var(--checkboxTick);font:700 11px/\(px(blocks.checkbox.size - 2 * blocks.checkbox.borderWidth)) system-ui,sans-serif;text-align:center}
        li.task>.checkbox[aria-checked="false"]{background:none}
        li.done>.checkbox{border-color:var(--checkboxFill)}
        li.done{color:var(--textSecondary)}
        blockquote{padding-left:\(px(blocks.quote.textIndent - blocks.quote.ruleWidth));border-left:\(px(blocks.quote.ruleWidth)) solid var(--quoteRule);color:var(--quoteText)}
        aside{padding-left:\(px(blocks.alert.textIndent - blocks.alert.ruleWidth));border-left:\(px(blocks.alert.ruleWidth)) solid var(--quoteRule)}
        .callout-title{margin:0 0 \(px(blocks.alert.labelSpaceAfter));\(type(.alertLabel))}
        .callout-note{border-color:var(--alertNote)}.callout-note>.callout-title{color:var(--alertNote)}
        .callout-tip{border-color:var(--alertTip)}.callout-tip>.callout-title{color:var(--alertTip)}
        .callout-important{border-color:var(--alertImportant)}.callout-important>.callout-title{color:var(--alertImportant)}
        .callout-warning{border-color:var(--alertWarning)}.callout-warning>.callout-title{color:var(--alertWarning)}
        .callout-caution{border-color:var(--alertCaution)}.callout-caution>.callout-title{color:var(--alertCaution)}
        blockquote>:last-child,aside>:last-child{margin-bottom:0}
        .table{overflow-x:auto;margin:\(px(blocks.table.spaceBefore)) 0 \(px(blocks.table.spaceAfter))}
        table{border-collapse:collapse;font-variant-numeric:tabular-nums;\(type(.table))}
        th,td{padding:\(px(blocks.table.cellPaddingY)) 0 \(px(blocks.table.cellPaddingY)) \(px(blocks.table.columnGap));text-align:left;vertical-align:top}
        th:first-child,td:first-child{padding-left:0}
        th{\(type(.tableHeader));border-bottom:\(px(blocks.table.headerRuleWidth)) solid var(--tableHeaderRule)}
        td{border-bottom:\(px(blocks.table.rowRuleWidth)) solid var(--tableRowRule)}
        hr{border:0;border-top:\(px(blocks.rule.lineWidth)) solid var(--rule);margin:\(px(body.lineHeight)) 0}
        img{max-width:100%;height:auto;border-radius:\(px(blocks.image.cornerRadius))}
        .diagram,.math{margin:\(px(blocks.math.spaceBefore)) 0 \(px(blocks.math.spaceAfter));text-align:center;overflow-x:auto}
        .diagram svg{max-width:100%;max-height:\(px(blocks.diagram.maxHeight));height:auto;overflow:visible;font-family:\(bodyFamily)}
        .diagram svg.dark{display:none}
        @media (prefers-color-scheme:dark){.diagram svg.light{display:none}.diagram svg.dark{display:inline}}
        @media print{.diagram svg.dark{display:none}.diagram svg.light{display:inline}}
        .placeholder{display:flex;flex-direction:column;justify-content:center;height:\(px(blocks.imagePlaceholder.height));padding:0 \(px(blocks.imagePlaceholder.paddingX));background:var(--placeholderBackground);border:\(px(blocks.imagePlaceholder.borderWidth)) dashed var(--placeholderBorder);border-radius:\(px(blocks.imagePlaceholder.cornerRadius));overflow:hidden;white-space:nowrap}
        .placeholder-title{\(type(.placeholderTitle));color:var(--placeholderText)}
        .placeholder-detail{\(type(.placeholderDetail));color:var(--textSecondary)}
        .placeholder-link{display:block;text-decoration:none}
        .badge{color:var(--textSecondary);background:var(--inlineCodeBackground);border-radius:4px;padding:0 4px}
        sup{line-height:0}
        .footnotes{\(type(.footnote))}
        .footnotes hr{width:\(px(blocks.footnote.separatorWidth));margin-left:0}
        .footnote{display:flex;gap:6px}
        .footnote>.number{color:var(--textSecondary)}
        .footnote p{margin:0 0 \(px(light[.footnote].spaceAfter))}
        """
    }
}

// MARK: - Pages

/// A document laid out as the screen lays it, then cut into pages. Page breaks
/// fall between lines, never inside a table row, picture, formula or code block
/// of 12 lines or fewer; a heading stays with what follows it, and a table that
/// runs over repeats its header.
final class PrintedPages {

    /// Some lines of one paragraph, at a height on a page.
    struct Slice {
        var fragment: Int
        var lines: Range<Int>
        /// Layout height of the first line's top.
        var top: CGFloat
        var height: CGFloat
        /// Where that top goes, from the top of the page's text area.
        var y: CGFloat
    }

    /// The smallest run of lines that stays together.
    private struct Atom {
        var fragment: Int
        var lines: Range<Int>
        var top: CGFloat
        var bottom: CGFloat
        var keepsWithNext: Bool
        /// The table's header row, repeated when the table runs over.
        var header: Int?
    }

    private static let address = NSAttributedString.Key("quoin.printAddress")

    let paper: CGSize
    let theme: ResolvedTheme
    let scale: CGFloat
    /// The text container's left edge on the paper.
    let originX: CGFloat
    private(set) var pages: [[Slice]] = []
    let missingImages: [String]

    private let content = NSTextContentStorage()
    private let layout = NSTextLayoutManager()
    private let provider = FragmentProvider()
    private(set) var fragments: [DecoratedFragment] = []
    /// Heading slugs by block id: where links within the document go.
    private var slugs: [String: String] = [:]

    /// The theme as printed: light, the PDF's colours and widths.
    static func printTheme(_ theme: Theme) -> ResolvedTheme {
        let tokens = DesignTokens.shared.pdf
        return theme.adjusted(
            colors: tokens.overrides,
            columnWidth: tokens.columnWidth / tokens.scale,
            gutter: (tokens.wideWidth - tokens.columnWidth) / 2 / tokens.scale
        ).resolved(appearance: tokens.appearance)
    }

    init(markdown: String, folder: URL?, theme base: Theme, paper: CGSize) throws {
        let tokens = DesignTokens.shared.pdf
        theme = Self.printTheme(base)
        self.paper = paper
        // Narrow paper shrinks the page rather than cutting it.
        scale = min(tokens.scale, (paper.width - 48) / theme.containerWidth)
        originX = (paper.width - theme.containerWidth * scale) / 2

        let document = MarkdownConverter.parse(markdown)
        try Task.checkCancellation()
        let renderer = AttributedRenderer(theme: theme, baseURL: folder, imageResolution: .synchronousAttachment)
        missingImages = renderer.unavailableImages(in: document)
        let text = NSMutableAttributedString(attributedString: renderer.render(document).attributed)
        renderer.makePlaceholdersStatic(in: text, unreadableDetail: nil)
        // TextKit paints anything with `.link` in the system's blue, so the
        // address travels under another name.
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let value else { return }
            text.removeAttribute(.link, range: range)
            text.addAttribute(Self.address, value: value, range: range)
        }
        try Task.checkCancellation()

        content.addTextLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: theme.containerWidth, height: 0))
        container.lineFragmentPadding = 0
        layout.textContainer = container
        layout.delegate = provider
        content.textStorage = NSTextStorage(attributedString: text)
        layout.enumerateTextLayoutFragments(
            from: layout.documentRange.location, options: [.ensuresLayout]
        ) { fragment in
            if let fragment = fragment as? DecoratedFragment { fragments.append(fragment) }
            return !Task.isCancelled
        }
        try Task.checkCancellation()

        for block in document.blocks {
            if case .heading(_, _, let slug) = block.kind { slugs[block.id.description] = slug }
        }
        paginate(document)
    }

    var pageHeight: CGFloat {
        (paper.height - DesignTokens.shared.pdf.marginTop - DesignTokens.shared.pdf.marginBottom) / scale
    }

    private func string(of fragment: Int) -> NSAttributedString {
        (fragments[fragment].textElement as? NSTextParagraph)?.attributedString ?? NSAttributedString()
    }

    private func headingLevel(of fragment: Int) -> Int? {
        let string = string(of: fragment)
        guard string.length > 0 else { return nil }
        return (string.attribute(QuoinAttribute.headingLevel, at: 0, effectiveRange: nil) as? NSNumber)?.intValue
    }

    /// The thickness of the line under a table row; only rows have one.
    private func rowRule(of fragment: Int) -> CGFloat? {
        for case let .rule(_, _, _, true, thickness, _) in fragments[fragment].decoration?.marks ?? [] {
            return thickness
        }
        return nil
    }

    // MARK: Atoms

    private func atoms(_ document: QuoinDocument) -> [Atom] {
        var callouts = Set<String>()
        for block in document.blocks {
            if case .callout = block.kind { callouts.insert(block.id.description) }
        }
        var atoms: [Atom] = []
        var header: Int?
        var codeStart: Int?
        var seenBlocks = Set<String>()

        for (index, fragment) in fragments.enumerated() {
            let frame = fragment.layoutFragmentFrame
            let lines = fragment.textLineFragments
            guard !lines.isEmpty else { continue }
            let decoration = fragment.decoration
            let contentBottom = frame.maxY - fragment.gap - (decoration?.spaceBelow ?? 0)
            let isHeading = headingLevel(of: index) != nil

            var isTableRow = false
            if let thickness = rowRule(of: index) {
                isTableRow = true
                if thickness == theme.blocks.table.headerRuleWidth { header = index }
            } else {
                header = nil
            }

            // The ends of each run of lines that may be parted.
            var cuts = [0, lines.count]
            if !isTableRow, decoration?.box == nil, lines.count >= 4 {
                cuts = [0] + Array(2...lines.count - 2) + [lines.count]
            }
            if contentBottom - frame.minY > pageHeight { cuts = Array(0...lines.count) }

            let first = atoms.count
            for (start, end) in zip(cuts, cuts.dropFirst()) {
                let top = start == 0 ? frame.minY : frame.minY + lines[start].typographicBounds.minY
                let bottom = end == lines.count
                    ? contentBottom : frame.minY + lines[end - 1].typographicBounds.maxY
                atoms.append(Atom(
                    fragment: index, lines: start..<end, top: top, bottom: bottom,
                    keepsWithNext: isHeading, header: header == index ? nil : header))
            }
            if isTableRow, header == index { atoms[atoms.count - 1].keepsWithNext = true }

            // An alert's label stays with its first line.
            let string = string(of: index)
            if string.length > 0,
               let id = string.attribute(QuoinAttribute.blockID, at: 0, effectiveRange: nil) as? String,
               seenBlocks.insert(id).inserted, callouts.contains(id) {
                atoms[atoms.count - 1].keepsWithNext = true
            }

            guard let box = decoration?.box else { continue }
            if box.isFirst { codeStart = first }
            if box.isLast, let start = codeStart {
                // Up to 12 lines stay whole; longer keeps two at each end.
                let count = atoms.count - start
                for offset in 0..<count - 1 where count <= 12 || offset == 0 || offset == count - 2 {
                    atoms[start + offset].keepsWithNext = true
                }
                codeStart = nil
            }
        }
        if !atoms.isEmpty { atoms[atoms.count - 1].keepsWithNext = false }
        return atoms
    }

    // MARK: Pagination

    private func paginate(_ document: QuoinDocument) {
        let atoms = atoms(document)
        let height = pageHeight
        var page: [Slice] = []
        /// Layout height minus page height, for the page being filled.
        var shift: CGFloat = 0
        var hasText = false

        func place(_ atom: Atom) {
            if !hasText, page.isEmpty { shift = atom.top }
            if var last = page.last, last.fragment == atom.fragment, last.lines.upperBound == atom.lines.lowerBound {
                last.lines = last.lines.lowerBound..<atom.lines.upperBound
                last.height = atom.bottom - last.top
                page[page.count - 1] = last
            } else {
                page.append(Slice(
                    fragment: atom.fragment, lines: atom.lines, top: atom.top,
                    height: atom.bottom - atom.top, y: atom.top - shift))
            }
            hasText = true
        }
        func turnPage(before atom: Atom) {
            pages.append(page)
            page = []
            hasText = false
            shift = atom.top
            guard let header = atom.header else { return }
            let row = fragments[header]
            let rowHeight = row.layoutFragmentFrame.height - row.gap
            page.append(Slice(
                fragment: header, lines: 0..<row.textLineFragments.count,
                top: row.layoutFragmentFrame.minY, height: rowHeight, y: 0))
            shift = atom.top - rowHeight
        }

        var index = 0
        while index < atoms.count {
            var last = index
            while atoms[last].keepsWithNext, last + 1 < atoms.count { last += 1 }
            if !hasText, page.isEmpty { shift = atoms[index].top }
            if atoms[last].bottom - shift <= height {
                for atom in atoms[index...last] { place(atom) }
            } else if hasText {
                turnPage(before: atoms[index])
                continue
            } else {
                // Longer than a page: it has to be parted somewhere.
                for atom in atoms[index...last] {
                    if hasText, atom.bottom - shift > height { turnPage(before: atom) }
                    place(atom)
                }
            }
            index = last + 1
        }
        pages.append(page)
    }

    // MARK: Drawing

    /// Draws one page into a context whose origin is the paper's bottom left.
    func draw(page: Int, in context: CGContext, isPDF: Bool) {
        let tokens = DesignTokens.shared.pdf
        NSGraphicsContext.saveGraphicsState()
        context.saveGState()
        context.translateBy(x: originX, y: paper.height - tokens.marginTop)
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        for slice in pages[page] {
            let fragment = fragments[slice.fragment]
            let frame = fragment.layoutFragmentFrame
            let origin = CGPoint(x: frame.minX, y: slice.y - (slice.top - frame.minY))
            if isPDF { beginTag(for: slice.fragment, in: context) }
            if slice.lines == 0..<fragment.textLineFragments.count {
                fragment.draw(at: origin, in: context)
            } else {
                context.saveGState()
                context.clip(to: CGRect(x: 0, y: slice.y, width: theme.containerWidth, height: slice.height))
                fragment.drawBackdrop(at: origin, in: context)
                context.restoreGState()
                let lift = fragment.decoration?.lift ?? 0
                for line in fragment.textLineFragments[slice.lines] {
                    let bounds = line.typographicBounds
                    line.draw(at: CGPoint(x: origin.x + bounds.minX, y: origin.y + bounds.minY - lift), in: context)
                }
            }
            if isPDF { CGPDFContextEndTag(context) }
        }
        context.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
        drawPageNumber(page, in: context)
    }

    private func drawPageNumber(_ page: Int, in context: CGContext) {
        guard pages.count > 1 else { return }
        let tokens = DesignTokens.shared.pdf.pageNumber
        let font = NSFont.systemFont(ofSize: tokens.size)
        let number = NSAttributedString(
            string: String(format: tokens.format, page + 1, pages.count),
            attributes: [.font: font, .foregroundColor: theme[tokens.color]])
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        number.draw(at: CGPoint(x: (paper.width - number.size().width) / 2, y: tokens.offsetFromBottom))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Structure for screen readers: headings, pictures with their
    /// descriptions, code and table rows.
    private func beginTag(for fragment: Int, in context: CGContext) {
        let string = string(of: fragment)
        var type = CGPDFTagType.paragraph
        var alternative: String?
        if let level = headingLevel(of: fragment) {
            type = [.header1, .header2, .header3, .header4, .header5, .header6][min(max(level, 1), 6) - 1]
        } else if rowRule(of: fragment) != nil {
            type = .tableRow
        } else if fragments[fragment].decoration?.box != nil {
            type = .code
        } else {
            string.enumerateAttribute(.attachment, in: NSRange(location: 0, length: string.length)) { value, _, stop in
                guard let image = (value as? NSTextAttachment)?.image, let label = image.accessibilityDescription,
                      string.length <= 2
                else { return }
                type = .figure
                alternative = label
                stop.pointee = true
            }
        }
        let properties: [String: String] = alternative.map {
            [CGPDFTagProperty.alternativeText.rawValue as String: $0]
        } ?? [:]
        CGPDFContextBeginTag(context, type, properties as CFDictionary)
    }

    // MARK: PDF

    func pdfData(title: String) throws -> Data {
        var box = CGRect(origin: .zero, size: paper)
        let data = NSMutableData()
        let information = [kCGPDFContextTitle: title, kCGPDFContextCreator: "BitView"] as [CFString: Any]
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, information as CFDictionary)
        else { throw DocumentExporters.ExportError.conversionFailed }

        var bookmarks: [(level: Int, title: String, page: Int, rect: CGRect)] = []
        var footnotes = Set<String>()
        for page in pages.indices {
            try Task.checkCancellation()
            context.beginPDFPage(nil)
            draw(page: page, in: context, isPDF: true)
            // Annotations are given in the paper's own coordinates.
            for slice in pages[page] {
                annotate(slice, page: page, in: context, footnotes: &footnotes, bookmarks: &bookmarks)
            }
            context.endPDFPage()
        }
        if !bookmarks.isEmpty { CGPDFContextSetOutline(context, Self.outline(bookmarks)) }
        context.closePDF()
        return data as Data
    }

    private func rect(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: originX + x * scale,
               y: paper.height - DesignTokens.shared.pdf.marginTop - (y + height) * scale,
               width: width * scale, height: height * scale)
    }

    private func annotate(
        _ slice: Slice, page: Int, in context: CGContext, footnotes: inout Set<String>,
        bookmarks: inout [(level: Int, title: String, page: Int, rect: CGRect)]
    ) {
        let fragment = fragments[slice.fragment]
        let frame = fragment.layoutFragmentFrame
        let string = string(of: slice.fragment)
        guard string.length > 0 else { return }
        let top = slice.y - (slice.top - frame.minY)
        let whole = rect(x: 0, y: top, width: theme.containerWidth, height: frame.height - fragment.gap)

        if let level = headingLevel(of: slice.fragment), slice.lines.lowerBound == 0 {
            let title = string.string.trimmingCharacters(in: .whitespacesAndNewlines)
            bookmarks.append((level, title, page + 1, whole))
            if let id = string.attribute(QuoinAttribute.blockID, at: 0, effectiveRange: nil) as? String,
               let slug = slugs[id] {
                context.addDestination("heading-\(slug)" as CFString, at: CGPoint(x: whole.minX, y: whole.maxY))
            }
        }
        if let id = string.attribute(QuoinAttribute.footnoteDefinitionID, at: 0, effectiveRange: nil) as? String,
           footnotes.insert(id).inserted {
            context.addDestination("footnote-\(id)" as CFString, at: CGPoint(x: whole.minX, y: whole.maxY))
        }

        string.enumerateAttribute(Self.address, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            guard let url = value as? URL else { return }
            for line in fragment.textLineFragments[slice.lines] {
                let piece = NSIntersectionRange(line.characterRange, range)
                guard piece.length > 0 else { continue }
                let bounds = line.typographicBounds
                let minX = line.locationForCharacter(at: piece.location).x
                var maxX = line.locationForCharacter(at: NSMaxRange(piece)).x
                if maxX <= minX { maxX = bounds.width }
                let area = rect(x: frame.minX + bounds.minX + minX, y: top + bounds.minY,
                                width: maxX - minX, height: bounds.height)
                if let slug = QuoinLink.anchorSlug(from: url) {
                    context.setDestination("heading-\(slug)" as CFString, for: area)
                } else if let id = QuoinLink.footnoteID(from: url) {
                    context.setDestination("footnote-\(id)" as CFString, for: area)
                } else if Self.isExternal(url) {
                    context.setURL(url as CFURL, for: area)
                }
            }
        }
    }

    /// Web, mail and relative addresses. Task boxes and local file paths are
    /// left out.
    private static func isExternal(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return true }
        return ["http", "https", "mailto"].contains(scheme)
    }

    private static func outline(_ bookmarks: [(level: Int, title: String, page: Int, rect: CGRect)]) -> CFDictionary {
        var index = 0
        func children(deeperThan level: Int) -> [[String: Any]] {
            var entries: [[String: Any]] = []
            while index < bookmarks.count, bookmarks[index].level > level {
                let bookmark = bookmarks[index]
                index += 1
                var entry: [String: Any] = [
                    kCGPDFOutlineTitle as String: bookmark.title,
                    kCGPDFOutlineDestination as String: bookmark.page,
                    kCGPDFOutlineDestinationRect as String: bookmark.rect.dictionaryRepresentation,
                ]
                let below = children(deeperThan: bookmark.level)
                if !below.isEmpty { entry[kCGPDFOutlineChildren as String] = below }
                entries.append(entry)
            }
            return entries
        }
        return [kCGPDFOutlineChildren as String: children(deeperThan: 0)] as CFDictionary
    }
}

/// The printed pages stacked in a view, one paper size each.
final class PrintPagesView: NSView {
    let pages: PrintedPages

    init(_ pages: PrintedPages) {
        self.pages = pages
        super.init(frame: CGRect(
            x: 0, y: 0, width: pages.paper.width, height: pages.paper.height * CGFloat(pages.pages.count)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: pages.pages.count)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        CGRect(x: 0, y: pages.paper.height * CGFloat(page - 1), width: pages.paper.width, height: pages.paper.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for page in pages.pages.indices {
            let area = rectForPage(page + 1)
            guard area.intersects(dirtyRect) else { continue }
            context.saveGState()
            context.translateBy(x: 0, y: area.maxY)
            context.scaleBy(x: 1, y: -1)
            pages.draw(page: page, in: context, isPDF: false)
            context.restoreGState()
        }
    }
}

// MARK: - Output without buttons

extension AttributedRenderer {

    /// The local images that cannot be drawn, as written. Online images are
    /// not fetched by design and are not listed.
    func unavailableImages(in document: QuoinDocument) -> [String] {
        var missing: [String] = []
        func collect(_ inlines: [Inline]) {
            for inline in inlines {
                switch inline {
                case .image(let source, _):
                    switch locate(source) {
                    case .online, .file: continue
                    case .missing, .needsPermission, .unreadable:
                        if let source, !missing.contains(source) { missing.append(source) }
                    }
                case .emphasis(let children), .strong(let children), .strikethrough(let children),
                     .link(_, let children):
                    collect(children)
                default: continue
                }
            }
        }
        func blocks(_ list: [Block]) {
            for block in list {
                switch block.kind {
                case .heading(_, let content, _), .paragraph(let content): collect(content)
                case .blockQuote(let children), .callout(_, let children): blocks(children)
                case .list(let items, _, _): for item in items { blocks(item.blocks) }
                case .table(let header, let rows, _):
                    for cell in header + rows.flatMap({ $0 }) { collect(cell.inlines) }
                default: continue
                }
            }
        }
        blocks(document.blocks)
        for footnote in document.footnotes { blocks(footnote.blocks) }
        return missing
    }

    /// Removes the placeholders' buttons. With `unreadableDetail`, an image
    /// that may not be read is titled `Image` with that line under it.
    func makePlaceholdersStatic(in text: NSMutableAttributedString, unreadableDetail: String?) {
        var changes: [(range: NSRange, decoration: LineDecoration, retitle: Bool)] = []
        let key = QuoinAttribute.lineDecoration
        text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let decoration = value as? LineDecoration,
                  decoration.marks.contains(where: { if case .placeholder = $0 { true } else { false } })
            else { return }
            let copy = decoration.copyDecoration()
            var retitle = false
            copy.marks = copy.marks.map { mark in
                guard case .placeholder(var placeholder, let y) = mark else { return mark }
                if case .allowAccess = placeholder.action, let unreadableDetail {
                    retitle = true
                    placeholder.symbol = "photo"
                    placeholder.title = Self.replacingText(of: placeholder.title, with: "Image")
                    placeholder.detail = Self.replacingText(of: placeholder.detail, with: unreadableDetail)
                }
                placeholder.button = nil
                placeholder.action = nil
                return .placeholder(placeholder, y: y)
            }
            changes.append((range, copy, retitle))
        }
        for change in changes.reversed() {
            text.addAttribute(key, value: change.decoration, range: change.range)
            // The unseen title in the string, for VoiceOver and copying.
            if change.retitle {
                let title = (text.string as NSString).range(of: "Image needs permission", range: change.range)
                if title.location != NSNotFound { text.replaceCharacters(in: title, with: "Image") }
            }
        }
    }

    private static func replacingText(of original: NSAttributedString, with string: String) -> NSAttributedString {
        NSAttributedString(string: string, attributes: original.attributes(at: 0, effectiveRange: nil))
    }
}
