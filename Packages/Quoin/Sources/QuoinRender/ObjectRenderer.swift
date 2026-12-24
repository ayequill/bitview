import AppKit
import ImageIO
import BitViewKit
import MermaidRender
import QuoinCore
import VinculumRender

/// What became of an image's address.
enum ImageLocation: Equatable {
    case online(host: String, address: String)
    case file(URL)
    case missing(String)
    case needsPermission(String, URL)
    case unreadable(String)
}

extension AttributedRenderer {

    // MARK: - Code boxes

    func codeLines(language: String?, code: String, context: BlockContext) -> [Line] {
        let body = code.hasSuffix("\n") ? String(code.dropLast()) : code
        let name = language?.split(separator: " ").first.map(String.init) ?? ""
        let text = highlighted(body, language: name)
        let lines = codeBox(Self.splitLines(text), label: name.isEmpty ? nil : Self.languageName(name), context: context)
        lines.first?.decoration.copyText = body
        if ["diff", "patch"].contains(name.lowercased()) {
            for line in lines { colorDiffLine(line) }
        }
        return lines
    }

    func plainLines(_ text: String, color: NSColor) -> [NSMutableAttributedString] {
        let body = text.trimmingCharacters(in: .newlines)
        return Self.splitLines(NSMutableAttributedString(string: body, attributes: [
            .font: theme[.codeBlock].font, .foregroundColor: color,
        ]))
    }

    static func splitLines(_ text: NSMutableAttributedString) -> [NSMutableAttributedString] {
        let string = text.string as NSString
        var lines: [NSMutableAttributedString] = []
        var start = 0
        while true {
            let newline = string.range(of: "\n", range: NSRange(location: start, length: string.length - start))
            let end = newline.location == NSNotFound ? string.length : newline.location
            lines.append(NSMutableAttributedString(
                attributedString: text.attributedSubstring(from: NSRange(location: start, length: end - start))))
            guard newline.location != NSNotFound else { return lines }
            start = newline.location + 1
        }
    }

    /// The box around code, front matter, HTML and source that can't be drawn.
    /// A label row sits above the lines and an empty row below them, where the
    /// fences go when the block is active.
    func codeBox(_ texts: [NSMutableAttributedString], label: String?, context: BlockContext) -> [Line] {
        let metrics = theme.blocks.codeBlock
        let lines = texts.enumerated().map { index, text in
            codeLine(text, isFirst: index == 0, isLast: index == texts.count - 1, context: context)
        }
        guard let first = lines.first, let last = lines.last else { return lines }
        first.decoration.top = metrics.paddingTop + metrics.fenceRowHeight
        if let label {
            let style = theme[.codeLabel]
            let text = NSAttributedString(string: label, attributes: [.font: style.font, .foregroundColor: style.color])
            first.decoration.marks.append(.label(
                text, x: context.indent,
                y: (metrics.paddingTop + (metrics.fenceRowHeight - text.size().height) / 2).rounded()))
        }
        last.decoration.bottom = metrics.fenceRowHeight + metrics.paddingBottom
        return lines
    }

    /// One paragraph of a code box, without the padding at its ends.
    func codeLine(
        _ text: NSMutableAttributedString, isFirst: Bool, isLast: Bool, context: BlockContext,
        style: TextStyle? = nil, border: NSColor? = nil
    ) -> Line {
        let style = style ?? theme[.codeBlock]
        let metrics = theme.blocks.codeBlock
        let column = style.font.width(of: "0")
        let line = line(text, style: style, context: context)
        line.paragraph.headIndent += CGFloat(metrics.wrapIndentColumns) * column
        line.paragraph.defaultTabInterval = CGFloat(metrics.tabColumns) * column
        line.paragraph.lineBreakMode = .byWordWrapping
        // A box nested in a list or quote reaches less far, clear of its marker.
        line.decoration.box = LineDecoration.Box(
            fill: theme[.codeBackground], border: border, borderWidth: metrics.borderWidth,
            radius: metrics.cornerRadius,
            left: context.indent == 0 ? -metrics.outset : context.indent - (metrics.outset * 0.6).rounded(),
            right: metrics.outset, isFirst: isFirst, isLast: isLast)
        return line
    }

