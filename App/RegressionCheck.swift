import AppKit
import AVFoundation
import ScreenCaptureKit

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

/// 白底黑字的一张图，每段文字给出左上角位置。
private func written(_ w: Int, _ h: Int, _ lines: [(String, CGFloat, CGFloat)]) throws -> CGImage {
    try flattened(plain(w, h, 1)) { _ in
        for (text, x, y) in lines {
            (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black])
        }
    }
}
private func key(_ code: UInt16, _ text: String = "", _ flags: NSEvent.ModifierFlags = [], held: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: text, charactersIgnoringModifiers: text, isARepeat: held, keyCode: code)!
}
private func read(_ image: CGImage) -> String {
    var text: String?
    recognize(image) { text = (try? $0.get()) ?? "" }
    wait("text is read") { text != nil }
    return text!
}
private func clipboardSize() -> String {
    clipboard.data(forType: .png).flatMap(NSBitmapImageRep.init(data:)).map { "\($0.pixelsWide)x\($0.pixelsHigh)" } ?? "no image"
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
    try checkReviewLock()
    try checkInterruptedRecording()
    try checkCopyOrder()
    try checkReplacedFile()
    try checkMaskColumns()
    try checkLibraryFiles()
    try checkFolder()
    checkOfficialLinks()
    print("PASS: recording fragments, GIF export after closing, unsaved editor, mask warning, distant form fields, library files, captures folder, release links")
    print("PASS: selection locked while masking, held keys, interrupted capture, clipboard order, private notices, replaced files")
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
        requireTest(outcome == nil, "a double click is one answer")
        RunLoop.current.run(until: Date().addingTimeInterval(NSEvent.doubleClickInterval + 0.05))
        let letter = key(action == .scroll ? 37 : 15, action == .scroll ? "l" : "r", held: true)
        for _ in 0..<5 { view.keyDown(with: letter) }
        requireTest(outcome == nil, "holding the key is not a second answer")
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

// 正在识别或复核时挪动选区：候选框会被清掉或错位，原文就跟着复制出去了。
private func checkReviewLock() throws {
    let page = try written(1000, 500, [("password: hunter2secret", 120, 200), ("ordinary line of text", 120, 320)])
    func start() -> (view: OverlayView, outcome: () -> Outcome?) {
        let view = OverlayView(size: CGSize(width: 1000, height: 500), image: page, scale: 1, windows: [], origin: .zero)
        var outcome: Outcome?
        view.done = { outcome = $0 }
        view.select(CGRect(x: 60, y: 60, width: 800, height: 380))
        return (view, { outcome })
    }
    let arrows = (123...126).map { key(UInt16($0), "", .shift) }

    // 识别还没回来就按方向键：框必须仍然对得上画面。
    let (view, outcome) = start(), canvas = view.canvas!, place = canvas.frame
    view.perform(.mask)
    for _ in 0..<4 { view.keyDown(with: arrows[2]) }
    wait("masks are found") { canvas.reviewing }
    requireTest(canvas.frame == place, "the selection stays while text is read")
    let found = canvas.candidates
    requireTest(try found == Privacy.candidates(canvas.image), "masks line up with the picture")
    // 复核中：方向键和删除键都不能动候选框。
    for event in arrows + [key(51)] { view.keyDown(with: event) }
    requireTest(canvas.reviewing && canvas.candidates == found && canvas.frame == place, "nothing moves during review")
    view.keyDown(with: key(36, "\r"))
    requireTest(outcome() == nil && !canvas.reviewing && canvas.marks.count == found.count, "Return confirms the masks first")
    // 确认之后可以再挪，遮挡跟着画面走。
    view.keyDown(with: arrows[2])
    requireTest(canvas.frame != place, "moving works again after review")
    view.keyDown(with: key(36, "\r"))
    guard case .copy(let image)? = outcome() else { requireTest(false, "copied"); return }
    let text = read(image)
    requireTest(!text.contains("hunter2") && text.contains("ordinary"), "the secret is masked in the copy: \(text)")
}

// 系统中途停掉采集：文件能写完，但要说清楚没录完。自己停的（点停止、从系统菜单里停）不算。
// 停之前画面静止了几秒的，也要正常写完，时长和实际一致。
private func checkInterruptedRecording() throws {
    let chosen = SCStreamError.Code.userStopped.rawValue
    for (code, cut, still) in [(-3815, true, 0), (chosen, false, 0), (nil, false, 0.3), (nil, false, 5)] as [(Int?, Bool, Double)] {
        let what = "stop reason \(code.map(String.init) ?? "button"), still for \(still) s"
        let folder = try temporary("interrupted")
        defer { try? FileManager.default.removeItem(at: folder) }
        let recorder = Recorder(screen: NSScreen.main!, area: CGRect(x: 0, y: 0, width: 640, height: 400),
                                url: folder.appendingPathComponent("a.mp4"), audio: false)
        let (writer, video, _) = try Recorder.writer(recorder.url, width: 640, height: 400, audio: false)
        requireTest(writer.startWriting(), "writer starts")
        let stream = SCStream(filter: SCContentFilter(), configuration: SCStreamConfiguration(), delegate: recorder)
        (recorder.writer, recorder.video, recorder.stream) = (writer, video, stream)
        func elapsed(_ since: CMTime) -> Double { CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), since)) }
        let start = CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: 2 + still, preferredTimescale: 1000))
        for i in 0..<20 {
            wait("writer ready") { video.isReadyForMoreMediaData }
            recorder.stream(stream, didOutputSampleBuffer: frame(CMTimeAdd(start, CMTime(value: CMTimeValue(i), timescale: 10))), of: .screen)
        }
        var result: Result<URL, Error>?
        recorder.done = { result = $0 }
        let least = elapsed(start)
        if let code { recorder.stream(stream, didStopWithError: NSError(domain: SCStreamErrorDomain, code: code)) } else { recorder.finish() }
        wait("recording ends") { result != nil }
        let most = elapsed(start)
        requireTest(writer.status == .completed, "\(what): the file is finished · \(writer.error.map { "\($0 as NSError)" } ?? "")")
        guard case .success? = result else { requireTest(false, "\(what): the recording is kept"); return }
        requireTest(Recorder.playable(recorder.url), "\(what): the recording plays")
        requireTest(recorder.interrupted == cut, "\(what): reported as cut short: \(cut)")
        let seconds = CMTimeGetSeconds(AVURLAsset(url: recorder.url).duration)
        requireTest(seconds > least - 0.1 && seconds < most + 0.1, "\(what): lasts \(seconds) s, really \(least)…\(most) s")
    }
}
private func frame(_ time: CMTime) -> CMSampleBuffer {
    var pixels: CVPixelBuffer?, format: CMVideoFormatDescription?, buffer: CMSampleBuffer?
    CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels!, formatDescriptionOut: &format)
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels!, formatDescription: format!,
                                             sampleTiming: &timing, sampleBufferOut: &buffer)
    let info = CMSampleBufferGetSampleAttachmentsArray(buffer!, createIfNecessary: true) as! [NSMutableDictionary]
    info[0][SCStreamFrameInfo.status.rawValue] = SCFrameStatus.complete.rawValue
    return buffer!
}

