import AppKit
import ApplicationServices

enum Permission {
    case screen, accessibility

    var title: String { self == .screen ? L("屏幕录制", "Screen Recording") : L("辅助功能", "Accessibility") }
    var pane: String { self == .screen ? "Privacy_ScreenCapture" : "Privacy_Accessibility" }
    var service: String { self == .screen ? "ScreenCapture" : "Accessibility" }
    var probeFlag: String { self == .screen ? "--probe-screen" : "--probe-accessibility" }

    /// 本进程看到的状态。系统会按进程缓存，授权后不一定立刻变化。
    var grantedHere: Bool { self == .screen ? CGPreflightScreenCaptureAccess() : AXIsProcessTrusted() }

    /// 另起一个短命进程去问，拿到的是此刻的真实状态。
    func probe(_ done: @escaping (Bool) -> Void) {
        guard let binary = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("CaptureWorker"),
              FileManager.default.isExecutableFile(atPath: binary.path) else { done(grantedHere); return }
        let process = Process()
        process.executableURL = binary
        process.arguments = [probeFlag]
        process.terminationHandler = { finished in
            DispatchQueue.main.async { done(finished.terminationStatus == 0) }
        }
        do { try process.run() } catch { done(grantedHere) }
    }

    /// 让系统把应用自动列进对应清单（开关默认关着），作为拖动之外的备用办法。
    func register() {
        if self == .screen { _ = CGRequestScreenCaptureAccess() }
        else { Detect.requestElements() }
    }

    /// 清掉本应用的旧授权记录。换过版本后旧记录会显示已开启却不生效。
    func reset() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, Updater.identifier]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationReason == .exit && process.terminationStatus == 0
    }
}

/// 能拖进系统设置授权列表的应用图标。
final class DragIcon: NSView, NSDraggingSource {
    let app: URL
    private let icon: NSImage
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    init(app: URL, frame: CGRect) {
        self.app = app
        icon = NSWorkspace.shared.icon(forFile: app.path)
        super.init(frame: frame)
        setAccessibilityLabel(L("拖动 CaptureAnything 到授权列表", "Drag CaptureAnything into the permission list"))
    }
    required init?(coder: NSCoder) { fatalError() }

    private var iconRect: CGRect { CGRect(x: 12, y: (bounds.height-44)/2, width: 44, height: 44) }
    var writer: NSPasteboardWriting { app as NSURL }

    override func draw(_ dirtyRect: NSRect) {
        let ink = Theme.ink
        ink.tint.setFill()
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10)
        card.fill()
        ink.accent.setStroke()
        card.lineWidth = 1.5
        card.setLineDash([5, 3], count: 2, phase: 0)
        card.stroke()
        icon.draw(in: iconRect)
        ("CaptureAnything" as NSString).draw(at: CGPoint(x: 66, y: bounds.midY + 1), withAttributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: ink.text])
        (L("按住我，拖进系统设置的列表里", "Drag me into the list in System Settings") as NSString).draw(at: CGPoint(x: 66, y: bounds.midY - 18), withAttributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: ink.quiet])
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: writer)
        item.setDraggingFrame(iconRect, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .link, .generic]
    }
}

/// 打开系统设置的授权页，并在旁边悬浮一个带可拖动图标的小面板。授权成功后自动收起。
final class PermissionGuide: NSObject {
    let permission: Permission
    let panel: OverlayPanel
    let drag: DragIcon
    private let status = NSTextField(wrappingLabelWithString: "")
    private var timer: Timer?
    private var probing = false
    private var sawSettings = false
    var closed: ((Bool) -> Void)?

