import AppKit
import ServiceManagement

/// 设置页：和 ToDoAnything 一样在主窗口内切换，改动立即生效。
final class SettingsPage: NSView {
    /// 快捷键卡片按行数伸缩，后面的区块跟着移动。
    private static let keysHeight = CGFloat(Hotkeys.actions.count) * 44 + 12
    static let height: CGFloat = 924 + keysHeight
    let recorder = HotkeyRecorder()
    var guide: (() -> Void)?
    var about: (() -> Void)?
    var quit: (() -> Void)?
    var openFolder: (() -> Void)?
    var permission: ((Permission) -> Void)?
    var notify: ((String) -> Void)?
    private var hits = [(id: String, rect: CGRect)]()
    private var hover: String?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        recorder.changed = { [weak self] in self?.needsDisplay = true }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                                             .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func hit(_ point: CGPoint) -> String? { hits.last { $0.rect.contains(point) }?.id }
    override func mouseMoved(with event: NSEvent) {
        let now = hit(convert(event.locationInWindow, from: nil))
        if now != hover { hover = now; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if let id = hit(convert(event.locationInWindow, from: nil)) { activate(id) }
        else { recorder.stop() }
    }

    private var loginEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// 按控件标识执行操作。
    func activate(_ id: String) {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        switch parts[0] {
        case "skin": if let skin = Skin(rawValue: value) { Theme.skin = skin }
        case "frame":
            if value == "auto" { Theme.frameChoice = nil }
            else if value == "custom" { pickColor() }
            else if let color = Int(value) { Theme.frameChoice = color }
        case "key": if let index = Int(value) { recorder.record(index) }
        case "keys-reset": recorder.restoreDefaults()
        case "autoSave": Prefs.autoSave.toggle()
        case "audio": Prefs.systemAudio.toggle()
        case "textWindow": Prefs.textWindow.toggle()
        case "autoUpdate": Updater.automatic.toggle()
        case "login":
            do {
                if loginEnabled { try SMAppService.mainApp.unregister() }
                else { try SMAppService.mainApp.register() }
            } catch { notify?("设置失败：请先把应用放进「应用程序」。\(error.localizedDescription)") }
        case "screen":
            if CGPreflightScreenCaptureAccess() { openPrivacy(Permission.screen.pane) } else { permission?(.screen) }
        case "ax":
            if Detect.elementsAllowed { openPrivacy(Permission.accessibility.pane) } else { permission?(.accessibility) }
        case "folder": openFolder?()
        case "guide": guide?()
        case "about": about?()
        case "quit": quit?()
        default: break
        }
        needsDisplay = true
    }

    private func pickColor() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = Theme.frameColor
        panel.setTarget(self)
        panel.setAction(#selector(colorPicked(_:)))
        panel.makeKeyAndOrderFront(nil)
    }
    @objc private func colorPicked(_ panel: NSColorPanel) {
        Theme.frameChoice = panel.color.hex
        needsDisplay = true
    }

    // MARK: 绘制

    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink
        hits.removeAll()
        Draw.box(bounds, ink.bg)
        let x: CGFloat = 30, w = bounds.width - 60
        func header(_ title: String, _ y: CGFloat, _ note: String = "") {
            Draw.text(title, x, y, 15, ink.text, .semibold)
            Draw.text(note, x + w, y, 11, ink.quiet, right: true)
        }
        func card(_ rect: CGRect) {
            Draw.box(rect, ink.side, 13)
            Draw.box(rect, ink.rule, 13, stroke: 1)
        }

        header("外观", 14, "切换后立即生效")
        let tile = (w - 30) / 4
        for (i, skin) in Skin.allCases.enumerated() {
            skinCard(skin, CGRect(x: x + CGFloat(i)*(tile + 10), y: 32, width: tile, height: 112), ink)
        }

        header("框选边框颜色", 172, "截图时的选区外框、控制点和贴图描边")
        let frames = CGRect(x: x, y: 190, width: w, height: 70)
        card(frames)
        var fx = frames.minX + 18
        func swatch(_ id: String, _ color: NSColor, _ caption: String, _ selected: Bool) {
            let circle = CGRect(x: fx, y: frames.minY + 12, width: 28, height: 28)
            Draw.box(circle.insetBy(dx: 2, dy: 2), color, 12)
            if selected { Draw.box(circle.insetBy(dx: -1, dy: -1), ink.accent, 15, stroke: 2) }
            let captionWidth = Draw.width(caption, 10)
            Draw.text(caption, circle.midX - captionWidth/2, frames.minY + 55, 10,
                      selected ? ink.accent : ink.quiet)
            hits.append((id, circle.insetBy(dx: -8, dy: -8).union(
                CGRect(x: circle.midX - captionWidth/2, y: frames.minY + 46, width: captionWidth, height: 18))))
            fx += 50
        }
        let choice = Theme.frameChoice
        swatch("frame:auto", ink.accent, "跟随外观", choice == nil)
        fx += 10
        for preset in Theme.framePresets {
            swatch("frame:\(preset.color)", rgb(preset.color), preset.name, choice == preset.color)
        }
        let custom = choice != nil && !Theme.framePresets.contains { $0.color == choice }
        swatch("frame:custom", custom ? Theme.frameColor : ink.soft, "自定义…", custom)
        let preview = CGRect(x: frames.maxX - 86, y: frames.minY + 16, width: 64, height: 38)
        if preview.minX > fx + 4 {
            Draw.box(preview, NSColor.black.withAlphaComponent(0.3), 0, stroke: 4)
            Draw.box(preview, Theme.frameColor, 0, stroke: 2)
        }

        header("快捷键", 288, "点右侧按钮后按下新的组合")
        let keys = CGRect(x: x, y: 306, width: w, height: Self.keysHeight)
        card(keys)
        for (i, action) in Hotkeys.actions.enumerated() {
            let y = keys.minY + 6 + CGFloat(i)*44
            if i > 0 { Draw.box(CGRect(x: keys.minX + 16, y: y, width: keys.width - 32, height: 1), ink.rule) }
            Draw.text(action.title, keys.minX + 18, y + 22, 13, ink.text, .medium)
            let pill = CGRect(x: keys.maxX - 178, y: y + 7, width: 160, height: 30)
            let active = recorder.recording == i
            let label = Hotkeys.label(for: action.id)
            let failed = Hotkeys.failed(action.id)
            let text = active ? "按下新的快捷键…" : label.isEmpty ? "未设置" : (failed ? "⚠︎ " : "") + label
            Draw.box(pill, active || hover == "key:\(i)" ? ink.tint : ink.bg, 9)
            Draw.box(pill, active ? ink.accent : ink.rule, 9, stroke: active ? 1.6 : 1)
            let tw = Draw.width(text, 13, .semibold)
            Draw.text(text, pill.midX - tw/2, pill.midY, 13,
                      failed ? ink.coral : active ? ink.accent : ink.text, .semibold)
            hits.append(("key:\(i)", pill))
        }
        let failed = Hotkeys.actions.filter { Hotkeys.failed($0.id) }.map(\.title)
        let note = recorder.message ?? (failed.isEmpty ? "系统自带的快捷键（如 ⇧⌘4）需先在系统设置里关闭才能录到。"
                                        : "注册失败：\(failed.joined(separator: "、"))，请换一个组合。")
        let below = keys.maxY
        Draw.text(note, x, below + 20, 11, recorder.message != nil || !failed.isEmpty ? ink.accent : ink.quiet, width: w - 90)
        let reset = "恢复默认", rw = Draw.width(reset, 12, .semibold)
        Draw.text(reset, x + w, below + 20, 12, ink.accent, .semibold, right: true)
        hits.append(("keys-reset", CGRect(x: x + w - rw - 8, y: below + 6, width: rw + 16, height: 28)))

        func row(_ frame: CGRect, _ index: Int, _ id: String, _ title: String, _ detail: String) -> CGRect {
            let r = CGRect(x: frame.minX, y: frame.minY + CGFloat(index)*44, width: frame.width, height: 44)
            if hover == id { Draw.box(r.insetBy(dx: 6, dy: 4), ink.hover, 9) }
            if index > 0 { Draw.box(CGRect(x: r.minX + 16, y: r.minY, width: r.width - 32, height: 1), ink.rule) }
            Draw.text(title, r.minX + 18, r.midY, 13, id == "quit" ? ink.coral : ink.text, .medium)
            Draw.text(detail, r.minX + 190, r.midY, 11, ink.quiet, width: r.width - 290)
            hits.append((id, r))
            return r
        }

        header("通用", below + 50)
        let general = CGRect(x: x, y: below + 68, width: w, height: 220)
        card(general)
        let toggles: [(String, String, String, Bool)] = [
            ("autoSave", "自动保存截图", "完成、另存和贴图时存入截图库", Prefs.autoSave),
            ("textWindow", "取字后弹出结果窗口", "关闭后识别完直接复制到剪贴板", Prefs.textWindow),
            ("audio", "录屏包含系统声音", "默认关闭", Prefs.systemAudio),
            ("login", "开机时启动", "启动后只显示菜单栏图标", loginEnabled),
            ("autoUpdate", "自动检查更新", "每天一次，只访问 GitHub", Updater.automatic),
        ]
        for (i, item) in toggles.enumerated() {
            let r = row(general, i, item.0, item.1, item.2)
            Draw.toggle(CGRect(x: r.maxX - 56, y: r.midY - 11, width: 38, height: 22), on: item.3, ink)
        }

        header("权限与其他", general.maxY + 28)
        let other = CGRect(x: x, y: general.maxY + 46, width: w, height: 264)
        card(other)
        let screen = CGPreflightScreenCaptureAccess(), ax = Detect.elementsAllowed
        let actions: [(String, String, String, String)] = [
            ("screen", "屏幕录制权限", "截图和录屏必需", screen ? "✓ 已开启" : "去授权 ›"),
            ("ax", "识别界面元素", "需要辅助功能权限，可框到窗口里的内容块", ax ? "✓ 已开启" : "去授权 ›"),
            ("folder", "截图文件夹", "按月份存放的普通图片文件", "打开 ›"),
            ("guide", "使用引导", "重新看一遍上手步骤", "查看 ›"),
            ("about", "关于 CaptureAnything", "版本 \(Updater.current) · 检查更新", "查看 ›"),
            ("quit", "退出 CaptureAnything", "快捷键和菜单栏图标一起关闭", "退出"),
        ]
        for (i, item) in actions.enumerated() {
            let r = row(other, i, item.0, item.1, item.2)
            Draw.text(item.3, r.maxX - 18, r.midY, 12,
                      item.3.hasPrefix("✓") ? ink.success : item.0 == "quit" ? ink.coral : ink.accent,
                      .semibold, right: true)
        }
    }