// 长图要压缩一会儿：写剪贴板之前又复制了别的，后来的优先，长图也不能丢。
private func checkCopyOrder() throws {
    let c = bitmap(2000, 9000)!
    arc4random_buf(c.data!, c.bytesPerRow * 9000)
    let long = c.makeImage()!, app = App()
    app.exitsWhenIdle = false
    func toast() -> String { (app.toast?.contentView?.subviews.first as? NSTextField)?.stringValue ?? "" }
    func finish() { wait("copies finish") { app.activity.running == 0 } }
    let before = Store.list().count

    app.deliver(long, app: "")
    finish()
    requireTest(clipboardSize() == "2000x9000", "a long image is copied when nothing else was")
    app.deliver(long, app: "")
    app.deliver(plain(300, 200), app: "")
    finish()
    requireTest(clipboardSize() == "300x200", "the later capture wins: \(clipboardSize())")
    app.deliver(long, app: "")
    requireTest(copyText("typed elsewhere"), "text copied")
    finish()
    requireTest(clipboard.string(forType: .string) == "typed elsewhere", "text copied meanwhile stays")
    requireTest(toast().contains("没有覆盖") && Store.list().count == before + 4, "every image is still in the library: \(toast())")

    Prefs.autoSave = false
    app.deliver(long, app: "")
    requireTest(copyText("typed elsewhere"), "text copied")
    finish()
    let editor = NSApp.windows.compactMap { $0.isVisible ? $0.delegate as? Editor : nil }.first
    requireTest(editor?.unsaved == true && Store.list().count == before + 4, "without a library the image opens instead of vanishing")
    editor?.window.close()
    Prefs.autoSave = true

    // 取字：提示条不带原文；期间复制过别的，就改为弹出结果窗口。
    let code = try written(700, 120, [("code 837261 for 62220212345", 20, 40)])
    Prefs.textWindow = false
    app.readText(code)
    finish()
    requireTest(clipboard.string(forType: .string)?.contains("837261") == true, "text is copied")
    requireTest(toast().contains("已复制") && !toast().contains("837") && !toast().contains("code"), "the notice shows no text: \(toast())")
    app.readText(code)
    requireTest(copyText("typed elsewhere"), "text copied")
    finish()
    requireTest(clipboard.string(forType: .string) == "typed elsewhere", "recognised text does not replace it")
    let window = NSApp.windows.first { $0.isVisible && $0.delegate is TextResult }
    requireTest(window != nil, "and is shown in its window")
    window?.close()
    Prefs.textWindow = true
}

