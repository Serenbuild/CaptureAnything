import AppKit
import AVFoundation
import CryptoKit

func checkEditor() throws {
    guard let screen = NSScreen.main, let context = bitmap(1200,1650), let image = context.makeImage() else {
        throw CaptureError.screen
    }
    let e = Editor(image,scale: 2,screen: screen)
    e.window.contentView?.layoutSubtreeIfNeeded()
    precondition(e.scroll.frame.width > 300 && e.scroll.frame.height > 100, "editor bounds")
    precondition(e.tools.segmentCount == 9 && e.copyButton.isEnabled, "initial controls")
    e.canvas.candidates = [CGRect(x: 10,y: 20,width: 40,height: 60)]
    e.canvas.update()
    precondition(!e.copyButton.isEnabled && !e.saveButton.isEnabled && !e.reader.isEnabled, "review gate")
    e.autoCover()
    precondition(e.canvas.marks.count == 1 && e.copyButton.isEnabled, "accept candidates")
    e.window.close()
    print("PASS: editor layout, controls and review interlock")
}

// 用合成画面走一遍框选流程：悬停识别、单击选中、标注、移动选区、导出、截图库存取。
// 传入环境变量 CAPTURE_RENDER_DIR 时把界面渲染成 PNG 供人工查看。
func checkOverlay() throws {
    let size = CGSize(width: 1000, height: 640)
    guard let context = bitmap(2000, 1280) else { throw CaptureError.bitmap }
    context.setFillColor(CGColor(gray: 0.82, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 2000, height: 1280))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 200, y: 1280-840, width: 1100, height: 640))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    ("示例窗口  Sample window 2026" as NSString).draw(at: NSPoint(x: 260, y: 1280-300),
        withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    let image = context.makeImage()!
    let info: (CGRect, String, Int) -> [String: Any] = { rect, owner, layer in
        [kCGWindowBounds as String: rect.dictionaryRepresentation, kCGWindowOwnerPID as String: pid_t(1),
         kCGWindowLayer as String: layer, kCGWindowOwnerName as String: owner]
    }
    let windows = Detect.targets([info(CGRect(x: 0, y: 0, width: 1000, height: 640), "Dock", 20),
                                  info(CGRect(x: 1100, y: 100, width: 550, height: 320), "示例应用", 0),
                                  info(CGRect(x: 1000, y: 0, width: 1000, height: 640), "背景应用", 0)],
                                 display: CGRect(x: 1000, y: 0, width: 1000, height: 640))
    precondition(windows.map(\.name) == ["示例应用", "背景应用"], "window filtering")
    precondition(windows[0].rect == CGRect(x: 100, y: 100, width: 550, height: 320), "display-local geometry")

    let view = OverlayView(size: size, image: image, scale: 2, windows: windows, origin: .zero)
    let panel = OverlayPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                             backing: .buffered, defer: false)
    panel.contentView = view
    func render(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"],
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }
    // 取色：复制的是卡片上显示的格式，Shift 切换。
    let format = UserDefaults.standard.object(forKey: "colorRGB")
    defer { UserDefaults.standard.set(format, forKey: "colorRGB") }
    UserDefaults.standard.set(false, forKey: "colorRGB")
    let shift = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: .shift, timestamp: 0,
        windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56)!
    let white = CGPoint(x: 300, y: 350)
    precondition(view.colorText(at: white) == "#FFFFFF", "hex")
    view.flagsChanged(with: shift)
    precondition(view.colorText(at: white) == "rgb(255, 255, 255)", "rgb")
    view.track(CGPoint(x: 700, y: 500))
    try render("hover-rgb.png")
    view.flagsChanged(with: shift)
    view.track(CGPoint(x: 300, y: 250))
    try render("hover.png")
    var outcome: Outcome?
    view.done = { outcome = $0 }
    view.select(windows[0].rect)
    precondition(view.selection == windows[0].rect && view.canvas != nil && view.toolbar != nil, "inline editor")
    precondition(view.sourceName == "示例应用", "source app name")
    view.perform(.tool(.rectangle))
    let canvas = view.canvas!
    canvas.commit(Mark(tool: .rectangle, color: .systemRed, line: 6,
                       points: [CGPoint(x: 80, y: 80), CGPoint(x: 600, y: 260)]))
    canvas.commit(Mark(tool: .arrow, color: .systemRed, line: 6,
                       points: [CGPoint(x: 900, y: 500), CGPoint(x: 620, y: 280)]))
    canvas.commit(Mark(tool: .number, color: .systemBlue, line: 6, points: [CGPoint(x: 80, y: 80)], label: "1"))
    canvas.commit(Mark(tool: .text, color: .systemRed, line: 6, points: [CGPoint(x: 100, y: 400)], label: "这里有问题"))
    precondition(canvas.marks[0].hit(CGPoint(x: 80, y: 170), slop: 8), "edge hit")
    precondition(!canvas.marks[0].hit(CGPoint(x: 300, y: 170), slop: 8), "hollow interior")
    try render("annotate.png")
    view.perform(.undo); precondition(canvas.marks.count == 3, "undo")
    view.perform(.redo); precondition(canvas.marks.count == 4, "redo")
    view.perform(.confirm)
    guard case .copy(let result)? = outcome else { preconditionFailure("confirm") }
    precondition(result.width == 1100 && result.height == 640, "export is native resolution")
    if let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"] {
        try png(result).write(to: URL(fileURLWithPath: folder).appendingPathComponent("export.png"))
    }

    // 截图库：保存、列出、缩略图。只用临时目录。
    let real = Store.root
    Store.root = FileManager.default.temporaryDirectory.appendingPathComponent("capture-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: Store.root); Store.root = real }
    let first = try Store.save(png(result), app: "A/B")
    let second = try Store.save(png(result), app: "A/B")
    let tall = try Store.save(png(result), app: "浏览器", tag: "长图")
    precondition(first != second && first.lastPathComponent.contains("A-B"), "unique safe names")
    let items = Store.list()
    precondition(items.count == 3 && items.filter { $0.kind == .long }.map { $0.url.lastPathComponent }
        == [tall.lastPathComponent], "library listing")
    precondition(Store.thumbnail(items[0]) != nil, "thumbnail")

    let library = Library()
    library.window.contentView?.layoutSubtreeIfNeeded()
    precondition(library.shown.count == 3, "library window")
    library.window.close()
    precondition(TextReader.join(["本地", "识别", "OCR", "test", "完成"]) == "本地识别OCR test完成", "CJK join")
    // 走一遍真实的「完成截图」代码，确认图片进了剪贴板。
    clipboard = NSPasteboard.withUniqueName()
    defer { clipboard.releaseGlobally(); clipboard = .general }
    guard let screen = NSScreen.main, let big = bitmap(3456, 2234)?.makeImage() else { throw CaptureError.screen }
    let worker = App()
    worker.exitsWhenIdle = false
    for (label, shot) in [("selection", result), ("full screen", big)] {
        clipboard.clearContents()
        let began = Date()
        worker.finish(.copy(shot), name: "自检", screen: screen, area: nil)
        while clipboard.data(forType: .png) == nil && Date().timeIntervalSince(began) < 5 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        let pasted = clipboard.data(forType: .png).flatMap { NSBitmapImageRep(data: $0) }
        precondition(pasted?.pixelsWide == shot.width && pasted?.pixelsHigh == shot.height, "copy on finish")
        precondition(NSImage(pasteboard: clipboard) != nil, "readable as image")
        print("clipboard ready \(Int(Date().timeIntervalSince(began)*1000)) ms after finishing (\(label))")
    }
    // 贴图：多张、拖动、缩放、几种关闭方式。窗口放在屏幕外，自检时不打扰桌面。
    for i in 0..<4 {
        worker.finish(.pin(result), name: "自检", screen: screen,
                      area: CGRect(x: -20000 - CGFloat(i)*700, y: 0, width: 550, height: 320))
    }
    let pins = worker.pins
    precondition(pins.count == 4 && pins.allSatisfy { $0.panel.isVisible && $0.panel.level == .floating },
                 "several pins at once")
    precondition(Set(pins.map { $0.panel.frame.minX }).count == 4, "independent positions")
    func mouse(_ type: NSEvent.EventType, _ pin: Pin, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: 100, y: 100), modifierFlags: [], timestamp: 0,
                           windowNumber: pin.panel.windowNumber, context: nil, eventNumber: 0,
                           clickCount: clicks, pressure: 1)!
    }
    let target = pins[0]
    let start = target.panel.frame
    var pointer = CGPoint(x: start.minX + 100, y: start.minY + 100)
    target.pointer = { pointer }
    target.panel.sendEvent(mouse(.leftMouseDown, target))
    pointer.x += 40; pointer.y -= 30
    target.panel.sendEvent(mouse(.leftMouseDragged, target))
    target.panel.sendEvent(mouse(.leftMouseUp, target))
    precondition(target.panel.frame.origin == CGPoint(x: start.minX + 40, y: start.minY - 30) &&
                 target.panel.frame.size == start.size, "drag moves the pin")
    func scroll(_ amount: Int32) {
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                            wheel1: amount, wheel2: 0, wheel3: 0)!
        target.scrollWheel(with: NSEvent(cgEvent: wheel)!)
    }
    scroll(60)
    let bigger = target.panel.frame.width
    precondition(bigger > start.width, "scroll up enlarges")
    scroll(-60)
    precondition(target.panel.frame.width < bigger, "scroll down shrinks")
    target.command("0"); precondition(abs(target.panel.frame.width - 550) < 1, "actual size")
    target.command("="); precondition(abs(target.zoomFactor - 1.2) < 0.01, "keyboard zoom in")
    target.command("-"); precondition(abs(target.zoomFactor - 1) < 0.01, "keyboard zoom out")
    let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                  windowNumber: target.panel.windowNumber, context: nil, characters: "\u{1b}",
                                  charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    target.keyDown(with: escape)
    precondition(worker.pins.count == 3 && !target.panel.isVisible, "Esc closes one")
    pins[1].panel.sendEvent(mouse(.leftMouseDown, pins[1], clicks: 2))
    precondition(worker.pins.count == 2, "double click closes one")
    pins[2].command("w")
    precondition(worker.pins.count == 1, "command-W closes one")
    pins[3].closeEvery()
    precondition(worker.pins.isEmpty, "close all")
    try checkHotkeys()
    try checkUpdater()
    try checkOnboarding()
    try checkFilm()
    try checkPractice()
    try checkDesign()
    try checkTextResult()
    try checkScrolling()
    try checkScrolling(sideways: true)
    try checkAnnotations()
    try checkLiveText()
    try checkDoubleClick()
    precondition(TextReader.narrow("handle（_id：7）->Bool") == "handle(_id:7)->Bool" &&
                 TextReader.narrow("注意（重要）：见下") == "注意（重要）：见下", "punctuation width")
    print("PASS: window detection, inline selection, annotation, undo, export, library storage, clipboard, pins, hotkey settings, updater, onboarding, themes, text result, scrolling capture, annotation editing, live text selection and double click")
}

