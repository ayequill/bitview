import AppKit

let application = Application.shared
// The first document controller made becomes the shared one.
_ = DocumentController()
// NSApplication holds its delegate weakly; this constant keeps it alive.
let delegate = AppDelegate()
application.delegate = delegate
// AppKit swallows exceptions and carries on. One thrown inside a main-actor task leaves
// Swift's executor tracking pointing at dead stack, and a later unrelated call segfaults.
UserDefaults.standard.register(defaults: ["NSApplicationCrashOnExceptions": true])
application.run()