// 截图库开着时文件被别的程序原地换掉：预览要跟着变，没看过的内容不能直接复制出去。
private func checkReplacedFile() throws {
    let url = try Store.save(png(plain(600, 400, 0)), app: "Replaced")
    let library = Library()
    var message = ""
    library.notify = { message = $0 }
    library.show()
    let grid = library.window.contentView!.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSCollectionView }.first!
    func index() -> IndexPath { IndexPath(item: Store.list().firstIndex { $0.url.lastPathComponent == url.lastPathComponent }!, section: 0) }
    func brightness() -> CGFloat {
        guard let view = grid.item(at: index())?.view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return -1 }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.colorAt(x: rep.pixelsWide/2, y: rep.pixelsHigh/6)?.usingColorSpace(.sRGB)?.brightnessComponent ?? -1
    }
    grid.scrollToItems(at: [index()], scrollPosition: .centeredVertically)
    wait("first preview") { (0...0.2).contains(brightness()) }

    // 原地写入：路径、名字、顺序都不变。
    try png(plain(600, 400, 1)).write(to: url)
    clipboard.clearContents()
    grid.selectionIndexPaths = [index()]
    library.perform(NSSelectorFromString("copySelected"))
    requireTest(clipboard.data(forType: .png) == nil && message.contains("有变化"), "an unseen version is not copied: \(message)")
    wait("the preview follows the file") { brightness() > 0.8 }
    grid.selectionIndexPaths = [index()]
    library.perform(NSSelectorFromString("copySelected"))
    requireTest(clipboardSize() == "600x400" && message.contains("已复制"), "copied after a fresh look")

    grid.selectionIndexPaths = [index()]
    try FileManager.default.removeItem(at: url)
    clipboard.clearContents()
    library.perform(NSSelectorFromString("copySelected"))
    requireTest(message.contains("有变化") && clipboard.types?.isEmpty != false, "a missing file is not reported as copied: \(message)")
    library.window.close()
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

