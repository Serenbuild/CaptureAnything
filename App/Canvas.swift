import AppKit

enum Tool: Int, CaseIterable {
    case rectangle, oval, arrow, pen, highlight, text, number, pixelate, mask
    var title: String {
        [L("矩形", "Rectangle"), L("椭圆", "Oval"), L("箭头", "Arrow"), L("画笔", "Pen"), L("高亮", "Highlighter"), L("文字", "Text"), L("序号", "Number"), L("马赛克", "Pixelate"), L("实色遮挡", "Solid mask")][rawValue]
    }
    var symbol: String {
        ["rectangle","circle","arrow.up.right","pencil.tip","highlighter","t.square",
         "1.circle","square.grid.3x3.fill","rectangle.fill"][rawValue]
    }
}

let palette: [NSColor] = [.systemRed, .systemOrange, .systemGreen, .systemBlue, .black, .white]
var paletteNames: [String] {
    [L("红色", "Red"), L("橙色", "Orange"), L("绿色", "Green"), L("蓝色", "Blue"), L("黑色", "Black"), L("白色", "White")]
}

func box(_ a: CGPoint, _ b: CGPoint) -> CGRect {
    CGRect(x: min(a.x,b.x), y: min(a.y,b.y), width: abs(a.x-b.x), height: abs(a.y-b.y))
}

private func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let length = dx*dx + dy*dy
    let t = length == 0 ? 0 : max(0, min(1, ((p.x-a.x)*dx + (p.y-a.y)*dy) / length))
    return hypot(p.x - a.x - t*dx, p.y - a.y - t*dy)
}

struct Mark {
    var tool: Tool
    var color: NSColor
    var line: CGFloat
    var points: [CGPoint]
    var label = ""
    var tile: NSImage?
    /// 马赛克实际取样的范围：标注可以有一部分拖到画面外，拖回来时大小不变。
    var tileRect = CGRect.zero
    var bounds: CGRect { box(points[0], points[points.count-1]).integral }
    static func cover(_ rect: CGRect) -> Mark {
        Mark(tool: .mask, color: .black, line: 1,
             points: [rect.origin, CGPoint(x: rect.maxX, y: rect.maxY)])
    }

    private var textAttributes: [NSAttributedString.Key: Any] {
        [.foregroundColor: tool == .number ? (color == .white ? NSColor.black : NSColor.white) : color,
         .font: NSFont.systemFont(ofSize: line * (tool == .number ? 4.5 : 6), weight: .semibold)]
    }

    private var badgeRadius: CGFloat {
        max(line*4.2, (label as NSString).size(withAttributes: textAttributes).width*0.65)
    }

    /// 文字的底色取和字色反差大的一边，什么画面上都读得清。
    static func backdrop(for color: NSColor) -> NSColor {
        color.luminance > 0.5 ? NSColor(white: 0.12, alpha: 1) : .white
    }
    private var padding: CGSize { CGSize(width: line*2, height: line) }