// 快捷键：录入、校验、停用、恢复默认。用独立的偏好域，不影响用户设置。
func checkHotkeys() throws {
    let suite = "capture-test-\(UUID().uuidString)"
    Hotkeys.store = UserDefaults(suiteName: suite)!
    defer { Hotkeys.store.removePersistentDomain(forName: suite); Hotkeys.store = .standard }
    precondition(Hotkeys.label(for: "capture") == "⌥⌘A" && Hotkeys.label(for: "ocr") == "⌥⌘O", "defaults")
    precondition(Hotkeys.actions.prefix(Hotkeys.globalCount).map(\.id) == ["capture", "library"], "only two global keys")
    let settings = HotkeyRecorder()
    func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
        var raw = CGEventFlags()
        if flags.contains(.command) { raw.insert(.maskCommand) }
        if flags.contains(.shift) { raw.insert(.maskShift) }
        if flags.contains(.control) { raw.insert(.maskControl) }
        event.flags = raw
        settings.take(NSEvent(cgEvent: event)!)
    }
    settings.record(0)
    press(1)                                   // 只按字母：拒绝
    precondition(settings.recording == 0 && Hotkeys.label(for: "capture") == "⌥⌘A", "needs a modifier")
    press(8, .command)                         // ⌘C：拒绝
    precondition(settings.recording == 0, "common shortcut refused")
    press(1, [.control, .shift])               // ⌃⇧S
    precondition(settings.recording == nil && Hotkeys.label(for: "capture") == "⌃⇧S", "record combo")
    settings.record(2)
    press(1, [.control, .shift])
    precondition(settings.recording == 2 && Hotkeys.label(for: "ocr") == "⌥⌘O", "duplicate refused")
    press(122)                                 // F1 单独使用
    precondition(Hotkeys.label(for: "ocr") == "F1", "function key")
    settings.record(1); press(51)              // Delete：停用
    precondition(Hotkeys.get("library") == .off && Hotkeys.label(for: "library").isEmpty, "disable")
    settings.record(0); press(53)              // Esc：取消
    precondition(settings.recording == nil && Hotkeys.label(for: "capture") == "⌃⇧S", "cancel")
    for action in Hotkeys.actions { Hotkeys.set(action.id, nil) }
    precondition(Hotkeys.label(for: "capture") == "⌥⌘A" && Hotkeys.label(for: "library") == "⌥⌘E", "restore")
    settings.stop()
}

// 更新：用本地的假发布信息和现做的安装包走完检查、下载校验、替换。
func checkUpdater() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("capture-update-\(UUID().uuidString)")
    defer { try? files.removeItem(at: root) }
    func shell(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        precondition(p.terminationStatus == 0, tool)
    }
    // 做一个版本号 9.9.9 的应用并打成 DMG。
    let stage = root.appendingPathComponent("stage")
    let app = stage.appendingPathComponent("CaptureAnything.app/Contents/MacOS")
    try files.createDirectory(at: app, withIntermediateDirectories: true)
    try files.copyItem(atPath: "/usr/bin/true", toPath: app.appendingPathComponent("CaptureAnything").path)
    let info: NSDictionary = ["CFBundleIdentifier": Updater.identifier, "CFBundleExecutable": "CaptureAnything",
                              "CFBundleShortVersionString": "9.9.9", "CFBundlePackageType": "APPL"]
    precondition(info.write(to: stage.appendingPathComponent("CaptureAnything.app/Contents/Info.plist"), atomically: true))
    try shell("/usr/bin/codesign", ["--force", "--sign", "-", stage.appendingPathComponent("CaptureAnything.app").path])
    let dmg = root.appendingPathComponent("new.dmg")
    try shell("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", stage.path, "-format", "UDZO", dmg.path])
    let digest = SHA256.hash(data: try Data(contentsOf: dmg)).map { String(format: "%02x", $0) }.joined()

    // 签名用临时密钥；发布用的私钥不在这里。
    let author = Curve25519.Signing.PrivateKey(), stranger = Curve25519.Signing.PrivateKey()
    let key = author.publicKey.rawRepresentation.base64EncodedString()
    func signed(_ who: Curve25519.Signing.PrivateKey) throws -> URL {
        let url = root.appendingPathComponent("\(UUID().uuidString).sig")
        try Data((who.signature(for: Data(contentsOf: dmg)).base64EncodedString() + "\n").utf8).write(to: url)
        return url
    }
    func feed(_ digest: String, _ proof: URL?) throws -> URL {
        let sig: [[String: Any]] = proof.map {
            [["name": "x" + Updater.suffix + ".sig", "browser_download_url": $0.absoluteString]] } ?? []
        let json: [String: Any] = ["tag_name": "v9.9.9", "body": "notes", "html_url": "https://example.invalid/r",
            // 另一种芯片的包排在前面，必须被忽略。
            "assets": [["name": "x" + (Updater.suffix == "-intel.dmg" ? "-apple-silicon.dmg" : "-intel.dmg"),
                        "browser_download_url": "https://example.invalid/wrong.dmg", "digest": "sha256:0"],
                       ["name": "x" + Updater.suffix, "browser_download_url": dmg.absoluteString,
                        "digest": "sha256:" + digest]] + sig]
        let url = root.appendingPathComponent("\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        return url
    }
    func wait<T>(_ work: @escaping () async throws -> T) -> Result<T, Error> {
        var result: Result<T, Error>?
        Task { @MainActor in
            do { result = .success(try await work()) } catch { result = .failure(error) }
        }
        while result == nil { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        return result!
    }
    precondition(Updater.newer("0.10.0", than: "0.9.1") && !Updater.newer("0.3.0", than: "0.3.0"), "version order")
    let mine = try signed(author)
    let good = try feed(digest, mine), bad = try feed(String(repeating: "0", count: 64), mine)
    func check(_ feed: URL, _ installed: String = "0.3.0") throws -> Release? {
        try wait { try await Updater.check(from: feed, installed: installed, trust: { _ in true }) }.get()
    }
    let found = try check(good)!
    precondition(found.version == "9.9.9" && found.sha256 == digest && found.asset == dmg, "asset for this chip")
    let latest = try check(good, "9.9.9")
    precondition(latest == nil, "up to date")
    if case .success = wait({ try await Updater.check(from: good, installed: "0.3.0") }) {
        preconditionFailure("only official links are accepted")
    }
    let tampered = try check(bad)!
    if case .success = wait({ try await Updater.download(tampered, key: key) }) { preconditionFailure("digest must match") }
    // 校验值对得上、但不是作者签的，或者根本没签：都不能装。
    let forged = try check(feed(digest, signed(stranger)))!, unsigned = try check(feed(digest, nil))!
    for release in [forged, unsigned] {
        if case .success = wait({ try await Updater.download(release, key: key) }) { preconditionFailure("signature must match") }
    }
    precondition(Updater.installable(found, key: key) && !Updater.installable(unsigned, key: key)
                 && !Updater.installable(found, key: ""), "no automatic install without a signature and a key")

    let target = root.appendingPathComponent("Applications/CaptureAnything.app")
    try files.createDirectory(at: target.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    let file = try wait { try await Updater.download(found, key: key) }.get()
    defer { try? files.removeItem(at: file) }
    precondition((try? Updater.install(file, over: target, version: "9.9.8", installed: "0.3.0")) == nil,
                 "version must match the release")
    // 换下来的假应用留在临时目录，不能丢进用户的废纸篓。
    let retired = root.appendingPathComponent("retired.app")
    try Updater.install(file, over: target, version: "9.9.9", installed: "0.3.0") {
        try files.moveItem(at: $0, to: retired)
        return retired
    }
    precondition(files.fileExists(atPath: retired.path), "old copy retired")
    let now = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))
    precondition(now?["CFBundleShortVersionString"] as? String == "9.9.9", "replaced")
    precondition(!Updater.replaceable(URL(fileURLWithPath: "/Volumes/x/CaptureAnything.app")), "not from a disk image")
    let about = About()
    precondition(about.version.stringValue.contains(Updater.current), "about version")
    about.window.close()
}