// 自选存放位置：换过去、记住、恢复默认；文件夹不在或写不进去时要报错，不能悄悄换地方。
private func checkFolder() throws {
    let files = FileManager.default, base = try temporary("folder"), root = Store.root, standard = Store.standard
    Store.standard = base.appendingPathComponent("Pictures/CaptureAnything", isDirectory: true)
    Store.root = Store.standard
    defer { Store.standard = standard; Store.root = root; Prefs.folder = nil; try? files.removeItem(at: base) }
    let chosen = base.appendingPathComponent("我的 截图", isDirectory: true)
    try files.createDirectory(at: chosen, withIntermediateDirectories: true)
    let picture = try png(plain(200, 200))
    try picture.write(to: chosen.appendingPathComponent("family.png"))
    let old = try Store.save(picture, app: "Before")

    let library = Library(), app = App()
    app.exitsWhenIdle = false
    var message = ""
    library.notify = { message = $0 }
    library.relocate(chosen)
    let expected = chosen.appendingPathComponent("CaptureAnything")
    requireTest(Store.root.path == expected.path && Prefs.folder == expected.path, "the choice is used and remembered: \(Store.root.path)")
    requireTest(library.shown.isEmpty && files.fileExists(atPath: old.path) && message.contains("原来的文件夹"),
                "other pictures stay out, earlier captures stay put: \(message)")
    requireTest(try files.contentsOfDirectory(atPath: expected.path).isEmpty, "the write test leaves nothing behind")
    let new = try Store.save(picture, app: "After")
    requireTest(new.path.hasPrefix(expected.path + "/") && Store.list().count == 1, "captures go to the new folder")
    library.relocate(expected)
    requireTest(Store.root.path == expected.path, "choosing the folder itself does not nest another")

    // 写不进去：位置不变。
    let locked = base.appendingPathComponent("locked", isDirectory: true)
    try files.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
    library.relocate(locked)
    requireTest(Store.root.path == expected.path && Prefs.folder == expected.path && message.contains("没能"),
                "an unwritable folder is refused: \(message)")

    // 文件夹被移走（或硬盘拔掉）：报错，不重建旧路径；图仍进剪贴板，并说明没存成。
    let away = base.appendingPathComponent("away")
    try files.moveItem(at: chosen, to: away)
    var failed = false
    do { try Store.save(picture, app: "Lost") } catch CaptureError.folder { failed = true }
    requireTest(failed && !Store.reachable && !files.fileExists(atPath: chosen.path), "a missing folder is reported, not recreated")
    clipboard.clearContents()
    app.deliver(plain(320, 200), app: "Lost")
    wait("copy finishes") { app.activity.running == 0 }
    let toast = (app.toast?.contentView?.subviews.first as? NSTextField)?.stringValue ?? ""
    requireTest(clipboardSize() == "320x200" && toast.contains("找不到截图文件夹"), "copied, and the failure is shown: \(toast)")
    try files.moveItem(at: away, to: chosen)
    requireTest(Store.reachable && Store.list().count == 1, "it works again once the folder is back")

    library.relocate(nil)
    requireTest(Store.root.path == Store.standard.path && Prefs.folder == nil && library.shown.count == 1,
                "back to the default, where the earlier capture still is")
    library.relocate(Store.standard.deletingLastPathComponent())
    requireTest(Prefs.folder == nil, "choosing the default place by hand is the default")
    library.window.close()
}

private func checkOfficialLinks() {
    let good = "https://github.com/Serenbuild/CaptureAnything/releases/download/v1/a.dmg"
    requireTest(Updater.official(URL(string: good)!), "our release")
    requireTest(Updater.official(URL(string: "https://github.com/Serenbuild/CaptureAnything/releases/tag/v1.0.0")!), "release page")
    for bad in [good + "?next=other", good.replacingOccurrences(of: "github.com", with: "github.com:8443"),
                good.replacingOccurrences(of: "github.com", with: "user@github.com"),
                good.replacingOccurrences(of: "v1", with: "%2F"),
                "https://github.com/Serenbuild/CaptureAnything/issues/1",
                "http://github.com/Serenbuild/CaptureAnything/a.dmg", "https://github.com.example.com/Serenbuild/CaptureAnything/a",
                "https://github.com/someone/CaptureAnything/a.dmg", "https://github.com/Serenbuild/CaptureAnything/../../x/a.dmg",
                "file:///Applications/Calculator.app"] {
        requireTest(!Updater.official(URL(string: bad)!), "refused: \(bad)")
    }
}
