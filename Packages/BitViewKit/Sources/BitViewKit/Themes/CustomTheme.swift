import Foundation

/// Why a theme file cannot be used.
public struct ThemeError: Error, LocalizedError, Sendable, Equatable {
    public let fileName: String
    /// Short, for after the theme's name in a menu: `light.text is missing`.
    public let reason: String

    public init(fileName: String, reason: String) {
        self.fileName = fileName
        self.reason = reason
    }

    public var errorDescription: String? { "\(fileName): \(reason)" }
}

extension Theme {
    /// Reads a `.mdtheme` file.
    public init(contentsOf url: URL) throws(ThemeError) {
        let fileName = url.lastPathComponent
        let data: Data
        do {
            // Theme files are a few hundred bytes; do not pull something huge into memory.
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 1_000_000 else { throw ThemeError(fileName: fileName, reason: "the file is too large") }
            data = try Data(contentsOf: url)
        } catch let error as ThemeError {
            throw error
        } catch {
            throw ThemeError(fileName: fileName, reason: "the file can’t be read")
        }
        try self.init(data: data, fileName: fileName)
    }

    /// Reads the content of a `.mdtheme` file: JSON5 as described in the design spec, section 7.
    public init(data: Data, fileName: String) throws(ThemeError) {
        func fail(_ reason: String) -> ThemeError { ThemeError(fileName: fileName, reason: reason) }

        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.json5Allowed, .fragmentsAllowed])
        } catch {
            let detail = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? ""
            if let line = detail.firstMatch(of: /line (\d+)/)?.1 {
                throw fail("line \(line) can’t be read")
            }
            throw fail(data.isEmpty ? "the file is empty" : "the file can’t be read")
        }
        guard let root = object as? [String: Any] else { throw fail("the file is not a theme") }

        func string(_ key: String) throws(ThemeError) -> String? {
            guard let value = root[key] else { return nil }
            guard let string = value as? String, !string.isEmpty else { throw fail("\(key) is not text") }
            return string
        }
        guard let name = try string("name") else { throw fail("name is missing") }

        var warnings: [String] = []

        /// The colours written under `light` or `dark`; unknown names are reported and skipped.
        func colors(_ appearance: Appearance) throws(ThemeError) -> [ColorRole: RGB]? {
            guard let value = root[appearance.rawValue] else { return nil }
            guard let entries = value as? [String: Any] else { throw fail("\(appearance) is not a list of colours") }
            var colors: [ColorRole: RGB] = [:]
            var accent: RGB?
            // Sorted so the same file always reports the same problem.
            for key in entries.keys.sorted() {
                let role = ColorRole(name: key)
                guard role != nil || key == "accent" else {
                    warnings.append("\(appearance).\(key) is not a colour role")
                    continue
                }
                guard let text = entries[key] as? String, let rgb = RGB(hex: text) else {
                    throw fail("“\(entries[key] ?? "")” is not a colour")
                }
                if let role { colors[role] = rgb } else { accent = rgb }
            }
            accentColors[appearance] = accent
            return colors
        }
        var accentColors: [Appearance: RGB] = [:]

        guard let light = try colors(.light) else { throw fail("light is missing") }
        guard let page = light[.page] else { throw fail("light.page is missing") }
        guard let text = light[.text] else { throw fail("light.text is missing") }
        guard let accent = accentColors[.light] else { throw fail("light.accent is missing") }
        let dark = try colors(.dark) ?? [:]

        let lightBase = Derivation.Base(page: page, text: text, accent: accent)
        let darkBase = Derivation.Base(
            page: dark[.page] ?? text.mixed(with: .black, 0.15),
            text: dark[.text] ?? page.mixed(with: .black, 0.12),
            accent: accentColors[.dark] ?? accent.mixed(with: .white, 0.45))

        let tokens = DesignTokens.shared
        let limits = tokens.customTheme.typography
        guard let base = Theme.builtIn.first(where: { $0.id == limits.base }) else { throw fail("no base theme") }

        var columnWidth = base.columnWidth
        if let value = root["columnWidth"] {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite
            else { throw fail("columnWidth is not a number") }
            columnWidth = min(max(number.doubleValue, limits.columnWidthMin), limits.columnWidthMax)
            if columnWidth != number.doubleValue {
                warnings.append("columnWidth must be \(Int(limits.columnWidthMin)) to \(Int(limits.columnWidthMax))")
            }
        }

        func family(_ key: String) throws(ThemeError) -> String? {
            guard let family = try string(key) else { return nil }
            guard FontSource.isInstalled(family) else {
                warnings.append("font “\(family)” is not installed")
                return nil
            }
            return family
        }
        let font = try family("font")
        let codeFont = try family("codeFont")

        var typography = base.typography
        var sources = base.sources
        // Small interface-like labels stay in the system font, as in Galley and Pad.
        let interface: Set<TextRole> = [.codeLabel, .placeholderTitle, .placeholderDetail, .diagram]
        let bodyLineHeight = base.typography[TextRole.body.rawValue].lineHeight
        // A font that is missing falls back to the system font, at Board's own line height.
        for role in TextRole.allCases {
            let index = role.rawValue
            switch sources[index] {
            case .system where !interface.contains(role):
                guard let font else { continue }
                sources[index] = .family(font)
                if typography[index].lineHeight == bodyLineHeight {
                    typography[index].lineHeight = limits.namedFontBodyLineHeight
                }
            case .mono:
                if let codeFont { sources[index] = .family(codeFont) }
            default:
                break
            }
        }

        let derivation = Derivation(rules: tokens.customTheme.derivation)
        func palette(_ appearance: Appearance, textFloor: Double) -> Palette {
            derivation.palette(
                appearance == .light ? lightBase : darkBase,
                overrides: appearance == .light ? light : dark,
                board: base.palette(appearance),
                textFloor: textFloor)
        }

        self.init(
            id: fileName, name: name, warnings: warnings, columnWidth: columnWidth,
            typography: typography, sources: sources,
            palettes: Palettes(
                light: palette(.light, textFloor: 4.5), dark: palette(.dark, textFloor: 4.5),
                lightHighContrast: palette(.light, textFloor: 7), darkHighContrast: palette(.dark, textFloor: 7)))
    }
}