    private func skinCard(_ skin: Skin, _ r: CGRect, _ ink: Ink) {
        let k = skin.ink, active = skin == Theme.skin
        Draw.box(r, ink.side, 13)
        Draw.box(r, active ? ink.accent : ink.rule, 13, stroke: active ? 1.8 : 1)
        let inner = r.insetBy(dx: 10, dy: 10), a = inner.minX, b = inner.minY
        Draw.box(CGRect(x: a, y: b, width: inner.width, height: 58), k.bg, 7)
        Draw.box(CGRect(x: a, y: b, width: inner.width, height: 58), k.rule, 7, stroke: 0.8)
        let split = a + inner.width * 0.32
        Draw.box(CGRect(x: a+5, y: b+6, width: split-a-10, height: 46), k.side, 4)
        Draw.box(CGRect(x: a+8, y: b+11, width: split-a-16, height: 7), k.accent, 2)
        for j in 0..<3 { Draw.box(CGRect(x: a+8, y: b+CGFloat(j)*11+24, width: split-a-16, height: 4), k.soft, 2) }
        Draw.box(CGRect(x: split+4, y: b+9, width: inner.width*0.29, height: 5), k.text, 2)
        Draw.box(CGRect(x: inner.maxX-27, y: b+8, width: 20, height: 7), k.accent, 3)
        for j in 0..<2 {
            let y = b + CGFloat(j)*16 + 21
            Draw.box(CGRect(x: split+4, y: y, width: inner.maxX-split-11, height: 12), k.side, 3)
            Draw.box(CGRect(x: split+8, y: y+4, width: 4, height: 4), k.accent, 2)
            Draw.box(CGRect(x: split+16, y: y+5, width: inner.width*0.29, height: 2), k.quiet, 1)
        }
        Draw.text(skin.title, a+3, r.maxY-21, 13, ink.text, .medium, width: inner.width - 22)
        if active { Draw.check(CGPoint(x: r.maxX-21, y: r.maxY-21), ink.accent) }
        hits.append(("skin:\(skin.rawValue)", r))
    }
}
