import AppKit

enum Outcome {
    case copy(CGImage), save(CGImage), pin(CGImage), ocr(CGImage)
    case scroll(CGRect), record(CGRect)
}

/// 覆盖层用非激活面板：拿得到键盘，又不抢走当前应用的焦点。
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    // 双击结束要在事件分发之前判断：不管点到的是画布、输入框还是覆盖层本身。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, (contentView as? OverlayView)?.intercept(event) == true { return }
        super.sendEvent(event)
    }
}

/// 在画面之上画遮罩、边框、控制点和放大镜，自身不接收事件。
private final class Shade: NSView {
    weak var owner: OverlayView?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawShade() }
}

final class OverlayView: NSView {
    let image: CGImage
    let scale: CGFloat
    let windows: [Target]
    let origin: CGPoint
    var done: ((Outcome?) -> Void)?
    var claimed: (() -> Void)?
    /// 选区、标注或工具有变化。引导里的练习靠它判断做到哪一步。
    var changed: (() -> Void)?
    /// 划出的文字和色值复制到哪里；练习时不动用户的剪贴板。
    var copy: (String) -> Bool = copyText

    private let shade = Shade()
    private(set) var selection: CGRect?
    private(set) var canvas: Canvas?
    private(set) var toolbar: Toolbar?
    private var hover: CGRect?
    private var hoverName = ""
    private var levels = [CGRect]()
    private var level = 0
    private var elementMode = Detect.elementsAllowed
    private var cursor: CGPoint?
    private var start: CGPoint?
    private var dragged = false
    private var grab: (handle: Int, rect: CGRect, point: CGPoint)?
    private var colorIndex = 0
    private var widthIndex = 1
    private var busy = false
    private var status = ""
    private var scrollAccumulator: CGFloat = 0
    /// 选区里认出的文字，以及正在划选的范围。
    private(set) var live: LiveText?
    private var picked: (from: LiveText.Position, to: LiveText.Position)?
    private var anchor: LiveText.Position?
    private var liveToken = 0
    private var beforeClick: Canvas.Moment?
    private var clickedMark = false
    private var readJob: DispatchWorkItem?
    /// 已经提醒过「标注带不过去」的操作，以及当时的标注版本。
    private var warned: (action: ToolbarAction, revision: Int, at: TimeInterval)?
    private var recognizing = false
    /// 一次只认一张，反复挪选区时不会叠着占内存。
    private static let readQueue = DispatchQueue(label: "com.serenbuild.CaptureAnything.livetext", qos: .userInitiated)

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var wantsUpdateLayer: Bool { true }