    init(_ permission: Permission, app: URL = Bundle.main.bundleURL) {
        self.permission = permission
        panel = OverlayPanel(contentRect: CGRect(x: 0, y: 0, width: 420, height: 170),
                             styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
                             backing: .buffered, defer: false)
        drag = DragIcon(app: app, frame: CGRect(x: 14, y: 76, width: 392, height: 60))
        super.init()
        panel.title = L("授权\(permission.title)", "Allow \(permission.title)")
        Theme.style(panel)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let root = panel.contentView!
        let hint = NSTextField(labelWithString: L("① 拖动图标到上方列表　② 打开它右侧的开关", "① Drag the icon into the list   ② Turn it on"))
        hint.font = .systemFont(ofSize: 12)
        hint.frame = CGRect(x: 16, y: 144, width: 390, height: 17)
        status.font = .systemFont(ofSize: 11)
        status.textColor = Theme.ink.quiet
        status.frame = CGRect(x: 16, y: 40, width: 390, height: 30)
        status.stringValue = L("列表里已经有 CaptureAnything 时，直接打开开关即可。系统若要求重开应用，请照做。", "Already listed? Just turn it on. Reopen the app if macOS asks.")
        let add = ThemedButton(L("自动添加到列表", "Add to the List"), target: self, action: #selector(register))
        add.frame = CGRect(x: 12, y: 8, width: 140, height: 26)
        let clear = ThemedButton(L("开关已开仍无效？清除旧记录", "Not working? Reset entry"), target: self, action: #selector(reset))
        clear.frame = CGRect(x: 196, y: 8, width: 212, height: 26)
        for v: NSView in [hint, drag, status, add, clear] { root.addSubview(v) }
        NotificationCenter.default.addObserver(self, selector: #selector(willClose),
                                               name: NSWindow.willCloseNotification, object: panel)
    }

    func show() {
        openPrivacy(permission.pane)
        place()
        panel.orderFrontRegardless()
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.tick() }
    }

    private var settingsFrame: CGRect? {
        guard let settings = NSRunningApplication.runningApplications(withBundleIdentifier:
                "com.apple.systempreferences").first else { return nil }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where info[kCGWindowOwnerPID as String] as? pid_t == settings.processIdentifier
            && info[kCGWindowLayer as String] as? Int == 0 {
            if let dict = info[kCGWindowBounds as String] as? NSDictionary,
               let bounds = CGRect(dictionaryRepresentation: dict), bounds.width > 400 { return bounds }
        }
        return nil
    }

    /// 贴在系统设置窗口下沿；屏幕放不下时压在窗口右下角。
    static func origin(below settings: CGRect, size: CGSize, screen: CGRect, primaryHeight: CGFloat) -> CGPoint {
        // 窗口列表用左上角原点，AppKit 用左下角。
        let bottom = primaryHeight - settings.maxY
        var y = bottom - size.height - 8
        if y < screen.minY + 4 { y = bottom + 12 }
        let x = min(max(settings.maxX - size.width - 20, screen.minX + 4), screen.maxX - size.width - 4)
        return CGPoint(x: x, y: max(y, screen.minY + 4))
    }

    private func place() {
        guard let main = NSScreen.screens.first else { return }
        if let settings = settingsFrame {
            sawSettings = true
            let center = CGPoint(x: settings.midX, y: main.frame.height - settings.midY)
            let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? main
            panel.setFrameOrigin(Self.origin(below: settings, size: panel.frame.size,
                                             screen: screen.visibleFrame, primaryHeight: main.frame.height))
        } else if !sawSettings {
            panel.setFrameOrigin(CGPoint(x: main.visibleFrame.midX - panel.frame.width/2,
                                         y: main.visibleFrame.minY + 40))
        }
    }

    private func tick() {
        place()
        guard !probing else { return }
        probing = true
        permission.probe { [weak self] granted in
            guard let self, self.timer != nil else { return }
            self.probing = false
            if granted { self.finish(true) }
        }
    }

    @objc private func register() {
        permission.register()
        status.stringValue = L("已请求系统把 CaptureAnything 列出来，请在列表里打开它的开关。", "Asked macOS to list CaptureAnything. Turn its switch on.")
    }
    @objc private func reset() {
        guard permission.reset() else {
            status.stringValue = L("未能清除旧授权，请在系统设置中检查。", "Reset failed. Check the permission in System Settings.")
            return
        }
        status.stringValue = L("旧记录已清除，请重新把图标拖进列表。", "Old entry cleared. Drag the icon into the list again.")
    }
    @objc private func willClose() { finish(false) }

    func finish(_ granted: Bool) {
        guard let done = closed else { return }
        closed = nil
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
        done(granted)
    }
}
