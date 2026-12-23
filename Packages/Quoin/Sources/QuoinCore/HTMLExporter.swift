import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Standalone HTML: one self-contained file that loads nothing.
///
/// - Local images are embedded as `data:` URIs. Online images are never
///   referenced: a placeholder stands in, with an ordinary link to the address.
/// - Raw HTML is shown as source, as on the page. Only bare `<br>`, `<kbd>`,
///   `<sub>` and `<sup>` in a line of text are written as tags, so no script,
///   handler or attribute from the file can survive.
/// - Links keep only web, mail, in-page and relative addresses.
/// - A content security policy forbids loading anything.
public enum HTMLExporter {

    /// How a formula or diagram goes into the file.
    public enum Picture: Sendable {
        /// Inline SVG markup carrying its own text alternative.
        case svg(String)
        /// Show the source instead, under this label.
        case source(label: String)
    }

    /// What the drawing code supplies, since this module has no fonts to
    /// measure with. The defaults show formulas and diagrams as source.
    public struct Rendering: Sendable {
        public var styles: String
        public var language: String
        public var diagram: @Sendable (_ source: String, _ format: DiagramFormat) -> Picture
        public var math: @Sendable (_ latex: String, _ display: Bool) -> Picture
        /// A known language's name, which also turns its syntax colours on.
        public var languageName: @Sendable (_ fence: String) -> String?

        public init(
            styles: String = "img{max-width:100%;height:auto}td,th{padding:4px 12px}",
            language: String = "en",
            diagram: @escaping @Sendable (String, DiagramFormat) -> Picture = { _, _ in .source(label: "Diagram") },
            math: @escaping @Sendable (String, Bool) -> Picture = { _, _ in .source(label: "Math") },
            languageName: @escaping @Sendable (String) -> String? = { _ in nil }
        ) {
            self.styles = styles
            self.language = language
            self.diagram = diagram
            self.math = math
            self.languageName = languageName
        }
    }

    public struct Output: Sendable {
        public var html: String
        /// Images that could not be included, as written in the document.
        public var missingImages: [String]
    }

    static let contentSecurityPolicy =
        "default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"

    /// `baseURL` is the document's folder, for relative image paths.
    public static func export(
        _ document: QuoinDocument,
        title: String = "Document",
        baseURL: URL? = nil,
        rendering: Rendering = Rendering()
    ) -> Output {
        var writer = Writer(baseURL: baseURL, rendering: rendering)
        for block in document.blocks { writer.block(block) }
        writer.footnotes(document.footnotes)

        let html = """
        <!doctype html>
        <html lang="\(escapeAttribute(rendering.language))">
        <head>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <title>\(escape(title))</title>
        <style>\(rendering.styles)</style>
        </head>
        <body>
        <main>
        \(writer.out)</main>
        </body>
        </html>

        """
        return Output(html: html, missingImages: writer.missing)
    }

    // MARK: - Body

    private struct Writer {
        let baseURL: URL?
        let rendering: Rendering
        var out = ""
        var missing: [String] = []
        private var insideLink = false

        init(baseURL: URL?, rendering: Rendering) {
            self.baseURL = baseURL
            self.rendering = rendering
        }

        mutating func block(_ block: Block) {
            switch block.kind {
            case .heading(let level, let inlines, let slug):
                let tag = "h\(min(max(level, 1), 6))"
                out += "<\(tag) id=\"\(escapeAttribute(slug))\" dir=\"auto\">"
                self.inlines(inlines)
                out += "</\(tag)>\n"
            case .paragraph(let inlines):
                if let image = Self.loneImage(inlines) {
                    out += "<p class=\"figure\">"
                    self.image(source: image.source, alt: image.alt, alone: true)
                } else {
                    out += "<p dir=\"auto\">"
                    self.inlines(inlines)
                }
                out += "</p>\n"
            case .codeBlock(let language, let code):
                codeBlock(code, fence: language?.split(separator: " ").first.map(String.init))
            case .frontMatter(let yaml):
                sourceBox(yaml, label: "Front matter")
            case .htmlBlock(let html):
                sourceBox(html.trimmingCharacters(in: .newlines), label: "HTML")
            case .diagram(let source, let format):
                switch rendering.diagram(source, format) {
                case .svg(let svg): out += "<div class=\"diagram\">\(svg)</div>\n"
                case .source(let label): sourceBox(source, label: label)
                }
            case .mathBlock(let latex):
                if MathMacros.isDefinitionOnly(latex, table: MathMacroTable()) {
                    sourceBox(latex, label: "Math macros")
                    return
                }
                switch rendering.math(latex, true) {
                case .svg(let svg): out += "<div class=\"math\">\(svg)</div>\n"
                case .source(let label): sourceBox(latex, label: label)
                }
            case .table(let header, let rows, let alignments):
                table(header: header, rows: rows, alignments: alignments)
            case .list(let items, let ordered, let start):
                list(items, ordered: ordered, start: start)
            case .blockQuote(let children):
                out += "<blockquote>\n"
                for child in children { self.block(child) }
                out += "</blockquote>\n"
            case .callout(let kind, let children):
                let title = kind == .danger ? "Caution" : kind.title
                out += "<aside class=\"callout callout-\(kind == .danger ? "caution" : kind.rawValue)\">\n"
                out += "<p class=\"callout-title\">\(title)</p>\n"
                for child in children { self.block(child) }
                out += "</aside>\n"
            case .thematicBreak:
                out += "<hr>\n"
            }
        }