    /// 选中框：控制点和缩放都以它为准。
    var frame: CGRect {
        let first = points[0]
        switch tool {
        case .text:
            return CGRect(origin: first, size: (label as NSString).size(withAttributes: textAttributes))
                .insetBy(dx: -padding.width, dy: -padding.height)
        case .number:
            return CGRect(x: first.x, y: first.y, width: 0, height: 0).insetBy(dx: -badgeRadius, dy: -badgeRadius)
        default:
            return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) {
                $0.union(CGRect(origin: $1, size: .zero))
            }
        }
    }

    /// 文字和序号是四个角，箭头是两端，其余是从左上起顺时针的八个点。
    var handles: [CGPoint] {
        let r = frame
        let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                       CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        switch tool {
        case .arrow: return [points[0], points[points.count-1]]
        case .text, .number: return corners
        default:
            return [corners[0], CGPoint(x: r.midX, y: r.minY), corners[1], CGPoint(x: r.maxX, y: r.midY),
                    corners[2], CGPoint(x: r.midX, y: r.maxY), corners[3], CGPoint(x: r.minX, y: r.midY)]
        }
    }

    /// 把第 handle 个控制点挪动 delta 之后的样子；缩得太小时返回 nil。
    func resized(handle: Int, by delta: CGPoint, minimumLine: CGFloat) -> Mark? {
        var m = self
        let from = handles[handle]
        let to = CGPoint(x: from.x + delta.x, y: from.y + delta.y)
        switch tool {
        case .arrow:
            m.points[handle == 0 ? 0 : points.count-1] = to
        case .text, .number:
            // 拖角改的是字号；文字固定对角，序号固定圆心。
            let anchor = tool == .number ? points[0] : handles[(handle+2) % 4]
            let dx = from.x - anchor.x, dy = from.y - anchor.y
            let factor = ((to.x - anchor.x)*dx + (to.y - anchor.y)*dy) / max(dx*dx + dy*dy, 1)
            m.line = min(max(line*factor, minimumLine), minimumLine*40)
            if tool == .text {
                let size = m.frame.size
                m.points[0] = CGPoint(x: (dx < 0 ? anchor.x - size.width : anchor.x) + m.padding.width,
                                      y: (dy < 0 ? anchor.y - size.height : anchor.y) + m.padding.height)
            }
        default:
            let old = frame
            var minX = old.minX, minY = old.minY, maxX = old.maxX, maxY = old.maxY
            if [0, 6, 7].contains(handle) { minX = to.x }
            if [2, 3, 4].contains(handle) { maxX = to.x }
            if [0, 1, 2].contains(handle) { minY = to.y }
            if [4, 5, 6].contains(handle) { maxY = to.y }
            if tool != .pen && tool != .highlight && (abs(maxX-minX) < 4 || abs(maxY-minY) < 4) { return nil }
            m.points = points.map {
                CGPoint(x: old.width > 0 ? minX + ($0.x-old.minX) / old.width * (maxX-minX) : $0.x,
                        y: old.height > 0 ? minY + ($0.y-old.minY) / old.height * (maxY-minY) : $0.y)
            }
        }
        return m
    }

    /// 是否点在这个标注上。空心图形只认边框，方便在框里面继续画。
    func hit(_ p: CGPoint, slop: CGFloat) -> Bool {
        let t = max(line, slop)
        guard let first = points.first, let last = points.last else { return false }
        let rect = box(first, last)
        switch tool {
        case .rectangle:
            return rect.insetBy(dx: -t, dy: -t).contains(p) && !rect.insetBy(dx: t, dy: t).contains(p)
        case .oval:
            guard rect.width > 1, rect.height > 1 else { return false }
            let r = hypot((p.x - rect.midX) / (rect.width/2), (p.y - rect.midY) / (rect.height/2))
            return abs(r - 1) * min(rect.width, rect.height) / 2 <= t
        case .arrow: return distance(p, first, last) <= t
        case .pen, .highlight:
            let reach = tool == .highlight ? max(t, line*3) : t
            return zip(points, points.dropFirst()).contains { distance(p, $0, $1) <= reach }
        case .pixelate, .mask: return rect.contains(p)
        case .text: return frame.insetBy(dx: -t/2, dy: -t/2).contains(p)
        case .number: return hypot(p.x - first.x, p.y - first.y) <= badgeRadius + t/2
        }
    }

    mutating func move(_ dx: CGFloat, _ dy: CGFloat) {
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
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
            // 实心楔形箭头，细尾宽头。
            let length = hypot(last.y-first.y, last.x-first.x)
            guard length > 0 else { return }
            let ux = (last.x-first.x)/length, uy = (last.y-first.y)/length
            let head = min(length*0.5, line*6)
            let wing = head*0.52, neck = head*0.2
            let base = CGPoint(x: last.x - ux*head, y: last.y - uy*head)
            p.move(to: first)
            p.line(to: CGPoint(x: base.x - uy*neck, y: base.y + ux*neck))
            p.line(to: CGPoint(x: base.x - uy*wing, y: base.y + ux*wing))
            p.line(to: last)
            p.line(to: CGPoint(x: base.x + uy*wing, y: base.y - ux*wing))
            p.line(to: CGPoint(x: base.x + uy*neck, y: base.y - ux*neck))
            p.close()
            p.fill()
            return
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
            tile.draw(in: tileRect, from: .zero, operation: .copy, fraction: 1,
                      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
            NSGraphicsContext.restoreGraphicsState()
            return
        case .mask:
            NSColor.black.setFill()
            NSBezierPath(rect: rect.integral).fill()
            return
        case .number, .text:
            let size = (label as NSString).size(withAttributes: textAttributes)
            var at = first
            if tool == .text { drawBackdrop() }
            if tool == .number {
                let r = badgeRadius
                NSBezierPath(ovalIn: CGRect(x: first.x-r, y: first.y-r, width: 2*r, height: 2*r)).fill()
                at = CGPoint(x: first.x - size.width/2, y: first.y - size.height/2)
            }
            (label as NSString).draw(at: at, withAttributes: textAttributes)
            return
        }
        p.stroke()
    }

    func drawBackdrop() {
        Mark.backdrop(for: color).setFill()
        NSBezierPath(roundedRect: frame, xRadius: line*1.5, yRadius: line*1.5).fill()
    }
}

