import AppKit

let application = NSApplication.shared
// NSApplication holds its delegate weakly; this constant keeps it alive.
let delegate = AppDelegate()
application.delegate = delegate
application.run()
