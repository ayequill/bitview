import AppKit
import MDViewerKit

/// One Markdown file. The only place that reads and writes it.
final class MarkdownDocument: NSDocument {
    /// Why the open file and the text on screen cannot simply be saved.
    enum Problem: Equatable {
        /// Another app changed the file while there were unsaved edits. Automatic saving pauses.
        case changedOnDisk
        /// The file was deleted. The text on screen is the remaining copy.
        case deleted
        /// Saving was refused until the user gives access to this folder.
        case needsPermission(folder: URL)
    }

    /// The format the document was read with; saving reuses it.
    private(set) var file = MarkdownFile()
    /// The text being edited.
    let textStorage = NSTextStorage()

    private(set) var problem: Problem? {
        didSet { if problem != oldValue { stateDidChange() } }
    }
    private(set) var saveFailed = false {
        didSet { if saveFailed != oldValue { stateDidChange() } }
    }
    private(set) var wasJustUpdated = false {
        didSet { if wasJustUpdated != oldValue { stateDidChange() } }
    }

    /// The bytes last read from or written to disk; `nil` before the document has a file.
    private var diskData: Data?
    private var dataBeingSaved: Data?
    private var watcher: FileWatcher?
    private var folderWatcher: TreeWatcher?
    private var pendingCheck: Task<Void, Never>?
    private var updatedNotice: Task<Void, Never>?

    override class var autosavesInPlace: Bool { true }

    override var fileURL: URL? {
        // AppKit does not promise the main thread here.
        didSet { if fileURL != oldValue { Task { @MainActor in watch() } } }
    }

    override func makeWindowControllers() {
        addWindowController(DocumentWindowController())
    }

    private var pageController: DocumentWindowController? {
        windowControllers.lazy.compactMap { $0 as? DocumentWindowController }.first
    }

    /// Whether the text on screen differs from what is on disk.
    var hasUnsavedText: Bool {
        // Nothing on disk holds a deleted file's text any more.
        if problem == .deleted, textStorage.length > 0 { return true }
        return file.data(for: textStorage.string) != (diskData ?? Data())
    }

    /// Unsaved text that saving cannot take care of, so closing and quitting have to ask.
    var mustAskBeforeClosing: Bool {
        (problem != nil || isOutOfReach) && hasUnsavedText
    }

    /// Text still being composed by an input method belongs to the document too.
    func commitPendingText() {
        if pageController?.editor.commitPendingText() == true { updateChangeCount(.changeDone) }
    }

    var subtitle: String {
        if case .needsPermission = problem { return "Edited, not saved" }
        if saveFailed { return "Edited, not saved" }
        if wasJustUpdated { return "Updated just now" }
        // AppKit writes "Edited" and "Locked" in the title bar itself.
        return ""
    }