final class Canvas: NSView, NSTextFieldDelegate {
    private(set) var image: CGImage
    private var preview: NSImage
    let nativeScale: CGFloat
    var zoom: CGFloat = 1
    var tool: Tool? = .rectangle { didSet { finishText() } }
    var ink: NSColor = .systemRed { didSet { restyleText() } }
    var thickness: CGFloat = 3 { didSet { if thickness != oldValue { restyleText() } } }
    var marks = [Mark]() { didSet { revision += 1 } }
    /// 标注每变一次加一，用来判断有没有没保存的改动。
    private(set) var revision = 0
    private var past = [[Mark]]()
    private var future = [[Mark]]()
    var draft: Mark?
    var locked = false
    var candidates = [CGRect]()
    var skipped = Set<Int>()
    var reviewing: Bool { !candidates.isEmpty }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var changed: (() -> Void)?
    private(set) var selected: Int?
    private var grab: (point: CGPoint, before: [Mark], original: Mark, handle: Int?, moved: Bool)?
    private(set) var field: NSTextField?
    /// 正在输入的文字；editing 记着被改的那一条原来在哪。
    private var typing: Mark?
    private var editing: (index: Int, before: [Mark])?
    private var caret: NSObjectProtocol?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // 没选工具时只接标注和它的控制点，其余穿透给外层（用来移动选区、双击复制）。
    override func hitTest(_ point: NSPoint) -> NSView? {
        if tool == nil && !reviewing && field == nil {
            let p = convert(point, from: superview)
            if pointer(at: CGPoint(x: p.x/zoom, y: p.y/zoom)) == nil { return nil }
        }
        return super.hitTest(point)
    }

    private func handle(at p: CGPoint) -> Int? {
        guard !reviewing, let selected, marks.indices.contains(selected) else { return nil }
        return marks[selected].handles.firstIndex { hypot($0.x-p.x, $0.y-p.y) <= 8/zoom }
    }
    private func index(at p: CGPoint) -> Int? { marks.lastIndex { $0.hit(p, slop: 6/zoom) } }

