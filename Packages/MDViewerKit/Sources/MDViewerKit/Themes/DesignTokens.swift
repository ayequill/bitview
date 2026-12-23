import AppKit
import QuartzCore

/// The bundled `tokens.json`, decoded once. Sizes here are at the default text size;
/// `ResolvedTheme` holds the scaled values for the page.
public struct DesignTokens: Sendable, Decodable {
    public let defaultTheme: String
    public let fonts: FontTokens
    public let page: PageTokens
    public let textSize: TextSizeTokens
    public let blocks: BlockTokens
    public let focusMode: FocusModeTokens
    public let typewriterMode: TypewriterModeTokens
    public let window: WindowTokens
    public let quickLook: QuickLookTokens
    public let pdf: PDFTokens
    public let html: HTMLTokens
    public let motion: MotionTokens
    public let customTheme: CustomThemeTokens
    let themes: [ThemeTokens]

    public static let shared: DesignTokens = {
        // The file ships inside the bundle, so failing here is a broken build.
        do {
            return try JSONDecoder().decode(DesignTokens.self, from: resource("tokens", "json"))
        } catch {
            fatalError("tokens.json: \(error)")
        }
    }()

    static func resource(_ name: String, _ fileExtension: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: fileExtension) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }
}

/// A duration written in milliseconds, held in seconds.
@propertyWrapper
public struct Milliseconds: Sendable, Equatable, Decodable {
    public var wrappedValue: TimeInterval

    public init(wrappedValue: TimeInterval) {
        self.wrappedValue = wrappedValue
    }

    public init(from decoder: any Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode(Double.self) / 1000
    }
}

// MARK: - Fonts and typography

public struct FontSpec: Sendable, Equatable, Decodable {
    public enum Kind: String, Sendable, Decodable { case system, named }
    public enum Design: String, Sendable, Decodable { case `default`, monospaced }

    public let kind: Kind
    public let design: Design?
    public let family: String?
    public let regular: String?
    public let italic: String?
    public let bold: String?
    public let boldItalic: String?
    public let css: String
}

public struct FontTokens: Sendable, Equatable, Decodable {
    public let system, mono, charter, avenirNext, math: FontSpec
}

struct TextStyleTokens: Sendable, Equatable, Decodable {
    var font: String
    var size: CGFloat
    var weight: Int
    var lineHeight: CGFloat
    var letterSpacing: CGFloat
    var spaceBefore: CGFloat
    var spaceAfter: CGFloat
    var italic: Bool
    var color: ColorRole?
}

struct ThemeTokens: Sendable, Decodable {
    struct Appearance: Sendable, Decodable {
        let colors: [String: String]
        let increaseContrast: [String: String]
    }

    let id: String
    let name: String
    let builtIn: Bool
    let columnWidth: CGFloat
    let typography: [String: TextStyleTokens]
    let appearances: [String: Appearance]
}

// MARK: - Page and blocks

public struct PageTokens: Sendable, Equatable, Decodable {
    public var gutterMin: CGFloat
    public var paddingTop, paddingBottom: CGFloat
    public var scrollPastEnd: Bool
    public var windowBackground: ColorRole
    public var caretWidth: CGFloat
    public var caretBlink: String
    public var selectionCornerRadius: CGFloat
    public var focusRingWidth: CGFloat
}

public struct TextSizeTokens: Sendable, Equatable, Decodable {
    public let `default`: Int
    public let steps: [Int]

    /// The step closest to `size`.
    public func nearest(_ size: Int) -> Int {
        steps.min { abs($0 - size) < abs($1 - size) } ?? `default`
    }

    public func larger(than size: Int) -> Int { steps.first { $0 > size } ?? steps.last ?? `default` }
    public func smaller(than size: Int) -> Int { steps.last { $0 < size } ?? steps.first ?? `default` }
}

public struct BlockTokens: Sendable, Equatable, Decodable {
    public struct Marks: Sendable, Equatable, Decodable {
        public var hang: String
        public var headingMarkWeight, inlineMarkWeight: Int
        @Milliseconds public var revealDuration: TimeInterval
    }