    /// Locked by the file system, as opposed to merely out of the sandbox's reach.
    private var isFileLocked: Bool {
        guard let fileURL, let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        else { return false }
        if attributes[.immutable] as? Bool == true { return true }
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0o200
        let isOwner = (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
        return permissions & (isOwner ? 0o200 : 0o022) == 0
    }

    // MARK: Files out of the sandbox's reach

    /// AppKit treats a file it cannot write as locked: at the first edit it offers only Duplicate
    /// or Cancel. When only the sandbox is in the way, the folder can still be granted, so the
    /// document must take the edit and fail at save time instead.
    private var isOutOfReach: Bool {
        guard let fileURL, !isFileLocked else { return false }
        return !FileManager.default.isWritableFile(atPath: fileURL.path)
    }

    /// Save would raise the same alert. Try the write and let the bar ask for the folder.
    override func save(_ sender: Any?) {
        guard isOutOfReach else { return super.save(sender) }
        if isDocumentEdited { retrySave() }
    }

    /// AppKit runs its lock check from the undo manager it observes. A file out of reach gets
    /// one it does not observe, and the document counts the changes itself.
    private var ownUndoManager: UndoManager?
    private var hasChosenUndoManager = false

    override var undoManager: UndoManager? {
        get { ownUndoManager ?? super.undoManager }
        set { super.undoManager = newValue }
    }

    /// Call before the page is first shown. The choice holds for the document's life: the
    /// editor and the window must never end up with different undo stacks.
    func chooseUndoManager() {
        guard !hasChosenUndoManager else { return }
        hasChosenUndoManager = true
        if isOutOfReach { ownUndoManager = countingUndoManager() }
    }

    private func countingUndoManager() -> UndoManager {
        let manager = UndoManager()
        let center = NotificationCenter.default
        for (name, selector) in [
            (Notification.Name.NSUndoManagerDidCloseUndoGroup, #selector(didCloseUndoGroup)),
            (.NSUndoManagerDidUndoChange, #selector(didUndo)),
            (.NSUndoManagerDidRedoChange, #selector(didRedo)),
        ] {
            center.addObserver(self, selector: selector, name: name, object: manager)
        }
        return manager
    }

    @objc private func didCloseUndoGroup(_ notification: Notification) {
        guard let manager = ownUndoManager, manager.groupingLevel == 0, !manager.isUndoing, !manager.isRedoing
        else { return }
        updateChangeCount(.changeDone)
    }

    @objc private func didUndo(_ notification: Notification) {
        updateChangeCount(.changeUndone)
    }

    @objc private func didRedo(_ notification: Notification) {
        updateChangeCount(.changeRedone)
    }

    private func stateDidChange() {
        for controller in windowControllers {
            (controller as? DocumentWindowController)?.documentStateDidChange()
        }
    }

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        stateDidChange()
    }

    /// The one place the edited state is cleared. The typing run ends with it, so that the next
    /// keystroke starts an undo step, which is what marks the document edited again.
    private func markSaved() {
        pageController?.editor.endTypingRun()
        updateChangeCount(.changeCleared)
    }

    // MARK: Reading

    // AppKit calls this on the main thread: concurrent reading is off (the default).
    override nonisolated func read(from data: Data, ofType typeName: String) throws {
        let file = try MarkdownFile(data: data)
        MainActor.assumeIsolated {
            self.file = file
            diskData = data
            setText(file.text)
            problem = nil
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        // The next keystroke after a save starts a new undo step, which marks the document edited.
        pageController?.editor.endTypingRun()
        let data = file.data(for: textStorage.string)
        dataBeingSaved = data
        return data
    }

    private func setText(_ text: String) {
        if let pageController {
            pageController.editor.replaceText(text)
        } else {
            textStorage.setAttributedString(NSAttributedString(string: text))
        }
    }

    // MARK: Changes made elsewhere

    private func watch() {
        watcher = fileURL.flatMap { url in
            FileWatcher(url) { [weak self] current in self?.scheduleDiskCheck(movedTo: current) }
        }
        // Renaming a folder above the file moves it without touching the file itself.
        folderWatcher = fileURL.flatMap { url in
            TreeWatcher(url.deletingLastPathComponent(), onlyItsOwnMoves: true) { [weak self] in
                self?.scheduleDiskCheck(movedTo: nil)
            }
        }
    }

    private func scheduleDiskCheck(movedTo: URL?) {
        pendingCheck?.cancel()
        // Other apps save in several steps (rename, then write), so let them finish.
        pendingCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            checkDisk(movedTo: movedTo)
            // An atomic save leaves the watched file behind.
            watch()
        }
    }

    override nonisolated func presentedItemDidChange() {
        Task { @MainActor in scheduleDiskCheck(movedTo: nil) }
    }

    /// The default closes the document; the user's copy stays open instead.
    override nonisolated func accommodatePresentedItemDeletion(
        completionHandler: @escaping @Sendable ((any Error)?) -> Void
    ) {
        completionHandler(nil)
        Task { @MainActor in scheduleDiskCheck(movedTo: nil) }
    }

    /// Compares the file with what was last read or written, and reacts: reload when nothing
    /// is unsaved, otherwise ask. Never writes.
    func checkDisk(movedTo: URL? = nil) {
        guard var url = fileURL else { return }
        let movedTo = movedTo ?? watcher?.currentURL
        let manager = FileManager.default
        if Self.isInTrash(url) {
            markDeleted()
            return
        }
        if !manager.fileExists(atPath: url.path) {
            guard let movedTo, manager.fileExists(atPath: movedTo.path), !Self.isInTrash(movedTo) else {
                markDeleted()
                return
            }
            fileURL = movedTo
            url = movedTo
        }
        guard let (disk, modified) = try? Self.readDisk(url) else { return }
        let reappeared = problem == .deleted
        if reappeared { problem = nil }
        if disk == diskData {
            if problem == .changedOnDisk { problem = nil }
            fileModificationDate = modified
            if reappeared, file.data(for: textStorage.string) == disk { markSaved() }
            return
        }
        commitPendingText()
        let current = file.data(for: textStorage.string)
        if disk == current {
            diskData = disk
            fileModificationDate = modified
            problem = nil
            markSaved()
        } else if current == diskData, let newFile = try? MarkdownFile(data: disk) {
            // Earlier undo steps describe text that is gone.
            undoManager?.removeAllActions()
            load(newFile, modified: modified)
            flashUpdated()
        } else {
            problem = .changedOnDisk
        }
    }

    private func markDeleted() {
        guard problem != .deleted else { return }
        problem = .deleted
        // Marks the document edited, so closing and quitting ask.
        if textStorage.length > 0 { updateChangeCount(.changeReadOtherContents) }
    }

    /// The date is read before the bytes: a write in between then still looks newer than
    /// what was read.
    private static func readDisk(_ url: URL) throws -> (Data, Date?) {
        let modified = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        return (try Data(contentsOf: url), modified)
    }

    private static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// `modified` tells AppKit this version of the file is known, so it does not warn about it.
    private func load(_ newFile: MarkdownFile, modified: Date?) {
        file = newFile
        diskData = newFile.data
        setText(newFile.text)
        fileModificationDate = modified
        problem = nil
        saveFailed = false
        markSaved()
    }

    private func flashUpdated() {
        updatedNotice?.cancel()
        wasJustUpdated = true
        updatedNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.wasJustUpdated = false }
        }
    }

    /// The changed-on-disk bar's `Use Version on Disk`. Undo brings the edits back.
    func useVersionOnDisk() {
        guard let fileURL else { return }
        commitPendingText()
        do {
            let (disk, modified) = try Self.readDisk(fileURL)
            let newFile = try MarkdownFile(data: disk)
            let edited = textStorage.string
            load(newFile, modified: modified)
            undoManager?.registerUndo(withTarget: self) { document in
                MainActor.assumeIsolated { document.restore(edited) }
            }
            undoManager?.setActionName("Use Version on Disk")
        } catch {
            presentError(error)
        }
    }

    private func restore(_ text: String) {
        let current = textStorage.string
        undoManager?.registerUndo(withTarget: self) { document in
            MainActor.assumeIsolated { document.restore(current) }
        }
        setText(text)
        // What is on screen is no longer what was read from disk.
        updateChangeCount(.changeReadOtherContents)
        // That alone does not make AppKit save. A change counted once the undo is over does.
        Task { @MainActor in updateChangeCount(.changeDone) }
    }

    /// Stores the file's current contents as a version of it, for Revert To.
    static var keepVersion: (URL) throws -> Void = { url in
        try NSFileVersion.addOfItem(at: url, withContentsOf: url, options: [])
    }

    /// The changed-on-disk bar's `Keep Mine`: the disk version stays in Revert To.
    func keepMine() {
        guard let fileURL else { return }
        do {
            let (disk, modified) = try Self.readDisk(fileURL)
            do {
                try Self.keepVersion(fileURL)
            } catch {
                return askToReplace(disk, modified: modified)
            }
            overwrite(disk, modified: modified)
        } catch {
            presentError(error)
        }
    }

    /// Some volumes keep no versions; the other one is then replaced only if the user says so.
    private func askToReplace(_ disk: Data, modified: Date?) {
        guard let window = windowForSheet else { return }
        let alert = NSAlert()
        alert.messageText = "The version on disk can’t be kept"
        alert.informativeText = "This volume does not keep versions. Saving yours replaces the other one for good."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Replace").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [self] response in
            guard response == .alertSecondButtonReturn else { return }
            alert.window.orderOut(nil)
            overwrite(disk, modified: modified)
        }
    }

