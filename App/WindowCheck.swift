import AppKit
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

    let view = OverlayView(size: size, image: image, mode: .capture, scale: 2, windows: windows, origin: .zero)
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
    precondition(TextReader.narrow("handle（_id：7）->Bool") == "handle(_id:7)->Bool" &&
                 TextReader.narrow("注意（重要）：见下") == "注意（重要）：见下", "punctuation width")
    print("PASS: window detection, inline selection, annotation, undo, export, library storage, clipboard, pins, hotkey settings and updater")
}

// 快捷键：录入、校验、停用、恢复默认。用独立的偏好域，不影响用户设置。
func checkHotkeys() throws {
    let suite = "capture-test-\(UUID().uuidString)"
    Hotkeys.store = UserDefaults(suiteName: suite)!
    defer { Hotkeys.store.removePersistentDomain(forName: suite); Hotkeys.store = .standard }
    precondition(Hotkeys.label(for: "capture") == "⌥⌘A" && Hotkeys.label(for: "record") == "⌥⌘R", "defaults")
    let settings = HotkeySettings()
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
    precondition(settings.title(at: 0).hasSuffix("⌃⇧S"), "button shows it")
    settings.record(1)
    press(1, [.control, .shift])
    precondition(settings.recording == 1 && Hotkeys.label(for: "ocr") == "⌥⌘O", "duplicate refused")
    press(122)                                 // F1 单独使用
    precondition(Hotkeys.label(for: "ocr") == "F1", "function key")
    settings.record(2); press(51)              // Delete：停用
    precondition(Hotkeys.get("scroll") == .off && Hotkeys.label(for: "scroll").isEmpty, "disable")
    settings.record(3); press(53)              // Esc：取消
    precondition(settings.recording == nil && Hotkeys.label(for: "record") == "⌥⌘R", "cancel")
    for action in Hotkeys.actions { Hotkeys.set(action.id, nil) }
    precondition(Hotkeys.label(for: "capture") == "⌥⌘A" && Hotkeys.label(for: "scroll") == "⌥⌘L", "restore")
    settings.window.close()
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

    func feed(_ digest: String) throws -> URL {
        let json: [String: Any] = ["tag_name": "v9.9.9", "body": "notes", "html_url": "https://example.invalid/r",
            "assets": [["name": "x.dmg", "browser_download_url": dmg.absoluteString, "digest": "sha256:" + digest]]]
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
    let good = try feed(digest), bad = try feed(String(repeating: "0", count: 64))
    let found = try wait { try await Updater.check(from: good, installed: "0.3.0") }.get()!
    precondition(found.version == "9.9.9" && found.sha256 == digest, "parse release")
    let latest = try wait { try await Updater.check(from: good, installed: "9.9.9") }.get()
    precondition(latest == nil, "up to date")
    let tampered = try wait { try await Updater.check(from: bad, installed: "0.3.0") }.get()!
    if case .success = wait({ try await Updater.download(tampered) }) { preconditionFailure("digest must match") }

    let target = root.appendingPathComponent("Applications/CaptureAnything.app")
    try files.createDirectory(at: target.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    let file = try wait { try await Updater.download(found) }.get()
    defer { try? files.removeItem(at: file) }
    precondition((try? Updater.install(file, over: target, version: "9.9.8", installed: "0.3.0")) == nil,
                 "version must match the release")
    try Updater.install(file, over: target, version: "9.9.9", installed: "0.3.0")
    let now = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))
    precondition(now?["CFBundleShortVersionString"] as? String == "9.9.9", "replaced")
    precondition(!Updater.replaceable(URL(fileURLWithPath: "/Volumes/x/CaptureAnything.app")), "not from a disk image")
    let about = About()
    precondition(about.version.stringValue.contains(Updater.current), "about version")
    about.window.close()
}
