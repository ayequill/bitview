import AppKit
import MDViewerKit
import QuoinCore
import QuoinRender

// MARK: - Mouse

extension LivePageEditor {
    /// The character drawn under `point`, not the nearest insertion point.
    private func character(under point: NSPoint) -> Int? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager else { return nil }
        let origin = textView.textContainerOrigin
        let inContainer = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard let fragment = layout.textLayoutFragment(for: inContainer) else { return nil }
        let local = NSPoint(
            x: inContainer.x - fragment.layoutFragmentFrame.minX, y: inContainer.y - fragment.layoutFragmentFrame.minY)
        for line in fragment.textLineFragments where line.typographicBounds.minY <= local.y && local.y < line.typographicBounds.maxY {
            let inLine = NSPoint(x: local.x - line.typographicBounds.minX, y: local.y - line.typographicBounds.minY)
            guard inLine.x >= 0, inLine.x <= line.typographicBounds.width else { return nil }
            var index = line.characterIndex(for: inLine)
            // The point may sit in the left half of the next glyph.
            if index > line.characterRange.location, line.locationForCharacter(at: index).x > inLine.x { index -= 1 }
            return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location) + index
        }
        return nil
    }

    private func link(under point: NSPoint) -> (url: URL, index: Int)? {
        guard let storage = textView.textStorage, let index = character(under: point), index < storage.length,
              let url = storage.attribute(.link, at: index, effectiveRange: nil) as? URL
        else { return nil }
        return (url, index)
    }

    /// The link in the active block's Markdown under `point`.
    private func sourceLink(under point: NSPoint) -> SourceLinks.Link? {
        guard isEditing, let range = page?.activeEditableRange, let index = character(under: point),
              NSLocationInRange(index, range)
        else { return nil }
        return SourceLinks.link(at: sourceOffset(ofCharacter: index), in: document.source)
    }

    func hasLink(at point: NSPoint) -> Bool {
        link(under: point) != nil || sourceLink(under: point) != nil
    }

    /// Clicks that do not place the caret: a checkbox, and ⌘-click on a link.
    func handleClick(at point: NSPoint, command: Bool) -> Bool {
        if let (url, index) = link(under: point) {
            if QuoinLink.isTaskURL(url) {
                toggleTask(atCharacter: index)
                return true
            }
            if command {
                follow(url)
                return true
            }
        } else if command, let link = sourceLink(under: point) {
            delegate?.pageEditor(self, openLink: link.destination)
            return true
        }
        return false
    }

    /// The mouse is up: now the clicked block may reveal its Markdown.
    func mouseDidFinish(down event: NSEvent, at point: NSPoint) {
        guard canChange, page != nil, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var index = textView.characterIndexForInsertion(at: point)
            let offset: Int
            if index >= storage.length - 1, let last = lineRect(at: storage.length), point.y > last.maxY {
                offset = endOfDocumentOffset
            } else {
                // A shift-click that shrinks to nothing and a plain click both land here.
                index = min(index, storage.length)
                offset = sourceOffset(ofCharacter: index)
            }
            edit(anchor: offset, head: offset, byClick: true)
        } else {
            let up = textView.window.map { textView.convert($0.mouseLocationOutsideOfEventStream, from: nil) }
            let upPoint = NSApp.currentEvent.flatMap { current in
                current.type == .leftMouseUp ? textView.convert(current.locationInWindow, from: nil) : nil
            } ?? up ?? point
            let upIndex = textView.characterIndexForInsertion(at: upPoint)
            let headIsStart = abs(upIndex - range.location) < abs(upIndex - NSMaxRange(range))
            let (start, end) = sourceRange(of: range)
            edit(anchor: headIsStart ? end : start, head: headIsStart ? start : end, byClick: true)
        }
        takeFocus()
    }

    /// Where the caret goes for a click below the last block.
    private var endOfDocumentOffset: Int {
        let count = document.source.utf8.count
        guard let last = document.blocks.last else { return count }
        switch last.kind {
        case .paragraph, .heading, .list, .blockQuote, .callout:
            // Stay on the text's last line unless blank lines follow it.
            let line = SourceLine(at: last.range.upperBound, in: document.source)
            let end = line.text.isEmpty ? line.previous(in: document.source)?.end ?? line.start : line.end
            let rest = document.source.slice(end, count)
            return rest.utf8.count <= 2 ? end : count
        default:
            return count
        }
    }

    private func toggleTask(atCharacter index: Int) {
        // Writing composed text in moves what follows it, so `index` would be stale.
        if commitPendingText() { return }
        guard content?.isEditable == true, let page,
              let marker = renderer?.taskMarkerRange(at: index, in: page, document: document)
        else { return }
        toggleTask(at: marker.offset)
    }

    /// Ticks or unticks without moving the caret or activating the block.
    func toggleTask(at offset: Int) {
        guard let content, canChange else { return }
        textView.commitComposition()
        let result: EditResult
        do {
            result = try session.toggleTask(at: offset)
        } catch {
            NSSound.beep()
            return
        }
        content.text.replaceCharacters(in: result.utf16Range, with: result.edit.replacement)
        if result.startsUndoStep {
            registerUndo()
            content.undoManager.setActionName(result.actionName.menuTitle)
        }
        rerenderKeepingPlace()
        refreshFind()
    }

    func follow(_ url: URL) {
        if let slug = QuoinLink.anchorSlug(from: url) {
            delegate?.pageEditor(self, openLink: "#" + slug)
        } else if let id = QuoinLink.footnoteID(from: url) {
            scroll(toFootnote: id)
        } else {
            delegate?.pageEditor(self, openLink: url.relativeString)
        }
    }

    private func scroll(toFootnote id: String) {
        guard let storage = textView.textStorage else { return }
        var found: Int?
        storage.enumerateAttribute(
            QuoinAttribute.footnoteDefinitionID, in: NSRange(location: 0, length: storage.length)
        ) { value, range, stop in
            guard value as? String == id else { return }
            found = range.location
            stop.pointee = true
        }
        guard let found, let theme else { return }
        jump(
            toSource: sourceOffset(ofCharacter: found), to: visibleTopInset + theme.page.paddingTop,
            duration: theme.motion.outlineJump.duration, within: 2)
    }

    func addItems(to menu: NSMenu, at index: Int) {
        guard let storage = textView.textStorage, index < storage.length else { return }
        var items: [NSMenuItem] = []
        var destination: String?
        if let url = storage.attribute(.link, at: index, effectiveRange: nil) as? URL, !QuoinLink.isTaskURL(url) {
            destination = url.relativeString
            items.append(MenuAction("Open Link") { [weak self] in self?.follow(url) }.item)
        } else if let range = page?.activeEditableRange, NSLocationInRange(index, range),
                  let link = SourceLinks.link(at: sourceOffset(ofCharacter: index), in: document.source) {
            destination = link.destination
            items.append(MenuAction("Open Link") { [weak self] in
                guard let self else { return }
                delegate?.pageEditor(self, openLink: link.destination)
            }.item)
        }
        if let destination {
            items.append(MenuAction("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(destination, forType: .string)
            }.item)
        }
        if block(at: sourceOffset(ofCharacter: index))?.kind.isCode == true {
            let session = session, revision = session.revision
            items.append(MenuAction("Copy Code") { [weak self] in
                // The file can be reloaded while the menu is open.
                guard let self, self.session === session, session.revision == revision else { return }
                _ = textView.copyCode(at: index)
            }.item)
        }
        guard !items.isEmpty else { return }
        items.append(.separator())
        for (position, item) in items.enumerated() { menu.insertItem(item, at: position) }
    }
}