    /// Saves over `disk`, the other version that was just dealt with. A newer one is not
    /// overwritten: saving compares again.
    private func overwrite(_ disk: Data, modified: Date?) {
        guard let fileURL, let fileType else { return }
        diskData = disk
        fileModificationDate = modified
        problem = nil
        save(to: fileURL, ofType: fileType, for: .saveOperation) { [weak self] error in
            MainActor.assumeIsolated { self?.present(saveError: error) }
        }
    }

    // MARK: Writing

    override func save(
        to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        let inPlace = (saveOperation == .saveOperation || saveOperation == .autosaveInPlaceOperation)
            && url.standardizedFileURL == fileURL?.standardizedFileURL
        if inPlace {
            // Unsaved edits never silently replace a change made elsewhere, and never
            // silently recreate a deleted file.
            if !FileManager.default.fileExists(atPath: url.path) || Self.isInTrash(url) {
                markDeleted()
                if saveOperation == .saveOperation { saveAs(nil) }
                return completionHandler(CocoaError(.userCancelled))
            }
            do {
                let (disk, modified) = try Self.readDisk(url)
                if disk != diskData {
                    checkDisk()
                    return completionHandler(CocoaError(.userCancelled))
                }
                if problem == .changedOnDisk { problem = nil }
                fileModificationDate = modified
            } catch {
                // Without seeing what is there, it must not be replaced.
                saveFailed = true
                return completionHandler(error)
            }
        }
        super.save(to: url, ofType: typeName, for: saveOperation) { error in
            let result = MainActor.assumeIsolated {
                self.didSave(to: url, for: saveOperation, inPlace: inPlace, error: error)
            }
            completionHandler(result)
        }
    }

