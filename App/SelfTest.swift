import AppKit

func requireTest(_ condition: Bool, _ message: String) {
    if !condition {
        FileHandle.standardError.write(Data(("FAILED: " + message + "\n").utf8))
        exit(1)
    }
}

/// 自检卡住时不干等：到时限还没跑完，就打印各线程停在哪里，再退出。
private func watchdog(_ limit: TimeInterval = 300) {
    DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + limit) {
        let report = FileManager.default.temporaryDirectory.appendingPathComponent("capture-stuck-\(UUID().uuidString).txt")
        let sample = Process()
        sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        sample.arguments = ["\(getpid())", "2", "-file", report.path]
        try? sample.run()
        sample.waitUntilExit()
        let lines = ((try? String(contentsOf: report, encoding: .utf8)) ?? "no sample").split(separator: "\n")
            .prefix { !$0.hasPrefix("Binary Images") }   // 后面全是系统库清单
        try? FileManager.default.removeItem(at: report)
        FileHandle.standardError.write(Data((lines.prefix(3000).joined(separator: "\n") +
            "\nFAILED: self-test still running after \(Int(limit)) seconds\n").utf8))
        _exit(1)   // 主线程可能正占着锁，不走正常的退出流程
    }
}

func selfTest() throws {
    watchdog()
    Film.quiet = true
    try checkDocumentStitch()
    let w = 1200, h = 2560
    guard let ctx = bitmap(w,h) else { throw CaptureError.bitmap }
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 20, y: h-50, width: 50, height: 50))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    for (label, y) in [("Capture 47582", 140), ("demo@example.com", 690), ("本地截图工具", 1830), ("Preview 73946", 2300)] {
        (label as NSString).draw(at: NSPoint(x: 80, y: h-y),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: 58, weight: .medium),
                                                  .foregroundColor: NSColor.black])
    }
    NSGraphicsContext.restoreGraphicsState()
    guard let original = ctx.makeImage() else { throw CaptureError.bitmap }
    let joiner = try Joiner(original)
    requireTest(joiner.push(original) == 0, "duplicate frame")
    let image = try joiner.finish()
    let encoded = try png(image)
    requireTest(encoded.prefix(4) == Data([137,80,78,71]), "PNG encoder")
    let paint = try flattened(image) { _ in
        NSColor.black.setFill()
        NSBezierPath(rect: NSRect(x: 20,y: 0,width: 50,height: 50)).fill()
    }
    func red(_ image: CGImage) -> UInt8 {
        let bytes = image.dataProvider!.data!
        return CFDataGetBytePtr(bytes)![image.bytesPerRow*20+40*4+2]
    }
    requireTest(red(image) > 240 && red(paint) < 5, "mask coordinate system")
    let result = try TextReader.read(paint)
    print("Vision fixture:", result)
    let compact = result.filter { !$0.isWhitespace }
    requireTest(compact.contains("47582") && compact.contains("73946"), "OCR at both ends")
    requireTest(compact.contains("本地截图工具"), "Chinese OCR")
    requireTest(compact.components(separatedBy: "本地截图工具").count == 2, "no duplicated overlap")
    for sample in ["138 0013 8000", "+86-13800138000", "demo@example.com", "11010119900307001X",
                   "4111 1111 1111 1111", "验证码：4562", "密码：hello", "192.0.2.8"] {
        requireTest(Privacy.kind(sample) != nil, "candidate " + sample)
    }
    requireTest(Privacy.kind("Capture 47582") == nil, "ordinary line")
    let regions = try Privacy.candidates(paint)
    requireTest(regions.contains { $0.contains(CGPoint(x: 200,y: 665)) }, "OCR to mask geometry")
    let canvas = Canvas(image: paint, scale: 2)
    canvas.candidates = regions
    requireTest((try? canvas.export()) == nil, "review must precede export")
    canvas.acceptMasks()
    let covered = try canvas.export()
    let cleaned = try TextReader.read(covered)
    requireTest(!cleaned.contains("@") && cleaned.contains("47582"), "flattened OCR output")
    canvas.step(back: true)
    requireTest(canvas.marks.count == regions.count-1 && canvas.canRedo, "undo candidate")
    canvas.step(back: false)
    let r = CGRect(x: 0,y: 0,width: 150,height: 150)
    var tile = Mark(tool: .pixelate,color: .black,line: 4,points: [.zero,CGPoint(x: 150,y: 150)])
    tile.tile = mosaic(image,rect: r,block: 20)
    requireTest(tile.tile?.size.width == 7, "mosaic downsample")
    let other = Canvas(image: image,scale: 2)
    other.commit(.cover(CGRect(x: 20,y: 0,width: 50,height: 50)))
    other.commit(tile)
    let combined = try other.export()
    requireTest(red(combined) < 5, "mosaic cannot uncover redaction")
    print("PASS: PNG, tiled OCR, privacy rules, review, undo, mask geometry and mosaic layering")
}

func checkDocumentStitch() throws {
    let w = 900, h = 620
    let offsets = [0,37,103,275,516,531,810,1054,1350]
    let total = h + offsets.last!
    guard let c = bitmap(w,total) else { throw CaptureError.bitmap }
    c.setFillColor(CGColor(gray: 1,alpha: 1))
    c.fill(CGRect(x: 0,y: 0,width: w,height: total))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    for index in 0..<(total/37) {
        let x = 30 + (index*71)%150
        let label = "第 \(index) 行  ·  Document section \(index*7919)  ·  本地拼接测试"
        (label as NSString).draw(at: NSPoint(x: x,y: index*37),
                                withAttributes: [.font: NSFont.systemFont(ofSize: 18),.foregroundColor:NSColor.black])
    }
    NSGraphicsContext.restoreGraphicsState()
    let source = c.makeImage()!
    func frame(_ top: Int) -> CGImage {
        source.cropping(to: CGRect(x: 0,y: top,width: w,height: h))!
    }
    let join = try Joiner(frame(0))
    for top in offsets.dropFirst() {
        let added = join.push(frame(top))
        requireTest(added > 0 && join.rows == h+top, "document at \(top), got \(added)")
    }
    let combined = try join.finish()
    let actual = combined.dataProvider!.data!
    let expected = source.dataProvider!.data!
    requireTest(CFEqual(actual,expected),"pixel equality on rendered document")
    print("PASS: rendered document, nine frames match the source pixel for pixel")
}
