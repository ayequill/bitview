import AppKit

/// Every text style in a theme's typography table.
public enum TextRole: Int, Sendable, CaseIterable {
    case body, strong, emphasis
    case heading1, heading2, heading3, heading4, heading5, heading6
    case list, quote, table, tableHeader, tableRaw
    case inlineCode, codeBlock, codeLabel, linkDestination, objectSource
    case placeholderTitle, placeholderDetail, alertLabel, footnote, frontMatter
    case mathInline, mathDisplay, diagram

    var isHeading: Bool { (Self.heading1.rawValue...Self.heading6.rawValue).contains(rawValue) }
}

/// One resolved text style: every font it can need is already made.
/// Unchecked because AppKit does not mark `NSFont` sendable, though fonts are immutable
/// and safe to share between threads.
public struct TextStyle: @unchecked Sendable, Equatable {
    /// The style as the tokens define it.
    public let font: NSFont
    /// Weight 400 and upright, for Markdown marks around this text.
    public let markFont: NSFont
    /// `**bold**` inside this style.
    public let boldFont: NSFont
    /// `*italic*` inside this style.
    public let italicFont: NSFont
    public let boldItalicFont: NSFont
    public let size: CGFloat
    /// CSS weight: 400, 500, 600 or 700.
    public let weight: Int
    public let lineHeight: CGFloat
    public let letterSpacing: CGFloat
    public let spaceBefore: CGFloat
    public let spaceAfter: CGFloat
    public let isItalic: Bool
    public let colorRole: ColorRole
    public let color: NSColor
}

/// Where a text style's glyphs come from.
enum FontSource: Sendable, Equatable {
    case system
    case mono
    /// A face list from the tokens' font table.
    case named(FontSpec)
    /// An installed family named by a custom theme.
    case family(String)

    func font(size: CGFloat, weight: Int, italic: Bool) -> NSFont {
        let systemWeight: NSFont.Weight = switch weight {
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        default: .bold
        }
        switch self {
        case .system:
            return Self.slanted(.systemFont(ofSize: size, weight: systemWeight), italic)
        case .mono:
            return Self.slanted(.monospacedSystemFont(ofSize: size, weight: systemWeight), italic)
        case .named(let spec):
            let bold = weight >= 600
            let name = switch (bold, italic) {
            case (false, false): spec.regular
            case (false, true): spec.italic
            case (true, false): spec.bold
            case (true, true): spec.boldItalic
            }
            return (name ?? spec.regular).flatMap { NSFont(name: $0, size: size) }
                ?? FontSource.system.font(size: size, weight: weight, italic: italic)
        case .family(let family):
            return Self.face(of: family, size: size, weight: systemWeight, italic: italic)
                ?? FontSource.system.font(size: size, weight: weight, italic: italic)
        }
    }

    static func isInstalled(_ family: String) -> Bool {
        !faces(of: family).isEmpty
    }

    private static func slanted(_ font: NSFont, _ italic: Bool) -> NSFont {
        guard italic else { return font }
        let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    private static func faces(of family: String) -> [NSFontDescriptor] {
        NSFontDescriptor(fontAttributes: [.family: family]).matchingFontDescriptors(withMandatoryKeys: [.family])
    }

    /// The face of `family` closest to the wanted weight and slant, at normal width.
    private static func face(of family: String, size: CGFloat, weight: NSFont.Weight, italic: Bool) -> NSFont? {
        func distance(_ face: NSFontDescriptor) -> CGFloat {
            let traits = face.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
            let faceWeight = traits?[.weight] as? CGFloat ?? 0
            var distance = abs(faceWeight - weight.rawValue)
            if face.symbolicTraits.contains(.italic) != italic { distance += 10 }
            if !face.symbolicTraits.isDisjoint(with: [.condensed, .expanded]) { distance += 5 }
            return distance
        }
        let best = faces(of: family).min {
            let a = distance($0), b = distance($1)
            // Name breaks ties so the same face is chosen every time.
            return a == b ? ($0.postscriptName ?? "") < ($1.postscriptName ?? "") : a < b
        }
        return best.flatMap { NSFont(descriptor: $0, size: size) }
    }
}

extension NSFont {
    /// The same font with figures of equal width, for numbered lists.
    var withTabularFigures: NSFont {
        let descriptor = fontDescriptor.addingAttributes([
            .featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
            ]]
        ])
        return NSFont(descriptor: descriptor, size: pointSize) ?? self
    }
}
