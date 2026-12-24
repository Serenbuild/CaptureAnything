import AppKit
import Carbon.HIToolbox

/// 快捷键设置窗口：点右侧按钮，按下新的组合即生效。
final class HotkeySettings: NSObject, NSWindowDelegate {
    let window: NSWindow
    private var buttons = [NSButton]()
    private let note = NSTextField(wrappingLabelWithString: "")
    private(set) var recording: Int?
    private var monitor: Any?
    var closed: (() -> Void)?

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 292),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "快捷键设置"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        let root = window.contentView!
        for (i, action) in Hotkeys.actions.enumerated() {
            let y = 244 - CGFloat(i) * 36
            let title = NSTextField(labelWithString: action.title)
            title.frame = NSRect(x: 24, y: y + 6, width: 180, height: 18)
            let button = NSButton(title: "", target: self, action: #selector(begin(_:)))
            button.bezelStyle = .rounded
            button.tag = i
            button.frame = NSRect(x: 220, y: y, width: 180, height: 30)
            buttons.append(button)
            root.addSubview(title)
            root.addSubview(button)
        }
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        note.frame = NSRect(x: 24, y: 52, width: 372, height: 40)
        root.addSubview(note)
        let reset = NSButton(title: "恢复默认", target: self, action: #selector(restoreDefaults))
        reset.bezelStyle = .rounded
        reset.frame = NSRect(x: 300, y: 12, width: 100, height: 30)
        root.addSubview(reset)
        refresh()
    }

    func show() {
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) { stop(); closed?() }
    func windowDidResignKey(_ notification: Notification) { if recording != nil { stop() } }

    func title(at index: Int) -> String { buttons[index].title }

    private func refresh(_ message: String? = nil) {
        var taken = [String]()
        for (i, action) in Hotkeys.actions.enumerated() {
            let label = Hotkeys.label(for: action.id)
            let failed = Hotkeys.failed(action.id)
            if failed { taken.append(action.title) }
            buttons[i].title = recording == i ? "按下新的快捷键…" : (label.isEmpty ? "未设置" : (failed ? "⚠︎ " + label : label))
        }
        if let message { note.stringValue = message }
        else if recording != nil { note.stringValue = "Esc 取消 · Delete 停用这个快捷键" }
        else if !taken.isEmpty { note.stringValue = "注册失败：\(taken.joined(separator: "、"))，请换一个组合。" }
        else { note.stringValue = "点按钮后按下组合键。系统自带的快捷键（如 ⇧⌘4）需先在系统设置里关闭才能录到。" }
    }

    @objc private func begin(_ sender: NSButton) { record(sender.tag) }

    func record(_ index: Int) {
        stop()
        recording = index
        // 录入期间让常驻进程放开现有快捷键，否则按下的组合会直接触发功能。
        Hotkeys.post(Hotkeys.suspendNotice)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording != nil else { return event }
            self.take(event)
            return nil
        }
        refresh()
    }

    func take(_ event: NSEvent) {
        guard let index = recording else { return }
        let id = Hotkeys.actions[index].id
        let code = Int(event.keyCode)
        let mods = Hotkeys.carbon(event.modifierFlags)
        if code == kVK_Escape && mods == 0 { stop(); return }
        let value: Hotkey
        if (code == kVK_Delete || code == kVK_ForwardDelete) && mods == 0 { value = .off }
        else { value = Hotkey(code: code, mods: mods, key: event.characters(byApplyingModifiers: []) ?? "") }
        if let problem = Hotkeys.problem(value, for: id) { refresh(problem); return }
        Hotkeys.set(id, value)
        stop()
    }

    /// 结束录入并让常驻进程按最新配置重新注册。
    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording != nil else { return }
        recording = nil
        apply()
    }

    private func apply() {
        Hotkeys.post(Hotkeys.reloadNotice)
        refresh()
        // 常驻进程注册完会写回结果。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            if self?.recording == nil { self?.refresh() }
        }
    }

    @objc private func restoreDefaults() {
        stop()
        for action in Hotkeys.actions { Hotkeys.set(action.id, nil) }
        apply()
    }
}