// 引导与授权面板：翻页、跳过、续接，拖动内容是应用本身，授权探针能运行。
func checkOnboarding() throws {
    let suite = "capture-test-\(UUID().uuidString)"
    Welcome.store = UserDefaults(suiteName: suite)!
    defer { Welcome.store.removePersistentDomain(forName: suite); Welcome.store = .standard }
    let app = URL(fileURLWithPath: "/Applications/CaptureAnything.app")
    func render(_ window: NSWindow, _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"],
              let view = window.contentView else { return }
        // 离屏渲染没有窗口底色，固定成浅色外观避免白字白底。
        window.appearance = NSAppearance(named: .aqua)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.white.cgColor
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }
    precondition(!Welcome.done, "fresh install shows the guide")
    let guide = Welcome(app: app)
    precondition(guide.page == 0, "starts at the beginning")
    for page in 0...Welcome.practicePage {
        guide.go(page)
        try render(guide.window, "welcome-\(page).png")
    }
    // 引导固定素白配玫红：换哪款主题，每一页都一模一样。
    let themes = Theme.store, plain = "capture-test-\(UUID().uuidString)"
    Theme.store = UserDefaults(suiteName: plain)!
    defer { Theme.store.removePersistentDomain(forName: plain); Theme.store = themes }
    for page in 0...Welcome.practicePage {
        var looks = Set<Data>()
        for skin in Skin.allCases { autoreleasepool {
            Theme.skin = skin
            let dressed = Welcome(app: app, startAt: page), view = dressed.window.contentView!
            if page == Welcome.practicePage { dressed.go(page) }
            precondition(dressed.page == page && dressed.window.backgroundColor.hex == 0xffffff && dressed.window.appearance?.name == .aqua, "always white")
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            looks.insert(rep.tiffRepresentation!)
            dressed.practice.stop()
        } }
        precondition(looks.count == 1, "page \(page) ignores the theme")
    }
    Theme.skin = .rose
    print("PASS: the guide looks the same in every theme")
    // 还没授权时，右下角的大按钮就是授权，点它不会翻页或关窗；绕开要点旁边的小字。
    if !guide.granted {
        var asked = 0, left = false
        guide.authorize = { asked += 1 }
        guide.closed = { left = true }
        for page in [Welcome.permissionPage, Welcome.lastPage] { guide.go(page); guide.forward(); precondition(guide.page == page, "asks first") }
        precondition(asked == 2 && !left, "the main button asks for the permission")
        guide.go(Welcome.permissionPage)
        guide.bypass()
        precondition(guide.page == Welcome.lastPage && asked == 2, "granting later is fine")
        guide.permissionGranted()
        guide.go(Welcome.permissionPage)
        guide.forward()
        precondition(guide.page == Welcome.lastPage && asked == 2, "once allowed it is Next again")
        guide.closed = nil
    }
    guide.go(Welcome.permissionPage)
    // 模拟系统要求重开应用：窗口没有被用户关闭，下次从授权页继续。
    let resumed = Welcome(app: app)
    precondition(resumed.page == Welcome.permissionPage && !Welcome.done, "resume after relaunch")
    var closed = false
    resumed.closed = { closed = true }
    resumed.skip()
    precondition(closed && Welcome.done, "skip ends the guide")
    precondition(Welcome.temporary(URL(fileURLWithPath: "/Volumes/CaptureAnything/CaptureAnything.app")) &&
                 !Welcome.temporary(app), "disk image detection")

    let permission = PermissionGuide(.screen, app: app)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.writeObjects([permission.drag.writer])
    let dragged = board.readObjects(forClasses: [NSURL.self])?.first as? URL
    precondition(dragged?.standardizedFileURL.path == app.path, "drag carries the app bundle")
    try render(permission.panel, "permission.png")
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 870)
    let below = PermissionGuide.origin(below: CGRect(x: 300, y: 100, width: 700, height: 500),
                                       size: CGSize(width: 420, height: 190), screen: screen, primaryHeight: 900)
    precondition(below == CGPoint(x: 560, y: 102), "panel sits under System Settings, got \(below)")
    let crowded = PermissionGuide.origin(below: CGRect(x: 300, y: 100, width: 700, height: 760),
                                         size: CGSize(width: 420, height: 190), screen: screen, primaryHeight: 900)
    precondition(crowded.y == 52, "stays on screen when there is no room below")

    var answered: Bool?
    Permission.screen.probe { answered = $0 }
    let began = Date()
    while answered == nil && Date().timeIntervalSince(began) < 10 {
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
    precondition(answered != nil, "permission probe answers")
}

/// 上手短片：翻到就放，没看完不会被习惯性点过去，离开就停。全程静音，不出声。
func checkFilm() throws {
    guard Bundle.main.url(forResource: "Guide", withExtension: "mp4") != nil else { print("SKIP: no film in this bundle"); return }
    let suite = "capture-test-\(UUID().uuidString)"
    Welcome.store = UserDefaults(suiteName: suite)!
    defer { Welcome.store.removePersistentDomain(forName: suite); Welcome.store = .standard }
    let guide = Welcome(app: URL(fileURLWithPath: "/Applications/CaptureAnything.app"))
    let film = guide.film!
    film.player.isMuted = true
    precondition(!film.playing, "silent until the window is on screen")
    guide.window.alphaValue = 0
    guide.window.orderFrontRegardless()
    func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(20)
        while !done() && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        if !done() { print("TIMEOUT: \(what) · \(film.time)/\(film.length) rate=\(film.player.rate) \(String(describing: film.player.currentItem?.error))") }
        precondition(done(), what)
    }
    func click(_ x: CGFloat, _ y: CGFloat) {   // 从左上角量
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guide.window.sendEvent(NSEvent.mouseEvent(with: type, location: film.convert(CGPoint(x: x, y: film.bounds.maxY - y), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: guide.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
    }
    wait("the film loads") { film.length > 0 }
    precondition((55...80).contains(film.length), "about a minute: \(film.length)")
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        guide.go(Welcome.filmPage)
        precondition(film.playing, "plays when its page opens")
    } else { film.play() }
    wait("the film moves") { film.time > 0.5 }
    wait("the picture follows") { film.shown.map { $0 > 0.3 && abs($0 - film.time) < 0.5 } ?? false }
    func layers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(layers) }
    precondition(!layers(film.layer!).contains { $0 is AVPlayerLayer }, "no separate video layer: it shows a black outline on screen")
    let main = guide.window.contentView!.subviews.compactMap { $0 as? ThemedButton }.first { $0.frame.maxX == 830 }!
    guide.forward()
    precondition(guide.page == Welcome.filmPage && !main.primary && main.keyEquivalent.isEmpty, "can't be clicked past by habit")
    click(400, 225)
    precondition(!film.playing, "a click pauses")
    click(24 + 752*0.75, 438)
    wait("the progress bar seeks") { abs(film.time - film.length*0.75) < 0.5 }
    wait("the paused picture follows the seek") { film.shown.map { abs($0 - film.time) < 0.1 } ?? false }
    click(768, 32)
    precondition(!film.player.isMuted, "the speaker turns the sound on"); film.player.isMuted = true
    click(400, 225)
    precondition(film.playing, "a click resumes")
    precondition(!guide.summon() && !film.playing, "a real capture silences it")
    film.play()
    guide.go(Welcome.permissionPage)
    precondition(!film.playing && film.isHidden, "leaving the page stops it")
    guide.go(Welcome.filmPage)
    film.seek(to: film.length - 0.4)
    film.play()
    wait("it is watched to the end") { film.watched }
    precondition(main.primary && main.keyEquivalent == "\r" && !film.playing, "Next lights up at the end")
    guide.forward()
    precondition(guide.page == Welcome.permissionPage, "and goes on")
    guide.restart()
    wait("it starts over") { film.playing && film.time < 5 }
    guide.skip()
    precondition(!film.playing && Welcome.done, "closing silences it")
    weak var gone: Film?
    autoreleasepool { let other = Film(); gone = other; other?.player.isMuted = true; other?.play(); RunLoop.current.run(until: Date().addingTimeInterval(0.3)); other?.pause() }
    wait("a closed film is released") { gone == nil }
    // 从授权页打开用不着短片，翻回去才准备，而且只准备一次。
    let later = Welcome(app: URL(fileURLWithPath: "/Applications/CaptureAnything.app"), startAt: Welcome.permissionPage)
    precondition(later.film == nil, "no video until its page opens")
    later.go(Welcome.filmPage)
    let made = later.film
    precondition(made != nil && !made!.isHidden, "the video is there on its page")
    later.go(Welcome.permissionPage); later.go(Welcome.filmPage)
    precondition(later.film === made, "the same video when paging back")
    print("PASS: getting started film plays, pauses, seeks and ends")
}

