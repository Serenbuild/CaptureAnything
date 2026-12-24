import AppKit

/// 滚动长截图：可以自己用滚轮、触控板向下滚，也可以让它自动滚。
final class Scrolling: NSObject {
    let screen: NSScreen
    let area: CGRect
    let hud: NSPanel
    let guide: NSPanel
    let caption = NSTextField(labelWithString: "")
    let autoButton = NSButton()
    let queue = DispatchQueue(label: "com.serenbuild.CaptureAnything.scroll", qos: .userInitiated)
    var done: ((Result<CGImage,Error>?, Bool) -> Void)?
    /// 自动滚动要往别的应用发事件，需要辅助功能权限。
    var needsPermission: (() -> Void)?

    // 下面几项自检时替换，用一张模拟页面代替真实屏幕。
    var grab: (() async throws -> CGImage)?
    var permitted: () -> Bool = { CGPreflightPostEventAccess() || Detect.elementsAllowed }
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    var movePointer: (CGPoint) -> Void = { point in
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
    /// 正数表示向页面下方滚动，单位是点。
    var scroll: (CGFloat) -> Void = { points in
        for _ in 0..<4 {
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                    wheel1: Int32(-(points/4).rounded()), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        }
    }
    var shows = true

    private(set) var auto = false
    private(set) var reachedBottom = false
    private(set) var rows = 0
    private var stitcher: Joiner?
    private var step: CGFloat
    private var still = 0
    private var failures = 0
    private var suspended = false
    private var wantsEditor = false
    private var stopping = false
    private var busy = false
    private var closed = false
    private var accepting = true
    private var lastGood = Date()

    /// 选区在屏幕坐标（左下角原点）里的位置。
    var region: CGRect {
        CGRect(x: screen.frame.minX+area.minX, y: screen.frame.maxY-area.maxY, width: area.width, height: area.height)
    }

    init(screen: NSScreen, area: CGRect) {
        self.screen = screen
        self.area = area
        step = area.height * 0.4
        let frame = screen.frame
        let rect = CGRect(x: frame.minX+area.minX, y: frame.maxY-area.maxY, width: area.width, height: area.height)
        let safe = screen.visibleFrame
        let width: CGFloat = 580
        let x = min(max(rect.midX - width/2, safe.minX+5), safe.maxX-width-5)
        let y = rect.minY > safe.minY+66 ? rect.minY-58 : min(safe.maxY-55, rect.maxY+8)
        hud = NSPanel(contentRect: NSRect(x: x, y: y, width: width, height: 46),
                      styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        guide = NSPanel(contentRect: rect.insetBy(dx: -2,dy: -2), styleMask: [.borderless,.nonactivatingPanel],
                        backing: .buffered, defer: false)
        super.init()
        for panel in [hud,guide] {
            panel.level = .floating
            panel.isOpaque = false
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            panel.contentView?.wantsLayer = true
        }
        guide.ignoresMouseEvents = true
        guide.hasShadow = false
        guide.contentView?.layer?.borderColor = Theme.frameColor.cgColor
        guide.contentView?.layer?.borderWidth = 2
        let bar = hud.contentView!
        bar.layer?.cornerRadius = 12
        bar.layer?.backgroundColor = NSColor(white: 0.105, alpha: 0.97).cgColor
        bar.appearance = NSAppearance(named: .darkAqua)
        caption.frame = NSRect(x: 14, y: 13, width: 252, height: 20)
        caption.textColor = .white
        caption.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        caption.lineBreakMode = .byTruncatingTail
        caption.stringValue = "正在准备…"
        bar.addSubview(caption)
        func place(_ button: NSButton, _ title: String, _ action: Selector, _ x: CGFloat, _ width: CGFloat) {
            button.title = title
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
            button.frame = NSRect(x: x, y: 7, width: width, height: 32)
            bar.addSubview(button)
        }
        place(autoButton, "自动滚动", #selector(toggleAuto), 272, 96)
        place(NSButton(), "取消", #selector(discard), 372, 62)
        place(NSButton(), "编辑", #selector(finishAndEdit), 436, 62)
        place(NSButton(), "完成", #selector(finish), 500, 74)
    }

    func start() {
        if shows {
            guide.orderFrontRegardless()
            hud.orderFrontRegardless()
        }
        Task { @MainActor in
            do {
                if self.grab == nil {
                    // 控制条出现之后再建采集器，才能把它和选框排除在画面外。
                    try await Task.sleep(nanoseconds: 80_000_000)
                    let source = try await Source.make(self.screen,
                                                       excluding: [self.hud.windowNumber, self.guide.windowNumber])
                    let area = self.area
                    self.grab = { try await source.capture(area) }
                }
                guard !self.closed, let grab = self.grab else { return }
                let first = try await grab()
                let joiner = try Joiner(first)
                self.stitcher = joiner
                self.rows = joiner.rows
                self.lastGood = Date()
                self.say("向下滚动，或点「自动滚动」")
                if self.stopping { self.deliver() } else { self.schedule() }
            } catch {
                self.close(.failure(error))
            }
        }
    }

    @objc func toggleAuto() {
        if auto { pauseAuto("已暂停，可手动滚动"); return }
        guard permitted() else {
            suspended = true
            say("自动滚动需要辅助功能权限", warning: true)
            needsPermission?()
            return
        }
        guard !closed, !stopping else { return }
        auto = true
        reachedBottom = false
        accepting = true
        still = 0
        failures = 0
        step = area.height * 0.4
        lastGood = Date()
        autoButton.title = "暂停"
        // 滚动事件发给指针下的窗口，所以先把指针放到选区中间。
        let bounds = CGDisplayBounds(screen.displayID)
        movePointer(CGPoint(x: bounds.minX + area.midX, y: bounds.minY + area.midY))
        say("自动滚动中 · 指针移开即暂停")
        if !busy { sample() }
    }

    /// 授权面板关掉后恢复采集。
    func resume(granted: Bool) {
        suspended = false
        lastGood = Date()
        say(granted ? "权限已开启，再点「自动滚动」" : "向下滚动即可")
        if !busy { sample() }
    }

    private func pauseAuto(_ text: String, warning: Bool = false) {
        auto = false
        autoButton.title = "自动滚动"
        say(text, warning: warning)
    }

    private func say(_ text: String, warning: Bool = false) {
        caption.textColor = warning ? .systemYellow : .white
        caption.stringValue = text
    }

    private func schedule() {
        DispatchQueue.main.asyncAfter(deadline: .now()+(auto ? 0.03 : 0.1)) { [weak self] in self?.sample() }
    }

    /// 指针离开选区（或停在控制条上）时，滚动事件会跑到别处，必须停下。
    private var pointerAway: Bool {
        let point = pointer()
        return !region.contains(point) || (hud.isVisible && hud.frame.contains(point))
    }

    private func sample() {
        guard !closed, !busy, accepting, !suspended, let grab, let stitcher else { return }
        if !auto && Date().timeIntervalSince(lastGood) > 120 {
            halt("两分钟没有新内容，已停止采集")
            return
        }
        if auto && pointerAway { pauseAuto("指针移开了，已暂停", warning: true) }
        busy = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let frame: CGImage
                if self.auto {
                    self.scroll(self.step)
                    frame = try await self.settled(grab)
                } else {
                    frame = try await grab()
                }
                guard !self.closed else { return }
                self.queue.async(execute: DispatchWorkItem { [weak self] in
                    let status = stitcher.push(frame)
                    let total = stitcher.rows
                    DispatchQueue.main.async { self?.received(status, rows: total) }
                })
            } catch {
                self.busy = false
                if !self.closed { self.halt("采集失败，已保留上次结果") }
            }
        }
    }

    /// 等页面停稳：连续两帧基本一样为止。
    private func settled(_ grab: () async throws -> CGImage) async throws -> CGImage {
        try await Task.sleep(nanoseconds: 120_000_000)
        var frame = try await grab()
        var mark = fingerprint(frame)
        for _ in 0..<10 {
            try await Task.sleep(nanoseconds: 80_000_000)
            let next = try await grab()
            let other = fingerprint(next)
            let changed = zip(mark, other).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 8 ? 1 : 0) }
            frame = next
            mark = other
            if changed < 4 { break }
        }
        return frame
    }

    private func fingerprint(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: 64 * 256)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: 64, height: 256, bitsPerComponent: 8, bytesPerRow: 64,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 256))
        }
        return pixels
    }

    private func received(_ status: Int, rows total: Int) {
        busy = false
        guard !closed else { return }
        rows = total
        switch status {
        case 1...:
            still = 0
            failures = 0
            lastGood = Date()
            say(auto ? "自动滚动中 · \(total) px" : "已拼接 \(total) px · 继续向下")
        case 0:
            if auto {
                still += 1
                if still >= 3 {
                    reachedBottom = true
                    pauseAuto("已到底部 · \(total) px，点完成")
                }
            }
        case -2: halt("已达尺寸上限，请点完成"); return
        case -4: halt("画面尺寸变化，已停止采集"); return
        default:
            if auto {
                // 退回上一个对得上的位置，换小一点的步子再试。
                scroll(-step)
                step = max(40, step / 2)
                failures += 1
                if failures >= 4 { pauseAuto("这里自动拼不上，请手动滚", warning: true) }
            } else {
                say(status == -3 ? "请向下滚回刚才的位置" : "没接上，往回滚一点再慢些", warning: true)
            }
        }
        if stopping { deliver() } else { schedule() }
    }

    private func halt(_ title: String) {
        accepting = false
        pauseAuto("\(title) · \(rows) px", warning: true)
        if stopping { deliver() }
    }

    @objc func finish() {
        guard !closed, !stopping else { return }
        stopping = true
        auto = false
        // 第一帧还没到时，等它到了再交付。
        if stitcher != nil && !busy { deliver() }
    }
    @objc func finishAndEdit() { wantsEditor = true; finish() }
    @objc func discard() { close(nil) }
    private func deliver() {
        guard let stitcher else { close(nil); return }
        close(Result { try stitcher.finish() })
    }
    private func close(_ output: Result<CGImage,Error>?) {
        guard !closed else { return }
        closed = true
        auto = false
        guide.orderOut(nil); hud.orderOut(nil)
        done?(output, wantsEditor)
        done = nil
    }
}
