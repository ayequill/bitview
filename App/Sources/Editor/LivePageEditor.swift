import AppKit
import MDViewerKit
import QuoinCore
import QuoinRender

/// The live editor: the whole document rendered on one page, with only the block that holds
/// the caret showing its Markdown.
///
/// The source lives in `session` (parsed) and is mirrored into the document's text storage
/// (saved). The text view shows the rendered projection. Every position that survives a
/// change is a UTF-8 offset in the source.
final class LivePageEditor: NSViewController, PageEditor {
    weak var delegate: (any PageEditorDelegate)?

    let scrollView = NSScrollView()
    let textView: PageTextView
    private(set) var content: PageContent?
    private(set) var session = DocumentSession(text: "")
    private(set) var renderer: AttributedRenderer?
    private(set) var page: RenderedDocument?
    private var cache: [BlockID: NSAttributedString] = [:]
    private var preview: HeldPreview?

    /// Whether there is a caret.
    private(set) var isEditing = false
    /// The fixed and the moving end of the selection, as source offsets.
    var anchor = 0
    var head = 0
    /// The selection the editor last put in the view.
    var shownSelection = NSRange(location: 0, length: 0)
    /// Above zero while the editor itself changes the view's text or selection.
    var busy = 0

    /// The heading offsets, for the current heading.
    private var headingOffsets: [Int] = []
    private var headingIDs: [BlockID] = []
    private var currentHeading: Int?
    private var outlineUpdate: Task<Void, Never>?
    private var diagramRedraw: Task<Void, Never>?
    private var needsRender = false
    private let placeholder = NSTextField(labelWithString: "Start writing")
    /// Set while only the top of a large document is on the page.
    private(set) var loading: Task<Void, Never>?
    /// The scroll location asked for before the whole document was there.
    private var pendingScrollLocation: Int?
    /// Above this many bytes, the first screens show before the rest is parsed.
    private static let progressiveSize = 200_000

    var find = FindState()
    /// Whether focus or find colours lie over the page.
    var hasColours = false

    var options = PageOptions() {
        didSet { optionsChanged(from: oldValue) }
    }

    var documentFolder: URL? {
        didSet {
            guard documentFolder != oldValue, content != nil, !isShowing else { return }
            makeRenderer()
            rerenderKeepingPlace()
        }
    }
    private var isShowing = false

    var document: QuoinDocument { session.document }
    var theme: ResolvedTheme? { textView.theme }
    var clip: NSClipView { scrollView.contentView }