    init(size: CGSize, image: CGImage, scale: CGFloat, windows: [Target], origin: CGPoint) {
        self.image = image
        self.scale = scale
        self.windows = windows
        self.origin = origin
        super.init(frame: CGRect(origin: .zero, size: size))
        // 冻结画面直接交给图层，移动鼠标时只重绘遮罩。
        let photo = CALayer()
        photo.contents = image
        photo.frame = bounds
        wantsLayer = true
        layer?.addSublayer(photo)
        shade.frame = bounds
        shade.owner = self
        shade.wantsLayer = true
        addSubview(shade)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                                             .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func redraw() { shade.needsDisplay = true }

    private func location(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }

    private func snapped(_ r: CGRect) -> CGRect {
        let minX = (r.minX*scale).rounded()/scale, minY = (r.minY*scale).rounded()/scale
        let maxX = (r.maxX*scale).rounded()/scale, maxY = (r.maxY*scale).rounded()/scale
        return CGRect(x: minX, y: minY, width: maxX-minX, height: maxY-minY).intersection(bounds)
    }

    /// 只引用整屏缓冲的一块，拖动控制点时不复制像素。
    private func crop(_ rect: CGRect) -> CGImage? {
        image.cropping(to: rect.applying(CGAffineTransform(scaleX: scale, y: scale)).integral)
    }
    /// 交给外部前复制一份，避免贴图等长期持有整屏缓冲。
    private func detached(_ part: CGImage) -> CGImage { (try? flattened(part)) ?? part }

    /// 选区归属的应用名，用作文件名。
    var sourceName: String {
        guard let selection else { return "" }
        let center = CGPoint(x: selection.midX, y: selection.midY)
        return windows.first { $0.rect.contains(center) }?.name ?? ""
    }

    // MARK: 悬停识别

    func track(_ point: CGPoint) {
        guard selection == nil, start == nil else { return }
        cursor = point
        let window = windows.first { $0.rect.contains(point) }
        levels = []
        if elementMode, let window {
            let global = CGPoint(x: point.x + origin.x, y: point.y + origin.y)
            levels = Detect.elements(pid: window.pid, at: global)
                .map { $0.offsetBy(dx: -origin.x, dy: -origin.y).intersection(window.rect) }
                .filter { $0.width >= 16 && $0.height >= 12 }
        }
        if let window, levels.last.map({ abs($0.width - window.rect.width) + abs($0.height - window.rect.height) > 6 }) ?? true {
            levels.append(window.rect)
        }
        hoverName = window?.name ?? L("整个屏幕", "Full screen")
        level = min(level, max(0, levels.count - 1))
        hover = levels.isEmpty ? bounds : levels[level]
        redraw()
    }

    private func deeper(_ delta: Int) {
        guard selection == nil, !levels.isEmpty else { return }
        level = min(max(level + delta, 0), levels.count - 1)
        hover = levels[level]
        redraw()
    }

    // MARK: 选区

    func select(_ rect: CGRect) {
        let area = snapped(rect)
        guard area.width >= 4, area.height >= 4, let part = crop(area) else { return }
        claimed?()
        selection = area
        hover = nil
        let canvas = Canvas(image: part, scale: scale)
        canvas.zoom = 1/scale
        canvas.tool = nil
        canvas.ink = palette[colorIndex]
        canvas.thickness = [2, 3, 5][widthIndex]
        canvas.frame = area
        canvas.changed = { [weak self] in self?.refresh() }
        addSubview(canvas, positioned: .below, relativeTo: shade)
        self.canvas = canvas
        let bar = Toolbar(textKey: Hotkeys.label(for: "ocr"))
        bar.press = { [weak self] in self?.perform($0) }
        addSubview(bar)
        toolbar = bar
        status = idleStatus
        place()
        readLater()
        refresh()
        window?.makeFirstResponder(self)
        window?.invalidateCursorRects(for: self)
    }

    private var idleStatus: String { L("双击或回车复制图片 · 其他操作点按钮 · 右键重选", "Double-click or Return copies · Right-click reframes") }
    private var textStatus: String { L("拖过文字即复制 · 双击或回车复制图片 · 右键重选", "Drag over text to copy it · Double-click copies image") }

    // MARK: 直接划选文字

    /// 选区停稳后在后台识别；马上回车完成的截图不花这份力气。
    private func readLater() {
        forgetText()
        let token = liveToken
        DispatchQueue.main.asyncAfter(deadline: .now()+0.25) { [weak self] in
            guard let self, token == self.liveToken, let selection = self.selection,
                  let part = self.crop(selection) else { return }
            let job = DispatchWorkItem {
                let found = try? LiveText.read(part)
                DispatchQueue.main.async { [weak self] in
                    guard let self, token == self.liveToken else { return }
                    self.recognizing = false
                    self.live = found
                    self.refresh()
                }
            }
            self.readJob = job
            self.recognizing = true
            self.refresh()
            Self.readQueue.async(execute: job)
        }
    }

    private func forgetText() {
        liveToken += 1
        readJob?.cancel()
        readJob = nil
        recognizing = false
        live = nil; picked = nil; anchor = nil
    }

    /// 只有「移动」状态能划字；选了标注工具时拖动是画图。
    private var selectable: LiveText? {
        guard canvas?.tool == nil, canvas?.reviewing != true, canvas?.field == nil, !busy else { return nil }
        return live
    }
    private func pixel(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - (selection?.minX ?? 0))*scale, y: (p.y - (selection?.minY ?? 0))*scale)
    }
    /// 被马赛克或实色遮挡盖住的字不能划出来。
    private func hidden(_ cell: CGRect) -> Bool {
        canvas?.marks.contains { mark in
            guard mark.tool == .mask || mark.tool == .pixelate else { return false }
            let covered = mark.frame.intersection(cell)
            return !covered.isNull && covered.width*covered.height > cell.width*cell.height*0.2
        } ?? false
    }
    private func overText(_ p: CGPoint) -> Bool {
        guard let text = selectable, let selection, selection.contains(p), let i = text.line(at: pixel(p)) else {
            return false
        }
        let x = pixel(p).x, cells = text.lines[i].cells
        guard let cell = cells.first(where: { x < $0.maxX }) ?? cells.last else { return false }
        return !hidden(cell)
    }
    var pickedText: String {
        guard let picked, let text = selectable else { return "" }
        return text.string(picked.from, picked.to, hidden: hidden)
    }

    /// 松开鼠标即复制，不用再按 ⌘C。
    private func copyPicked() {
        let text = pickedText
        if text.isEmpty { picked = nil; status = idleStatus }
        else { status = copy(text) ? L("已复制 \(text.count) 字 · 回车关闭 · 点空白处取消", "Copied \(text.count) characters · Return closes") : L("复制失败", "Copy failed") }
        refresh()
    }

    func dropPicked() {
        guard picked != nil else { return }
        picked = nil
        status = idleStatus
        refresh()
    }

    /// 取字不是另一套框选：对当前选区继续操作；还没点定时用正在高亮的那一块。
    func extractText() {
        if selection == nil {
            guard start == nil, let hover else { return }
            select(hover)
        }
        perform(.ocr)
    }

    private func place() {
        guard let selection, let toolbar else { return }
        let size = toolbar.frame.size
        var y = selection.maxY + 8
        if y + size.height > bounds.height - 4 { y = selection.minY - size.height - 8 }
        if y < 4 { y = selection.maxY - size.height - 10 }
        let x = min(max(selection.maxX - size.width, 6), bounds.width - size.width - 6)
        toolbar.setFrameOrigin(CGPoint(x: x, y: max(4, y)))
    }

    private func reselect() {
        canvas?.removeFromSuperview(); canvas = nil
        toolbar?.removeFromSuperview(); toolbar = nil
        selection = nil
        busy = false
        warned = nil
        forgetText()
        start = nil; grab = nil
        window?.makeFirstResponder(self)
        if let cursor { track(cursor) }
        redraw()
        changed?()
    }

    private func resize(to rect: CGRect) {
        // 正在识别、或遮挡还没确认时，底图不能换：候选框是按现在的画面算的，挪动就会清掉或错位。
        guard let canvas, let old = selection, !busy, !canvas.reviewing else { return }
        let area = snapped(rect)
        guard area.width >= 8, area.height >= 8, let part = crop(area) else { return }
        selection = area
        canvas.frame.origin = area.origin
        canvas.rebase(part, shift: CGPoint(x: ((old.minX-area.minX)*scale).rounded(),
                                           y: ((old.minY-area.minY)*scale).rounded()))
        canvas.frame.origin = area.origin
        place()
        if area != old { status = idleStatus; readLater() }
        refresh()
    }

    private func refresh() {
        guard let canvas, let toolbar else { return }
        var note = status
        if status == idleStatus && canvas.tool == nil {
            if selectable?.isEmpty == false { note = textStatus }
            else if recognizing { note = L("正在识别图中文字… · 回车复制图片", "Reading text… · Return copies the image") }
        }
        if canvas.reviewing {
            note = L("将遮挡 \(canvas.candidates.count - canvas.skipped.count)/\(canvas.candidates.count) 处，点框切换，回车确认", "Masking \(canvas.candidates.count - canvas.skipped.count)/\(canvas.candidates.count) · Click to toggle · Return confirms")
        }
        toolbar.show(tool: canvas.tool, color: colorIndex, width: widthIndex, canUndo: canvas.canUndo,
                     canRedo: canvas.canRedo, reviewing: canvas.reviewing, busy: busy, status: note)
        redraw()
        changed?()
    }

    // MARK: 操作

    func perform(_ action: ToolbarAction) {
        if action == .close { done?(nil); return }
        guard let canvas, let selection, !busy else { return }
        switch action {
        case .tool(let t):
            picked = nil; anchor = nil
            canvas.tool = t
            status = t.map { $0 == .text ? L("点击输入 · 拖动移动 · 拖角缩放 · 双击改字", "Click to type · Drag to move · Corners resize")
                                         : L("拖动绘制 · 拖标注移动 · 拖圆点缩放 · Delete 删除", "Drag to draw · Drag marks to move · Dots resize") }
                ?? idleStatus
            if let t, t == .mask { status = L("实色遮挡会盖在最上层", "Solid masks always stay on top") }
        case .color(let i): colorIndex = i; canvas.ink = palette[i]
        case .width(let i): widthIndex = i; canvas.thickness = [2, 3, 5][i]
        case .undo: canvas.step(back: true)
        case .redo: canvas.step(back: false)
        case .mask: canvas.reviewing ? acceptMasks() : findSensitive()
        case .confirm, .save, .pin, .ocr:
            if canvas.reviewing { if action == .confirm { acceptMasks() }; return }
            guard let exported = try? canvas.export() else { return }
            let result = detached(exported)
            switch action {
            case .confirm: done?(.copy(result))
            case .save: done?(.save(result))
            case .pin: done?(.pin(result))
            default: done?(.ocr(result))
            }
            return
        case .scroll, .record:
            guard !canvas.reviewing else { return }
            canvas.finishText()
            // 长图和录屏取的是实时画面，画好的标注和遮挡带不过去。先说清楚，再点一次才继续。
            // 双击算一次，免得提醒还没看见就过去了。
            let now = ProcessInfo.processInfo.systemUptime
            let seen = warned?.action == action && warned?.revision == canvas.revision
            if !canvas.marks.isEmpty && (!seen || now - (warned?.at ?? now) < NSEvent.doubleClickInterval) {
                if !seen { warned = (action, canvas.revision, now) }
                status = L("长图和录屏不会带上标注和遮挡 · 再点一次继续", "Marks and masks won't carry over · Click again to go on")
                break
            }
            done?(action == .scroll ? .scroll(selection) : .record(selection))
            return
        case .close: return
        }
        refresh()
        window?.invalidateCursorRects(for: self)
    }

    private func acceptMasks() {
        guard let canvas else { return }
        let count = canvas.candidates.count - canvas.skipped.count
        status = L("已遮挡 \(count) 处，请检查有无遗漏", "Masked \(count) · Check for anything missed")
        canvas.acceptMasks()
    }

    private func findSensitive() {
        guard let canvas, let frame = try? canvas.export() else { return }
        busy = true
        canvas.locked = true
        status = L("正在本机识别…", "Reading on this Mac…")
        refresh()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Privacy.candidates(frame) }
            DispatchQueue.main.async { [weak self, weak canvas] in
                guard let self, let canvas, canvas === self.canvas else { return }
                self.busy = false
                canvas.locked = false
                switch result {
                case .success(let boxes):
                    self.status = boxes.isEmpty ? L("未发现敏感信息，请人工复核", "Nothing sensitive found · Please check yourself") : ""
                    canvas.candidates = boxes
                case .failure(let error): self.status = error.localizedDescription
                }
                canvas.update()
            }
        }
    }

    // MARK: 鼠标

    /// 在选区里没有标注的地方双击：复制图片并结束。返回 true 表示这一下已经处理掉了。
    func intercept(_ event: NSEvent) -> Bool {
        guard let canvas else { beforeClick = nil; clickedMark = false; return false }
        if event.clickCount == 1 {
            // 以第一下之前的画面为准：序号工具第一下自己就会放一个标注。
            clickedMark = canvas.isAnnotated(at: pixel(location(event)))
            // 正在打字时，这一下只是结束输入，输入好的字不能算作误画。
            beforeClick = canvas.field == nil ? canvas.moment : nil
            return false
        }
        let p = location(event)
        guard event.clickCount == 2, !clickedMark, let selection, selection.insetBy(dx: -6, dy: -6).contains(p),
              toolbar?.frame.contains(p) != true, !canvas.reviewing, !busy else { return false }
        // 空的输入框直接撤掉；打好的字由导出时收进画面。
        if canvas.field?.stringValue.isEmpty == true { canvas.finishText(cancelled: true) }
        if let beforeClick { canvas.rewind(to: beforeClick) }
        beforeClick = nil
        perform(.confirm)
        return true
    }

    private func handles(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY),
         CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
    }

    private func handle(at p: CGPoint) -> Int? {
        guard let selection, canvas?.reviewing != true, !busy else { return nil }
        return handles(selection).firstIndex { hypot($0.x-p.x, $0.y-p.y) <= 7 }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = superview.map { convert(point, from: $0) } ?? point
        if let toolbar, toolbar.frame.contains(p) { return super.hitTest(point) }
        if handle(at: p) != nil { return self }
        return super.hitTest(point)
    }

    override func mouseEntered(with event: NSEvent) { window?.makeKey() }
    override func mouseExited(with event: NSEvent) {
        if selection == nil { cursor = nil; hover = nil; redraw() }
    }
    override func mouseMoved(with event: NSEvent) {
        let p = location(event)
        if selection == nil { track(p) }
        updateCursor(p)
    }

    private func updateCursor(_ p: CGPoint) {
        if let toolbar, toolbar.frame.contains(p) { NSCursor.arrow.set(); return }
        if let h = handle(at: p) {
            if h == 1 || h == 5 { NSCursor.resizeUpDown.set() }
            else if h == 3 || h == 7 { NSCursor.resizeLeftRight.set() }
            else { NSCursor.crosshair.set() }
        } else if let canvas, let cursor = canvas.pointer(at: CGPoint(x: (p.x-canvas.frame.minX)*scale,
                                                                     y: (p.y-canvas.frame.minY)*scale)) {
            cursor.set()
        } else if overText(p) {
            NSCursor.iBeam.set()
        } else if let selection, canvas?.tool == nil, selection.contains(p) {
            NSCursor.openHand.set()
        } else { NSCursor.crosshair.set() }
    }

    override func mouseDown(with event: NSEvent) {
        let p = location(event)
        if let selection {
            if let h = handle(at: p) { grab = (h, selection, p) }
            else if selection.contains(p) {
                canvas?.finishText()
                canvas?.deselect()
                // 落在文字上就是划选（按住 ⌥ 仍是拖动选区）。
                if !event.modifierFlags.contains(.option), overText(p), let text = selectable {
                    dropPicked()
                    anchor = text.caret(at: pixel(p))
                    NSCursor.iBeam.set()
                    redraw()
                    return
                }
                dropPicked(); grab = (-1, selection, p); NSCursor.closedHand.set()
            } else {
                canvas?.finishText()
            }
            return
        }
        start = p
        dragged = false
        cursor = p
    }

    override func mouseDragged(with event: NSEvent) {
        let p = location(event)
        if let anchor, let text = selectable {
            picked = (anchor, text.caret(at: pixel(p)))
            redraw()
            return
        }
        if let grab {
            var r = grab.rect
            let dx = p.x-grab.point.x, dy = p.y-grab.point.y
            if grab.handle < 0 {
                r.origin.x = min(max(r.minX+dx, 0), bounds.width-r.width)
                r.origin.y = min(max(r.minY+dy, 0), bounds.height-r.height)
            } else {
                var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
                if [0, 6, 7].contains(grab.handle) { minX += dx }
                if [2, 3, 4].contains(grab.handle) { maxX += dx }
                if [0, 1, 2].contains(grab.handle) { minY += dy }
                if [4, 5, 6].contains(grab.handle) { maxY += dy }
                r = box(CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: maxY))
            }
            resize(to: r)
            return
        }
        guard let start else { return }
        cursor = p
        if !dragged && hypot(p.x-start.x, p.y-start.y) < 4 { return }
        dragged = true
        hover = snapped(box(start, p))
        redraw()
    }

    override func mouseUp(with event: NSEvent) {
        if anchor != nil {
            anchor = nil
            if picked != nil { copyPicked() }
            return
        }
        if grab != nil { grab = nil; redraw(); return }
        guard let start else { return }
        let p = location(event)
        self.start = nil
        if dragged {
            let area = box(start, p)
            if area.width >= 4 && area.height >= 4 { select(area) }
            else { track(p) }
        } else {
            // 单击即采用当前预框选的窗口或元素。
            if hover == nil { track(p) }
            if let hover { select(hover) }
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if selection != nil { reselect() } else { done?(nil) }
    }

    override func scrollWheel(with event: NSEvent) {
        scrollAccumulator += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 12
        guard abs(scrollAccumulator) >= 12 else { return }
        let step = scrollAccumulator > 0 ? 1 : -1
        scrollAccumulator = 0
        if selection == nil { deeper(step) }
        else if canvas?.tool != nil {
            perform(.width(min(max(widthIndex + step, 0), 2)))
        }
    }

    // MARK: 键盘

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // 带修饰键的取字组合先于其他处理，正在输入标注文字时也有效。
        if Hotkeys.matches("ocr", event) { extractText(); return true }
        guard event.modifierFlags.contains(.command),
              !(window?.firstResponder is NSTextView) else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "z": perform(event.modifierFlags.contains(.shift) ? .redo : .undo)
        case "c": if pickedText.isEmpty { perform(.confirm) } else { copyPicked() }
        case "a":
            guard let text = selectable, !text.isEmpty else { return super.performKeyEquivalent(with: event) }
            picked = (LiveText.Position(line: 0, index: 0), text.end)
            copyPicked()
        case "s": perform(.save)
        case "w": done?(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        // 按住不放只对方向键有意义；其余的键重复触发，会把「再按一次才继续」的确认直接冲过去。
        if event.isARepeat && !(123...126).contains(event.keyCode) { return }
        if event.keyCode == 53 { done?(nil); return }
        if Hotkeys.matches("ocr", event) { extractText(); return }
        if selection == nil {
            switch event.keyCode {
            case 49: select(bounds)                       // 空格：整屏
            case 36: if let hover { select(hover) }       // 回车：当前预框选
            case 48: elementMode.toggle(); level = 0; if let cursor { track(cursor) }  // Tab
            case 126: deeper(1)
            case 125: deeper(-1)
            default:
                if key == "c", let cursor, let color = colorText(at: cursor) {
                    _ = copy(color)
                    done?(nil)
                }
            }
            return
        }
        switch event.keyCode {
        case 36, 76: if pickedText.isEmpty { perform(.confirm) } else { done?(nil) }
        case 51, 117: canvas?.deleteSelected()
        case 123...126:
            guard var r = selection else { return }
            let step = event.modifierFlags.contains(.shift) ? 10 : 1/scale
            if event.keyCode == 123 { r.origin.x -= step }
            if event.keyCode == 124 { r.origin.x += step }
            if event.keyCode == 126 { r.origin.y -= step }
            if event.keyCode == 125 { r.origin.y += step }
            if bounds.contains(r) { resize(to: r) }
        default:
            if let n = Int(key), (1...9).contains(n) { perform(.tool(Tool(rawValue: n-1))); return }
            let actions: [String: ToolbarAction] = ["v": .tool(nil), "m": .mask, "o": .ocr, "l": .scroll,
                                                    "r": .record, "p": .pin]
            if let action = actions[key] { perform(action) }
        }
    }

    /// 单按 Shift 在 HEX 和 RGB 之间切换，选过的格式会记住。
    override func flagsChanged(with event: NSEvent) {
        let held = event.modifierFlags.intersection([.shift, .control, .option, .command])
        guard selection == nil, held == .shift else { return super.flagsChanged(with: event) }
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "colorRGB"), forKey: "colorRGB")
        refresh()
    }

    // MARK: 绘制

    private func color(at p: CGPoint) -> (r: Int, g: Int, b: Int)? {
        let x = min(Int(p.x*scale), image.width-1), y = min(Int(p.y*scale), image.height-1)
        guard x >= 0, y >= 0, let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let context = bitmap(1, 1) else { return nil }
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return (Int(data[2]), Int(data[1]), Int(data[0]))
    }

    /// 按当前格式写出的色值，复制的就是它。
    func colorText(at p: CGPoint) -> String? {
        guard let c = color(at: p) else { return nil }
        return UserDefaults.standard.bool(forKey: "colorRGB")
            ? "rgb(\(c.r), \(c.g), \(c.b))" : String(format: "#%02X%02X%02X", c.r, c.g, c.b)
    }

    fileprivate func drawShade() {
        let focus = selection ?? hover
        NSColor.black.withAlphaComponent(focus == nil ? 0.25 : 0.42).setFill()
        let path = NSBezierPath(rect: bounds)
        path.windingRule = .evenOdd
        if let focus { path.append(NSBezierPath(rect: focus)) }
        path.fill()
        guard let focus else { return }
        let tint = Theme.frameColor
        let outline = NSBezierPath(rect: focus.insetBy(dx: -0.5, dy: -0.5))
        let weight: CGFloat = selection == nil && !dragged ? 3 : 1.5
        // 外圈一道深色描边，浅色画面上配浅色边框也能看清。
        NSColor.black.withAlphaComponent(0.35).setStroke()
        outline.lineWidth = weight + 2
        outline.stroke()
        tint.setStroke()
        outline.lineWidth = weight
        outline.stroke()
        if let picked, let text = selectable, let selection {
            NSColor.systemBlue.withAlphaComponent(0.32).setFill()
            for r in text.highlights(picked.from, picked.to, hidden: hidden) {
                NSBezierPath(rect: CGRect(x: selection.minX + r.minX/scale, y: selection.minY + r.minY/scale,
                                          width: r.width/scale, height: r.height/scale))
                    .fill()
            }
        }
        if selection != nil && canvas?.reviewing != true {
            for h in handles(focus) {
                let dot = NSBezierPath(ovalIn: CGRect(x: h.x-4, y: h.y-4, width: 8, height: 8))
                tint.setFill(); dot.fill()
                (tint.luminance > 0.7 ? NSColor.black : NSColor.white).setStroke()
                dot.lineWidth = 1.5; dot.stroke()
            }
        }
        var label = "\(Int((focus.width*scale).rounded())) × \(Int((focus.height*scale).rounded()))"
        if selection == nil {
            if !dragged { label = "\(hoverName)  ·  " + label }
        }
        let y = focus.minY > 30 ? focus.minY - 26 : focus.minY + 8
        chip(label, at: CGPoint(x: min(max(focus.minX + 8, 8), bounds.width - 220), y: y))
        if selection == nil {
            let tips = L("单击选中 · 拖动框选 · 空格全屏", "Click to pick · Drag to frame · Space: full screen") +
                (levels.count > 1 ? L(" · 滚轮切换层级", " · Scroll: level") : "") +
                (Detect.elementsAllowed ? L(" · Tab 窗口/元素", " · Tab: window/element") : "") +
                L(" · Esc 取消", " · Esc: cancel")
            let size = (tips as NSString).size(withAttributes: chipAttributes)
            chip(tips, at: CGPoint(x: bounds.midX - size.width/2, y: bounds.height - 56))
            if let cursor { loupe(at: cursor) }
        }
    }

    private var chipAttributes: [NSAttributedString.Key: Any] {
        [.foregroundColor: NSColor.white, .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)]
    }

    private func chip(_ text: String, at point: CGPoint) {
        let size = (text as NSString).size(withAttributes: chipAttributes)
        NSColor.black.withAlphaComponent(0.82).setFill()
        NSBezierPath(roundedRect: CGRect(origin: point, size: size).insetBy(dx: -8, dy: -4),
                     xRadius: 6, yRadius: 6).fill()
        (text as NSString).draw(at: point, withAttributes: chipAttributes)
    }

    /// 像素放大镜：对齐边缘和取色用。一张卡片，上面是带网格的像素，下面是色值、坐标和按键。
    private func loupe(at p: CGPoint) {
        let columns = 17, rows = 11, unit: CGFloat = 10
        let width = unit*CGFloat(columns), view = unit*CGFloat(rows), height = view + 68
        var x = p.x + 18, y = p.y + 18
        if x + width > bounds.width - 6 { x = p.x - 18 - width }
        if y + height > bounds.height - 6 { y = p.y - 18 - height }
        let card = CGRect(x: x, y: y, width: width, height: height)
        let shape = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.set()
        NSColor(white: 0.11, alpha: 1).setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        let px = Int(p.x*scale), py = Int(p.y*scale)
        let source = CGRect(x: px - columns/2, y: py - rows/2, width: columns, height: rows)
        let visible = source.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if let part = image.cropping(to: visible) {
            let r = CGRect(x: x + (visible.minX-source.minX)*unit, y: y + (visible.minY-source.minY)*unit,
                           width: visible.width*unit, height: visible.height*unit)
            NSGraphicsContext.current?.imageInterpolation = .none
            NSImage(cgImage: part, size: visible.size).draw(in: r, from: .zero, operation: .copy, fraction: 1,
                respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
        }
        let center = CGRect(x: x + unit*CGFloat(columns/2), y: y + unit*CGFloat(rows/2), width: unit, height: unit)
        // 十字线只铺在中心像素之外，中心颜色保持原样。
        Theme.frameColor.withAlphaComponent(0.3).setFill()
        for bar in [CGRect(x: x, y: center.minY, width: center.minX - x, height: unit),
                    CGRect(x: center.maxX, y: center.minY, width: x + width - center.maxX, height: unit),
                    CGRect(x: center.minX, y: y, width: unit, height: center.minY - y),
                    CGRect(x: center.minX, y: center.maxY, width: unit, height: y + view - center.maxY)] {
            bar.fill(using: .sourceOver)
        }
        // 中灰网格在纯白和纯黑上都看得见。
        NSColor(white: 0.5, alpha: 0.28).setFill()
        for i in 1..<columns { CGRect(x: x + CGFloat(i)*unit, y: y, width: 0.5, height: view).fill(using: .sourceOver) }
        for i in 1..<rows { CGRect(x: x, y: y + CGFloat(i)*unit, width: width, height: 0.5).fill(using: .sourceOver) }
        // 白框外再套黑框，任何底色上都认得出取的是哪一格。
        NSColor.white.setStroke()
        NSBezierPath(rect: center.insetBy(dx: -0.5, dy: -0.5)).stroke()
        NSColor.black.setStroke()
        NSBezierPath(rect: center.insetBy(dx: -1.5, dy: -1.5)).stroke()
        NSColor(white: 0.11, alpha: 1).setFill()
        CGRect(x: x, y: y + view, width: width, height: height - view).fill()

        func line(_ text: String, _ at: CGPoint, _ size: CGFloat, _ alpha: CGFloat, _ weight: NSFont.Weight = .regular) {
            (text as NSString).draw(at: at, withAttributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(alpha),
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)])
        }
        if let c = color(at: p), let text = colorText(at: p) {
            let swatch = NSBezierPath(roundedRect: CGRect(x: x + 10, y: y + view + 9, width: 14, height: 14),
                                      xRadius: 3, yRadius: 3)
            NSColor(srgbRed: CGFloat(c.r)/255, green: CGFloat(c.g)/255, blue: CGFloat(c.b)/255, alpha: 1).setFill()
            swatch.fill()
            NSColor.white.withAlphaComponent(0.45).setStroke()
            swatch.stroke()
            line(text, CGPoint(x: x + 31, y: y + view + 8), 12.5, 1, .semibold)
        }
        line("X \(px)   Y \(py)", CGPoint(x: x + 10, y: y + view + 29), 11, 0.7)
        line(L("C 复制色值 · ⇧ 换格式", "C copy · ⇧ HEX/RGB"), CGPoint(x: x + 10, y: y + view + 47), 11, 0.5)
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.22).setStroke()
        shape.stroke()
    }
}