    private func colorDiffLine(_ line: Line) {
        let color: ColorRole
        let fill: ColorRole
        switch line.text.string.first {
        case "+": (color, fill) = (.diffAdded, .diffAddedBackground)
        case "-": (color, fill) = (.diffRemoved, .diffRemovedBackground)
        default: return
        }
        line.text.addAttribute(.foregroundColor, value: theme[color],
                               range: NSRange(location: 0, length: line.text.length))
        line.decoration.marks.append(.lineFill(theme[fill]))
    }

    static let languageNames: [String: String] = [
        "swift": "Swift", "python": "Python", "py": "Python", "javascript": "JavaScript", "js": "JavaScript",
        "typescript": "TypeScript", "ts": "TypeScript", "jsx": "JSX", "tsx": "TSX", "go": "Go",
        "rust": "Rust", "rs": "Rust", "ruby": "Ruby", "rb": "Ruby", "c": "C", "h": "C", "cpp": "C++",
        "c++": "C++", "objc": "Objective-C", "objective-c": "Objective-C", "java": "Java",
        "kotlin": "Kotlin", "kt": "Kotlin", "sh": "Shell", "shell": "Shell", "bash": "Bash", "zsh": "Zsh",
        "sql": "SQL", "yaml": "YAML", "yml": "YAML", "toml": "TOML", "ini": "INI", "json": "JSON",
        "html": "HTML", "xml": "XML", "css": "CSS", "diff": "Diff", "patch": "Diff",
    ]

    static func languageName(_ name: String) -> String { languageNames[name.lowercased()] ?? name }

    /// Code in its syntax colours. Unknown languages stay plain.
    func highlighted(_ code: String, language: String) -> NSMutableAttributedString {
        let style = theme[.codeBlock]
        let text = NSMutableAttributedString(string: code, attributes: [
            .font: style.font, .foregroundColor: theme[.syntaxPlain],
        ])
        let name = language.lowercased()
        guard Self.languageNames[name] != nil, name != "diff", name != "patch" else { return text }

        let characters = Array(code)
        var offsets = [Int](repeating: 0, count: characters.count + 1)
        for index in characters.indices { offsets[index + 1] = offsets[index] + characters[index].utf16.count }
        func color(_ range: Range<Int>, _ role: ColorRole) {
            text.addAttribute(.foregroundColor, value: theme[role], range: NSRange(
                location: offsets[range.lowerBound], length: offsets[range.upperBound] - offsets[range.lowerBound]))
        }
        let isData = ["json", "yaml", "yml", "toml", "ini"].contains(name)
        func isKey(after end: Int) -> Bool {
            guard isData else { return false }
            var index = end
            while index < characters.count, characters[index] == " " { index += 1 }
            return index < characters.count && (characters[index] == ":" || characters[index] == "=")
        }

        var inToken = [Bool](repeating: false, count: characters.count)
        for token in SyntaxHighlighter.highlight(code: code, language: name) {
            let range = token.range.lowerBound..<min(token.range.upperBound, characters.count)
            for index in range { inToken[index] = true }
            switch token.kind {
            case .keyword: color(range, .syntaxKeyword)
            case .string: color(range, isKey(after: range.upperBound) ? .syntaxProperty : .syntaxString)
            case .number: color(range, .syntaxNumber)
            case .comment: color(range, .syntaxComment)
            case .type: color(range, .syntaxType)
            case .function:
                color(range, .syntaxFunction)
                text.addAttribute(.font, value: theme.syntaxFunctionFont, range: NSRange(
                    location: offsets[range.lowerBound],
                    length: offsets[range.upperBound] - offsets[range.lowerBound]))
            }
        }
        for index in characters.indices where !inToken[index] {
            let character = characters[index]
            if character.isPunctuation || character.isSymbol, character != "_" {
                color(index..<index + 1, .syntaxPunctuation)
            }
        }
        return text
    }

    // MARK: - Diagrams

