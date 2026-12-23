import AppKit

/// The menu bar, built in code. Actions without a target travel the responder chain.
@MainActor
enum MainMenu {
    static func install(in application: NSApplication) {
        let name = "MD Viewer"
        let mainMenu = NSMenu()

        let services = NSMenu(title: "Services")
        mainMenu.addSubmenu(name, items: [
            item("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            submenuItem(services),
            .separator(),
            item("Hide \(name)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit \(name)", #selector(NSApplication.terminate(_:)), "q"),
        ])
        application.servicesMenu = services

        mainMenu.addSubmenu("File", items: [
            item("New", #selector(NSDocumentController.newDocument(_:)), "n"),
            item("Open…", #selector(NSDocumentController.openDocument(_:)), "o"),
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Save…", #selector(NSDocument.save(_:)), "s"),
            item("Duplicate", #selector(NSDocument.duplicate(_:)), "s", [.command, .shift]),
            item("Rename…", #selector(NSDocument.rename(_:))),
            item("Move To…", #selector(NSDocument.move(_:))),
        ])

        let find = NSMenu(title: "Find")
        find.items = [
            findItem("Find…", .showFindInterface, "f"),
            findItem("Find and Replace…", .showReplaceInterface, "f", [.command, .option]),
            findItem("Find Next", .nextMatch, "g"),
            findItem("Find Previous", .previousMatch, "g", [.command, .shift]),
            findItem("Use Selection for Find", .setSearchString, "e"),
            item("Jump to Selection", #selector(NSResponder.centerSelectionInVisibleArea(_:)), "j"),
        ]

        mainMenu.addSubmenu("Edit", items: [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSResponder.selectAll(_:)), "a"),
            .separator(),
            submenuItem(find),
        ])

        // AppKit fills this with the tab and full screen items. It also adds Open Recent,
        // Revert To and Share to the File menu.
        mainMenu.addSubmenu("View", items: [])

        application.windowsMenu = mainMenu.addSubmenu("Window", items: [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])

        application.helpMenu = mainMenu.addSubmenu("Help", items: [])
        application.mainMenu = mainMenu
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
        let item = item(title, #selector(NSResponder.performTextFinderAction(_:)), key, modifiers)
        item.tag = action.rawValue
        return item
    }

    private static func submenuItem(_ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }
}

private extension NSMenu {
    @discardableResult
    func addSubmenu(_ title: String, items: [NSMenuItem]) -> NSMenu {
        let submenu = NSMenu(title: title)
        submenu.items = items
        let item = addItem(withTitle: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return submenu
    }
}
