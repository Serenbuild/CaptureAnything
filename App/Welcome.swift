import AppKit

/// 引导页的示意图。框选和标注两张直接渲染真实界面，其余现场绘制，安装包里不放图片。
enum Illustration {
    static let size = CGSize(width: 800, height: 463)   // 放得下较宽的英文工具条

    private static func text(_ string: String, _ point: CGPoint, _ size: CGFloat,
                             _ color: NSColor = .black, bold: Bool = false) {
        (string as NSString).draw(at: point, withAttributes: [
            .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: color])
    }
    private static func fill(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 0) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private static let window = CGRect(x: 140, y: 68, width: 520, height: 270)

    /// 一张假的桌面，上面放一个示例窗口。
    private static func desktop() -> CGImage? {
        guard let context = bitmap(Int(size.width)*2, Int(size.height)*2) else { return nil }
        context.translateBy(x: 0, y: size.height*2)
        context.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        fill(CGRect(origin: .zero, size: size), NSColor(srgbRed: 0.55, green: 0.68, blue: 0.82, alpha: 1))
        fill(window, .white, radius: 8)
        fill(CGRect(x: window.minX, y: window.minY, width: window.width, height: 30),
             NSColor(white: 0.92, alpha: 1), radius: 8)
        for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            fill(CGRect(x: window.minX + 12 + CGFloat(i)*18, y: window.minY + 10, width: 10, height: 10),
                 color, radius: 5)
        }
        text(L("周报 · 本周进展", "Weekly update"), CGPoint(x: window.minX + 32, y: window.minY + 52), 22, bold: true)
        text(L("1. 截图流程改为原地标注", "1. Annotate where you capture"), CGPoint(x: window.minX + 32, y: window.minY + 100), 15)
        text(L("2. 新增区域录屏与贴图", "2. Area recording and pins"), CGPoint(x: window.minX + 32, y: window.minY + 128), 15)
        text(L("3. 支持自定义快捷键", "3. Custom shortcuts"), CGPoint(x: window.minX + 32, y: window.minY + 156), 15)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    private static func overlay(_ prepare: (OverlayView) -> Void) -> NSImage {
        let empty = NSImage(size: size)
        guard let image = desktop() else { return empty }
        let view = OverlayView(size: size, image: image, scale: 2,
                               windows: [Target(rect: window, name: L("示例应用", "Sample app"), pid: -1)], origin: .zero)
        let host = OverlayPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                                backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = view
        prepare(view)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return empty }
        view.cacheDisplay(in: view.bounds, to: rep)
        let result = NSImage(size: size)
        result.addRepresentation(rep)
        return result
    }

    static func hover() -> NSImage {
        overlay { $0.track(CGPoint(x: 470, y: 230)) }
    }

    static func annotate() -> NSImage {
        overlay { view in
            view.select(window)
            view.perform(.tool(.arrow))
            guard let canvas = view.canvas else { return }
            canvas.commit(Mark(tool: .rectangle, color: .systemRed, line: 6,
                               points: [CGPoint(x: 52, y: 248), CGPoint(x: 440, y: 306)]))
            canvas.commit(Mark(tool: .arrow, color: .systemRed, line: 6,
                               points: [CGPoint(x: 700, y: 400), CGPoint(x: 456, y: 290)]))
            canvas.commit(Mark(tool: .text, color: .systemRed, line: 6,
                               points: [CGPoint(x: 660, y: 410)], label: L("这条重点讲", "Focus on this")))
        }
    }

    static func menu() -> NSImage {
        NSImage(size: size, flipped: true) { bounds in
            fill(bounds, NSColor(srgbRed: 0.55, green: 0.68, blue: 0.82, alpha: 1), radius: 12)
            fill(CGRect(x: 0, y: 0, width: bounds.width, height: 34), NSColor(white: 0.97, alpha: 0.95))
            text(L("访达　文件　编辑　显示", "Finder   File   Edit   View"), CGPoint(x: 20, y: 8), 13)
            text("9:41", CGPoint(x: 700, y: 8), 13)
            fill(CGRect(x: 556, y: 4, width: 34, height: 26), NSColor(white: 0, alpha: 0.14), radius: 6)
            let ring = NSBezierPath(ovalIn: CGRect(x: 569, y: 13, width: 8, height: 8))
            NSColor.black.setFill(); ring.fill()
            NSColor.black.setStroke()
            for (x, y, dx, dy) in [(564.0, 8.0, 6.0, 6.0), (582, 8, -6, 6), (564, 26, 6, -6), (582, 26, -6, -6)] {
                let p = NSBezierPath()
                p.move(to: CGPoint(x: x, y: y + dy)); p.line(to: CGPoint(x: x, y: y))
                p.line(to: CGPoint(x: x + dx, y: y)); p.lineWidth = 2; p.stroke()
            }
            let panel = CGRect(x: 420, y: 40, width: 300, height: 208)
            fill(panel, NSColor(white: 0.98, alpha: 1), radius: 10)
            let global = Hotkeys.actions.prefix(Hotkeys.globalCount)
            for (i, action) in global.enumerated() {
                let y = panel.minY + 12 + CGFloat(i)*28
                text(action.title, CGPoint(x: panel.minX + 16, y: y), 14)
                text(Hotkeys.label(for: action.id), CGPoint(x: panel.maxX - 62, y: y), 13, .gray)
            }
            fill(CGRect(x: panel.minX + 12, y: panel.minY + 70, width: 276, height: 1), NSColor(white: 0.85, alpha: 1))
            for (i, title) in [L("设置…", "Settings…"), L("使用引导…", "Getting Started…"), L("关于 CaptureAnything", "About CaptureAnything"), L("退出 CaptureAnything", "Quit CaptureAnything")].enumerated() {
                text(title, CGPoint(x: panel.minX + 16, y: panel.minY + 80 + CGFloat(i)*28), 14)
            }
            // 右端对齐到图标前面，两种语言长短不同。
            let hint = L("菜单栏里的取景框图标  →", "The viewfinder in the menu bar  →")
            text(hint, CGPoint(x: 546 - Draw.width(hint, 14, .semibold), y: 8), 14, Theme.ink.accent, bold: true)
            return true
        }
    }

    static func permission(app: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        return NSImage(size: size, flipped: true) { bounds in
            fill(bounds, NSColor(white: 0.9, alpha: 1), radius: 12)
            let settings = CGRect(x: 110, y: 26, width: 540, height: 250)
            fill(settings, .white, radius: 12)
            text(L("系统设置 · 屏幕与系统录音", "System Settings · Screen Recording"), CGPoint(x: settings.minX + 24, y: settings.minY + 18), 16, bold: true)
            for (i, name) in [L("浏览器", "Browser"), L("会议软件", "Meetings"), "CaptureAnything"].enumerated() {
                let row = CGRect(x: settings.minX + 24, y: settings.minY + 60 + CGFloat(i)*54, width: 492, height: 46)
                let mine = i == 2
                fill(row, mine ? Theme.ink.tint : NSColor(white: 0.96, alpha: 1), radius: 8)
                if mine { icon.draw(in: CGRect(x: row.minX + 10, y: row.minY + 7, width: 32, height: 32),
                                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
                else { fill(CGRect(x: row.minX + 12, y: row.minY + 9, width: 28, height: 28), .lightGray, radius: 6) }
                text(name, CGPoint(x: row.minX + 54, y: row.minY + 14), 14)
                let knob = CGRect(x: row.maxX - 54, y: row.minY + 13, width: 38, height: 21)
                fill(knob, .systemBlue, radius: 10)
                fill(CGRect(x: knob.maxX - 20, y: knob.minY + 2, width: 17, height: 17), .white, radius: 9)
            }
            let card = CGRect(x: 250, y: 340, width: 260, height: 64)
            fill(card, .white, radius: 10)
            icon.draw(in: CGRect(x: card.minX + 12, y: card.minY + 10, width: 44, height: 44),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            text("CaptureAnything", CGPoint(x: card.minX + 66, y: card.minY + 22), 14, bold: true)
            let arrow = Mark(tool: .arrow, color: Theme.ink.accent, line: 6,
                             points: [CGPoint(x: 380, y: 338), CGPoint(x: 380, y: 240)])
            arrow.draw()
            text(L("拖上去", "Drag up"), CGPoint(x: 396, y: 296), 15, .black, bold: true)
            return true
        }
    }
}

/// 首次安装的使用引导。随时可以跳过；授权时系统要求重开应用的话，下次从同一页继续。
final class Welcome: NSObject, NSWindowDelegate {
    static var store = UserDefaults.standard
    static var done: Bool {
        get { store.bool(forKey: "onboardingDone") }
        set { store.set(newValue, forKey: "onboardingDone") }
    }
    static let permissionPage = 1
    static let pageCount = 5

    let window: NSWindow
    private(set) var page = 0
    private let picture = NSImageView()
    private let heading = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")
    private let dots = NSTextField(labelWithString: "")
    private let grant = ThemedButton("", target: nil, action: nil)
    private let next = ThemedButton(L("下一步", "Next"), primary: true, target: nil, action: nil)
    private let back = ThemedButton(L("上一步", "Back"), target: nil, action: nil)
    private let skipper = NSButton()
    private var languageObserver: NSObjectProtocol?
    private let app: URL
    private(set) var granted = CGPreflightScreenCaptureAccess()
    var closed: (() -> Void)?
    var authorize: (() -> Void)?

    init(app: URL = Bundle.main.bundleURL, startAt: Int? = nil) {
        self.app = app
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 540),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        Theme.style(window)
        let root = window.contentView!
        picture.frame = NSRect(x: 30, y: 210, width: 540, height: 313)
        picture.imageScaling = .scaleProportionallyUpOrDown
        heading.font = .systemFont(ofSize: 19, weight: .semibold)
        heading.frame = NSRect(x: 30, y: 176, width: 540, height: 26)
        body.font = .systemFont(ofSize: 13)
        body.textColor = Theme.ink.quiet
        heading.textColor = Theme.ink.text
        body.frame = NSRect(x: 30, y: 92, width: 540, height: 78)
        grant.target = self
        grant.action = #selector(askPermission)
        grant.frame = NSRect(x: 30, y: 56, width: 190, height: 32)
        dots.alignment = .center
        dots.textColor = Theme.ink.accent
        dots.frame = NSRect(x: 220, y: 20, width: 160, height: 18)
        skipper.target = self
        skipper.action = #selector(skip)
        skipper.isBordered = false
        skipper.contentTintColor = Theme.ink.quiet
        skipper.frame = NSRect(x: 22, y: 16, width: 90, height: 26)
        back.target = self
        back.action = #selector(previous)
        back.frame = NSRect(x: 384, y: 12, width: 90, height: 32)
        next.keyEquivalent = "\r"
        next.target = self
        next.action = #selector(forward)
        next.frame = NSRect(x: 478, y: 12, width: 100, height: 32)
        let languages = LanguageSwitch()
        languages.setFrameOrigin(NSPoint(x: 600 - 30 - LanguageSwitch.size.width, y: 58))
        for v: NSView in [picture, heading, body, grant, dots, skipper, back, next, languages] { root.addSubview(v) }
        languageObserver = NotificationCenter.default.addObserver(forName: Language.changed, object: nil, queue: nil) {
            [weak self] _ in
            guard let self else { return }
            self.go(self.page)
        }
        go(startAt ?? Self.store.integer(forKey: "onboardingStep"))
    }

    /// 从磁盘映像里直接运行时授权会记在临时位置上，要先装进「应用程序」。
    static func temporary(_ app: URL) -> Bool {
        app.path.hasPrefix("/Volumes/") || app.path.contains("/AppTranslocation/")
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    // 只有用户关窗或点跳过才算结束；进程被系统重启时不会走到这里。
    func windowWillClose(_ notification: Notification) {
        Self.done = true
        Self.store.removeObject(forKey: "onboardingStep")
        closed?()
    }

    func permissionGranted() {
        granted = true
        if page == Self.permissionPage { go(page) }
    }

    func go(_ index: Int) {
        page = min(max(index, 0), Self.pageCount - 1)
        Self.store.set(page, forKey: "onboardingStep")
        window.title = L("欢迎使用 CaptureAnything", "Welcome to CaptureAnything")
        skipper.title = L("跳过引导", "Skip Guide")
        back.title = L("上一步", "Back")
        let capture = Hotkeys.label(for: "capture")
        let trigger = capture.isEmpty ? L("菜单里的「截图」", "Capture in the menu") : capture
        let content: (NSImage, String, String)
        switch page {
        case 0:
            content = (Illustration.menu(), L("它待在菜单栏里", "It lives in the menu bar"),
                       L("平时没有窗口。点右上角的取景框图标，或按快捷键开始。\n截图、识别和保存都在这台 Mac 上完成。", "There's usually no window. Click the viewfinder icon at the top right, or press a shortcut.\nCapturing, reading text and saving all happen on this Mac."))
        case Self.permissionPage:
            content = (Illustration.permission(app: app), granted ? L("屏幕录制权限已开启", "Screen Recording is allowed") : L("允许录制屏幕", "Allow screen recording"),
                       Self.temporary(app) ? L("请先把应用拖进「应用程序」文件夹，再从那里打开，然后授权。", "First drag the app into Applications and open it from there, then allow access.")
                       : granted ? L("可以继续了。", "You can continue.")
                       : L("系统要求授权后才能截图。点下面的按钮会打开系统设置，并在旁边给你一个可拖动的图标，拖进列表、打开开关即可。", "macOS needs your permission before any capture. The button opens System Settings with an icon beside it: drag that into the list and turn it on."))
        case 2:
            content = (Illustration.hover(), L("指向哪里，就框住哪里", "Point, and it's framed"),
                       L("按 \(trigger) 后，指针下的窗口会自动高亮：单击选中。\n也可以按住拖动自定义范围，或按空格截整个屏幕。", "Press \(trigger) and the window under the pointer lights up: click to pick it.\nOr drag your own area, or press Space for the whole screen."))
        case 3:
            content = (Illustration.annotate(), L("框好以后，再决定做什么", "Frame first, decide after"),
                       L("图里的文字拖过即复制，双击或回车复制图片。长图、录屏、钉住、另存点按钮。\n数字键 1–9 切换标注工具，Esc 放弃。", "Drag over text to copy it; double-click or Return copies the image. Scroll, record, pin and save are buttons.\nKeys 1–9 pick a tool; Esc discards."))
        default:
            let key = Hotkeys.label(for: "library")
            content = (Illustration.menu(), L("可以开始了", "You're ready"),
                       L("只需要记住 \(trigger)。\(key.isEmpty ? "" : "截图库是 \(key)。")\n快捷键、外观和框选颜色可在菜单的「设置…」里修改，这份引导也能再次打开。", "All you need is \(trigger). \(key.isEmpty ? "" : "\(key) opens the library.")\nChange shortcuts, theme and border color under Settings in the menu, where this guide is too."))
        }
        picture.image = content.0
        heading.stringValue = content.1
        body.stringValue = content.2
        grant.isHidden = page != Self.permissionPage || Self.temporary(app)
        grant.title = granted ? L("✓ 已授权", "✓ Allowed") : L("打开系统设置并授权", "Open System Settings")
        grant.isEnabled = !granted
        back.isHidden = page == 0
        next.title = page == Self.pageCount - 1 ? L("开始使用", "Get Started") : L("下一步", "Next")
        dots.stringValue = (0..<Self.pageCount).map { $0 == page ? "●" : "○" }.joined(separator: " ")
    }

    @objc func forward() {
        if page == Self.pageCount - 1 { window.close() } else { go(page + 1) }
    }
    @objc private func previous() { go(page - 1) }
    @objc func skip() { window.close() }
    @objc private func askPermission() { authorize?() }
}
