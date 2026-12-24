import AppKit

let application = NSApplication.shared
if CommandLine.arguments.contains("--self-test") {
    do { try selfTest(); try checkEditor(); try checkOverlay(); print("SELF-TEST COMPLETE"); exit(0) } catch { print(error); exit(1) }
}
let app = App()
application.setActivationPolicy(.accessory)
application.delegate = app
application.run()
