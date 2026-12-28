import AppKit
import UniformTypeIdentifiers

/// 自检时换成临时剪贴板。
var clipboard = NSPasteboard.general

@discardableResult
func copyLocal(_ data: Data, type: NSPasteboard.PasteboardType) -> Bool {
    let board = clipboard
    board.prepareForNewContents(with: .currentHostOnly)
    return board.setData(data, forType: type)
}

func copyFiles(_ files: [URL]) -> Bool {
    let board = clipboard
    board.prepareForNewContents(with: .currentHostOnly)
    return board.writeObjects(files.map { $0 as NSURL })
}

/// 稍后才写剪贴板的一次复制（长图要先压缩，取字要先识别）。发起时领一张票，
/// 写之前看它还算不算数：期间又复制了别的，不管是在本应用还是别处，都不能再盖上去。
struct CopyTicket {
    private static var latest = 0
    private let number: Int
    private let count: Int
    init() {
        Self.latest += 1
        number = Self.latest
        count = clipboard.changeCount
    }
    var valid: Bool { number == Self.latest && clipboard.changeCount == count }
}

func copyText(_ text: String) -> Bool {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
    let board = clipboard
    board.prepareForNewContents(with: .currentHostOnly)
    return board.setString(text, forType: .string)
}

func recognize(_ image: CGImage, done: @escaping (Result<String,Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        let result = Result { try TextReader.read(image) }
        DispatchQueue.main.async { done(result) }
    }
}

func button(_ title: String, _ target: AnyObject, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: target, action: action)
    b.bezelStyle = .rounded
    b.sizeToFit()
    return b
}

final class EditorWindow: NSWindow {
    var shortcut: ((NSEvent) -> Bool)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil && shortcut?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

final class Editor: NSObject, NSWindowDelegate {
    let window: EditorWindow
    let canvas: Canvas
    let scroll = NSScrollView()
    let status = NSTextField(labelWithString: "")
    let tools = NSSegmentedControl()
    let colors = NSPopUpButton()
    let widths = NSPopUpButton()
    var back: NSButton!
    var forward: NSButton!
    var reader: NSButton!
    var redact: NSButton!
    var copyButton: NSButton!
    var saveButton: NSButton!
    var done: ((String?) -> Void)?
    var output: ((Data) -> Void)?
    var pin: ((CGImage) -> Void)?
    var notice: String?
    /// 底图本身在别处有一份（截图库里的文件）；false 表示关掉就没了。
    var stored = false
    /// 用户在关窗确认里选了留下。
    var stayed: (() -> Void)?
    /// 上次复制、保存或贴图时，以及上次存进截图库时的标注版本。
    private var kept: Int?
    private var archived: Int?
    var unsaved: Bool {
        if canvas.field?.stringValue.isEmpty == false { return true }
        if stored && canvas.marks.isEmpty { return false }
        return kept != canvas.revision
    }
    var reading = false
    var fit: CGFloat = 1