    private func didSave(
        to url: URL, for operation: NSDocument.SaveOperationType, inPlace: Bool, error: (any Error)?
    ) -> (any Error)? {
        guard let error else {
            if inPlace || operation == .saveAsOperation {
                diskData = dataBeingSaved
                problem = nil
                saveFailed = false
                watch()
            }
            stateDidChange()
            return nil
        }
        if inPlace, Self.isPermissionError(error), !isFileLocked {
            problem = .needsPermission(folder: folderNeedingAccess(for: url))
            // The bar says what happened, so AppKit must not alert as well.
            return CocoaError(.userCancelled)
        }
        if (error as? CocoaError)?.code != .userCancelled { saveFailed = true }
        return error
    }

    private static func isPermissionError(_ error: any Error) -> Bool {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, NSFileWriteNoPermissionError), (NSCocoaErrorDomain, NSFileReadNoPermissionError),
             (NSPOSIXErrorDomain, Int(EPERM)), (NSPOSIXErrorDomain, Int(EACCES)):
            return true
        default:
            return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isPermissionError) ?? false
        }
    }

    /// The sidebar's folder when the file really is inside it, else the file's own folder.
    private func folderNeedingAccess(for url: URL) -> URL {
        let real = url.resolvingSymlinksInPath()
        if let root = pageController?.folder,
           real.path.hasPrefix(root.resolvingSymlinksInPath().path + "/") {
            return root
        }
        return real.deletingLastPathComponent()
    }

    /// After access is given.
    func retrySave(then completion: (@MainActor (Bool) -> Void)? = nil) {
        guard let fileURL, let fileType else { return }
        save(to: fileURL, ofType: fileType, for: .saveOperation) { [weak self] error in
            MainActor.assumeIsolated {
                self?.present(saveError: error)
                if error == nil { self?.markSaved() }
                completion?(error == nil)
            }
        }
    }

    private func present(saveError error: (any Error)?) {
        if let error, (error as? CocoaError)?.code != .userCancelled { presentError(error) }
    }

    // MARK: Closing

    private var closeAnswer: ((Bool) -> Void)?

    /// AppKit would autosave and close. When saving is not possible, ask instead.
    override func canClose(
        withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        commitPendingText()
        guard mustAskBeforeClosing, let fileURL, let window = windowForSheet, let shouldCloseSelector else {
            return super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
        }
        let target = delegate as AnyObject
        let answer: @MainActor (Bool) -> Void = { close in
            typealias Reply = @convention(c) (AnyObject, Selector, NSDocument, Bool, UnsafeMutableRawPointer?) -> Void
            let method = target.method(for: shouldCloseSelector)
            unsafeBitCast(method, to: Reply.self)(target, shouldCloseSelector, self, close, contextInfo)
        }

        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes made to the document “\(displayName ?? "")”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save…")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don’t Save").hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [self] response in
            switch response {
            case .alertFirstButtonReturn:
                alert.window.orderOut(nil)
                if problem == .changedOnDisk || problem == .deleted {
                    // Saving over another version, or to a deleted file, needs a name.
                    closeAnswer = answer
                    runModalSavePanel(
                        for: .saveAsOperation, delegate: self,
                        didSave: #selector(document(_:didSave:contextInfo:)), contextInfo: nil)
                } else {
                    FolderAccess.request(folderNeedingAccess(for: fileURL), for: window) { granted in
                        if granted { self.retrySave(then: answer) } else { answer(false) }
                    }
                }
            case .alertThirdButtonReturn:
                markSaved()
                answer(true)
            default:
                answer(false)
            }
        }
    }

    @objc private func document(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        closeAnswer?(didSave)
        closeAnswer = nil
    }

    override func close() {
        watcher = nil
        folderWatcher = nil
        pendingCheck?.cancel()
        updatedNotice?.cancel()
        super.close()
    }

    // MARK: Printing

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(printDocument(_:)) || item.action == #selector(runPageLayout(_:)) {
            return pageController?.editor.canExport == true
        }
        if item.action == #selector(save(_:)) && problem == .changedOnDisk { return false }
        return super.validateUserInterfaceItem(item)
    }

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        guard let operation = pageController?.editor.printOperation(with: info) else {
            throw CocoaError(.featureUnsupported)
        }
        return operation
    }
}