    init() {
        textView = PageTextView.makeScrollable(scrollView)
        super.init(nibName: nil, bundle: nil)
        textView.page = self
        textView.delegate = self
        textView.isEditable = false
        textView.isSelectable = true
        textView.setAccessibilityLabel("Document")
        textView.onContextMenu = { [weak self] index, menu in self?.addItems(to: menu, at: index) }
        textView.onAllowImageAccess = { [weak self] folder in
            guard let self else { return }
            delegate?.pageEditor(self, needsAccessTo: folder)
        }
        textView.shiftReturnMakesHardBreak = { [weak self] in self?.page?.activeUnit?.kind == .paragraph }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        placeholder.isHidden = true
        textView.addSubview(placeholder)
        view = scrollView
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification, object: clip)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateInsets(layingOut: true)
        layOutPlaceholder()
        layOutFindBar()
    }

    // MARK: Content

    func show(_ content: PageContent) {
        _ = view
        textView.commitComposition()
        outlineUpdate?.cancel()
        diagramRedraw?.cancel()
        closeFindBar()
        self.content = content
        isShowing = true
        documentFolder = content.folder
        isShowing = false
        ensureTheme()
        makeRenderer()
        isEditing = false
        textView.isEditable = false
        anchor = 0
        head = 0
        loading?.cancel()
        loading = nil
        pendingScrollLocation = nil

        // The engine reads the bytes directly, which a bridged string would have to copy.
        var source = content.text.string
        source.makeContiguousUTF8()
        if source.utf8.count > Self.progressiveSize, let renderer {
            showTop(of: source, then: renderer)
        } else {
            adopt(DocumentSession(text: source))
            discardRendering()
            render(activeUnit: nil)
        }
        select(NSRange(location: 0, length: 0))
        scrollToTop()
        currentHeading = nil
        updateOutline()
    }

    private func adopt(_ new: DocumentSession) {
        session = new
        session.onReparse = { [weak self] _ in self?.rerenderKeepingPlace() }
    }

    // MARK: Large documents

    /// The first screens now, the whole document as soon as it is ready off the main thread.
    /// Until then the page is for reading.
    private func showTop(of source: String, then renderer: AttributedRenderer) {
        adopt(DocumentSession(text: Self.top(of: source)))
        discardRendering()
        render(activeUnit: nil)
        loading = Task { [weak self] in
            let prepared = await Self.prepare(source, with: renderer)
            guard !Task.isCancelled, let self else { return }
            finishLoading(prepared)
        }
    }

    /// About the first 32 KB, ending at a blank line outside a code fence.
    private static func top(of source: String) -> String {
        var end = source.startIndex
        var fence: Character?
        var size = 0
        while end < source.endIndex {
            let lineEnd = source[end...].firstIndex(where: \.isNewline) ?? source.endIndex
            let line = source[end..<lineEnd].drop { $0 == " " }
            size += source.utf8.distance(from: end, to: lineEnd) + 1
            end = lineEnd < source.endIndex ? source.index(after: lineEnd) : lineEnd
            if let open = fence {
                if line.hasPrefix(String(repeating: open, count: 3)) { fence = nil }
            } else if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = line.first
            } else if size > 32_000, line.isEmpty {
                break
            }
            if size > 200_000 { break }
        }
        return String(source[..<end])
    }

    private struct Prepared: @unchecked Sendable {
        let document: QuoinDocument
        let page: RenderedDocument
        let cache: [BlockID: NSAttributedString]
        let theme: ResolvedTheme
        let folder: URL?
    }

    @concurrent
    private static func prepare(_ source: String, with renderer: AttributedRenderer) async -> Prepared {
        let document = MarkdownConverter.parse(source)
        var cache: [BlockID: NSAttributedString] = [:]
        var preview: HeldPreview?
        let page = renderer.render(document, activeUnit: nil, cache: &cache, preview: &preview)
        return Prepared(document: document, page: page, cache: cache, theme: renderer.theme, folder: renderer.baseURL)
    }

    private func finishLoading(_ prepared: Prepared) {
        loading = nil
        guard let storage = textView.textStorage else { return }
        let top = topSourceOffset()
        let y = screenY(ofSource: top)
        adopt(DocumentSession(document: prepared.document))
        if prepared.theme == theme, prepared.folder == documentFolder {
            cache = prepared.cache
            busy += 1
            storage.setAttributedString(prepared.page.attributed)
            busy -= 1
            page = prepared.page
            decorate()
        } else {
            discardRendering()
            render(activeUnit: nil)
        }
        if let location = pendingScrollLocation {
            pendingScrollLocation = nil
            scrollLocation = location
        } else if let y {
            hold(top, at: y)
        }
        updateOutline()
        // Hits searched for while only the top was here are found again in the whole.
        refreshFind()
    }

    /// Waits until the whole document is on the page.
    func waitUntilLoaded() async {
        await loading?.value
    }

    func replaceText(_ text: String) {
        guard let content else { return }
        textView.commitComposition()
        diagramRedraw?.cancel()

        // The first visible block that still exists keeps its height.
        let top = topSourceOffset()
        let visible = block(at: top).map { source(of: $0) }
        let y = screenY(ofSource: top)
        let caretBlock = isEditing ? block(at: head) : nil
        let caretSource = caretBlock.map { source(of: $0) }
        let caretColumn = head - (caretBlock?.range.offset ?? head)

        content.undoManager.removeAllActions(withTarget: self)
        // `==` calls composed and decomposed accents equal; the file must not.
        if !content.text.string.utf16.elementsEqual(text.utf16) {
            content.text.replaceCharacters(in: NSRange(location: 0, length: content.text.length), with: text)
        }
        var native = text
        native.makeContiguousUTF8()
        loading?.cancel()
        loading = nil
        _ = session.replaceText(native)

        func match(_ wanted: String?, near offset: Int) -> Block? {
            guard let wanted else { return nil }
            return document.blocks
                .filter { source(of: $0).utf8.elementsEqual(wanted.utf8) }
                .min { abs($0.range.offset - offset) < abs($1.range.offset - offset) }
        }

        discardRendering()
        if isEditing, let same = match(caretSource, near: head) {
            head = same.range.offset + min(caretColumn, same.range.length)
            anchor = head
            render(activeUnit: document.activeUnit(at: head))
            select()
        } else {
            isEditing = false
            textView.isEditable = false
            head = min(head, document.source.utf8.count)
            anchor = head
            render(activeUnit: nil)
            select(NSRange(location: 0, length: 0))
        }
        if let same = match(visible, near: top), let y {
            hold(same.range.offset, at: y)
        }
        updateOutline()
        refreshFind()
    }

    // MARK: The document's calls

    func endTypingRun() {
        session.endTypingRun()
    }

    @discardableResult
    func commitPendingText() -> Bool {
        guard textView.isComposing else { return false }
        // A step of its own, so that it is registered and the document is marked edited.
        session.endTypingRun()
        textView.commitComposition()
        return true
    }

    var hasSource: Bool { textView.isComposing || (content?.text.length ?? 0) > 0 }

    var currentSource: String {
        var source = content?.text.string ?? ""
        // Marked text is only in the view; it goes where the caret is in the source.
        guard textView.isComposing, textView.hasMarkedText() else { return source }
        let marked = (textView.string as NSString).substring(with: textView.markedRange())
        source.makeContiguousUTF8()
        source.insert(contentsOf: marked, at: source.utf8.index(source.utf8.startIndex, offsetBy: head))
        return source
    }

    func reloadImages() {
        guard page != nil, loading == nil else { return }
        commitPendingText()
        holdingLine(of: isEditing ? head : nil) {
            discardRendering()
            render(activeUnit: isEditing ? document.activeUnit(at: head) : nil)
            if isEditing { select() }
        }
    }

    // MARK: Rendering

    /// The theme the window applied, or the one it would.
    private func ensureTheme() {
        if textView.theme == nil { apply(Preferences.themes.resolved(for: view.effectiveAppearance)) }
    }

    private func makeRenderer() {
        guard let theme else { return }
        renderer = AttributedRenderer(theme: theme, baseURL: documentFolder) { [weak self] in
            Task { @MainActor in self?.rerenderKeepingPlace() }
        }
    }

    private func discardRendering() {
        page = nil
        cache = [:]
        preview = nil
    }

    /// Brings the page up to date with `unit` showing its Markdown, patching only what changed.
    func render(activeUnit unit: ActiveUnit?) {
        guard let renderer, let storage = textView.textStorage else { return }
        // Marked text makes the view differ from the page; patch once it is committed.
        guard !textView.isComposing else {
            needsRender = true
            return
        }
        needsRender = false
        busy += 1
        defer { busy -= 1 }
        if let page, let updated = renderer.update(
            storage, page: page, document: document, activeUnit: unit, cache: &cache, preview: &preview) {
            self.page = updated
        } else {
            let rendered = renderer.render(document, activeUnit: unit, cache: &cache, preview: &preview)
            storage.setAttributedString(rendered.attributed)
            page = rendered
        }
        updatePlaceholder()
        decorate()
    }

    /// After something other than the user's edit changed what the page should show.
    func rerenderKeepingPlace() {
        guard page != nil, !textView.isComposing, !textView.isTrackingMouse else {
            needsRender = true
            return
        }
        holdingLine(of: isEditing ? head : nil) {
            render(activeUnit: isEditing ? document.activeUnit(at: head) : nil)
            if isEditing { select() }
        }
        updateOutline()
    }

    func renderIfNeeded() {
        if needsRender { rerenderKeepingPlace() }
    }

    func apply(_ theme: ResolvedTheme) {
        guard theme != textView.theme else { return }
        // The page is rebuilt below, which marked text in the view would block.
        commitPendingText()
        let top = page == nil ? nil : topSourceOffset()
        let y = top.flatMap { screenY(ofSource: $0) }
        textView.apply(theme)
        textView.layOutExtraSpace()
        textView.linkTextAttributes = [:]
        placeholder.font = theme[TextRole.body].font
        placeholder.textColor = theme[ColorRole.textFaint]
        placeholder.sizeToFit()
        makeRenderer()
        textView.typingAttributes = renderer?.typingAttributes ?? [:]
        styleFindBar()
        updateInsets()
        guard page != nil else { return }
        discardRendering()
        render(activeUnit: isEditing ? document.activeUnit(at: head) : nil)
        if isEditing { select() }
        if let top, let y { hold(top, at: y) }
        layOutPlaceholder()
    }

    private func updatePlaceholder() {
        placeholder.isHidden = !(content?.startsEditing == true && document.source.isEmpty)
    }

    private func layOutPlaceholder() {
        guard !placeholder.isHidden, let theme else { return }
        let origin = textView.textContainerOrigin
        placeholder.setFrameOrigin(NSPoint(
            x: origin.x + theme.gutter - 2,
            y: origin.y + (theme[TextRole.body].lineHeight - placeholder.frame.height) / 2))
    }

    private func optionsChanged(from old: PageOptions) {
        if textView.isContinuousSpellCheckingEnabled != options.checksSpelling {
            textView.isContinuousSpellCheckingEnabled = options.checksSpelling
        }
        if old.typewriterMode != options.typewriterMode {
            updateInsets()
            if options.typewriterMode, isEditing { centerCaret(animated: false) }
        }
        if old.focusMode != options.focusMode {
            fade(duration: options.focusMode ? theme?.motion.focusDim.duration : theme?.motion.focusDim.exit)
            decorate()
        }
    }

    // MARK: Positions

    func source(of block: Block) -> String {
        document.source.slice(block.range.offset, block.range.upperBound)
    }

    /// The last block that starts at or before `offset`.
    func block(at offset: Int) -> Block? {
        let blocks = document.blocks
        var low = 0, high = blocks.count
        while low < high {
            let mid = (low + high) / 2
            if blocks[mid].range.offset <= offset { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? blocks[low - 1] : blocks.first
    }

    func sourceOffset(ofCharacter index: Int) -> Int {
        guard let renderer, let page else { return 0 }
        return renderer.sourceOffset(forCharacterAt: index, in: page, document: document)
    }

    func character(ofSource offset: Int) -> Int {
        guard let renderer, let page else { return 0 }
        let index = renderer.characterIndex(forSourceOffset: offset, in: page, document: document)
        return min(max(0, index), textView.textStorage?.length ?? 0)
    }

    /// The rectangle of the line holding a character, in the text view's coordinates.
    func lineRect(at index: Int) -> CGRect? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let length = textView.textStorage?.length
        else { return nil }
        // Past the last character there is no fragment of its own.
        let atEnd = index >= length
        guard let location = content.location(content.documentRange.location, offsetBy: max(0, atEnd ? length - 1 : index))
        else { return nil }
        layout.ensureLayout(for: NSTextRange(location: location))
        guard let fragment = layout.textLayoutFragment(for: location) else { return nil }
        let offset = content.offset(from: fragment.rangeInElement.location, to: location) + (atEnd ? 1 : 0)
        let lines = fragment.textLineFragments
        let line = lines.first { NSLocationInRange(offset, $0.characterRange) } ?? lines.last
        let origin = textView.textContainerOrigin
        var rect = fragment.layoutFragmentFrame
        if let line {
            rect = line.typographicBounds.offsetBy(dx: rect.minX, dy: rect.minY)
        }
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// The height of the toolbar and any bar over the top of the page.
    var visibleTopInset: CGFloat {
        max(scrollView.contentInsets.top, clip.contentInsets.top)
    }

    /// Where the line showing a source offset sits, from the top of the window's page.
    func screenY(ofSource offset: Int) -> CGFloat? {
        guard page != nil, let rect = lineRect(at: character(ofSource: offset)) else { return nil }
        return rect.minY - clip.bounds.minY
    }

    /// The source offset of the first line below the toolbar.
    func topSourceOffset() -> Int {
        guard page != nil, let theme else { return 0 }
        let point = NSPoint(
            x: textView.textContainerOrigin.x + theme.gutter + 1, y: clip.bounds.minY + visibleTopInset + 1)
        return sourceOffset(ofCharacter: textView.characterIndexForInsertion(at: point))
    }

    /// Makes `change` while the line showing `offset` stays at the same height, or the top
    /// line when that one is off screen.
    func holdingLine(of offset: Int?, _ change: () -> Void) {
        var held = offset
        var y = held.flatMap { screenY(ofSource: $0) }
        if y.map({ $0 < 0 || $0 > clip.bounds.height }) ?? true {
            held = topSourceOffset()
            y = held.flatMap { screenY(ofSource: $0) }
        }
        change()
        if let held, let y { hold(held, at: y) }
    }

    /// Scrolls so the line showing `offset` is at `y`, but never above the top.
    func hold(_ offset: Int, at y: CGFloat) {
        textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        guard let rect = lineRect(at: character(ofSource: offset)) else { return }
        scroll(toY: rect.minY - y)
    }

    func scroll(toY y: CGFloat) {
        let top = -max(scrollView.contentInsets.top, clip.contentInsets.top)
        let target = max(y, top)
        guard abs(target - clip.bounds.minY) > 0.25 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: target))
        scrollView.reflectScrolledClipView(clip)
    }

    private func scrollToTop() {
        view.layoutSubtreeIfNeeded()
        scroll(toY: -.greatestFiniteMagnitude)
    }

    // MARK: Scrolling

    enum ScrollStep {
        case line(Int), page(Int), top, bottom
    }

    func scroll(by step: ScrollStep) {
        let height = clip.bounds.height - visibleTopInset
        var bounds = clip.bounds
        switch step {
        case .line(let count): bounds.origin.y += CGFloat(count) * (theme?[TextRole.body].lineHeight ?? 27)
        case .page(let count): bounds.origin.y += CGFloat(count) * max(40, height - 40)
        case .top: bounds.origin.y = -.greatestFiniteMagnitude
        case .bottom: bounds.origin.y = textView.frame.height
        }
        clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    /// Where a running scroll animation ends.
    private var animationTarget: CGFloat?

    /// Scrolls to `y`, over `duration` when the distance is within `limit` window heights,
    /// then runs `arrived`.
    func animateScroll(
        toY y: CGFloat, duration: TimeInterval?, within limit: CGFloat, arrived: (@MainActor () -> Void)? = nil
    ) {
        var bounds = clip.bounds
        bounds.origin.y = y
        let target = clip.constrainBoundsRect(bounds).origin
        let distance = abs(target.y - clip.bounds.minY)
        guard let duration, distance > 0.5, distance <= limit * clip.bounds.height, view.window != nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else {
            animationTarget = nil
            clip.scroll(to: target)
            scrollView.reflectScrolledClipView(clip)
            arrived?()
            return
        }
        animationTarget = target.y
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = theme?.motion.inOut.timingFunction
            clip.animator().setBoundsOrigin(target)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.animationTarget == target.y else { return }
                self.animationTarget = nil
                self.scrollView.reflectScrolledClipView(self.clip)
                arrived?()
            }
        }
    }

    /// Scrolls so the line showing `offset` ends up `screenY` below the top of the window's
    /// page, however far away it is.
    func jump(toSource offset: Int, to screenY: CGFloat, duration: TimeInterval?, within limit: CGFloat) {
        // TextKit estimates the height of text it has not laid out. Up to this size it is
        // quick to lay everything out, which makes every position exact.
        if let layout = textView.textLayoutManager, textView.textStorage?.length ?? 0 < 200_000 {
            layout.ensureLayout(for: layout.documentRange)
            layout.textViewportLayoutController.layoutViewport()
        }
        guard let rect = lineRect(at: character(ofSource: offset)) else { return }
        let session = session, revision = session.revision
        animateScroll(toY: rect.minY - screenY, duration: duration, within: limit) { [weak self] in
            // The viewport is laid out now; correct what was estimated. Not if the text has
            // changed meanwhile, when `offset` means another place.
            guard let self, self.session === session, session.revision == revision else { return }
            hold(offset, at: screenY)
        }
    }

    /// A key press ends an animation at once.
    func finishScrolling() {
        guard let target = animationTarget else { return }
        animationTarget = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: target))
        }
        scrollView.reflectScrolledClipView(clip)
    }

    /// Scrolls only when the caret's line is not on screen, and then just enough.
    func scrollCaretIntoView() {
        guard let rect = lineRect(at: character(ofSource: head)) else { return }
        let top = clip.bounds.minY + visibleTopInset
        if rect.minY < top + 8 {
            scroll(toY: rect.minY - visibleTopInset - 8)
        } else if rect.maxY > clip.bounds.maxY - 8 {
            scroll(toY: rect.maxY + 8 - clip.bounds.height)
        }
    }

    // MARK: Insets, position and focus

    var topInset: CGFloat = 0 {
        didSet { if topInset != oldValue { updateInsets() } }
    }

    /// The page never moves when a bar or a mode adds room above it.
    func updateInsets(layingOut: Bool = false) {
        let top = topInset + findHeight
        if scrollView.additionalSafeAreaInsets.top != top {
            let origin = clip.bounds.origin
            scrollView.additionalSafeAreaInsets = NSEdgeInsets(top: top, left: 0, bottom: 0, right: 0)
            if !layingOut { view.layoutSubtreeIfNeeded() }
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
        }
        let room = typewriterRoom
        guard room.top != textView.extraSpace.top || room.bottom != textView.extraSpace.bottom else { return }
        let shift = room.top - textView.extraSpace.top
        textView.extraSpace = room
        textView.layOutExtraSpace()
        textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        scroll(toY: clip.bounds.minY + shift)
    }

    var scrollLocation: Int {
        get {
            if let pendingScrollLocation { return pendingScrollLocation }
            // In the empty space above the first block there is nothing to remember.
            guard clip.bounds.minY + visibleTopInset >= theme?.page.paddingTop ?? 60 else { return 0 }
            return document.source.utf16Offset(utf8: topSourceOffset())
        }
        set {
            // Past the top that is showing: go there once everything is.
            if loading != nil, newValue > document.source.utf16.count {
                pendingScrollLocation = newValue
                return
            }
            guard newValue > 0 else { return scrollToTop() }
            view.layoutSubtreeIfNeeded()
            let offset = document.source.utf8Offset(utf16: newValue)
            // Twice: the first scroll lays the target out, which corrects the estimate above it.
            hold(offset, at: visibleTopInset)
            hold(offset, at: visibleTopInset)
        }
    }

    func takeFocus() {
        view.window?.makeFirstResponder(textView)
    }

    /// Whether the text can change now.
    var canChange: Bool { content?.isEditable == true && loading == nil }

    func beginEditing() {
        guard canChange else { return }
        takeFocus()
        guard !isEditing else { return }
        let offset = firstVisibleBlockOffset()
        edit(anchor: offset, head: offset)
    }

    /// The start of the first block that is fully visible.
    private func firstVisibleBlockOffset() -> Int {
        let top = clip.bounds.minY + visibleTopInset - 0.5
        let topIndex = block(at: topSourceOffset()).flatMap { first in
            document.blocks.firstIndex { $0.id == first.id }
        } ?? 0
        for block in document.blocks.dropFirst(topIndex) {
            guard let range = page?.blockRanges[block.id], let rect = lineRect(at: range.location) else { continue }
            if rect.minY >= top { return block.range.offset }
        }
        return 0
    }

    func endEditing() {
        textView.commitComposition()
        guard isEditing else { return }
        holdingLine(of: nil) {
            isEditing = false
            textView.isEditable = false
            render(activeUnit: nil)
            select(NSRange(location: character(ofSource: head), length: 0))
        }
        updateCurrentHeading()
    }

    /// Esc: the find bar closes first, then editing ends.
    func cancel() {
        if find.bar != nil {
            finishFinding()
        } else {
            endEditing()
        }
    }

    // MARK: Editing state

    /// Puts the caret (or selection) there, revealing the block that holds the moving end.
    func edit(anchor: Int, head: Int, byClick animatedTypewriter: Bool = false) {
        guard canChange, page != nil else { return }
        holdingLine(of: head) {
            isEditing = true
            textView.isEditable = true
            self.anchor = anchor
            self.head = head
            render(activeUnit: document.activeUnit(at: head))
            select()
        }
        caretMoved(byClick: animatedTypewriter)
    }

    /// Shows `anchor` and `head` in the view.
    func select() {
        let from = character(ofSource: anchor)
        let to = anchor == head ? from : character(ofSource: head)
        select(NSRange(location: min(from, to), length: abs(to - from)))
    }

    func select(_ range: NSRange) {
        busy += 1
        textView.setSelectedRange(range)
        shownSelection = range
        busy -= 1
    }

    func caretMoved(byClick animatedTypewriter: Bool = false) {
        updateCurrentHeading()
        if options.focusMode {
            // A click fades the dimming across; typing and arrows change it at once.
            if animatedTypewriter { fade(duration: theme?.motion.focusDim.duration) }
            decorate()
        }
        if options.typewriterMode { centerCaret(animated: animatedTypewriter) }
    }

    /// Writes one change to the source and follows it on the page, holding the caret's line.
    @discardableResult
    func perform(_ change: SourceChange, name: UndoActionName? = nil) -> Bool {
        guard canChange else { return false }
        finishScrolling()
        let y = isEditing ? screenY(ofSource: head) : nil
        preview?.isDeferred = true
        let result: EditResult
        do {
            result = try session.apply(
                change.edit, caretOffset: change.caret, actionName: name,
                keepingLineEndings: change.keepsLineEndings)
        } catch {
            NSSound.beep()
            return false
        }
        adopt(result, y: y, selecting: change.selecting)
        return true
    }

    /// Replaces text without moving the caret or activating a block, for Find and Replace.
    func replace(_ range: ByteRange, with text: String, keepingLineEndings: Bool = false) {
        guard let content, canChange else { return }
        textView.commitComposition()
        let result: EditResult
        do {
            result = try session.apply(
                SourceEdit(range: range, replacement: text), actionName: .replace,
                keepingLineEndings: keepingLineEndings)
        } catch {
            NSSound.beep()
            return
        }
        content.text.replaceCharacters(in: result.utf16Range, with: result.edit.replacement)
        if result.startsUndoStep {
            registerUndo()
            content.undoManager.setActionName(result.actionName.menuTitle)
        }
        followWithoutCaret(result)
    }

    /// Redraws after a change that was not typed at the caret.
    private func followWithoutCaret(_ result: EditResult) {
        func shifted(_ offset: Int) -> Int {
            let range = result.edit.range
            if offset <= range.offset { return offset }
            let delta = result.edit.replacement.utf8.count - range.length
            return offset >= range.upperBound ? offset + delta : range.offset + result.edit.replacement.utf8.count
        }
        let top = topSourceOffset()
        let y = screenY(ofSource: top)
        head = shifted(head)
        anchor = shifted(anchor)
        render(activeUnit: isEditing ? document.activeUnit(at: head) : nil)
        if isEditing { select() }
        if let y { hold(shifted(top), at: y) }
        scheduleOutlineUpdate()
        refreshFind()
    }

    /// Mirrors an applied edit into the document, registers its undo and redraws.
    private func adopt(_ result: EditResult, y: CGFloat?, selecting: Int = 0, registersUndo: Bool = true) {
        guard let content else { return }
        content.text.replaceCharacters(in: result.utf16Range, with: result.edit.replacement)
        if registersUndo, result.startsUndoStep {
            registerUndo()
            content.undoManager.setActionName(result.actionName.menuTitle)
        }
        head = result.caret
        anchor = head - selecting
        isEditing = true
        textView.isEditable = true
        render(activeUnit: document.activeUnit(at: head))
        select()
        textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        if options.typewriterMode {
            centerCaret(animated: false)
        } else {
            if let y, y >= 0, y <= clip.bounds.height { hold(head, at: y) }
            scrollCaretIntoView()
        }
        updateCurrentHeading()
        scheduleOutlineUpdate()
        redrawPreviewLater()
        refreshFind()
    }

    func registerUndo() {
        content?.undoManager.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated { editor.stepHistory(undoing: true) }
        }
    }

    private func stepHistory(undoing: Bool) {
        guard let content else { return }
        // Committing now would register a change in the middle of undoing one.
        textView.discardComposition()
        // Registered while undoing, this lands on the redo stack, and the other way round.
        content.undoManager.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated { editor.stepHistory(undoing: !undoing) }
        }
        let y = isEditing ? screenY(ofSource: head) : nil
        preview?.isDeferred = false
        guard let result = undoing ? session.undo() : session.redo() else { return }
        // Undoing a tick or a replacement made while reading stays in reading.
        if !isEditing, result.actionName == .replace || result.actionName == .toggleTask {
            content.text.replaceCharacters(in: result.utf16Range, with: result.edit.replacement)
            followWithoutCaret(result)
        } else {
            adopt(result, y: y, registersUndo: false)
        }
    }

    /// A formula or diagram redraws once typing pauses.
    private func redrawPreviewLater() {
        diagramRedraw?.cancel()
        guard preview != nil else { return }
        diagramRedraw = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, isEditing else { return }
            preview?.isDeferred = false
            rerenderKeepingPlace()
        }
    }

    // MARK: Outline

    func scheduleOutlineUpdate() {
        outlineUpdate?.cancel()
        outlineUpdate = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { self?.updateOutline() }
        }
    }

    private func updateOutline() {
        let outline = document.outline
        headingOffsets = outline.map(\.range.offset)
        headingIDs = outline.map(\.id)
        let source = document.source
        delegate?.pageEditor(self, didUpdateOutline: outline.map {
            OutlineItem(level: $0.level, title: $0.title, location: source.utf16Offset(utf8: $0.range.offset))
        })
        updateCurrentHeading(force: true)
    }

    /// The last heading at or above the caret, or above the top third of the page when reading.
    func updateCurrentHeading(force: Bool = false) {
        var index: Int?
        if !headingOffsets.isEmpty, page != nil {
            var low = 0, high = headingOffsets.count
            if isEditing {
                while low < high {
                    let mid = (low + high) / 2
                    if headingOffsets[mid] <= head { low = mid + 1 } else { high = mid }
                }
            } else {
                let y = clip.bounds.minY + visibleTopInset + (clip.bounds.height - visibleTopInset) / 3
                let x = textView.textContainerOrigin.x + (theme?.gutter ?? 0) + 1
                let at = textView.characterIndexForInsertion(at: NSPoint(x: x, y: y))
                while low < high {
                    let mid = (low + high) / 2
                    if let range = page?.blockRanges[headingIDs[mid]], range.location <= at {
                        low = mid + 1
                    } else {
                        high = mid
                    }
                }
            }
            index = low > 0 ? low - 1 : nil
        }
        guard force || index != currentHeading else { return }
        currentHeading = index
        delegate?.pageEditor(self, didChangeCurrentHeading: index)
    }

    @objc private func didScroll(_ notification: Notification) {
        if !isEditing { updateCurrentHeading() }
        layOutFindBar()
        if find.bar != nil { decorate() }
    }

    func scroll(toHeadingAt location: Int) {
        guard page != nil, let theme else { return }
        // 60 below the toolbar, where the first block of a page starts.
        jump(
            toSource: document.source.utf8Offset(utf16: location), to: visibleTopInset + theme.page.paddingTop,
            duration: theme.motion.outlineJump.duration, within: 2)
    }

    // MARK: Export

    /// Not while only the top of a large document is on the page.
    var canExport: Bool { page != nil && loading == nil }

    func export(_ format: PageExport, to url: URL) async throws -> [String] {
        // The whole text, even if asked for while the page still shows only its top.
        let asked = content?.text
        await waitUntilLoaded()
        // Another file may have taken the window while this one was loading.
        guard let content, content.text === asked else { throw CancellationError() }
        commitPendingText()
        return try await DocumentExport.export(
            format, text: content.text.string, folder: documentFolder, to: url, window: view.window)
    }

    func printOperation(with info: NSPrintInfo) -> NSPrintOperation? {
        guard canExport, let content else { return nil }
        commitPendingText()
        return DocumentExport.printOperation(
            text: content.text.string, folder: documentFolder, title: view.window?.title ?? "Untitled", info: info)
    }

    /// A short crossfade of the page, for changes of the whole page's colours.
    func fade(duration: TimeInterval?) {
        guard let duration, view.window?.isVisible == true,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { return }
        let transition = CATransition()
        transition.duration = duration
        textView.wantsLayer = true
        textView.layer?.add(transition, forKey: "fade")
    }
}
