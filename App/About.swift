import AppKit

/// 关于窗口：简介、版本号、检查与安装更新。
final class About: NSObject, NSWindowDelegate {
    let window: NSWindow
    let version = NSTextField(labelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private let action = ThemedButton("", primary: true, target: nil, action: nil)
    private let intro = NSTextField(wrappingLabelWithString: "")
    private let home = NSButton()
    private var languageObserver: NSObjectProtocol?
    private let automatic = NSButton()
    private var release: Release?
    private(set) var busy = false
    var closed: (() -> Void)?
    /// 安装完成后由外层退出并重开。
    var installed: ((URL) -> Void)?
    /// 登记安装过程：窗口关了也要做完，不能停在替换到一半。
    var begin: () -> () -> Void = { {} }
    /// 窗口已经关掉时，失败原因从这里告诉用户。
    var notify: ((String) -> Void)?
    private var title: String {
        guard let release else { return L("检查更新", "Check for Updates") }
        return canInstall(release) ? L("下载并安装 \(release.version)", "Install \(release.version)")
            : L("打开 \(release.version) 下载页", "Get \(release.version)")
    }
    private func canInstall(_ release: Release) -> Bool {
        Updater.installable(release) && Updater.replaceable(Bundle.main.bundleURL)
    }

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 400),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        Theme.style(window)
        let root = window.contentView!

        let icon = NSImageView(frame: NSRect(x: 172, y: 306, width: 76, height: 76))
        icon.image = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
        let name = NSTextField(labelWithString: "CaptureAnything")
        name.font = .systemFont(ofSize: 20, weight: .semibold)
        name.alignment = .center
        name.frame = NSRect(x: 20, y: 274, width: 380, height: 26)
        version.textColor = Theme.ink.quiet
        version.alignment = .center
        version.isSelectable = true
        version.frame = NSRect(x: 20, y: 250, width: 380, height: 18)
        intro.alignment = .center
        intro.frame = NSRect(x: 32, y: 180, width: 356, height: 56)

        automatic.setButtonType(.switch)
        automatic.state = Updater.automatic ? .on : .off
        automatic.target = self
        automatic.action = #selector(toggle)

        status.font = .systemFont(ofSize: 12)
        status.textColor = Theme.ink.quiet
        status.alignment = .center
        status.frame = NSRect(x: 32, y: 80, width: 356, height: 48)

        action.target = self
        action.action = #selector(press)
        action.frame = NSRect(x: 140, y: 42, width: 140, height: 32)
        home.target = self
        home.action = #selector(openHome)
        home.isBordered = false
        home.contentTintColor = Theme.ink.accent
        home.frame = NSRect(x: 150, y: 12, width: 120, height: 20)

        for v: NSView in [icon, name, version, intro, automatic, status, action, home] { root.addSubview(v) }
        languageObserver = NotificationCenter.default.addObserver(forName: Language.changed, object: nil, queue: nil) {
            [weak self] _ in self?.retext()
        }
        retext()
    }

    private func retext() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        window.title = L("关于 CaptureAnything", "About CaptureAnything")
        version.stringValue = L("版本 \(Updater.current)（构建 \(build)）", "Version \(Updater.current) (build \(build))")
        intro.stringValue = L("Mac 上的截图、取字、长图和录屏工具。识别、标注和保存都在本机完成，没有账号和埋点。只有检查与下载更新时访问 GitHub。",
                              "Screenshots, text recognition, scrolling captures and recording. Everything stays on this Mac: no account, no analytics. GitHub is contacted only for updates.")
        automatic.title = L("自动检查更新（每天一次）", "Check for updates daily")
        automatic.sizeToFit()
        automatic.setFrameOrigin(NSPoint(x: 210 - automatic.frame.width/2, y: 140))
        home.title = L("项目主页", "Project Page")
        action.title = title
        if !busy { status.stringValue = "" }
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) { closed?() }

    @objc private func toggle() { Updater.automatic = automatic.state == .on }
    @objc private func openHome() {
        if let url = URL(string: "https://github.com/Serenbuild/CaptureAnything") { NSWorkspace.shared.open(url) }
    }

    @objc private func press() {
        if let release { install(release) } else { check() }
    }

    func check() {
        guard !busy else { return }
        busy = true
        action.isEnabled = false
        status.stringValue = L("正在检查…", "Checking…")
        Task { @MainActor in
            defer { self.busy = false; self.action.isEnabled = true }
            do {
                if let release = try await Updater.check() {
                    self.release = release
                    self.action.title = self.title
                    self.action.frame = NSRect(x: 110, y: 42, width: 200, height: 32)
                    self.status.stringValue = !self.canInstall(release) ? L("发现新版本。这一版要在浏览器里下载安装。", "Update available. Download this one in your browser.")
                        : L("发现新版本。安装后应用会自动重开，系统可能要求重新授权屏幕录制。", "Update available. The app reopens afterwards; macOS may ask for Screen Recording again.")
                } else { self.status.stringValue = L("已经是最新版本。", "You're up to date.") }
            } catch { self.status.stringValue = error.localizedDescription }
        }
    }

    private func install(_ release: Release) {
        guard !busy else { return }
        let target = Bundle.main.bundleURL
        guard canInstall(release) else {
            NSWorkspace.shared.open(release.page)   // 无法自动安装时交给浏览器
            return
        }
        busy = true
        action.isEnabled = false
        status.stringValue = L("正在下载…", "Downloading…")
        let end = begin()
        Task { @MainActor in
            defer { end() }
            do {
                let dmg = try await Updater.download(release)
                defer { try? FileManager.default.removeItem(at: dmg) }
                self.status.stringValue = L("正在安装…", "Installing…")
                try await Task.detached { try Updater.install(dmg, over: target, version: release.version) }.value
                end()   // 先销掉登记，下面的退出就不用等自己
                self.installed?(target)
            } catch {
                self.status.stringValue = error.localizedDescription
                if !self.window.isVisible { self.notify?(error.localizedDescription) }
                self.busy = false
                self.action.isEnabled = true
            }
        }
    }
}
