import AppKit
import MDViewerKit
import PDFKit
import QuoinCore
import Testing
import VinculumRender
@testable import QuoinRender

private func attribute<T>(_ key: NSAttributedString.Key, at marker: String, in text: NSAttributedString) -> T? {
    let range = (text.string as NSString).range(of: marker)
    guard range.location != NSNotFound else { return nil }
    return text.attribute(key, at: range.location, effectiveRange: nil) as? T
}

private func marks(in text: NSAttributedString) -> [LineDecoration.Mark] {
    var marks: [LineDecoration.Mark] = []
    text.enumerateAttribute(.lineDecorationForTests, in: NSRange(location: 0, length: text.length)) { value, _, _ in
        marks += (value as? LineDecoration)?.marks ?? []
    }
    return marks
}

private extension NSAttributedString.Key {
    static var lineDecorationForTests: Self { QuoinAttribute.lineDecoration }
}

private func labels(in text: NSAttributedString) -> [String] {
    marks(in: text).compactMap { if case .label(let label, _, _) = $0 { label.string } else { nil } }
}

private func placeholders(in text: NSAttributedString) -> [LineDecoration.Placeholder] {
    marks(in: text).compactMap { if case .placeholder(let placeholder, _) = $0 { placeholder } else { nil } }
}

private func pictureSizes(in text: NSAttributedString) -> [CGSize] {
    var sizes: [CGSize] = []
    text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
        if let attachment = value as? NSTextAttachment, attachment.image != nil { sizes.append(attachment.bounds.size) }
    }
    return sizes
}

@Suite struct MathTests {
    @Test func rendersInlineAndBlockMath() {
        // The only math font is the system's.
        #expect(MathFont.system.isAvailable)
        #expect(MathFont.system.ctFont(size: 19).map { CTFontCopyFamilyName($0) as String } == "STIX Two Math")

        let text = page("Inline $e^{i\\pi}+1=0$ here.\n\n$$\n\\sum_{k=1}^{n} \\frac{k}{2}\n$$\n").page.attributed
        let sizes = pictureSizes(in: text)
        #expect(sizes.count == 2)
        // A display sum with limits is much taller than a line of text.
        #expect(sizes.last.map { $0.height > 40 } == true)
        #expect(!text.string.contains("\\sum"))
    }

    @Test func showsSourceOfAFormulaThatNeverRendered() {
        let text = page("$$\n\\notacommand{x}\n$$\n").page.attributed
        #expect(text.string.contains("\\notacommand{x}"))
        #expect(labels(in: text) == ["Math, shown as source because it can’t be read"])
    }

    @Test func keepsTheLastGoodFormulaUnderAnError() throws {
        let renderer = renderer()
        var cache: [BlockID: NSAttributedString] = [:]
        var preview: HeldPreview?
        func render(_ source: String) -> NSAttributedString {
            let document = MarkdownConverter.parse(source)
            return renderer.render(document, activeUnit: document.activeUnit(at: 3),
                                   cache: &cache, preview: &preview).attributed
        }
        _ = render("$$\nx^2\n$$\n")
        let broken = render("$$\nx^2 \\nope\n$$\n")
        #expect(marks(in: broken).contains { if case .image = $0 { true } else { false } })
        var footer: String?
        broken.enumerateAttribute(.lineDecorationForTests, in: NSRange(location: 0, length: broken.length)) { value, _, _ in
            footer = (value as? LineDecoration)?.footer?.string ?? footer
        }
        #expect(footer?.hasPrefix("Can’t read this formula: ") == true)
    }
}

/// The text a picture draws, read back from drawing it into a PDF.
private func drawnText(in text: NSAttributedString) -> String {
    var drawn = ""
    text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
        guard let image = (value as? NSTextAttachment)?.image else { return }
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: image.size)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: box)
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        drawn += PDFDocument(data: data as Data)?.string ?? ""
    }
    return drawn
}

