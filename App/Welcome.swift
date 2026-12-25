import AppKit

/// 引导页的示意图，全部现场绘制，安装包里不放图片。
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

    static let window = CGRect(x: 140, y: 68, width: 520, height: 270)
    /// 练习要用到的文字都在这一块里；sentence 是练习划选的那一行。
    static let essential = CGRect(x: 172, y: 118, width: 300, height: 158)
    static var sentence: CGRect {
        CGRect(x: window.minX + 30, y: window.minY + 99, width: width(first) + 4, height: 22)
    }
    private static func width(_ string: String) -> CGFloat {
        (string as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 15)]).width
    }
    private static var first: String { L("1. 周五之前把报价单发给王女士", "1. Send the quote to Ms. Wang by Friday") }
    private static var phone: (label: String, value: String) { (L("3. 联系电话：", "3. Phone: "), "13800138000") }
    private static var email: (label: String, value: String) { (L("4. 邮箱：", "4. Email: "), "demo@example.com") }
    /// 电话和邮箱本身的位置，练习遮挡时看有没有盖住。
    static var secrets: [CGRect] {
        [(phone, 156), (email, 184)].map { line, y in
            CGRect(x: window.minX + 32 + width(line.label), y: window.minY + CGFloat(y) + 3, width: width(line.value), height: 13)
        }
    }

    /// 一张假的桌面，上面放一个示例窗口。
    static func desktop() -> CGImage? {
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
        text(L("客户回访记录", "Customer notes"), CGPoint(x: window.minX + 32, y: window.minY + 52), 22, bold: true)
        text(first, CGPoint(x: window.minX + 32, y: window.minY + 100), 15)
        text(L("2. 新版页面的反馈不错，继续收集", "2. The new page got good feedback"), CGPoint(x: window.minX + 32, y: window.minY + 128), 15)
        text(phone.label + phone.value, CGPoint(x: window.minX + 32, y: window.minY + 156), 15)
        text(email.label + email.value, CGPoint(x: window.minX + 32, y: window.minY + 184), 15)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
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
            text(hint, CGPoint(x: 546 - Draw.width(hint, 14, .semibold), y: 8), 14, Ink.guide.accent, bold: true)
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
                fill(row, mine ? Ink.guide.tint : NSColor(white: 0.96, alpha: 1), radius: 8)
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
            let arrow = Mark(tool: .arrow, color: Ink.guide.accent, line: 6,
                             points: [CGPoint(x: 380, y: 338), CGPoint(x: 380, y: 240)])
            arrow.draw()
            text(L("拖上去", "Drag up"), CGPoint(x: 396, y: 296), 15, Ink.guide.accent, bold: true)
            return true
        }
    }
}

extension Illustration {
    /// 最后一页的小抄。
    static func summary() -> NSImage {
        NSImage(size: size, flipped: true) { bounds in
            let ink = Ink.guide
            Draw.box(bounds, ink.tint, 12)
            func key(_ id: String, _ other: String) -> String {
                let label = Hotkeys.label(for: id)
                return label.isEmpty ? other : label
            }
            let menu = L("菜单栏", "Menu bar")
            let columns: [(String, [(String, String)])] = [
                (L("每次截图", "Every capture"), [
                    (key("capture", menu), L("呼出截图", "Start a capture")),
                    (L("单击 / 拖动", "Click / drag"), L("框住窗口或自己画", "Frame a window or an area")),
                    (L("拖过文字", "Drag over text"), L("复制文字", "Copy the text")),
                    (L("回车 / 双击", "Return / 2×click"), L("复制图片并结束", "Copy the image, done")),
                    ("Esc", L("放弃", "Discard"))]),
                (L("用得上时", "When you need it"), [
                    ("1 – 9", L("标注、马赛克、遮挡", "Annotate, pixelate, cover")),
                    ("M", L("自动打码", "Auto mask")),
                    (L("长图 · 录屏", "Scroll · Record"), L("点工具条上的按钮", "Buttons on the toolbar")),
                    (L("钉住  P", "Pin  P"), L("贴在屏幕最上层", "Keep it on top")),
                    (key("library", menu), L("打开截图库", "Open the library"))])]
            for (i, column) in columns.enumerated() {
                let card = CGRect(x: 24 + CGFloat(i)*380, y: 24, width: 372, height: bounds.height - 48)
                Draw.box(card, ink.bg, 14)
                Draw.box(card.insetBy(dx: 0.5, dy: 0.5), ink.rule, 14, stroke: 1)
                Draw.text(column.0, card.minX + 24, card.minY + 36, 16, ink.text, .semibold)
                for (j, row) in column.1.enumerated() {
                    let y = card.minY + 90 + CGFloat(j)*64
                    let cap = CGRect(x: card.minX + 24, y: y - 17, width: Draw.width(row.0, 13, .semibold) + 24, height: 34)
                    Draw.box(cap.offsetBy(dx: 0, dy: 2), ink.soft, 9)
                    Draw.box(cap, ink.side, 9)
                    Draw.box(cap.insetBy(dx: 0.5, dy: 0.5), ink.rule, 9, stroke: 1)
                    Draw.text(row.0, cap.minX + 12, cap.midY, 13, ink.accent, .semibold)
                    Draw.text(row.1, card.minX + 172, y, 13.5, ink.text, width: 190)
                }
            }
            return true
        }
    }
}

