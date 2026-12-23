import AppKit
import MDViewerKit
import QuoinCore

/// Focus and typewriter modes (spec, section 6).
extension LivePageEditor {
    // MARK: Typewriter

    /// The empty room that lets the first and last lines reach the typewriter position.
    var typewriterInsets: (top: CGFloat, bottom: CGFloat) {
        guard options.typewriterMode, let theme else { return (0, 0) }
        let toolbar = max(scrollView.contentInsets.top, clip.contentInsets.top) - scrollView.additionalSafeAreaInsets.top
        let height = clip.bounds.height - max(0, toolbar) - topInset - findHeight
        let position = theme.typewriterMode.caretPosition
        let line = theme[TextRole.body].lineHeight
        return (
            max(0, (height * position - theme.page.paddingTop - line / 2).rounded()),
            max(0, (height * (1 - position) - theme.page.paddingBottom).rounded()))
    }

    /// Puts the caret's line 45% of the way down the visible page.
    func centerCaret(animated: Bool) {
        guard options.typewriterMode, isEditing, let theme, let rect = lineRect(at: character(ofSource: head))
        else { return }
        let inset = visibleTopInset
        let target = rect.midY - inset - (clip.bounds.height - inset) * theme.typewriterMode.caretPosition
        animateScroll(
            toY: target, duration: animated ? theme.motion.typewriterClick.duration : nil, within: .greatestFiniteMagnitude)
    }

    // MARK: Focus and find colours

    /// The part of the page focus mode leaves lit: the active block, or one list item.
    private var litRange: NSRange? {
        guard isEditing, let page, let editable = page.activeEditableRange, let unit = page.activeUnit else { return nil }
        if case .listItem = unit.kind { return editable }
        guard let id = unit.blockID, let range = page.blockRanges[id] else { return editable }
        return range
    }

    /// Lays the colours that depend on the state over the page, without touching its text.
    func decorate() {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let storage = textView.textStorage
        else { return }
        let whole = layout.documentRange
        if hasColours {
            layout.removeRenderingAttribute(.foregroundColor, for: whole)
            layout.removeRenderingAttribute(.underlineColor, for: whole)
            layout.removeRenderingAttribute(.backgroundColor, for: whole)
            hasColours = false
        }
        func textRange(_ range: NSRange) -> NSTextRange? {
            guard range.length > 0,
                  let start = content.location(content.documentRange.location, offsetBy: range.location),
                  let end = content.location(start, offsetBy: range.length)
            else { return nil }
            return NSTextRange(location: start, end: end)
        }

        let lit = options.focusMode ? litRange : nil
        textView.focusRange = lit
        if let lit, let theme {
            let dim = theme[ColorRole.focusDim]
            for range in [
                NSRange(location: 0, length: lit.location),
                NSRange(location: NSMaxRange(lit), length: storage.length - NSMaxRange(lit)),
            ] {
                guard let range = textRange(range) else { continue }
                layout.addRenderingAttribute(.foregroundColor, value: dim, for: range)
                layout.addRenderingAttribute(.underlineColor, value: dim, for: range)
                hasColours = true
            }
        }

        if let theme {
            for hit in visibleHits() {
                guard let range = textRange(hit.range) else { continue }
                layout.addRenderingAttribute(
                    .backgroundColor, value: theme[hit.isCurrent ? ColorRole.findCurrent : ColorRole.findMatch], for: range)
                if hit.isCurrent {
                    layout.addRenderingAttribute(.foregroundColor, value: theme[ColorRole.findCurrentText], for: range)
                }
                hasColours = true
            }
        }
        // Rendering colours change no layout, so nothing else asks for a redraw.
        textView.needsDisplay = true
    }
}
