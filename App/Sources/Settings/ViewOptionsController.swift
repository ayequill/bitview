import AppKit
import MDViewerKit

/// The View options popover: theme samples, text size, focus and typewriter.
final class ViewOptionsController: NSViewController {
    private static var metrics: WindowTokens.Popover { DesignTokens.shared.window.popover }

    private let grid = NSStackView()
    private let gridScroll = NSScrollView()
    private var gridHeight: NSLayoutConstraint?
    private let sizeControl = NSSegmentedControl()
    private let focusSwitch = NSSwitch()
    private let typewriterSwitch = NSSwitch()
    private(set) var swatches: [ThemeSwatch] = []

    override func loadView() {
        let metrics = Self.metrics

        let themeTitle = NSTextField(labelWithString: "Theme")
        themeTitle.font = .systemFont(ofSize: 13, weight: .semibold)

        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = metrics.themeSwatchGap - ThemeSwatch.ringOutset
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.setAccessibilityElement(true)
        grid.setAccessibilityRole(.radioGroup)
        grid.setAccessibilityLabel("Theme")
        let clip = FlippedClipView()
        clip.drawsBackground = false
        gridScroll.contentView = clip
        gridScroll.documentView = grid
        gridScroll.drawsBackground = false
        gridScroll.hasVerticalScroller = true
        gridScroll.autohidesScrollers = true

        sizeControl.segmentCount = 3
        sizeControl.trackingMode = .momentary
        sizeControl.controlSize = .large
        for (segment, label) in ["−", "", "+"].enumerated() {
            sizeControl.setLabel(label, forSegment: segment)
            sizeControl.setWidth(segment == 1 ? 40 : 34, forSegment: segment)
        }
        sizeControl.setToolTip("Smaller", forSegment: 0)
        sizeControl.setToolTip("Larger", forSegment: 2)
        sizeControl.target = self
        sizeControl.action = #selector(changeSize(_:))
        sizeControl.setAccessibilityLabel("Text Size")

        focusSwitch.target = self
        focusSwitch.action = #selector(toggleFocus(_:))
        focusSwitch.setAccessibilityLabel("Focus Mode")
        typewriterSwitch.target = self
        typewriterSwitch.action = #selector(toggleTypewriter(_:))
        typewriterSwitch.setAccessibilityLabel("Typewriter Mode")

        let separator = NSBox()
        separator.boxType = .separator

        let size = Self.row("Text Size", trailing: [sizeControl])
        let focus = Self.row("Focus Mode", trailing: [Self.shortcut("⇧⌘F"), focusSwitch])
        let typewriter = Self.row("Typewriter Mode", trailing: [Self.shortcut("⌥⇧⌘F"), typewriterSwitch])

        let stack = NSStackView(views: [themeTitle, gridScroll, size, separator, focus, typewriter])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = metrics.sectionGap
        stack.setCustomSpacing(metrics.sectionGap / 2 - ThemeSwatch.ringOutset / 2, after: themeTitle)
        stack.setCustomSpacing(metrics.sectionGap / 2, after: focus)
        stack.edgeInsets = NSEdgeInsets(
            top: metrics.padding, left: metrics.padding, bottom: metrics.padding, right: metrics.padding)
        stack.translatesAutoresizingMaskIntoConstraints = false

        view = NSView()
        view.addSubview(stack)
        let inner = metrics.width - 2 * metrics.padding
        let height = gridScroll.heightAnchor.constraint(equalToConstant: 0)
        gridHeight = height
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            view.widthAnchor.constraint(equalToConstant: metrics.width),
            gridScroll.widthAnchor.constraint(equalToConstant: inner),
            height,
            grid.topAnchor.constraint(equalTo: clip.topAnchor),
            grid.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            grid.widthAnchor.constraint(equalToConstant: inner),
            size.widthAnchor.constraint(equalToConstant: inner),
            separator.widthAnchor.constraint(equalToConstant: inner),
            focus.widthAnchor.constraint(equalToConstant: inner),
            typewriter.widthAnchor.constraint(equalToConstant: inner),
        ])

        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(rebuildSamples), name: ThemeStore.didChangeNotification, object: Preferences.themes)
        center.addObserver(self, selector: #selector(refresh), name: Preferences.didChangeNotification, object: nil)
        rebuildSamples()
    }

    private static func row(_ title: String, trailing: [NSView]) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [label, spacer] + trailing)
        row.spacing = 12
        return row
    }

    private static func shortcut(_ keys: String) -> NSTextField {
        let label = NSTextField(labelWithString: keys)
        label.font = .systemFont(ofSize: 13)
        label.textColor = .secondaryLabelColor
        return label
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        // Samples follow light and dark.
        rebuildSamples()
    }

    @objc private func rebuildSamples() {
        let store = Preferences.themes
        let appearance = store.resolved(for: view.effectiveAppearance).appearance
        let focused = swatches.firstIndex { view.window?.firstResponder === $0 }
        grid.views.forEach { $0.removeFromSuperview() }
        swatches = store.entries.map { entry in
            let swatch = ThemeSwatch(entry, appearance: appearance)
            swatch.target = self
            swatch.action = #selector(choose(_:))
            swatch.onMove = { [weak self, weak swatch] offset in
                guard let self, let swatch, let index = swatches.firstIndex(of: swatch),
                      swatches.indices.contains(index + offset)
                else { return }
                view.window?.makeFirstResponder(swatches[index + offset])
                swatches[index + offset].scrollToVisible(swatches[index + offset].bounds)
            }
            return swatch
        }
        var rowHeight: CGFloat = 0
        for start in stride(from: 0, to: swatches.count, by: 2) {
            let cells = swatches[start..<min(start + 2, swatches.count)].map(Self.cell)
            let row = NSStackView(views: cells)
            row.alignment = .top
            row.spacing = Self.metrics.themeSwatchGap - ThemeSwatch.ringOutset
            grid.addArrangedSubview(row)
            rowHeight = max(rowHeight, row.fittingSize.height)
        }
        // Three rows show; more scroll.
        let rows = CGFloat(min(3, (swatches.count + 1) / 2))
        gridHeight?.constant = rows * rowHeight + max(0, rows - 1) * grid.spacing
        if let focused, swatches.indices.contains(focused) {
            view.window?.makeFirstResponder(swatches[focused])
        }
        refresh()
        preferredContentSize = view.fittingSize
    }

    private static func cell(_ swatch: ThemeSwatch) -> NSView {
        let name = NSTextField(labelWithString: swatch.entry.name)
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingTail
        name.toolTip = swatch.entry.menuTitle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let cell = NSStackView(views: [swatch, name])
        cell.orientation = .vertical
        cell.spacing = 4
        cell.widthAnchor.constraint(equalTo: swatch.widthAnchor).isActive = true
        return cell
    }

    @objc private func refresh() {
        let store = Preferences.themes
        for swatch in swatches {
            swatch.isSelected = swatch.entry.id == store.selectedThemeID
        }
        sizeControl.setLabel("\(store.textSize)", forSegment: 1)
        let steps = DesignTokens.shared.textSize.steps
        sizeControl.setEnabled(store.textSize != steps.first, forSegment: 0)
        sizeControl.setEnabled(store.textSize != steps.last, forSegment: 2)
        focusSwitch.state = Preferences.focusMode ? .on : .off
        typewriterSwitch.state = Preferences.typewriterMode ? .on : .off
    }

    @objc private func choose(_ sender: ThemeSwatch) {
        Preferences.themes.selectTheme(sender.entry.id)
        refresh()
    }

    @objc private func changeSize(_ sender: NSSegmentedControl) {
        let tokens = DesignTokens.shared.textSize
        let store = Preferences.themes
        switch sender.selectedSegment {
        case 0: store.textSize = tokens.smaller(than: store.textSize)
        case 2: store.textSize = tokens.larger(than: store.textSize)
        default: break
        }
        refresh()
    }

    @objc private func toggleFocus(_ sender: NSSwitch) {
        Preferences.focusMode = sender.state == .on
        ModeAnnouncement.post("Focus Mode", on: Preferences.focusMode)
    }

    @objc private func toggleTypewriter(_ sender: NSSwitch) {
        Preferences.typewriterMode = sender.state == .on
        ModeAnnouncement.post("Typewriter Mode", on: Preferences.typewriterMode)
    }
}

