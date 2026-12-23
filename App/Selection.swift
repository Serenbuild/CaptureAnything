import AppKit

enum Mode: UInt32 {
    case edit = 1, quick, scroll
    var title: String {
        switch self {
        case .edit: return "截图与标注"
        case .quick: return "取字并复制"
        case .scroll: return "滚动截屏"
        }
    }
    var key: String {
        switch self { case .edit: return "A"; case .quick: return "O"; case .scroll: return "L" }
    }
}

final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

func box(_ a: CGPoint, _ b: CGPoint) -> CGRect {
    CGRect(x: min(a.x,b.x), y: min(a.y,b.y), width: abs(a.x-b.x), height: abs(a.y-b.y))
}

final class Selection: NSView {
    let photo: NSImage
    let mode: Mode
    let scale: CGFloat
    var start: CGPoint?
    var area = CGRect.zero
    var done: ((CGRect?) -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    init(frame: CGRect, image: CGImage, mode: Mode, scale: CGFloat) {
        self.mode = mode
        self.scale = scale
        photo = NSImage(cgImage: image, size: frame.size)
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func draw(_ dirty: NSRect) {
        photo.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.black.withAlphaComponent(0.46).setFill()
        let shade = NSBezierPath(rect: bounds)
        shade.windingRule = .evenOdd
        if !area.isEmpty { shade.appendRectSafe(area) }
        shade.fill()
        if !area.isEmpty {
            NSColor.systemMint.setStroke()
            let outline = NSBezierPath(rect: area.insetBy(dx: -0.5, dy: -0.5))
            outline.lineWidth = 1
            outline.stroke()
        }
        let label = area.isEmpty ? "\(mode.title)    拖动框选   ·   空格全屏   ·   Esc 取消" :
            "\(Int(area.width * scale)) × \(Int(area.height * scale)) px"
        let attrs: [NSAttributedString.Key:Any] = [.foregroundColor:NSColor.white,
            .font:NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)]
        let dim = (label as NSString).size(withAttributes: attrs)
        let x = area.isEmpty ? bounds.midX-dim.width/2 : min(area.minX+12,bounds.width-dim.width-16)
        let y = area.isEmpty ? 74 : (area.minY > 41 ? area.minY-30 : min(area.maxY+14,bounds.height-31))
        let r = CGRect(origin: CGPoint(x: x, y: y), size: dim)
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: r.insetBy(dx: -10, dy: -6), xRadius: 8, yRadius: 8).fill()
        (label as NSString).draw(in: r, withAttributes: attrs)
    }
    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        area = .zero
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let p = start else { return }
        area = box(p, convert(event.locationInWindow, from: nil)).integral.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        start = nil
        if area.width >= 4 && area.height >= 4 { done?(area) }
        else { area = .zero; needsDisplay = true }
    }
    override func rightMouseDown(with event: NSEvent) { done?(nil) }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: done?(nil)
        case 49: done?(bounds)
        default: break
        }
    }
}

private extension NSBezierPath {
    func appendRectSafe(_ rect: NSRect) { append(NSBezierPath(rect: rect)) }
}
