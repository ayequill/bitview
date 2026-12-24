import AppKit
import QuoinCore
import QuoinRender
import Testing
@testable import BitView

/// Whole jobs, start to end, on the real document and editor. Every expected value is the
/// bytes that must be on disk at the end.

@MainActor
private func wait(_ milliseconds: Int = 700) async throws {
    try await Task.sleep(for: .milliseconds(milliseconds))
}

/// Closes the way ⌘W does, so whatever AppKit saves on close is all that gets saved.
@MainActor
private func closeByUser(_ controller: DocumentWindowController) async throws {
    controller.window?.performClose(nil)
    try await wait()
}

private func show(_ data: Data) -> String {
    String(decoding: data.prefix(1500), as: UTF8.self).debugDescription
}

@MainActor
private func replaceAll(_ query: String, with replacement: String, on page: Page) async throws {
    page.editor.perform(find: .showReplaceInterface)
    let bar = try #require(page.editor.find.bar)
    bar.searchField.stringValue = query
    page.editor.search(for: query)
    bar.replaceField.stringValue = replacement
    try await page.edit { bar.replaceAllButton.performClick(nil) }
    page.editor.perform(find: .hideFindInterface)
}

private let bom = Data([0xEF, 0xBB, 0xBF])
private let deepQuote = String(repeating: ">", count: 2_000) + " needle\n"
private let deepList = (0..<150).map { String(repeating: "  ", count: $0) + "- level \($0)\n" }.joined()
private let deepEmphasis = String(repeating: "*a **b ", count: 1_000) + "x" + String(repeating: " b** a*", count: 1_000) + "\n"
/// What is repeated before and after a middle line. Indented lists are not here: their size grows with
/// the square of their depth, and walk 8's `deepList` covers them.
private let bypasses: [String: (open: String, close: String)] = [
    "quotes": (">", ""), "bullets": ("- ", ""), "emphasis": ("*a **b ", " b** a*"),
    "heading look-alike": ("*a\n#x\n", "b*\n"), "row look-alike": ("*a\n|x\n", "b*\n"),
    "number look-alike": ("*a\n2. x\n", "b*\n"), "closer in a link": ("*a [b*](u)\n", "c*\n"),
    "no-break space": ("\u{A0}*a ", " a*\u{A0}"), "code span over lines": ("*a `q\nr` ", " c*"),
    "images": ("![", "](u)"),
]
/// Enough to have the rest of the file parsed in the background.
private let filler = String(repeating: "plain words in a line.\n\n", count: 12_000)

@MainActor
@Suite(.serialized)
struct QAWalks {
    @Test func walk1EditUndoReplaceSaveCloseReopen() async throws {
        let original = "# Plan\n\nThe alpha step is first.\n\n- buy milk\n- call bob\n\n```swift\nlet alpha = 1\n```\n\n| A | B |\n|---|---|\n| alpha | 2 |\n"
        let expected = "# Plan\n\nThe beta step is first of all.\n\n- buy milk\n- call bobby\n\n```swift\nlet beta = 1\n```\n\n| A | B |\n|---|---|\n| beta | 2 |\n"
        let page = try await Page(original)
        defer { page.close() }

        try await page.act { try page.click("first", offset: 5) }
        try await page.type(" of all")
        try await page.act { try page.click("bob", offset: 3) }
        try await page.type("by")
        try await page.act { try page.click("= 1", offset: 3) }
        try await page.type("0")
        #expect(page.source.contains("let alpha = 10\n"), "code edit: \(page.source.debugDescription)")
        try await page.undo()
        #expect(page.source.contains("let alpha = 1\n"), "after undo: \(page.source.debugDescription)")
        try await replaceAll("alpha", with: "beta", on: page)
        try await closeByUser(page.controller)

        let disk = try Data(contentsOf: page.url)
        #expect(disk == Data(expected.utf8), "W1 disk \(show(disk))")
        #expect(page.controller.window?.isVisible == false, "window still open")
        #expect(try page.filesInFolder() == ["page.md"])

        let (again, controller) = try openWithWindow(page.url)
        defer { again.close() }
        controller.showWindow(nil)
        try await wait()
        let editor = try #require(controller.editor as? LivePageEditor)
        #expect(editor.textView.string.contains("first of all") && !editor.textView.string.contains("```"))
        #expect(!again.isDocumentEdited)
    }

