import AppKit
import Carbon.HIToolbox

/// 一个全局快捷键。mods 是 Carbon 修饰键位，key 是不带修饰键时打出的字符。
struct Hotkey: Equatable {
    var code: Int
    var mods: Int
    var key: String
    static let off = Hotkey(code: -1, mods: 0, key: "")
}

/// 快捷键配置存在应用的偏好设置里，常驻进程读取同一份。
/// 全局快捷键只有前 globalCount 项，顺序要和 Agent/agent.m 里的表一致；
/// 之后的项只在截图框选界面里生效，不注册到系统。
enum Hotkeys {
    static var actions: [(id: String, title: String, code: Int, key: String)] {
        [("capture", L("截图", "Capture"), Int(CA_CAPTURE_CODE), CA_CAPTURE_LETTER),
         ("library", L("打开截图库", "Open Library"), Int(CA_LIBRARY_CODE), CA_LIBRARY_LETTER),
         ("ocr", L("取字（仅框选时）", "Read text (while framing)"), kVK_ANSI_O, "o")]
    }
    static let globalCount = 2

    /// 这次按键是否就是某项配置的组合。
    static func matches(_ id: String, _ event: NSEvent) -> Bool {
        let key = get(id)
        return key.code == Int(event.keyCode) && key.mods == carbon(event.modifierFlags)
    }
    static let reloadNotice = Notification.Name(CA_NOTE_RELOAD)
    static let suspendNotice = Notification.Name(CA_NOTE_SUSPEND)
    static var store = UserDefaults.standard

    static func post(_ name: Notification.Name) {
        DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil,
                                                                     deliverImmediately: true)
    }

    static func fallback(_ id: String) -> Hotkey {
        guard let action = actions.first(where: { $0.id == id }) else { return .off }
        return Hotkey(code: action.code, mods: cmdKey | optionKey, key: action.key)
    }

    static func get(_ id: String) -> Hotkey {
        guard let saved = store.dictionary(forKey: CA_KEY_HOTKEY_PREFIX + id),
              let code = saved["code"] as? Int, let mods = saved["mods"] as? Int,
              let key = saved["key"] as? String else { return fallback(id) }
        return Hotkey(code: code, mods: mods, key: key)
    }

    /// nil 表示恢复默认。
    static func set(_ id: String, _ value: Hotkey?) {
        if let value {
            store.set(["code": value.code, "mods": value.mods, "key": value.key], forKey: CA_KEY_HOTKEY_PREFIX + id)
        } else { store.removeObject(forKey: CA_KEY_HOTKEY_PREFIX + id) }
    }

    static func carbon(_ flags: NSEvent.ModifierFlags) -> Int {
        var mods = 0
        if flags.contains(.command) { mods |= cmdKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.control) { mods |= controlKey }
        if flags.contains(.shift) { mods |= shiftKey }
        return mods
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
    ]
    private static var namedKeys: [Int: String] {
        [kVK_Space: L("空格", "Space"), kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→",
         kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟"]
    }

    static func label(_ hotkey: Hotkey) -> String {
        guard hotkey.code >= 0 else { return "" }
        var text = ""
        if hotkey.mods & controlKey != 0 { text += "⌃" }
        if hotkey.mods & optionKey != 0 { text += "⌥" }
        if hotkey.mods & shiftKey != 0 { text += "⇧" }
        if hotkey.mods & cmdKey != 0 { text += "⌘" }
        return text + (functionKeys[hotkey.code] ?? namedKeys[hotkey.code] ?? hotkey.key.uppercased())
    }
    static func label(for id: String) -> String { label(get(id)) }

    /// 这个组合为什么不能用；nil 表示可以。
    static func problem(_ hotkey: Hotkey, for id: String) -> String? {
        if hotkey.code < 0 { return nil }
        let isFunction = functionKeys[hotkey.code] != nil
        if !isFunction && hotkey.mods & (cmdKey | optionKey | controlKey) == 0 {
            return L("请至少带上 ⌘、⌥ 或 ⌃（F1–F20 可以单独使用）", "Include ⌘, ⌥ or ⌃ (F1–F20 work on their own)")
        }
        // 全局占用这些会让所有应用里的常用操作失效。
        let common = [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z, kVK_ANSI_S, kVK_ANSI_Q,
                      kVK_ANSI_W, kVK_Tab, kVK_Space]
        if hotkey.mods == cmdKey && common.contains(hotkey.code) {
            return L("\(label(hotkey)) 是系统常用快捷键，请换一个", "\(label(hotkey)) is a common system shortcut. Pick another.")
        }
        if let other = actions.first(where: {
            $0.id != id && get($0.id).code == hotkey.code && get($0.id).mods == hotkey.mods
        }) { return L("\(label(hotkey)) 已经分配给「\(other.title)」", "\(label(hotkey)) is already used by “\(other.title)”") }
        return nil
    }

    /// 常驻进程查到被占用、或注册失败的项。
    static func failed(_ id: String) -> Bool {
        guard let index = actions.firstIndex(where: { $0.id == id }) else { return false }
        return store.integer(forKey: CA_KEY_HOTKEY_FAILURES) & (1 << index) != 0
    }
}
