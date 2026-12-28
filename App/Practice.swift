import AppKit

/// 引导里的练习场：真实的框选界面和长图采集，对着一张示例桌面一步步做。做成了「下一步」才亮，不会不知不觉跳过去。
/// 不需要录屏权限；复制出来的东西只留在这里，不动用户的剪贴板和截图库。
final class Practice: NSView {
    enum Step: Int, CaseIterable { case summon, frame, text, draw, mask, finish, paste, scroll }

    private(set) var step = Step.summon
    /// 这一步做成了，等人点「下一步」。画面还能接着玩。
    private(set) var paused = false
    /// 刚做成了什么，或者哪里没对上。
    private(set) var note = ""
    private(set) var overlay: OverlayView?
    private(set) var session: Scrolling?
    private(set) var result: CGImage?
    let page = LongPage(frame: CGRect(x: 200, y: 66, width: 400, height: 240))
    /// 说明文字要跟着变。
    var changed: (() -> Void)?
    var finished: (() -> Void)?

    private let spot = Spot()
    private let button = ThemedButton("", ink: .guide, pill: true, target: nil, action: nil)
    /// 进入这一步时已有的标注数，多出来的才算这一步画的。
    private var marked = 0
    private weak var canvas: Canvas?
    /// 按 C 取到的颜色。
    private var color = ""

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init() {
        super.init(frame: CGRect(origin: .zero, size: Illustration.size))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        button.target = self
        button.action = #selector(press)
        page.isHidden = true
        for v: NSView in [page, button, spot] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: 说明

    var title: String {
        let key = Hotkeys.label(for: "capture")
        switch step {
        case .summon: return key.isEmpty ? L("从菜单栏呼出截图", "Start from the menu bar") : L("按 \(key) 呼出截图", "Press \(key) to capture")
        case .frame: return L("单击窗口，把它框住", "Click the window to frame it")
        case .text: return L("拖过一行字，松手就复制", "Drag across a line of text to copy it")
        case .draw: return L("画一笔，标出重点", "Mark something up")
        case .mask: return L("遮住电话和邮箱", "Hide the phone number and email")
        case .finish: return L("按回车，复制整张图", "Press Return to copy the image")
        case .paste: return paused ? L("截一张图，就是这样", "That's a whole capture") : L("按 ⌘V，贴到任何地方", "Press ⌘V to paste it anywhere")
        case .scroll:
            if paused { return L("长图也会了", "Scrolling captures: done") }
            return session == nil ? L("一屏放不下？点「长图」", "Too long for one screen? Click Scroll")
                : L("在框里慢慢往下滚，再点「完成」", "Scroll down inside the frame, then click Done")
        }
    }

    var detail: String {
        switch step {
        case .summon:
            if paused { return L("画面会先停住，等你框住要截的部分。\n不想截了，按 Esc 就退出。", "The screen freezes while you frame what you want.\nPress Esc if you change your mind.") }
            return L("在任何应用里都是这一个快捷键，也可以点菜单栏图标里的「截图」。现在就试一下。", "The same shortcut works in every app; Capture in the menu bar icon does the same. Try it now.")
                + (Hotkeys.failed("capture") ? L("\n这个组合可能被其他应用占用了：没反应就点图里的按钮，之后在「设置」里换一个。", "\nAnother app may be using this shortcut. If nothing happens, click the button above and change it later in Settings.") : "")
        case .frame:
            return L("指针移到哪个窗口，哪个就亮起来，单击选中。\n也可以按住拖动自己画范围，或按空格选整个屏幕。", "The window under the pointer lights up; click to pick it.\nOr drag your own area, or press Space for the whole screen.")
        case .text:
            return L("像在网页里选字一样，按住拖过图里的文字，不用再按 ⌘C。", "Select text in the image as you would on a web page. No ⌘C needed.")
        case .draw:
            return L("在工具条上选一个工具，或按数字键 1–9，然后在图上拖动。画错了按 ⌘Z。", "Pick a tool on the toolbar, or press 1–9, then drag on the image. ⌘Z undoes.")
        case .mask:
            return L("点「自动打码」（或按 M），它会找出敏感信息；看一遍没问题，再按回车确认。\n它不保证找全，漏掉的用最后一个工具「实色遮挡」自己盖。", "Click Auto mask (or press M). It finds sensitive details; check them, then press Return.\nIt can miss things: cover those yourself with the last tool, Solid mask.")
        case .finish:
            return L("双击空白处或点 ✓ 也一样。图片会进剪贴板，并按设置存进截图库。\n按 Esc 就是放弃。", "Double-clicking an empty spot or ✓ does the same. The image goes to the clipboard and, by default, the library.\nEsc discards it.")
        case .paste:
            return paused ? L("呼出、框选、回车、粘贴，日常截图只要这四下。", "Shortcut, frame, Return, paste: that's all most captures take.")
                : L("切到聊天、文档或邮件里粘贴就行。这里先贴进示例对话。", "Switch to a chat, document or email and paste. Here, paste into the sample chat.")
        case .scroll:
            if paused { return L("滚过的部分会自动接成一张图。工具条上还有录屏和钉住，点一下就能用。", "Everything you scroll past is joined into one image. Record and Pin are on the toolbar too.") }
            return session == nil ? L("先框住要滚动的内容，这里已经帮你框好了，再点工具条上的「长图」。", "Frame the part that scrolls (done for you here), then click Scroll on the toolbar.")
                : L("用滚轮或触控板都行，慢一点，接上的长度会显示在控制条里。", "Use the wheel or trackpad, not too fast. The bar shows how much has been joined.")
        }
    }

    // MARK: 流程

    func go(_ target: Step, note: String = "") {
        stop()
        step = target
        self.note = note
        paused = false
        switch target {
        case .summon: break
        case .frame: open(framed: false)
        case .text, .draw, .mask, .finish: open(framed: true)
        case .paste: if result == nil { result = Illustration.desktop()?.cropping(to: Illustration.window.applying(CGAffineTransform(scaleX: 2, y: 2))) }
        case .scroll: openPage()
        }
        if overlay == nil { window?.makeFirstResponder(self) }
        refresh()
    }

    /// 做完点「下一步」，或者没做就点了「跳过这步」。
    func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else { stop(); finished?(); return }
        // 刚做完的接着用同一张画面，框好的、画过的都留着。
        guard paused, let overlay, next == .frame || framed(overlay), overlay.canvas?.reviewing != true else { go(next); return }
        window?.makeFirstResponder(overlay)   // 正在打的字先收进画面
        step = next
        paused = false
        note = ""
        marked = overlay.canvas?.marks.count ?? 0
        overlay.dropPicked()
        watch()
    }
    /// 没做完就点了「下一步」：留在原地，说清还差什么。
    func nudge() {
        let missing: String
        switch step {
        case .summon: missing = Hotkeys.label(for: "capture").isEmpty ? L("先点图里的按钮，把截图呼出来", "Click the button above to start a capture")
            : L("先按 \(Hotkeys.label(for: "capture"))，或点图里的按钮", "Press \(Hotkeys.label(for: "capture")) or click the button above")
        case _ where idle: missing = L("先点图里的按钮，把截图重新呼出来", "Click the button above to bring the capture back")
        case .frame: missing = L("先框住示例窗口，把里面的文字都框进来", "Frame the sample window with all its text inside")
        case .text: missing = L("先在图上按住拖过一行字", "Drag across a line of text in the image")
        case .draw: missing = L("先选一个工具，在图上画一笔", "Pick a tool and draw on the image")
        case .mask: missing = overlay?.canvas?.reviewing == true ? L("先按回车，确认这些黑块", "Press Return to confirm the black boxes")
            : L("先把电话和邮箱都遮住", "Hide both the phone number and the email")
        case .finish: missing = L("先按回车，把图复制出来", "Press Return to copy the image")
        case .paste: missing = L("先按 ⌘V 贴一下", "Press ⌘V to paste")
        case .scroll: missing = session == nil ? L("先点工具条上的「长图」", "Click Scroll on the toolbar")
            : L("先在框里往下滚一段，再点「完成」", "Scroll down inside the frame, then click Done")
        }
        note = missing + L("；不想试就点「跳过这步」。", ", or choose Skip Step.")
        if overlay?.canvas?.field == nil { window?.makeFirstResponder(overlay ?? self) }   // 键盘还给截图界面
        changed?()
    }
    func previous() -> Bool {
        guard let last = Step(rawValue: step.rawValue - 1) else { return false }
        go(last)
        return true
    }

