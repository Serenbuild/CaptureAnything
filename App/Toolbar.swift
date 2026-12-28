import AppKit

enum ToolbarAction: Equatable {
    case tool(Tool?), color(Int), width(Int)
    case undo, redo, mask, ocr, scroll, record, pin, save, close, confirm
}

private final class ToolButton: NSView {
    let action: ToolbarAction
    var symbol: String { didSet { needsDisplay = true } }
    var hint: String
    var active = false { didSet { needsDisplay = true } }
    var enabled = true { didSet { needsDisplay = true } }
    var swatch: NSColor?
    var dot: CGFloat?
    var press: ((ToolbarAction) -> Void)?
    var hover: ((String?) -> Void)?
    private let caption: String
    private var inside = false { didSet { needsDisplay = true } }

    private var captionAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
         .foregroundColor: enabled ? NSColor.white : NSColor.white.withAlphaComponent(0.28)]
    }

    init(_ action: ToolbarAction, symbol: String, hint: String, side: CGFloat = 30, caption: String = "") {
        self.action = action
        self.symbol = symbol
        self.hint = hint
        self.caption = caption
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        if !caption.isEmpty {
            frame.size.width = side + ceil((caption as NSString).size(withAttributes: captionAttributes).width) + 4
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { inside = true; NSCursor.arrow.set(); hover?(hint) }
    override func mouseExited(with event: NSEvent) { inside = false; hover?(nil) }
    override func mouseDown(with event: NSEvent) { if enabled { press?(action) } }

    override func draw(_ dirtyRect: NSRect) {
        if active || (inside && enabled) {
            NSColor.white.withAlphaComponent(active ? 0.22 : 0.10).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        if let swatch {
            swatch.setFill()
            let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 6, dy: 6))
            circle.fill()
            NSColor.white.withAlphaComponent(active ? 1 : 0.35).setStroke()
            circle.lineWidth = active ? 2 : 1
            circle.stroke()
            return
        }
        if let dot {
            NSColor.white.setFill()
            NSBezierPath(ovalIn: CGRect(x: bounds.midX-dot/2, y: bounds.midY-dot/2, width: dot, height: dot)).fill()
            return
        }
        var color: NSColor = .white
        if action == .confirm { color = Theme.frameColor.luminance < 0.3 ? .white : Theme.frameColor }
        if action == .close { color = .systemRed }
        if !enabled { color = NSColor.white.withAlphaComponent(0.28) }
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            .applying(.init(paletteColors: [color]))
        guard let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: hint)?
            .withSymbolConfiguration(config) else { return }
        let size = icon.size
        let middle = caption.isEmpty ? bounds.midX : 15
        if !caption.isEmpty {
            let text = (caption as NSString).size(withAttributes: captionAttributes)
            (caption as NSString).draw(at: CGPoint(x: 27, y: bounds.midY-text.height/2),
                                       withAttributes: captionAttributes)
        }
        icon.draw(in: CGRect(x: middle-size.width/2, y: bounds.midY-size.height/2,
                             width: size.width, height: size.height),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// 贴在选区旁的工具条。第二行在选了标注工具时出现：颜色、粗细和按钮说明。
final class Toolbar: NSView {
    var press: ((ToolbarAction) -> Void)?
    private var buttons = [ToolButton]()
    private var styles = [ToolButton]()
    private let note = NSTextField(labelWithString: "")
    private var status = ""
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    // 按钮间隙里的点击不能落到下面的选区上。
    override func mouseDown(with event: NSEvent) {}

    /// textKey 是用户给取字设的快捷键，没设时为空。
    init(textKey: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.11, alpha: 0.96).cgColor
        layer?.cornerRadius = 10
        var x: CGFloat = 6
        func add(_ button: ToolButton) {
            button.setFrameOrigin(CGPoint(x: x, y: 5))
            x += button.frame.width + 1
            buttons.append(button)
        }
        func gap() {
            let line = NSView(frame: CGRect(x: x+3, y: 11, width: 1, height: 18))
            line.wantsLayer = true
            line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
            addSubview(line)
            x += 8
        }
        add(ToolButton(.tool(nil), symbol: "cursorarrow", hint: L("移动选区和标注  V", "Move selection and marks  V")))
        for t in Tool.allCases {
            add(ToolButton(.tool(t), symbol: t.symbol, hint: "\(t.title)  \(t.rawValue+1)"))
        }
        gap()
        add(ToolButton(.undo, symbol: "arrow.uturn.backward", hint: L("撤销  ⌘Z", "Undo  ⌘Z")))
        add(ToolButton(.redo, symbol: "arrow.uturn.forward", hint: L("重做  ⇧⌘Z", "Redo  ⇧⌘Z")))
        gap()
        add(ToolButton(.mask, symbol: "eye.slash", hint: L("自动打码  M", "Auto mask  M")))
        add(ToolButton(.ocr, symbol: "text.viewfinder",
                       hint: L("识别文字  ", "Read text  ") + (textKey.isEmpty ? "O" : L("O 或 \(textKey)", "O or \(textKey)")), caption: L("取字", "Text")))
        add(ToolButton(.scroll, symbol: "arrow.up.and.down.text.horizontal", hint: L("滚动长截图，向下或向右  L", "Scrolling capture, down or right  L"), caption: L("长图", "Scroll")))
        add(ToolButton(.record, symbol: "record.circle", hint: L("录制此区域  R", "Record this area  R"), caption: L("录屏", "Record")))
        add(ToolButton(.pin, symbol: "pin", hint: L("钉在屏幕上  P", "Pin to screen  P")))
        add(ToolButton(.save, symbol: "square.and.arrow.down", hint: L("另存为  ⌘S", "Save as  ⌘S")))
        gap()
        add(ToolButton(.close, symbol: "xmark", hint: L("放弃  Esc", "Discard  Esc")))
        add(ToolButton(.confirm, symbol: "checkmark", hint: L("复制并完成  回车 / 双击", "Copy and finish  Return / double-click")))
        for b in buttons { addSubview(b) }

        var sx: CGFloat = 8
        for (i, color) in palette.enumerated() {
            let b = ToolButton(.color(i), symbol: "", hint: paletteNames[i], side: 24)
            b.swatch = color
            b.setFrameOrigin(CGPoint(x: sx, y: 39))
            sx += 25
            styles.append(b)
        }
        sx += 10
        for (i, size) in [CGFloat(4), 7, 11].enumerated() {
            let b = ToolButton(.width(i), symbol: "", hint: [L("细", "Thin"), L("中", "Medium"), L("粗", "Thick")][i] + L("（滚轮也可调）", " (scroll to change)"), side: 24)
            b.dot = size
            b.setFrameOrigin(CGPoint(x: sx, y: 39))
            sx += 25
            styles.append(b)
        }
        for b in styles { addSubview(b) }
        note.font = .systemFont(ofSize: 12)
        note.textColor = NSColor.white.withAlphaComponent(0.7)
        note.lineBreakMode = .byTruncatingTail
        note.frame = CGRect(x: sx + 10, y: 43, width: max(0, x - sx - 14), height: 17)
        addSubview(note)
        frame.size = CGSize(width: x + 5, height: 68)
        for b in buttons + styles {
            b.press = { [weak self] in self?.press?($0) }
            b.hover = { [weak self] hint in
                guard let self else { return }
                self.note.stringValue = hint ?? self.status
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func frame(of action: ToolbarAction) -> CGRect? { buttons.first { $0.action == action }?.frame }

    func show(tool: Tool?, color: Int, width: Int, canUndo: Bool, canRedo: Bool, reviewing: Bool, busy: Bool,
              status: String) {
        self.status = status
        note.stringValue = status
        for b in buttons {
            switch b.action {
            case .tool(let t): b.active = t == tool; b.enabled = !busy && !reviewing
            case .undo: b.enabled = canUndo && !busy && !reviewing
            case .redo: b.enabled = canRedo && !busy && !reviewing
            case .mask:
                b.enabled = !busy
                b.symbol = reviewing ? "checkmark.shield" : "eye.slash"
                b.active = reviewing
                b.hint = reviewing ? L("确认打码  M / 回车", "Confirm mask  M / Return") : L("自动打码  M", "Auto mask  M")
            case .close: b.enabled = true
            default: b.enabled = !busy && !reviewing
            }
        }
        for b in styles {
            if case .color(let i) = b.action { b.active = i == color }
            if case .width(let i) = b.action { b.active = i == width }
        }
    }
}