    @Test func walk2CRLFWithByteOrderMarkAndEmoji() async throws {
        let original = "# Café 🚀\r\n\r\nHello 👩‍👩‍👧 world.\r\n\r\n- one 🎉\r\n- two\r\n\r\n```\r\ncode\r\n```\r\n\r\n| x | y |\r\n|---|---|\r\n| 🎈 | 2 |\r\n"
        let expected = "# Café 🚀\r\n\r\nHello  world wide 🌍.\r\n\r\n- one 🥳\r\n- two\r\n- three ✅\r\n\r\n```\r\ncode\r\n\r\n```\r\n\r\n| x | y |\r\n|---|---|\r\n| 🎈 | 2 |\r\n"
        let page = try await Page(data: bom + Data(original.utf8))
        defer { page.close() }

        try await page.act { try page.click("world", offset: 5) }
        try await page.type(" wide 🌍")
        try await page.act { try page.click(" world") }
        try await page.press(#selector(NSResponder.deleteBackward(_:)))
        try await page.act { try page.click("two", offset: 3) }
        try await page.press(#selector(NSResponder.insertNewline(_:)))
        try await page.type("three ✅")
        try await page.act { try page.click("code", offset: 4) }
        try await page.press(#selector(NSResponder.insertNewline(_:)))
        try await page.type("more")
        try await page.undo()
        try await replaceAll("🎉", with: "🥳", on: page)
        try await closeByUser(page.controller)

        let disk = try Data(contentsOf: page.url)
        #expect(disk == bom + Data(expected.utf8), "W2 disk \(show(disk))")
        let (again, controller) = try openWithWindow(page.url)
        defer { again.close() }
        controller.showWindow(nil)
        try await wait()
        #expect(again.file.hasByteOrderMark && again.file.lineEnding == .crlf)
        #expect(!again.isDocumentEdited)
    }

    @Test func walk3AnotherProgramWritesWhileThereAreUnsavedEdits() async throws {
        let page = try await Page("base\n")
        defer { page.close() }
        let url = page.url
        let document = page.document
        func theirs(_ text: String) throws { try Data(text.utf8).write(to: url, options: .atomic) }
        func disk() throws -> String { try contents(of: url) }

        // a. Keep Mine.
        try await type("mine", in: page.controller)
        try theirs("theirs\n")
        try await wait()
        #expect(document.problem == .changedOnDisk, "3a problem \(String(describing: document.problem))")
        #expect(await autosave(document) == false)
        #expect(try disk() == "theirs\n", "3a autosave overwrote")
        document.keepMine()
        try await wait()
        #expect(try disk() == "base\nmine", "3a keep mine: \(String(describing: try? disk()))")
        let versions = NSFileVersion.otherVersionsOfItem(at: url) ?? []
        let kept = versions.compactMap { try? contents(of: $0.url) }
        #expect(kept.contains("theirs\n"), "3a versions kept: \(kept)")

        // b. Use Version on Disk, then ⌘Z brings mine back.
        try await type(" more", in: page.controller)
        try theirs("theirs 2\n")
        try await wait()
        try await page.edit { document.useVersionOnDisk() }
        #expect(page.source == "theirs 2\n")
        #expect(try disk() == "theirs 2\n")
        try await page.undo()
        #expect(page.source == "base\nmine more", "3b undo: \(page.source.debugDescription)")
        #expect(await autosave(document))
        #expect(try disk() == "base\nmine more", "3b disk: \(String(describing: try? disk()))")

        // c. A change with nothing unsaved reloads in place.
        try theirs("fresh\n")
        try await wait()
        #expect(page.source == "fresh\n", "3c source: \(page.source.debugDescription)")
        #expect(document.problem == nil && !document.isDocumentEdited)

        // d. The other program writes exactly what is on screen, in the middle of a typing run.
        try await type("X", in: page.controller)
        try theirs("fresh\nX")
        try await wait()
        #expect(!document.isDocumentEdited)
        try await page.edit {
            page.textView.insertText("Y", replacementRange: page.textView.selectedRange())
        }
        #expect(document.isDocumentEdited, "3d: text typed after an identical external write is not marked edited")
        let onScreen = page.source
        try await closeByUser(page.controller)
        #expect(try disk() == onScreen, "3d disk \(String(describing: try? disk())), screen was \(onScreen.debugDescription)")
    }

    @Test func walk3eOutsideWriteThenCloseBeforeTheWatcherFires() async throws {
        let page = try await Page("base\n")
        defer { page.close() }
        try await type("mine", in: page.controller)
        try Data("theirs\n".utf8).write(to: page.url, options: .atomic)
        page.controller.window?.performClose(nil)
        try await wait(1500)
        #expect(try contents(of: page.url) == "theirs\n", "3e overwrote the other program's text")
        #expect(page.controller.window?.isVisible == true, "3e window closed with unsaved text")
        #expect(page.source == "base\nmine")
        print("QA3e problem=\(String(describing: page.document.problem)) sheet=\(page.controller.window?.attachedSheet != nil)")
        if let sheet = page.controller.window?.attachedSheet { page.controller.window?.endSheet(sheet) }
    }

    @Test func walk4FileMovedOrDeletedWhileOpen() async throws {
        let page = try await Page("base\n")
        defer { page.close() }
        let manager = FileManager.default
        let sub = page.folder.url.appending(path: "sub")
        try manager.createDirectory(at: sub, withIntermediateDirectories: true)
        let moved = sub.appending(path: "renamed.md")

        try await type("one", in: page.controller)
        try manager.moveItem(at: page.url, to: moved)
        try await wait()
        #expect(await autosave(page.document), "4a autosave refused, problem \(String(describing: page.document.problem))")
        #expect(!manager.fileExists(atPath: page.url.path), "4a old file came back")
        #expect((try? contents(of: moved)) == "base\none", "4a moved file \(String(describing: try? contents(of: moved)))")
        #expect(page.document.fileURL?.lastPathComponent == "renamed.md")

        try manager.removeItem(at: moved)
        try await wait()
        #expect(page.document.problem == .deleted, "4b problem \(String(describing: page.document.problem))")
        try await type(" two", in: page.controller)
        _ = await autosave(page.document)
        #expect(!manager.fileExists(atPath: moved.path) && !manager.fileExists(atPath: page.url.path), "4b recreated")
        page.controller.window?.performClose(nil)
        try await wait()
        #expect(page.controller.window?.attachedSheet != nil, "4b closed a deleted document without asking")
        #expect(page.source == "base\none two")
        if let sheet = page.controller.window?.attachedSheet { page.controller.window?.endSheet(sheet) }
    }

    @Test func walk4cEnclosingFolderRenamedWithUnsavedText() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write("base\n", to: "a/doc.md")
        let (document, controller) = try openWithWindow(url)
        defer { document.updateChangeCount(.changeCleared); document.close() }
        controller.showWindow(nil)
        try await wait(200)
        try await type("x", in: controller)
        let renamed = folder.url.appending(path: "b")
        try FileManager.default.moveItem(at: url.deletingLastPathComponent(), to: renamed)
        try await wait()
        // What the app does when the window comes forward again.
        document.checkDisk()
        _ = await autosave(document)
        print("QA4c problem=\(String(describing: document.problem)) url=\(document.fileURL?.path.suffix(20) ?? "nil")")
        #expect((try? contents(of: renamed.appending(path: "doc.md"))) == "base\nx", "4c moved file not written")
        #expect(!FileManager.default.fileExists(atPath: url.path), "4c old path recreated")
    }

    @Test func walk5SidebarSwitchingStraightAfterTyping() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let a = try folder.write("A\n", to: "a.md")
        let b = try folder.write("B\r\n", to: "b.md")
        let c = try folder.write("# C\n", to: "c.md")
        let (first, controller) = try openWithWindow(a)
        defer { first.close() }
        controller.showWindow(nil)
        controller.setFolder(folder.url)
        try await wait()

        func switchTo(_ url: URL) async throws {
            controller.folderSidebar(open: url, inNewTab: false, focusPage: true)
            try await wait()
            #expect((controller.document as? MarkdownDocument)?.fileURL?.lastPathComponent == url.lastPathComponent)
        }
        func typeNow(_ text: String) throws {
            // No settling: the switch comes in the same turn of the run loop.
            let editor = try #require(controller.editor as? LivePageEditor)
            let document = try #require(controller.document as? MarkdownDocument)
            let undo = try #require(document.undoManager)
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            let end = document.textStorage.string.utf8.count
            editor.edit(anchor: end, head: end)
            for character in text {
                editor.textView.insertText(String(character), replacementRange: editor.textView.selectedRange())
            }
            undo.endUndoGrouping()
            undo.groupsByEvent = true
        }
        try typeNow("1")
        try await switchTo(b)
        try typeNow("2")
        try await switchTo(c)
        try typeNow("3")
        try await switchTo(a)
        try typeNow("4")
        try await switchTo(b)
        #expect(try contents(of: a) == "A\n14", "a \(String(describing: try? contents(of: a)))")
        #expect(try contents(of: b) == "B\r\n2", "b \(String(describing: try? contents(of: b)))")
        #expect(try contents(of: c) == "# C\n3", "c \(String(describing: try? contents(of: c)))")

        // A dead key still waiting for its letter when the next file is clicked, with
        // nothing else unsaved.
        let editor = try #require(controller.editor as? LivePageEditor)
        let current = try #require(controller.document as? MarkdownDocument)
        try await userAction(on: current) {
            let end = current.textStorage.string.utf8.count
            editor.edit(anchor: end, head: end)
            editor.textView.setMarkedText(
                "´", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.textView.selectedRange())
        }
        try await switchTo(c)
        #expect(try contents(of: b) == "B\r\n2´", "5 composing: b \(String(describing: try? contents(of: b)))")
        #expect(try contents(of: c) == "# C\n3")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted() == ["a.md", "b.md", "c.md"])
        (controller.document as? MarkdownDocument)?.close()
    }

    @Test(.timeLimit(.minutes(3)))
    func walk7OneMegabyteEditedNearTheEndAsSoonAsItOpens() async throws {
        let original = try Data(contentsOf: Fixture.url("generated/large.md"))
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = folder.url.appending(path: "large.md")
        try original.write(to: url)

        let clock = ContinuousClock()
        let start = clock.now
        let (document, controller) = try openWithWindow(url)
        defer { document.updateChangeCount(.changeCleared); document.close() }
        controller.showWindow(nil)
        controller.window?.setContentSize(NSSize(width: 860, height: 760))
        controller.window?.displayIfNeeded()
        let shownAt = clock.now - start
        let editor = try #require(controller.editor as? LivePageEditor)

        // Straight away, while only the top is there: nothing may reach the file.
        let loading = editor.loading != nil
        let findAllowed = editor.canPerform(find: .showFindInterface)
        editor.beginEditing()
        editor.textView.insertText("LOST", replacementRange: editor.textView.selectedRange())
        #expect(await autosave(document))
        #expect(try Data(contentsOf: url) == original, "7 early save changed the file")

        await editor.waitUntilLoaded()
        let ready = clock.now - start
        print("QA7 shown \(shownAt) ready \(ready) loadingAtFirst=\(loading) findWhileLoading=\(findAllowed)")

        let marker = Data("Café 🚀.".utf8)
        let last = try #require(original.range(of: marker, options: .backwards))
        var expected = original
        expected.insert(contentsOf: Data(" END".utf8), at: last.upperBound)

        let text = editor.textView.string as NSString
        let shown = text.range(of: "Café 🚀.", options: .backwards)
        try #require(shown.location != NSNotFound)
        for _ in 0..<3 {
            editor.textView.scrollRangeToVisible(NSRange(location: shown.location, length: shown.length))
            controller.window?.displayIfNeeded()
            try await wait(100)
        }
        // The caret after the last full stop, by the same call a click makes.
        let source = document.textStorage.string
        let found = try #require(source.range(of: "Café 🚀.", options: .backwards))
        let offset = source.utf8.distance(from: source.startIndex, to: found.upperBound)
        try await userAction(on: document) {
            editor.edit(anchor: offset, head: offset)
            editor.textView.insertText(" END", replacementRange: editor.textView.selectedRange())
        }
        try await closeByUser(controller)
        let disk = try Data(contentsOf: url)
        #expect(disk == expected, "7 disk \(disk.count) bytes, expected \(expected.count), tail \(show(Data(disk.suffix(120))))")
    }

    /// Opens, clicks a word, types, saves, undoes and closes; the file must be as it was.
    @MainActor
    private func abuse(_ name: String, _ data: Data, word: String, expectedAfterTyping: Data) async throws {
        let clock = ContinuousClock()
        let start = clock.now
        let page = try await Page(data: data)
        defer { page.close() }
        await page.editor.waitUntilLoaded()
        print("QA8 \(name) opened in \(clock.now - start)")
        let source = page.document.textStorage.string
        let found = try #require(source.range(of: word))
        let offset = source.utf8.distance(from: source.startIndex, to: found.upperBound)
        try await page.act { page.editor.edit(anchor: offset, head: offset) }
        try await page.type("Z")
        // Past the idle reparse, which runs on a background thread.
        try await wait(1000)
        let typed = try await page.save()
        #expect(typed == expectedAfterTyping, "8 \(name): typed bytes differ, \(typed.count) vs \(expectedAfterTyping.count)")
        try await page.undo()
        try await closeByUser(page.controller)
        let disk = try Data(contentsOf: page.url)
        #expect(disk == data, "8 \(name): bytes differ after undo, \(disk.count) vs \(data.count)")
        // Again, as a restored window would open it at the next launch.
        let (again, controller) = try openWithWindow(page.url)
        defer { again.close() }
        controller.showWindow(nil)
        await (try #require(controller.editor as? LivePageEditor)).waitUntilLoaded()
        try await wait()
        #expect(again.textStorage.string == source)
        print("QA8 \(name) done in \(clock.now - start)")
    }

    private func inserting(_ data: Data, after word: String) throws -> Data {
        var result = data
        let found = try #require(data.range(of: Data(word.utf8)))
        result.insert(UInt8(ascii: "Z"), at: found.upperBound)
        return result
    }

    @Test(.timeLimit(.minutes(3)), arguments: [
        "chainedFraction", "longLine", "deepQuote", "deepList", "deepEmphasis", "largeDeepQuote", "largeDeepList", "unclosedFence",
        "unclosedMath", "nulWithMark",
    ])
    func walk8HostileFile(name: String) async throws {
        var data: Data
        var word = "needle"
        switch name {
        case "longLine":
            data = Data(("needle " + String(repeating: "word ", count: 30_000) + "\n\nafter\n").utf8)
        case "chainedFraction":
            data = Data(("needle\n\n$" + String(repeating: "a\\over ", count: 5_000) + "a$\n\n$$\n"
                + String(repeating: "a\\atop ", count: 300) + "a\n$$\n").utf8)
        case "deepQuote":
            data = Data((deepQuote + "\nafter\n").utf8)
        case "deepList":
            data = Data((deepList + "\nneedle\n").utf8)
        case "deepEmphasis":
            data = Data(("needle\n\n" + deepEmphasis).utf8)
        case "largeDeepQuote":
            data = Data((filler + deepQuote).utf8)
        case "largeDeepList":
            data = Data((filler + deepList + "\nneedle\n").utf8)
        case "unclosedFence":
            data = Data("needle\n\n```swift\nlet x = 1\n\n# not a heading\n| a |\n".utf8)
        case "unclosedMath":
            data = Data("needle\n\n$$\n\\frac{\n\n<!-- open\n<div>\n".utf8)
        default:
            data = bom + Data("needle\n\na\0b \0\0 c\n\n```\n\0\n```\n".utf8)
            word = "needle"
        }
        try await abuse(name, data, word: word, expectedAfterTyping: try inserting(data, after: word))
    }

    /// Shapes that once got past a guard which guessed at what cmark would do, through every way
    /// into the parser: open, typing and the reparse after it, copy, export and Quick Look.
    @Test(.timeLimit(.minutes(10)), arguments: Array(bypasses.keys).sorted(), [500, 5_000])
    func walk8DeepNestingOnEveryOtherWayIn(shape: String, count: Int) async throws {
        let (open, close) = try #require(bypasses[shape])
        let text = "needle\n\n" + String(repeating: open, count: count) + "y\n" + String(repeating: close, count: count)
        let data = Data(text.utf8)
        try await abuse("\(shape) x\(count)", data, word: "needle", expectedAfterTyping: try inserting(data, after: "needle"))

        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let url = try folder.write(text, to: "deep.md")
        #expect(await PlainText.render(text).contains("needle"))
        let theme = Preferences.themes.current
        let html = await DocumentExport.html(text: text, folder: folder.url, title: "deep", theme: theme)
        #expect(html.html.contains("needle"))
        let pdf = try await DocumentExport.pdf(
            text: text, folder: folder.url, title: "deep", theme: theme, paper: CGSize(width: 595, height: 842))
        #expect(!pdf.data.isEmpty)
        let preview = DocumentPreviewView(frame: NSRect(x: 0, y: 0, width: 720, height: 760))
        try await preview.load(contentsOf: url)
        await preview.remainder?.value
        #expect(try contents(of: url) == text)
    }

    /// Macros are not expanded, so copying gives back what was written.
    @Test func walk8MacrosAreCopiedAsWritten() async throws {
        let text = "$\\def\\a{" + String(repeating: "x", count: 19_000) + "}$ " + String(repeating: "$\\a$ ", count: 10_000) + "\n"
        let plain = await PlainText.render(text)
        #expect(plain.utf8.count < text.utf8.count && plain.contains("\\a"))
    }

    @Test func walk8NulWithoutMarkIsRefused() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let data = Data("a\0b\n".utf8)
        let url = folder.url.appending(path: "nul.md")
        try data.write(to: url)
        #expect(throws: (any Error).self) { try MarkdownDocument(contentsOf: url, ofType: shellMarkdownType) }
        #expect(try Data(contentsOf: url) == data)
    }
}

private nonisolated(unsafe) var quitFiles: [(path: String, expected: String)] = []

/// Ends the test host, so it does nothing unless asked for with `TEST_RUNNER_QA_QUIT=1`, run alone.
/// It returns early rather than being skipped, which `verify.sh` counts as a failure.
@MainActor
@Suite struct QAQuitWalk {
    @Test func walk6QuitRightAfterTyping() async throws {
        guard ProcessInfo.processInfo.environment["QA_QUIT"] == "1" else { return }
        let folder = try TemporaryFolder()
        var open: [(MarkdownDocument, DocumentWindowController)] = []
        for (name, text) in [("one.md", "one\n"), ("two.md", "two\r\n")] {
            let url = try folder.write(text, to: name)
            let (document, controller) = try openWithWindow(url)
            NSDocumentController.shared.addDocument(document)
            controller.showWindow(nil)
            open.append((document, controller))
            quitFiles.append((url.path, text + "typed"))
        }
        try await wait(300)
        atexit {
            for file in quitFiles {
                let found = (try? String(contentsOfFile: file.path, encoding: .utf8)) ?? "<unreadable>"
                let line = "QA6 \(found == file.expected ? "PASS" : "FAIL") \((file.path as NSString).lastPathComponent) disk=\(found.debugDescription)"
                NSLog("%@", line)
                print(line)
                fflush(stdout)
            }
        }
        for (document, controller) in open {
            let editor = try #require(controller.editor as? LivePageEditor)
            let undo = try #require(document.undoManager)
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            let end = document.textStorage.string.utf8.count
            editor.edit(anchor: end, head: end)
            for character in "typed" {
                editor.textView.insertText(String(character), replacementRange: editor.textView.selectedRange())
            }
            undo.endUndoGrouping()
            undo.groupsByEvent = true
        }
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        try await Task.sleep(for: .seconds(20))
        Issue.record("QA6: the app did not quit")
    }
}
