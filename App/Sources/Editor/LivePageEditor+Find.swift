import AppKit
import MDViewerKit
import QuoinCore

struct FindState {
    var bar: FindBar?
    var query = ""
    /// Hits in the Markdown source, in UTF-16 units, in order.
    var matches: [NSRange] = []
    /// The text they were found in. After a change they are stale until searched again.
    var revision = 0
    var current: Int?
}

/// Find and replace (spec, section 5). The search covers the Markdown source; finding never
/// activates a block.
extension LivePageEditor {
    var findHeight: CGFloat { find.bar?.height ?? 0 }

    func canPerform(find action: NSTextFinder.Action) -> Bool {
        guard content != nil, loading == nil else { return false }
        switch action {
        case .showFindInterface, .nextMatch, .previousMatch, .hideFindInterface: return true
        case .showReplaceInterface: return content?.isEditable == true
        case .setSearchString: return textView.selectedRange().length > 0
        default: return false
        }
    }

    func perform(find action: NSTextFinder.Action) {
        switch action {
        case .showFindInterface: openFindBar(replacing: false)
        case .showReplaceInterface: openFindBar(replacing: true)
        case .nextMatch: findNext(forward: true)
        case .previousMatch: findNext(forward: false)
        case .setSearchString:
            guard let selected = selectedSource else { return }
            Self.remember(selected)
            if let bar = find.bar {
                bar.searchField.stringValue = selected
                search(for: selected)
            }
        case .hideFindInterface: closeFindBar()
        default: break
        }
    }

    private var selectedSource: String? {
        let range = textView.selectedRange()
        guard range.length > 0 else { return nil }
        let (start, end) = sourceRange(of: range)
        let text = document.source.slice(start, end)
        return text.contains(where: \.isNewline) || text.isEmpty ? nil : text
    }

    private static func remember(_ query: String) {
        let pasteboard = NSPasteboard(name: .find)
        pasteboard.clearContents()
        pasteboard.setString(query, forType: .string)
    }

    // MARK: The bar