    /// 停在等人按快捷键的画面：刚开始，或者中途按了 Esc。
    var idle: Bool { overlay == nil && step.rawValue <= Step.finish.rawValue && !(step == .finish && paused) }

    /// 真的快捷键按下来了。
    func summon() {
        guard idle else { return }
        if paused { advance(); return }   // 做完又按了 Esc，不用重做
        guard step == .summon else { go(step); return }
        open(framed: false)
        pass(L("呼出来了", "That's it"))
        refresh()
    }

    func stop() {
        overlay?.removeFromSuperview()
        overlay = nil
        page.isHidden = true
        if let session {
            self.session = nil
            session.done = nil
            for panel in [session.guide, session.hud] { window?.removeChildWindow(panel) }
            session.discard()
        }
    }

    private func pass(_ text: String) {
        paused = true
        note = "✓ " + text
    }
    /// 做成之后又撤掉了，「下一步」跟着暗下去。
    private func undone() {
        if paused { paused = false; note = "" }
    }

    private func refresh() {
        button.isHidden = !idle
        button.title = step == .summon && !paused ? L("按不出来？点这里开始", "Nothing happens? Start here") : L("重新呼出", "Start again")
        let width = Draw.width(button.title, 13, .semibold) + 36
        button.frame = CGRect(x: bounds.midX - width/2, y: 274, width: width, height: 32)
        addSubview(spot, positioned: .above, relativeTo: nil)
        spot.aim(target)
        needsDisplay = true
        changed?()
    }

