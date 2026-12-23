import AppKit

/// The menu bar, built in code. Actions without a target travel the responder chain.
@MainActor
enum MainMenu {
    /// Format items carry their index in this list as their tag.
    static let formatCommands: [PageCommand] = [
        .body, .heading(1), .heading(2), .heading(3), .heading(4), .heading(5), .heading(6),
        .bold, .italic, .strikethrough, .inlineCode, .link, .openLink,
        .bulletedList, .numberedList, .taskList, .toggleTask, .quote, .codeBlock,
        .insertTable, .insertFormula, .insertRule,
    ]

    static func install(in application: NSApplication, delegate: AppDelegate) {
        let mainMenu = build(delegate: delegate)
        application.servicesMenu = mainMenu.items[0].submenu?.items.first { $0.title == "Services" }?.submenu
        application.windowsMenu = mainMenu.item(withTitle: "Window")?.submenu
        application.helpMenu = mainMenu.item(withTitle: "Help")?.submenu
        application.mainMenu = mainMenu
    }

    static func build(delegate: AppDelegate) -> NSMenu {
        let name = "MD Viewer"
        let mainMenu = NSMenu()

        mainMenu.addSubmenu(name, items: [
            item("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", #selector(AppDelegate.showSettings), ","),
            .separator(),
            submenuItem("Services", []),
            .separator(),
            item("Hide \(name)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit \(name)", #selector(NSApplication.terminate(_:)), "q"),
        ])

        // AppKit adds Open Recent, Revert To and Share.
        mainMenu.addSubmenu("File", items: [
            item("New", #selector(NSDocumentController.newDocument(_:)), "n"),
            item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"),
            item("Open Folder…", #selector(DocumentWindowController.openFolder), "o", [.command, .shift]),
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Save…", #selector(NSDocument.save(_:)), "s"),
            item("Duplicate", #selector(NSDocument.duplicate(_:)), "s", [.command, .shift]),
            item("Rename…", #selector(NSDocument.rename(_:))),
            item("Move To…", #selector(NSDocument.move(_:))),
            .separator(),
            item("Export as PDF…", #selector(DocumentWindowController.exportPDF), "e", [.command, .shift]),
            item("Export as HTML…", #selector(DocumentWindowController.exportHTML), "e", [.command, .option, .shift]),
            .separator(),
            item("Show in Finder", #selector(DocumentWindowController.showInFinder)),
            .separator(),
            item("Page Setup…", #selector(NSDocument.runPageLayout(_:)), "p", [.command, .shift]),
            item("Print…", #selector(NSDocument.printDocument(_:)), "p"),
        ])

        mainMenu.addSubmenu("Edit", items: [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Delete", #selector(NSText.delete(_:))),
            item("Select All", #selector(NSResponder.selectAll(_:)), "a"),
            .separator(),
            item("Copy Document as Markdown", #selector(DocumentWindowController.copyDocumentAsMarkdown), "c",
                 [.command, .option, .shift]),
            item("Copy Document as Plain Text", #selector(DocumentWindowController.copyDocumentAsPlainText)),
            .separator(),
            submenuItem("Find", [
                findItem("Find…", .showFindInterface, "f"),
                findItem("Find and Replace…", .showReplaceInterface, "f", [.command, .option]),
                findItem("Find Next", .nextMatch, "g"),
                findItem("Find Previous", .previousMatch, "g", [.command, .shift]),
                findItem("Use Selection for Find", .setSearchString, "e"),
                item("Jump to Selection", #selector(NSResponder.centerSelectionInVisibleArea(_:)), "j"),
            ]),
            submenuItem("Spelling and Grammar", [
                item("Show Spelling and Grammar", #selector(NSText.showGuessPanel(_:)), ":"),
                item("Check Document Now", #selector(NSText.checkSpelling(_:)), ";"),
                .separator(),
                item("Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:))),
                item("Check Grammar With Spelling", #selector(NSTextView.toggleGrammarChecking(_:))),
            ]),
            submenuItem("Substitutions", [
                item("Show Substitutions", #selector(NSTextView.orderFrontSubstitutionsPanel(_:))),
                .separator(),
                item("Smart Copy/Paste", #selector(NSTextView.toggleSmartInsertDelete(_:))),
                item("Smart Quotes", #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:))),
                item("Smart Dashes", #selector(NSTextView.toggleAutomaticDashSubstitution(_:))),
                item("Smart Links", #selector(NSTextView.toggleAutomaticLinkDetection(_:))),
                item("Text Replacement", #selector(NSTextView.toggleAutomaticTextReplacement(_:))),
            ]),
            submenuItem("Speech", [
                item("Start Speaking", #selector(NSTextView.startSpeaking(_:))),
                item("Stop Speaking", #selector(NSTextView.stopSpeaking(_:))),
            ]),
        ])

        let option: NSEvent.ModifierFlags = [.command, .option]
        let shift: NSEvent.ModifierFlags = [.command, .shift]
        mainMenu.addSubmenu("Format", items: [
            formatItem("Body", .body, "0", option),
        ] + (1...6).map { formatItem("Heading \($0)", .heading($0), "\($0)", option) } + [
            .separator(),
            formatItem("Bold", .bold, "b"),
            formatItem("Italic", .italic, "i"),
            formatItem("Strikethrough", .strikethrough, "x", shift),
            formatItem("Inline Code", .inlineCode, "c", [.command, .control]),
            formatItem("Link", .link, "k"),
            formatItem("Open Link", .openLink, "\r", option),
            .separator(),
            formatItem("Bulleted List", .bulletedList, "8", shift),
            formatItem("Numbered List", .numberedList, "7", shift),
            formatItem("Task List", .taskList, "9", shift),
            formatItem("Check or Uncheck Task", .toggleTask, "\r"),
            formatItem("Quote", .quote, "'", option),
            formatItem("Code Block", .codeBlock, "k", option),
            .separator(),
            submenuItem("Insert", [
                formatItem("Table", .insertTable),
                item("Image…", #selector(DocumentWindowController.insertImage)),
                formatItem("Formula", .insertFormula),
                formatItem("Rule", .insertRule),
            ]),
        ])

        let theme = submenuItem("Theme", [])
        theme.submenu?.delegate = delegate
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        // AppKit adds the tab items and Enter Full Screen.
        mainMenu.addSubmenu("View", items: [
            item("Show Folder", #selector(DocumentWindowController.toggleFolderSidebar), "s", [.command, .control]),
            item("Show Outline", #selector(DocumentWindowController.toggleOutline), "o", [.command, .control]),
            .separator(),
            theme,
            submenuItem("Appearance", ["System", "Light", "Dark"].enumerated().map { index, title in
                let choice = item(title, #selector(AppDelegate.selectAppearance))
                choice.tag = index
                return choice
            }),
            .separator(),
            item("Actual Size", #selector(AppDelegate.actualSize), "0"),
            item("Zoom In", #selector(AppDelegate.zoomIn), "+"),
            item("Zoom Out", #selector(AppDelegate.zoomOut), "-"),
            .separator(),
            item("Focus Mode", #selector(AppDelegate.toggleFocusMode), "f", shift),
            item("Typewriter Mode", #selector(AppDelegate.toggleTypewriterMode), "f", [.command, .option, .shift]),
            .separator(),
            item("Next Heading", #selector(DocumentWindowController.nextHeading), down, [.command, .control]),
            item("Previous Heading", #selector(DocumentWindowController.previousHeading), up, [.command, .control]),
        ])

        mainMenu.addSubmenu("Window", items: [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])

        mainMenu.addSubmenu("Help", items: [
            item("MD Viewer Help", #selector(AppDelegate.showHelpDocument)),
            item("Acknowledgements", #selector(AppDelegate.showAcknowledgements)),
        ])
        return mainMenu
    }

    private static func item(
        _ title: String, _ action: Selector, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private static func findItem(
        _ title: String, _ action: NSTextFinder.Action, _ key: String,
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = item(title, #selector(DocumentWindowController.performPageFind), key, modifiers)
        item.tag = action.rawValue
        return item
    }

    private static func formatItem(
        _ title: String, _ command: PageCommand, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = item(title, #selector(DocumentWindowController.performFormat), key, modifiers)
        item.tag = formatCommands.firstIndex(of: command)!
        return item
    }

    private static func submenuItem(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        menu.items = items
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}

private extension NSMenu {
    func addSubmenu(_ title: String, items: [NSMenuItem]) {
        let submenu = NSMenu(title: title)
        submenu.items = items
        addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
    }
}