/// 练习进度，一步一格。
private final class Track: NSView {
    var done = 0 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let count = CGFloat(Practice.Step.allCases.count), width = (bounds.width - (count - 1)*6)/count
        for i in 0..<Int(count) {
            Draw.box(CGRect(x: CGFloat(i)*(width + 6), y: 0, width: width, height: bounds.height),
                     i < done ? Ink.guide.accent : i == done ? Ink.guide.accent.withAlphaComponent(0.4) : Ink.guide.rule, bounds.height/2)
        }
    }
}

/// 上面的画面和下面的说明、按钮之间：一条细线，线下带一点影子。
private final class Divider: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSGradient(starting: NSColor(white: 0, alpha: 0), ending: NSColor(white: 0, alpha: 0.06))?
            .draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - 1), angle: 90)
        Draw.box(NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1), Ink.guide.rule)
    }
}

/// 双击结束要在事件分发之前判断，和截图时的 OverlayPanel 一样；只管落在练习场里的点击。
private final class GuideWindow: NSWindow {
    weak var practice: Practice?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, let practice, let overlay = practice.overlay,
           practice.bounds.contains(practice.convert(event.locationInWindow, from: nil)), overlay.intercept(event) { return }
        super.sendEvent(event)
    }
}

/// 首次安装的使用引导：看一支短片，授权，开始用；想动手的可以从最后一页进练习。
/// 随时可以跳过；授权时系统要求重开应用的话，下次从同一页继续。
final class Welcome: NSObject, NSWindowDelegate {
    static var store = UserDefaults.standard
    static var done: Bool {
        get { store.bool(forKey: CA_KEY_ONBOARDED) }
        set { store.set(newValue, forKey: CA_KEY_ONBOARDED) }
    }
    static let filmPage = 0
    static let permissionPage = 1
    static let lastPage = 2
    /// 不在主线上，从最后一页进出。
    static let practicePage = 3

    let window: NSWindow
    private(set) var page = 0
    let practice = Practice()
    /// 翻到短片那一页才准备：从授权页、练习页打开时用不着解码视频。
    private(set) var film: Film?
    private var filmNote = ""
    private let picture = NSImageView()
    private let track = Track()
    private let divider = Divider()
    private let heading = NSTextField(labelWithString: "")
    private let body = NSTextField(wrappingLabelWithString: "")
    private let note = NSTextField(labelWithString: "")
    private let dots = NSTextField(labelWithString: "")
    /// 右下角的大按钮永远是眼前该做的那件事：多数人只点这里。要绕开它，得去点旁边的小字 `aside`。
    private let next = ThemedButton("", primary: true, ink: .guide, pill: true, target: nil, action: nil)
    private let back = ThemedButton("", ink: .guide, pill: true, target: nil, action: nil)
    private let again = ThemedButton("", ink: .guide, pill: true, target: nil, action: nil)
    private let aside = NSButton()
    private let skipper = NSButton()
    private var languageObserver: NSObjectProtocol?
    private let app: URL
    private(set) var granted = CGPreflightScreenCaptureAccess()
    var closed: (() -> Void)?
    var authorize: (() -> Void)?

