import AppKit
import ServiceManagement

private final class Cell: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("shot")
    private let picture = NSImageView()
    private let caption = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    var represented: URL?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 190, height: 152))
        view.wantsLayer = true
        view.layer?.cornerRadius = 8
        picture.imageScaling = .scaleProportionallyDown
        picture.frame = NSRect(x: 8, y: 28, width: 174, height: 116)
        // 拖动事件留给列表处理，这样缩略图可以直接拖到别的应用。
        picture.unregisterDraggedTypes()
        caption.frame = NSRect(x: 8, y: 6, width: 174, height: 16)
        caption.font = .systemFont(ofSize: 11)
        caption.lineBreakMode = .byTruncatingMiddle
        caption.alignment = .center
        badge.frame = NSRect(x: 12, y: 32, width: 60, height: 16)
        badge.font = .systemFont(ofSize: 10, weight: .semibold)
        badge.textColor = .white
        badge.drawsBackground = true
        badge.backgroundColor = NSColor.black.withAlphaComponent(0.7)
        badge.alignment = .center
        for v: NSView in [picture, caption, badge] { view.addSubview(v) }
    }

    override var isSelected: Bool {
        didSet { view.layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor
            .withAlphaComponent(0.35).cgColor : nil }
    }

    func show(_ item: Store.Item, _ image: NSImage?) {
        represented = item.url
        picture.image = image
        caption.stringValue = item.name
        let ext = item.url.pathExtension.lowercased()
        badge.isHidden = item.kind == .shot
        badge.stringValue = item.kind == .long ? "长图" : (ext == "gif" ? "GIF" : "录屏")
    }
    func update(_ image: NSImage?) { picture.image = image }
}

private final class Grid: NSCollectionView {
    var key: ((NSEvent) -> Bool)?
    var open: (() -> Void)?
    var context: (() -> NSMenu?)?
    override func keyDown(with event: NSEvent) {
        if key?(event) != true { super.keyDown(with: event) }
    }
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 { open?() }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let path = indexPathForItem(at: point) else { return nil }
        if !selectionIndexPaths.contains(path) { selectionIndexPaths = [path] }
        return context?()
    }
}

