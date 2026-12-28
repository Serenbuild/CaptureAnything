import AppKit
import Carbon.HIToolbox

/// 自动滚动时的「随时停下」：Esc、空格、点击别处，或自己动手滚。
final class StopSwitch {
    /// 自己发出的滚动事件带上这个记号。
    static let marker: Int64 = 0x43415054
    var stop: (() -> Void)?
    private var keys = [EventHotKeyRef]()
    private var handler: EventHandlerRef?
    private var monitor: Any?

    func arm(_ on: Bool) {
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard on else { return }
        // 用热键接住 Esc 和空格，它们就不会传给下面的网页。只在滚动期间占用。
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, data in
            Unmanaged<StopSwitch>.fromOpaque(data!).takeUnretainedValue().stop?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        for (i, code) in [kVK_Escape, kVK_Space].enumerated() {
            var key: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), 0, EventHotKeyID(signature: 0x53544F50, id: UInt32(i)),
                                GetApplicationEventTarget(), 0, &key)
            if let key { keys.append(key) }
        }
        let since = ProcessInfo.processInfo.systemUptime
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) {
            [weak self] event in
            if event.type == .scrollWheel {
                // 只认硬件来的滚动；刚开始时残留的惯性也不算。
                guard let raw = event.cgEvent, raw.getIntegerValueField(.eventSourceUnixProcessID) == 0,
                      raw.getIntegerValueField(.eventSourceUserData) != Self.marker,
                      event.scrollingDeltaY != 0 || event.scrollingDeltaX != 0, ProcessInfo.processInfo.systemUptime - since > 0.4 else { return }
            }
            // 热键没接住时的后备。
            if event.type == .keyDown && ![kVK_Escape, kVK_Space].contains(Int(event.keyCode)) { return }
            self?.stop?()
        }
    }
    deinit { arm(false) }
}