    // MARK: 框选

    private func open(framed: Bool) {
        guard let image = Illustration.desktop() else { return }
        let name = L("示例应用", "Sample app")
        let view = OverlayView(size: Illustration.size, image: image, scale: 2,
                               windows: [Target(rect: Illustration.window, name: name, pid: -1)], origin: .zero)
        attach(view)
        if framed { view.select(Illustration.window) }
    }

    private func attach(_ view: OverlayView) {
        overlay = view
        canvas = nil
        marked = 0
        view.copy = { [weak self] in self?.copied($0) ?? false }
        view.done = { [weak self] in self?.ended($0) }
        view.changed = { [weak self] in self?.watch() }
        addSubview(view)
        window?.makeFirstResponder(view)
    }

    private func copied(_ text: String) -> Bool {
        if overlay?.selection == nil { color = text; return true }
        if step == .text { pass(L("复制了 \(text.count) 个字", "Copied \(text.count) characters")) }
        return true
    }

    private func watch() {
        guard let overlay else { return }
        let marks = overlay.canvas?.marks ?? []
        // 重新框选过，标注从头数起。
        if overlay.canvas !== canvas { canvas = overlay.canvas; marked = 0 }
        marked = min(marked, marks.count)
        // 手快的人不等点「下一步」就框好了，跟着他走。
        if step == .summon && overlay.selection != nil { step = .frame }
        switch step {
        case .frame:
            if overlay.selection == nil { undone() }
            else if framed(overlay) { pass(L("框住了", "Framed")) }
            else {
                undone()
                note = L("框得小了点：拖动边上的圆点，把里面的文字都框进来，或点右键重选。", "A bit small: drag the round handles until all the text is inside, or right-click to start over.")
            }
        case .draw where marks.count > marked: pass(L("标好了", "Marked"))
        case .mask where overlay.canvas?.reviewing == true:
            paused = false
            note = L("黑块是它找到的，点一下可以取消或恢复。没问题就按回车。", "The black boxes are what it found; click one to toggle it. Press Return when they look right.")
        case .mask where overlay.canvas?.reviewing == false:
            if covered(overlay) { pass(L("遮好了，复制出去的图里也看不到", "Hidden, in the copied image too")); break }
            undone()
            if marks.count > marked {
                note = L("电话和邮箱还没都盖住：再点一次「自动打码」，或用「实色遮挡」自己盖。", "The phone and email aren't both covered yet: click Auto mask again, or use Solid mask.")
            }
        default: break
        }
        spot.aim(target)
        changed?()
    }

    /// 选区有没有把示例窗口里的内容都框进来，后面几步都要用到。
    private func framed(_ overlay: OverlayView) -> Bool {
        overlay.selection?.insetBy(dx: -4, dy: -4).contains(Illustration.essential) == true
    }