    /// The type a diagram source names, and whether it is drawn natively.
    static func diagramType(source: String, format: DiagramFormat) -> (name: String, isSupported: Bool) {
        guard format == .mermaid else { return (format.fenceLanguage, false) }
        var inFrontMatter = false
        for line in source.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { inFrontMatter.toggle(); continue }
            if inFrontMatter || trimmed.isEmpty || trimmed.hasPrefix("%%") { continue }
            let name = String(trimmed.prefix { !$0.isWhitespace && $0 != ";" })
            let supported: Set = [
                "graph", "flowchart", "sequenceDiagram", "classDiagram", "classDiagram-v2",
                "stateDiagram", "stateDiagram-v2", "erDiagram",
            ]
            return (name, supported.contains(name))
        }
        return ("diagram", false)
    }

    /// The source and spacing a diagram is drawn from, on the page and in
    /// exports. Colours set in the source are dropped, so the theme's contrast
    /// holds.
    func diagramInput(_ source: String) -> (source: String, spacing: DiagramSpacing) {
        var plain = source.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                let trimmed = line.drop { $0 == " " || $0 == "\t" }
                return !["style ", "classDef ", "linkStyle "].contains { trimmed.hasPrefix($0) }
            }
            .joined(separator: "\n")
            .replacingOccurrences(of: ":::[A-Za-z0-9_-]+", with: "", options: .regularExpression)
        let kind = Self.diagramType(source: plain, format: .mermaid).name
        if kind.hasPrefix("stateDiagram") {
            plain = plain.split(separator: "\n", omittingEmptySubsequences: false)
                .map(Self.wrappingTransitionLabel)
                .joined(separator: "\n")
        }
        // Between the rows of state, class and entity diagrams the layout keeps
        // its own gap, which makes room for edge labels and end marks.
        let metrics = theme.blocks.diagram
        let spacing = DiagramSpacing(
            nodeGap: metrics.nodeGapX, layerGap: ["graph", "flowchart"].contains(kind) ? metrics.nodeGapY : nil,
            textScale: theme[.diagram].size / 12)
        return (plain, spacing)
    }

    /// A long transition label on two lines, so it fits between the edges of
    /// neighbouring states.
    private static func wrappingTransitionLabel(_ line: Substring) -> String {
        guard line.contains("-->"), let colon = line.lastIndex(of: ":") else { return String(line) }
        var label = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        let spaces = label.indices.filter { label[$0] == " " }
        let middle = label.count / 2
        guard label.count > 14, let split = spaces.min(by: {
            abs(label.distance(from: label.startIndex, to: $0) - middle)
                < abs(label.distance(from: label.startIndex, to: $1) - middle)
        }) else { return String(line) }
        label.replaceSubrange(split...split, with: "<br/>")
        return "\(line[...colon]) \(label)"
    }

    /// The diagram as a picture no wider than the column and no taller than the
    /// tokens allow.
    func diagramPicture(_ source: String) -> (image: NSImage, size: CGSize)? {
        guard EngineLimits.drawsDiagram(source) else { return nil }
        let input = diagramInput(source)
        let metrics = theme.blocks.diagram
        guard let string = MermaidRenderer.attachmentString(
                source: input.source, theme: theme.diagramTheme, spacing: input.spacing),
              string.length > 0,
              let attachment = string.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment,
              let image = attachment.image
        else { return nil }
        let natural = attachment.bounds.size == .zero ? image.size : attachment.bounds.size
        let fit = min(1, theme.columnWidth / max(natural.width, 1), metrics.maxHeight / max(natural.height, 1))
        image.accessibilityDescription = BlockAccessibility.diagramLabel(
            narration: MermaidRenderer.altText(source: input.source))
        return (image, CGSize(width: (natural.width * fit).rounded(), height: (natural.height * fit).rounded()))
    }

    func diagramLines(source: String, format: DiagramFormat, context: BlockContext) -> [Line] {
        let type = Self.diagramType(source: source, format: format)
        let code = plainLines(source, color: theme[.syntaxPlain])
        guard type.isSupported else {
            let name = format == .mermaid ? "Mermaid \(type.name)" : type.name
            return codeBox(
                code, label: "\(name), shown as source because this diagram type is not supported",
                context: context)
        }
        guard let picture = diagramPicture(source) else {
            return codeBox(code, label: "Diagram, shown as source because it can’t be read", context: context)
        }
        return [pictureLine(picture.image, size: picture.size, centred: true, context: context)]
    }

    /// A picture on its own line.
    private func pictureLine(_ image: NSImage, size: CGSize, centred: Bool, context: BlockContext) -> Line {
        let attachment = FittingImageTextAttachment(
            image: image, naturalSize: size, horizontalInset: 2 * theme.gutter + context.indent)
        let text = NSMutableAttributedString(attachment: attachment)
        // A tiny font, so the line is as tall as the picture and no taller.
        let font = NSFont.systemFont(ofSize: 1)
        text.addAttributes([.font: font, .foregroundColor: theme[.text]],
                           range: NSRange(location: 0, length: text.length))
        let paragraph = paragraphStyle(lineHeight: 0, indent: context.indent)
        if centred { paragraph.alignment = .center }
        let decoration = LineDecoration(gutter: theme.gutter)
        decoration.bars = context.bars
        return Line(text: text, paragraph: paragraph, decoration: decoration, font: font)
    }

    // MARK: - Math

    /// A display formula at the size the tokens give.
    func formulaPicture(_ latex: String) -> (image: NSImage, size: CGSize)? {
        // Vinculum sets display math 1.15 times its base size.
        guard EngineLimits.drawsFormula(latex), let formula = MathImageRenderer.rendered(
            latex: latex, display: true, mathTheme: theme.mathTheme(ink: theme[.text]),
            baseSize: theme[.mathDisplay].size / 1.15)
        else { return nil }
        return (formula.image, formula.image.size)
    }

    func mathLines(latex: String, context: BlockContext) -> [Line] {
        if MathMacros.isDefinitionOnly(latex, table: MathMacroTable()) {
            return codeBox(plainLines(latex, color: theme[.syntaxPlain]), label: "Math macros", context: context)
        }
        guard let formula = formulaPicture(latex) else {
            return codeBox(
                plainLines(latex, color: theme[.syntaxPlain]),
                label: "Math, shown as source because it can’t be read", context: context)
        }
        let line = pictureLine(formula.image, size: formula.size, centred: true, context: context)
        let spare = max(0, theme.blocks.math.minHeight - formula.size.height)
        line.decoration.top = (spare / 2).rounded(.down)
        line.decoration.bottom = spare - line.decoration.top
        return [line]
    }

    // MARK: - Images

    /// The source and alt text of a paragraph that holds only an image.
    static func loneImage(_ inlines: [Inline]) -> (source: String?, alt: String)? {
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

    func locate(_ source: String?) -> ImageLocation {
        guard let source, !source.isEmpty else { return .missing("") }
        if source.hasPrefix("//") {
            return .online(host: URL(string: "https:" + source)?.host ?? source, address: source)
        }
        if let url = URL(string: source), let scheme = url.scheme?.lowercased(), scheme.count > 1, scheme != "file" {
            return .online(host: url.host ?? scheme, address: source)
        }
        let file: URL
        if source.hasPrefix("file:"), let url = URL(string: source) {
            file = url
        } else {
            let path = source.removingPercentEncoding ?? source
            if path.hasPrefix("/") {
                file = URL(filePath: path)
            } else if let baseURL {
                file = baseURL.appending(path: path).standardizedFileURL
            } else {
                return .missing(source)
            }
        }
        let descriptor = open(file.path, O_RDONLY | O_NONBLOCK)
        guard descriptor >= 0 else {
            return errno == EPERM || errno == EACCES ? .needsPermission(source, file) : .missing(source)
        }
        close(descriptor)
        return Self.imageSize(at: file) == nil ? .unreadable(source) : .file(file)
    }

    /// An image's size in points, read from its header.
    static func imageSize(at url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              var height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
              width > 0, height > 0
        else { return nil }
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation > 4 {
            (width, height) = (height, width)
        }
        // A screenshot taken at 2x says so in its resolution.
        if let dpi = properties[kCGImagePropertyDPIWidth] as? CGFloat, dpi >= 143 {
            width *= 72 / dpi
            height *= 72 / dpi
        }
        return CGSize(width: width, height: height)
    }

    /// An image at the size it is shown: never enlarged, within the column and
    /// the height limit. Nil while it decodes.
    func imagePicture(_ url: URL, width: CGFloat) -> (image: NSImage?, size: CGSize)? {
        guard let natural = Self.imageSize(at: url) else { return nil }
        let metrics = theme.blocks.image
        let fit = min(1, width / natural.width, metrics.maxHeight / natural.height)
        let size = CGSize(width: (natural.width * fit).rounded(), height: (natural.height * fit).rounded())
        let pixels = theme.columnWidth * 2
        let decoded = imageResolution == .synchronousAttachment
            ? AsyncImageStore.shared.imageSynchronously(at: url, maxDimension: pixels)
            : AsyncImageStore.shared.image(at: url, maxDimension: pixels, onReady: onContentReady ?? {})
        guard let decoded else { return (nil, size) }
        let radius = metrics.cornerRadius
        let rounded = NSImage(size: size, flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            decoded.draw(in: rect)
            return true
        }
        return (rounded, size)
    }

    func imageLine(source: String?, alt: String, context: BlockContext, isPending: inout Bool) -> Line {
        let location = locate(source)
        if case .file(let url) = location, imageResolution != .textReference,
           let picture = imagePicture(url, width: theme.columnWidth - context.indent) {
            isPending = isPending || picture.image == nil
            // While it decodes, its room is held so nothing moves afterwards.
            let image = picture.image ?? NSImage(size: picture.size, flipped: false) { _ in true }
            image.accessibilityDescription = alt
            return pictureLine(image, size: picture.size, centred: false, context: context)
        }
        if imageResolution == .textReference {
            let style = theme[.body]
            let name = alt.isEmpty ? "Image: \(source ?? "")" : "\(alt) (\(source ?? ""))"
            return line(NSMutableAttributedString(string: name, attributes: [
                .font: style.font, .foregroundColor: theme[.textSecondary],
            ]), style: style, context: context)
        }
        let placeholder = placeholder(for: location, alt: alt)
        // The title is in the string, unseen, for VoiceOver and copying.
        // Too small to see even when dimming recolours it.
        let font = NSFont.systemFont(ofSize: 0.01)
        let text = NSMutableAttributedString(string: placeholder.title.string, attributes: [
            .font: font, .foregroundColor: NSColor.clear,
        ])
        let paragraph = paragraphStyle(lineHeight: placeholder.height, indent: context.indent)
        paragraph.maximumLineHeight = placeholder.height
        paragraph.lineBreakMode = .byTruncatingTail
        let decoration = LineDecoration(gutter: theme.gutter)
        decoration.bars = context.bars
        decoration.marks.append(.placeholder(placeholder, y: 0))
        return Line(text: text, paragraph: paragraph, decoration: decoration, font: font)
    }

    func placeholder(for location: ImageLocation, alt: String) -> LineDecoration.Placeholder {
        let symbol: String
        let title: String
        let detail: String
        var button: String?
        var action: LineDecoration.Placeholder.Action?
        switch location {
        case .online(let host, let address):
            symbol = "network.slash"
            title = alt.isEmpty ? "Image" : alt
            detail = "Online image, not loaded: \(host)"
            button = "Copy Link"
            action = .copyLink(address)
        case .missing(let path):
            symbol = "photo"
            title = "Image not found"
            detail = path
        case .needsPermission(let path, let url):
            symbol = "lock"
            title = "Image needs permission"
            detail = "\(path) is in a folder BitView cannot read."
            button = "Allow Access…"
            action = .allowAccess(url)
        case .unreadable, .file:
            symbol = "photo"
            title = "Image can’t be shown"
            detail = "The file is damaged or not an image."
        }
        let metrics = theme.blocks.imagePlaceholder
        let titleStyle = theme[.placeholderTitle]
        let detailStyle = theme[.placeholderDetail]
        func text(_ string: String, _ style: TextStyle, _ color: NSColor) -> NSAttributedString {
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = style.lineHeight
            paragraph.maximumLineHeight = style.lineHeight
            paragraph.lineBreakMode = .byTruncatingTail
            return NSAttributedString(string: string, attributes: [
                .font: style.font, .foregroundColor: color, .paragraphStyle: paragraph,
            ])
        }
        return LineDecoration.Placeholder(
            symbol: symbol,
            title: text(title, titleStyle, theme[.placeholderText]),
            detail: text(detail, detailStyle, detailStyle.color),
            button: button, action: action,
            fill: theme[.placeholderBackground], border: theme[.placeholderBorder],
            symbolColor: theme[.textSecondary], borderDash: metrics.borderDash, borderWidth: metrics.borderWidth,
            radius: metrics.cornerRadius, height: metrics.height, paddingX: metrics.paddingX,
            iconSize: metrics.iconSize, iconGap: metrics.iconGap, buttonGap: metrics.buttonGap)
    }
}