/// 动手练习：用真实的鼠标、键盘事件从头走到尾。不碰剪贴板和截图库，走错、放弃、跳过都能接着来。
func checkPractice() throws {
    let suite = "capture-test-\(UUID().uuidString)", before = Language.forced, real = Store.root
    Welcome.store = UserDefaults(suiteName: suite)!
    Store.root = FileManager.default.temporaryDirectory.appendingPathComponent("capture-practice-\(UUID().uuidString)")
    let board = NSPasteboard.withUniqueName(), usual = clipboard
    clipboard = board
    defer {
        Welcome.store.removePersistentDomain(forName: suite); Welcome.store = .standard
        clipboard = usual; board.releaseGlobally()
        Language.forced = before; Store.root = real
    }
    let copies = board.changeCount
    func render(_ guide: Welcome, _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"], let view = guide.window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.wantsLayer = true
        view.layer?.backgroundColor = Theme.ink.bg.cgColor
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(Language.chinese ? "zh" : "en")-\(name).png"))
    }
    for chinese in [true, false] {
        Language.forced = chinese
        let guide = Welcome(app: URL(fileURLWithPath: "/Applications/CaptureAnything.app"), startAt: Welcome.practicePage)
        let practice = guide.practice
        // 窗口不显示就收不到鼠标事件；透明着放，不打扰屏幕。
        guide.window.alphaValue = 0
        guide.window.orderFrontRegardless()
        func wait(_ what: String, _ done: () -> Bool) {
            let limit = Date().addingTimeInterval(30)   // 云端的 Intel 机器识别文字很慢
            while !done() && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
            if !done() { print("TIMEOUT: \(what) · step=\(practice.step) note=\(practice.note) offset=\(practice.page.offset) rows=\(practice.session?.rows ?? -1) \(practice.session?.caption.stringValue ?? "")") }
            precondition(done(), what)
        }
        func send(_ type: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1) {
            guide.window.sendEvent(NSEvent.mouseEvent(with: type, location: practice.convert(p, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: guide.window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
        }
        func drag(_ a: CGPoint, _ b: CGPoint) {
            send(.leftMouseDown, a)
            for t in [0.3, 0.7, 1] as [CGFloat] { send(.leftMouseDragged, CGPoint(x: a.x + (b.x-a.x)*t, y: a.y + (b.y-a.y)*t)) }
            send(.leftMouseUp, b)
        }
        func key(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: guide.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code)!
            if !guide.window.performKeyEquivalent(with: event) { guide.window.firstResponder?.keyDown(with: event) }
        }
        // 每次换文字都看一眼放不放得下，两种语言长短不同。
        func fits() {
            for case let label as NSTextField in guide.window.contentView!.subviews where !label.isHidden {
                let need = label.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: label.frame.width, height: 1000))
                let fine = need.height <= label.frame.height + 1 && (label.maximumNumberOfLines != 1 || need.width <= label.frame.width)
                    && (label.lineBreakMode != .byTruncatingTail || label.attributedStringValue.size().width <= label.frame.width - 4)
                if !fine { print("CUT OFF: \(label.stringValue)") }
                precondition(fine, "guide text is cut off")
            }
            let row = guide.window.contentView!.subviews.filter { $0 is NSButton && !$0.isHidden }.map { $0 as! NSButton }
            for (i, a) in row.enumerated() {
                let fine = Draw.width(a.title, 13, .semibold) <= a.frame.width - 12 && row[(i+1)...].allSatisfy { !$0.frame.intersects(a.frame) }
                if !fine { print("BUTTON: \(a.title) \(a.frame)") }
                precondition(fine, "guide buttons fit side by side")
            }
            // 绕开用的小字紧挨着右边那组按钮，不飘在中间。
            let group = row.filter { $0 is ThemedButton }.map(\.frame.minX).min()!
            precondition(row.allSatisfy { $0 is ThemedButton || $0.frame.minX < 40 || abs(group - $0.frame.maxX - 10) < 1 }, "the skip link sits beside the buttons")
            // 大按钮总在右下角；没做完的步骤不亮，回车也不归它。
            let main = row.first { $0.frame.maxX == 830 } as! ThemedButton
            let waiting = guide.page == Welcome.practicePage && !practice.paused || guide.page == Welcome.filmPage && guide.film?.watched == false
            precondition(main.primary == !waiting && (main.keyEquivalent == "\r") == (main.primary && practice.overlay == nil),
                         "the main button lights up when the step is done")
        }
        /// 没做完：点大按钮留在原地，只说还差什么。
        func stay(_ step: Practice.Step) {
            guide.forward()
            precondition(guide.page == Welcome.practicePage && practice.step == step && !practice.paused
                         && !practice.note.isEmpty && !practice.note.hasPrefix("✓"), "\(step) can't be passed by habit")
        }
        /// 做成了：停在这一步等人看清，点大按钮才走。
        func move(_ from: Practice.Step, _ to: Practice.Step) {
            precondition(practice.step == from && practice.paused && practice.note.hasPrefix("✓"), "\(from) is done: \(practice.step) \(practice.note)")
            guide.forward()
            precondition(practice.step == to && !practice.paused && practice.note.isEmpty, "\(to) comes next")
        }
        let describe = practice.changed
        practice.changed = { describe?(); fits() }
        for page in [Welcome.filmPage, Welcome.permissionPage, Welcome.lastPage, Welcome.practicePage] { guide.film?.player.isMuted = true; guide.go(page); fits() }
        precondition(practice.step == .summon && practice.idle && !practice.isHidden, "starts by asking for the shortcut")
        precondition(!guide.summon(), "a guide in the background leaves the shortcut alone")
        try render(guide, "1-summon")
        stay(.summon)
        try render(guide, "1-nudge")
        practice.summon()
        precondition(practice.overlay != nil, "the shortcut opens the capture view")
        try render(guide, "1-summoned")
        move(.summon, .frame)
        stay(.frame)

        // 框小了不算；右键重来，再单击窗口。
        practice.overlay!.track(CGPoint(x: 400, y: 200))
        try render(guide, "2-frame")
        drag(CGPoint(x: 200, y: 130), CGPoint(x: 260, y: 160))
        precondition(practice.step == .frame && !practice.paused && !practice.note.isEmpty && !practice.note.hasPrefix("✓"), "a small area gets a hint")
        send(.rightMouseDown, CGPoint(x: 230, y: 145))
        precondition(practice.overlay?.selection == nil, "right-click starts over")
        send(.leftMouseDown, CGPoint(x: 400, y: 200)); send(.leftMouseUp, CGPoint(x: 400, y: 200))
        precondition(practice.paused && practice.overlay?.selection == Illustration.window, "one click frames the window")
        try render(guide, "2-framed")
        // 做成之后又撤掉，就不算做成。
        send(.rightMouseDown, CGPoint(x: 400, y: 200))
        precondition(practice.step == .frame && !practice.paused && practice.note.isEmpty, "undoing it takes the tick back")
        send(.leftMouseDown, CGPoint(x: 400, y: 200)); send(.leftMouseUp, CGPoint(x: 400, y: 200))
        move(.frame, .text)
        stay(.text)

        wait("text is recognised") { practice.overlay?.live?.isEmpty == false }
        try render(guide, "3-text")
        let line = Illustration.sentence
        drag(CGPoint(x: line.minX + 4, y: line.midY), CGPoint(x: line.minX + 190, y: line.midY))
        precondition(practice.step == .text && practice.paused && practice.note.hasPrefix("✓"), "dragging over text counts: \(practice.note)")
        try render(guide, "3-copied")

        // 刚划过文字时 Esc 只作解释；再按才是放弃。做完的不用重做，再呼出来就是下一步。
        key("\u{1b}", 53)
        precondition(practice.step == .text && practice.paused && practice.overlay?.pickedText == "", "leaving with copied text is explained")
        key("\u{1b}", 53)
        precondition(practice.idle && practice.paused && practice.overlay == nil, "Esc discards but keeps the step")
        practice.summon()
        precondition(practice.step == .draw && !practice.paused && practice.overlay?.selection == Illustration.window, "a finished step stays finished")
        // 没做完的，再呼出来还在这一步。
        key("\u{1b}", 53)
        precondition(practice.idle && practice.step == .draw && !practice.paused, "Esc keeps an unfinished step")
        stay(.draw)
        try render(guide, "4-discarded")
        practice.summon()
        precondition(practice.step == .draw && practice.overlay?.selection == Illustration.window, "and it resumes there")
        // 回车和其他出口都不会提前结束练习。
        key("\r", 36)
        for action in [ToolbarAction.ocr, .record, .pin, .save] { practice.overlay!.perform(action) }
        precondition(practice.step == .draw && !practice.paused && practice.overlay != nil && practice.result == nil, "other exits only explain themselves")
        stay(.draw)
        try render(guide, "4-draw")
        key("1", 18)
        drag(CGPoint(x: 165, y: 112), CGPoint(x: 420, y: 152))
        precondition(practice.paused && practice.overlay!.canvas!.marks.count == 1, "drawing counts")
        try render(guide, "4-drawn")
        // 回车也能往下走，画好的留着。
        key("\r", 36)
        precondition(practice.step == .mask && !practice.paused && practice.overlay!.canvas!.marks.count == 1, "Return goes on with the same picture")
        stay(.mask)

        // 只盖住电话不算完。
        key("9", 25)
        let phone = Illustration.secrets[0].insetBy(dx: -4, dy: -4)
        drag(phone.origin, CGPoint(x: phone.maxX, y: phone.maxY))
        precondition(practice.step == .mask && !practice.paused && !practice.note.hasPrefix("✓") && !practice.note.isEmpty, "one of two is not enough")
        key("z", 6, .command)
        precondition(practice.overlay!.canvas!.marks.count == 1, "undo works here too")
        key("m", 46)
        let hint = practice.note
        wait("masks are proposed") { practice.overlay?.canvas?.reviewing == true }
        precondition(practice.step == .mask && !practice.paused && practice.note != hint, "proposals have to be confirmed")
        stay(.mask)
        try render(guide, "5-mask")
        key("\r", 36)
        precondition(practice.step == .mask && practice.paused && practice.overlay != nil, "Return confirms the masks, nothing else: \(practice.note)")
        try render(guide, "5-masked")
        // 遮好了又撤掉，不能还说遮好了。
        let covers = practice.overlay!.canvas!.marks.count
        key("z", 6, .command)
        precondition(practice.overlay!.canvas!.marks.count < covers && !practice.paused && !practice.note.hasPrefix("✓"), "undone masks don't count")
        key("z", 6, [.command, .shift])
        precondition(practice.overlay!.canvas!.marks.count == covers, "redo brings them back")
        move(.mask, .finish)
        stay(.finish)
        try render(guide, "6-finish")
        key("\r", 36)
        precondition(practice.step == .finish && practice.paused && practice.overlay == nil && !practice.idle, "Return finishes and shows the image")
        try render(guide, "6-finished")
        move(.finish, .paste)
        stay(.paste)
        let read = try TextReader.read(practice.result!)
        precondition(practice.result!.width == Int(Illustration.window.width)*2 && !read.contains("13800138000") && !read.contains("demo@"),
                     "the copied image has no secrets: \(read)")
        try render(guide, "7-paste")
        key("v", 9, .command)
        precondition(practice.paused, "⌘V pastes")
        try render(guide, "7-pasted")

        move(.paste, .scroll)
        precondition(practice.overlay?.selection == practice.page.frame, "the page is framed already")
        stay(.scroll)
        try render(guide, "8-scroll")
        key("l", 37)
        guard let session = practice.session else { preconditionFailure("scrolling starts") }
        wait("first frame") { session.rows > 0 }
        stay(.scroll)
        precondition(practice.session === session, "a running capture goes on")
        // 没滚就点完成：重来一次。
        session.finish()
        precondition(practice.session == nil && !practice.paused && practice.overlay != nil, "nothing scrolled, try again")
        key("l", 37)
        let again = practice.session!
        wait("first frame again") { again.rows > 0 }
        try render(guide, "8-scrolling")
        // 使劲滚：限速之后也接得上。
        let bottom = LongPage.length - practice.page.bounds.height
        wait("the page scrolls to the end") {
            practice.page.roll(400, at: ProcessInfo.processInfo.systemUptime)
            return practice.page.offset == bottom && again.rows == Int(LongPage.length)*2
        }
        again.finish()
        wait("the long image arrives") { practice.paused }
        precondition(practice.result?.height == Int(LongPage.length)*2, "every row is there: \(practice.result?.height ?? 0)")
        try render(guide, "8-scrolled")
        guide.forward()
        precondition(guide.page == Welcome.lastPage && practice.isHidden, "practice leads to the summary")
        fits()
        try render(guide, "9-summary")
        guide.permissionGranted()
        fits()
        try render(guide, "9-summary-granted")

        // 每一步都能跳过；长图进行到一半关窗也不留东西。
        guide.go(Welcome.practicePage)
        for step in Practice.Step.allCases {
            precondition(practice.step == step && !practice.paused, "skipping goes one step at a time")
            guide.bypass()
        }
        precondition(guide.page == Welcome.lastPage, "skipping reaches the summary")
        guide.go(Welcome.practicePage)
        practice.go(.scroll)
        practice.overlay!.perform(.scroll)
        let left = practice.session!
        Language.chinese.toggle()
        precondition(practice.session == nil && practice.step == .scroll && practice.overlay != nil, "switching language restarts the step")
        practice.overlay!.perform(.scroll)
        guide.skip()
        precondition(practice.session == nil && practice.overlay == nil && !left.hud.isVisible && Welcome.done, "closing cleans up")
        Welcome.done = false
    }
    precondition(board.changeCount == copies && Store.list().isEmpty, "practice leaves the clipboard and the library alone")
    print("PASS: hands-on practice, step by step, in both languages")
}

