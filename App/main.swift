import AppKit
import ApplicationServices

// 授权状态探针：只回答有没有权限，不启动界面。
if CommandLine.arguments.contains("--probe-screen") { exit(CGPreflightScreenCaptureAccess() ? 0 : 1) }
if CommandLine.arguments.contains("--probe-accessibility") { exit(AXIsProcessTrusted() ? 0 : 1) }

let application = NSApplication.shared
// 自检代码只编进 build.sh 另外生成的测试版，不随应用分发。
#if SELF_TEST
if CommandLine.arguments.contains("--self-test") {
    // 中途崩溃时也能看到停在哪一项；断言按中文界面写，不跟随运行机器的语言。
    setvbuf(stdout, nil, _IOLBF, 0)
    // CAPTURE_LANGUAGE=en 用来渲染英文界面做版式检查。
    Language.forced = ProcessInfo.processInfo.environment["CAPTURE_LANGUAGE"] != "en"
    do { try selfTest(); try checkEditor(); try checkOverlay(); try checkLanguage(); try checkRegressions(); print("SELF-TEST COMPLETE"); exit(0) } catch { print(error); exit(1) }
}
#endif
let app = App()
application.setActivationPolicy(.accessory)
application.delegate = app
application.run()
