import AppKit

/// 与 ToDoAnything、LaunchAnything 同一套外观：四款皮肤、语义色名和尺寸。
struct Ink {
    let bg, side, text, quiet, rule, accent, tint, coral, hover, success, onAccent, soft: NSColor
}

extension Ink {
    /// 使用引导专用：素白底配玫红，和短片一家，不随主题变；跟着主题换色会和短片撞。文字用深玫红，不用黑。
    static let guide = Ink(bg: .white, side: .white, text: rgb(0xab1b43), quiet: rgb(0x916d7d),
                           rule: rgb(0xe8d4dd), accent: rgb(0xd1244f), tint: rgb(0xfff0f5), coral: rgb(0xc23e5a),
                           hover: rgb(0xfff1f6), success: rgb(0x1a8f69), onAccent: .white, soft: rgb(0xf9dce7))
}

func rgb(_ c: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((c >> 16) & 255) / 255, green: CGFloat((c >> 8) & 255) / 255,
            blue: CGFloat(c & 255) / 255, alpha: 1)
}

enum Skin: String, CaseIterable {
    case rose, parasol, monochrome, pine
    var title: String {
        switch self {
        case .rose: return L("玫瑰轻语", "Rose Whisper")
        case .parasol: return L("晴光漫野", "Fields of Light")
        case .monochrome: return L("月下墨影", "Moonlit Ink")
        case .pine: return L("松林清泉", "Pine Spring")
        }
    }
    var ink: Ink {
        switch self {
        case .rose:
            return Ink(bg: rgb(0xfff7fa), side: rgb(0xfffbfc), text: rgb(0x39252e), quiet: rgb(0x916d7d),
                       rule: rgb(0xe8d4dd), accent: rgb(0xd1244f), tint: rgb(0xfff0f5), coral: rgb(0xc23e5a),
                       hover: rgb(0xfff1f6), success: rgb(0x21ae80), onAccent: .white, soft: rgb(0xf9dce7))
        case .parasol:
            return Ink(bg: rgb(0xf2f8f9), side: rgb(0xfefdf9), text: rgb(0x263039), quiet: rgb(0x4c5b66),
                       rule: rgb(0xd6dee4), accent: rgb(0x35728e), tint: rgb(0xe5f3fa), coral: rgb(0xb7534b),
                       hover: rgb(0xf2f9fd), success: rgb(0x4f5e39), onAccent: .white, soft: rgb(0xcde7f5))
        case .pine:
            return Ink(bg: rgb(0xffffff), side: rgb(0xf9fbfa), text: rgb(0x20332d), quiet: rgb(0x63756e),
                       rule: rgb(0xe1ebe6), accent: rgb(0x16745c), tint: rgb(0xe5f5ee), coral: rgb(0xba534c),
                       hover: rgb(0xf1f8f5), success: rgb(0x249f86), onAccent: .white, soft: rgb(0xc5e8dc))
        case .monochrome:
            return Ink(bg: rgb(0x09090b), side: rgb(0x18181b), text: rgb(0xfafafa), quiet: rgb(0xb0b0ba),
                       rule: rgb(0x3f3f46), accent: rgb(0xfafafa), tint: rgb(0x27272a), coral: rgb(0xfb7185),
                       hover: rgb(0x27272a), success: rgb(0x34d399), onAccent: rgb(0x18181b), soft: rgb(0x3f3f46))
        }
    }
}

extension NSColor {
    var luminance: CGFloat {
        guard let c = usingColorSpace(.sRGB) else { return 0.5 }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }
    var hex: Int {
        guard let c = usingColorSpace(.sRGB) else { return 0 }
        return Int((c.redComponent * 255).rounded()) << 16 | Int((c.greenComponent * 255).rounded()) << 8
            | Int((c.blueComponent * 255).rounded())
    }
}

enum Theme {
    static var store = UserDefaults.standard
    static let changed = Notification.Name("CaptureAnythingThemeChanged")

    static var skin: Skin {
        get { Skin(rawValue: store.string(forKey: "skin") ?? "") ?? .rose }
        set { store.set(newValue.rawValue, forKey: "skin"); announce() }
    }
    static var ink: Ink { skin.ink }

    /// 框选边框的预设色；nil 表示跟随皮肤强调色。
    static var framePresets: [(name: String, color: Int)] {
        [(L("薄荷", "Mint"), 0x00c7be), (L("红", "Red"), 0xff3b30), (L("橙", "Orange"), 0xff9500),
         (L("绿", "Green"), 0x34c759), (L("蓝", "Blue"), 0x007aff), (L("紫", "Purple"), 0xaf52de)]
    }
    static var frameChoice: Int? {
        get { store.object(forKey: "frameColor") as? Int }
        set {
            if let newValue { store.set(newValue, forKey: "frameColor") }
            else { store.removeObject(forKey: "frameColor") }
            announce()
        }
    }
    static var frameColor: NSColor { frameChoice.map(rgb) ?? ink.accent }

    private static func announce() { NotificationCenter.default.post(name: changed, object: nil) }

    static func style(_ window: NSWindow) {
        window.appearance = NSAppearance(named: skin == .monochrome ? .darkAqua : .aqua)
        window.backgroundColor = ink.bg
    }
}

