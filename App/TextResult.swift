import AppKit

/// 勾选行：方框和说明文字按皮肤绘制。
final class CheckRow: NSButton {
    convenience init(_ title: String) {
        self.init(frame: .zero)
        setButtonType(.switch)
        self.title = title
    }
    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink
        let square = CGRect(x: 1, y: bounds.midY - 8, width: 16, height: 16)
        if state == .on {
            Draw.box(square, ink.accent, 5)
            Draw.check(CGPoint(x: square.midX - 0.5, y: square.midY), ink.onAccent)
        } else {
            Draw.box(square, ink.side, 5)
            Draw.box(square, ink.quiet, 5, stroke: 1.2)
        }
        Draw.text(title, 26, bounds.midY, 12, ink.text, width: bounds.width - 28)
    }
}

/// 取字结果窗口：查看、修改后复制。
final class TextResult: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private final class Root: NSView {
        var count = 0
        override var isFlipped: Bool { true }
        var card: CGRect { CGRect(x: 24, y: 74, width: bounds.width - 48, height: max(0, bounds.height - 176)) }
        override func draw(_ dirtyRect: NSRect) {
            let ink = Theme.ink
            Draw.box(bounds, ink.bg)
            Draw.text(L("识别结果", "Recognized Text"), 24, 48, 22, ink.text, .semibold)
            Draw.text(".", 25 + Draw.width(L("识别结果", "Recognized Text"), 22, .semibold), 48, 22, ink.accent, .semibold)
            Draw.text(L("\(count) 字 · 可直接修改", "\(count) characters · Editable"), bounds.width - 24, 50, 12, ink.quiet, .medium, right: true)
            Draw.box(card, ink.side, 12)
            Draw.box(card, ink.rule, 12, stroke: 1)
            Draw.text(L("⌘↩ 复制 · Esc 关闭", "⌘↩ Copy · Esc Close"), 24, bounds.height - 34, 11, ink.quiet)
        }
    }

    let window: EditorWindow
    let field: NSTextView
    let skip = CheckRow(L("下次不再弹出，识别后直接复制到剪贴板", "Don't show again; copy straight to the clipboard"))
    let copy = ThemedButton(L("复制", "Copy"), primary: true, target: nil, action: nil)
    private let dismiss = ThemedButton(L("关闭", "Close"), target: nil, action: nil)
    private let root = Root(frame: NSRect(x: 0, y: 0, width: 480, height: 380))
    private let scroll = NSScrollView()
    /// 复制成功后给出字数。
    var copied: ((Int) -> Void)?
    var closed: (() -> Void)?

    override init() {
        window = EditorWindow(contentRect: root.frame,
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        let scrollable = NSTextView.scrollableTextView()
        field = scrollable.documentView as! NSTextView
        super.init()
        window.title = L("识别结果", "Recognized Text")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.minSize = NSSize(width: 400, height: 300)
        window.delegate = self
        window.contentView = root

        scroll.documentView = field
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        field.delegate = self
        field.isRichText = false
        field.allowsUndo = true
        field.drawsBackground = false
        field.font = Draw.font(14)
        field.textContainerInset = NSSize(width: 6, height: 6)
        // 识别出来的内容原样保留，不做任何自动替换。
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false

        skip.target = self
        skip.action = #selector(remember)
        copy.target = self
        copy.action = #selector(copyAll)
        dismiss.target = self
        dismiss.action = #selector(close)

        let card = root.card
        scroll.frame = card.insetBy(dx: 4, dy: 4)
        scroll.autoresizingMask = [.width, .height]
        // 翻转坐标里 minYMargin 可变表示贴着底边。
        skip.frame = CGRect(x: 24, y: card.maxY + 12, width: card.width, height: 24)
        skip.autoresizingMask = [.width, .minYMargin]
        copy.frame = CGRect(x: root.bounds.width - 24 - 96, y: root.bounds.height - 51, width: 96, height: 34)
        dismiss.frame = copy.frame.offsetBy(dx: -88, dy: 0)
        dismiss.frame.size.width = 80
        for button in [copy, dismiss] { button.autoresizingMask = [.minXMargin, .minYMargin] }
        for v: NSView in [scroll, skip, copy, dismiss] { root.addSubview(v) }

        window.shortcut = { [weak self] event in
            guard let self else { return false }
            let command = event.modifierFlags.contains(.command)
            if command && (event.keyCode == 36 || event.keyCode == 76) { self.copyAll(); return true }
            if command && event.charactersIgnoringModifiers?.lowercased() == "w" { self.close(); return true }
            if event.keyCode == 53 && !self.field.hasMarkedText() { self.close(); return true }
            return false
        }
    }

    func show(_ text: String) {
        Theme.style(window)
        field.string = text
        field.textColor = Theme.ink.text
        field.insertionPointColor = Theme.ink.accent
        field.undoManager?.removeAllActions()
        skip.state = Prefs.textWindow ? .off : .on
        textDidChange(Notification(name: NSText.didChangeNotification))
        if !window.isVisible {
            let mouse = NSEvent.mouseLocation
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
                let area = screen.visibleFrame
                window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width/2,
                                              y: area.midY - window.frame.height/2))
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        field.scrollToBeginningOfDocument(nil)
    }

    func textDidChange(_ notification: Notification) {
        root.count = field.string.count
        root.needsDisplay = true
        copy.isEnabled = !field.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)), !textView.hasMarkedText() else { return false }
        close()
        return true
    }

    @objc private func remember() { Prefs.textWindow = skip.state != .on }
    @objc private func copyAll() {
        let text = field.string
        guard copyText(text) else { return }
        close()
        copied?(text.count)
    }
    @objc func close() { window.close() }
    func windowWillClose(_ notification: Notification) { closed?() }
}