@Suite struct MermaidTests {
    private func expectDrawn(_ source: String, labels expected: [String]) {
        let text = page("```mermaid\n\(source)\n```\n").page.attributed
        let drawn = drawnText(in: text)
        for label in expected {
            #expect(drawn.contains(label), "\(label) is not drawn, only: \(drawn)")
        }
        let sizes = pictureSizes(in: text)
        #expect(sizes.count == 1, "not drawn: \(text.string)")
        #expect(sizes.first.map { $0.width > 50 && $0.height > 50 && $0.width <= 580 && $0.height <= 720 } == true)
        #expect(labels(in: text).isEmpty)
    }

    @Test func rendersFlowchart() {
        expectDrawn("flowchart TD\n  A[Open] --> B{Markdown?}\n  B -- yes --> C((Done))",
                    labels: ["Open", "Markdown?", "yes", "Done"])
    }
    @Test func rendersSequenceDiagram() {
        expectDrawn("sequenceDiagram\n  User->>App: open\n  App-->>User: page", labels: ["User", "App", "open", "page"])
    }
    @Test func rendersClassDiagram() {
        expectDrawn("classDiagram\n  class Document {\n    +save() void\n  }\n  Document <|-- Note",
                    labels: ["Document", "save", "Note"])
    }
    @Test func rendersStateDiagram() {
        expectDrawn("stateDiagram-v2\n  [*] --> Rendered\n  Rendered --> Editing: caret",
                    labels: ["Rendered", "Editing", "caret"])
    }
    @Test func rendersERDiagram() {
        expectDrawn("erDiagram\n  FOLDER ||--o{ DOCUMENT : contains", labels: ["FOLDER", "DOCUMENT", "contains"])
    }

    @Test func showsAnUnsupportedTypeAsSource() {
        let text = page("```mermaid\ngitGraph\n  commit\n```\n").page.attributed
        #expect(pictureSizes(in: text).isEmpty)
        #expect(text.string.contains("gitGraph\u{0A}  commit"))
        #expect(labels(in: text)
            == ["Mermaid gitGraph, shown as source because this diagram type is not supported"])
    }

    @Test func showsSourceOfADiagramThatCannotBeRead() {
        let text = page("```mermaid\nflowchart\n  -->\n```\n").page.attributed
        #expect(labels(in: text) == ["Diagram, shown as source because it can’t be read"])
    }
}

@Suite struct ImageTests {
    @Test func loadsImageByRelativePath() {
        let text = page("![A gradient](images/gradient.png)\n").page.attributed
        let size = pictureSizes(in: text).first
        #expect(size.map { $0.width > 0 && $0.width <= 580 } == true)
        #expect(placeholders(in: text).isEmpty)
    }

    @Test func showsPlaceholderForRemoteImage() throws {
        let text = page("![Build status](https://img.example.com/status.svg)\n").page.attributed
        let placeholder = try #require(placeholders(in: text).first)
        #expect(placeholder.title.string == "Build status")
        #expect(placeholder.detail.string == "Online image, not loaded: img.example.com")
        #expect(placeholder.button == "Copy Link")
        #expect(placeholder.action == .copyLink("https://img.example.com/status.svg"))
        #expect(placeholder.height == 72)
    }

    @Test func showsPlaceholderForMissingImage() throws {
        let placeholder = try #require(placeholders(in: page("![x](images/none.png)\n").page.attributed).first)
        #expect(placeholder.title.string == "Image not found")
        #expect(placeholder.detail.string == "images/none.png")
        #expect(placeholder.button == nil)
    }

