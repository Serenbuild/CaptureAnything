import AppKit
import ApplicationServices

// 授权状态探针：只回答有没有权限，不启动界面。
if CommandLine.arguments.contains("--probe-screen") { exit(CGPreflightScreenCaptureAccess() ? 0 : 1) }
if CommandLine.arguments.contains("--probe-accessibility") { exit(AXIsProcessTrusted() ? 0 : 1) }

let application = NSApplication.shared
if CommandLine.arguments.contains("--self-test") {
    do { try selfTest(); try checkEditor(); try checkOverlay(); print("SELF-TEST COMPLETE"); exit(0) } catch { print(error); exit(1) }
}
let app = App()
application.setActivationPolicy(.accessory)
application.delegate = app
application.run()
