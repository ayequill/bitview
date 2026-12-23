import Foundation

public enum SessionError: Error, Equatable {
    case taskNotTogglable
    /// The edit was computed against text that `replaceText` has since
    /// replaced, so its offsets mean nothing.
    case staleEditBase(expected: Int, got: Int)
}

/// What one change did, in the terms a view needs to follow it.
public struct EditResult: Sendable {
    public let document: QuoinDocument
    public let revision: Int
    /// The change as applied: newlines in it are the file's own.
    public let edit: SourceEdit
    /// `edit.range` in UTF-16 units of the text before the change.
    public let utf16Range: NSRange
    /// Where the caret belongs: an absolute UTF-8 offset in the new text.
    public let caret: Int
    public let strategy: MarkdownConverter.ParseStrategy
    /// Units the parser produced for this change.
    public let parsedUnits: Int
    /// False when the change joined the previous undo step.
    public let startsUndoStep: Bool
    public let actionName: UndoActionName
}

/// One open document's text and its parse. It never touches the disk: the
/// host gives it text and takes `text` back to save.
///
/// A change parses only around itself, so the calls are synchronous. After a
/// pause in editing the whole document is parsed off the main thread, which
/// settles what a local parse cannot see (a reference defined elsewhere).
@MainActor
public final class DocumentSession {

    public private(set) var document: QuoinDocument
    /// Rises with every change to the text.
    public private(set) var revision = 0
    /// What a typed newline becomes: the text's most frequent line ending.
    public private(set) var lineEnding: String
    /// How long editing must pause before the whole document is parsed.
    public var reparseDelay: Duration = .milliseconds(300)
    /// Called when the parse after a pause differs from what the edits built.
    public var onReparse: ((QuoinDocument) -> Void)?

    public var text: String { document.source }

    private struct HistoryEntry {
        var edit: SourceEdit
        let name: UndoActionName
    }
    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []
    /// While single characters keep being typed or erased next to each other,
    /// they stay one undo step.
    private struct TypingRun {
        enum Kind { case insert, delete }
        let kind: Kind
        let nextOffset: Int
    }
    private var typingRun: TypingRun?
    private var replacedRevision = 0
    private var reparse: Task<Void, Never>?

    public init(document: QuoinDocument) {
        self.document = document
        lineEnding = Self.lineEnding(of: document.source)
    }

    public convenience init(text: String) {
        self.init(document: MarkdownConverter.parse(text))
    }

    /// Parses off the main thread.
    public static func open(text: String) async -> DocumentSession {
        DocumentSession(document: await parse(text))
    }

    @concurrent
    private static func parse(_ text: String) async -> QuoinDocument {
        MarkdownConverter.parse(text)
    }

    // MARK: - Changes

    /// Applies what the user did. `caretOffset` is where the caret goes, in
    /// UTF-8 bytes within `edit.replacement`; nil puts it at its end.
    /// `baseRevision` rejects an edit computed before the last `replaceText`.
    /// The replacement is new text, so its newlines become the file's own and
    /// its NUL characters are dropped, unless `keepingLineEndings` says it holds
    /// source that must not change.
    @discardableResult
    public func apply(
        _ edit: SourceEdit, caretOffset: Int? = nil, actionName: UndoActionName? = nil, baseRevision: Int? = nil,
        keepingLineEndings: Bool = false
    ) throws -> EditResult {
        if let baseRevision, baseRevision < replacedRevision {
            throw SessionError.staleEditBase(expected: replacedRevision, got: baseRevision)
        }
        let replacement = keepingLineEndings ? edit.replacement : withLineEndings(edit.replacement)
        let applied = SourceEdit(range: edit.range, replacement: replacement)
        let caret = edit.range.offset + (caretOffset.map {
            keepingLineEndings ? $0
                : withLineEndings(String(decoding: edit.replacement.utf8.prefix($0), as: UTF8.self)).utf8.count
        } ?? replacement.utf8.count)

        let old = document.source.substring(in: edit.range)
        // Compared byte by byte: `==` calls composed and decomposed accents equal.
        if let old, old.utf8.elementsEqual(replacement.utf8) {
            return result(applied, caret: caret, utf16Range: utf16Range(of: edit.range), strategy: .incremental,
                          parsedUnits: 0, startsUndoStep: false, name: actionName ?? .edit)
        }
        let utf16Range = utf16Range(of: edit.range)
        let parsed = try MarkdownConverter.parseAfterEdit(previous: document, edit: applied)
        let (name, startsStep) = record(applied, removing: old ?? "", inverse: parsed.inverse, name: actionName)
        adopt(parsed)
        return result(applied, caret: caret, utf16Range: utf16Range, strategy: parsed.strategy,
                      parsedUnits: parsed.parsedUnits, startsUndoStep: startsStep, name: name)
    }