    @Test func showsPlaceholderForUnreadableAndForbiddenImages() throws {
        let folder = repository.appending(path: ".scratch/render/images-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("not a picture".utf8).write(to: folder.appending(path: "damaged.png"))
        let locked = folder.appending(path: "locked.png")
        try Data().write(to: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)

        let renderer = renderer(folder: folder)
        let damaged = try #require(placeholders(in: page("![x](damaged.png)\n", with: renderer).page.attributed).first)
        #expect(damaged.title.string == "Image can’t be shown")
        #expect(damaged.detail.string == "The file is damaged or not an image.")
        let forbidden = try #require(placeholders(in: page("![x](locked.png)\n", with: renderer).page.attributed).first)
        #expect(forbidden.title.string == "Image needs permission")
        #expect(forbidden.detail.string == "locked.png is in a folder MD Viewer cannot read.")
        #expect(forbidden.button == "Allow Access…")
        #expect(forbidden.action == .allowAccess(folder.appending(path: "locked.png").standardizedFileURL))
    }
}

@Suite struct SyntaxHighlightingTests {
    @Test func highlightsCode() {
        let theme = theme()
        let text = page("```swift\nlet x = min(1, \"a\") // note\n```\n").page.attributed
        #expect(attribute(.foregroundColor, at: "let", in: text) == theme[.syntaxKeyword])
        #expect(attribute(.foregroundColor, at: "min", in: text) == theme[.syntaxFunction])
        #expect(attribute(.font, at: "min", in: text) == theme.syntaxFunctionFont)
        #expect(attribute(.foregroundColor, at: "\"a\"", in: text) == theme[.syntaxString])
        #expect(attribute(.foregroundColor, at: "// note", in: text) == theme[.syntaxComment])
        #expect(attribute(.foregroundColor, at: "=", in: text) == theme[.syntaxPunctuation])
        #expect(labels(in: text) == ["Swift"])

        let unknown = page("```nonsense\nlet \"a\"\n```\n").page.attributed
        #expect(attribute(.foregroundColor, at: "\"a\"", in: unknown) == theme[.syntaxPlain])
        let diff = page("```diff\n+ new\n- old\n```\n").page.attributed
        #expect(attribute(.foregroundColor, at: "+ new", in: diff) == theme[.diffAdded])
        #expect(attribute(.foregroundColor, at: "- old", in: diff) == theme[.diffRemoved])
    }
}

@Suite struct InlineTests {
    private func traits(at marker: String, in text: NSAttributedString) -> NSFontDescriptor.SymbolicTraits {
        let font: NSFont? = attribute(.font, at: marker, in: text)
        return font?.fontDescriptor.symbolicTraits ?? []
    }

    @Test(arguments: ["board", "galley", "pad", "plate"])
    func italicIsSetInAnItalicFace(id: String) {
        let renderer = renderer(theme(id))
        let source = "# A *slanted* title\n\nPlain *slanted* and ***both***.\n"
        let rendered = page(source, with: renderer).page.attributed
        let active = page(source, active: "Plain", with: renderer).page.attributed
        for text in [rendered, active] {
            #expect(traits(at: "slanted* and", in: text).contains(.italic)
                || traits(at: "slanted and", in: text).contains(.italic))
            #expect(traits(at: "both", in: text).contains([.italic, .bold]))
            #expect(!traits(at: "Plain", in: text).contains(.italic))
        }
    }

    /// Every mark of the active block shows, wherever the caret is in it.
    @Test func activeBlockShowsAllItsMarks() {
        let theme = theme()
        let source = "One **two** three _four_ ~~five~~ `six` [seven](eight.md) snake_case_name"
        let text = page(source, active: "One").page.attributed
        #expect(text.string == source)
        for mark in ["**two", "_four", "~~five", "`six", "[seven", "]("] {
            #expect(attribute(.foregroundColor, at: mark, in: text) == theme[.mark], "\(mark)")
            let font: NSFont? = attribute(.font, at: mark, in: text)
            #expect((font?.pointSize ?? 0) >= 13)
        }
        // Underscores inside a word are letters.
        #expect(!traits(at: "case", in: text).contains(.italic))
        #expect(traits(at: "two", in: text).contains(.bold))
    }

    @Test func activeTextIsTheSourceCharacterForCharacter() throws {
        let sample = try String(contentsOf: sampleFolder.appending(path: "sample.md"), encoding: .utf8)
        let source = sample + "\n\nA setext title\n===\n\n- loose\n\n- list\n  continued\n\n> [!TIP]\n> > quoted\n\n[^1]: note\n\nsee[^1]\n\n[ref]: x.md\n"
        let document = MarkdownConverter.parse(source)
        let renderer = renderer()
        for index in document.blocks.indices {
            for unit in document.units(inBlock: index) {
                let page = renderer.render(document, activeUnit: unit)
                let range = try #require(page.activeEditableRange, "\(unit) \(document.source.substring(in: unit.range) ?? "")")
                let expected = try #require(document.source.substring(in: unit.range))
                #expect((page.attributed.string as NSString).substring(with: range) == expected)
            }
        }
    }
}