    /// 指针停在标注或控制点上时的光标；其他地方返回 nil。
    func pointer(at p: CGPoint) -> NSCursor? {
        guard !reviewing else { return nil }
        if let h = handle(at: p), let selected {
            guard marks[selected].handles.count == 8 else { return .crosshair }
            if h == 1 || h == 5 { return .resizeUpDown }
            if h == 3 || h == 7 { return .resizeLeftRight }
            return .crosshair
        }
        return index(at: p) == nil ? nil : .openHand
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        if let cursor = pointer(at: position(event)) { cursor.set() }
        else if tool != nil { NSCursor.crosshair.set() }
    }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }
    func deselect() { selected = nil; needsDisplay = true }

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        nativeScale = scale
        let size = CGSize(width: image.width, height: image.height)
        preview = NSImage(cgImage: image, size: size)
        super.init(frame: CGRect(origin: .zero, size: size))
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 选区移动或缩放后换底图，已有标注保持在屏幕原位。shift 为像素偏移。
    func rebase(_ image: CGImage, shift: CGPoint) {
        finishText()
        self.image = image
        preview = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        func shifted(_ list: [Mark]) -> [Mark] {
            list.map { mark in
                var m = mark
                m.move(shift.x, shift.y)
                if m.tool == .pixelate { retile(&m) }
                return m
            }
        }
        marks = shifted(marks)
        past = past.map(shifted)
        future = future.map(shifted)
        candidates.removeAll(); skipped.removeAll()
        resize(zoom)
    }

    private func retile(_ m: inout Mark) {
        let r = m.bounds.intersection(CGRect(origin: .zero, size: preview.size))
        m.tile = r.isEmpty ? nil : mosaic(image, rect: r, block: m.line*5)
        m.tileRect = r
    }

    func resize(_ factor: CGFloat) {
        finishText()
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
        drawTyping()
        drawSelection()
        for (i, r) in candidates.enumerated() {
            if !skipped.contains(i) { Mark.cover(r).draw() }
            (skipped.contains(i) ? NSColor.systemOrange : Theme.frameColor).setStroke()
            let outline = NSBezierPath(rect: r)
            outline.lineWidth = 2/zoom
            outline.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    private func drawSelection() {
        guard !reviewing, let selected, marks.indices.contains(selected) else { return }
        let m = marks[selected]
        let tint = Theme.frameColor
        if m.tool != .arrow {
            let dash = NSBezierPath(rect: m.frame)
            dash.lineWidth = 1/zoom
            dash.setLineDash([4/zoom, 3/zoom], count: 2, phase: 0)
            tint.setStroke()
            dash.stroke()
        }
        for h in m.handles {
            let dot = NSBezierPath(ovalIn: CGRect(x: h.x, y: h.y, width: 0, height: 0).insetBy(dx: -4/zoom, dy: -4/zoom))
            tint.setFill(); dot.fill()
            (tint.luminance > 0.7 ? NSColor.black : NSColor.white).setStroke()
            dot.lineWidth = 1.5/zoom; dot.stroke()
        }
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
        finishText()
        guard !locked, !reviewing else { throw CaptureError.bitmap }
        if marks.isEmpty { return image }
        return try flattened(image) { _ in self.paintMarks() }
    }
    private func position(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x/zoom, y: p.y/zoom)
    }

    // MARK: 文字直接在画面上输入

    private func beginText(_ mark: Mark) {
        typing = mark
        let size = mark.line * 6 * zoom
        let at = mark.points[0]
        let input = NSTextField(frame: NSRect(x: at.x*zoom - 2, y: at.y*zoom,
                                              width: max(120, bounds.width - at.x*zoom), height: size*1.35))
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.stringValue = mark.label
        input.delegate = self
        addSubview(input)
        field = input
        restyle(input, mark)
        window?.makeFirstResponder(input)
        if let editor = input.currentEditor() as? NSTextView {
            editor.insertionPointColor = mark.color
            // 输入法组字时底色也要跟着变宽。
            caret = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification,
                                                           object: editor, queue: nil) { [weak self] _ in
                self?.needsDisplay = true
            }
        }
        needsDisplay = true
    }

    private static var placeholder: String { L("输入文字，回车确认", "Type, then press Return") }

    private func restyle(_ input: NSTextField, _ mark: Mark) {
        let font = NSFont.systemFont(ofSize: mark.line * 6 * zoom, weight: .semibold)
        input.font = font
        input.textColor = mark.color
        input.placeholderAttributedString = NSAttributedString(string: Self.placeholder, attributes: [
            .font: font, .foregroundColor: mark.color.withAlphaComponent(0.45)])
        input.frame.size.height = mark.line * 6 * zoom * 1.35
        (input.currentEditor() as? NSTextView)?.insertionPointColor = mark.color
    }

    /// 输入途中换颜色或粗细，立即反映出来。
    private func restyleText() {
        guard let input = field, var mark = typing else { return }
        mark.color = ink
        mark.line = thickness*nativeScale
        typing = mark
        restyle(input, mark)
        needsDisplay = true
    }

    private func drawTyping() {
        guard let input = field, var mark = typing else { return }
        let text = (input.currentEditor() as? NSTextView)?.string ?? input.stringValue
        mark.label = text.isEmpty ? Self.placeholder : text
        mark.drawBackdrop()
    }

    func controlTextDidChange(_ notification: Notification) { needsDisplay = true }

    /// 覆盖层里键盘交给外层处理；编辑器窗口里由画布自己接 Delete。
    private func focus() {
        window?.makeFirstResponder(superview is NSClipView ? self : superview)
    }
    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 51 || event.keyCode == 117) && deleteSelected() { return }
        super.keyDown(with: event)
    }

    func finishText(cancelled: Bool = false) {
        guard let input = field, var mark = typing else { return }
        field = nil
        typing = nil
        if let caret { NotificationCenter.default.removeObserver(caret) }
        caret = nil
        mark.label = input.stringValue
        input.removeFromSuperview()
        focus()
        let old = editing
        editing = nil
        if let old {
            // 改字期间原文字暂时从列表里拿掉了。
            let previous = old.before[old.index]
            if cancelled || (mark.label == previous.label && mark.color == previous.color && mark.line == previous.line) {
                marks = old.before
                selected = old.index
            } else {
                past.append(old.before); future.removeAll()
                if !mark.label.isEmpty { marks.insert(mark, at: old.index); selected = old.index }
            }
            update()
        } else if !cancelled && !mark.label.isEmpty {
            commit(mark)
            selected = marks.count - 1
        }
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertNewline(_:)) { finishText(); return true }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            finishText(cancelled: true)
            return true
        }
        return false
    }

    override func mouseDown(with event: NSEvent) {
        guard !locked else { return }
        if field != nil { finishText(); return }
        focus()
        let pt = position(event)
        if reviewing {
            if let index = candidates.lastIndex(where: { $0.contains(pt) }) {
                if !skipped.insert(index).inserted { skipped.remove(index) }
                update()
            }
            return
        }
        // 先看选中标注的控制点，再看点在哪个标注上；双击文字重新编辑。
        let hit = index(at: pt)
        if event.clickCount == 2, let hit, marks[hit].tool == .text {
            let old = marks[hit]
            editing = (hit, marks)
            marks.remove(at: hit)
            selected = nil
            update()
            beginText(old)
            return
        }
        if let selected, let h = handle(at: pt) {
            grab = (pt, marks, marks[selected], h, false)
            return
        }
        if let hit {
            selected = hit
            grab = (pt, marks, marks[hit], nil, false)
            NSCursor.closedHand.set()
            needsDisplay = true
            return
        }
        deselect()
        guard let tool else { return }
        var m = Mark(tool: tool, color: ink, line: thickness*nativeScale, points: [pt])
        if tool == .text {
            beginText(m)
        } else if tool == .number {
            // 接着最大的往下数，删掉中间的也不会重号。
            m.label = String(1 + (marks.filter { $0.tool == .number }.compactMap { Int($0.label) }.max() ?? 0))
            commit(m)
            selected = marks.count - 1
        } else { draft = m }
    }
    override func mouseDragged(with event: NSEvent) {
        let pt = position(event)
        if var held = grab, let selected, marks.indices.contains(selected) {
            var delta = CGPoint(x: pt.x - held.point.x, y: pt.y - held.point.y)
            if !held.moved && delta == .zero { return }
            var m: Mark
            if let h = held.handle {
                guard let next = held.original.resized(handle: h, by: delta, minimumLine: 1.6*nativeScale)
                else { return }
                m = next
            } else {
                // 至少留一角在画面里，免得拖丢。
                let r = held.original.frame, edge = 8 * nativeScale
                delta.x = min(max(delta.x, edge - r.maxX), CGFloat(image.width) - edge - r.minX)
                delta.y = min(max(delta.y, edge - r.maxY), CGFloat(image.height) - edge - r.minY)
                m = held.original
                m.move(delta.x, delta.y)
            }
            if m.tool == .pixelate { retile(&m) }
            marks[selected] = m
            held.moved = true
            grab = held
            needsDisplay = true
            return
        }
        guard let tool, draft != nil else { return }
        if tool == .pen || tool == .highlight { draft?.points.append(pt) }
        else if let first = draft?.points.first {
            var end = pt
            if event.modifierFlags.contains(.shift) { end = constrained(first, pt, tool) }
            draft?.points = [first, end]
        }
        needsDisplay = true
    }
    /// 按住 Shift：正方形、正圆、45° 整数倍的箭头。
    private func constrained(_ a: CGPoint, _ b: CGPoint, _ tool: Tool) -> CGPoint {
        let dx = b.x-a.x, dy = b.y-a.y
        if tool == .arrow {
            let angle = (atan2(dy, dx) / (.pi/4)).rounded() * (.pi/4)
            let length = hypot(dx, dy)
            return CGPoint(x: a.x + cos(angle)*length, y: a.y + sin(angle)*length)
        }
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: a.x + (dx < 0 ? -side : side), y: a.y + (dy < 0 ? -side : side))
    }
    override func mouseUp(with event: NSEvent) {
        if let held = grab {
            grab = nil
            if held.moved { past.append(held.before); future.removeAll(); update() }
            pointer(at: position(event))?.set()
            return
        }
        mouseDragged(with: event)
        guard var m = draft else { return }
        draft = nil
        if m.tool == .pixelate {
            let r = m.bounds.intersection(CGRect(origin: .zero,size: preview.size))
            guard !r.isEmpty else { needsDisplay = true; return }
            retile(&m)
        }
        if m.points.first != m.points.last || m.points.count > 2 {
            commit(m)
            // 画完就能直接拖动缩放；手写笔画不选中，免得下一笔碰到控制点。
            if m.tool != .pen && m.tool != .highlight { selected = marks.count - 1 }
        }
        needsDisplay = true
    }
    func commit(_ m: Mark) {
        past.append(marks); future.removeAll(); marks.append(m); update()
    }
    @discardableResult
    func deleteSelected() -> Bool {
        guard !locked, !reviewing, let index = selected, marks.indices.contains(index) else { return false }
        past.append(marks); future.removeAll()
        marks.remove(at: index)
        selected = nil
        update()
        return true
    }
    func step(back: Bool) {
        finishText()
        guard !locked, !reviewing else { return }
        selected = nil
        if back, let previous = past.popLast() { future.append(marks); marks = previous }
        if !back, let next = future.popLast() { past.append(marks); marks = next }
        update()
    }
    /// 某一刻的标注和撤销记录；双击结束时用来抹掉第一下单击顺手画出的东西。
    struct Moment { let marks: [Mark], past: [[Mark]], future: [[Mark]] }
    var moment: Moment { Moment(marks: marks, past: past, future: future) }
    func rewind(to moment: Moment) {
        draft = nil; grab = nil; selected = nil
        marks = moment.marks; past = moment.past; future = moment.future
        update()
    }
    /// 这一点上有没有标注：已画的、它的控制点、或正在输入的文字。
    func isAnnotated(at p: CGPoint) -> Bool {
        if pointer(at: p) != nil { return true }
        guard let input = field, var mark = typing, !input.stringValue.isEmpty else { return false }
        mark.label = input.stringValue
        return mark.frame.contains(p)
    }

    func update() { needsDisplay = true; changed?() }
}