/// `customTheme.derivation`: the other colours from page, text and accent, then the contrast floors.
struct Derivation {
    struct Base {
        let page, text, accent: RGB
    }

    let rules: CustomThemeTokens.Derivation

    /// Under Increase Contrast the built-in themes also raise their hairlines to 3:1.
    private static let highContrastLines: [ColorRole] = [
        .rule, .tableHeaderRule, .tableRowRule, .quoteRule, .placeholderBorder, .diagramGroupStroke,
    ]

    func palette(_ base: Base, overrides: [ColorRole: RGB], board: Palette, textFloor: Double) -> Palette {
        var resolved: [ColorRole: RGB] = overrides
        resolved[.page] = overrides[.page] ?? base.page
        resolved[.text] = overrides[.text] ?? base.text

        func value(_ name: String) -> RGB {
            if name == "accent" { return base.accent }
            guard let role = ColorRole(name: name) else { return base.text }
            return color(role)
        }
        func color(_ role: ColorRole) -> RGB {
            if let known = resolved[role] { return known }
            let result = switch rules.recipes[role] {
            case .copy(let source): value(source)
            case .mix(let a, let b, let t): value(a).mixed(with: value(b), t)
            // Not derived: Board's colour in the same appearance.
            case nil: board.rgb(role)
            }
            resolved[role] = result
            return result
        }
        var values = ColorRole.allCases.map(color)
        applyFloors(&values, textFloor: textFloor)
        return Palette(values)
    }

    private func applyFloors(_ values: inout [RGB], textFloor: Double) {
        let pageIndex = ColorRole.page.rawValue
        let textIndex = ColorRole.text.rawValue
        let page = values[pageIndex]
        values[ColorRole.findCurrentText.rawValue] = page
        values[ColorRole.checkboxTick.rawValue] = page

        // 1. Text on page.
        if values[textIndex].contrast(with: page) < textFloor {
            values[textIndex] = RGB.black.contrast(with: page) >= RGB.white.contrast(with: page) ? .black : .white
        }
        let text = values[textIndex]

        /// Moves a colour towards `target` in steps of 0.02 until `passes`, or all the way.
        func adjust(_ role: ColorRole, towards target: RGB, until passes: (RGB) -> Bool) {
            let original = values[role.rawValue]
            var step = 1
            while !passes(values[role.rawValue]), step <= 50 {
                values[role.rawValue] = original.mixed(with: target, Double(step) * 0.02)
                step += 1
            }
        }

        // 2. Backgrounds behind text. The diff backgrounds are not in the list, but a file can set
        // them or the page, and text must stay readable on them too.
        for role in rules.adjustableBackgrounds + [.diffAddedBackground, .diffRemovedBackground] {
            adjust(role, towards: page) { text.contrast(with: $0) >= textFloor }
        }

        // 3. Every other foreground, against all the backgrounds it is paired with.
        let fixed: Set<ColorRole> = [.text, .findCurrent, .findCurrentText, .checkboxTick]
        var needs: [ColorRole: [(background: ColorRole, ratio: Double)]] = [:]
        for pair in rules.floors where !fixed.contains(pair.foreground) {
            needs[pair.foreground, default: []].append((pair.background, pair.ratio >= 4.5 ? textFloor : pair.ratio))
        }
        if textFloor > 4.5 {
            for role in Self.highContrastLines { needs[role, default: []].append((.page, 3)) }
        }
        for role in ColorRole.allCases {
            guard let pairs = needs[role] else { continue }
            adjust(role, towards: text) { color in
                pairs.allSatisfy { color.contrast(with: values[$0.background.rawValue]) >= $0.ratio }
            }
        }

        // 4. The page colour written on the current find hit.
        adjust(.findCurrent, towards: text) { page.contrast(with: $0) >= textFloor }
    }
}