// 外观：四款皮肤、框选颜色、主窗口的两个页面。用独立偏好域。
func checkDesign() throws {
    let suite = "capture-test-\(UUID().uuidString)"
    let real = Store.root
    Theme.store = UserDefaults(suiteName: suite)!
    Store.root = FileManager.default.temporaryDirectory.appendingPathComponent("capture-design-\(UUID().uuidString)")
    defer {
        Theme.store.removePersistentDomain(forName: suite); Theme.store = .standard
        try? FileManager.default.removeItem(at: Store.root); Store.root = real
    }
    precondition(Theme.skin == .rose && Theme.frameChoice == nil && Theme.frameColor.hex == 0xd1244f, "defaults")
    for (i, name) in ["周报 浏览器", "会议纪要", "设计稿"].enumerated() {
        let c = bitmap(640, 400)!
        c.setFillColor(rgb([0xfff0f5, 0xe5f3fa, 0xe5f5ee][i]).cgColor); c.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 60, y: 60, width: 520, height: 260))
        try Store.save(png(c.makeImage()!), app: name, tag: i == 2 ? "长图" : "")
    }
    let library = Library()
    func render(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"],
              let view = library.window.contentView else { return }
        // 缩略图在后台生成，渲染前等一下。
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }
    library.window.contentView?.layoutSubtreeIfNeeded()
    precondition(library.shown.count == 3, "library lists files")

    // 侧栏和设置页用合成的鼠标事件走一遍点击路径。
    library.window.makeKeyAndOrderFront(nil)
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    let root = library.window.contentView!
    func click(_ view: NSView, _ point: CGPoint) {
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: library.window.windowNumber, context: nil, eventNumber: 0,
                               clickCount: 1, pressure: 1)!
        }
        // 测试进程不是前台应用，window.sendEvent 会把首击当作激活窗口；直接交给命中的视图，走响应链。
        let target = root.superview!.hitTest(view.convert(point, to: nil))!
        target.mouseDown(with: event(.leftMouseDown))
    }
    let grid = root.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSCollectionView }.first!
    // 列表点选依赖 key 窗口，测试进程拿不到，这里只验证选中后的外观。
    grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
    try render("library-selected.png")
    let sidebar = root.subviews.first { $0.frame.width == 198 }!
    click(sidebar, CGPoint(x: 80, y: 199))
    precondition(library.filter == 2, "clicking the sidebar filters")
    click(sidebar, CGPoint(x: 80, y: sidebar.bounds.height - 35))
    precondition(library.showingSettings, "clicking 设置 opens the page")
    try render("settings-click.png")
    // 点击区域在绘制时登记，离屏的测试窗口要先画一遍。
    library.settings.cacheDisplay(in: library.settings.bounds,
                                  to: library.settings.bitmapImageRepForCachingDisplay(in: library.settings.bounds)!)
    let width = library.settings.bounds.width
    let tile = (width - 90) / 4
    click(library.settings, CGPoint(x: 30 + 3*(tile + 10) + tile/2, y: 88))
    precondition(Theme.skin == .pine, "clicking a skin card applies it")
    Theme.skin = .rose
    library.showLibrary()
    library.choose(2); precondition(library.shown.count == 1 && library.filter == 2, "long screenshot filter")
    library.choose(0)
    try render("library.png")
    library.showSettings()
    precondition(library.showingSettings, "settings page")
    try render("settings.png")
    if let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"],
       let rep = library.settings.bitmapImageRepForCachingDisplay(in: library.settings.bounds) {
        library.settings.cacheDisplay(in: library.settings.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("settings-full.png"))
    }
    library.window.setContentSize(library.window.minSize)
    try render("settings-min.png")
    // 「存放位置」一行：路径很长、窗口最窄时，路径和两个按钮不能叠在一起。
    let prefs = Prefs.defaults, usual = Store.root
    Prefs.defaults = Theme.store
    Prefs.folder = "/Volumes/很长的移动硬盘名字/Work/Projects/2026/Screenshots/CaptureAnything"
    Store.root = URL(fileURLWithPath: Prefs.folder!, isDirectory: true)
    root.layoutSubtreeIfNeeded()   // 不渲染时没人触发布局，点击位置会按旧窗口大小算
    library.settings.scroll(CGPoint(x: 0, y: SettingsPage.height))
    try render("settings-folder-missing.png")
    Store.root = usual.deletingLastPathComponent().appendingPathComponent("一个名字很长的文件夹/CaptureAnything")
    try render("settings-folder.png")
    var clicked = [String]()
    let actions = (library.settings.chooseFolder, library.settings.resetFolder)
    library.settings.chooseFolder = { clicked.append("choose") }
    library.settings.resetFolder = { clicked.append("reset") }
    library.settings.cacheDisplay(in: library.settings.bounds,
                                  to: library.settings.bitmapImageRepForCachingDisplay(in: library.settings.bounds)!)
    let line = SettingsPage.height - 20 - 308 + 3*44 + 22, edge = library.settings.bounds.width - 30
    click(library.settings, CGPoint(x: edge - 30, y: line))
    click(library.settings, CGPoint(x: edge - 90, y: line))
    precondition(clicked == ["choose", "reset"], "change and reset are separate buttons: \(clicked)")
    (library.settings.chooseFolder, library.settings.resetFolder) = actions
    Prefs.folder = nil
    Prefs.defaults = prefs; Store.root = usual
    library.settings.scroll(.zero)
    library.settings.activate("frame:\(0x007aff)")
    precondition(Theme.frameColor.hex == 0x007aff, "preset frame colour")
    Theme.frameChoice = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1).hex
    precondition(Theme.frameColor.hex == 0x336699, "custom frame colour")
    library.settings.activate("frame:auto")
    library.settings.activate("skin:pine")
    precondition(Theme.skin == .pine && Theme.frameColor.hex == 0x16745c, "frame follows the skin")
    library.settings.activate("skin:monochrome")
    precondition(library.window.appearance?.name == .darkAqua, "dark skin restyles the window")
    try render("settings-dark.png")
    library.choose(0)
    precondition(!library.showingSettings, "back to the library")
    library.window.close()
}

