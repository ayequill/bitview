#if canImport(AppKit) || canImport(UIKit)
import Foundation
import CoreText
import CoreGraphics
import VinculumLayout

/// An OpenType math font plus its parsed MATH-table data. No fonts are
/// bundled: the default is the system's STIX Two Math, and any user OTF with a
/// MATH table loads via `init?(url:)`.
///
/// Everything a font contributes to layout is parsed eagerly at load (so
/// instances are immutable and freely `Sendable`): the 56 `MathConstants`,
/// per-glyph typography (italic corrections, accent attachments, cut-in
/// kerns), and the variant ladders + glyph assemblies behind stretchy
/// delimiters.
public final class MathFont: @unchecked Sendable {

    /// Stable identity: keys render caches and names the font in goldens.
    public let name: String
    /// nil when the resource failed to load — consumers fall back to system
    /// fonts and preset metrics, so rendering degrades rather than fails.
    let cgFont: CGFont?
    /// MATH-table data, parsed once. `constants` falls back to the Latin
    /// Modern preset so layout never lacks metrics.
    public let constants: MathFontConstants
    let glyphInfo: MathGlyphInfo?
    let variantsData: MathVariantsData?
    let scriptVariants: MathScriptVariants?
    let rawGsubTable: Data?
    /// The raw MATH table bytes (fixture extraction, diagnostics).
    let rawMathTable: Data?

    // MARK: - The system font

    /// STIX Two Math as installed with macOS, found by name so no path is
    /// assumed.
    public static let system: MathFont = {
        let descriptor = CTFontDescriptorCreateWithNameAndSize("STIXTwoMath-Regular" as CFString, 0)
        let url = CTFontDescriptorCopyAttribute(descriptor, kCTFontURLAttribute) as? URL
        return MathFont(fontURL: url, name: "STIXTwoMath-Regular")
    }()

    public var isAvailable: Bool { cgFont != nil }

    // MARK: - Loading

    /// Loads a user-supplied OTF math font. Returns nil when the file can't
    /// be read as a font or carries no MATH table.
    public convenience init?(url: URL, name: String? = nil) {
        self.init(fontURL: url, name: name ?? url.deletingPathExtension().lastPathComponent)
        guard cgFont != nil, rawMathTable != nil else { return nil }
    }

    private init(fontURL: URL?, name: String) {
        self.name = name
        // A CGFont is immutable and safe to read from any thread. Loaded via
        // CGDataProvider (not CTFontCreateWithName) so the full glyph
        // repertoire — including unencoded math variants — is available.
        let font: CGFont? = {
            guard let fontURL,
                  let data = try? Data(contentsOf: fontURL),
                  let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGFont(provider)
        }()
        self.cgFont = font
        let table = font?.table(for: 0x4D41_5448 /* 'MATH' */).map { $0 as Data }
        self.rawMathTable = table
        let upm = font.map { Int($0.unitsPerEm) } ?? 0
        self.constants = table.flatMap { MathTableParser.constants(from: $0, unitsPerEm: upm) }
            ?? .latinModern
        self.glyphInfo = table.flatMap { MathTableParser.glyphInfo(from: $0, unitsPerEm: upm) }
        self.variantsData = table.flatMap { MathTableParser.variants(from: $0, unitsPerEm: upm) }
        // GSUB carries the `ssty` optical-script variants (script/scriptscript
        // redraws). Parsed once at load, like MATH.
        let gsub = font?.table(for: 0x4753_5542 /* 'GSUB' */).map { $0 as Data }
        self.rawGsubTable = gsub
        self.scriptVariants = gsub.map { GsubScriptStyleParser.parse(Array($0)) }
    }

    // MARK: - Sized CTFonts

    // A tiny size→CTFont memo. Measurement and drawing ask for a handful of
    // sizes over and over; CTFontCreateWithGraphicsFont isn't free.
    nonisolated(unsafe) private var ctFontCache: [CGFloat: CTFont] = [:]
    private let ctFontLock = NSLock()

    /// The sized CTFont — public so a CUSTOM renderer of the public
    /// `MathScene` IR can resolve `.glyph(id:)` elements (draw them with
    /// `CTFontDrawGlyphs` against this font; reset the context text matrix
    /// first). Cached per size.
    public func ctFont(size: CGFloat) -> CTFont? {
        guard let cgFont else { return nil }
        ctFontLock.lock(); defer { ctFontLock.unlock() }
        if let cached = ctFontCache[size] { return cached }
        // Bounded: a host animating sizes would otherwise grow this without
        // limit (script/display factors multiply the distinct sizes seen).
        if ctFontCache.count >= 256 { ctFontCache.removeAll(keepingCapacity: true) }
        let font = CTFontCreateWithGraphicsFont(cgFont, size, nil, nil)
        ctFontCache[size] = font
        return font
    }

    /// The glyph ID for a single-scalar string, or nil.
    func glyphID(for text: String, size: CGFloat) -> UInt16? {
        guard text.unicodeScalars.count == 1, let ctFont = ctFont(size: size) else { return nil }
        var utf16 = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: utf16.count)
        guard CTFontGetGlyphsForCharacters(ctFont, &utf16, &glyphs, utf16.count),
              let id = glyphs.first, id != 0 else { return nil }
        return UInt16(id)
    }
}
#endif