    func openFindBar(replacing: Bool) {
        guard content != nil else { return }
        let selected = selectedSource
        let isNew = find.bar == nil
        let bar = find.bar ?? makeFindBar()
        find.bar = bar
        if replacing { bar.showsReplace = true }
        updateInsets()
        layOutFindBar()
        if isNew, let motion = theme?.motion.bar, view.window?.isVisible == true,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let frame = bar.frame
            bar.setFrameOrigin(NSPoint(x: frame.minX, y: frame.minY - frame.height * (scrollView.isFlipped ? 1 : -1)))
            bar.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = motion.duration ?? 0
                context.timingFunction = motion.curve?.timingFunction
                bar.animator().setFrameOrigin(frame.origin)
                bar.animator().alphaValue = 1
            }
        }
        // The selected text, or the last search, selected.
        let query = selected ?? (isNew ? NSPasteboard(name: .find).string(forType: .string) : nil) ?? bar.searchField.stringValue
        bar.searchField.stringValue = query
        view.window?.makeFirstResponder(bar.searchField)
        bar.searchField.selectText(nil)
        search(for: query)
    }

    private func makeFindBar() -> FindBar {
        let bar = FindBar()
        bar.searchField.delegate = self
        bar.replaceField.delegate = self
        bar.steps.target = self
        bar.steps.action = #selector(stepFromBar(_:))
        bar.replaceToggle.target = self
        bar.replaceToggle.action = #selector(showReplaceRow(_:))
        bar.doneButton.target = self
        bar.doneButton.action = #selector(doneFinding(_:))
        bar.replaceButton.target = self
        bar.replaceButton.action = #selector(replaceCurrent(_:))
        bar.replaceAllButton.target = self
        bar.replaceAllButton.action = #selector(replaceAll(_:))
        bar.replaceToggle.isEnabled = content?.isEditable == true
        scrollView.addSubview(bar, positioned: .above, relativeTo: nil)
        find.bar = bar
        styleFindBar()
        return bar
    }

    func styleFindBar() {
        guard let bar = find.bar, let theme else { return }
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            bar.layer?.backgroundColor = theme[ColorRole.page].cgColor
        }
    }

    /// Under the toolbar, over the page: the page does not move.
    func layOutFindBar() {
        guard let bar = find.bar else { return }
        let top = visibleTopInset - findHeight
        let height = bar.height
        let y = scrollView.isFlipped ? top : scrollView.bounds.height - top - height
        let frame = NSRect(x: 0, y: y, width: scrollView.bounds.width, height: height)
        if bar.frame != frame { bar.frame = frame }
    }

    func closeFindBar() {
        guard let bar = find.bar else { return }
        let hadFocus = (view.window?.firstResponder as? NSView)?.isDescendant(of: bar) ?? false
        bar.removeFromSuperview()
        find = FindState()
        updateInsets()
        decorate()
        if hadFocus { takeFocus() }
    }

    @objc private func doneFinding(_ sender: Any?) {
        finishFinding()
    }

    /// Done or Esc: the current hit becomes the selection, which makes its block active.
    func finishFinding() {
        updateStaleMatches()
        let hit = find.current.map { find.matches[$0] }
        closeFindBar()
        takeFocus()
        guard let hit, content?.isEditable == true else { return }
        let source = document.source
        edit(anchor: source.utf8Offset(utf16: hit.location), head: source.utf8Offset(utf16: NSMaxRange(hit)))
    }

    @objc private func stepFromBar(_ sender: NSSegmentedControl) {
        findNext(forward: sender.selectedSegment == 1)
    }

    @objc private func showReplaceRow(_ sender: Any?) {
        guard let bar = find.bar else { return }
        bar.showsReplace.toggle()
        updateInsets()
        layOutFindBar()
    }

    // MARK: Searching

    /// Case is ignored unless the search has a capital letter.
    private func matches(of query: String) -> [NSRange] {
        guard !query.isEmpty, let content else { return [] }
        let text = content.text.string as NSString
        let options: NSString.CompareOptions = query.contains(where: \.isUppercase) ? [] : .caseInsensitive
        var matches: [NSRange] = []
        var from = NSRange(location: 0, length: text.length)
        while from.length > 0 {
            let found = text.range(of: query, options: options, range: from)
            guard found.location != NSNotFound, found.length > 0 else { break }
            matches.append(found)
            from = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
        }
        return matches
    }

    /// Searches as the user types; the current hit is the first one at or below the top.
    func search(for query: String) {
        find.query = query
        find.revision = session.revision
        find.matches = matches(of: query)
        let top = document.source.utf16Offset(utf8: topSourceOffset())
        find.current = find.matches.isEmpty ? nil : find.matches.firstIndex { $0.location >= top } ?? 0
        showCurrent()
    }

    /// After an edit: the hits move, the current one stays where it was in the text.
    func refreshFind() {
        guard find.bar != nil else { return }
        let previous = find.current.map { find.matches[$0].location }
        find.revision = session.revision
        find.matches = matches(of: find.query)
        find.current = previous.flatMap { location in
            find.matches.firstIndex { $0.location >= location } ?? (find.matches.isEmpty ? nil : 0)
        } ?? (find.matches.isEmpty ? nil : 0)
        showCount()
        decorate()
    }

    /// Hits are offsets into the text they were found in; after it changes they are found again.
    private func updateStaleMatches() {
        if find.revision != session.revision { refreshFind() }
    }

    private func showCount() {
        let text = find.query.isEmpty ? "" : find.current.map { "\($0 + 1) of \(find.matches.count)" } ?? "Not found"
        find.bar?.show(count: text)
    }

    func findNext(forward: Bool) {
        guard find.bar != nil else { return openFindBar(replacing: false) }
        updateStaleMatches()
        guard let current = find.current, !find.matches.isEmpty else { return }
        let next = current + (forward ? 1 : -1)
        find.current = (next + find.matches.count) % find.matches.count
        if !find.matches.indices.contains(next) { showWrap(forward: forward) }
        showCurrent()
    }

    private func showCurrent() {
        showCount()
        revealCurrent()
        decorate()
    }

    /// Scrolls only when the current hit is off screen, and then puts it a third of the way down.
    private func revealCurrent() {
        guard let current = find.current, let range = pageRange(of: find.matches[current]),
              let rect = lineRect(at: range.location)
        else { return }
        let top = clip.bounds.minY + visibleTopInset
        guard rect.minY < top || rect.maxY > clip.bounds.maxY else { return }
        let height = clip.bounds.height - visibleTopInset
        jump(
            toSource: document.source.utf8Offset(utf16: find.matches[current].location), to: visibleTopInset + height / 3,
            duration: theme?.motion.findStep.duration, within: 1)
    }

    /// The system's wrap sign, shown for a moment.
    private func showWrap(forward: Bool) {
        let symbol = forward ? "arrow.uturn.down" : "arrow.uturn.up"
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Search wrapped") else { return }
        let sign = NSImageView(image: image)
        sign.symbolConfiguration = .init(pointSize: 48, weight: .medium)
        sign.contentTintColor = .secondaryLabelColor
        sign.frame = NSRect(x: scrollView.bounds.midX - 40, y: scrollView.bounds.midY - 40, width: 80, height: 80)
        scrollView.addSubview(sign, positioned: .above, relativeTo: nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.6
            sign.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { sign.removeFromSuperview() }
        }
    }

    // MARK: Where hits are on the page

    /// The characters that show a source hit. A hit inside something hidden, such as a link
    /// address, is shown by the element that hides it.
    func pageRange(of match: NSRange) -> NSRange? {
        guard let page, let storage = textView.textStorage, let content else { return nil }
        let source = document.source
        // A hit found in other text, or past the part of a large file that has loaded, has no
        // place here. Asking a string for it would raise, and that stops the app.
        guard find.revision == session.revision, NSMaxRange(match) <= source.utf16.count,
              NSMaxRange(match) <= content.text.length
        else { return nil }
        let start = source.utf8Offset(utf16: match.location)
        let end = source.utf8Offset(utf16: NSMaxRange(match))
        let from = character(ofSource: start)
        let to = character(ofSource: end)
        if let editable = page.activeEditableRange, let unit = page.activeUnit,
           start >= unit.range.offset, end <= unit.range.upperBound {
            return NSRange(location: from, length: max(0, min(to, NSMaxRange(editable)) - from))
        }
        if let link = SourceLinks.links(on: start, in: source).first(where: { $0.address?.contains(start) ?? false }) {
            let label = character(ofSource: link.label.offset)
            let labelEnd = character(ofSource: link.label.upperBound)
            if labelEnd > label { return NSRange(location: label, length: labelEnd - label) }
        }
        let text = storage.string as NSString
        let wanted = (content.text.string as NSString).substring(with: match)
        if to - from == match.length, to <= text.length,
           text.substring(with: NSRange(location: from, length: match.length)).caseInsensitiveCompare(wanted) == .orderedSame {
            return NSRange(location: from, length: match.length)
        }
        guard let block = block(at: start), let blockRange = page.blockRanges[block.id],
              NSMaxRange(blockRange) <= text.length
        else { return nil }
        // The mapping is close: take the same text nearest to it in the block.
        var best: NSRange?
        var rest = blockRange
        while rest.length > 0 {
            let found = text.range(of: wanted, options: .caseInsensitive, range: rest)
            guard found.location != NSNotFound else { break }
            if best.map({ abs(found.location - from) < abs($0.location - from) }) ?? true { best = found }
            rest = NSRange(location: NSMaxRange(found), length: NSMaxRange(rest) - NSMaxRange(found))
        }
        if let best, abs(best.location - from) <= 48 { return best }
        return NSRange(location: blockRange.location, length: max(0, blockRange.length - 1))
    }

    /// The hits near the visible part of the page.
    func visibleHits() -> [(range: NSRange, isCurrent: Bool)] {
        guard find.bar != nil, !find.matches.isEmpty, find.revision == session.revision, page != nil,
              let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange
        else { return [] }
        let start = content.offset(from: content.documentRange.location, to: viewport.location)
        let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
        let first = document.source.utf16Offset(utf8: sourceOffset(ofCharacter: start))
        let last = document.source.utf16Offset(utf8: sourceOffset(ofCharacter: end))
        var low = 0, high = find.matches.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(find.matches[mid]) <= first { low = mid + 1 } else { high = mid }
        }
        var hits: [(NSRange, Bool)] = []
        // The margin covers marks the rendered text hides.
        while low < find.matches.count, find.matches[low].location <= last + 512, hits.count < 500 {
            if let range = pageRange(of: find.matches[low]) { hits.append((range, low == find.current)) }
            low += 1
        }
        return hits
    }

    // MARK: Replacing

    @objc private func replaceCurrent(_ sender: Any?) {
        // Composed text moves the hits, so it goes in first.
        commitPendingText()
        updateStaleMatches()
        guard let current = find.current, let bar = find.bar else { return }
        let match = find.matches[current]
        let source = document.source
        let start = source.utf8Offset(utf16: match.location)
        let text = bar.replaceField.stringValue
        replace(ByteRange(offset: start, length: source.utf8Offset(utf16: NSMaxRange(match)) - start), with: text)
        // On to the first hit after what was just written.
        let after = match.location + text.utf16.count
        find.current = find.matches.isEmpty ? nil : find.matches.firstIndex { $0.location >= after } ?? 0
        showCurrent()
    }

    /// One undo step for every hit.
    @objc private func replaceAll(_ sender: Any?) {
        commitPendingText()
        updateStaleMatches()
        guard let bar = find.bar, let first = find.matches.first, let last = find.matches.last, let content else { return }
        let text = content.text.string as NSString
        // Only the new text takes the file's line ending; what lies between hits stays as it is.
        let replacement = session.withLineEndings(bar.replaceField.stringValue)
        var joined = ""
        var from = first.location
        for match in find.matches {
            joined += text.substring(with: NSRange(location: from, length: match.location - from)) + replacement
            from = NSMaxRange(match)
        }
        let source = document.source
        let start = source.utf8Offset(utf16: first.location)
        replace(
            ByteRange(offset: start, length: source.utf8Offset(utf16: NSMaxRange(last)) - start), with: joined,
            keepingLineEndings: true)
    }
}

extension LivePageEditor: NSSearchFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard let bar = find.bar, notification.object as? NSSearchField === bar.searchField else { return }
        let query = bar.searchField.stringValue
        if !query.isEmpty { NSPasteboard(name: .find).clearContents(); NSPasteboard(name: .find).setString(query, forType: .string) }
        search(for: query)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let bar = find.bar else { return false }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if control === bar.replaceField {
                bar.replaceButton.performClick(nil)
            } else {
                findNext(forward: !(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false))
            }
        case #selector(NSResponder.cancelOperation(_:)):
            bar.doneButton.performClick(nil)
        default:
            return false
        }
        return true
    }
}
