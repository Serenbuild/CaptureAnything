import AppKit

enum Tool: Int, CaseIterable {
    case rectangle, oval, arrow, pen, highlight, text, number, pixelate, mask
    var title: String {
        ["矩形", "椭圆", "箭头", "画笔", "高亮", "文字", "序号", "马赛克", "实色遮挡"][rawValue]
    }
    var symbol: String {
        ["rectangle","circle","arrow.up.right","pencil.tip","highlighter","textformat",
         "1.circle","square.grid.3x3.fill","rectangle.fill"][rawValue]
    }
}

struct Mark {
    var tool: Tool
    var color: NSColor
    var line: CGFloat
    var points: [CGPoint]
    var label = ""
    var tile: NSImage?
    var bounds: CGRect { box(points[0], points[points.count-1]).integral }
    static func cover(_ rect: CGRect) -> Mark {
        Mark(tool: .mask, color: .black, line: 1,
             points: [rect.origin, CGPoint(x: rect.maxX, y: rect.maxY)])
    }

    func draw() {
        guard let first = points.first, let last = points.last else { return }
        let rect = box(first, last)
        color.setStroke()
        color.setFill()
        let p = NSBezierPath()
        p.lineWidth = line
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        switch tool {
        case .rectangle: p.append(NSBezierPath(rect: rect))
        case .oval: p.append(NSBezierPath(ovalIn: rect))
        case .arrow:
            let angle = atan2(last.y-first.y, last.x-first.x)
            let length = min(hypot(last.y-first.y, last.x-first.x)*0.45, line*5)
            p.move(to: first); p.line(to: last)
            for delta: CGFloat in [-0.5,0.5] {
                p.move(to: last)
                p.line(to: CGPoint(x: last.x - length*cos(angle+delta), y: last.y - length*sin(angle+delta)))
            }
        case .pen, .highlight:
            if tool == .highlight {
                NSColor.systemYellow.withAlphaComponent(0.42).setStroke()
                p.lineWidth = 6 * line
            }
            p.move(to: first)
            for point in points.dropFirst() { p.line(to: point) }
        case .pixelate:
            guard let tile else {
                NSColor.black.setFill()
                NSBezierPath(rect: bounds).fill()
                return
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .none
            tile.draw(in: bounds, from: .zero, operation: .copy, fraction: 1,
                      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
            NSGraphicsContext.restoreGraphicsState()
            return
        case .mask:
            NSColor.black.setFill()
            NSBezierPath(rect: rect.integral).fill()
            return
        case .number, .text:
            let badge = tool == .number
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: badge ? NSColor.white : color,
                .font: NSFont.systemFont(ofSize: line * (badge ? 4.5 : 6), weight: .semibold)
            ]
            let size = (label as NSString).size(withAttributes: attrs)
            var at = first
            if badge {
                let r = max(line*4.2, size.width*0.65)
                NSBezierPath(ovalIn: CGRect(x: first.x-r, y: first.y-r, width: 2*r, height: 2*r)).fill()
                at = CGPoint(x: first.x - size.width/2, y: first.y - size.height/2)
            }
            (label as NSString).draw(at: at, withAttributes: attrs)
            return
        }
        p.stroke()
    }
}

final class Canvas: NSView {
    let image: CGImage
    let preview: NSImage
    let nativeScale: CGFloat
    var zoom: CGFloat = 1
    var tool: Tool = .rectangle
    var ink: NSColor = .systemRed
    var thickness: CGFloat = 3
    var marks = [Mark]()
    var undone = [Mark]()
    var draft: Mark?
    var locked = false
    var candidates = [CGRect]()
    var skipped = Set<Int>()
    var reviewing: Bool { !candidates.isEmpty }
    var changed: (() -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    init(image: CGImage, scale: CGFloat) {
        self.image = image
        nativeScale = scale
        let size = CGSize(width: image.width, height: image.height)
        preview = NSImage(cgImage: image, size: size)
        super.init(frame: CGRect(origin: .zero, size: size))
    }
    required init?(coder: NSCoder) { fatalError() }
    func resize(_ factor: CGFloat) {
        zoom = factor
        setFrameSize(CGSize(width: CGFloat(image.width)*zoom, height: CGFloat(image.height)*zoom))
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        preview.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.cgContext.scaleBy(x: zoom, y: zoom)
        paintMarks()
        draft?.draw()
        for (i, r) in candidates.enumerated() {
            if !skipped.contains(i) { Mark.cover(r).draw() }
            (skipped.contains(i) ? NSColor.systemOrange : NSColor.systemMint).setStroke()
            let outline = NSBezierPath(rect: r)
            outline.lineWidth = 2/zoom
            outline.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    func paintMarks() {
        // Draw solid redactions last, even when a later mosaic overlaps one.
        for mark in marks where mark.tool != .mask { mark.draw() }
        for mark in marks where mark.tool == .mask { mark.draw() }
    }
    func acceptMasks() {
        for (index, r) in candidates.enumerated() where !skipped.contains(index) {
            commit(.cover(r))
        }
        candidates.removeAll()
        skipped.removeAll()
        update()
    }
    func export() throws -> CGImage {
        guard !locked, !reviewing else { throw CaptureError.bitmap }
        if marks.isEmpty { return image }
        return try flattened(image) { _ in self.paintMarks() }
    }
    private func position(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x/zoom, y: p.y/zoom)
    }
    override func mouseDown(with event: NSEvent) {
        guard !locked else { return }
        window?.makeFirstResponder(self)
        let pt = position(event)
        if reviewing {
            if let index = candidates.lastIndex(where: { $0.contains(pt) }) {
                if !skipped.insert(index).inserted { skipped.remove(index) }
                update()
            }
            return
        }
        var m = Mark(tool: tool, color: ink, line: thickness*nativeScale, points: [pt])
        if tool == .text {
            let alert = NSAlert()
            alert.messageText = "添加文字"
            let field = NSTextField(frame: NSRect(x: 0,y: 0,width: 320,height: 26))
            field.placeholderString = "输入标注内容"
            alert.accessoryView = field
            alert.addButton(withTitle: "添加")
            alert.addButton(withTitle: "取消")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return }
            m.label = field.stringValue
            commit(m)
        } else if tool == .number {
            m.label = String(1 + marks.filter { $0.tool == .number }.count)
            commit(m)
        } else { draft = m }
    }
    override func mouseDragged(with event: NSEvent) {
        guard draft != nil else { return }
        let pt = position(event)
        if tool == .pen || tool == .highlight { draft?.points.append(pt) }
        else if let first = draft?.points.first { draft?.points = [first, pt] }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard var m = draft else { return }
        draft = nil
        if m.tool == .pixelate {
            let r = m.bounds.intersection(CGRect(origin: .zero,size: preview.size))
            guard !r.isEmpty else { needsDisplay = true; return }
            m.points = [r.origin,CGPoint(x: r.maxX,y: r.maxY)]
            m.tile = mosaic(image, rect: r, block: m.line*5)
        }
        if m.points.first != m.points.last || m.points.count > 2 { commit(m) }
        needsDisplay = true
    }
    func commit(_ m: Mark) {
        marks.append(m); undone.removeAll(); update()
    }
    func step(back: Bool) {
        guard !locked, !reviewing else { return }
        if back, let m = marks.popLast() { undone.append(m) }
        if !back, let m = undone.popLast() { marks.append(m) }
        update()
    }
    func update() { needsDisplay = true; changed?() }
}