        private mutating func list(_ items: [ListItem], ordered: Bool, start: Int) {
            let tag = ordered ? "ol" : "ul"
            let attribute = ordered && start != 1 ? " start=\"\(start)\"" : ""
            out += "<\(tag)\(attribute)>\n"
            for item in items {
                if let task = item.task {
                    let checked = task == .checked
                    out += "<li class=\"task\(checked ? " done" : "")\" dir=\"auto\">"
                    // Not a form control: browsers grey a disabled one out of sight.
                    out += "<span class=\"checkbox\" role=\"checkbox\" aria-checked=\"\(checked)\" aria-disabled=\"true\" "
                    out += "aria-label=\"\(checked ? "Finished task" : "Open task")\">\(checked ? "✓" : "")</span>"
                } else {
                    out += "<li dir=\"auto\">"
                }
                // A first paragraph sits on the marker's line without its own margins.
                var blocks = item.blocks[...]
                if let first = blocks.first, case .paragraph(let inlines) = first.kind,
                   Self.loneImage(inlines) == nil {
                    self.inlines(inlines)
                    blocks = blocks.dropFirst()
                }
                for child in blocks { self.block(child) }
                out += "</li>\n"
            }
            out += "</\(tag)>\n"
        }

        private mutating func table(header: [TableCell], rows: [[TableCell]], alignments: [TableAlignment]) {
            func align(_ index: Int) -> String {
                guard index < alignments.count else { return "" }
                return switch alignments[index] {
                case .left: " style=\"text-align:left\""
                case .center: " style=\"text-align:center\""
                case .right: " style=\"text-align:right\""
                case .none: ""
                }
            }
            out += "<div class=\"table\"><table>\n<thead><tr>"
            for (index, cell) in header.enumerated() {
                out += "<th scope=\"col\"\(align(index))>"
                inlines(cell.inlines)
                out += "</th>"
            }
            out += "</tr></thead>\n<tbody>\n"
            for row in rows {
                out += "<tr>"
                for (index, cell) in row.enumerated() {
                    out += "<td\(align(index))>"
                    inlines(cell.inlines)
                    out += "</td>"
                }
                out += "</tr>\n"
            }
            out += "</tbody>\n</table></div>\n"
        }

        mutating func footnotes(_ footnotes: [Footnote]) {
            guard !footnotes.isEmpty else { return }
            out += "<section class=\"footnotes\" aria-label=\"Footnotes\">\n<hr>\n"
            for footnote in footnotes {
                out += "<div class=\"footnote\" id=\"fn-\(escapeAttribute(footnote.id))\">"
                out += "<span class=\"number\">\(footnote.index).</span>\n<div>\n"
                for child in footnote.blocks { block(child) }
                out += "</div></div>\n"
            }
            out += "</section>\n"
        }

        // MARK: Code

        private mutating func sourceBox(_ source: String, label: String) {
            out += "<figure class=\"code\"><figcaption>\(escape(label))</figcaption>"
            out += "<pre><code>\(escape(source))</code></pre></figure>\n"
        }

