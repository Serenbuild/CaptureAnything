import AppKit
import Carbon.HIToolbox

let signature: OSType = 0x43415041
private func hotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?, _ context: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var key = EventHotKeyID(signature: 0, id: 0)
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
    guard status == noErr, key.signature == signature, let mode = Mode(rawValue: key.id) else {
        return OSStatus(eventNotHandledErr)
    }
    DispatchQueue.main.async { app.start(mode) }
    return noErr
}

final class App: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    var overlay: KeyWindow?
    var editor: Editor?
    var scrolling: Scrolling?
    var toast: NSPanel?
    var previous: NSRunningApplication?
    var busy = false
    var hotKeys = [EventHotKeyRef]()
    var handler: EventHandlerRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let commands = NSMenu()
        commands.addItem(withTitle: "退出 CaptureAnything", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = commands
        main.addItem(appItem)
        let edit = NSMenuItem()
        let editCommands = NSMenu(title: "编辑")
        for (name,key,sel) in [("全选","a","selectAll:"),("复制","c","copy:"),("粘贴","v","paste:"),("剪切","x","cut:"),("撤销","z","undo:")] {
            editCommands.addItem(withTitle: name, action: NSSelectorFromString(sel), keyEquivalent: key)
        }
        edit.submenu = editCommands
        main.addItem(edit)
        NSApp.mainMenu = main
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "CaptureAnything")
        item.button?.toolTip = "CaptureAnything"
        let menu = NSMenu()
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &event, nil, &handler)
        for (mode,code) in [(Mode.edit,kVK_ANSI_A),(.quick,kVK_ANSI_O),(.scroll,kVK_ANSI_L)] {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: signature,id: mode.rawValue)
            let status = RegisterEventHotKey(UInt32(code), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &ref)
            let ok = installed == noErr && status == noErr
            if let ref { hotKeys.append(ref) }
            let title = mode.title + "       " + (ok ? "⌥⌘" + mode.key : "快捷键冲突")
            let entry = menu.addItem(withTitle: title, action: #selector(clicked(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = Int(mode.rawValue)
        }
        menu.addItem(.separator())
        let access = menu.addItem(withTitle: "屏幕录制权限…", action: #selector(privacy), keyEquivalent: "")
        access.target = self
        menu.addItem(withTitle: "退出 CaptureAnything",action: #selector(NSApplication.terminate(_:)),keyEquivalent: "q")
        item.menu = menu
    }
    @objc func clicked(_ sender: NSMenuItem) {
        guard let mode = Mode(rawValue: UInt32(sender.tag)) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now()+0.18) { self.start(mode) }
    }
    @objc func privacy() {
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
    func start(_ mode: Mode) {
        if let scrolling {
            if mode == .scroll { scrolling.finish() }
            else { notify("请先完成或取消滚动截屏") }
            return
        }
        if let editor { editor.show(); return }
        guard !busy, overlay == nil, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            let dialog = NSAlert()
            dialog.messageText = "需要屏幕录制权限"
            dialog.informativeText = "请允许 CaptureAnything 读取屏幕，授权后退出并重新打开。截图与识别都在本机完成。"
            dialog.addButton(withTitle: "打开系统设置")
            dialog.addButton(withTitle: "稍后")
            NSApp.activate(ignoringOtherApps: true)
            if dialog.runModal() == .alertFirstButtonReturn { privacy() }
            return
        }
        previous = NSWorkspace.shared.frontmostApplication
        busy = true
        toast?.orderOut(nil)
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let source = try await Source.make(screen)
                let image = try await source.capture()
                self.select(screen, source, image, mode)
            } catch { self.notify(error.localizedDescription) }
        }
    }
    func select(_ screen: NSScreen, _ source: Source, _ image: CGImage, _ mode: Mode) {
        let panel = KeyWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient]
        panel.hasShadow = false
        panel.setFrame(screen.frame, display: false)
        let selection = Selection(frame: CGRect(origin: .zero, size: screen.frame.size), image: image, mode: mode, scale: source.scale)
        panel.contentView = selection
        selection.done = { [weak self] area in
            guard let self else { return }
            self.overlay?.orderOut(nil)
            self.overlay = nil
            guard let area else { self.restore(); return }
            do {
                let pixels = area.applying(CGAffineTransform(scaleX: source.scale,y: source.scale))
                guard let crop = image.cropping(to: pixels) else { throw CaptureError.bitmap }
                // Detach the crop so the editor doesn't keep a full display buffer alive.
                let frame = try flattened(crop)
                switch mode {
                case .edit: self.edit(frame,screen)
                case .quick:
                    self.restore()
                    self.busy = true
                    self.notify("正在本机识别…")
                    recognize(frame) { result in
                        self.busy = false
                        switch result {
                        case .success(let text): self.notify(copyText(text) ? "已复制 \(text.count) 个字符" : "复制失败")
                        case .failure(let error): self.notify(error.localizedDescription)
                        }
                    }
                case .scroll:
                    let session = try Scrolling(screen: screen,source: source,area: area,image: frame)
                    session.done = { result in
                        self.scrolling = nil
                        switch result {
                        case .success(let final): self.edit(final,screen)
                        case .failure(let error): self.restore(); self.notify(error.localizedDescription)
                        case .none: self.restore()
                        }
                    }
                    self.scrolling = session
                    self.restore()
                    session.start()
                }
            } catch { self.restore(); self.notify(error.localizedDescription) }
        }
        overlay = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(selection)
    }
    func edit(_ frame: CGImage, _ screen: NSScreen) {
        let controller = Editor(frame,scale: screen.backingScaleFactor,screen: screen)
        controller.done = { [weak self] message in
            self?.editor = nil
            self?.restore()
            if let message { self?.notify(message) }
        }
        editor = controller
        controller.show()
    }
    func restore() {
        if let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate(options: [])
        }
    }
    func notify(_ message: String) {
        toast?.orderOut(nil)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let label = NSTextField(labelWithString: message)
        label.textColor = .white
        label.font = .systemFont(ofSize: 14,weight: .medium)
        label.sizeToFit()
        let w = min(screen.visibleFrame.width-40,max(146,label.frame.width+32))
        let rect = CGRect(x: screen.frame.midX-w/2,y: screen.visibleFrame.maxY-96,width: w,height: 42)
        let panel = NSPanel(contentRect: rect,styleMask: [.borderless,.nonactivatingPanel],backing: .buffered,defer: false)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 12
        panel.contentView?.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.94).cgColor
        label.alignment = .center
        label.frame = rect.offsetBy(dx: -rect.minX,dy: -rect.minY).insetBy(dx: 12,dy: 12)
        panel.contentView?.addSubview(label)
        panel.orderFrontRegardless()
        toast = panel
        DispatchQueue.main.asyncAfter(deadline: .now()+2) { [weak panel] in
            panel?.orderOut(nil)
            if self.toast === panel { self.toast = nil }
        }
    }
}

let application = NSApplication.shared
if CommandLine.arguments.contains("--self-test") {
    do { try selfTest(); try checkEditor(); exit(0) } catch { print(error); exit(1) }
}
let app = App()
application.setActivationPolicy(.accessory)
application.delegate = app
if CommandLine.arguments.contains("--measure-idle") { sampleIdleMemory() }
application.run()
