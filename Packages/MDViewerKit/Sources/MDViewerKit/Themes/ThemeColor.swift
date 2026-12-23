import AppKit

/// An opaque sRGB colour as written in the tokens and theme files.
public struct RGB: Sendable, Hashable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads `#RRGGBB` and nothing else.
    public init?(hex: String) {
        let bytes = hex.utf8
        guard bytes.count == 7, bytes.first == UInt8(ascii: "#"),
              bytes.dropFirst().allSatisfy({ Character(UnicodeScalar($0)).isHexDigit }),
              let value = UInt32(hex.dropFirst(), radix: 16)
        else { return nil }
        self.init(red: UInt8(value >> 16), green: UInt8(value >> 8 & 0xFF), blue: UInt8(value & 0xFF))
    }

    public static let black = RGB(red: 0, green: 0, blue: 0)
    public static let white = RGB(red: 255, green: 255, blue: 255)

    public var hex: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    /// WCAG 2.2 relative luminance.
    public var luminance: Double {
        func linear(_ channel: UInt8) -> Double {
            let c = Double(channel) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, from 1 to 21.
    public func contrast(with other: RGB) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Linear per channel in sRGB: `a + (b - a) * t`, rounded to 8 bits.
    func mixed(with other: RGB, _ t: Double) -> RGB {
        func channel(_ a: UInt8, _ b: UInt8) -> UInt8 {
            UInt8((Double(a) + (Double(b) - Double(a)) * t).rounded())
        }
        return RGB(red: channel(red, other.red), green: channel(green, other.green), blue: channel(blue, other.blue))
    }
}

/// Every colour role in the tokens file.
public enum ColorRole: Int, Sendable, CaseIterable, Decodable {
    case page, text, heading, textSecondary, textFaint, link, linkUnderline, mark, caret, focusRing
    case selection, selectionInactive, findMatch, findCurrent, findCurrentText
    case codeBackground, codeActiveBorder, inlineCodeBackground
    case rule, tableHeaderRule, tableRowRule, quoteRule, quoteText
    case checkboxBorder, checkboxFill, checkboxTick
    case placeholderBackground, placeholderBorder, placeholderText
    case focusDim, danger
    case alertNote, alertTip, alertImportant, alertWarning, alertCaution
    case diagramNodeFill, diagramNodeStroke, diagramText, diagramEdge
    case diagramGroupFill, diagramGroupStroke, diagramAccentFill
    case syntaxPlain, syntaxKeyword, syntaxString, syntaxNumber, syntaxComment
    case syntaxType, syntaxFunction, syntaxProperty, syntaxPunctuation
    case diffAdded, diffAddedBackground, diffRemoved, diffRemovedBackground

    private static let byName = Dictionary(uniqueKeysWithValues: allCases.map { ("\($0)", $0) })

    /// The role's name in the tokens and theme files.
    public init?(name: String) {
        guard let role = Self.byName[name] else { return nil }
        self = role
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let name = try container.decode(String.self)
        guard let role = ColorRole(name: name) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown colour role \(name)")
        }
        self = role
    }
}

/// All colours of one theme in one appearance. Lookups index an array.
public struct Palette: Sendable, Equatable {
    private let values: [RGB]
    private let colors: [NSColor]

    /// `values` holds one colour per `ColorRole`, in declaration order.
    init(_ values: [RGB]) {
        precondition(values.count == ColorRole.allCases.count)
        self.values = values
        self.colors = values.map(\.nsColor)
    }

    public subscript(role: ColorRole) -> NSColor { colors[role.rawValue] }

    public func rgb(_ role: ColorRole) -> RGB { values[role.rawValue] }

    public static func == (lhs: Palette, rhs: Palette) -> Bool { lhs.values == rhs.values }
}
