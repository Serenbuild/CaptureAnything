import AppKit

private func requireTest(_ condition: Bool, _ message: String) {
    if !condition {
        FileHandle.standardError.write(Data(("FAILED: " + message + "\n").utf8))
        exit(1)
    }
}

func selfTest() throws {
    let w = 1200, h = 2560
    guard let ctx = bitmap(w,h) else { throw CaptureError.bitmap }
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 20, y: h-50, width: 50, height: 50))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    for (label, y) in [("Capture 47582", 140), ("本地截图工具", 1830), ("Preview 73946", 2300)] {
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
    print("PASS: bitmap, PNG, redaction and tiled OCR")
}
