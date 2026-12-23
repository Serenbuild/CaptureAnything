import AppKit

// Render a native rounded viewfinder at each icon size.
for base in [16,32,128,256,512] {
    for factor in [1,2] {
        let px = base * factor
        let size = NSSize(width: px,height: px)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: px,pixelsHigh: px,bitsPerSample: 8,
                                   samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0,bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = g
        let c = g.cgContext
        c.clear(CGRect(origin: .zero,size: size))
        c.scaleBy(x: CGFloat(px)/1024,y: CGFloat(px)/1024)
        let shell = NSBezierPath(roundedRect: CGRect(x: 92,y: 92,width: 840,height: 840),xRadius: 192,yRadius: 192)
        let top = NSColor(srgbRed: 0.20,green: 0.22,blue: 0.26,alpha: 1)
        let bottom = NSColor(srgbRed: 0.045,green: 0.05,blue: 0.065,alpha: 1)
        NSGradient(starting: bottom,ending: top)!.draw(in: shell,angle: 90)
        NSColor.white.setStroke()
        c.translateBy(x: 512,y: 512)
        for _ in 0..<4 {
            let p = NSBezierPath()
            p.move(to: CGPoint(x: -258,y: 113))
            p.line(to: CGPoint(x: -258,y: 177))
            p.curve(to: CGPoint(x: -177,y: 258),controlPoint1: CGPoint(x: -258,y: 230),controlPoint2: CGPoint(x: -230,y: 258))
            p.line(to: CGPoint(x: -113,y: 258))
            p.lineWidth = 58
            p.lineCapStyle = .round
            p.stroke()
            c.rotate(by: .pi/2)
        }
        let lens = NSBezierPath(ovalIn: NSRect(x: -130,y: -130,width: 260,height: 260))
        NSGradient(starting: NSColor(srgbRed: 1,green: 0.27,blue: 0.06,alpha: 1),
                   ending: NSColor(srgbRed: 1,green: 0.71,blue: 0.21,alpha: 1))!.draw(in: lens,angle: 65)
        g.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = factor == 1 ? "" : "@2x"
        let url = URL(fileURLWithPath: "build/AppIcon.iconset/icon_\(base)x\(base)\(suffix).png")
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}