    public enum BulletStyle: String, Sendable, Decodable { case filledCircle, openCircle, filledSquare }

    public struct List: Sendable, Equatable, Decodable {
        public var textIndent, nestedIndent, markerGap, bulletDiameter: CGFloat
        public var bulletColor: ColorRole
        public var nestedBulletStyle: [BulletStyle]
        public var numberColor: ColorRole
        public var numberTabular: Bool
        public var looseItemSpace, spaceAfterList: CGFloat
    }

    public struct Checkbox: Sendable, Equatable, Decodable {
        public var size, cornerRadius, borderWidth, tickWidth, textGap, hitArea: CGFloat
        public var checkedTextColor: ColorRole
        public var checkedStrikethrough: Bool
    }

    public struct Quote: Sendable, Equatable, Decodable {
        public var textIndent, ruleWidth, ruleOffset, nestedIndent: CGFloat
    }

    public struct Alert: Sendable, Equatable, Decodable {
        public var textIndent, ruleWidth, iconSize, iconGap, labelSpaceAfter: CGFloat
    }

    public struct InlineCode: Sendable, Equatable, Decodable {
        public var paddingX, paddingY, cornerRadius: CGFloat
    }

    public struct CodeBlock: Sendable, Equatable, Decodable {
        public var outset, paddingX, paddingTop, paddingBottom, fenceRowHeight: CGFloat
        public var cornerRadius, borderWidth: CGFloat
        public var inactiveBorder: String
        public var wrapIndentColumns, tabColumns: Int
        public var spaceBefore, spaceAfter, copyButtonSize: CGFloat
    }

    public struct Table: Sendable, Equatable, Decodable {
        public var cellPaddingY, columnGap, headerRuleWidth, rowRuleWidth: CGFloat
        public var minColumnWidth, maxColumnWidth, wideWidth, rawLineHeightMin: CGFloat
        public var spaceBefore, spaceAfter: CGFloat
    }

    public struct Rule: Sendable, Equatable, Decodable {
        public var lineWidth, boxHeight, spaceBefore, spaceAfter: CGFloat
    }

    public struct Image: Sendable, Equatable, Decodable {
        public var cornerRadius, maxHeight, spaceBefore, spaceAfter, sourceRowHeight, sourceGap: CGFloat
        public var upscale: Bool
    }

    public struct ImagePlaceholder: Sendable, Equatable, Decodable {
        public var height: CGFloat
        /// `column`: as wide as the text column.
        public var width: String
        public var cornerRadius, borderWidth: CGFloat
        public var borderDash: [CGFloat]
        public var paddingX, iconSize, iconGap, buttonGap: CGFloat
    }

    public struct Math: Sendable, Equatable, Decodable {
        public var displayAlign: String
        public var spaceBefore, spaceAfter, minHeight, sourceGap: CGFloat
    }

    public struct Diagram: Sendable, Equatable, Decodable {
        public var align: String
        public var maxHeight, nodeCornerRadius, nodeStrokeWidth, edgeWidth: CGFloat
        public var nodePaddingX, nodePaddingY, nodeGapX, nodeGapY, arrowSize: CGFloat
        public var spaceBefore, spaceAfter, sourceGap: CGFloat
        @Milliseconds public var rerenderDelay: TimeInterval
    }

    public struct Footnote: Sendable, Equatable, Decodable {
        public var separatorWidth, spaceBefore: CGFloat
    }

    public var firstBlockSpaceBefore, adjacentHeadingSpaceBefore: CGFloat
    public var marks: Marks
    public var list: List
    public var checkbox: Checkbox
    public var quote: Quote
    public var alert: Alert
    public var inlineCode: InlineCode
    public var codeBlock: CodeBlock
    public var table: Table
    public var rule: Rule
    public var image: Image
    public var imagePlaceholder: ImagePlaceholder
    public var math: Math
    public var diagram: Diagram
    public var footnote: Footnote
}