/// Tells VoiceOver that a mode changed.
@MainActor
enum ModeAnnouncement {
    static func post(_ mode: String, on: Bool) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "\(mode) \(on ? "on" : "off")",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

private final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

/// A theme drawn in its own font and colours, behaving as a radio button.
final class ThemeSwatch: NSControl {
    /// Room around the sample for the selection ring and its gap.
    static let ringOutset: CGFloat = 8

    let entry: ThemeEntry
    var isSelected = false {
        didSet { needsDisplay = true }
    }
    var onMove: ((Int) -> Void)?
    private let theme: ResolvedTheme?

    init(_ entry: ThemeEntry, appearance: Appearance) {
        self.entry = entry
        theme = entry.theme?.resolved(appearance: appearance)
        super.init(frame: .zero)
        isEnabled = entry.isEnabled
        toolTip = entry.menuTitle
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(entry.menuTitle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var intrinsicContentSize: NSSize {
        let metrics = DesignTokens.shared.window.popover
        return NSSize(
            width: metrics.themeSwatchWidth + Self.ringOutset,
            height: metrics.themeSwatchHeight + Self.ringOutset)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled }

    private var sample: NSRect {
        bounds.insetBy(dx: Self.ringOutset / 2, dy: Self.ringOutset / 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        let metrics = DesignTokens.shared.window.popover
        let sample = sample
        let radius = metrics.themeSwatchRadius
        let shape = NSBezierPath(roundedRect: sample, xRadius: radius, yRadius: radius)
        if let theme {
            theme[ColorRole.page].setFill()
            shape.fill()
            NSColor.separatorColor.setStroke()
            shape.stroke()
            drawText(theme, in: sample.insetBy(dx: 12, dy: 9))
        }
        if isSelected {
            let offset = metrics.selectedRingGap + metrics.selectedRingWidth / 2 - 1
            let ring = NSBezierPath(
                roundedRect: sample.insetBy(dx: -offset, dy: -offset),
                xRadius: radius + offset, yRadius: radius + offset)
            ring.lineWidth = metrics.selectedRingWidth
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
    }

    private func drawText(_ theme: ResolvedTheme, in rect: NSRect) {
        let heading = theme[TextRole.heading3].font.withSize(15)
        let body = theme[TextRole.body].font.withSize(12)
        let title = NSMutableAttributedString(string: "# Heading", attributes: [
            .font: heading, .foregroundColor: theme[ColorRole.heading],
        ])
        title.addAttribute(.foregroundColor, value: theme[ColorRole.mark], range: NSRange(location: 0, length: 1))
        title.draw(at: rect.origin)

        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 16
        paragraph.maximumLineHeight = 16
        let text = NSMutableAttributedString(string: "Text and a link with code", attributes: [
            .font: body, .foregroundColor: theme[ColorRole.text], .paragraphStyle: paragraph,
        ])
        text.addAttributes([
            .foregroundColor: theme[ColorRole.link],
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: theme[ColorRole.linkUnderline],
        ], range: (text.string as NSString).range(of: "link"))
        text.draw(with: NSRect(x: rect.minX, y: rect.minY + 24, width: rect.width, height: 34),
                  options: .usesLineFragmentOrigin)
    }

    override var focusRingMaskBounds: NSRect { sample }

    override func drawFocusRingMask() {
        let radius = DesignTokens.shared.window.popover.themeSwatchRadius
        NSBezierPath(roundedRect: sample, xRadius: radius, yRadius: radius).fill()
    }

    override func mouseDown(with event: NSEvent) {
        if isEnabled { sendAction(action, to: target) }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onMove?(-1)
        case 124: onMove?(1)
        case 126: onMove?(-2)
        case 125: onMove?(2)
        case 49: if isEnabled { sendAction(action, to: target) }
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        isEnabled && sendAction(action, to: target)
    }

    override func accessibilityValue() -> Any? {
        NSNumber(value: isSelected)
    }
}
