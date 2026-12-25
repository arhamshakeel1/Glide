import AppKit
import GlideUI

// No flags. Test modes are not part of the app.
let controller = MainActor.assumeIsolated { AppController() }
NSApplication.shared.delegate = controller
NSApplication.shared.run()