public struct FocusModeTokens: Sendable, Equatable, Decodable {
    public let dimColor: ColorRole
    public let dimObjectOpacity: CGFloat
    public let dimMarkersColor: ColorRole
}

public struct TypewriterModeTokens: Sendable, Equatable, Decodable {
    /// Fraction of the visible page height, from the top.
    public let caretPosition: CGFloat
}

// MARK: - Window

public struct WindowTokens: Sendable, Equatable, Decodable {
    public struct Sidebar: Sendable, Equatable, Decodable {
        public let width, minWidth, maxWidth: CGFloat
    }

    public struct SidebarRow: Sendable, Equatable, Decodable {
        public let height, textSize, indent, iconSize, paddingX, cornerRadius, headerSize: CGFloat
        public let headerWeight: Int
    }

    public struct Bar: Sendable, Equatable, Decodable {
        public let height, paddingX, itemGap, textSize, findFieldWidth, replaceRowHeight: CGFloat
    }

    public struct Popover: Sendable, Equatable, Decodable {
        public let width, padding, sectionGap: CGFloat
        public let themeSwatchWidth, themeSwatchHeight, themeSwatchRadius, themeSwatchGap: CGFloat
        public let selectedRingWidth, selectedRingGap: CGFloat
    }

    public struct Settings: Sendable, Equatable, Decodable {
        public let width, padding: CGFloat
    }

    /// The window interface uses AppKit semantic colours; only the bar takes a theme colour.
    public struct Colors: Sendable, Equatable, Decodable {
        public let label, secondaryLabel, separator, selectedRow, selectedRowFocused, accent: NSColor
        public let barBackground: ColorRole

        private enum CodingKeys: CodingKey {
            case label, secondaryLabel, separator, selectedRow, selectedRowFocused, accent, barBackground
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func color(_ key: CodingKeys) throws -> NSColor {
                switch try container.decode(String.self, forKey: key) {
                case "NSColor.labelColor": .labelColor
                case "NSColor.secondaryLabelColor": .secondaryLabelColor
                case "NSColor.separatorColor": .separatorColor
                case "NSColor.unemphasizedSelectedContentBackgroundColor":
                    .unemphasizedSelectedContentBackgroundColor
                case "NSColor.selectedContentBackgroundColor": .selectedContentBackgroundColor
                case "NSColor.controlAccentColor": .controlAccentColor
                case let name:
                    throw DecodingError.dataCorruptedError(
                        forKey: key, in: container, debugDescription: "Unknown system colour \(name)")
                }
            }
            label = try color(.label)
            secondaryLabel = try color(.secondaryLabel)
            separator = try color(.separator)
            selectedRow = try color(.selectedRow)
            selectedRowFocused = try color(.selectedRowFocused)
            accent = try color(.accent)
            barBackground = try container.decode(ColorRole.self, forKey: .barBackground)
        }
    }

    public struct Symbols: Sendable, Equatable, Decodable {
        public let folderSidebar, outline, viewOptions, file, folder, copy, copied: String
        public let changedOnDisk, permission, missingFile, imageOnline, imageMissing, imagePermission: String
        public let alertNote, alertTip, alertImportant, alertWarning, alertCaution: String
    }

    public let defaultWidth, defaultHeight, minWidth, minHeight: CGFloat
    public let cascade: Bool
    public let toolbarStyle: String
    public let toolbarHeight, titleSize: CGFloat
    public let titleWeight: Int
    public let subtitleSize: CGFloat
    public let folderSidebar, outlineSidebar: Sidebar
    public let sidebarRow: SidebarRow
    public let bar: Bar
    public let popover: Popover
    public let settings: Settings
    public let colors: Colors
    public let symbols: Symbols
}

// MARK: - Quick Look, PDF, HTML

public struct QuickLookTokens: Sendable, Equatable, Decodable {
    public let theme: String
    public let columnWidth, paddingX, paddingTop, paddingBottom: CGFloat
    public let maxBlocks: Int
}