    init(app: URL = Bundle.main.bundleURL, startAt: Int? = nil) {
        self.app = app
        let guide = GuideWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 665),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
        guide.practice = practice
        window = guide
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.appearance = NSAppearance(named: .aqua)   // 引导固定素白配玫红，不跟主题
        window.backgroundColor = Ink.guide.bg
        let root = window.contentView!
        picture.frame = NSRect(origin: NSPoint(x: 30, y: 186), size: Illustration.size)
        practice.frame = picture.frame
        practice.changed = { [weak self] in self?.describe() }
        practice.finished = { [weak self] in self?.go(Self.lastPage) }
        track.frame = NSRect(x: 30, y: 172, width: 800, height: 4)
        divider.frame = NSRect(x: 0, y: 166, width: 860, height: 9)
        picture.imageScaling = .scaleProportionallyUpOrDown
        heading.font = .systemFont(ofSize: 19, weight: .semibold)
        heading.frame = NSRect(x: 30, y: 124, width: 690, height: 26)
        body.font = .systemFont(ofSize: 13)
        body.textColor = Ink.guide.quiet
        heading.textColor = Ink.guide.accent
        body.frame = NSRect(x: 30, y: 78, width: 800, height: 40)
        note.font = .systemFont(ofSize: 13, weight: .medium)
        note.lineBreakMode = .byTruncatingTail
        note.frame = NSRect(x: 30, y: 54, width: 800, height: 18)
        dots.alignment = .center
        dots.textColor = Ink.guide.accent
        dots.frame = NSRect(x: 350, y: 18, width: 160, height: 18)
        skipper.frame = NSRect(x: 32, y: 15, width: 110, height: 26)
        skipper.alignment = .left
        for (button, action) in [(skipper, #selector(leftmost)), (aside, #selector(bypass)), (again, #selector(restart)),
                                 (back, #selector(previous)), (next, #selector(forward))] {
            button.target = self
            button.action = action
        }
        for quiet in [skipper, aside] { quiet.isBordered = false; quiet.contentTintColor = Ink.guide.quiet }
        let languages = LanguageSwitch(ink: .guide)
        languages.setFrameOrigin(NSPoint(x: 860 - 30 - LanguageSwitch.size.width, y: 122))
        for v: NSView in [divider, picture, practice, track, heading, body, note, dots, skipper, aside, again, back, next, languages] { root.addSubview(v) }
        languageObserver = NotificationCenter.default.addObserver(forName: Language.changed, object: nil, queue: nil) {
            [weak self] _ in
            guard let self else { return }
            if self.page == Self.practicePage { self.practice.go(self.practice.step) } else { self.go(self.page) }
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
        if page == Self.filmPage { roll() }
    }
    private func loadFilm() {
        guard film == nil, let film = Film() else { return }
        film.setFrameOrigin(NSPoint(x: 30, y: picture.frame.maxY - 450))
        film.changed = { [weak self] in if self?.page == Self.filmPage { self?.describe() } }
        window.contentView!.addSubview(film, positioned: .above, relativeTo: practice)
        self.film = film
    }
    /// 翻到短片就放；系统里开了「减弱动态效果」的，等人自己点。
    private func roll() {
        guard let film, window.isVisible, !film.watched, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        window.makeFirstResponder(film)
        film.play()
    }
    // 只有用户关窗或点跳过才算结束；进程被系统重启时不会走到这里。
    func windowWillClose(_ notification: Notification) {
        practice.stop()
        film?.pause()
        Self.done = true
        Self.store.removeObject(forKey: "onboardingStep")
        closed?()
    }

    func permissionGranted() {
        granted = true
        if page != Self.practicePage { go(page) }
    }

    /// 按了截图快捷键。正在练习就交给练习场，返回 true；窗口不在前面时照常截图。
    func summon() -> Bool {
        film?.pause()   // 真的去截图了，片子别接着响
        guard page == Self.practicePage, window.isKeyWindow else { return false }
        practice.summon()
        return true
    }

    func go(_ index: Int) {
        page = min(max(index, 0), Self.practicePage)
        Self.store.set(min(page, Self.lastPage), forKey: "onboardingStep")
        filmNote = ""
        if page == Self.filmPage { loadFilm() }
        let showing = page == Self.filmPage && film != nil
        film?.isHidden = !showing
        if !showing { film?.pause() }
        let practicing = page == Self.practicePage
        practice.isHidden = !practicing
        track.isHidden = !practicing
        divider.isHidden = practicing   // 练习时进度条就在这个位置
        picture.isHidden = practicing || showing
        picture.image = showing ? nil : page == Self.filmPage ? Illustration.menu() : page == Self.permissionPage ? Illustration.permission(app: app)
            : practicing ? nil : Illustration.summary()
        if practicing { practice.go(.summon) } else { practice.stop(); window.makeFirstResponder(nil); describe() }
        if showing { roll() }
    }

    /// 这一页眼前该做的是授权。
    private var asking: Bool {
        !granted && !Self.temporary(app) && (page == Self.permissionPage || page == Self.lastPage)
    }

    /// 按当前页面和练习进度更新文字与按钮。
    private func describe() {
        window.title = L("欢迎使用 CaptureAnything", "Welcome to CaptureAnything")
        back.title = L("上一步", "Back")
        let capture = Hotkeys.label(for: "capture")
        let trigger = capture.isEmpty ? L("菜单里的「截图」", "Capture in the menu") : capture
        let last = page == Self.lastPage, temporary = Self.temporary(app)
        let content: (String, String)
        switch page {
        case Self.filmPage:
            content = (L("一分钟，看懂怎么用", "See how it works in a minute"),
                       L("它平时待在菜单栏里，没有窗口。按 \(trigger) 开始截图。", "It lives in the menu bar, with no window. Press \(trigger) to capture.")
                       + (film == nil || capture == "⌥⌘A" ? "" : L("\n短片里按的是默认的 ⌥⌘A，你这里已经改过了。", "\nThe video shows the default ⌥⌘A; yours is different.")))
        case Self.permissionPage:
            content = (granted ? L("屏幕录制权限已开启", "Screen Recording is allowed") : L("允许录制屏幕", "Allow screen recording"),
                       temporary ? L("请先把应用拖进「应用程序」文件夹，再从那里打开，然后授权。", "First drag the app into Applications and open it from there, then allow access.")
                       : granted ? L("可以继续了。", "You can continue.")
                       : L("系统要求授权后才能截图。点右下角的按钮会打开系统设置，并在旁边给你一个可拖动的图标，拖进列表、打开开关即可。\n也可以点「稍后授权」，第一次截图时再办。", "macOS asks for this before any capture. Open System Settings below, drag the icon into the list and turn it on.\nOr choose Not Now and do it at your first capture."))
        case Self.practicePage:
            content = ("\(practice.step.rawValue + 1) / \(Practice.Step.allCases.count)   " + practice.title, practice.detail)
        default:
            content = granted ? (L("可以开始了", "You're ready"),
                       L("现在按 \(trigger) 截一张真的试试。\n快捷键、外观和框选颜色在菜单的「设置…」里改；忘了怎么用，菜单里的「使用引导…」可以再看一遍。", "Press \(trigger) and capture something real.\nShortcuts, theme and border color are under Settings in the menu. Getting Started is there too if you want to see this again."))
                : (L("就差一步：允许录制屏幕", "One thing left: allow screen recording"),
                   temporary ? L("请先把应用拖进「应用程序」文件夹，再从那里打开，然后授权。", "First drag the app into Applications and open it from there, then allow access.")
                   : L("系统要求授权后才能真正截图。点右下角的按钮打开系统设置，把图标拖进列表、打开开关。\n之后按 \(trigger) 就能用。", "macOS needs your permission before a real capture. The button opens System Settings: drag the icon into the list and turn it on.\nThen press \(trigger)."))
        }
        heading.stringValue = content.0
        body.stringValue = content.1
        let practicing = page == Self.practicePage
        let watching = page == Self.filmPage && film?.watched == false
        note.stringValue = practicing ? practice.note : watching ? filmNote : ""
        note.textColor = note.stringValue.hasPrefix("✓") ? Ink.guide.success : Ink.guide.accent
        track.done = practice.step.rawValue + (practice.paused ? 1 : 0)
        // 练习没做成、短片没看完，「下一步」不亮，点了也不会跳过去。
        let waiting = watching || (practicing && !practice.paused)
        next.title = asking ? L("打开系统设置并授权", "Open System Settings") : last ? L("开始使用", "Get Started") : L("下一步", "Next")
        next.primary = !waiting
        // 截图界面开着时，回车归它。
        next.keyEquivalent = waiting || (practicing && practice.overlay != nil) ? "" : "\r"
        aside.title = watching ? L("跳过短片", "Skip Video") : practicing ? L("跳过这步", "Skip Step") : last ? L("以后再说", "Not Now") : L("稍后授权", "Not Now")
        aside.isHidden = !waiting && !asking
        again.title = L("再看一遍", "Start Over")
        again.isHidden = !last || asking
        back.isHidden = page == 0
        skipper.title = last ? L("我来试试", "Let Me Try") : practicing ? L("先到这儿", "Done for Now") : L("跳过引导", "Skip Guide")
        var right: CGFloat = 830
        for button in [next, back, again] where !button.isHidden {
            button.frame = NSRect(x: right - button.snug, y: 12, width: button.snug, height: 32)
            right = button.frame.minX - 8
        }
        // 小字紧挨着按钮，不管这一页有几个按钮。
        aside.sizeToFit()
        let wide = aside.frame.width + 12   // 两边各多留 6 点，好点一些
        aside.frame = NSRect(x: right - 2 - wide, y: 15, width: wide, height: 26)
        dots.stringValue = (0...Self.lastPage).map { $0 == min(page, Self.lastPage) ? "●" : "○" }.joined(separator: " ")
    }

    @objc func forward() {
        if asking { authorize?() }
        else if page == Self.filmPage, let film, !film.watched {
            let left = Int(max(film.length - film.time, 0).rounded(.up))
            filmNote = L("短片还有 \(left) 秒；不想看就点「跳过短片」。", "\(left) seconds to go, or choose Skip Video.")
            if !film.playing { film.play() }
            describe(); shake()
        }
        else if page != Self.practicePage { leave() }
        else if practice.paused { practice.advance() }
        else { practice.nudge(); shake() }
    }
    /// 不做眼前这件事，直接往下。
    @objc func bypass() {
        if page == Self.practicePage { practice.advance() } else { leave() }
    }
    private func leave() {
        if page == Self.lastPage { window.close() } else { go(page + 1) }
    }
    @objc func restart() {
        go(Self.filmPage)
        film?.seek(to: 0)
        film?.play()
    }
    /// 提示晃一下，免得点了「下一步」以为没反应。
    private func shake() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        note.wantsLayer = true
        let motion = CAKeyframeAnimation(keyPath: "transform.translation.x")
        motion.values = [0, -6, 6, -3, 0]
        motion.duration = 0.3
        note.layer?.add(motion, forKey: "shake")
    }
    @objc private func previous() {
        if page != Self.practicePage || !practice.previous() { go(page - 1) }   // 练习排在最后一页后面，退到头就回到那里
    }
    /// 左下角的小字：主线上是跳过引导，最后一页进练习，练习里回最后一页。
    @objc private func leftmost() {
        if page == Self.lastPage { go(Self.practicePage) } else if page == Self.practicePage { go(Self.lastPage) } else { skip() }
    }
    @objc func skip() { window.close() }
}
