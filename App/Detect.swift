import AppKit
import ApplicationServices

/// 鼠标悬停时预框选的目标。rect 用所在屏幕的左上角坐标（点）。
struct Target {
    var rect: CGRect
    var name: String
    var pid: pid_t
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
}

enum Detect {
    /// 截屏瞬间的窗口列表，前后顺序与屏幕一致。只读位置和应用名，不需要额外权限。
    static func windows(on display: CGRect) -> [Target] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return targets(list, display: display)
    }

    static func targets(_ list: [[String: Any]], display: CGRect) -> [Target] {
        list.compactMap { info in
            guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int else { return nil }
            let owner = info[kCGWindowOwnerName as String] as? String ?? ""
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1
            let visible = bounds.intersection(display)
            // Dock 和一些系统浮层是铺满全屏的透明窗口，会挡住下面的真实窗口。
            guard alpha > 0.05, layer >= 0, layer < 1000, owner != "Dock",
                  !visible.isNull, visible.width >= 24, visible.height >= 18,
                  !(layer > 0 && visible.width * visible.height > display.width * display.height * 0.9)
            else { return nil }
            return Target(rect: visible.offsetBy(dx: -display.minX, dy: -display.minY), name: owner, pid: pid)
        }
    }

    static var elementsAllowed: Bool { AXIsProcessTrusted() }

    static func requestElements() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    /// 从指针下最深的界面元素一路向上到窗口，返回全局坐标矩形（由小到大）。
    /// 需要「辅助功能」权限；没有权限时返回空数组，退回窗口级识别。
    static func elements(pid: pid_t, at point: CGPoint) -> [CGRect] {
        guard elementsAllowed, pid != ProcessInfo.processInfo.processIdentifier else { return [] }
        // 超时要设在系统级元素上才对每个元素生效；只设在应用元素上，逐级往上问时仍是默认的几秒。
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.08)
        // 遮罩盖着全屏，对方应用再慢也不能一直等。
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        let application = AXUIElementCreateApplication(pid)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(application, Float(point.x), Float(point.y), &found) == .success,
              var element = found else { return [] }
        var chain = [CGRect]()
        for _ in 0..<24 where ProcessInfo.processInfo.systemUptime < deadline {
            if let rect = frame(element), rect.width >= 16, rect.height >= 12, rect.contains(point),
               chain.last.map({ abs($0.width - rect.width) + abs($0.height - rect.height) > 6 }) ?? true {
                chain.append(rect)
            }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
                  let next = parent, CFGetTypeID(next) == AXUIElementGetTypeID() else { break }
            element = next as! AXUIElement
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            if role as? String == kAXApplicationRole { break }
        }
        return chain
    }

    private static func frame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let p = position, let s = size else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &extent)
        return CGRect(origin: origin, size: extent)
    }
}