/// 界面里用到的少量绘制原语。
enum Draw {
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let face = weight == .bold || weight == .semibold ? "PingFangSC-Semibold"
            : weight == .medium ? "PingFangSC-Medium" : "PingFangSC-Regular"
        return NSFont(name: face, size: size) ?? .systemFont(ofSize: size, weight: weight)
    }

    static func box(_ rect: CGRect, _ color: NSColor, _ radius: CGFloat = 0, stroke: CGFloat = 0) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        color.set()
        if stroke > 0 { path.lineWidth = stroke; path.stroke() } else { path.fill() }
    }

    static func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font(size, weight)]).width
    }

    /// 在翻转坐标里按垂直中线排字。right 为 true 时 x 是右边界。
    static func text(_ text: String, _ x: CGFloat, _ center: CGFloat, _ size: CGFloat, _ color: NSColor,
                     _ weight: NSFont.Weight = .regular, width limit: CGFloat = 999, right: Bool = false,
                     clip: NSLineBreakMode = .byTruncatingTail) {
        guard !text.isEmpty, limit > 0 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = clip
        let attributes: [NSAttributedString.Key: Any] = [.font: font(size, weight), .foregroundColor: color,
                                                          .paragraphStyle: style]
        let measured = (text as NSString).size(withAttributes: attributes)
        let w = min(limit, ceil(measured.width))
        (text as NSString).draw(in: CGRect(x: right ? x - w : x, y: center - measured.height/2,
                                           width: w, height: measured.height), withAttributes: attributes)
    }

    static func line(_ points: [CGPoint], _ color: NSColor, _ width: CGFloat = 1.6) {
        let path = NSBezierPath()
        path.move(to: points[0])
        for p in points.dropFirst() { path.line(to: p) }
        color.setStroke()
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    /// 品牌取景框：rect 是四角围出的框，圆点落在框外左上角（用于翻转坐标）。
    static func viewfinder(_ rect: CGRect, _ color: NSColor, width: CGFloat = 1.5) {
        let arm = rect.width * 0.3
        color.setStroke()
        for (x, y, dx, dy) in [(rect.minX, rect.minY, arm, arm), (rect.maxX, rect.minY, -arm, arm),
                               (rect.minX, rect.maxY, arm, -arm), (rect.maxX, rect.maxY, -arm, -arm)] {
            let path = NSBezierPath()
            path.move(to: CGPoint(x: x, y: y + dy))
            path.appendArc(from: CGPoint(x: x, y: y), to: CGPoint(x: x + dx, y: y), radius: arm * 0.55)
            path.line(to: CGPoint(x: x + dx, y: y))
            path.lineWidth = width
            path.lineCapStyle = .round
            path.stroke()
        }
        let dot = max(2.4, rect.width * 0.2)
        box(CGRect(x: rect.minX - dot*1.5, y: rect.minY - dot*1.5, width: dot, height: dot), color, dot/2)
    }

    static func check(_ center: CGPoint, _ color: NSColor) {
        line([CGPoint(x: center.x - 5, y: center.y), CGPoint(x: center.x - 1, y: center.y + 4),
              CGPoint(x: center.x + 6, y: center.y - 4)], color, 2)
    }

    static func toggle(_ rect: CGRect, on: Bool, _ ink: Ink) {
        box(rect, on ? ink.accent : ink.rule, rect.height/2)
        let knob = rect.height - 4
        box(CGRect(x: on ? rect.maxX - knob - 2 : rect.minX + 2, y: rect.minY + 2, width: knob, height: knob),
            on ? ink.onAccent : .white, knob/2)
    }
}

/// 与皮肤一致的按钮：主按钮实心强调色，次按钮描边。
final class ThemedButton: NSButton {
    var primary = false { didSet { needsDisplay = true } }
    /// 固定配色；nil 表示跟随主题。
    private var fixed: Ink?
    /// 两端全圆，使用引导里用。
    private var pill = false
    /// 按文字长短定的宽度。
    var snug: CGFloat { max(84, ceil(Draw.width(title, 13, .semibold)) + 40) }

    convenience init(_ title: String, primary: Bool = false, ink: Ink? = nil, pill: Bool = false, target: AnyObject?, action: Selector?) {
        self.init(frame: .zero)
        fixed = ink
        self.pill = pill
        self.title = title
        self.primary = primary
        self.target = target
        self.action = action
        isBordered = false
    }
    override func draw(_ dirtyRect: NSRect) {
        let ink = fixed ?? Theme.ink
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let alpha: CGFloat = isEnabled ? (isHighlighted ? 0.8 : 1) : 0.45, radius = pill ? rect.height/2 : 9
        if primary { Draw.box(rect, ink.accent.withAlphaComponent(alpha), radius) }
        else {
            Draw.box(rect, ink.side.withAlphaComponent(alpha), radius)
            Draw.box(rect, ink.rule, radius, stroke: 1)
        }
        let color = (primary ? ink.onAccent : ink.text).withAlphaComponent(alpha)
        let w = min(rect.width - 12, ceil(Draw.width(title, 13, .semibold)))
        Draw.text(title, rect.midX - w/2, rect.midY, 13, color, .semibold, width: w)
    }
}