    init(_ image: CGImage, scale: CGFloat, screen: NSScreen) {
        let available = screen.visibleFrame.insetBy(dx: 24, dy: 24)
        let w = min(available.width, max(780, CGFloat(image.width)/scale + 28))
        let h = min(available.height-24, max(315, CGFloat(image.height)/scale + 118))
        let rect = CGRect(x: available.midX-w/2, y: available.midY-h/2, width: w, height: h)
        window = EditorWindow(contentRect: rect, styleMask: [.titled,.closable,.resizable,.miniaturizable],
                              backing: .buffered, defer: false)
        canvas = Canvas(image: image, scale: scale)
        super.init()
        window.title = "CaptureAnything    ·    \(image.width) × \(image.height)"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = CGSize(width: 710,height: 288)
        window.shortcut = { [weak self] event in
            guard let self, NSApp.modalWindow == nil else { return false }
            // 正在输入标注文字时，回车和 Esc 交给输入框。
            if self.window.firstResponder is NSTextView { return false }
            if event.keyCode == 53 { self.window.performClose(nil); return true }
            if event.keyCode == 36 { self.copyImage(); return true }
            guard event.modifierFlags.contains(.command) else { return false }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "z": self.canvas.step(back: !event.modifierFlags.contains(.shift))
            case "s": self.save()
            case "c": self.copyImage()
            case "t": self.ocr()
            case "w": self.window.performClose(nil)
            default: return false
            }
            return true
        }
        let root = window.contentView!
        tools.segmentCount = Tool.allCases.count
        tools.trackingMode = .selectOne
        tools.segmentStyle = .rounded
        tools.target = self; tools.action = #selector(setTool)
        for t in Tool.allCases {
            if let img = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title) {
                tools.setImage(img, forSegment: t.rawValue)
            } else { tools.setLabel(t.title, forSegment: t.rawValue) }
            tools.setToolTip(t.title, forSegment: t.rawValue)
            tools.setWidth(33, forSegment: t.rawValue)
        }
        tools.selectedSegment = 0
        colors.addItems(withTitles: paletteNames)
        colors.target = self; colors.action = #selector(setTool)
        widths.addItems(withTitles: [L("细", "Thin"),L("中", "Medium"),L("粗", "Thick")])
        widths.selectItem(at: 1)
        widths.target = self; widths.action = #selector(setTool)
        back = button(L("撤销", "Undo"), self, #selector(undoOne))
        forward = button(L("重做", "Redo"), self, #selector(redoOne))
        redact = button(L("自动打码", "Auto Mask"),self,#selector(autoCover))
        redact.toolTip = L("本地识别敏感信息，逐项确认后实色遮挡", "Find sensitive text on this Mac, review it, then cover it with solid masks")
        let top = NSStackView(views: [tools, colors, widths, back!, forward!, redact!])
        top.orientation = .horizontal
        top.spacing = 8
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = .underPageBackgroundColor
        scroll.documentView = canvas
        status.lineBreakMode = .byTruncatingTail
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        reader = button(L("识别文字", "Read Text"), self, #selector(ocr))
        reader.toolTip = L("识别当前画面，检查后复制 ⌘T", "Read this image, review, then copy ⌘T")
        saveButton = button(L("存为 PNG", "Save PNG"),self,#selector(save))
        saveButton.toolTip = "⌘S"
        copyButton = button(L("复制图片", "Copy Image"),self,#selector(copyImage))
        copyButton.keyEquivalent = "\r"
        let bottom = NSStackView(views: [button("−",self,#selector(smaller)),button(L("适宽", "Fit"),self,#selector(reset)),
            button("＋",self,#selector(bigger)), status, reader!, button(L("钉在屏幕上", "Pin"),self,#selector(pinImage)), saveButton!, copyButton!])
        bottom.orientation = .horizontal
        bottom.spacing = 8
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for v: NSView in [top,scroll,bottom] {
            root.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            top.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -9),
            bottom.bottomAnchor.constraint(equalTo: root.bottomAnchor,constant: -10),
            bottom.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            bottom.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12)
        ])
        canvas.changed = { [weak self] in self?.refresh() }
        root.layoutSubtreeIfNeeded()
        fit = min(1/scale, (w-20)/CGFloat(image.width))
        // 横向长图按宽度缩就成了一条细线：改为按高度放满，左右滚动着看。
        if image.width > image.height*4 {
            fit = min(1/scale, max(fit, (scroll.contentSize.height-20)/CGFloat(image.height)))
        }
        canvas.resize(fit)
        canvas.scroll(.zero)
        refresh()
        window.makeFirstResponder(canvas)
    }
    func show() { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
    func windowWillClose(_ notification: Notification) { done?(notice); done = nil }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard unsaved else { return true }
        let alert = NSAlert()
        alert.messageText = L("关闭前要保留这张图吗？", "Keep this image before closing?")
        alert.informativeText = stored ? L("标注还没有复制或保存，关闭后会丢失。", "Your annotations haven't been copied or saved.")
            : L("这张图还没有复制或保存，关闭后会丢失。", "This image hasn't been copied or saved.")
        alert.addButton(withTitle: L("复制并关闭", "Copy and Close"))
        alert.addButton(withTitle: L("放弃", "Discard"))
        alert.addButton(withTitle: L("取消", "Cancel")).keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn: self.copyImage(); if self.window.isVisible { self.stayed?() }
            case .alertSecondButtonReturn: self.window.close()
            default: self.stayed?()
            }
        }
        return false
    }
    /// 图片已经交到用户手里：记下来，并按设置存进截图库。同一版只存一次，没改过的原图不重复存。
    private func keep(_ data: Data) {
        kept = canvas.revision
        guard archived != canvas.revision, !(stored && canvas.marks.isEmpty) else { return }
        archived = canvas.revision
        output?(data)
    }
    func refresh() {
        let available = !reading && !canvas.reviewing
        copyButton.isEnabled = available
        saveButton.isEnabled = available
        reader.isEnabled = available
        tools.isEnabled = available
        colors.isEnabled = available
        widths.isEnabled = available
        redact.isEnabled = !reading
        redact.title = canvas.reviewing ? L("确认打码", "Confirm Mask") : L("自动打码", "Auto Mask")
        back.isEnabled = available && canvas.canUndo
        forward.isEnabled = available && canvas.canRedo
        if canvas.reviewing {
            status.stringValue = L("将遮挡 \(canvas.candidates.count-canvas.skipped.count)/\(canvas.candidates.count) 处，点击框可切换", "Masking \(canvas.candidates.count-canvas.skipped.count)/\(canvas.candidates.count) · Click a box to toggle")
            return
        }
        if reading { status.stringValue = L("正在本机识别…", "Reading on this Mac…"); return }
        status.stringValue = L("\(Int((canvas.zoom*100).rounded()))%   ·   \(canvas.tool?.title ?? "")   ·   \(canvas.marks.count) 处标注", "\(Int((canvas.zoom*100).rounded()))%   ·   \(canvas.tool?.title ?? "")   ·   \(canvas.marks.count) marks")
    }
    @objc func setTool() {
        canvas.tool = Tool(rawValue: tools.selectedSegment) ?? .rectangle
        canvas.ink = palette[colors.indexOfSelectedItem]
        canvas.thickness = [CGFloat(2),3,5][widths.indexOfSelectedItem]
        refresh()
    }
    @objc func undoOne() { canvas.step(back: true) }
    @objc func redoOne() { canvas.step(back: false) }
    @objc func bigger() { canvas.resize(min(4,canvas.zoom*1.25)); refresh() }
    @objc func smaller() { canvas.resize(max(0.025,canvas.zoom/1.25)); refresh() }
    @objc func reset() {
        fit = min(3, max(1,scroll.contentSize.width-2)/CGFloat(canvas.image.width))
        canvas.resize(fit); refresh()
    }
    @objc func autoCover() {
        guard !reading else { return }
        if canvas.reviewing {
            let count = canvas.candidates.count - canvas.skipped.count
            canvas.acceptMasks()
            status.stringValue = L("已遮挡 \(count) 处，请检查有无遗漏", "Masked \(count) · Check for anything missed")
            return
        }
        do {
            let frame = try canvas.export()
            reading = true
            canvas.locked = true
            refresh()
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try Privacy.candidates(frame) }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.reading = false
                    self.canvas.locked = false
                    self.refresh()
                    switch result {
                    case .success(let boxes):
                        guard let first = boxes.first else {
                            self.status.stringValue = L("未发现候选，请人工复核", "No candidates · Please check yourself")
                            return
                        }
                        self.canvas.candidates = boxes
                        self.canvas.update()
                        let z = self.canvas.zoom
                        self.canvas.scrollToVisible(first.applying(CGAffineTransform(scaleX: z,y: z)))
                    case .failure(let error): self.status.stringValue = error.localizedDescription
                    }
                }
            }
        } catch { status.stringValue = error.localizedDescription }
    }
    @objc func copyImage() {
        guard !reading, !canvas.reviewing else { NSSound.beep(); return }
        do {
            let bytes = try png(canvas.export())
            guard copyLocal(bytes, type: .png) else { status.stringValue = L("无法写入剪贴板", "Couldn't write to the clipboard"); return }
            keep(bytes)
            notice = L("图片已复制", "Image copied")
            window.close()
        } catch { status.stringValue = error.localizedDescription }
    }
    @objc func save() {
        guard !reading, !canvas.reviewing else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        panel.nameFieldStringValue = "Capture-\(formatter.string(from: Date())).png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                let data = try png(self.canvas.export())
                try data.write(to: url, options: .atomic)
                let copied = copyLocal(data, type: .png)
                self.keep(data)
                self.status.stringValue = copied ? L("已保存 PNG 并复制", "PNG saved and copied")
                    : L("已保存 PNG，但无法写入剪贴板", "PNG saved, but couldn't write to the clipboard")
            } catch { NSAlert(error: error).beginSheetModal(for: self.window) }
        }
    }
    @objc func pinImage() {
        guard !reading, !canvas.reviewing else { NSSound.beep(); return }
        do {
            let frame = try canvas.export()
            let data = try png(frame)
            if !copyLocal(data, type: .png) { status.stringValue = L("无法写入剪贴板", "Couldn't write to the clipboard") }
            keep(data)
            pin?(frame)
        } catch { status.stringValue = error.localizedDescription }
    }
    @objc func ocr() {
        guard !reading, !canvas.reviewing, window.attachedSheet == nil else { return }
        do {
            let frame = try canvas.export()
            reading = true
            canvas.locked = true
            refresh()
            recognize(frame) { [weak self] result in
                guard let self else { return }
                self.canvas.locked = false
                self.reading = false
                self.reader.isEnabled = true
                self.refresh()
                switch result {
                case .success(let text): self.review(text)
                case .failure(let error): self.status.stringValue = error.localizedDescription
                }
            }
        } catch { status.stringValue = error.localizedDescription }
    }
    func review(_ text: String) {
        let alert = NSAlert()
        alert.messageText = L("识别结果", "Recognized Text")
        alert.informativeText = L("可直接修改。选中部分文字后按 ⌘C 仅复制选区。", "Editable. Select part of it and press ⌘C to copy just that.")
        let area = NSScrollView(frame: NSRect(x: 0,y: 0,width: 445,height: 232))
        area.hasVerticalScroller = true
        area.borderType = .bezelBorder
        let field = NSTextView(frame: NSRect(origin: .zero, size: area.contentSize))
        field.isRichText = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.font = .systemFont(ofSize: 15)
        field.textContainerInset = NSSize(width: 8,height: 8)
        field.autoresizingMask = [.width]
        field.isVerticallyResizable = true
        field.textContainer?.widthTracksTextView = true
        field.string = text
        area.documentView = field
        alert.accessoryView = area
        alert.addButton(withTitle: L("复制全部", "Copy All"))
        alert.addButton(withTitle: L("返回", "Back"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn {
                self?.status.stringValue = copyText(field.string) ? L("文字已复制", "Text copied") : L("未复制文字", "Text not copied")
            }
        }
    }
}
