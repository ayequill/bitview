import AppKit
import MDViewerKit

/// The message about the open file, shown in the bar over the page.
struct BarContent {
    struct Button {
        let title: String
        let action: @MainActor () -> Void
    }

    let symbol: String
    let message: String
    let buttons: [Button]
}

/// The middle pane: the editor's page, the bar that slides over it, and the empty page of a
/// window that has a folder but no file.
final class PageViewController: NSViewController {
    let editor: any PageEditor
    private(set) var bar: FileBar?
    /// The window's theme changes with light, dark and Increase Contrast.
    var appearanceDidChange: (() -> Void)?

    private let barSlot = NSView()
    private let emptyLabel = NSTextField(labelWithString: "Choose a file in the sidebar")
    private var emptyLeading: NSLayoutConstraint?
    private var emptyTop: NSLayoutConstraint?
    private var theme: ResolvedTheme?

    init(editor: any PageEditor) {
        self.editor = editor
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        let root = AppearanceView(frame: NSRect(x: 0, y: 0, width: 860, height: 920))
        root.onChange = { [weak self] in self?.appearanceDidChange?() }
        view = root

        addChild(editor)
        editor.view.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        barSlot.translatesAutoresizingMaskIntoConstraints = false
        barSlot.clipsToBounds = true
        barSlot.isHidden = true
        for subview in [editor.view, emptyLabel, barSlot] {
            root.addSubview(subview)
        }

        let leading = emptyLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor)
        let top = emptyLabel.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 60)
        emptyLeading = leading
        emptyTop = top
        NSLayoutConstraint.activate([
            editor.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            editor.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            editor.view.topAnchor.constraint(equalTo: root.topAnchor),
            editor.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            barSlot.leadingAnchor.constraint(equalTo: root.safeAreaLayoutGuide.leadingAnchor),
            barSlot.trailingAnchor.constraint(equalTo: root.safeAreaLayoutGuide.trailingAnchor),
            barSlot.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            barSlot.heightAnchor.constraint(equalToConstant: DesignTokens.shared.window.bar.height),
            leading, top,
        ])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layOutEmptyLabel()
    }

    /// The first line of the column.
    private func layOutEmptyLabel() {
        guard let theme else { return }
        let width = view.bounds.width
        let side = max(theme.page.gutterMin, ((width - theme.columnWidth) / 2).rounded(.down))
        emptyLeading?.constant = min(side, width / 3) - 2
        emptyTop?.constant = theme.page.paddingTop
    }

    func apply(_ theme: ResolvedTheme) {
        if let old = self.theme, old != theme, view.window?.isVisible == true,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.duration = theme.motion.themeChange.duration ?? 0
            fade.timingFunction = theme.motion.out.timingFunction
            view.layer?.add(fade, forKey: "theme")
        }
        self.theme = theme
        editor.apply(theme)
        emptyLabel.font = theme[TextRole.body].font
        emptyLabel.textColor = theme[ColorRole.textFaint]
        view.wantsLayer = true
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = theme[ColorRole.page].cgColor
        }
        bar?.layer?.backgroundColor = theme[ColorRole.page].cgColor
        layOutEmptyLabel()
    }

    func showsEmptyPage(_ empty: Bool) {
        _ = view
        emptyLabel.isHidden = !empty
        editor.view.isHidden = empty
    }

    // MARK: Bar

    /// Shows, replaces or removes the file message. Only one bar is on screen at a time.
    func showBar(_ content: BarContent?) {
        _ = view
        guard content?.message != bar?.message else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let motion = DesignTokens.shared.motion.bar
        let height = DesignTokens.shared.window.bar.height

        if let old = bar {
            bar = nil
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduceMotion ? motion.reduced ?? 0 : motion.exit ?? 0
                context.timingFunction = motion.curve?.timingFunction
                old.animator().alphaValue = 0
                if !reduceMotion { old.animator().setFrameOrigin(NSPoint(x: 0, y: height)) }
            } completionHandler: {
                MainActor.assumeIsolated {
                    old.removeFromSuperview()
                    if self.bar == nil { self.barSlot.isHidden = true }
                }
            }
        }
        guard let content else {
            editor.topInset = 0
            return
        }

        // A file message comes before Find.
        editor.perform(find: .hideFindInterface)
        let new = FileBar(content)
        new.wantsLayer = true
        new.layer?.backgroundColor = theme?[ColorRole.page].cgColor
        barSlot.isHidden = false
        barSlot.layoutSubtreeIfNeeded()
        new.frame = NSRect(x: 0, y: reduceMotion ? 0 : height, width: barSlot.bounds.width, height: height)
        new.autoresizingMask = [.width]
        new.alphaValue = 0
        barSlot.addSubview(new)
        bar = new
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? motion.reduced ?? 0 : motion.duration ?? 0
            context.timingFunction = motion.curve?.timingFunction
            new.animator().alphaValue = 1
            new.animator().setFrameOrigin(.zero)
        }
        editor.topInset = height
        NSAccessibility.post(element: view.window ?? view, notification: .announcementRequested, userInfo: [
            .announcement: content.message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
}

/// Reports changes of the effective appearance.
private final class AppearanceView: NSView {
    var onChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onChange?()
    }
}

/// Icon, one sentence, buttons on the right. It never takes keyboard focus by itself.
final class FileBar: NSView {
    let message: String
    private(set) var buttons: [NSButton] = []
    private let actions: [@MainActor () -> Void]

    init(_ content: BarContent) {
        message = content.message
        actions = content.buttons.map(\.action)
        let metrics = DesignTokens.shared.window.bar
        super.init(frame: .zero)

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: content.symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: metrics.textSize + 1, weight: .regular)
        icon.contentTintColor = .labelColor
        let label = NSTextField(labelWithString: content.message)
        label.font = .systemFont(ofSize: metrics.textSize)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = content.message
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        buttons = content.buttons.enumerated().map { index, button in
            let control = NSButton(title: button.title, target: self, action: #selector(press(_:)))
            control.tag = index
            control.controlSize = .large
            return control
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [icon, label, spacer] + buttons)
        row.spacing = metrics.itemGap
        row.edgeInsets = NSEdgeInsets(top: 0, left: metrics.paddingX, bottom: 0, right: metrics.paddingX)
        row.translatesAutoresizingMaskIntoConstraints = false
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        addSubview(separator)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(content.message)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    @objc private func press(_ sender: NSButton) {
        actions[sender.tag]()
    }
}