        private mutating func codeBlock(_ code: String, fence: String?) {
            let body = code.hasSuffix("\n") ? String(code.dropLast()) : code
            let name = fence?.lowercased() ?? ""
            let known = fence.flatMap(rendering.languageName)
            out += "<figure class=\"code\">"
            if let fence, !fence.isEmpty { out += "<figcaption>\(escape(known ?? fence))</figcaption>" }
            out += "<pre><code\(name.isEmpty ? "" : " class=\"language-\(escapeAttribute(name))\"")>"
            if ["diff", "patch"].contains(name) {
                out += body.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                    switch line.first {
                    case "+": "<span class=\"added\">\(escape(String(line)))</span>"
                    case "-": "<span class=\"removed\">\(escape(String(line)))</span>"
                    default: escape(String(line))
                    }
                }.joined(separator: "\n")
            } else if known != nil {
                highlighted(body, language: name)
            } else {
                out += escape(body)
            }
            out += "</code></pre></figure>\n"
        }

        private mutating func highlighted(_ code: String, language: String) {
            let characters = Array(code)
            let isData = ["json", "yaml", "yml", "toml", "ini"].contains(language)
            var written = 0
            func plain(to end: Int) {
                if end > written { out += escape(String(characters[written..<end])) }
            }
            for token in SyntaxHighlighter.highlight(code: code, language: language) {
                let start = max(token.range.lowerBound, written)
                let end = min(token.range.upperBound, characters.count)
                guard start < end else { continue }
                plain(to: start)
                var kind = "\(token.kind)"
                if token.kind == .string, isData,
                   let next = characters[end...].first(where: { $0 != " " }), next == ":" || next == "=" {
                    kind = "property"
                }
                out += "<span class=\"\(kind)\">\(escape(String(characters[start..<end])))</span>"
                written = end
            }
            plain(to: characters.count)
        }

        // MARK: Inlines

        private mutating func inlines(_ inlines: [Inline]) {
            for inline in inlines {
                switch inline {
                case .text(let text):
                    out += escape(text)
                case .code(let code):
                    out += "<code>\(escape(code))</code>"
                case .emphasis(let children):
                    wrap("em", children)
                case .strong(let children):
                    wrap("strong", children)
                case .strikethrough(let children):
                    wrap("del", children)
                case .link(let destination, let children):
                    guard !insideLink, let destination, isSafeLink(destination) else {
                        self.inlines(children)
                        continue
                    }
                    out += "<a href=\"\(escapeAttribute(destination))\">"
                    insideLink = true
                    self.inlines(children)
                    insideLink = false
                    out += "</a>"
                case .image(let source, let alt):
                    image(source: source, alt: alt, alone: false)
                case .math(let latex):
                    switch rendering.math(latex, false) {
                    case .svg(let svg): out += "<span class=\"math-inline\">\(svg)</span>"
                    case .source: out += "<code>$\(escape(latex))$</code>"
                    }
                case .footnoteReference(let id, let index):
                    out += "<sup><a href=\"#fn-\(escapeAttribute(id))\">\(index)</a></sup>"
                case .softBreak:
                    out += " "
                case .lineBreak:
                    out += "<br>"
                case .html(let raw):
                    switch raw.lowercased().filter({ $0 != " " }) {
                    case "<br>", "<br/>": out += "<br>"
                    case "<kbd>": out += "<kbd>"
                    case "</kbd>": out += "</kbd>"
                    case "<sub>": out += "<sub>"
                    case "</sub>": out += "</sub>"
                    case "<sup>": out += "<sup>"
                    case "</sup>": out += "</sup>"
                    default: out += "<code class=\"html\">\(escape(raw))</code>"
                    }
                }
            }
        }

        private mutating func wrap(_ tag: String, _ children: [Inline]) {
            out += "<\(tag)>"
            inlines(children)
            out += "</\(tag)>"
        }

        // MARK: Images

        private static func loneImage(_ inlines: [Inline]) -> (source: String?, alt: String)? {
            var found: (source: String?, alt: String)?
            for inline in inlines {
                switch inline {
                case .image(let source, let alt):
                    guard found == nil else { return nil }
                    found = (source, alt)
                case .text(let text) where text.allSatisfy(\.isWhitespace): continue
                case .softBreak: continue
                default: return nil
                }
            }
            return found
        }

        private mutating func image(source: String?, alt: String, alone: Bool) {
            guard let source, !source.isEmpty else {
                return placeholder(title: "Image not found", detail: "", alt: alt, alone: alone)
            }
            let remote: URL? = source.hasPrefix("//") ? URL(string: "https:" + source) : URL(string: source)
            let scheme = remote?.scheme?.lowercased()
            if source.lowercased().hasPrefix("data:image/") {
                out += "<img src=\"\(escapeAttribute(source))\" alt=\"\(escapeAttribute(alt))\">"
                return
            }
            // A one-letter scheme is not a scheme; `file:` is read from disk.
            if let scheme, scheme.count > 1, scheme != "file" {
                let web = scheme == "http" || scheme == "https"
                let host = remote?.host() ?? scheme
                return placeholder(
                    title: alt.isEmpty ? "Image" : alt, detail: "Online image, not loaded: \(host)",
                    alt: alt, alone: alone,
                    link: web ? (source.hasPrefix("//") ? "https:" + source : source) : nil)
            }
            let file: URL?
            if scheme == "file" {
                file = remote
            } else {
                let path = source.removingPercentEncoding ?? source
                file = path.hasPrefix("/") ? URL(filePath: path) : baseURL?.appending(path: path).standardizedFileURL
            }
            guard let file, let picture = Self.embedded(file) else {
                missing.append(source)
                let found = file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                return placeholder(
                    title: found ? "Image can’t be shown" : "Image not found", detail: source,
                    alt: alt, alone: alone)
            }
            out += "<img src=\"\(picture.uri)\" alt=\"\(escapeAttribute(alt))\""
            if let width = picture.width { out += " width=\"\(width)\"" }
            out += ">"
        }

        private mutating func placeholder(
            title: String, detail: String, alt: String, alone: Bool, link: String? = nil
        ) {
            if let link, !insideLink { out += "<a class=\"placeholder-link\" href=\"\(escapeAttribute(link))\">" }
            if alone {
                out += "<span class=\"placeholder\"><span class=\"placeholder-title\">\(escape(title))</span>"
                if !detail.isEmpty { out += "<span class=\"placeholder-detail\">\(escape(detail))</span>" }
                out += "</span>"
            } else {
                out += "<span class=\"badge\">\(escape(alt.isEmpty ? "Image" : alt))</span>"
            }
            if link != nil, !insideLink { out += "</a>" }
        }

        /// The file as a `data:` URI, when it is a picture. Anything else a
        /// document points at stays out of the file.
        private static func embedded(_ url: URL) -> (uri: String, width: Int?)? {
            let file = url.resolvingSymlinksInPath()
            // A pipe or device would block or never end.
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let data = try? Data(contentsOf: file, options: .mappedIfSafe)
            else { return nil }
            if file.pathExtension.lowercased() == "svg" {
                guard data.prefix(4096).range(of: Data("<svg".utf8)) != nil else { return nil }
                return ("data:image/svg+xml;base64,\(data.base64EncodedString())", nil)
            }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let identifier = CGImageSourceGetType(source),
                  let mime = UTType(identifier as String)?.preferredMIMEType, mime.hasPrefix("image/"),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  var width = properties[kCGImagePropertyPixelWidth] as? Double,
                  var height = properties[kCGImagePropertyPixelHeight] as? Double,
                  width > 0, height > 0
            else { return nil }
            if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation > 4 {
                (width, height) = (height, width)
            }
            // A screenshot taken at 2x says so in its resolution.
            if let dpi = properties[kCGImagePropertyDPIWidth] as? Double, dpi >= 143 {
                width *= 72 / dpi
                height *= 72 / dpi
            }
            // Never enlarged, and at most 720 high.
            width *= min(1, 720 / height)
            return ("data:\(mime);base64,\(data.base64EncodedString())", Int(width.rounded()))
        }

        /// Web, mail, in-page and relative addresses. `javascript:`, `data:`,
        /// `file:` and the rest do not become links.
        private func isSafeLink(_ destination: String) -> Bool {
            // Browsers ignore spaces and control characters inside a scheme.
            let cleaned = String(String.UnicodeScalarView(destination.unicodeScalars.filter { $0.value > 0x20 }))
            guard let colon = cleaned.firstIndex(of: ":") else { return true }
            let scheme = cleaned[..<colon]
            if scheme.contains(where: { "/?#".contains($0) }) { return true }
            return ["http", "https", "mailto"].contains(scheme.lowercased())
        }
    }

    // MARK: - Escaping

    static func escape(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == 0x26 || $0 == 0x3C || $0 == 0x3E }) else { return text }
        return text
            .replacingOccurrences(of: "&", with: "&amp;", options: .literal)
            .replacingOccurrences(of: "<", with: "&lt;", options: .literal)
            .replacingOccurrences(of: ">", with: "&gt;", options: .literal)
    }

    public static func escapeAttribute(_ text: String) -> String {
        escape(text).replacingOccurrences(of: "\"", with: "&quot;", options: .literal)
    }
}
