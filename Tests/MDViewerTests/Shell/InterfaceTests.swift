import AppKit
import MDViewerKit
import Testing
@testable import MDViewer

@MainActor
struct SidebarTests {
    @Test func folderListsAndOpensMarkdownFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        for path in [
            "b.md", "A.markdown", "file10.md", "file2.md", "UPPER.MD", "x.mkd", "y.mdown",
            "note.txt", ".hidden.md", ".git/inside.md", "only-text/readme.txt",
            "docs/guide.md", "deep/er/z.md",
        ] {
            try folder.write(path + "\n", to: path)
        }
        try FileManager.default.createDirectory(
            at: folder.url.appending(path: "empty"), withIntermediateDirectories: false)

        let controller = DocumentWindowController()
        controller.setFolder(folder.url)
        let sidebar = controller.folderSidebar
        await sidebar.scanTask?.value

        #expect(sidebar.root?.children?.map(\.name)
            == ["deep", "docs", "A.markdown", "b.md", "file2.md", "file10.md", "UPPER.MD", "x.mkd", "y.mdown"])

        let guide = folder.url.appending(path: "deep/er/z.md")
        controller.folderSidebar(open: guide, inNewTab: false, focusPage: false)
        try await settle()
        let first = try #require(controller.document as? MarkdownDocument)
        defer { first.close() }
        #expect(first.textStorage.string == "deep/er/z.md\n")
        // The open file is selected, with its folders expanded.
        let selected = sidebar.outlineView.item(atRow: sidebar.outlineView.selectedRow) as? FolderNode
        #expect(selected?.name == "z.md")

        // Opening another file uses the same window and saves the first one.
        try await type("edit\n", in: controller)
        controller.folderSidebar(open: folder.url.appending(path: "b.md"), inNewTab: false, focusPage: false)
        try await settle()
        let second = try #require(controller.document as? MarkdownDocument)
        defer { second.close() }
        #expect(second.textStorage.string == "b.md\n")
        #expect(first.windowControllers.isEmpty)
        #expect(try contents(of: guide) == "deep/er/z.md\nedit\n")
    }

    @Test func outlineListsHeadingsAndJumps() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let filler = String(repeating: "A line of text.\r\n\r\n", count: 150)
        let url = try folder.write(
            "# Plan #\r\n\r\n```\r\n# not a heading\r\n```\r\n\(filler)## A **bold** [link](x.md) and `code`\r\n\(filler)### Last\r\n\(filler)",
            to: "plan.md")
        let (document, controller) = try openWithWindow(url)
        defer { document.close() }
        controller.showWindow(nil)
        try await settle()

        let outline = controller.outlineSidebar
        #expect(outline.items.map(\.title) == ["Plan", "A bold link and code", "Last"])
        #expect(outline.items.map(\.level) == [1, 2, 3])
        #expect(outline.current == 0)

        outline.choose(row: 1)
        try await Task.sleep(for: .milliseconds(400))

        let editor = try #require(controller.editor as? LivePageEditor)
        // The page shows rendered text, so find where the heading's source offset landed.
        let source = (document.textStorage.string as NSString).substring(to: outline.items[1].location)
        let screen = editor.textView.firstRect(
            forCharacterRange: NSRange(location: editor.character(ofSource: source.utf8.count), length: 0),
            actualRange: nil)
        let window = try #require(controller.window)
        let inWindow = window.convertFromScreen(screen)
        // 60 below the toolbar.
        #expect(abs(window.contentLayoutRect.maxY - inWindow.maxY - 60) < 4)
        #expect(outline.current == 1)
    }
}

@MainActor
struct AppearanceTests {
    @Test func followsSystemAppearance() async throws {
        let choice = Preferences.themes.appearanceChoice
        Preferences.themes.appearanceChoice = .system
        defer { Preferences.themes.appearanceChoice = choice }
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let (document, controller) = try openWithWindow(try folder.write("text\n", to: "plan.md"))
        defer { document.close() }
        let window = try #require(controller.window)
        let textView = try #require((controller.editor.view as? NSScrollView)?.documentView as? NSTextView)

        for (name, appearance) in [(NSAppearance.Name.darkAqua, Appearance.dark), (.aqua, .light)] {
            window.appearance = NSAppearance(named: name)
            try await settle()
            let theme = Preferences.themes.resolved(system: appearance, increasedContrast: false)
            #expect(window.backgroundColor == theme[ColorRole.page])
            #expect(textView.backgroundColor == theme[ColorRole.page])
            #expect(textView.textColor == theme[ColorRole.text])
        }
    }
}

