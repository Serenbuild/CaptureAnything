import AppKit

/// 贴图右上角的关闭按钮，指针移上去才出现。
private final class CloseDot: NSView {
    var press: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { press?() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        let cross = NSBezierPath()
        let r = bounds.insetBy(dx: 6, dy: 6)
        cross.move(to: CGPoint(x: r.minX, y: r.minY)); cross.line(to: CGPoint(x: r.maxX, y: r.maxY))
        cross.move(to: CGPoint(x: r.minX, y: r.maxY)); cross.line(to: CGPoint(x: r.maxX, y: r.minY))
        cross.lineWidth = 1.6
        cross.lineCapStyle = .round
        NSColor.white.setStroke()
        cross.stroke()
    }
}

/// 把截图钉在屏幕上：拖动移动；滚轮、捏合或 ⌘+/⌘- 缩放；✕、双击或 Esc 关闭。可以同时钉多张。
final class Pin: NSView {
    let image: CGImage
    let panel: OverlayPanel
    var closed: ((Pin) -> Void)?
    var closeAll: (() -> Void)?
    var copy: ((CGImage) -> Void)?
    var read: ((CGImage) -> Void)?
    var save: ((CGImage) -> Void)?
    /// 指针的屏幕坐标。自检时替换。
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    /// 100% 时的大小（点）。
    let natural: CGSize
    private let dot = CloseDot()
    private let badge = NSTextField(labelWithString: "")
    private var grab: CGSize?
    private var badgeTimer: Timer?
    var zoomFactor: CGFloat { panel.frame.width / natural.width }

    @objc private func recolor() { needsDisplay = true }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.contents = image
        layer?.contentsGravity = .resize
        layer?.borderWidth = 1
        layer?.borderColor = Theme.frameColor.withAlphaComponent(0.85).cgColor
    }

    /// frame 用屏幕坐标（左下角原点）。超大图片可以用比 natural 小的 frame 打开。
    init(image: CGImage, frame: CGRect, natural: CGSize? = nil) {
        self.image = image
        self.natural = natural ?? frame.size
        panel = OverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        super.init(frame: CGRect(origin: .zero, size: frame.size))
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        wantsLayer = true
        autoresizingMask = [.width, .height]
        NotificationCenter.default.addObserver(self, selector: #selector(recolor), name: Theme.changed, object: nil)

        dot.frame = CGRect(x: frame.width - 24, y: frame.height - 24, width: 20, height: 20)
        dot.autoresizingMask = [.minXMargin, .minYMargin]
        dot.isHidden = true
        dot.press = { [weak self] in self?.close() }
        addSubview(dot)
        badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        badge.textColor = .white
        badge.drawsBackground = true
        badge.backgroundColor = NSColor.black.withAlphaComponent(0.72)
        badge.alignment = .center
        badge.frame = CGRect(x: 6, y: 6, width: 46, height: 16)
        badge.isHidden = true
        addSubview(badge)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
        panel.contentView = self
        panel.orderFrontRegardless()
    }
    required init?(coder: NSCoder) { fatalError() }

    func close() {
        badgeTimer?.invalidate()
        panel.orderOut(nil)
        closed?(self)
    }

    override func mouseEntered(with event: NSEvent) { dot.isHidden = false; NSCursor.openHand.set() }
    override func mouseExited(with event: NSEvent) { dot.isHidden = true; NSCursor.arrow.set() }

    override func mouseDown(with event: NSEvent) {
        panel.makeKey()
        panel.makeFirstResponder(self)
        panel.orderFrontRegardless()      // 点哪张，哪张到最上面
        if event.clickCount == 2 { close(); return }
        let mouse = pointer()
        grab = CGSize(width: mouse.x - panel.frame.minX, height: mouse.y - panel.frame.minY)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let grab else { return }
        let mouse = pointer()
        panel.setFrameOrigin(CGPoint(x: mouse.x - grab.width, y: mouse.y - grab.height))
    }
    override func mouseUp(with event: NSEvent) { grab = nil }

    /// 缩放时让 anchor 下面的画面保持不动。
    func zoom(to target: CGFloat, around anchor: CGPoint) {
        let old = panel.frame
        let smallest = 40 / max(natural.width, natural.height)
        let factor = min(8, max(smallest, target))
        let size = CGSize(width: natural.width*factor, height: natural.height*factor)
        let rx = (anchor.x - old.minX)/old.width, ry = (anchor.y - old.minY)/old.height
        panel.setFrame(CGRect(x: anchor.x - rx*size.width, y: anchor.y - ry*size.height,
                              width: size.width, height: size.height), display: true)
        badge.stringValue = "\(Int((factor*100).rounded()))%"
        badge.isHidden = false
        badgeTimer?.invalidate()
        badgeTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            self?.badge.isHidden = true
        }
    }
    private var center: CGPoint { CGPoint(x: panel.frame.midX, y: panel.frame.midY) }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY/200 : event.scrollingDeltaY/12
        if event.modifierFlags.contains(.command) {
            panel.alphaValue = min(1, max(0.15, panel.alphaValue + delta))
        } else if delta != 0 {
            zoom(to: zoomFactor * max(0.5, 1 + delta), around: pointer())
        }
    }
    override func magnify(with event: NSEvent) {
        zoom(to: zoomFactor * (1 + event.magnification), around: pointer())
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close(); return }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard panel.isKeyWindow, event.modifierFlags.contains(.command) else { return false }
        return command(event.charactersIgnoringModifiers?.lowercased() ?? "")
    }
    @discardableResult
    func command(_ key: String) -> Bool {
        switch key {
        case "c": copy?(image)
        case "s": save?(image)
        case "w": close()
        case "=", "+": zoom(to: zoomFactor * 1.2, around: center)
        case "-": zoom(to: zoomFactor / 1.2, around: center)
        case "0": reset()
        default: return false
        }
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        for (title, action) in [(L("复制图片", "Copy Image"), #selector(copyImage)), (L("识别文字", "Read Text"), #selector(readText)),
                                (L("另存为…", "Save As…"), #selector(saveImage)), (L("原始大小", "Actual Size"), #selector(reset)),
                                (L("关闭", "Close"), #selector(closeOne)), (L("关闭全部贴图", "Close All Pins"), #selector(closeEvery))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        return menu
    }
    @objc private func copyImage() { copy?(image) }
    @objc private func readText() { read?(image) }
    @objc private func saveImage() { save?(image) }
    @objc func reset() {
        panel.alphaValue = 1
        zoom(to: 1, around: CGPoint(x: panel.frame.minX, y: panel.frame.maxY))
    }
    @objc private func closeOne() { close() }
    @objc func closeEvery() { closeAll?() }
}
