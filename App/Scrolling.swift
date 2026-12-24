import AppKit

final class Scrolling: NSObject {
    let source: Source
    let screen: NSScreen
    let area: CGRect
    let stitcher: Joiner
    let hud: NSPanel
    let guide: NSPanel
    let caption = NSTextField(labelWithString: "")
    let queue = DispatchQueue(label: "com.serenbuild.CaptureAnything.scroll", qos: .userInitiated)
    var done: ((Result<CGImage,Error>?, Bool) -> Void)?
    private var wantsEditor = false
    var stopping = false
    var busy = false
    var closed = false
    var lastGood = Date()
    var goodRows: Int
    var failures = 0
    var accepting = true
    init(screen: NSScreen, source: Source, area: CGRect, image: CGImage) throws {
        self.screen = screen
        self.source = source
        self.area = area
        stitcher = try Joiner(image)
        goodRows = image.height
        let frame = screen.frame
        let rect = CGRect(x: frame.minX+area.minX, y: frame.maxY-area.maxY, width: area.width, height: area.height)
        let safe = screen.visibleFrame
        let x = min(max(rect.midX - 255,safe.minX+5), safe.maxX-515)
        let y = rect.minY > safe.minY+66 ? rect.minY-58 : min(safe.maxY-55,rect.maxY+8)
        hud = NSPanel(contentRect: NSRect(x: x, y: y, width: 510, height: 46),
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
        guide.contentView?.layer?.borderColor = NSColor.systemMint.cgColor
        guide.contentView?.layer?.borderWidth = 2
        let bar = hud.contentView!
        bar.layer?.cornerRadius = 12
        bar.layer?.backgroundColor = NSColor(white: 0.105, alpha: 0.97).cgColor
        bar.appearance = NSAppearance(named: .darkAqua)
        caption.frame = NSRect(x: 14,y: 13,width: 272,height: 20)
        caption.textColor = .white
        caption.font = .monospacedDigitSystemFont(ofSize: 12,weight: .medium)
        caption.stringValue = "在框内缓慢向下滚动  ·  \(image.height) px"
        bar.addSubview(caption)
        let stop = button("完成",self,#selector(finish))
        stop.frame = NSRect(x: 423,y: 7,width: 78,height: 32)
        let cancel = button("取消",self,#selector(discard))
        cancel.frame = NSRect(x: 282,y: 7,width: 66,height: 32)
        let edit = button("编辑",self,#selector(finishAndEdit))
        edit.frame = NSRect(x: 350,y: 7,width: 70,height: 32)
        bar.addSubview(edit)
        bar.addSubview(stop); bar.addSubview(cancel)
    }
    func start() {
        guide.orderFrontRegardless()
        hud.orderFrontRegardless()
        schedule()
    }
    private func schedule() {
        DispatchQueue.main.asyncAfter(deadline: .now()+0.13) { [weak self] in self?.sample() }
    }
    private func sample() {
        guard !closed, !busy, accepting else { return }
        if Date().timeIntervalSince(lastGood) > 90 {
            pause("90 秒无新增，已暂停采集")
            return
        }
        busy = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let frame = try await self.source.capture(self.area)
                guard !self.closed else { return }
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let status = self.stitcher.push(frame)
                    let total = self.stitcher.rows
                    DispatchQueue.main.async { self.received(status, rows: total) }
                }
                self.queue.async(execute: work)
            } catch {
                self.busy = false
                if !self.closed { self.pause("采集失败，已保留上次结果") }
            }
        }
    }
    private func received(_ status: Int, rows: Int) {
        busy = false
        guard !closed else { return }
        goodRows = rows
        switch status {
        case 1...:
            failures = 0
            lastGood = Date()
            caption.textColor = .white
            let key = Hotkeys.label(for: "scroll")
            caption.stringValue = "已拼接 \(rows) px" + (key.isEmpty ? "" : "   ·   \(key) 完成")
        case 0:
            if failures > 0 {
                failures = 0
                caption.textColor = .white
                caption.stringValue = "已对齐 \(rows) px   ·   请继续向下"
            }
        case -2: pause("已达尺寸上限，请完成"); return
        case -4: pause("画面尺寸变化，采集已暂停"); return
        default:
            failures += 1
            caption.textColor = .systemYellow
            caption.stringValue = status == -3 ? "请向下滚回上一次位置" : "未拼接，请往回滚一点再慢慢向下"
        }
        if stopping { deliver() } else { schedule() }
    }
    private func pause(_ title: String) {
        accepting = false
        caption.textColor = .systemYellow
        caption.stringValue = "\(title)  ·  \(goodRows) px"
        if stopping { deliver() }
    }
    @objc func finish() {
        guard !closed, !stopping else { return }
        stopping = true
        if !accepting { deliver() }
        else if !busy { sample() }
    }
    @objc func finishAndEdit() { wantsEditor = true; finish() }
    @objc func discard() { close(nil) }
    private func deliver() { close(Result { try stitcher.finish() }) }
    private func close(_ output: Result<CGImage,Error>?) {
        guard !closed else { return }
        closed = true
        guide.orderOut(nil); hud.orderOut(nil)
        done?(output, wantsEditor)
        done = nil
    }
}
