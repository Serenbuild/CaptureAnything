import AppKit

/// 界面语言。和 TransToAny 一样用一个 chinese 开关，没手动选过时跟随系统。
/// 常驻进程（Agent/agent.m）读同一个键。
enum Language {
    static var store = UserDefaults.standard
    /// 自检固定语言用，不写进设置。
    static var forced: Bool?
    static let changed = Notification.Name("CaptureAnythingLanguageChanged")
    static let notice = Notification.Name(CA_NOTE_LANGUAGE)

    static var chinese: Bool {
        get {
            forced ?? store.object(forKey: CA_KEY_CHINESE) as? Bool
                ?? (Locale.preferredLanguages.first?.hasPrefix("zh") ?? false)
        }
        set {
            if forced != nil { forced = newValue }
            else {
                store.set(newValue, forKey: CA_KEY_CHINESE)
                DistributedNotificationCenter.default().postNotificationName(notice, object: nil, userInfo: nil,
                                                                             deliverImmediately: true)
            }
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }
}

/// 按当前语言取一句界面文字。
func L(_ chinese: String, _ english: String) -> String { Language.chinese ? chinese : english }

/// 「中文 / EN」两段开关。
final class LanguageSwitch: NSView {
    static let size = CGSize(width: 94, height: 28)
    private var observers = [NSObjectProtocol]()
    /// 固定配色；nil 表示跟随主题。
    private let fixed: Ink?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(ink: Ink? = nil) {
        fixed = ink
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        for name in [Language.changed, Theme.changed] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) {
                [weak self] _ in self?.needsDisplay = true
            })
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("中文 / English")
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func draw(_ dirtyRect: NSRect) {
        let ink = fixed ?? Theme.ink
        Draw.box(bounds, ink.side, 14)
        Draw.box(bounds.insetBy(dx: 0.5, dy: 0.5), ink.rule, 14, stroke: 1)
        for (i, chinese) in [true, false].enumerated() {
            let segment = CGRect(x: 3 + CGFloat(i)*44, y: 3, width: 44, height: 22)
            let active = Language.chinese == chinese
            if active { Draw.box(segment, ink.accent, 11) }
            let title = chinese ? "中文" : "EN"
            Draw.text(title, segment.midX - Draw.width(title, 11, .semibold)/2, segment.midY, 11,
                      active ? ink.onAccent : ink.quiet, .semibold)
        }
    }

    override func mouseDown(with event: NSEvent) {
        Language.chinese = convert(event.locationInWindow, from: nil).x < bounds.midX
    }
    override func accessibilityPerformPress() -> Bool { Language.chinese.toggle(); return true }
}