/// 截图库窗口，同时是应用的主界面：快捷键说明、设置和退出都在这里。
final class Library: NSObject, NSWindowDelegate, NSCollectionViewDataSource, NSCollectionViewDelegate,
                     NSSearchFieldDelegate {
    let window: EditorWindow
    private let grid = Grid()
    private let search = NSSearchField()
    private let filter = NSSegmentedControl()
    private let footer = NSTextField(labelWithString: "")
    private var all = [Store.Item]()
    private(set) var shown = [Store.Item]()
    private let cache = NSCache<NSURL, NSImage>()
    private let loader = OperationQueue()
    var closed: (() -> Void)?
    var edit: ((URL) -> Void)?
    var pin: ((URL) -> Void)?
    var notify: ((String) -> Void)?
    var quit: (() -> Void)?
    var shortcuts: (() -> Void)?
    var about: (() -> Void)?

    override init() {
        window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        super.init()
        loader.maxConcurrentOperationCount = 2
        cache.countLimit = 300
        window.title = "CaptureAnything 截图库"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 560, height: 320)
        window.center()
        window.shortcut = { [weak self] event in
            guard let self, event.modifierFlags.contains(.command) else { return false }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c" where !(self.window.firstResponder is NSTextView): self.copySelected()
            case "f": self.window.makeFirstResponder(self.search)
            case "w": self.window.close()
            default: return false
            }
            return true
        }

        search.placeholderString = "按应用名、日期或文件名搜索"
        search.delegate = self
        filter.segmentCount = 4
        for (i, title) in ["全部", "截图", "长图", "录屏"].enumerated() { filter.setLabel(title, forSegment: i) }
        filter.selectedSegment = 0
        filter.target = self
        filter.action = #selector(apply)
        let settings = button("设置 ▾", self, #selector(showSettings(_:)))
        let top = NSStackView(views: [filter, search, settings])
        top.spacing = 10

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 190, height: 152)
        layout.sectionInset = NSEdgeInsets(top: 8, left: 12, bottom: 12, right: 12)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        grid.collectionViewLayout = layout
        grid.register(Cell.self, forItemWithIdentifier: Cell.id)
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.dataSource = self
        grid.delegate = self
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.open = { [weak self] in self?.openSelected() }
        grid.context = { [weak self] in self?.contextMenu() }
        grid.key = { [weak self] event in
            guard let self else { return false }
            if event.keyCode == 36 { self.openSelected(); return true }
            if event.keyCode == 51 || event.keyCode == 117 { self.trash(); return true }
            return false
        }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = grid

        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let root = window.contentView!
        for v: NSView in [top, scroll, footer] {
            root.addSubview(v)
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            top.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8)
        ])
        reload()
    }

    func show() {
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(grid)
    }
    func windowWillClose(_ notification: Notification) {
        loader.cancelAllOperations()
        closed?()
    }
    func windowDidBecomeKey(_ notification: Notification) { reload() }

    func reload() {
        all = Store.list()
        apply()
    }

    @objc private func apply() {
        let words = search.stringValue.lowercased().split(separator: " ")
        let next = all.filter { item in
            (filter.selectedSegment <= 0 || item.kind.rawValue == filter.selectedSegment) &&
            words.allSatisfy { item.name.lowercased().contains($0) }
        }
        if next.map(\.url) != shown.map(\.url) || next.isEmpty {
            shown = next
            grid.reloadData()
        }
        let names = ["capture": "截图", "ocr": "取字", "scroll": "长图", "record": "录屏/停止", "library": "截图库"]
        var keys = Hotkeys.actions.compactMap { action -> String? in
            let label = Hotkeys.label(for: action.id)
            return label.isEmpty ? nil : "\(label) \(names[action.id] ?? "")"
        }.joined(separator: "   ")
        let taken = Hotkeys.actions.filter { Hotkeys.failed($0.id) }.compactMap { names[$0.id] }
        if !taken.isEmpty { keys = "⚠︎ 快捷键注册失败：\(taken.joined(separator: "、"))    " + keys }
        footer.stringValue = "\(shown.count) 项    " + keys
    }
    func controlTextDidChange(_ obj: Notification) { apply() }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { shown.count }
    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: Cell.id, for: indexPath) as! Cell
        let item = shown[indexPath.item]
        let cached = cache.object(forKey: item.url as NSURL)
        cell.show(item, cached)
        if cached == nil {
            loader.addOperation { [weak self, weak cell] in
                guard let image = Store.thumbnail(item) else { return }
                OperationQueue.main.addOperation {
                    self?.cache.setObject(image, forKey: item.url as NSURL)
                    if cell?.represented == item.url { cell?.update(image) }
                }
            }
        }
        return cell
    }
    func collectionView(_ collectionView: NSCollectionView,
                        pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        shown[indexPath.item].url as NSURL
    }

    private var chosen: [Store.Item] {
        grid.selectionIndexPaths.sorted().compactMap { shown.indices.contains($0.item) ? shown[$0.item] : nil }
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let one = chosen.count == 1 ? chosen.first : nil
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        add(one?.kind == .video ? "播放" : "打开并标注", #selector(openSelected))
        add("复制", #selector(copySelected))
        if chosen.contains(where: { $0.kind != .video }) { add("钉在屏幕上", #selector(pinSelected)) }
        add("在访达中显示", #selector(reveal))
        if one != nil { add("重命名…", #selector(rename)) }
        if let one, ["mp4", "mov"].contains(one.url.pathExtension.lowercased()) { add("导出 GIF", #selector(exportGIF)) }
        menu.addItem(.separator())
        add("移到废纸篓", #selector(trash))
        return menu
    }

    @objc private func openSelected() {
        guard let item = chosen.first else { return }
        if item.kind == .video { NSWorkspace.shared.open(item.url) } else { edit?(item.url) }
    }
    @objc private func copySelected() {
        let items = chosen
        guard !items.isEmpty else { return }
        let board = clipboard
        board.prepareForNewContents(with: .currentHostOnly)
        if items.count == 1, items[0].url.pathExtension.lowercased() == "png",
           let data = try? Data(contentsOf: items[0].url) {
            board.setData(data, forType: .png)
        } else {
            board.writeObjects(items.map { $0.url as NSURL })
        }
        notify?("已复制 \(items.count) 项")
    }
    @objc private func pinSelected() {
        for item in chosen where item.kind != .video { pin?(item.url) }
    }
    @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting(chosen.map(\.url)) }
    @objc private func trash() {
        let items = chosen
        guard !items.isEmpty else { return }
        for item in items { try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil) }
        reload()
        notify?("已移到废纸篓 \(items.count) 项")
    }
    @objc private func rename() {
        guard let item = chosen.first else { return }
        let alert = NSAlert()
        alert.messageText = "重命名"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = item.name
        alert.accessoryView = field
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            let name = field.stringValue.replacingOccurrences(of: "/", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard response == .alertFirstButtonReturn, !name.isEmpty, name != item.name else { return }
            let target = item.url.deletingLastPathComponent()
                .appendingPathComponent(name).appendingPathExtension(item.url.pathExtension)
            do { try FileManager.default.moveItem(at: item.url, to: target) }
            catch { self?.notify?(error.localizedDescription) }
            self?.reload()
        }
    }
    @objc private func exportGIF() {
        guard let item = chosen.first else { return }
        notify?("正在导出 GIF…")
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Store.gif(from: item.url) }
            DispatchQueue.main.async { [weak self] in
                switch result {
                case .success: self?.notify?("GIF 已保存")
                case .failure(let error): self?.notify?(error.localizedDescription)
                }
                self?.reload()
            }
        }
    }

    // MARK: 设置

    @objc private func showSettings(_ sender: NSButton) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, on: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
        }
        add("自动保存截图到截图库", #selector(toggleSave), on: Prefs.autoSave)
        add("录屏包含系统声音", #selector(toggleAudio), on: Prefs.systemAudio)
        add("开机时启动", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add("识别窗口内的界面元素（需辅助功能权限）…", #selector(accessibility), on: Detect.elementsAllowed)
        add("屏幕录制权限…", #selector(screenAccess))
        add("打开截图文件夹", #selector(openFolder))
        menu.addItem(.separator())
        add("快捷键设置…", #selector(openShortcuts))
        add("关于 CaptureAnything…", #selector(openAbout))
        add("退出 CaptureAnything", #selector(quitApp))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }
    @objc private func toggleSave() { Prefs.autoSave.toggle() }
    @objc private func toggleAudio() { Prefs.systemAudio.toggle() }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { notify?("设置失败：请先把应用放进「应用程序」。\(error.localizedDescription)") }
    }
    @objc private func accessibility() {
        if !Detect.elementsAllowed { Detect.requestElements() }
        else { openPrivacy("Privacy_Accessibility") }
    }
    @objc private func screenAccess() { openPrivacy("Privacy_ScreenCapture") }
    @objc private func openFolder() {
        try? FileManager.default.createDirectory(at: Store.root, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Store.root)
    }
    @objc private func quitApp() { quit?() }
    @objc private func openShortcuts() { shortcuts?() }
    @objc private func openAbout() { about?() }
}

func openPrivacy(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
        NSWorkspace.shared.open(url)
    }
}