// 取字：弹窗可改可复制；勾选后直接复制；设置里能改回来。
func checkTextResult() throws {
    let suite = "capture-test-\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    let saved = (Prefs.defaults, clipboard)
    Prefs.defaults = store
    clipboard = NSPasteboard.withUniqueName()
    defer {
        clipboard.releaseGlobally()
        (Prefs.defaults, clipboard) = saved
        store.removePersistentDomain(forName: suite)
    }
    func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(30)
        while !done() && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        precondition(done(), what)
    }
    let c = bitmap(900, 220)!
    c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 900, height: 220))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    ("取字结果示例 Capture 2026" as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes:
        [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    let image = c.makeImage()!

    let app = App()
    app.exitsWhenIdle = false
    precondition(Prefs.textWindow, "popup is the default")
    app.finish(.ocr(image), name: "", screen: NSScreen.main!, area: nil)
    wait("popup appears") { app.textResult != nil }
    let result = app.textResult!
    precondition(result.field.string.contains("2026"), "recognized text is shown")
    precondition(clipboard.string(forType: .string) == nil, "nothing is copied before the user asks")
    if let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"], let view = result.window.contentView,
       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("text-result.png"))
    }
    result.field.string = "改过的文字"
    result.copy.performClick(nil)
    precondition(clipboard.string(forType: .string) == "改过的文字", "copy takes the edited text")
    precondition(app.textResult == nil, "window closes after copying")

    app.finish(.ocr(image), name: "", screen: NSScreen.main!, area: nil)
    wait("popup appears again") { app.textResult != nil }
    app.textResult!.skip.performClick(nil)
    precondition(!Prefs.textWindow, "checkbox is remembered")
    app.textResult!.close()

    clipboard.clearContents()
    app.finish(.ocr(image), name: "", screen: NSScreen.main!, area: nil)
    wait("direct copy") { clipboard.string(forType: .string)?.contains("2026") == true }
    precondition(app.textResult == nil, "no popup once skipped")

    // 取字键由框选界面自己接收：用 ⌃2 这种组合，确认它不会被当成数字 2 切换工具。
    let keys = Hotkeys.store
    Hotkeys.store = store
    defer { Hotkeys.store = keys }
    Hotkeys.set("ocr", Hotkey(code: 19, mods: Hotkeys.carbon(.control), key: "2"))
    func overlay() -> (OverlayPanel, OverlayView, () -> Outcome?) {
        let size = CGSize(width: 450, height: 110)
        let view = OverlayView(size: size, image: image, scale: 2,
                               windows: [Target(rect: CGRect(origin: .zero, size: size), name: "示例", pid: 0)],
                               origin: .zero)
        let panel = OverlayPanel(contentRect: CGRect(origin: .zero, size: size),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        var outcome: Outcome?
        view.done = { outcome = $0 }
        return (panel, view, { outcome })
    }
    func control2(_ panel: NSPanel) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0,
                         windowNumber: panel.windowNumber, context: nil, characters: "2",
                         charactersIgnoringModifiers: "2", isARepeat: false, keyCode: 19)!
    }
    func textSize(_ outcome: Outcome?) -> [Int] {
        if case .ocr(let part)? = outcome { return [part.width, part.height] }
        return []
    }
    let (framed, view, result1) = overlay()
    view.select(CGRect(x: 10, y: 10, width: 200, height: 60))
    precondition(view.toolbar != nil && result1() == nil, "framing alone only shows the toolbar")
    view.keyDown(with: control2(framed))
    precondition(textSize(result1()) == [400, 120] && view.canvas?.tool == nil, "⌃2 reads the selection")
    let (again, second, result2) = overlay()
    second.select(CGRect(x: 10, y: 10, width: 200, height: 60))
    precondition(second.performKeyEquivalent(with: control2(again)) && textSize(result2()) == [400, 120],
                 "key equivalent path")
    let (hovering, hovered, result3) = overlay()
    hovered.track(CGPoint(x: 100, y: 50))
    hovered.keyDown(with: control2(hovering))
    precondition(textSize(result3()) == [900, 220], "without a click it reads the highlighted target")

    let page = SettingsPage(frame: .zero)
    page.activate("textWindow")
    precondition(Prefs.textWindow, "settings can turn the popup back on")
}

// 长截图：用带吸顶导航和固定侧栏的模拟页面走一遍自动滚动。
// sideways 时把同一张页面转置过来，走横向。
func checkScrolling(sideways: Bool = false) throws {
    let width = 480, height = 600, header = 90, side = 110, total = 2400
    let page = bitmap(width, total)!
    var seed: UInt64 = 11
    func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1; return Int((seed >> 33) % UInt64(n)) }
    page.setFillColor(CGColor(gray: 1, alpha: 1)); page.fill(CGRect(x: 0, y: 0, width: width, height: total))
    for y in stride(from: 4, to: total - 14, by: 14) {
        var x = side + 16
        while x < width - 40 {
            let w = 6 + next(40)
            if next(3) > 0 {
                page.setFillColor(CGColor(gray: CGFloat(next(6))/10, alpha: 1))
                page.fill(CGRect(x: x, y: y, width: w, height: 4 + next(7)))
            }
            x += w + 6
        }
    }
    let content = page.makeImage()!
    var offset = 0
    let bottom = total - (height - header)
    func viewport() -> CGImage {
        let c = bitmap(width, height)!
        // 位图坐标从下往上：正文在下，吸顶导航在上，侧栏固定。
        let part = content.cropping(to: CGRect(x: 0, y: offset, width: width, height: height - header))!
        c.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height - header))
        c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: side, height: height - header))
        c.setFillColor(CGColor(gray: 0.3, alpha: 1))
        for i in 0..<12 { c.fill(CGRect(x: 12, y: 20 + i*36, width: 60 + (i*17) % 30, height: 8)) }
        c.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.4, alpha: 1))
        c.fill(CGRect(x: 0, y: height - header, width: width, height: header))
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 30, y: height - 55, width: 200, height: 14))
        return sideways ? transposed(c.makeImage()!) : c.makeImage()!
    }
    func wait(_ what: String, _ done: () -> Bool) {
        let limit = Date().addingTimeInterval(30)
        while !done() && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        // 优化构建会丢掉断言文字，超时的步骤要自己打印出来。
        if !done() { print("TIMEOUT: \(what) · rows=\(session.rows) offset=\(offset)") }
        precondition(done(), what)
    }
    let screen = NSScreen.main!
    let area = CGRect(x: 100, y: 100, width: CGFloat(sideways ? height : width), height: CGFloat(sideways ? width : height))
    let session = Scrolling(screen: screen, area: area)
    session.shows = false
    session.grab = { viewport() }
    var allowed = false, asked = false
    session.permitted = { allowed }
    session.needsPermission = { asked = true }
    var mouse = CGPoint(x: session.region.midX, y: session.region.midY)
    session.pointer = { mouse }
    session.movePointer = { _ in mouse = CGPoint(x: session.region.midX, y: session.region.midY) }
    var largest: CGFloat = 0, armed = false
    session.scroll = {
        largest = max(largest, $0)
        offset = min(max(offset + Int($0.rounded()), 0), bottom)
    }
    session.arm = { armed = $0 }
    var output: CGImage?
    session.done = { result, _ in if case .success(let image)? = result { output = image } }
    session.start()
    func turn(_ right: Bool) { session.direction.selectedSegment = right ? 1 : 0; session.turn() }
    if sideways {
        wait("first frame, downwards") { session.rows == width }
        // 来回换几次，只认最后一次；正在路上的画面不能混进来。
        turn(true); turn(false); turn(true)
        precondition(session.sideways, "turned")
    }
    wait("first frame") { session.rows == height }
    precondition(session.caption.stringValue.contains(sideways ? "向右" : "向下"), "says which way")
    if let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"], let view = session.hud.contentView,
       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(sideways ? "scroll-right.png" : "scroll-down.png"))
    }

    session.toggleAuto()
    precondition(asked && !session.auto && offset == 0, "asks for permission before posting events")
    allowed = true
    session.resume(granted: true)
    session.toggleAuto()
    precondition(session.auto && armed, "auto scroll starts and the stop keys are live")
    wait("first rows") { session.rows > height + 60 }
    session.interrupt()
    precondition(!session.auto && !armed && session.autoButton.title == L("继续", "Resume"), "can be stopped at any moment")
    turn(!sideways)
    precondition(session.sideways == sideways && !session.direction.isEnabled, "no turning once something has been joined")
    let held = offset
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    precondition(offset == held, "nothing moves once stopped")
    session.toggleAuto()
    mouse = CGPoint(x: session.region.maxX + 200, y: session.region.midY)
    wait("moving the pointer away pauses") { !session.auto }
    mouse = CGPoint(x: session.region.midX, y: session.region.midY)
    // 手动滚一段，会话照常拼接。
    let before = session.rows
    offset = min(offset + 150, bottom)
    wait("manual scrolling is stitched") { session.rows == before + 150 }
    session.toggleAuto()
    wait("auto scroll stops at the bottom") { session.reachedBottom }
    precondition(largest > 0 && largest <= 20 && !armed, "scrolls in small continuous steps")
    precondition(offset == bottom && session.rows == total + header, "every row is captured once")
    session.finish()
    wait("result delivered") { output != nil }
    if sideways {
        precondition(output!.width == total + header && output!.height == width, "wide screenshot size")
        output = transposed(output!)
    }
    precondition(output!.width == width && output!.height == total + header, "long screenshot size")
    // 正文部分应与原页面逐像素一致（侧栏除外）。
    let expected = content.cropping(to: CGRect(x: side, y: 0, width: width - side, height: total))!
    let actual = output!.cropping(to: CGRect(x: side, y: header, width: width - side, height: total))!
    func bytes(_ image: CGImage) -> [UInt8] {
        let c = bitmap(image.width, image.height)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self),
                                         count: c.bytesPerRow * image.height))
    }
    precondition(bytes(expected) == bytes(actual), "stitched content matches the page")
    print(sideways ? "PASS: wide screenshot, frozen column, changing direction, auto and manual scrolling"
                   : "PASS: long screenshot, sticky header and sidebar, auto and manual scrolling")
}

