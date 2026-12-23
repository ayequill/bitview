import Foundation

/// Custom attributed-string keys that carry Quoin semantics through the
/// text system: block identity for scroll anchoring and diff patching,
/// and task-marker ranges for checkbox interaction.
public enum QuoinAttribute {
    /// Value: `String` — the `BlockID` description of the enclosing block.
    public static let blockID = NSAttributedString.Key("quoin.blockID")
    /// Value: `NSNumber` — where a task's `[ ]`/`[x]` marker starts, in UTF-8
    /// bytes from the start of its block. `AttributedRenderer.taskMarkerRange`
    /// turns it into a document range.
    public static let taskMarkerOffset = NSAttributedString.Key("quoin.taskMarkerOffset")
    /// Value: `NSNumber(true)` — the active unit's Markdown, character for
    /// character.
    public static let editableSource = NSAttributedString.Key("quoin.editableSource")
    /// Value: `LineDecoration` — the margins and drawing of one paragraph.
    static let lineDecoration = NSAttributedString.Key("quoin.lineDecoration")
    /// Value: `CGFloat` on a block separator — the space before the next block.
    static let blockGap = NSAttributedString.Key("quoin.blockGap")
    /// Value: `InlineBox` — a rounded tint behind a run.
    static let inlineBox = NSAttributedString.Key("quoin.inlineBox")
    /// Value: `NSAttributedString` — the `··` drawn over hard-break spaces.
    static let hardBreakMarks = NSAttributedString.Key("quoin.hardBreakMarks")
    /// Value: `ResolvedTheme` — the theme a cached fragment was made with.
    static let theme = NSAttributedString.Key("quoin.theme")
    /// Value: `NSNumber(true)` — marks a run awaiting async content (an image
    /// still decoding). Its fragment must not be cached, or the placeholder
    /// would be returned forever once the block's content-hash `BlockID`
    /// stabilizes; the renderer drops such fragments from the cache.
    public static let pendingContent = NSAttributedString.Key("quoin.pendingContent")
    /// Value: `String` — the footnote id on a `[^id]` reference superscript.
    /// References and definitions live in the SAME attributed string
    /// (definitions are appended at the document tail), so both directions
    /// of the jump resolve by scanning for these tags — no separate index.
    public static let footnoteID = NSAttributedString.Key("quoin.footnoteID")
    /// Value: `String` — the footnote id spanning a rendered definition
    /// (marker, body, and ↩ backlink) in the appended footnote section.
    public static let footnoteDefinitionID = NSAttributedString.Key("quoin.footnoteDefinitionID")
    /// Value: `NSNumber` (Int 1–6) — tags a heading block's rendered range
    /// with its level. The reader view scans these runs to build the
    /// VoiceOver "Headings" custom rotor (accessibility structure, #10);
    /// it never affects layout.
    public static let headingLevel = NSAttributedString.Key("quoin.headingLevel")
    /// Value: `String` — a spoken announcement for a NON-heading structural
    /// block ("Code block, swift, 12 lines", "Table, 3 columns, 4 rows",
    /// "Note callout", …), computed once by `BlockAccessibility.announcement`
    /// and stamped across the block's rendered range. The reader view scans
    /// these runs to build the VoiceOver "Landmarks" custom rotor so a
    /// listener can flick through document structure and hear WHAT each region
    /// is (accessibility structure, #10). Headings are excluded here — they
    /// have their own `.heading` rotor via `headingLevel`. Layout-inert.
    public static let blockAccessibilityLabel = NSAttributedString.Key("quoin.blockAXLabel")
}

/// Custom URL schemes for in-document interaction through the text view's
/// link handling.
public enum QuoinLink {
    public static let taskScheme = "quoin-task"
    public static let anchorScheme = "quoin-anchor"
    public static let footnoteScheme = "quoin-footnote"

    /// quoin-task://toggle — a checkbox. Its marker is the run's
    /// `taskMarkerOffset`.
    public static var taskURL: URL? { URL(string: "\(taskScheme)://toggle") }

    public static func isTaskURL(_ url: URL) -> Bool { url.scheme == taskScheme }

    /// quoin-anchor://slug — a link to a heading.
    public static func anchorURL(slug: String) -> URL? { url(anchorScheme, host: slug) }

    public static func anchorSlug(from url: URL) -> String? {
        url.scheme == anchorScheme ? url.host : nil
    }

    /// quoin-footnote://id — a `[^id]` reference.
    public static func footnoteURL(id: String) -> URL? { url(footnoteScheme, host: id) }

    public static func footnoteID(from url: URL) -> String? {
        url.scheme == footnoteScheme ? url.host : nil
    }

    /// An id can hold characters a host may not; such a link is left plain.
    private static func url(_ scheme: String, host: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        return components.url
    }
}