public struct PDFTokens: Sendable, Equatable, Decodable {
    public struct PageNumber: Sendable, Equatable, Decodable {
        public let size: CGFloat
        public let color: ColorRole
        public let align: String
        public let offsetFromBottom: CGFloat
        public let format: String
    }

    /// What a PDF override replaces a colour with.
    public enum ColorReference: Sendable, Equatable, Decodable {
        case value(RGB)
        case role(ColorRole)

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let rgb = RGB(hex: string) {
                self = .value(rgb)
            } else if let role = ColorRole(name: string) {
                self = .role(role)
            } else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Bad colour \(string)")
            }
        }
    }

    public let paper: String
    public let marginTop, marginBottom, marginX: CGFloat
    public let appearance: Appearance
    public let scale, columnWidth, wideWidth: CGFloat
    public let pageNumber: PageNumber
    public let overrides: [ColorRole: ColorReference]
    public let keepTogether: [String]

    private enum CodingKeys: CodingKey {
        case paper, marginTop, marginBottom, marginX, appearance, scale, columnWidth, wideWidth
        case pageNumber, overrides, keepTogether
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        paper = try c.decode(String.self, forKey: .paper)
        marginTop = try c.decode(CGFloat.self, forKey: .marginTop)
        marginBottom = try c.decode(CGFloat.self, forKey: .marginBottom)
        marginX = try c.decode(CGFloat.self, forKey: .marginX)
        appearance = try c.decode(Appearance.self, forKey: .appearance)
        scale = try c.decode(CGFloat.self, forKey: .scale)
        columnWidth = try c.decode(CGFloat.self, forKey: .columnWidth)
        wideWidth = try c.decode(CGFloat.self, forKey: .wideWidth)
        pageNumber = try c.decode(PageNumber.self, forKey: .pageNumber)
        keepTogether = try c.decode([String].self, forKey: .keepTogether)
        let named = try c.decode([String: ColorReference].self, forKey: .overrides)
        overrides = try Dictionary(uniqueKeysWithValues: named.map { name, reference in
            guard let role = ColorRole(name: name) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .overrides, in: c, debugDescription: "Unknown colour role \(name)")
            }
            return (role, reference)
        })
    }
}

public struct HTMLTokens: Sendable, Equatable, Decodable {
    public let columnWidth, paddingX, paddingY: CGFloat
    public let colorScheme: String
}

// MARK: - Motion

public struct BezierCurve: Sendable, Equatable {
    public let x1, y1, x2, y2: Float

    public var timingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: x1, y1, x2, y2)
    }
}

/// One row of the motion table. Times are in seconds.
public struct MotionSpec: Sendable, Equatable {
    /// `nil` means the system's own duration.
    public let duration: TimeInterval?
    public let exit: TimeInterval?
    public let curve: BezierCurve?
    /// The duration under Reduce Motion; `nil` means the system's own.
    public let reduced: TimeInterval?
    public let hold: TimeInterval?
    /// Animate only when the distance is within this many window heights.
    public let maxDistanceViewports: CGFloat?
}

public struct MotionTokens: Sendable, Equatable, Decodable {
    public let out, inOut: BezierCurve
    public let blockReveal, typing, scrollAnchor, sidebar, bar, popover: MotionSpec
    public let outlineJump, findStep, typewriterClick, focusDim, checkbox: MotionSpec
    public let themeChange, copyConfirm, reloadNotice: MotionSpec

    private struct Raw: Decodable {
        /// Milliseconds, or the word `system`.
        struct Time: Decodable {
            let seconds: TimeInterval?

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                seconds = (try? container.decode(Double.self)).map { $0 / 1000 }
                if seconds == nil, try container.decode(String.self) != "system" {
                    throw DecodingError.dataCorruptedError(in: container, debugDescription: "Bad duration")
                }
            }
        }