/// 滚动长截图，向下或向右：可以自己用滚轮、触控板滚，也可以让它自动滚。
final class Scrolling: NSObject {
    let screen: NSScreen
    let area: CGRect
    let hud: NSPanel
    let guide: NSPanel
    let caption = NSTextField(labelWithString: "")
    let autoButton = NSButton()
    /// 往哪边滚。接上第一段之后就不能再换。
    let direction = NSSegmentedControl()
    private(set) var sideways = false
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
    /// 正数表示往页面下方（横向时是右方）滚动，单位是点。
    lazy var scroll: (CGFloat) -> Void = { [weak self] points in
        let sideways = self?.sideways == true
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                            wheel1: sideways ? 0 : Int32(-points), wheel2: sideways ? Int32(-points) : 0, wheel3: 0)
        event?.setIntegerValueField(.eventSourceUserData, value: StopSwitch.marker)
        event?.post(tap: .cghidEventTap)
    }
    private let stopSwitch = StopSwitch()
    lazy var arm: (Bool) -> Void = { [stopSwitch] in stopSwitch.arm($0) }
    /// 自动滚动的速度，点/秒。
    static let pace: CGFloat = 320
    var shows = true

    private(set) var auto = false
    private(set) var reachedBottom = false
    /// 沿滚动方向已经接了多长。
    private(set) var rows = 0
    /// 第一屏的长度；rows 比它大就是已经接上过。
    private var base = 0
    private var stitcher: Joiner?
    /// 换方向会重新开始，之前还没回来的画面作废。
    private var attempt = 0
    private var speed = Scrolling.pace
    private var ticker: Timer?
    private var lastTick = 0.0
    private var carry: CGFloat = 0
    /// 自动滚动累计发出的距离，以及最后一次对上时它的值。
    private var posted: CGFloat = 0
    private var anchor: CGFloat = 0
    private var lastGain = Date()
    private var rolledBack = false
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

    /// turns 为 false 时不给换方向，引导里的练习只往下滚。
    init(screen: NSScreen, area: CGRect, turns: Bool = true) {
        self.screen = screen
        self.area = area
        let frame = screen.frame
        let rect = CGRect(x: frame.minX+area.minX, y: frame.maxY-area.maxY, width: area.width, height: area.height)
        let safe = screen.visibleFrame
        let extra: CGFloat = turns ? 134 : 0, width = 580 + extra
        let x = min(max(rect.midX - width/2, safe.minX+5), safe.maxX-width-5)
        let y = rect.minY > safe.minY+66 ? rect.minY-58 : min(safe.maxY-55, rect.maxY+8)
        hud = NSPanel(contentRect: NSRect(x: x, y: y, width: width, height: 46),
                      styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        guide = NSPanel(contentRect: rect.insetBy(dx: -2,dy: -2), styleMask: [.borderless,.nonactivatingPanel],
                        backing: .buffered, defer: false)
        super.init()
        stopSwitch.stop = { [weak self] in self?.interrupt() }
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
        caption.stringValue = L("正在准备…", "Getting ready…")
        bar.addSubview(caption)
        func place(_ button: NSButton, _ title: String, _ action: Selector, _ x: CGFloat, _ width: CGFloat) {
            button.title = title
            button.bezelStyle = .rounded
            button.target = self
            button.action = action
            button.frame = NSRect(x: x, y: 7, width: width, height: 32)
            bar.addSubview(button)
        }
        if turns {
            direction.segmentCount = 2
            direction.trackingMode = .selectOne
            for (i, title) in [L("↓ 向下", "↓ Down"), L("→ 向右", "→ Right")].enumerated() {
                direction.setLabel(title, forSegment: i)
                direction.setWidth(62, forSegment: i)
            }
            direction.selectedSegment = 0
            direction.target = self
            direction.action = #selector(turn)
            direction.sizeToFit()
            direction.setFrameOrigin(NSPoint(x: 272, y: (46 - direction.frame.height)/2))
            bar.addSubview(direction)
        }
        place(autoButton, L("自动滚动", "Auto scroll"), #selector(toggleAuto), 272 + extra, 96)
        place(NSButton(), L("取消", "Cancel"), #selector(discard), 372 + extra, 62)
        place(NSButton(), L("编辑", "Edit"), #selector(finishAndEdit), 436 + extra, 62)
        place(NSButton(), L("完成", "Done"), #selector(finish), 500 + extra, 74)
    }

    func start() {
        if shows {
            guide.orderFrontRegardless()
            hud.orderFrontRegardless()
        }
        begin()
    }

    /// 横向和竖向说法不同的地方。
    private func way(_ down: String, _ right: String) -> String { sideways ? right : down }
    private var turnable: Bool { !closed && !stopping && !auto && rows <= base }

    @objc func turn() {
        let next = direction.selectedSegment == 1
        guard next != sideways else { return }
        guard turnable else { direction.selectedSegment = sideways ? 1 : 0; return }
        sideways = next
        reachedBottom = false
        accepting = true
        autoButton.title = L("自动滚动", "Auto scroll")
        begin()
    }

    /// 取第一屏，从这里开始接。
    private func begin() {
        attempt += 1
        let mine = attempt
        stitcher = nil
        rows = 0
        base = 0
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
                guard !self.closed, mine == self.attempt, let grab = self.grab else { return }
                let first = try await grab()
                guard !self.closed, mine == self.attempt else { return }
                let joiner = try Joiner(first, sideways: self.sideways)
                self.stitcher = joiner
                self.rows = joiner.rows
                self.base = joiner.rows
                self.lastGood = Date()
                if !self.auto { self.say(self.way(L("向下滚动，或点「自动滚动」", "Scroll down, or click Auto scroll"), L("向右滚动，或点「自动滚动」", "Scroll right, or click Auto scroll"))) }
                if self.stopping { self.deliver() } else { self.schedule() }
            } catch {
                if mine == self.attempt { self.close(.failure(error)) }
            }
        }
    }

    @objc func toggleAuto() {
        if auto { interrupt(); return }
        guard permitted() else {
            suspended = true
            say(L("自动滚动需要辅助功能权限", "Auto scroll needs Accessibility"), warning: true)
            needsPermission?()
            return
        }
        guard !closed, !stopping else { return }
        auto = true
        direction.isEnabled = false
        reachedBottom = false
        accepting = true
        failures = 0
        rolledBack = false
        speed = Self.pace
        carry = 0
        anchor = posted
        lastGood = Date()
        lastGain = Date()
        lastTick = ProcessInfo.processInfo.systemUptime
        autoButton.title = L("暂停", "Pause")
        // 滚动事件发给指针下的窗口，所以先把指针放到选区中间。
        let bounds = CGDisplayBounds(screen.displayID)
        movePointer(CGPoint(x: bounds.minX + area.midX, y: bounds.minY + area.midY))
        arm(true)
        say(L("滚动中 · Esc 或空格暂停", "Scrolling · Esc or Space pauses"))
        // 按屏幕节奏小步滚动，看起来是连续的。
        let timer = Timer(timeInterval: 1.0/60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        if !busy { sample() }
    }

    /// 使用者叫停。
    func interrupt() {
        if auto { pauseAuto(L("已暂停 · \(rows) px", "Paused · \(rows) px")) }
    }

    private func tick() {
        guard auto, !closed else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = min(now - lastTick, 0.05)
        lastTick = now
        if pointerAway { pauseAuto(L("指针移开了，已暂停", "Paused · Pointer moved away"), warning: true); return }
        // 连续对不上时原地等一等，别越滚越远。
        if failures >= 2 { return }
        carry += speed * CGFloat(elapsed)
        let points = carry.rounded(.down)
        guard points >= 1 else { return }
        carry -= points
        posted += points
        scroll(points)
    }

    /// 授权面板关掉后恢复采集。
    func resume(granted: Bool) {
        suspended = false
        lastGood = Date()
        say(granted ? L("权限已开启，再点「自动滚动」", "Allowed · Click Auto scroll again") : way(L("向下滚动即可", "Just scroll down"), L("向右滚动即可", "Just scroll right")))
        if !busy { sample() }
    }

    private func pauseAuto(_ text: String, warning: Bool = false) {
        let wasRunning = auto
        stopTicking()
        if wasRunning { autoButton.title = L("继续", "Resume") }
        say(text, warning: warning)
    }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
        if auto { arm(false) }
        auto = false
        direction.isEnabled = turnable
    }

    private func say(_ text: String, warning: Bool = false) {
        caption.textColor = warning ? .systemYellow : .white
        caption.stringValue = text
    }

    private func schedule() {
        DispatchQueue.main.asyncAfter(deadline: .now()+(auto ? 0.02 : 0.1)) { [weak self] in self?.sample() }
    }

    /// 指针离开选区（或停在控制条上）时，滚动事件会跑到别处，必须停下。
    private var pointerAway: Bool {
        let point = pointer()
        return !region.contains(point) || (hud.isVisible && hud.frame.contains(point))
    }

    private func sample() {
        guard !closed, !busy, accepting, !suspended, let grab, let stitcher else { return }
        if !auto && Date().timeIntervalSince(lastGood) > 120 {
            halt(L("两分钟没有新内容，已停止采集", "Stopped · Nothing new for 2 min"))
            return
        }
        busy = true
        let at = posted
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let frame = try await grab()
                guard !self.closed else { return }
                self.queue.async(execute: DispatchWorkItem { [weak self] in
                    let status = stitcher.push(frame)
                    let total = stitcher.rows
                    DispatchQueue.main.async { self?.received(status, rows: total, at: at, from: stitcher) }
                })
            } catch {
                self.busy = false
                if stitcher !== self.stitcher { self.stale(); return }
                if !self.closed { self.halt(L("采集失败，已保留上次结果", "Capture failed · Result kept")) }
            }
        }
    }

    /// 换方向之前取的画面，不算数。
    private func stale() {
        if stopping { if stitcher != nil { deliver() } } else { schedule() }
    }

    private func received(_ status: Int, rows total: Int, at position: CGFloat, from joiner: Joiner) {
        busy = false
        guard !closed else { return }
        guard joiner === stitcher else { stale(); return }
        rows = total
        direction.isEnabled = turnable
        switch status {
        case 1...:
            failures = 0
            rolledBack = false
            anchor = position
            lastGood = Date()
            lastGain = Date()
            say(auto ? L("滚动中 · Esc 暂停 · \(total) px", "Scrolling · Esc pauses · \(total) px") : way(L("已拼接 \(total) px · 继续向下", "Stitched \(total) px · Keep going"), L("已拼接 \(total) px · 继续向右", "Stitched \(total) px · Keep going")))
        case 0:
            failures = 0
            // 一直在滚、画面却找不到位移，多半是到底了；也可能是内容太淡或太窄认不出，所以不把话说死。
            if auto && Date().timeIntervalSince(lastGain) > 1.8 && posted - anchor > 200 {
                reachedBottom = true
                pauseAuto(way(L("看起来到底了 · \(total) px，点完成", "Likely the end · \(total) px · Click Done"), L("看起来到头了 · \(total) px，点完成", "Likely the end · \(total) px · Click Done")))
            }
        case -2: halt(way(L("已达高度上限，请点完成", "Height limit reached · Click Done"), L("已达宽度上限，请点完成", "Width limit reached · Click Done"))); return
        case -4: halt(L("画面尺寸变化，已停止采集", "Stopped · The size changed")); return
        case -5: halt(L("内存不足，已停止采集", "Stopped · Not enough memory")); return
        default:
            if auto {
                if status == -3 { lastGain = Date() }       // 正在滚过已经采过的部分
                else {
                    failures += 1
                    if failures >= 6 { recover() }
                }
            } else {
                say(status == -3 ? way(L("请向下滚回刚才的位置", "Scroll back to where you were"), L("请向右滚回刚才的位置", "Scroll back to where you were")) : L("没接上，往回滚一点再慢些", "Gap · Scroll back, then go slower"), warning: true)
            }
        }
        if stopping { deliver() } else { schedule() }
    }

    /// 先退回最后一次对上的位置、放慢再试；还不行就交给使用者。
    private func recover() {
        guard !rolledBack else {
            pauseAuto(L("这里接不上，请往回滚一点", "Can't join here · Scroll back a bit"), warning: true)
            return
        }
        rolledBack = true
        failures = 0
        scroll(anchor - posted)
        posted = anchor
        speed = max(120, speed * 0.6)
    }

    private func halt(_ title: String) {
        accepting = false
        pauseAuto("\(title) · \(rows) px", warning: true)
        if stopping { deliver() }
    }

    @objc func finish() {
        guard !closed, !stopping else { return }
        stopping = true
        stopTicking()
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
        stopTicking()
        guide.orderOut(nil); hud.orderOut(nil)
        done?(output, wantsEditor)
        done = nil
    }
}
