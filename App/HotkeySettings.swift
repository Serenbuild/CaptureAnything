import AppKit
import Carbon.HIToolbox

/// 快捷键录入：设置页点某一行后，下一次按键成为它的新组合。
final class HotkeyRecorder: NSObject {
    private(set) var recording: Int?
    /// 校验失败或提示文字；nil 时设置页显示默认说明。
    private(set) var message: String?
    private var monitor: Any?
    var changed: (() -> Void)?

    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    func record(_ index: Int) {
        stop()
        recording = index
        message = L("Esc 取消 · Delete 停用这个快捷键", "Esc cancels · Delete turns this shortcut off")
        // 录入期间让常驻进程放开现有快捷键，否则按下的组合会直接触发功能。
        Hotkeys.post(Hotkeys.suspendNotice)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording != nil else { return event }
            self.take(event)
            return nil
        }
        changed?()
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
        if let problem = Hotkeys.problem(value, for: id) { message = problem; changed?(); return }
        Hotkeys.set(id, value)
        stop()
    }

    /// 结束录入并让常驻进程按最新配置重新注册。
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording != nil else { return }
        recording = nil
        apply()
    }

    func restoreDefaults() {
        stop()
        for action in Hotkeys.actions { Hotkeys.set(action.id, nil) }
        apply()
    }

    private func apply() {
        message = nil
        Hotkeys.post(Hotkeys.reloadNotice)
        changed?()
        // 常驻进程注册完会写回结果。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.changed?() }
    }
}
