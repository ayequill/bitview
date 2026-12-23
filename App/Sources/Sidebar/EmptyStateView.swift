import AppKit

/// A sidebar with nothing to list: title, one sentence and at most one button.
final class EmptyStateView: NSView {
    private(set) var title = ""
    private(set) var text = ""
    private(set) var button: NSButton?
    private let stack = NSStackView()

    init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show(title: String, text: String, button: (title: String, target: AnyObject, action: Selector)? = nil) {
        self.title = title
        self.text = text
        stack.views.forEach { $0.removeFromSuperview() }

        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        let body = NSTextField(wrappingLabelWithString: text)
        body.font = .systemFont(ofSize: 13)
        body.textColor = .secondaryLabelColor
        for label in [heading, body] {
            label.alignment = .center
            label.isSelectable = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            stack.addArrangedSubview(label)
        }
        self.button = button.map {
            let control = NSButton(title: $0.title, target: $0.target, action: $0.action)
            control.controlSize = .large
            stack.addArrangedSubview(control)
            stack.setCustomSpacing(12, after: body)
            return control
        }
    }
}
