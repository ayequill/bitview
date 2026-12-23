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
        file.data(for: textStorage.string) != (diskData ?? Data())
    }

    var subtitle: String {
        if case .needsPermission = problem { return "Edited, not saved" }
        if saveFailed { return "Edited, not saved" }
        if wasJustUpdated { return "Updated just now" }
        // AppKit writes "Edited" in the title bar itself.
        return isFileLocked ? "Locked" : ""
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

    /// Lets autosave reach `save` for a file the sandbox alone keeps out of reach, so the folder
    /// can be asked for. This is not enough: AppKit still shows its own "no permission to write"
    /// alert at the first edit of such a file.
    override func presentError(_ error: any Error, modalFor window: NSWindow, delegate: Any?, didPresent selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        Swift.print("DBG present \((error as NSError).domain) \((error as NSError).code) locked=\(isLocked)")
        Thread.callStackSymbols.prefix(20).forEach { Swift.print("DBG \($0)") }
        super.presentError(error, modalFor: window, delegate: delegate, didPresent: selector, contextInfo: contextInfo)
    }

    override func checkAutosavingSafety() throws {
        Swift.print("DBG check locked=\(isLocked) edited=\(isDocumentEdited)")
        Thread.callStackSymbols.prefix(8).forEach { Swift.print("DBG chk \($0)") }
        if let fileURL, !isFileLocked, !FileManager.default.isWritableFile(atPath: fileURL.path) { return }
        try super.checkAutosavingSafety()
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
        let manager = FileManager.default
        if Self.isInTrash(url) {
            problem = .deleted
            return
        }
        if !manager.fileExists(atPath: url.path) {
            guard let movedTo, manager.fileExists(atPath: movedTo.path), !Self.isInTrash(movedTo) else {
                problem = .deleted
                return
            }
            fileURL = movedTo
            url = movedTo
        }
        guard let disk = try? Data(contentsOf: url) else { return }
        if problem == .deleted { problem = nil }
        if disk == diskData {
            if problem == .changedOnDisk { problem = nil }
            adoptModificationDate(of: url)
            return
        }
        let current = file.data(for: textStorage.string)
        if disk == current {
            diskData = disk
            adoptModificationDate(of: url)
            problem = nil
            updateChangeCount(.changeCleared)
        } else if current == diskData, let newFile = try? MarkdownFile(data: disk) {
            // Earlier undo steps describe text that is gone.
            undoManager?.removeAllActions()
            load(newFile, from: url)
            flashUpdated()
        } else {
            problem = .changedOnDisk
        }
    }

    private static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// Tells AppKit this version of the file is known, so it does not warn about it.
    private func adoptModificationDate(of url: URL) {
        fileModificationDate = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    private func load(_ newFile: MarkdownFile, from url: URL) {
        file = newFile
        diskData = newFile.data
        setText(newFile.text)
        adoptModificationDate(of: url)
        problem = nil
        saveFailed = false
        updateChangeCount(.changeCleared)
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
        do {
            let newFile = try MarkdownFile(data: Data(contentsOf: fileURL))
            let edited = textStorage.string
            load(newFile, from: fileURL)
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
    }

    /// The changed-on-disk bar's `Keep Mine`: the disk version stays in Revert To.
    func keepMine() {
        guard let fileURL, let fileType else { return }
        do {
            try NSFileVersion.addOfItem(at: fileURL, withContentsOf: fileURL, options: [])
            diskData = try Data(contentsOf: fileURL)
        } catch {
            presentError(error)
            return
        }
        adoptModificationDate(of: fileURL)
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
            if !FileManager.default.fileExists(atPath: url.path) {
                problem = .deleted
                if saveOperation == .saveOperation { saveAs(nil) }
                return completionHandler(CocoaError(.userCancelled))
            }
            if let disk = try? Data(contentsOf: url), disk != diskData {
                checkDisk()
                return completionHandler(CocoaError(.userCancelled))
            }
            if problem == .changedOnDisk { problem = nil }
            adoptModificationDate(of: url)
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
                if error == nil { self?.updateChangeCount(.changeCleared) }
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
        guard let problem, hasUnsavedText, let window = windowForSheet, let shouldCloseSelector else {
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
                if case .needsPermission(let folder) = problem {
                    FolderAccess.request(folder, for: window) { self.retrySave(then: answer) }
                } else {
                    // Saving over another version, or to a deleted file, needs a name.
                    closeAnswer = answer
                    runModalSavePanel(
                        for: .saveAsOperation, delegate: self,
                        didSave: #selector(document(_:didSave:contextInfo:)), contextInfo: nil)
                }
            case .alertThirdButtonReturn:
                updateChangeCount(.changeCleared)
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
