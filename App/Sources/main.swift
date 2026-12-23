import AppKit

let application = NSApplication.shared
// The first document controller made becomes the shared one.
_ = DocumentController()
// NSApplication holds its delegate weakly; this constant keeps it alive.
let delegate = AppDelegate()
application.delegate = delegate
application.run()