        let duration: Time
        let reduced: Time
        let exit: Time?
        let hold: Time?
        let curve: String?
        let maxDistanceViewports: CGFloat?
    }

    private enum CodingKeys: CodingKey {
        case curves, blockReveal, typing, scrollAnchor, sidebar, bar, popover, outlineJump
        case findStep, typewriterClick, focusDim, checkbox, themeChange, copyConfirm, reloadNotice
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let curves = try c.decode([String: [Float]].self, forKey: .curves)
        func curve(_ name: String) throws -> BezierCurve {
            guard let points = curves[name], points.count == 4 else {
                throw DecodingError.dataCorruptedError(forKey: .curves, in: c, debugDescription: "No curve \(name)")
            }
            return BezierCurve(x1: points[0], y1: points[1], x2: points[2], y2: points[3])
        }
        func spec(_ key: CodingKeys) throws -> MotionSpec {
            let raw = try c.decode(Raw.self, forKey: key)
            return MotionSpec(
                duration: raw.duration.seconds, exit: raw.exit?.seconds, curve: try raw.curve.map(curve),
                reduced: raw.reduced.seconds, hold: raw.hold?.seconds,
                maxDistanceViewports: raw.maxDistanceViewports)
        }
        out = try curve("out")
        inOut = try curve("inOut")
        blockReveal = try spec(.blockReveal)
        typing = try spec(.typing)
        scrollAnchor = try spec(.scrollAnchor)
        sidebar = try spec(.sidebar)
        bar = try spec(.bar)
        popover = try spec(.popover)
        outlineJump = try spec(.outlineJump)
        findStep = try spec(.findStep)
        typewriterClick = try spec(.typewriterClick)
        focusDim = try spec(.focusDim)
        checkbox = try spec(.checkbox)
        themeChange = try spec(.themeChange)
        copyConfirm = try spec(.copyConfirm)
        reloadNotice = try spec(.reloadNotice)
    }
}

// MARK: - Custom themes

public struct CustomThemeTokens: Sendable, Decodable {
    public struct Typography: Sendable, Equatable, Decodable {
        public let base: String
        public let namedFontBodyLineHeight: CGFloat
        public let columnWidthMin, columnWidthMax: CGFloat
    }

    /// How one colour role is worked out: a copy of another colour, or a mix of two.
    enum Recipe: Sendable {
        case copy(String)
        case mix(String, String, Double)
    }

    struct Derivation: Sendable, Decodable {
        let recipes: [ColorRole: Recipe]
        let adjustableBackgrounds: [ColorRole]
        let floors: [(foreground: ColorRole, background: ColorRole, ratio: Double)]

        private struct Key: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            var recipes: [ColorRole: Recipe] = [:]
            for key in c.allKeys {
                // Other keys are prose or are read below.
                guard let role = ColorRole(name: key.stringValue) else { continue }
                if let source = try? c.decode(String.self, forKey: key) {
                    recipes[role] = .copy(source)
                } else {
                    var list = try c.nestedUnkeyedContainer(forKey: key)
                    _ = try list.decode(String.self) // "mix"
                    recipes[role] = .mix(
                        try list.decode(String.self), try list.decode(String.self), try list.decode(Double.self))
                }
            }
            self.recipes = recipes
            adjustableBackgrounds = try c.decode([ColorRole].self, forKey: Key(stringValue: "adjustableBackgrounds"))
            let pairs = try c.decode([String: Double].self, forKey: Key(stringValue: "floors"))
            floors = try pairs.map { pair, ratio in
                let roles = pair.split(separator: "/").map { ColorRole(name: String($0)) }
                guard roles.count == 2, let foreground = roles[0], let background = roles[1] else {
                    throw DecodingError.dataCorruptedError(
                        forKey: Key(stringValue: "floors"), in: c, debugDescription: "Bad pair \(pair)")
                }
                return (foreground, background, ratio)
            }
        }
    }

    public let fileExtension: String
    public let format: String
    public let required: [String]
    public let optional: [String]
    public let typography: Typography
    let derivation: Derivation
}
