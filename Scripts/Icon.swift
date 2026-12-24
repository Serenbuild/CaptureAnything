import AppKit

// 与 Seren 其他应用同一套做法：玫红渐变圆角底、白色圆头细线。
// 主体是取景框，左上角框外放一个淡粉圆点作点缀。
func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255)/255, green: CGFloat(hex >> 8 & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: 1)
}

for base in [16,32,128,256,512] {
    for factor in [1,2] {
        let px = base * factor
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: px,pixelsHigh: px,bitsPerSample: 8,
                                   samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0,bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = g
        g.cgContext.scaleBy(x: CGFloat(px)/1024,y: CGFloat(px)/1024)
        let shell = NSBezierPath(roundedRect: CGRect(x: 95,y: 95,width: 834,height: 834),xRadius: 190,yRadius: 190)
        // 渐变用纯色细条拼：系统渐变会掺抖动噪点，PNG 压不下去，图标会大一倍。
        let stops = NSGradient(colorsAndLocations: (rgb(0xE16C94), 0), (rgb(0xD1244F), 0.55), (rgb(0xB91F46), 1))!
        NSGraphicsContext.saveGraphicsState()
        shell.addClip()
        let angle = -60 * CGFloat.pi / 180
        let reach = 834 / 2 * (abs(cos(angle)) + abs(sin(angle))), steps = 192
        let turn = NSAffineTransform()
        turn.translateX(by: 512, yBy: 512)
        turn.rotate(byRadians: angle)
        turn.concat()
        for i in 0..<steps {
            let width = 2 * reach / CGFloat(steps)
            stops.interpolatedColor(atLocation: (CGFloat(i) + 0.5) / CGFloat(steps)).setFill()
            CGRect(x: -reach + CGFloat(i) * width, y: -720, width: width + 2, height: 1440).fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // 小尺寸下细线会发虚，单独加粗。
        let line: CGFloat = px <= 32 ? 70 : px <= 64 ? 58 : 46
        let dot: CGFloat = px <= 32 ? 52 : 40
        let low: CGFloat = 300, high: CGFloat = 724, arm: CGFloat = 124
        NSColor.white.setStroke()
        for (x, y, dx, dy) in [(low,low,arm,arm), (high,low,-arm,arm), (low,high,arm,-arm), (high,high,-arm,-arm)] {
            let p = NSBezierPath()
            p.move(to: CGPoint(x: x, y: y+dy))
            p.appendArc(from: CGPoint(x: x, y: y), to: CGPoint(x: x+dx, y: y), radius: 66)
            p.line(to: CGPoint(x: x+dx, y: y))
            p.lineWidth = line
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            p.stroke()
        }
        rgb(0xFFDBE6).setFill()
        NSBezierPath(ovalIn: CGRect(x: 228-dot, y: 796-dot, width: 2*dot, height: 2*dot)).fill()

        g.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = factor == 1 ? "" : "@2x"
        let url = URL(fileURLWithPath: "build/AppIcon.iconset/icon_\(base)x\(base)\(suffix).png")
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}