/// A page with a caret in bold text.
private final class CaretEditor: NSViewController, PageEditor {
    var delegate: (any PageEditorDelegate)?
    var documentFolder: URL?
    var options = PageOptions()
    var topInset: CGFloat = 0
    var scrollLocation = 0
    var isEditing = true
    var canExport = false

    override func loadView() { view = NSView() }
    func show(_ content: PageContent) {}
    func replaceText(_ text: String) {}
    func endTypingRun() {}
    func commitPendingText() -> Bool { false }
    var currentSource: String { "**a**\n" }
    var hasSource: Bool { true }
    func reloadImages() {}
    func apply(_ theme: ResolvedTheme) {}
    func takeFocus() {}
    func beginEditing() {}
    func endEditing() {}
    func scroll(toHeadingAt location: Int) {}
    func canPerform(find action: NSTextFinder.Action) -> Bool { true }
    func perform(find action: NSTextFinder.Action) {}
    func state(of command: PageCommand) -> NSControl.StateValue? {
        command == .openLink ? nil : command == .bold ? .on : .off
    }
    func perform(_ command: PageCommand) {}
    func export(_ format: PageExport, to url: URL) async throws -> [String] { [] }
    func printOperation(with info: NSPrintInfo) -> NSPrintOperation? { nil }
}

@MainActor
struct MenuTests {
    private func items(_ menu: NSMenu, in title: String) throws -> [NSMenuItem] {
        let submenu = try #require(menu.item(withTitle: title)?.submenu)
        return submenu.items.flatMap { [$0] + ($0.submenu?.items ?? []) }.filter { !$0.isSeparatorItem && !$0.hasSubmenu }
    }

    @Test func nothingThatNeedsADocumentLooksAvailableWithoutOne() throws {
        let delegate = AppDelegate()
        let menu = MainMenu.build(delegate: delegate)
        let controller = DocumentWindowController()

        for item in try items(menu, in: "Format") {
            #expect(!controller.validateMenuItem(item), "\(item.title)")
        }
        let find = try items(menu, in: "Edit").filter {
            $0.action == #selector(DocumentWindowController.performPageFind)
        }
        #expect(!find.isEmpty)
        for item in find {
            #expect(!controller.validateMenuItem(item), "\(item.title)")
        }
        let file = try items(menu, in: "File")
        for title in ["Export as PDF…", "Export as HTML…", "Show in Finder"] {
            let item = try #require(file.first { $0.title == title })
            #expect(!controller.validateMenuItem(item), "\(title)")
        }
    }

    @Test func formatItemsFollowTheCaret() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let delegate = AppDelegate()
        let menu = MainMenu.build(delegate: delegate)
        let document = try MarkdownDocument(
            contentsOf: try folder.write("**a**\n", to: "plan.md"), ofType: shellMarkdownType)
        let controller = DocumentWindowController(editor: CaretEditor())
        document.addWindowController(controller)
        defer { document.close() }

        let format = try items(menu, in: "Format")
        let bold = try #require(format.first { $0.title == "Bold" })
        #expect(controller.validateMenuItem(bold))
        #expect(bold.state == .on)
        let italic = try #require(format.first { $0.title == "Italic" })
        #expect(controller.validateMenuItem(italic))
        #expect(italic.state == .off)
        let link = try #require(format.first { $0.title == "Open Link" })
        #expect(!controller.validateMenuItem(link))
    }

    @Test func insertedImagePathIsRelativeAndSafeInALink() {
        let path = DocumentWindowController.relativePath(
            of: URL(filePath: "/a/b/images/graph (1).png"), from: URL(filePath: "/a/b/docs", directoryHint: .isDirectory))
        #expect(path == "../images/graph%20%281%29.png")
    }
}
