import AppKit
import AVFoundation

// 审查中发现的问题，各留一条用例防止再犯。只编进测试版。
private func wait(_ what: String, _ limit: TimeInterval = 20, _ done: () -> Bool) {
    let end = Date().addingTimeInterval(limit)
    while !done() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    requireTest(done(), "timeout: " + what)
}
private func plain(_ w: Int, _ h: Int, _ gray: CGFloat = 0.9) -> CGImage {
    let c = bitmap(w, h)!
    c.setFillColor(CGColor(gray: gray, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return c.makeImage()!
}
private func temporary(_ name: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("capture-\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func checkRegressions() throws {
    let root = Store.root, board = clipboard
    let suite = "capture-test-\(UUID().uuidString)", prefs = Prefs.defaults
    Store.root = try temporary("regression")
    clipboard = NSPasteboard.withUniqueName()
    Prefs.defaults = UserDefaults(suiteName: suite)!
    defer {
        try? FileManager.default.removeItem(at: Store.root); Store.root = root
        clipboard.releaseGlobally(); clipboard = board
        Prefs.defaults.removePersistentDomain(forName: suite); Prefs.defaults = prefs
    }
    try checkRecording()
    try checkGIF()
    try checkUnsavedEditor()
    checkMaskWarning()
    try checkMaskColumns()
    try checkLibraryFiles()
    checkOfficialLinks()
    print("PASS: recording fragments, GIF export after closing, unsaved editor, mask warning, distant form fields, library files, release links")
}

/// 每帧一种灰度，方便核对取到的是哪一帧。
private func shade(_ i: Int) -> Int { 20 + (i * 37) % 200 }
private func movie(_ url: URL, frames: Int, beforeFinish: () throws -> Void = {}) throws {
    let (writer, video, _) = try Recorder.writer(url, width: 640, height: 400, audio: false)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
    requireTest(writer.startWriting(), "writer starts")
    writer.startSession(atSourceTime: .zero)
    for i in 0..<frames {
        wait("writer ready") { video.isReadyForMoreMediaData || writer.status != .writing }
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        memset(CVPixelBufferGetBaseAddress(buffer!), Int32(shade(i)), CVPixelBufferGetBytesPerRow(buffer!) * 400)
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        requireTest(adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 10)), "frame \(i)")
    }
    try beforeFinish()
    video.markAsFinished()
    var finished = false
    writer.finishWriting { DispatchQueue.main.async { finished = true } }
    wait("writer finishes") { finished }
    requireTest(writer.status == .completed, "movie completed")
}

// 录到一半断电或崩溃：此刻磁盘上的文件就应当能播放。
private func checkRecording() throws {
    let folder = try temporary("recording")
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("a.mp4"), torn = folder.appendingPathComponent("torn.mp4")
    try movie(url, frames: 60) {
        wait("a playable part is on disk") {
            try? FileManager.default.removeItem(at: torn)
            try? FileManager.default.copyItem(at: url, to: torn)
            return Recorder.playable(torn)
        }
    }
    requireTest(Recorder.playable(url), "finished recording plays")
    let seconds = CMTimeGetSeconds(AVURLAsset(url: url).duration)
    requireTest(abs(seconds - 6) < 0.3, "finished recording keeps its length: \(seconds)")
    let junk = folder.appendingPathComponent("junk.mp4")
    try Data([1, 2, 3]).write(to: junk)
    requireTest(!Recorder.playable(junk), "nothing worth keeping in a broken file")
}

// 导出 GIF 时关掉截图库：导出照样做完，进程在那之前不算空闲。
private func checkGIF() throws {
    let folder = Store.root.appendingPathComponent("2026-01")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try movie(folder.appendingPathComponent("clip.mp4"), frames: 30)
    let app = App()
    app.exitsWhenIdle = false
    app.handle("library")
    let window = NSApp.windows.first { $0.delegate is Library && $0.isVisible }!
    let library = window.delegate as! Library
    func grid(_ view: NSView) -> NSCollectionView? { (view as? NSCollectionView) ?? view.subviews.lazy.compactMap(grid).first }
    grid(window.contentView!)!.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
    library.perform(NSSelectorFromString("exportGIF"))
    window.close()
    requireTest(app.active && app.activity.saving == 1, "exporting keeps the process alive")
    wait("export ends") { !app.active }
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    requireTest(names == ["clip.gif", "clip.mp4"], "only the finished file is left: \(names)")

    let source = CGImageSourceCreateWithURL(folder.appendingPathComponent("clip.gif") as CFURL, nil)!
    requireTest(CGImageSourceGetCount(source) == 30, "GIF frames")
    for i in [0, 1, 14, 29] {
        let frame = CGImageSourceCreateImageAtIndex(source, i, nil)!
        let c = bitmap(1, 1)!
        c.draw(frame.cropping(to: CGRect(x: 320, y: 200, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let value = Int(c.data!.assumingMemoryBound(to: UInt8.self)[1])
        requireTest(frame.width == 640 && frame.height == 400 && abs(value - shade(i)) < 14, "GIF frame \(i): \(value) for \(shade(i))")
        let all = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
        let delay = (all?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFDelayTime] as? Double
        requireTest(delay.map { abs($0 - 0.1) < 0.001 } == true, "GIF delay")
    }
    requireTest(GIFWriter.frame(in: [1, 2, 3]) == nil && GIFWriter.frame(in: [UInt8](repeating: 0x21, count: 40)) == nil,
                "malformed frames are refused")
}

// 编辑器：没交到用户手里的图，关窗和退出都要先问。
private func checkUnsavedEditor() throws {
    let app = App(), screen = NSScreen.main!
    app.exitsWhenIdle = false
    func answer(_ editor: Editor, _ response: NSApplication.ModalResponse) {
        editor.window.endSheet(editor.window.attachedSheet!, returnCode: response)
        wait("sheet closes") { editor.window.attachedSheet == nil }
    }
    let library = app.open(plain(400, 300), app: "", screen: screen, stored: true)
    requireTest(!library.unsaved, "an untouched library image closes at once")
    library.window.performClose(nil)
    requireTest(!library.window.isVisible && !app.active, "closed without asking")

    let editor = app.open(plain(400, 300), app: "", screen: screen)
    requireTest(editor.unsaved, "a fresh long screenshot exists nowhere else")
    editor.window.performClose(nil)
    requireTest(editor.window.isVisible && editor.window.attachedSheet != nil, "closing asks first")
    answer(editor, .alertThirdButtonReturn)
    requireTest(editor.window.isVisible && app.active, "cancel keeps the editor")
    requireTest(app.applicationShouldTerminate(NSApp) == .terminateCancel, "quitting asks too")
    wait("asks") { editor.window.attachedSheet != nil }
    answer(editor, .alertThirdButtonReturn)

    editor.stored = true
    requireTest(!editor.unsaved, "safe once the original is in the library")
    editor.canvas.commit(.cover(CGRect(x: 10, y: 10, width: 50, height: 50)))
    requireTest(editor.unsaved, "new annotations are not")
    editor.pinImage()
    requireTest(!editor.unsaved && clipboard.data(forType: .png) != nil, "pinning keeps a copy")
    let saved = Store.list().filter { $0.kind == .shot }.count
    requireTest(saved == 1, "and stores it in the library: \(saved)")
    for pin in app.pins { pin.close() }
    editor.canvas.commit(.cover(CGRect(x: 90, y: 90, width: 50, height: 50)))
    editor.window.performClose(nil)
    answer(editor, .alertFirstButtonReturn)
    wait("copy and close") { !editor.window.isVisible }
    requireTest(!app.active && app.applicationShouldTerminate(NSApp) == .terminateNow, "nothing left to wait for")
    let end = app.activity.begin(saving: true)
    requireTest(app.active && app.activity.saving == 1, "a save in progress counts")
    end(); end()
    requireTest(app.activity.running == 0 && app.activity.saving == 0, "ending twice is harmless")
}

// 画了遮挡再点长图、录屏：第一下提醒，第二下才走。
private func checkMaskWarning() {
    for action in [ToolbarAction.scroll, .record] {
        let view = OverlayView(size: CGSize(width: 700, height: 400), image: plain(700, 400), scale: 1, windows: [], origin: .zero)
        var outcome: Outcome?
        view.done = { outcome = $0 }
        view.select(CGRect(x: 20, y: 20, width: 600, height: 300))
        view.canvas!.commit(.cover(CGRect(x: 10, y: 10, width: 90, height: 40)))
        view.perform(action)
        requireTest(outcome == nil, "masks are not dropped silently")
        view.canvas!.commit(.cover(CGRect(x: 200, y: 10, width: 90, height: 40)))
        view.perform(action)
        requireTest(outcome == nil, "a new mask is announced again")
        view.perform(action)
        requireTest(outcome != nil, "the second press goes on")

        let clean = OverlayView(size: CGSize(width: 700, height: 400), image: plain(700, 400), scale: 1, windows: [], origin: .zero)
        outcome = nil
        clean.done = { outcome = $0 }
        clean.select(CGRect(x: 20, y: 20, width: 600, height: 300))
        clean.perform(action)
        requireTest(outcome != nil, "no question without annotations")
    }
    let canvas = Canvas(image: plain(400, 200), scale: 1)
    canvas.tool = .number
    func click(_ x: CGFloat) {
        canvas.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: canvas.convert(CGPoint(x: x, y: 100), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
    for x in [50, 120, 190] { click(CGFloat(x)) }
    canvas.marks.remove(at: 0)
    canvas.deselect()
    click(300)
    requireTest(canvas.marks.map(\.label) == ["2", "3", "4"], "numbers never repeat: \(canvas.marks.map(\.label))")
}

// 表单里字段名在左、内容在右，隔得再远也要遮住内容。
private func checkMaskColumns() throws {
    func form(_ pieces: [(String, Int)]) -> CGImage {
        let c = bitmap(1400, 160)!
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1400, height: 160))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        for (text, x) in pieces {
            (text as NSString).draw(at: CGPoint(x: x, y: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()!
    }
    for (label, value) in [("密码：", "hunter2secret"), ("Password", "hunter2secret"), ("姓名", "王小明")] {
        for x in [300, 560] {
            let boxes = try Privacy.candidates(form([(label, 40), (value, x)]))
            requireTest(boxes.contains { $0.contains(CGPoint(x: x + 40, y: 80)) }, "\(label) masks its value at \(x)")
        }
    }
    requireTest(try Privacy.candidates(form([("姓名", 40), ("电话", 420), ("地址", 800)])).count <= 1, "a table header is left alone")
    requireTest(try Privacy.candidates(form([("Version", 40), ("release 12", 560)])).isEmpty, "ordinary columns are left alone")
    requireTest(Privacy.isLabel("登录密码：") && !Privacy.isLabel("密码：hello") && !Privacy.isLabel("截图"), "bare labels")
}

private func checkLibraryFiles() throws {
    let url = try Store.save(png(plain(200, 200)), app: "Safari", tag: "长图")
    func item(_ name: String) -> Store.Item? { Store.list().first { $0.name == name } }
    let renamed = try Store.rename(item(url.deletingPathExtension().lastPathComponent)!, to: "..季度/报告")
    requireTest(renamed?.lastPathComponent == "季度-报告.png", "leading dots would hide the file")
    requireTest(item("季度-报告")?.kind == .long, "a renamed long screenshot is still one")
    requireTest(try Store.rename(item("季度-报告")!, to: " . ") == nil, "an empty name changes nothing")

    // 文件被别处删掉后再移到废纸篓：不能报成功。
    let library = Library()
    var message = ""
    library.notify = { message = $0 }
    library.choose(2)
    let grid = library.window.contentView!.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSCollectionView }.first!
    grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
    try FileManager.default.removeItem(at: renamed!)
    library.perform(NSSelectorFromString("trash"))
    requireTest(message.contains("没能"), "a failed deletion is reported: \(message)")
    library.window.close()
}

private func checkOfficialLinks() {
    let good = "https://github.com/Serenbuild/CaptureAnything/releases/download/v1/a.dmg"
    requireTest(Updater.official(URL(string: good)!), "our release")
    for bad in ["http://github.com/Serenbuild/CaptureAnything/a.dmg", "https://github.com.example.com/Serenbuild/CaptureAnything/a",
                "https://github.com/someone/CaptureAnything/a.dmg", "https://github.com/Serenbuild/CaptureAnything/../../x/a.dmg",
                "file:///Applications/Calculator.app"] {
        requireTest(!Updater.official(URL(string: bad)!), "refused: \(bad)")
    }
}
