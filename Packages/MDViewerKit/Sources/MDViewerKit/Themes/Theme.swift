import AppKit

public enum Appearance: String, Sendable, CaseIterable, Decodable {
    case light, dark

    /// Light or dark, as `appearance` draws.
    public init(_ appearance: NSAppearance) {
        self = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }
}

/// The user's choice in Settings.
public enum AppearanceChoice: String, Sendable, CaseIterable {
    case system, light, dark

    public func appearance(system: Appearance) -> Appearance {
        switch self {
        case .system: system
        case .light: .light
        case .dark: .dark
        }
    }
}

/// A theme before appearance and text size are chosen.
public struct Theme: Sendable, Equatable, Identifiable {
    /// The tokens id for a built-in theme, the file name for a custom one.
    public let id: String
    public let name: String
    public let isBuiltIn: Bool
    /// Things in a custom theme file that were ignored or replaced, without stopping the theme working.
    public let warnings: [String]
    /// Column width at the default text size.
    public private(set) var columnWidth: CGFloat
    /// Room beside the column at the default text size, when not `page.gutterMin`.
    private(set) var gutter: CGFloat?

    /// One entry per `TextRole`, at the default text size.
    let typography: [TextStyleTokens]
    let sources: [FontSource]
    private(set) var palettes: Palettes

    struct Palettes: Sendable, Equatable {
        var light, dark, lightHighContrast, darkHighContrast: Palette
    }

    public func palette(_ appearance: Appearance, increasedContrast: Bool = false) -> Palette {
        switch (appearance, increasedContrast) {
        case (.light, false): palettes.light
        case (.dark, false): palettes.dark
        case (.light, true): palettes.lightHighContrast
        case (.dark, true): palettes.darkHighContrast
        }
    }

    /// The same theme for output that is not the window: the PDF's colours and
    /// column, Quick Look's margins. A replaced role takes a fixed colour or
    /// another role's.
    public func adjusted(
        colors overrides: [ColorRole: PDFTokens.ColorReference] = [:],
        columnWidth: CGFloat? = nil,
        gutter: CGFloat? = nil
    ) -> Theme {
        var theme = self
        theme.columnWidth = columnWidth ?? self.columnWidth
        theme.gutter = gutter ?? self.gutter
        guard !overrides.isEmpty else { return theme }
        func replaced(_ palette: Palette) -> Palette {
            Palette(ColorRole.allCases.map { role in
                switch overrides[role] {
                case .value(let rgb): rgb
                case .role(let other): palette.rgb(other)
                case nil: palette.rgb(role)
                }
            })
        }
        theme.palettes = Palettes(
            light: replaced(palettes.light), dark: replaced(palettes.dark),
            lightHighContrast: replaced(palettes.lightHighContrast),
            darkHighContrast: replaced(palettes.darkHighContrast))
        return theme
    }

    /// Makes every font and size for one appearance and text size. Keep the result;
    /// do not call this per keystroke.
    public func resolved(
        appearance: Appearance,
        textSize: Int = DesignTokens.shared.textSize.default,
        increasedContrast: Bool = false
    ) -> ResolvedTheme {
        ResolvedTheme(self, appearance, DesignTokens.shared.textSize.nearest(textSize), increasedContrast)
    }

    // MARK: Built-in themes

    public static let builtIn: [Theme] = DesignTokens.shared.themes.map(Theme.init(tokens:))

    /// The default theme, Board.
    public static let standard: Theme = builtIn.first { $0.id == DesignTokens.shared.defaultTheme } ?? builtIn[0]

    private init(tokens: ThemeTokens) {
        let fonts = DesignTokens.shared.fonts
        let typography = TextRole.allCases.map { role in
            // A missing style or colour is a broken bundle, not a user error.
            guard let style = tokens.typography["\(role)"] else { fatalError("tokens.json: \(tokens.id) has no \(role)") }
            return style
        }
        func palette(_ appearance: Appearance, highContrast: Bool) -> Palette {
            guard let set = tokens.appearances[appearance.rawValue] else {
                fatalError("tokens.json: \(tokens.id) has no \(appearance) appearance")
            }
            return Palette(ColorRole.allCases.map { role in
                let name = "\(role)"
                let hex = (highContrast ? set.increaseContrast[name] : nil) ?? set.colors[name]
                guard let rgb = hex.flatMap(RGB.init(hex:)) else {
                    fatalError("tokens.json: \(tokens.id) has no \(appearance) \(name)")
                }
                return rgb
            })
        }
        id = tokens.id
        name = tokens.name
        isBuiltIn = tokens.builtIn
        warnings = []
        columnWidth = tokens.columnWidth
        self.typography = typography
        sources = typography.map { style in
            switch style.font {
            case "system": .system
            case "mono": .mono
            case "charter": .named(fonts.charter)
            case "avenirNext": .named(fonts.avenirNext)
            case "math": .named(fonts.math)
            default: fatalError("tokens.json: unknown font \(style.font)")
            }
        }
        palettes = Palettes(
            light: palette(.light, highContrast: false), dark: palette(.dark, highContrast: false),
            lightHighContrast: palette(.light, highContrast: true), darkHighContrast: palette(.dark, highContrast: true))
    }

    init(
        id: String, name: String, warnings: [String], columnWidth: CGFloat,
        typography: [TextStyleTokens], sources: [FontSource], palettes: Palettes
    ) {
        self.id = id
        self.name = name
        isBuiltIn = false
        self.warnings = warnings
        self.columnWidth = columnWidth
        self.typography = typography
        self.sources = sources
        self.palettes = palettes
    }
}
