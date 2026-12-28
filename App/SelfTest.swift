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
    try checkWideStitch()
    try checkWideText()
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

/// 行列互换：横向的用例拿竖向的素材转过来用。
func transposed(_ image: CGImage) -> CGImage {
    let from = bitmap(image.width, image.height)!, to = bitmap(image.height, image.width)!
    from.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    sa_transpose(from.data!.assumingMemoryBound(to: UInt32.self), Int32(image.width), Int32(image.height),
                 to.data!.assumingMemoryBound(to: UInt32.self))
    return to.makeImage()!
}

/// 白底黑字的一张宽图，每段文字给出左上角位置。
private func sheet(_ w: Int, _ h: Int, _ cells: [(String, CGFloat, CGFloat)], size: CGFloat = 18, rules: Int = 0) throws -> CGImage {
    guard let c = bitmap(w, h) else { throw CaptureError.bitmap }
    c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.setFillColor(CGColor(gray: 0.85, alpha: 1))
    if rules > 0 { for x in stride(from: 0, to: w, by: rules) { c.fill(CGRect(x: x, y: 0, width: 1, height: h)) } }
    return try flattened(c.makeImage()!) { _ in
        for (text, x, y) in cells {
            (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size),
                                                                             .foregroundColor: NSColor.black])
        }
    }
}

// 横向滚动的表格：首列冻结，列宽相同。接出来要和原表逐像素一致，首列只留一次。
func checkWideStitch() throws {
    let w = 900, h = 420, frozen = 140, column = 130
    let offsets = [0,37,103,275,516,531,810,1054,1350]
    let total = w - frozen + offsets.last!
    var cells = [(String, CGFloat, CGFloat)](), names = [(String, CGFloat, CGFloat)]()
    for row in 0..<(h/30) {
        names.append(("项目 \(row*37 % 101)", 10, CGFloat(row*30 + 4)))
        for i in 0..<(total/column + 1) {
            cells.append((row == 0 ? "\(i + 1) 月" : "\((i*7919 + row*104729) % 9973)", CGFloat(i*column + 12), CGFloat(row*30 + 4)))
        }
    }
    let table = try sheet(total, h, cells, rules: column), side = try sheet(frozen, h, names)
    func view(_ left: Int, _ width: Int) -> CGImage {
        let c = bitmap(width, h)!
        c.draw(side, in: CGRect(x: 0, y: 0, width: frozen, height: h))
        c.draw(table.cropping(to: CGRect(x: left, y: 0, width: width - frozen, height: h))!,
               in: CGRect(x: frozen, y: 0, width: width - frozen, height: h))
        return c.makeImage()!
    }
    let join = try Joiner(view(0, w), sideways: true)
    requireTest(join.rows == w && join.push(view(0, w)) == 0, "the first screen, sideways")
    for (from, to) in zip(offsets, offsets.dropFirst()) {
        let added = join.push(view(to, w))
        requireTest(added == to - from, "table at \(to), got \(added)")
    }
    requireTest(join.push(view(offsets.last! - 60, w)) == -3, "going back left adds nothing")
    let combined = try join.finish(), expected = view(0, total + frozen)
    requireTest(combined.width == total + frozen && combined.height == h, "size \(combined.width) × \(combined.height)")
    requireTest(CFEqual(combined.dataProvider!.data!, expected.dataProvider!.data!), "pixel equality on a wide table")
    print("PASS: wide table with a frozen column, nine frames match the source pixel for pixel")
}

// 很宽的图左右分块识别：跨过分界的字不丢、不重复，压在分界上的手机号照样能找到。
func checkWideText() throws {
    let w = 9000, words = (0..<45).map { "\(40000 + $0*379)" }
    var cells = words.enumerated().map { ($1, CGFloat($0*200 + 20), CGFloat(40)) }
    let font = [NSAttributedString.Key.font: NSFont.systemFont(ofSize: 30)]
    let phone = "13800138000", width = (phone as NSString).size(withAttributes: font).width
    let cuts = stride(from: TextReader.column, to: w, by: TextReader.column).map { CGFloat($0) }
    for cut in cuts { cells.append((phone, cut - width/2, 140)) }
    cells.append(("横向长图也要能取字", cuts[0] - 100, 230))
    let image = try sheet(w, 300, cells, size: 30)
    let text = try TextReader.read(image), compact = text.filter { !$0.isWhitespace }
    let tokens = text.split(whereSeparator: \.isWhitespace)   // 只用数字：大小写和 I、l 系统会认混，与分块无关
    func count(_ s: String) -> Int { tokens.filter { $0 == s }.count }
    let wrong = words.filter { count($0) != 1 }
    requireTest(wrong.isEmpty, "each word is read once, not so: \(wrong) in \(text)")
    requireTest(count(phone) == cuts.count && compact.components(separatedBy: "横向长图也要能取字").count == 2, "text across a tile edge: \(text)")
    let masks = try Privacy.candidates(image)
    for cut in cuts {
        let number = CGRect(x: cut - width/2 + 2, y: 146, width: width - 4, height: 22)
        requireTest(masks.contains { $0.contains(number) }, "the number at \(cut) is covered: \(masks)")
    }
    let editor = Editor(image, scale: 2, screen: NSScreen.main!)
    requireTest(editor.canvas.zoom*CGFloat(image.height) > 100, "a wide image opens at a readable size: \(editor.canvas.zoom)")
    editor.window.close()
    print("PASS: text and phone numbers across the tiles of a wide image")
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