    /// Flips the checkbox of the task at `offset`: any position in the list
    /// item, or on its line inside a quote.
    @discardableResult
    public func toggleTask(at offset: Int) throws -> EditResult {
        let unit = document.activeUnit(at: offset)
        let line: Int
        switch unit.kind {
        case .listItem(_, _, .some): line = unit.range.offset
        case .quote, .callout: line = offset
        default: throw SessionError.taskNotTogglable
        }
        let marker = document.source.withUTF8Buffer { bytes in
            let start = SourceLines.start(of: line, in: bytes)
            let end = SourceLines.contentEnd(from: start, in: bytes)
            return MarkdownConverter.taskMarker(in: ByteRange(offset: start, length: end - start), of: bytes)
        }
        guard let marker else { throw SessionError.taskNotTogglable }
        let state = ByteRange(offset: marker.offset + 1, length: 1)
        let toggled = document.source.substring(in: state) == " " ? "x" : " "
        return try apply(SourceEdit(range: state, replacement: toggled), actionName: .toggleTask)
    }

    /// Takes the text of a file another app changed. History does not survive:
    /// the host keeps the old text if it offers to bring it back.
    @discardableResult
    public func replaceText(_ text: String) -> QuoinDocument {
        reparse?.cancel()
        revision += 1
        replacedRevision = revision
        undoStack = []
        redoStack = []
        typingRun = nil
        document = MarkdownConverter.parse(text)
        lineEnding = Self.lineEnding(of: text)
        return document
    }

    // MARK: - History