// 标注画完后移动、缩放、改字：直接给画布发鼠标事件。
func checkAnnotations() throws {
    guard let context = bitmap(800, 600) else { throw CaptureError.bitmap }
    context.setFillColor(CGColor(gray: 0.6, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
    for x in stride(from: 0, to: 800, by: 6) {
        context.setFillColor(CGColor(gray: x % 12 == 0 ? 0.1 : 0.95, alpha: 1))
        context.fill(CGRect(x: x, y: 250, width: 6, height: 200))
    }
    let panel = OverlayPanel(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    let canvas = Canvas(image: context.makeImage()!, scale: 1)
    panel.contentView!.addSubview(canvas)
    func event(_ type: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: canvas.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                           clickCount: clicks, pressure: 1)!
    }
    func drag(_ a: CGPoint, _ b: CGPoint) {
        canvas.mouseDown(with: event(.leftMouseDown, a))
        canvas.mouseDragged(with: event(.leftMouseDragged, b))
        canvas.mouseUp(with: event(.leftMouseUp, b))
    }
    func box(_ i: Int) -> [Int] {
        let r = canvas.marks[i].frame
        return [r.minX, r.minY, r.width, r.height].map { Int($0.rounded()) }
    }
    func pixel(_ image: CGImage, _ p: CGPoint) -> [Int] {
        let c = bitmap(1, 1)!
        c.draw(image.cropping(to: CGRect(x: p.x, y: p.y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let d = c.data!.assumingMemoryBound(to: UInt8.self)
        return [Int(d[2]), Int(d[1]), Int(d[0])]
    }

    canvas.tool = .pixelate
    drag(CGPoint(x: 100, y: 200), CGPoint(x: 300, y: 300))
    precondition(canvas.selected == 0 && box(0) == [100, 200, 200, 100], "a new mosaic is selected")
    drag(CGPoint(x: 200, y: 250), CGPoint(x: 240, y: 270))
    precondition(box(0) == [140, 220, 200, 100] && canvas.marks.count == 1, "mosaic moves")
    drag(CGPoint(x: 340, y: 320), CGPoint(x: 440, y: 370))
    precondition(box(0) == [140, 220, 300, 150] && canvas.marks[0].tileRect == canvas.marks[0].frame,
                 "mosaic resizes and is resampled")
    drag(CGPoint(x: 250, y: 300), CGPoint(x: -900, y: 300))
    precondition(canvas.marks[0].frame.maxX == 8 && box(0)[2] == 300, "cannot be dragged out of reach")
    drag(CGPoint(x: 3, y: 250), CGPoint(x: 335, y: 250))
    precondition(box(0) == [40, 220, 300, 150], "keeps its size after leaving the edge")
    canvas.step(back: true)
    precondition(box(0)[0] == -292, "each drag is one undo step")
    canvas.step(back: false)

    canvas.tool = .text
    canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 100, y: 60)))
    precondition(canvas.field != nil, "typing")
    canvas.field!.stringValue = "说明文字"
    canvas.finishText()
    precondition(canvas.selected == 1 && canvas.marks[1].label == "说明文字", "text is selected after typing")
    let small = canvas.marks[1].frame
    canvas.tool = nil
    func reached(_ p: CGPoint) -> NSView? { canvas.hitTest(canvas.convert(p, to: canvas.superview)) }
    precondition(reached(CGPoint(x: small.midX, y: small.midY)) === canvas
                 && reached(CGPoint(x: 700, y: 550)) == nil, "move mode still reaches annotations")
    drag(CGPoint(x: small.midX, y: small.midY), CGPoint(x: small.midX + 30, y: small.midY + 10))
    let moved = canvas.marks[1].frame
    precondition(Int(moved.minX - small.minX) == 30 && Int(moved.minY - small.minY) == 10, "text moves")
    drag(CGPoint(x: moved.maxX, y: moved.maxY), CGPoint(x: moved.maxX + moved.width, y: moved.maxY + moved.height))
    let large = canvas.marks[1].frame
    precondition(abs(large.width / moved.width - 2) < 0.1 && abs(large.minX - moved.minX) < 1
                 && abs(large.minY - moved.minY) < 1, "a corner scales the text and the opposite corner stays")
    var out = try canvas.export()
    precondition(pixel(out, CGPoint(x: large.minX + 4, y: large.midY)) == [255, 255, 255], "red text on white")
    let line = canvas.marks[1].line
    canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: large.midX, y: large.midY), 2))
    precondition(canvas.field != nil && canvas.marks.count == 1, "double click edits")
    canvas.field!.stringValue = "改过了"
    canvas.finishText()
    precondition(canvas.marks[1].label == "改过了" && canvas.marks[1].line == line, "editing keeps the size")
    canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: large.minX + 20, y: large.midY), 2))
    canvas.finishText(cancelled: true)
    precondition(canvas.marks.count == 2 && canvas.marks[1].label == "改过了", "escape restores the text")

    // 光标：标注上是手型，拖的时候握紧，控制点上是缩放。
    let now = canvas.marks[1].frame
    canvas.tool = .rectangle
    precondition(canvas.pointer(at: CGPoint(x: now.midX, y: now.midY)) == NSCursor.openHand, "hand over a text box")
    precondition(canvas.pointer(at: canvas.marks[1].handles[2]) == NSCursor.crosshair, "resize on a corner")
    precondition(canvas.pointer(at: CGPoint(x: 750, y: 20)) == nil, "nothing under the pointer")
    canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: now.midX, y: now.midY)))
    precondition(NSCursor.current == NSCursor.closedHand, "closed hand while dragging")
    canvas.mouseUp(with: event(.leftMouseUp, CGPoint(x: now.midX, y: now.midY)))

    canvas.ink = .white
    canvas.tool = .text
    canvas.mouseDown(with: event(.leftMouseDown, CGPoint(x: 500, y: 80)))
    canvas.field!.stringValue = "浅色字"
    canvas.finishText()
    out = try canvas.export()
    let pale = canvas.marks[2].frame
    precondition(pixel(out, CGPoint(x: pale.minX + 4, y: pale.midY))[0] < 60, "white text on dark")
    if let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"],
       let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) {
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("editing.png"))
    }

    canvas.ink = .systemRed
    canvas.tool = .rectangle
    drag(CGPoint(x: 500, y: 400), CGPoint(x: 600, y: 500))
    drag(CGPoint(x: 600, y: 450), CGPoint(x: 700, y: 450))
    precondition(box(3) == [500, 400, 200, 100], "rectangle resizes from an edge")
    canvas.tool = .arrow
    drag(CGPoint(x: 60, y: 500), CGPoint(x: 200, y: 560))
    drag(CGPoint(x: 200, y: 560), CGPoint(x: 260, y: 520))
    precondition(canvas.marks[4].points == [CGPoint(x: 60, y: 500), CGPoint(x: 260, y: 520)], "arrow end moves")
    canvas.tool = .pen
    drag(CGPoint(x: 300, y: 500), CGPoint(x: 400, y: 560))
    precondition(canvas.selected == nil, "pen strokes stay unselected")
    panel.close()
    print("PASS: move, resize and re-edit annotations, text backdrop")
}

