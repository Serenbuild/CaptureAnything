import AppKit
import UniformTypeIdentifiers

/// 按需启动的工作进程。常驻进程经 stdin 下发命令，空闲一会儿后自行退出并归还全部内存。
final class App: NSObject, NSApplicationDelegate {
    private var overlays = [OverlayPanel]()
    private var scrolling: Scrolling?
    private var recorder: Recorder?
    private var editors = [Editor]()
    private(set) var pins = [Pin]()
    private var library: Library?
    private var about: About?
    private var welcome: Welcome?
    private var permissionGuide: PermissionGuide?
    private(set) var textResult: TextResult?
    /// 结果窗口关掉后把焦点交还给它。
    private var textReturn: NSRunningApplication?
    /// 刚拿到屏幕权限、而本进程还缓存着旧状态。
    private var stalePermission = false
    private(set) var toast: NSPanel?
    private var starting = false
    let activity = Activity()
    /// 正在等文件写完再退出。
    private var quitting = false
    /// 退出途中停在没保存的编辑器上；处理完接着做这件事。
    private var leaving: (() -> Void)?
    private var idle: Timer?
    private var previous: NSRunningApplication?
    private var input: DispatchSourceRead?
    private var buffer = ""
    private var fromAgent = false
    /// 自检里关掉，否则空闲定时器会中途结束进程。
    var exitsWhenIdle = true
    /// 空闲多少秒后退出。停留几秒让连续截图不用重新启动。
    private let linger: TimeInterval = 8

    override init() {
        super.init()
        activity.changed = { [weak self] in self?.settle() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(installMenu), name: Language.changed, object: nil)
        let args = CommandLine.arguments
        if args.contains("--agent") {
            fromAgent = true
            listen()
            settle()
        } else {
            handle("library")
        }
    }