    /// 电话和邮箱是不是都盖住了。
    private func covered(_ overlay: OverlayView) -> Bool {
        guard let area = overlay.selection, let marks = overlay.canvas?.marks else { return false }
        let covers = marks.filter { $0.tool == .mask || $0.tool == .pixelate }.map {
            $0.frame.applying(CGAffineTransform(scaleX: 1/overlay.scale, y: 1/overlay.scale)).offsetBy(dx: area.minX, dy: area.minY)
        }
        return Illustration.secrets.allSatisfy { secret in
            covers.contains {
                let both = $0.intersection(secret)
                return !both.isNull && both.width*both.height > secret.width*secret.height*0.75
            }
        }
    }

    private func ended(_ outcome: Outcome?) {
        let handled: String
        switch outcome {
        case .copy(let image) where step == .finish:
            result = image
            stop()
            pass(L("复制好了，就是这张图", "Copied. This is the image"))
            window?.makeFirstResponder(self)
            refresh()
            return
        case .copy where paused: advance(); return   // 回车、双击、✓ 都当「下一步」
        case .scroll where step == .scroll: startScrolling(); return
        case nil where overlay?.pickedText.isEmpty == false:
            overlay?.dropPicked()
            handled = L("真正截图时，这样会关掉界面，划出的文字留在剪贴板。这里先接着试。", "In a real capture this closes the screen and keeps the text on the clipboard. Let's go on here.")
        case nil:
            stop()
            note = !color.isEmpty ? L("按 C 复制的是指针下的颜色：\(color)。再呼出来就能接着试。", "C copies the color under the pointer: \(color). Start again to go on.")
                : L("这样就放弃了这次截图。再呼出来就能接着试。", "That discards the capture. Bring it back to go on.")
            color = ""
            if step == .scroll { go(.scroll) } else { refresh() }
            return
        case .copy: handled = L("这样会直接完成并复制整张图。先不结束，接着试这一步。", "That would copy the image and finish. Let's stay on this step first.")
        case .ocr: handled = L("「取字」会打开一个窗口，改好文字再复制。真正截图时再试。", "Text opens a window where you can edit before copying. Try it in a real capture.")
        case .scroll: handled = L("「长图」等一下就能试到。", "Scroll is coming up shortly.")
        case .record: handled = L("「录屏」会录下框住的范围，点停止就存成 MP4。真正截图时再试。", "Record saves the framed area as MP4 when you stop. Try it in a real capture.")
        case .pin: handled = L("「钉住」会把图贴在屏幕最上层，方便对照。真正截图时再试。", "Pin keeps the image on top of other windows. Try it in a real capture.")
        case .save: handled = L("「另存为」可以选文件夹。真正截图时再试。", "Save lets you choose a folder. Try it in a real capture.")
        }
        note = handled
        changed?()
    }

    // MARK: 长图

    private func openPage() {
        page.rewind()
        guard let image = render({ self.drawPage(); self.page.paint(at: self.page.frame.origin) }) else { return }
        let view = OverlayView(size: Illustration.size, image: image, scale: 2,
                               windows: [Target(rect: page.frame, name: "", pid: -1)], origin: .zero)
        attach(view)
        view.select(page.frame)
    }

    private func startScrolling() {
        stop()
        page.isHidden = false
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let place = window.convertToScreen(convert(page.frame, to: nil))
        let session = Scrolling(screen: screen, area: CGRect(x: place.minX - screen.frame.minX, y: screen.frame.maxY - place.maxY,
                                                             width: place.width, height: place.height), turns: false)
        session.shows = window.isVisible
        // 画面直接取自示例页面，不截屏。
        session.grab = { [weak self] in
            guard let image = await MainActor.run(body: { self?.page.picture() }) else { throw CaptureError.bitmap }
            return image
        }
        session.needsPermission = { [weak self, weak session] in
            self?.note = L("自动滚动要先在系统设置里允许「辅助功能」。这里先自己滚。", "Auto scroll needs Accessibility access first. Scroll by hand here.")
            self?.changed?()
            session?.resume(granted: false)
        }
        session.done = { [weak self] output, _ in self?.scrolled(output) }
        self.session = session
        session.start()
        // 引导窗口被拖走时，边框和控制条一起走。
        if session.shows { for panel in [session.guide, session.hud] { window.addChildWindow(panel, ordered: .above) } }
        note = ""
        refresh()
    }