    /// The next keystroke starts a new undo step. For the moment the text is saved: the
    /// host marks a document edited by the steps it is told about.
    public func endTypingRun() {
        typingRun = nil
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoActionName: UndoActionName? { undoStack.last?.name }
    public var redoActionName: UndoActionName? { redoStack.last?.name }

    @discardableResult
    public func undo() -> EditResult? {
        step(from: \.undoStack, to: \.redoStack)
    }

    @discardableResult
    public func redo() -> EditResult? {
        step(from: \.redoStack, to: \.undoStack)
    }

    private func step(
        from source: ReferenceWritableKeyPath<DocumentSession, [HistoryEntry]>,
        to target: ReferenceWritableKeyPath<DocumentSession, [HistoryEntry]>
    ) -> EditResult? {
        guard let entry = self[keyPath: source].last else { return nil }
        let utf16Range = utf16Range(of: entry.edit.range)
        // History holds exact inverses of applied edits, so this cannot fail.
        guard let parsed = try? MarkdownConverter.parseAfterEdit(previous: document, edit: entry.edit)
        else { return nil }
        self[keyPath: source].removeLast()
        self[keyPath: target].append(HistoryEntry(edit: parsed.inverse, name: entry.name))
        typingRun = nil
        adopt(parsed)
        return result(
            entry.edit, caret: entry.edit.range.offset + entry.edit.replacement.utf8.count,
            utf16Range: utf16Range, strategy: parsed.strategy, parsedUnits: parsed.parsedUnits,
            startsUndoStep: true, name: entry.name)
    }

    /// Pushes the inverse of `edit`, or folds it into the top step.
    private func record(
        _ edit: SourceEdit, removing removed: String, inverse: SourceEdit, name: UndoActionName?
    ) -> (UndoActionName, startsStep: Bool) {
        redoStack = []
        let inserted = edit.replacement.utf8.count
        let isInsert = edit.range.length == 0 && edit.replacement.count == 1
            && !(edit.replacement.first?.isWhitespace ?? true)
        let isDelete = edit.replacement.isEmpty && removed.count == 1 && !(removed.first?.isWhitespace ?? true)
        // An intentful command always gets a step of its own.
        let coalescible = name == nil
        let resolved = name ?? UndoActionName.inferred(
            replacementIsInsert: edit.range.length == 0,
            replacementCount: edit.replacement.count,
            deletedCount: edit.replacement.isEmpty ? removed.count : 0)

        if coalescible, isInsert, let run = typingRun, run.kind == .insert,
           edit.range.offset == run.nextOffset, let top = undoStack.last {
            undoStack[undoStack.count - 1] = HistoryEntry(
                edit: SourceEdit(
                    range: ByteRange(offset: top.edit.range.offset, length: top.edit.range.length + inserted),
                    replacement: top.edit.replacement),
                name: top.name)
            typingRun = TypingRun(kind: .insert, nextOffset: edit.range.offset + inserted)
            return (top.name, false)
        }
        if coalescible, isDelete, let run = typingRun, run.kind == .delete,
           edit.range.upperBound == run.nextOffset, let top = undoStack.last {
            undoStack[undoStack.count - 1] = HistoryEntry(
                edit: SourceEdit(
                    range: ByteRange(offset: inverse.range.offset, length: 0),
                    replacement: inverse.replacement + top.edit.replacement),
                name: top.name)
            typingRun = TypingRun(kind: .delete, nextOffset: edit.range.offset)
            return (top.name, false)
        }

        undoStack.append(HistoryEntry(edit: inverse, name: resolved))
        if coalescible, isInsert {
            typingRun = TypingRun(kind: .insert, nextOffset: edit.range.offset + inserted)
        } else if coalescible, isDelete {
            typingRun = TypingRun(kind: .delete, nextOffset: edit.range.offset)
        } else {
            typingRun = nil
        }
        return (resolved, true)
    }

    // MARK: - Full parse

    private func adopt(_ parsed: MarkdownConverter.IncrementalParseResult) {
        document = parsed.document
        revision += 1
        reparse?.cancel()
        reparse = nil
        guard parsed.strategy == .incremental else { return }
        reparse = Task { [weak self, reparseDelay] in
            try? await Task.sleep(for: reparseDelay)
            guard !Task.isCancelled else { return }
            await self?.reparseNow()
        }
    }

    /// Parses the whole text off the main thread and adopts the result if it
    /// differs. A result overtaken by another change is dropped.
    public func reparseNow() async {
        let started = revision
        let parsed = await Self.parse(document.source, ifDifferentFrom: document)
        guard let parsed, started == revision else { return }
        document = parsed
        onReparse?(parsed)
    }

    @concurrent
    private static func parse(_ text: String, ifDifferentFrom current: QuoinDocument) async -> QuoinDocument? {
        let parsed = MarkdownConverter.parse(text)
        return parsed.hasSameContent(as: current) ? nil : parsed
    }

    // MARK: - Helpers

    private func result(
        _ edit: SourceEdit, caret: Int, utf16Range: NSRange, strategy: MarkdownConverter.ParseStrategy,
        parsedUnits: Int, startsUndoStep: Bool, name: UndoActionName
    ) -> EditResult {
        EditResult(
            document: document, revision: revision, edit: edit, utf16Range: utf16Range, caret: caret,
            strategy: strategy, parsedUnits: parsedUnits, startsUndoStep: startsUndoStep, actionName: name)
    }

    private func utf16Range(of range: ByteRange) -> NSRange {
        document.source.withUTF8Buffer { bytes in
            func units(_ from: Int, _ to: Int) -> Int {
                var count = 0
                for index in from..<to {
                    let byte = bytes[index]
                    // One unit per scalar, two for those beyond the basic plane.
                    count += (byte & 0xC0 != 0x80 ? 1 : 0) + (byte >= 0xF0 ? 1 : 0)
                }
                return count
            }
            let start = min(range.offset, bytes.count)
            let location = units(0, start)
            return NSRange(location: location, length: units(start, min(range.upperBound, bytes.count)))
        }
    }

    /// New text as it goes into the file: every newline written as the file's
    /// own, and no NUL, which would make the saved file refuse to open.
    public func withLineEndings(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == 0x0A || $0 == 0x0D || $0 == 0 }) else { return text }
        let unix = text.replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return lineEnding == "\n" ? unix : unix.replacingOccurrences(of: "\n", with: lineEnding)
    }

    private static func lineEnding(of text: String) -> String {
        var lf = 0, crlf = 0, cr = 0
        var afterCR = false
        for byte in text.utf8 {
            if byte == 0x0A {
                if afterCR {
                    crlf += 1
                    cr -= 1
                } else {
                    lf += 1
                }
            } else if byte == 0x0D {
                cr += 1
            }
            afterCR = byte == 0x0D
        }
        if crlf > lf, crlf >= cr { return "\r\n" }
        if cr > lf, cr > crlf { return "\r" }
        return "\n"
    }
}

extension QuoinDocument {
    /// The same blocks, notes, headings and counts.
    func hasSameContent(as other: QuoinDocument) -> Bool {
        blocks == other.blocks && footnotes == other.footnotes && outline == other.outline
            && stats == other.stats && footnoteDefinitions == other.footnoteDefinitions
            && referenceDefinitions == other.referenceDefinitions
    }
}