    // 没有菜单栏，但文本框里的 ⌘C ⌘V 等仍依赖主菜单。
    @objc private func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        main.addItem(appItem)
        let edit = NSMenuItem()
        let commands = NSMenu(title: L("编辑", "Edit"))
        for (name,key,sel) in [(L("全选", "Select All"),"a","selectAll:"),(L("复制", "Copy"),"c","copy:"),(L("粘贴", "Paste"),"v","paste:"),(L("剪切", "Cut"),"x","cut:"),(L("撤销", "Undo"),"z","undo:")] {
            commands.addItem(withTitle: name, action: NSSelectorFromString(sel), keyEquivalent: key)
        }
        edit.submenu = commands
        main.addItem(edit)
        NSApp.mainMenu = main
    }

    private func listen() {
        _ = fcntl(STDIN_FILENO, F_SETFL, fcntl(STDIN_FILENO, F_GETFL) | O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        source.setEventHandler { [weak self] in self?.drain() }
        source.resume()
        input = source
    }

    @discardableResult
    private func drain() -> Bool {
        var bytes = [UInt8](repeating: 0, count: 256)
        let count = read(STDIN_FILENO, &bytes, bytes.count)
        if count == 0 {          // 常驻进程已经退出
            input?.cancel(); input = nil
            fromAgent = false
            settle()
            return false
        }
        guard count > 0 else { return false }
        buffer += String(decoding: bytes[0..<count], as: UTF8.self)
        var handled = false
        while let end = buffer.firstIndex(of: "\n") {
            let command = String(buffer[..<end])
            buffer.removeSubrange(...end)
            handle(command)
            handled = true
        }
        return handled
    }

    var active: Bool {
        starting || activity.running > 0 || !overlays.isEmpty || scrolling != nil || recorder != nil ||
        !editors.isEmpty || !pins.isEmpty || library != nil || about != nil ||
        welcome != nil || permissionGuide != nil || textResult != nil
    }

    private func settle() {
        idle?.invalidate()
        idle = nil
        if quitting {
            if recorder == nil && activity.saving == 0 { quitNow() }
            return
        }
        guard exitsWhenIdle, !active else { return }
        idle = Timer.scheduledTimer(withTimeInterval: fromAgent ? linger : 2.2, repeats: false) { [weak self] _ in
            guard let self, !self.active else { return }
            // 退出前再读一次管道，避免丢掉刚按下的快捷键。
            if self.fromAgent && self.drain() { return }
            App.leave()
        }
    }

    func handle(_ command: String) {
        defer { settle() }
        if command == "quit" { App.leave(); return }
        switch command {
        case "library": showLibrary(); return
        case "about": showAbout(); return
        case "welcome": showWelcome(); return
        case "settings": showLibrary(); library?.showSettings(); return
        case "autoupdate": checkQuietly(); return
        default: break
        }
        guard command == "capture" else { return }
        if welcome?.summon() == true { return }   // 正在引导里练习
        if scrolling != nil { notify(L("请先完成或取消滚动截屏", "Finish or cancel the scrolling capture first")); return }
        start()
    }

    // MARK: 框选

    private func start() {
        guard !starting, overlays.isEmpty else { return }
        starting = true
        if CGPreflightScreenCaptureAccess() || stalePermission { capture(); return }
        Permission.screen.probe { [weak self] granted in
            guard let self else { return }
            if granted {
                self.stalePermission = true
                self.capture()
                return
            }
            self.starting = false
            // 第一次用时回到引导的授权页，之后直接给拖动授权的面板。
            if !Welcome.done { self.showWelcome(at: Welcome.permissionPage) }
            else { self.requestPermission(.screen) }
            self.settle()
        }
    }

    private func capture() {
        let front = NSWorkspace.shared.frontmostApplication
        previous = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        // 自己的提示条和录屏控件不能进画面；贴图保留。
        var hidden = recorder?.windowNumbers ?? []
        if let toast { hidden.append(toast.windowNumber) }
        toast?.orderOut(nil)
        let screens = NSScreen.screens
        // 窗口列表要和冻结画面在同一时刻取。
        let windows = screens.map { Detect.windows(on: CGDisplayBounds($0.displayID)) }
        Task { @MainActor in
            defer { self.starting = false; self.settle() }
            do {
                let content = try await Source.content()
                var shots = [(NSScreen, [Target], CGImage, CGFloat)]()
                for (screen, targets) in zip(screens, windows) {
                    let source = try await Source.make(screen, excluding: hidden, content: content)
                    shots.append((screen, targets, try await source.capture(), source.scale))
                }
                self.present(shots)
            } catch {
                if self.stalePermission {
                    // 授权刚生效，换一个新进程就好。
                    self.notify(L("授权已生效，请再按一次快捷键", "Permission granted. Press the shortcut again."))
                    DispatchQueue.main.asyncAfter(deadline: .now()+1.9) { App.leave() }
                } else { self.notify(error.localizedDescription) }
            }
        }
    }

    private func present(_ shots: [(NSScreen, [Target], CGImage, CGFloat)]) {
        let mouse = NSEvent.mouseLocation
        for (screen, windows, image, scale) in shots {
            let panel = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient]
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.acceptsMouseMovedEvents = true
            panel.animationBehavior = .none
            panel.setFrame(screen.frame, display: false)
            let view = OverlayView(size: screen.frame.size, image: image, scale: scale,
                                   windows: windows, origin: CGDisplayBounds(screen.displayID).origin)
            view.claimed = { [weak self, weak panel] in
                // 选区定在一块屏幕上后，其他屏幕的遮罩撤掉。
                guard let self, let panel else { return }
                for other in self.overlays where other !== panel { other.orderOut(nil) }
                self.overlays = [panel]
                panel.makeKey()
            }
            view.done = { [weak self, weak view] outcome in
                guard let self, let view else { return }
                self.finish(outcome, name: view.sourceName, screen: screen, area: view.selection)
            }
            panel.contentView = view
            overlays.append(panel)
            panel.orderFrontRegardless()
            if screen.frame.contains(mouse) {
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKey()
                panel.makeFirstResponder(view)
                view.track(CGPoint(x: mouse.x - screen.frame.minX, y: screen.frame.maxY - mouse.y))
                NSCursor.crosshair.set()
            }
        }
    }

    private func closeOverlays() {
        for panel in overlays { panel.orderOut(nil) }
        overlays.removeAll()
    }

    func finish(_ outcome: Outcome?, name: String, screen: NSScreen, area: CGRect?) {
        closeOverlays()
        defer { settle() }
        // 另存为要弹文件面板、取字可能要弹结果窗口，这两种先不交还焦点。
        switch outcome {
        case .save?: break
        case .ocr? where Prefs.textWindow: break
        default: restoreFocus()
        }
        guard let outcome else { return }
        switch outcome {
        case .copy(let image): deliver(image, app: name)
        // 另存为和贴图同样先复制并存入截图库，取消保存面板也不会丢图。
        case .save(let image):
            deliver(image, app: name)
            saveAs(image, app: name) { [weak self] in self?.restoreFocus() }
        case .pin(let image):
            deliver(image, app: name)
            guard let area else { return }
            pin(image, CGRect(x: screen.frame.minX+area.minX, y: screen.frame.maxY-area.maxY,
                              width: area.width, height: area.height))
        case .ocr(let image): readText(image)
        case .scroll(let area): startScrolling(screen, area, app: name)
        case .record(let area): startRecording(screen, area, app: name)
        }
    }

    private func restoreFocus() {
        guard let previous, !previous.isTerminated else { return }
        NSApp.yieldActivation(to: previous)
        previous.activate(options: [])
    }

    // MARK: 结果处理

    /// 复制到剪贴板并按设置存进截图库，不弹任何窗口。
    func deliver(_ image: CGImage, app: String, tag: String = "", then: (() -> Void)? = nil) {
        let end = activity.begin(saving: true), ticket = CopyTicket()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () -> Data in try png(image) }
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    let valid = ticket.valid, copied = valid && copyLocal(data, type: .png)
                    if copied { then?() }
                    var stored = false
                    if Prefs.autoSave {
                        do { try Store.save(data, app: app, tag: tag); stored = true; self.library?.reload() }
                        catch {
                            if copied { self.notify(L("已复制，但存入截图库失败：\(error.localizedDescription)", "Copied, but not saved to the library: \(error.localizedDescription)")) }
                        }
                    }
                    if !copied {
                        // 剪贴板和截图库里都没有的话，在编辑器里打开，不能让图就这么没了。
                        if !stored, let screen = NSScreen.main { self.open(image, app: app, screen: screen) }
                        let reason = valid ? L("无法写入剪贴板", "Couldn't write to the clipboard")
                            : L("剪贴板里已有更新的内容，没有覆盖", "Kept the newer clipboard contents")
                        self.notify(reason + (stored ? L(" · 图片在截图库里", " · The image is in the library")
                                              : L(" · 图片已在编辑器里打开", " · The image is open in the editor")))
                    }
                case .failure(let error): self.notify(error.localizedDescription)
                }
                end()
            }
        }
    }

    /// 只存进截图库，不动剪贴板。没开自动保存或没存成时 stored 为 false。
    private func archive(_ image: CGImage, app: String, tag: String, then: @escaping (_ stored: Bool) -> Void) {
        guard Prefs.autoSave else { then(false); return }
        let end = activity.begin(saving: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Store.save(png(image), app: app, tag: tag) }
            DispatchQueue.main.async {
                switch result {
                case .success: self.library?.reload(); then(true)
                case .failure(let error):
                    self.notify(L("存入截图库失败：\(error.localizedDescription)", "Couldn't save to the library: \(error.localizedDescription)"))
                    then(false)
                }
                end()
            }
        }
    }

    func readText(_ image: CGImage) {
        let end = activity.begin()
        let ticket = Prefs.textWindow ? nil : CopyTicket()
        recognize(image) { result in
            switch result {
            case .success(let text):
                // 提示条谁都看得见，投屏和录屏时也在，所以只报字数，不带原文。
                if ticket?.valid == true {
                    self.notify(copyText(text) ? L("已复制 \(text.count) 字", "Copied \(text.count) characters") : L("复制失败", "Copy failed"))
                } else {
                    self.showText(text)
                    if ticket != nil { self.notify(L("剪贴板里已有更新的内容，没有覆盖", "Kept the newer clipboard contents")) }
                }
            case .failure(let error):
                self.notify(error.localizedDescription)
                if ticket == nil && self.textResult == nil { self.restoreFocus() }
            }
            end()
        }
    }

    private func showText(_ text: String) {
        if textResult == nil {
            let window = TextResult()
            textReturn = previous
            window.copied = { [weak self] count in self?.notify(L("已复制 \(count) 字", "Copied \(count) characters")) }
            window.closed = { [weak self] in
                guard let self else { return }
                self.textResult = nil
                if let app = self.textReturn, !app.isTerminated {
                    NSApp.yieldActivation(to: app)
                    app.activate(options: [])
                }
                self.settle()
            }
            textResult = window
        } else if let previous { textReturn = previous }
        textResult?.show(text)
        settle()
    }

    private func saveAs(_ image: CGImage, app: String, then: (() -> Void)? = nil) {
        let end = activity.begin()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = [format.string(from: Date()), app].filter { !$0.isEmpty }.joined(separator: " ") + ".png"
        panel.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            if response == .OK, let url = panel.url {
                do { try png(image).write(to: url, options: .atomic) }
                catch { self.notify(error.localizedDescription) }
            }
            then?()
            end()
        }
    }

    /// 来自长图编辑器和截图库的贴图：放在当前屏幕中间，过大的先缩到能看全。
    func pinCentered(_ image: CGImage) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main else { return }
        let natural = CGSize(width: CGFloat(image.width)/screen.backingScaleFactor,
                             height: CGFloat(image.height)/screen.backingScaleFactor)
        let visible = screen.visibleFrame
        let fit = min(1, visible.width*0.8/natural.width, visible.height*0.8/natural.height)
        let size = CGSize(width: natural.width*fit, height: natural.height*fit)
        let step = CGFloat(pins.count % 8) * 24   // 多张错开，不完全重叠
        pin(image, CGRect(x: visible.midX - size.width/2 + step, y: visible.midY - size.height/2 - step,
                          width: size.width, height: size.height), natural: natural)
        settle()
    }

    private func pin(_ image: CGImage, _ frame: CGRect, natural: CGSize? = nil) {
        let pin = Pin(image: image, frame: frame, natural: natural)
        pin.closed = { [weak self] closed in
            self?.pins.removeAll { $0 === closed }
            self?.settle()
        }
        pin.closeAll = { [weak self] in
            for p in self?.pins ?? [] { p.close() }
        }
        pin.copy = { [weak self] image in
            if let data = try? png(image), copyLocal(data, type: .png) { self?.notify(L("图片已复制", "Image copied")) }
        }
        pin.read = { [weak self] in self?.readText($0) }
        pin.save = { [weak self] in self?.saveAs($0, app: "") }
        pins.append(pin)
    }

    private func startScrolling(_ screen: NSScreen, _ area: CGRect, app: String) {
        let session = Scrolling(screen: screen, area: area)
        session.needsPermission = { [weak self] in self?.requestPermission(.accessibility) }
        session.done = { [weak self] result, edit in
            guard let self else { return }
            self.scrolling = nil
            switch result {
            case .success(let final):
                if edit {
                    // 滚出来的长图没法重来一次：先存一份原图，再打开编辑器。
                    let editor = self.open(final, app: app, screen: screen)
                    self.archive(final, app: app, tag: L("长图", "Scrolling")) { [weak editor] in editor?.stored = $0 }
                }
                else {
                    // 几万像素的长图要压缩几秒，复制好了再说「已复制」。
                    if max(final.width, final.height) > 15000 { self.notify(L("正在生成长图…", "Creating the long image…")) }
                    self.deliver(final, app: app, tag: L("长图", "Scrolling")) { [weak self] in
                        self?.notify(L("长图已复制 · \(final.width) × \(final.height)", "Long image copied · \(final.width) × \(final.height)"))
                    }
                }
            case .failure(let error): self.notify(error.localizedDescription)
            case .none: break
            }
            self.settle()
        }
        scrolling = session
        session.start()
    }

    private func startRecording(_ screen: NSScreen, _ area: CGRect, app: String) {
        if recorder != nil { notify(L("已经在录制中", "Already recording")); return }
        do {
            let url = try Store.destination(app: app, tag: L("录屏", "Recording"), ext: "mp4")
            let session = Recorder(screen: screen, area: area, url: url, audio: Prefs.systemAudio)
            session.done = { [weak self, weak session] result in
                guard let self else { return }
                let cut = session?.interrupted == true, valid = session?.ticket?.valid != false
                self.recorder = nil
                switch result {
                case .success(let file):
                    if valid && copyFiles([file]) {
                        self.notify(cut ? L("录屏中途出错，已保留并复制前面的部分", "Recording was cut short. The first part is saved and copied.")
                                    : L("录屏已保存并复制，可直接粘贴发送", "Recording saved and copied, ready to paste"))
                    } else {
                        let reason = valid ? L("无法写入剪贴板", "Couldn't write to the clipboard")
                            : L("剪贴板里已有更新的内容，没有覆盖", "Kept the newer clipboard contents")
                        self.notify((cut ? L("录屏中途出错，前面的部分已存入截图库", "Recording was cut short. The first part is in the library")
                                     : L("录屏已存入截图库", "Recording saved to the library")) + " · " + reason)
                    }
                    self.library?.reload()
                case .failure(let error): self.notify(error.localizedDescription)
                }
                self.settle()
            }
            recorder = session
            session.start()
        } catch { notify(error.localizedDescription) }
    }

    // MARK: 窗口

    @discardableResult
    func open(_ image: CGImage, app: String, screen: NSScreen, stored: Bool = false) -> Editor {
        let controller = Editor(image, scale: screen.backingScaleFactor, screen: screen)
        controller.stored = stored
        controller.done = { [weak self, weak controller] message in
            guard let self else { return }
            self.editors.removeAll { $0 === controller }
            if let message { self.notify(message) }
            self.settle()
            if let next = self.leaving { self.leaving = nil; next() }
        }
        controller.stayed = { [weak self] in self?.leaving = nil }
        controller.pin = { [weak self] in self?.pinCentered($0) }
        controller.output = { [weak self] data in
            guard Prefs.autoSave else { return }
            do { try Store.save(data, app: app, tag: L("编辑", "Edit")); self?.library?.reload() }
            catch { self?.notify(L("存入截图库失败：\(error.localizedDescription)", "Couldn't save to the library: \(error.localizedDescription)")) }
        }
        editors.append(controller)
        controller.show()
        settle()
        return controller
    }

    private func showLibrary() {
        if library == nil {
            let window = Library()
            window.closed = { [weak self] in
                self?.library = nil
                self?.windowsChanged()
            }
            window.settings.about = { [weak self] in self?.showAbout() }
            window.settings.guide = { [weak self] in self?.showWelcome(at: 0) }
            window.settings.permission = { [weak self] in self?.requestPermission($0) }
            window.settings.quit = { [weak self] in self?.quitAll() }
            window.edit = { [weak self, weak window] url in
                guard let image = Store.load(url), let screen = window?.window.screen ?? NSScreen.main else {
                    self?.notify(L("无法打开这个文件", "Couldn't open this file"))
                    return
                }
                self?.open(image, app: "", screen: screen, stored: true)
            }
            window.notify = { [weak self] in self?.notify($0) }
            window.begin = { [activity] in activity.begin(saving: true) }
            window.pin = { [weak self] url in
                if let image = Store.load(url) { self?.pinCentered(image) }
                else { self?.notify(L("无法打开这个文件", "Couldn't open this file")) }
            }
            library = window
        }
        windowsChanged()
        library?.show()
    }

    private func showWelcome(at page: Int? = nil) {
        if welcome == nil {
            let guide = Welcome(startAt: page)
            guide.closed = { [weak self] in
                self?.welcome = nil
                self?.permissionGuide?.finish(false)
                self?.windowsChanged()
            }
            guide.authorize = { [weak self] in self?.requestPermission(.screen) }
            welcome = guide
            if !guide.granted {
                Permission.screen.probe { [weak guide] granted in if granted { guide?.permissionGranted() } }
            }
        } else if let page, welcome?.page != Welcome.lastPage { welcome?.go(page) }   // 最后一页也能授权，不用退回去
        windowsChanged()
        welcome?.show()
    }

    func requestPermission(_ permission: Permission) {
        permissionGuide?.finish(false)
        let guide = PermissionGuide(permission)
        guide.closed = { [weak self] granted in
            guard let self else { return }
            self.permissionGuide = nil
            if permission == .accessibility { self.scrolling?.resume(granted: granted) }
            if granted {
                if permission == .screen { self.stalePermission = !permission.grantedHere }
                self.notify(L("\(permission.title)权限已开启", "\(permission.title) allowed"))
                self.welcome?.permissionGranted()
                self.welcome?.show()
            }
            self.settle()
        }
        permissionGuide = guide
        guide.show()
        settle()
    }

    /// 有正常窗口时出现在 Dock 和 ⌘Tab 里，全关掉后消失。
    private func windowsChanged() {
        NSApp.setActivationPolicy(library != nil || about != nil || welcome != nil
                                  ? .regular : .accessory)
        settle()
    }

    /// relaunch 是更新后要重新打开的应用。
    private func quitAll(relaunch: URL? = nil) {
        guard editorsSettled(then: { [weak self] in self?.quitAll(relaunch: relaunch) }) else { return }
        let agent = fromAgent ? getppid() : nil
        if let relaunch { Updater.relaunch(relaunch, after: agent) }
        if let agent { kill(agent, SIGTERM) }
        App.leave()
    }

    /// 退出一律走这里。等文件写完时，terminate 会在原地跑一个内层循环；如果它是从主队列的
    /// 回调里调用的（管道命令、Task 都是），排在主队列里的收尾工作就永远轮不到，进程会卡住。
    private static func leave() {
        RunLoop.main.perform(inModes: [.common]) { NSApp.terminate(nil) }
    }

    /// 退出前先问没保存的编辑器。返回 false 表示要等用户决定，之后再执行 resume。
    private func editorsSettled(then resume: @escaping () -> Void) -> Bool {
        guard let editor = editors.first(where: \.unsaved) else { return true }
        leaving = resume
        editor.show()
        if editor.window.attachedSheet == nil { editor.window.performClose(nil) }
        return false
    }

    private func showAbout() {
        if about == nil {
            let window = About()
            window.closed = { [weak self] in
                self?.about = nil
                self?.windowsChanged()
            }
            window.installed = { [weak self] in self?.quitAll(relaunch: $0) }
            window.begin = { [activity] in activity.begin(saving: true) }
            window.notify = { [weak self] in self?.notify($0) }
            about = window
            // 从「更新到 x」点进来时直接给出安装按钮。
            if let found = UserDefaults.standard.string(forKey: CA_KEY_AVAILABLE_VERSION),
               Updater.newer(found, than: Updater.current) { window.check() }
        }
        windowsChanged()
        about?.show()
    }

    /// 每日自动检查：只记下版本号让菜单显示一行，不打断用户。
    private func checkQuietly() {
        let end = activity.begin()
        Task { @MainActor in
            defer { end() }
            do {
                let release = try await Updater.check()
                UserDefaults.standard.set(Date(), forKey: CA_KEY_LAST_CHECK)
                guard let release else { return }
                UserDefaults.standard.set(release.version, forKey: CA_KEY_AVAILABLE_VERSION)
                Hotkeys.post(Updater.availableNotice)
            } catch {}   // 没连上网时不记时间，常驻进程下次轮到时会再试
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        handle("library")
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard editorsSettled(then: { App.leave() }) else { return .terminateCancel }
        guard recorder != nil || activity.saving > 0 else { return .terminateNow }
        // 等录屏、截图、GIF 写完再走；半分钟还没完就不再拖住关机。
        quitting = true
        recorder?.finish()
        DispatchQueue.main.asyncAfter(deadline: .now()+30) { [weak self] in self?.quitNow() }
        return .terminateLater
    }
    private func quitNow() {
        guard quitting else { return }
        quitting = false
        NSApp.reply(toApplicationShouldTerminate: true)
    }

    // MARK: 提示

    func notify(_ message: String) {
        toast?.orderOut(nil)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let label = NSTextField(labelWithString: message)
        label.textColor = .white
        label.font = .systemFont(ofSize: 13,weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.sizeToFit()
        let w = min(screen.visibleFrame.width-40,max(146,label.frame.width+32))
        let rect = CGRect(x: screen.frame.midX-w/2,y: screen.visibleFrame.maxY-70,width: w,height: 36)
        let panel = NSPanel(contentRect: rect,styleMask: [.borderless,.nonactivatingPanel],backing: .buffered,defer: false)
        panel.isReleasedWhenClosed = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 10
        panel.contentView?.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.94).cgColor
        label.alignment = .center
        label.frame = CGRect(x: 12, y: 9, width: w-24, height: 18)
        panel.contentView?.addSubview(label)
        panel.orderFrontRegardless()
        toast = panel
        DispatchQueue.main.asyncAfter(deadline: .now()+1.8) { [weak self, weak panel] in
            panel?.orderOut(nil)
            if self?.toast === panel { self?.toast = nil }
        }
    }
}