// 框好后直接划选文字：在排版位置已知的画面上拖鼠标，检查剪贴板。
func checkLiveText() throws {
    let saved = clipboard
    clipboard = NSPasteboard.withUniqueName()
    defer { clipboard.releaseGlobally(); clipboard = saved }
    let size = CGSize(width: 700, height: 300)
    guard let context = bitmap(1400, 600) else { throw CaptureError.bitmap }
    context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 1400, height: 600))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    let font = NSFont.systemFont(ofSize: 34)
    let rows = ["Hold the Command key to select", "长截图和录屏用同一个框选流程", "Account number 4821 7730"]
    for (i, row) in rows.enumerated() {
        (row as NSString).draw(at: NSPoint(x: 80, y: 460 - i*100), withAttributes: [.font: font, .foregroundColor: NSColor.black])
    }
    NSGraphicsContext.restoreGraphicsState()
    let view = OverlayView(size: size, image: context.makeImage()!, scale: 2, windows: [], origin: .zero)
    let panel = OverlayPanel(contentRect: CGRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.contentView = view
    var finished = false, outcome: Outcome?
    view.done = { finished = true; outcome = $0 }
    view.select(CGRect(x: 10, y: 10, width: 680, height: 280))
    let limit = Date().addingTimeInterval(30)
    while view.live == nil && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    precondition(view.live?.lines.count == 3, "three lines are recognised in the background")

    // 第 row 行里 prefix 之后的位置（视图坐标）。
    func point(_ row: Int, _ prefix: String, _ nudge: CGFloat = 0) -> CGPoint {
        let width = (prefix as NSString).size(withAttributes: [.font: font]).width
        let line = (rows[row] as NSString).size(withAttributes: [.font: font]).height
        return CGPoint(x: (80 + width + nudge)/2, y: (600 - CGFloat(460 - row*100) - line/2)/2)
    }
    func event(_ type: NSEvent.EventType, _ p: CGPoint, _ clicks: Int = 1, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: flags, timestamp: 0,
                           windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                           clickCount: clicks, pressure: 1)!
    }
    func drag(_ a: CGPoint, _ b: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
        view.mouseDown(with: event(.leftMouseDown, a, 1, flags))
        view.mouseDragged(with: event(.leftMouseDragged, b, 1, flags))
        view.mouseUp(with: event(.leftMouseUp, b, 1, flags))
    }
    var copied: String { clipboard.string(forType: .string) ?? "" }

    let area = view.selection!
    drag(point(0, "Hold the ", 3), point(0, "Hold the Command", -2))
    precondition(copied == "Command" && view.selection == area, "dragging over text copies it: \(copied)")
    drag(point(1, "长截图和", 3), point(1, "长截图和录屏", -3))
    precondition(copied == "录屏", "Chinese characters: \(copied)")
    drag(point(0, "Hold the Command ", 3), point(2, "Account number", -2))
    precondition(copied == "key to select\n长截图和录屏用同一个框选流程\nAccount number", "across lines: \(copied)")
    drag(point(2, "Account ", 3), point(2, "Account number", -2))
    precondition(copied == "number" && !finished, "one word: \(copied)")
    if let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"],
       let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("livetext.png"))
    }

    // 遮住账号后划整行，只剩没遮的部分。
    let canvas = view.canvas!
    let secret = view.live!.lines[2]
    let hide = secret.cells[15...].dropFirst().reduce(secret.cells[15]) { $0.union($1) }
    canvas.commit(.cover(CGRect(x: hide.minX, y: hide.minY - 4, width: hide.width + 8, height: hide.height + 8)))
    drag(point(2, "", 2), point(2, rows[2], 20))
    precondition(copied == "Account number", "masked characters cannot be selected: \(copied)")

    // 回车：保留文字并关闭，不会换成图片。
    view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: panel.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
        isARepeat: false, keyCode: 36)!)
    precondition(finished && outcome == nil && copied == "Account number", "return keeps the copied text")

    // 文字之外拖动仍然移动选区；按住 ⌥ 在文字上拖也是移动。
    finished = false
    drag(CGPoint(x: 600, y: 200), CGPoint(x: 605, y: 204))
    precondition(view.selection!.origin == CGPoint(x: 15, y: 14) && view.live == nil, "blank area moves and rereads")
    while view.live == nil && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    drag(point(0, "Hold"), CGPoint(x: point(0, "Hold").x - 5, y: point(0, "Hold").y - 4), .option)
    precondition(view.selection!.origin == CGPoint(x: 10, y: 10), "option drag moves even over text")
    while view.live == nil && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    func target(_ p: CGPoint) -> NSView? { view.hitTest(view.convert(p, to: view.superview)) }
    precondition(target(point(0, "Hold")) === view, "in move mode text belongs to the overlay")
    view.perform(.tool(.rectangle))
    precondition(target(point(0, "Hold")) === view.canvas && view.pickedText.isEmpty, "drawing tools draw over text")
    precondition(LiveText.spread([CGRect(x: 0, y: 0, width: 40, height: 10), CGRect(x: 0, y: 0, width: 40, height: 10)],
                                 ["a", "a"], in: CGRect(x: 0, y: 0, width: 40, height: 10)).map(\.minX) == [0, 20],
                 "a word level box is divided")
    panel.close()
    print("PASS: text selected straight from the capture is copied")
}

// 框内双击即结束：经由面板分发事件，各种工具状态都要成立。
func checkDoubleClick() throws {
    let size = CGSize(width: 800, height: 400)
    guard let context = bitmap(800, 400) else { throw CaptureError.bitmap }
    context.setFillColor(CGColor(gray: 0.9, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
    let image = context.makeImage()!
    var panel: OverlayPanel!, view: OverlayView!, result: CGImage?
    func open(_ tool: Tool?) {
        view = OverlayView(size: size, image: image, scale: 1, windows: [], origin: .zero)
        panel = OverlayPanel(contentRect: CGRect(origin: .zero, size: size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = view
        panel.orderFrontRegardless()
        result = nil
        view.done = { if case .copy(let image)? = $0 { result = image } }
        view.select(CGRect(x: 20, y: 20, width: 700, height: 250))
        view.perform(.tool(tool))
    }
    func click(_ p: CGPoint, _ clicks: Int) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            panel.sendEvent(NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                clickCount: clicks, pressure: 1)!)
        }
    }
    func double(_ p: CGPoint) { click(p, 1); click(p, 2) }
    let spot = CGPoint(x: 300, y: 120)

    // 先确认单击确实到了画布，否则下面的「不留痕迹」是空话。
    open(.number)
    click(spot, 1)
    precondition(view.canvas!.marks.count == 1, "a single click reaches the canvas")
    panel.close()

    for tool in [nil, Tool.rectangle, .oval, .arrow, .pen, .highlight, .number, .pixelate, .mask, .text] {
        open(tool)
        double(spot)
        precondition(result?.width == 700 && view.canvas!.marks.isEmpty,
                     "double click finishes and leaves nothing behind: \(tool?.title ?? "move")")
    }
    // 点在标注上保持原来的操作，不结束。画布坐标比视图坐标各少 20。
    let marked: [Mark] = [
        Mark(tool: .number, color: .systemRed, line: 3, points: [CGPoint(x: 280, y: 100)], label: "1"),
        Mark(tool: .pixelate, color: .systemRed, line: 3, points: [CGPoint(x: 250, y: 70), CGPoint(x: 330, y: 130)]),
        Mark(tool: .rectangle, color: .systemRed, line: 3, points: [CGPoint(x: 280, y: 60), CGPoint(x: 400, y: 160)]),
    ]
    for mark in marked {
        for tool in [nil, Tool.rectangle, .number] {
            open(tool)
            view.canvas!.commit(mark)
            double(spot)
            precondition(result == nil, "double click on an annotation keeps editing: \(mark.tool.title)")
            panel.close()
        }
    }
    // 空心框的里面没有标注，照样结束，框保留。
    open(.rectangle)
    view.canvas!.commit(marked[2])
    double(CGPoint(x: 360, y: 130))
    precondition(result != nil && view.canvas!.marks.count == 1, "inside a hollow box is empty space")
    // 打字打到一半，在别处双击：字要保留。
    open(.text)
    click(spot, 1)
    view.canvas!.field!.stringValue = "保留这句"
    double(CGPoint(x: 600, y: 230))
    precondition(result != nil && view.canvas!.marks.map(\.label) == ["保留这句"], "typed text is kept")
    // 文字标注上双击仍是改字。
    open(nil)
    view.canvas!.commit(Mark(tool: .text, color: .systemRed, line: 4, points: [CGPoint(x: 200, y: 80)], label: "改我"))
    double(CGPoint(x: 232, y: 110))
    precondition(result == nil && view.canvas!.field != nil, "double click on a text mark edits it")
    // 框外和打码确认中不结束。
    open(nil)
    double(CGPoint(x: 760, y: 350))
    precondition(result == nil, "outside the selection")
    view.canvas!.candidates = [CGRect(x: 250, y: 80, width: 100, height: 40)]
    double(spot)
    precondition(result == nil && view.canvas!.marks.isEmpty, "reviewing masks")
    print("PASS: double click inside the selection finishes the capture")
}

// 中英切换：打开着的窗口立即换文字，文件名标签两种写法都认，顺带渲染其余界面。
func checkLanguage() throws {
    let before = Language.forced
    defer { Language.forced = before }
    Language.forced = true
    let about = About(), library = Library(), welcome = Welcome(app: URL(fileURLWithPath: "/Applications/X.app"), startAt: 0)
    precondition(about.window.title.hasPrefix("关于") && welcome.window.title.hasPrefix("欢迎"), "Chinese titles")
    Language.chinese = false
    precondition(about.window.title == "About CaptureAnything" && welcome.window.title == "Welcome to CaptureAnything",
                 "open windows switch at once")
    precondition(Hotkeys.actions[0].title == "Capture" && Skin.rose.title == "Rose Whisper", "computed titles")
    precondition(Hotkeys.label(Hotkey(code: 49, mods: 0, key: " ")) == "Space", "key names")

    let root = Store.root
    Store.root = FileManager.default.temporaryDirectory.appendingPathComponent("capture-lang-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: Store.root); Store.root = root }
    for tag in ["长图", "Scrolling", "", "Edited"] { _ = try Store.save(Data([0]), app: "Safari", tag: tag) }
    let long = Store.list().filter { $0.kind == .long }.count
    precondition(long == 2, "both long screenshot tags are recognised: \(long)")

    if let folder = ProcessInfo.processInfo.environment["CAPTURE_RENDER_DIR"] {
        let screen = NSScreen.main!, image = bitmap(1200, 800)!.makeImage()!
        let editor = Editor(image, scale: 2, screen: screen)
        for (name, window) in [("about", about.window), ("editor", editor.window)] {
            guard let view = window.contentView else { continue }
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        editor.window.close()
    }
    library.window.close(); welcome.window.close(); about.window.close()
    Language.chinese = true
    precondition(Hotkeys.actions[0].title == "截图", "and back")
    print("PASS: Chinese and English, switched live")
}