    private func scrolled(_ output: Result<CGImage, Error>?) {
        if let session { for panel in [session.guide, session.hud] { window?.removeChildWindow(panel) } }
        session = nil
        guard case .success(let image)? = output, CGFloat(image.height) > page.frame.height*2*1.3 else {
            go(.scroll, note: output == nil ? "" : L("还没往下滚就结束了，再来一次。", "It ended before any scrolling. Once more."))
            return
        }
        page.isHidden = true
        result = image
        paused = true
        note = L("✓ 接成了一张 \(image.width) × \(image.height) 的长图", "✓ Joined into one \(image.width) × \(image.height) image")
        refresh()
    }

    // MARK: 粘贴

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if step == .paste, !paused, event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "v" { paste(nil); return true }
        return super.performKeyEquivalent(with: event)
    }
    @objc func paste(_ sender: Any?) {
        guard step == .paste, !paused else { return }
        paused = true
        note = L("✓ 贴上了", "✓ Pasted")
        refresh()
    }
    @objc private func press() { summon() }

    // MARK: 画面

    /// 现在该点哪里。
    private var target: CGRect? {
        guard let overlay, !paused else { return nil }
        guard overlay.selection != nil else { return step == .scroll ? page.frame : Illustration.window }
        func buttons(_ actions: [ToolbarAction]) -> CGRect? {
            guard let bar = overlay.toolbar else { return nil }
            return actions.compactMap(bar.frame(of:)).reduce(nil) { $0?.union($1) ?? $1 }.map { convert($0, from: bar) }
        }
        switch step {
        // 文字认出来之前拖动是挪选区，先不催。
        case .text: return overlay.live?.isEmpty == false && overlay.pickedText.isEmpty ? Illustration.sentence : nil
        case .draw: return overlay.canvas?.tool == nil ? buttons(Tool.allCases.map { .tool($0) }) : nil
        case .mask: return buttons([.mask])
        case .finish: return buttons([.confirm])
        case .scroll: return buttons([.scroll])
        default: return nil
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard overlay == nil else { return }
        if step == .paste { drawChat() }
        else if paused && (step == .finish || step == .scroll) { drawResult() }
        else if step == .scroll { drawPage() }
        else { drawSummon() }
    }

    private func render(_ paint: @escaping () -> Void) -> CGImage? {
        guard let empty = bitmap(Int(bounds.width)*2, Int(bounds.height)*2)?.makeImage() else { return nil }
        return try? flattened(empty) { _ in
            NSGraphicsContext.current?.cgContext.scaleBy(x: 2, y: 2)
            paint()
        }
    }
    private func put(_ image: CGImage?, _ rect: CGRect) {
        guard let image else { return }
        NSImage(cgImage: image, size: rect.size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                                                      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    private func drawSummon() {
        let ink = Ink.guide
        put(Illustration.desktop(), bounds)
        Draw.box(bounds, NSColor(white: 0, alpha: 0.42))
        let card = CGRect(x: bounds.midX - 190, y: 130, width: 380, height: 196)
        Draw.box(card, ink.bg, 16)
        let label = Hotkeys.label(for: "capture")
        // 修饰键各占一个键帽，主键（可能是 F5、空格）占一个。
        let modifiers = label.prefix { "⌃⌥⇧⌘".contains($0) }
        let caps = modifiers.map(String.init) + (label.count > modifiers.count ? [String(label.dropFirst(modifiers.count))] : [])
        guard !caps.isEmpty else {
            let text = L("快捷键已关闭，可以在设置里重新设", "The shortcut is off. Set one in Settings.")
            Draw.text(text, card.midX - Draw.width(text, 14, .semibold)/2, card.minY + 70, 14, ink.text, .semibold)
            return
        }
        let widths = caps.map { max(58, Draw.width($0, 24, .semibold) + 30) }
        var x = card.midX - (widths.reduce(0, +) + CGFloat(caps.count - 1)*10)/2
        for (cap, width) in zip(caps, widths) {
            let key = CGRect(x: x, y: card.minY + 36, width: width, height: 58)
            Draw.box(key.offsetBy(dx: 0, dy: 3), ink.soft, 12)
            Draw.box(key, ink.side, 12)
            Draw.box(key.insetBy(dx: 0.5, dy: 0.5), ink.rule, 12, stroke: 1)
            Draw.text(cap, key.midX - Draw.width(cap, 24, .semibold)/2, key.midY, 24, ink.accent, .semibold)
            x += width + 10
        }
    }

    private func drawChat() {
        let ink = Ink.guide
        Draw.box(bounds, ink.tint)
        let card = CGRect(x: 170, y: 24, width: 460, height: 415)
        Draw.box(card, ink.bg, 14)
        Draw.box(card.insetBy(dx: 0.5, dy: 0.5), ink.rule, 14, stroke: 1)
        Draw.text(L("示例对话", "Sample chat"), card.minX + 22, card.minY + 26, 14, ink.text, .semibold)
        Draw.box(CGRect(x: card.minX, y: card.minY + 48, width: card.width, height: 1), ink.rule)
        let question = L("那页记录发我看一下？", "Can you send me that page?")
        let bubble = CGRect(x: card.minX + 22, y: card.minY + 66, width: Draw.width(question, 13) + 28, height: 36)
        Draw.box(bubble, ink.tint, 12)
        Draw.text(question, bubble.minX + 14, bubble.midY, 13, ink.text)
        let input = CGRect(x: card.minX + 22, y: card.maxY - 64, width: card.width - 44, height: 42)
        if paused, let result {
            let space = CGSize(width: 330, height: 200)
            let fit = min(space.width/CGFloat(result.width), space.height/CGFloat(result.height))
            let size = CGSize(width: CGFloat(result.width)*fit, height: CGFloat(result.height)*fit)
            let place = CGRect(x: card.maxX - 22 - size.width, y: bubble.maxY + 16, width: size.width, height: size.height)
            Draw.box(place.insetBy(dx: -5, dy: -5), ink.accent, 10)
            put(result, place)
        }
        Draw.box(input, ink.side, 10)
        let dashes = NSBezierPath(roundedRect: input.insetBy(dx: 0.75, dy: 0.75), xRadius: 10, yRadius: 10)
        if !paused { dashes.setLineDash([6, 4], count: 2, phase: 0) }
        (paused ? ink.rule : ink.accent).setStroke()
        dashes.lineWidth = 1.5
        dashes.stroke()
        Draw.text(paused ? L("说点什么…", "Say something…") : L("按 ⌘V 粘贴到这里", "Press ⌘V to paste here"),
                  input.minX + 16, input.midY, 13, paused ? ink.quiet : ink.accent, paused ? .regular : .semibold)
    }

    private func drawPage() {
        Draw.box(bounds, NSColor(srgbRed: 0.55, green: 0.68, blue: 0.82, alpha: 1))
        let frame = CGRect(x: page.frame.minX, y: page.frame.minY - 30, width: page.frame.width, height: page.frame.height + 40)
        Draw.box(frame, NSColor(white: 0.92, alpha: 1), 8)
        for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            Draw.box(CGRect(x: frame.minX + 12 + CGFloat(i)*18, y: frame.minY + 10, width: 10, height: 10), color, 5)
        }
    }

    /// 刚复制出来的图，或者刚接好的长图。
    private func drawResult() {
        let ink = Ink.guide
        Draw.box(bounds, ink.tint)
        guard let result else { return }
        // 截图按原大放，放不下才缩；长图总要缩。
        let fit = min((bounds.width - 40)/CGFloat(result.width), (bounds.height - 40)/CGFloat(result.height), 0.5)
        let width = CGFloat(result.width)*fit, height = CGFloat(result.height)*fit
        let place = CGRect(x: bounds.midX - width/2, y: bounds.midY - height/2, width: width, height: height)
        Draw.box(place.insetBy(dx: -6, dy: -6), ink.bg, 8)
        Draw.box(place.insetBy(dx: -6, dy: -6), ink.rule, 8, stroke: 1)
        put(result, place)
    }
}

/// 练习长图用的示例页面。滚动时限速、不带惯性：一甩到底会接不上，第一次用容易受挫。
final class LongPage: NSView {
    static let length: CGFloat = 1000
    /// 每秒最多滚这么远（点）。自动滚动是 320，要留点余量。
    static let limit: CGFloat = 480
    var offset: CGFloat = 0 { didSet { needsDisplay = true } }
    private var last = 0.0
    private var carry: CGFloat = 0
    /// 上次采到的位置。滚得再快也不超出它半屏，机器慢时照样接得上。
    private var seen: CGFloat = 0
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        roll(event.hasPreciseScrollingDeltas ? -event.scrollingDeltaY : -event.scrollingDeltaY*10,
             at: ProcessInfo.processInfo.systemUptime)
    }
    func rewind() { offset = 0; seen = 0; carry = 0 }
    func roll(_ distance: CGFloat, at time: TimeInterval) {
        let most = Self.limit*CGFloat(min(max(time - last, 0), 0.05))
        last = time
        // 零头攒着，慢慢滚时也不会一直停在原地。
        carry = min(max(carry + distance, -most), most)
        let step = carry.rounded(.towardZero)
        carry -= step
        let reach = bounds.height/2
        offset = min(max(offset + step, 0, seen - reach), Self.length - bounds.height, seen + reach)
    }

    override func draw(_ dirtyRect: NSRect) {
        paint(at: .zero)
        let room = bounds.height - 12, thumb = room*bounds.height/Self.length
        Draw.box(CGRect(x: bounds.maxX - 8, y: 6 + (room - thumb)*offset/(Self.length - bounds.height), width: 5, height: thumb),
                 NSColor(white: 0, alpha: 0.3), 2.5)
    }

    /// 从当前位置起的一屏，和屏幕上看到的一致（不含滚动条）。
    func picture() -> CGImage? {
        seen = offset
        guard let empty = bitmap(Int(bounds.width)*2, Int(bounds.height)*2)?.makeImage() else { return nil }
        return try? flattened(empty) { _ in
            NSGraphicsContext.current?.cgContext.scaleBy(x: 2, y: 2)
            self.paint(at: .zero)
        }
    }

    func paint(at origin: CGPoint) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: CGRect(origin: origin, size: bounds.size)).addClip()
        Draw.box(CGRect(origin: origin, size: bounds.size), .white)
        let top = origin.y - offset, dark = NSColor(white: 0.13, alpha: 1), gray = NSColor(white: 0.45, alpha: 1)
        Draw.text(L("这一年的更新", "This year's updates"), origin.x + 24, top + 34, 20, dark, .bold)
        let items = [L("新年第一版，修了三个老问题", "First release of the year"), L("搜索变快了", "Faster search"),
                     L("增加深色外观", "Dark appearance"), L("支持拖动排序", "Drag to reorder"),
                     L("导出时可以选尺寸", "Pick a size when exporting"), L("夏季小修补", "Small summer fixes"),
                     L("列表可以分组", "Grouped lists"), L("离线也能打开", "Works offline"),
                     L("更清楚的错误提示", "Clearer error messages"), L("快捷键可以自定义", "Custom shortcuts"),
                     L("启动时间减半", "Starts in half the time"), L("谢谢你看到这里", "Thanks for reading this far")]
        let colors: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple, .systemPink]
        for (i, item) in items.enumerated() {
            let y = top + 70 + CGFloat(i)*76
            Draw.box(CGRect(x: origin.x + 24, y: y, width: 44, height: 44), colors[i % colors.count].withAlphaComponent(0.85), 10)
            Draw.text("\(i + 1)", origin.x + 46 - Draw.width("\(i + 1)", 18, .bold)/2, y + 22, 18, .white, .bold)
            Draw.text(item, origin.x + 84, y + 13, 15, dark, .semibold)
            Draw.text(L("\(i + 1) 月 \(3 + i*2) 日 · 第 \(i*7 + 12) 号改动", "Month \(i + 1) · change \(i*7 + 12)"), origin.x + 84, y + 34, 12, gray)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 圈出现在该点的地方。不接收事件，点得穿。
private final class Spot: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderWidth = 3
        layer?.cornerRadius = 9
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func aim(_ target: CGRect?) {
        guard let target else { isHidden = true; return }
        let place = target.insetBy(dx: -5, dy: -5)
        if !isHidden && frame == place { return }
        isHidden = false
        frame = place
        layer?.borderColor = NSColor.systemYellow.cgColor
        layer?.removeAllAnimations()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.25
        pulse.duration = 0.7
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        layer?.add(pulse, forKey: "pulse")
    }
}
