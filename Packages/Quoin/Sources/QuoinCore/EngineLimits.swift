/// The one gate in front of the formula and diagram engines. They recurse and
/// some of their passes grow faster than their input, so source past these
/// sizes is never handed to them: it is shown as written, with the label an
/// unreadable formula or diagram has.
///
/// The sizes leave room for real documents (a derivation of dozens of lines, a
/// diagram of well over a hundred nodes) and were measured on a 544 KB stack.
public enum EngineLimits {
    public static let formulaBytes = 10_000
    public static let formulaTokens = 4_000
    public static let diagramBytes = 16_000
    public static let diagramTokens = 5_000
    /// What the macros of one document may expand into, all formulas together.
    /// Each use can be as long as a formula may be, so without this a small
    /// file asks for hundreds of megabytes, or hundreds of formulas at the limit.
    public static let expandedBytes = 200_000
    /// Longer code is left uncoloured.
    public static let colouredBytes = 100_000

    /// A token is a command, or a character that is not a space.
    public static func drawsFormula(_ latex: String) -> Bool {
        guard latex.utf8.count <= formulaBytes else { return false }
        var tokens = 0
        var inName = false
        for byte in latex.utf8 {
            if inName, isLetter(byte) { continue }
            inName = byte == UInt8(ascii: "\\")
            // Continuation bytes are part of the character before them.
            guard byte > 0x20, byte & 0xC0 != 0x80 else { continue }
            tokens += 1
        }
        return tokens <= formulaTokens
    }

    /// A token is a word, or a character that is neither a space nor part of one.
    public static func drawsDiagram(_ source: String) -> Bool {
        guard source.utf8.count <= diagramBytes else { return false }
        var tokens = 0
        var inWord = false
        for byte in source.utf8 {
            let word = isLetter(byte) || byte >= 0x80 || byte &- UInt8(ascii: "0") < 10
            defer { inWord = word }
            if word ? inWord : byte <= 0x20 { continue }
            tokens += 1
        }
        return tokens <= diagramTokens
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (byte | 0x20) &- UInt8(ascii: "a") < 26
    }
}