/// A menu item that runs a closure.
private final class MenuAction: NSObject {
    private let action: () -> Void
    private let title: String

    init(_ title: String, _ action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var item: NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: "")
        item.target = self
        // The item does not retain its target.
        item.representedObject = self
        return item
    }

    @objc private func run() { action() }
}

private extension BlockKind {
    var isCode: Bool {
        if case .codeBlock = self { return true }
        return false
    }
}

// MARK: - Text view

extension LivePageEditor: NSTextViewDelegate {
    func undoManager(for view: NSTextView) -> UndoManager? {
        content?.undoManager
    }

    /// Every typed change goes to the source; the view is redrawn from it.
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        // An input method's text stays in the view until it is committed.
        if self.textView.isComposing { return true }
        guard let replacementString, isEditing, content?.isEditable == true else { return false }
        // What the user types, pastes or deletes stands in for the selection, marks and all.
        // Anything else was made from the text on the page, so the page must show source there.
        guard replacementString.isEmpty || self.textView.isInserting || mapsExactly(range) else {
            NSSound.beep()
            return false
        }
        let (start, end) = sourceRange(of: range)
        perform(.typed(replacementString, over: ByteRange(offset: start, length: end - start), in: document.source))
        return false
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard busy == 0, isEditing, page != nil, !textView.isTrackingMouse, !textView.isComposing else { return }
        let range = textView.selectedRange()
        guard range != shownSelection else { return }
        selectionMoved(to: range)
    }

    /// The keyboard or a command moved the selection.
    private func selectionMoved(to range: NSRange) {
        // Where the fixed end was in the view.
        let anchorIndex = head >= anchor ? shownSelection.location : NSMaxRange(shownSelection)
        let previousHeadIndex = head >= anchor ? NSMaxRange(shownSelection) : shownSelection.location
        var headIndex = range.location
        var anchorIsSame = false
        if range.length > 0 {
            if range.location == anchorIndex {
                headIndex = NSMaxRange(range)
                anchorIsSame = true
            } else if NSMaxRange(range) == anchorIndex {
                anchorIsSame = true
            } else {
                headIndex = NSMaxRange(range)
            }
        }

        var newHead: Int
        var newAnchor: Int
        if range.length == 0 {
            newHead = sourceOffset(ofCharacter: headIndex)
            // Arrowing off the end of the active block lands on its separator: go on to the next line.
            if let unit = page?.activeUnit, let editable = page?.activeEditableRange,
               headIndex < editable.location || headIndex > NSMaxRange(editable),
               document.activeUnit(at: newHead).range == unit.range {
                if headIndex > previousHeadIndex {
                    newHead = SourceLine(at: unit.range.upperBound, in: document.source)
                        .next(in: document.source)?.start ?? unit.range.upperBound
                } else {
                    newHead = SourceLine(at: unit.range.offset, in: document.source)
                        .previous(in: document.source)?.end ?? unit.range.offset
                }
            }
            newAnchor = newHead
        } else {
            let (start, end) = sourceRange(of: range)
            newHead = headIndex == range.location ? start : end
            newAnchor = anchorIsSame ? anchor : headIndex == range.location ? end : start
        }

        let unit = document.activeUnit(at: newHead)
        if unit != page?.activeUnit || range.length == 0 && character(ofSource: newHead) != range.location {
            holdingLine(of: newHead) {
                anchor = newAnchor
                head = newHead
                render(activeUnit: unit)
                select()
            }
            scrollCaretIntoView()
        } else {
            anchor = newAnchor
            head = newHead
            shownSelection = range
        }
        caretMoved()
    }

    /// The source range a selection in the view stands for.
    func sourceRange(of range: NSRange) -> (Int, Int) {
        if range == shownSelection, isEditing { return (min(anchor, head), max(anchor, head)) }
        let length = textView.textStorage?.length ?? 0
        // Whole blocks are taken whole, marks included.
        func offset(_ index: Int, isEnd: Bool) -> Int {
            if index <= 0 { return 0 }
            if index >= length { return document.source.utf8.count }
            let offset = sourceOffset(ofCharacter: index)
            if page?.activeEditableRange.map({ index >= $0.location && index <= NSMaxRange($0) }) ?? false {
                return offset
            }
            if let block = block(at: offset), let blockRange = page?.blockRanges[block.id] {
                if !isEnd, index == blockRange.location { return block.range.offset }
                if isEnd, index == NSMaxRange(blockRange) - 1 { return block.range.upperBound }
            }
            return offset
        }
        if range.length == 0 {
            let caret = sourceOffset(ofCharacter: range.location)
            return (caret, caret)
        }
        let start = offset(range.location, isEnd: false)
        let end = offset(NSMaxRange(range), isEnd: true)
        return (min(start, end), max(start, end))
    }

    /// Whether the page shows exactly the source that a range of it stands for. Rendered
    /// blocks hide their marks, so text made from them must not be written back.
    func mapsExactly(_ range: NSRange) -> Bool {
        let (start, end) = sourceRange(of: range)
        let shown = (textView.string as NSString).substring(with: range)
        return document.source.slice(start, end).utf8.elementsEqual(shown.utf8)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        finishScrolling()
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            cancel()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            insertNewline()
        case #selector(NSResponder.insertLineBreak(_:)):
            guard isEditing else { return true }
            let (start, end) = sourceRange(of: textView.selectedRange())
            if page?.activeUnit?.kind == .paragraph {
                perform(TypingRules.hardBreak(from: start, to: end))
            } else {
                insertNewline()
            }
        case #selector(NSResponder.insertTab(_:)):
            insertTab(forward: true)
        case #selector(NSResponder.insertBacktab(_:)):
            insertTab(forward: false)
        case #selector(NSResponder.deleteBackward(_:)):
            return deleteBackward()
        case #selector(NSResponder.deleteForward(_:)):
            return deleteForward()
        default:
            return false
        }
        return true
    }

    private func insertNewline() {
        guard isEditing, let unit = page?.activeUnit else { return }
        let (start, end) = sourceRange(of: textView.selectedRange())
        perform(TypingRules.newline(in: document.source, unit: unit, from: start, to: end))
    }

    private func insertTab(forward: Bool) {
        guard isEditing, let unit = page?.activeUnit else { return }
        let (start, end) = sourceRange(of: textView.selectedRange())
        switch unit.kind {
        case .table:
            guard let target = TypingRules.cell(in: document.source, unit: unit, caret: head, forward: forward)
            else { return }
            if let cell = target.select {
                edit(anchor: cell.offset, head: cell.upperBound)
            } else if let change = target.change {
                perform(change, name: .editTable)
            }
            return
        case .listItem, .quote, .callout:
            if let change = TypingRules.indent(in: document.source, at: head, outdent: !forward) {
                perform(change, name: .structure)
                return
            }
        default:
            break
        }
        if forward { perform(SourceChange(ByteRange(offset: start, length: end - start), "\t")) }
    }

    /// True when handled here; otherwise the text view deletes and reports the range.
    private func deleteBackward() -> Bool {
        guard isEditing, textView.selectedRange().length == 0, let unit = page?.activeUnit else { return false }
        if let change = TypingRules.removingMark(in: document.source, unit: unit, caret: head) {
            perform(change, name: .structure)
            return true
        }
        // The line ending before the caret may be out of the view's reach, or two bytes.
        let line = SourceLine(at: head, in: document.source)
        guard head == line.start else { return false }
        if let previous = line.previous(in: document.source) {
            perform(SourceChange(deleting: previous.end, head))
        }
        return true
    }

    private func deleteForward() -> Bool {
        guard isEditing, textView.selectedRange().length == 0 else { return false }
        let line = SourceLine(at: head, in: document.source)
        guard head == line.end else { return false }
        if let next = line.next(in: document.source) {
            perform(SourceChange(deleting: head, next.start))
        }
        return true
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool {
        // A real click is handled on mouse up; this is VoiceOver and the like.
        guard !self.textView.isTrackingMouse, busy == 0, let url = link as? URL else { return true }
        if QuoinLink.isTaskURL(url) {
            toggleTask(atCharacter: index)
        } else {
            follow(url)
        }
        return true
    }

    /// Code and link addresses are not prose.
    func textView(_ textView: NSTextView, shouldSetSpellingState value: Int, range: NSRange) -> Int {
        guard let storage = textView.textStorage, range.location < storage.length else { return value }
        let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        if font?.fontDescriptor.symbolicTraits.contains(.monoSpace) == true { return 0 }
        if let editable = page?.activeEditableRange, NSLocationInRange(range.location, editable) {
            let offset = sourceOffset(ofCharacter: range.location)
            let inAddress = SourceLinks.links(on: offset, in: document.source).contains {
                guard let address = $0.address else { return $0.destination.contains("://") && offset >= $0.range.offset && offset < $0.range.upperBound }
                return address.contains(offset)
            }
            if inAddress { return 0 }
        }
        return value
    }

    // MARK: - Input methods, clipboard and drag

    /// Clears the way for marked text: the selection goes, the caret stays.
    func beginComposition(replacing range: NSRange) -> Bool {
        guard isEditing, canChange else { return false }
        if range.location != NSNotFound, range != textView.selectedRange() {
            let (start, end) = sourceRange(of: range)
            anchor = start
            head = end
            select()
        }
        if anchor != head {
            let start = min(anchor, head)
            perform(SourceChange(ByteRange(offset: start, length: max(anchor, head) - start), ""))
        }
        return true
    }

    /// The marked text is out of the view again; write what was committed.
    func endComposition(inserting text: String) {
        select()
        if !text.isEmpty { perform(SourceChange(at: head, insert: text)) }
        renderIfNeeded()
    }

    /// The Markdown as plain text, and its rendered form as rich text and HTML.
    func writeSelection(to pasteboard: NSPasteboard) -> Bool {
        let range = textView.selectedRange()
        guard range.length > 0, let theme else { return false }
        let (start, end) = sourceRange(of: range)
        let markdown = document.source.slice(start, end)
        let parsed = MarkdownConverter.parse(markdown)
        let rich = AttributedRenderer(theme: theme, baseURL: documentFolder, imageResolution: .textReference)
            .render(parsed).attributed
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, .rtf, .html], owner: nil)
        pasteboard.setString(markdown, forType: .string)
        pasteboard.setData(
            rich.rtf(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]),
            forType: .rtf)
        pasteboard.setString(HTMLExporter.export(parsed, baseURL: documentFolder).html, forType: .html)
        return true
    }

    /// Dropped text goes to `index`; a move within the page takes it from where it was.
    func drop(_ text: String, at index: Int, moving: Bool) -> Bool {
        guard content?.isEditable == true, page != nil else { return false }
        let (target, _) = sourceRange(of: NSRange(location: index, length: 0))
        var range = ByteRange(offset: target, length: 0)
        var replacement = text
        var caret: Int?
        var isMove = false
        if moving, textView.selectedRange().length > 0 {
            isMove = true
            let (start, end) = sourceRange(of: textView.selectedRange())
            if target >= start && target <= end { return false }
            let moved = document.source.slice(start, end)
            if target > end {
                range = ByteRange(offset: start, length: target - start)
                replacement = document.source.slice(end, target) + moved
            } else {
                range = ByteRange(offset: target, length: end - target)
                replacement = moved + document.source.slice(target, start)
                caret = moved.utf8.count
            }
        }
        return perform(SourceChange(range, replacement, caret: caret, keepsLineEndings: isMove), name: .edit)
    }

    // MARK: - Format commands

    /// `nil` when there is no caret; otherwise the menu's tick.
    func state(of command: PageCommand) -> NSControl.StateValue? {
        guard isEditing, content?.isEditable == true, let unit = page?.activeUnit else { return nil }
        let start = min(anchor, head), end = max(anchor, head)
        let prefix = LinePrefix(SourceLine(at: head, in: document.source).text)
        let isOn: Bool
        switch command {
        case .body: isOn = unit.kind == .paragraph
        case .heading(let level): isOn = unit.kind == .heading(level: level)
        case .bold, .italic, .strikethrough, .inlineCode:
            isOn = FormatEditing.isFormatted(command, in: document.source, start: start, end: end, blocks: document.blocks)
        case .link: isOn = SourceLinks.link(at: head, in: document.source) != nil
        case .openLink: return SourceLinks.link(at: head, in: document.source) == nil ? nil : .off
        case .bulletedList: isOn = prefix.isList && prefix.task.isEmpty && prefix.marker.first?.isNumber == false
        case .numberedList: isOn = prefix.isList && prefix.marker.first?.isNumber == true
        case .taskList: isOn = !prefix.task.isEmpty
        case .toggleTask:
            guard !prefix.task.isEmpty else { return nil }
            isOn = false
        case .quote: isOn = !prefix.quote.isEmpty
        case .codeBlock: isOn = unit.kind == .codeBlock
        case .insertTable, .insertImage, .insertFormula, .insertRule: isOn = false
        }
        return isOn ? .on : .off
    }

    func perform(_ command: PageCommand) {
        textView.commitComposition()
        guard state(of: command) != nil, let unit = page?.activeUnit else { return }
        let start = min(anchor, head), end = max(anchor, head)
        let source = document.source
        switch command {
        case .bold, .italic, .strikethrough, .inlineCode:
            guard let marker = FormatEditing.marker(for: command) else { return }
            perform(
                FormatEditing.toggle(marker, in: source, start: start, end: end, blocks: document.blocks),
                name: .structure)
        case .link:
            perform(
                FormatEditing.link(in: source, start: start, end: end, address: Self.webAddress(on: .general)),
                name: .structure)
        case .openLink:
            if let link = SourceLinks.link(at: head, in: source) {
                delegate?.pageEditor(self, openLink: link.destination)
            }
        case .toggleTask:
            toggleTask(at: SourceLine(at: head, in: source).start)
        case .insertTable:
            perform(
                FormatEditing.insert(
                    "|  |  |\n| --- | --- |\n|  |  |\n|  |  |", in: source, unit: unit, caret: 2, at: head),
                name: .editTable)
        case .insertImage(let path):
            perform(FormatEditing.insert("![](\(path))", in: source, unit: unit, caret: 2, at: head), name: .edit)
        case .insertFormula:
            perform(FormatEditing.insert("$$\n\n$$", in: source, unit: unit, caret: 3, at: head), name: .edit)
        case .insertRule:
            perform(FormatEditing.insert("---", in: source, unit: unit, caret: 3, at: head), name: .edit)
        case .body, .heading, .bulletedList, .numberedList, .taskList, .quote, .codeBlock:
            if let change = FormatEditing.block(
                command, in: source, unit: unit, start: start, end: end, newline: session.lineEnding) {
                perform(change, name: .structure)
            }
        }
    }

    private static func webAddress(on pasteboard: NSPasteboard) -> String? {
        guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.contains(where: \.isWhitespace), let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased())
        else { return nil }
        return text
    }
}
