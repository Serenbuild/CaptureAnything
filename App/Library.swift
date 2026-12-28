import AppKit

/// 左侧栏：品牌字标、视图切换、设置入口。版式与 ToDoAnything 一致。
private final class Sidebar: NSView {
    static let width: CGFloat = 198
    static var names: [String] { [L("全部", "All"), L("截图", "Screenshots"), L("长图", "Scrolling"), L("录屏", "Recordings")] }
    var selected = 0 { didSet { needsDisplay = true } }
    var settingsOpen = false { didSet { needsDisplay = true } }
    var counts = [0, 0, 0, 0] { didSet { needsDisplay = true } }
    var choose: ((Int) -> Void)?
    var settings: (() -> Void)?
    private var hover = CGPoint(x: -1, y: -1)
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                                             .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func navRect(_ i: Int) -> CGRect { CGRect(x: 13, y: 110 + CGFloat(i)*36, width: Self.width-26, height: 34) }
    private var settingsRect: CGRect { CGRect(x: 13, y: bounds.height-55, width: Self.width-26, height: 39) }

    override func mouseMoved(with event: NSEvent) { hover = convert(event.locationInWindow, from: nil); needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = CGPoint(x: -1, y: -1); needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if settingsRect.contains(p) { settings?(); return }
        if let i = (0..<4).first(where: { navRect($0).contains(p) }) { choose?(i) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let c = Theme.ink, h = bounds.height
        Draw.box(bounds, c.side)
        Draw.box(CGRect(x: Self.width-1, y: 0, width: 1, height: h), c.rule)
        Draw.box(CGRect(x: 23, y: 37, width: 32, height: 32), c.accent, 10)
        Draw.viewfinder(CGRect(x: 33, y: 47, width: 13, height: 13), c.onAccent)
        Draw.text("Capture", 64, 53, 15, c.text, .semibold)
        Draw.text("Anything", 64 + Draw.width("Capture", 15, .semibold), 53, 15, c.accent, .semibold)
        Draw.text(L("工作区", "Workspace"), 27, 94, 11, c.quiet, .semibold)
        for i in 0..<4 {
            let r = navRect(i), active = i == selected && !settingsOpen
            if active || r.contains(hover) { Draw.box(r, active ? c.tint : c.hover, 9) }
            icon(i, CGPoint(x: r.minX+19, y: r.midY), active ? c.accent : c.quiet)
            Draw.text(Self.names[i], r.minX+38, r.midY, 13, active ? c.accent : c.quiet, .semibold)
            if counts[i] > 0 {
                Draw.text(String(counts[i]), r.maxX-13, r.midY, 11, active ? c.accent : c.quiet, .medium, right: true)
            }
        }
        Draw.box(CGRect(x: 22, y: h-63, width: Self.width-44, height: 1), c.rule)
        if settingsOpen || settingsRect.contains(hover) { Draw.box(settingsRect, c.tint, 9) }
        let color = settingsOpen ? c.accent : c.quiet
        for (i, dy) in [CGFloat(-5), 0, 5].enumerated() {
            let y = h - 35.5 + dy, dx: CGFloat = i == 1 ? 3 : -3
            Draw.line([CGPoint(x: 25, y: y), CGPoint(x: 39, y: y)], color, 1.4)
            Draw.box(CGRect(x: 32+dx-2.2, y: y-2.2, width: 4.4, height: 4.4), c.side, 2.2)
            Draw.box(CGRect(x: 32+dx-2.2, y: y-2.2, width: 4.4, height: 4.4), color, 2.2, stroke: 1.3)
        }
        Draw.text(L("设置", "Settings"), 51, h-35.5, 13, settingsOpen ? c.accent : c.text, .semibold)
        Draw.text("⌘ ,", Self.width-27, h-35.5, 12, c.quiet, .medium, right: true)
    }

    private func icon(_ kind: Int, _ p: CGPoint, _ color: NSColor) {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: p.x+x, y: p.y+y) }
        switch kind {
        case 0:
            for y in [CGFloat(-5), 0, 5] {
                Draw.line([at(-3, y), at(7, y)], color, 1.5)
                Draw.box(CGRect(x: p.x-8, y: p.y+y-1.2, width: 2.4, height: 2.4), color, 1.2)
            }
        case 1: Draw.viewfinder(CGRect(x: p.x-5, y: p.y-5, width: 12, height: 12), color, width: 1.3)
        case 2:
            Draw.box(CGRect(x: p.x-5, y: p.y-8, width: 10, height: 16), color, 2, stroke: 1.4)
            for y in [CGFloat(-3), 1, 5] { Draw.line([at(-2, y), at(2, y)], color, 1.3) }
        default:
            Draw.box(CGRect(x: p.x-7.5, y: p.y-7.5, width: 15, height: 15), color, 7.5, stroke: 1.4)
            Draw.box(CGRect(x: p.x-3, y: p.y-3, width: 6, height: 6), color, 3)
        }
    }
}

/// 右侧页面的底板：面包屑、大标题加强调色圆点、搜索框外框和页脚。
private final class Page: NSView {
    var crumb = ("", "")
    var title = ""
    var meta = ""
    var footer = ""
    var searching = true
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let c = Theme.ink, w = bounds.width
        Draw.box(bounds, c.bg)
        Draw.text(crumb.0, 30, 40, 12, c.quiet, .medium)
        let arrow = 30 + Draw.width(crumb.0, 12, .medium) + 12
        Draw.text("›", arrow, 39, 16, c.quiet)
        Draw.text(crumb.1, arrow + 18, 40, 12, c.text, .medium)
        Draw.box(CGRect(x: 0, y: 61, width: w, height: 1), c.rule)
        Draw.text(title, 30, 94, 26, c.text, .semibold)
        Draw.text(".", 31 + Draw.width(title, 26, .semibold), 94, 26, c.accent, .semibold)
        Draw.text(meta, w-30, 96, 12, c.quiet, .medium, right: true)
        if searching {
            let bar = CGRect(x: 30, y: 122, width: w-60, height: 42)
            Draw.box(bar, c.side, 12)
            Draw.box(bar, c.accent.withAlphaComponent(0.45), 12, stroke: 1)
            Draw.box(CGRect(x: 46, y: 136, width: 11, height: 11), c.accent, 5.5, stroke: 1.7)
            Draw.line([CGPoint(x: 55.5, y: 145.5), CGPoint(x: 60, y: 150)], c.accent, 1.8)
            Draw.text(footer, 30, bounds.height-16, 11, c.quiet, width: w-60)
        }
    }
}

private final class Root: NSView {
    var arrange: (() -> Void)?
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); arrange?() }
}

private final class Card: NSView {
    var picture: NSImage?
    var name = ""
    var badge = ""
    var selected = false
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let c = Theme.ink
        let r = bounds.insetBy(dx: 1, dy: 1)
        Draw.box(r, selected ? c.tint : c.side, 13)
        Draw.box(r, selected ? c.accent : c.rule, 13, stroke: selected ? 1.8 : 1)
        let area = CGRect(x: 10, y: 10, width: bounds.width-20, height: bounds.height-44)
        Draw.box(area, c.bg, 7)
        if let picture, picture.size.width > 0, picture.size.height > 0 {
            let scale = min(1, area.width/picture.size.width, area.height/picture.size.height)
            let size = CGSize(width: picture.size.width*scale, height: picture.size.height*scale)
            picture.draw(in: CGRect(x: area.midX-size.width/2, y: area.midY-size.height/2,
                                    width: size.width, height: size.height),
                         from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if !badge.isEmpty {
            let w = Draw.width(badge, 10, .semibold) + 14
            let pill = CGRect(x: 15, y: area.maxY-22, width: w, height: 17)
            Draw.box(pill, c.tint, 6)
            Draw.text(badge, pill.minX+7, pill.midY, 10, c.accent, .semibold)
        }
        Draw.text(name, 12, bounds.height-18, 11, selected ? c.accent : c.text, .medium,
                  width: bounds.width - (selected ? 40 : 24))
        if selected { Draw.check(CGPoint(x: bounds.width-18, y: bounds.height-18), c.accent) }
    }
}

private final class Cell: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("shot")
    private let card = Card()
    var represented: Store.Item?

    override func loadView() { view = card; card.frame = NSRect(x: 0, y: 0, width: 190, height: 152) }
    override var isSelected: Bool { didSet { card.selected = isSelected; card.needsDisplay = true } }

    func show(_ item: Store.Item, _ image: NSImage?) {
        represented = item
        card.picture = image
        card.name = item.name
        let ext = item.url.pathExtension.lowercased()
        card.badge = item.kind == .shot ? "" : item.kind == .long ? L("长图", "Long") : (ext == "gif" ? "GIF" : L("录屏", "Video"))
        card.selected = isSelected
        card.needsDisplay = true
    }
    func update(_ image: NSImage?) { card.picture = image; card.needsDisplay = true }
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

/// 应用的主窗口：截图库和设置两个页面。
final class Library: NSObject, NSWindowDelegate, NSCollectionViewDataSource, NSCollectionViewDelegate,
                     NSTextFieldDelegate {
    let window: EditorWindow
    let settings = SettingsPage(frame: .zero)
    private let root = Root()
    private let sidebar = Sidebar(frame: .zero)
    private let page = Page()
    private let grid = Grid()
    private let scroll = NSScrollView()
    private let settingsScroll = NSScrollView()
    private let search = NSTextField()
    private let done = ThemedButton(L("完成", "Done"), primary: true, target: nil, action: nil)
    private var all = [Store.Item]()
    private(set) var shown = [Store.Item]()
    private let languages = LanguageSwitch()
    private(set) var filter = 0
    private(set) var showingSettings = false
    private let cache = NSCache<NSString, NSImage>()
    private let loader = OperationQueue()
    var closed: (() -> Void)?
    var edit: ((URL) -> Void)?
    var pin: ((URL) -> Void)?
    var notify: ((String) -> Void)?
    /// 登记一件要写文件的事：窗口关了也要做完。
    var begin: () -> () -> Void = { {} }

    override init() {
        window = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 896, height: 610),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init()
        loader.maxConcurrentOperationCount = 2
        cache.countLimit = 300
        window.title = "CaptureAnything"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 760, height: 520)
        window.center()
        window.shortcut = { [weak self] event in
            guard let self else { return false }
            if event.keyCode == 53 && self.showingSettings { self.showLibrary(); return true }
            guard event.modifierFlags.contains(.command) else { return false }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c" where !(self.window.firstResponder is NSTextView): self.copySelected()
            case "f": self.showLibrary(); self.window.makeFirstResponder(self.search)
            case ",": self.showSettings()
            case "w": self.window.close()
            case "1": self.choose(0)
            case "2": self.choose(1)
            case "3": self.choose(2)
            case "4": self.choose(3)
            default: return false
            }
            return true
        }

        search.isBordered = false
        search.drawsBackground = false
        search.focusRingType = .none
        search.font = Draw.font(13)
        search.delegate = self
        done.target = self
        done.action = #selector(finishSettings)

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 190, height: 152)
        layout.sectionInset = NSEdgeInsets(top: 6, left: 30, bottom: 12, right: 30)
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 10
        grid.collectionViewLayout = layout
        grid.register(Cell.self, forItemWithIdentifier: Cell.id)
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.backgroundColors = [.clear]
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
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = grid
        settingsScroll.hasVerticalScroller = true
        settingsScroll.drawsBackground = false
        settingsScroll.documentView = settings
        settingsScroll.isHidden = true
        done.isHidden = true

        sidebar.choose = { [weak self] in self?.choose($0) }
        sidebar.settings = { [weak self] in
            guard let self else { return }
            if self.showingSettings { self.showLibrary() } else { self.showSettings() }
        }
        settings.openFolder = { [weak self] in
            do { try Store.prepare(); NSWorkspace.shared.open(Store.root) }
            catch { self?.notify?(error.localizedDescription) }
        }
        settings.chooseFolder = { [weak self] in self?.chooseFolder() }
        settings.resetFolder = { [weak self] in self?.relocate(nil) }
        settings.notify = { [weak self] in self?.notify?($0) }

        for v: NSView in [page, sidebar, search, scroll, settingsScroll, done] { root.addSubview(v) }
        root.arrange = { [weak self] in self?.arrange() }
        window.contentView = root
        root.addSubview(languages)
        NotificationCenter.default.addObserver(self, selector: #selector(restyle), name: Theme.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(retext), name: Language.changed, object: nil)
        retext()
        restyle()
        reload()
    }

    private func arrange() {
        let size = root.bounds.size, side = Sidebar.width
        sidebar.frame = CGRect(x: 0, y: 0, width: side, height: size.height)
        page.frame = CGRect(x: side, y: 0, width: size.width-side, height: size.height)
        search.frame = CGRect(x: side+68, y: 133, width: size.width-side-110, height: 20)
        scroll.frame = CGRect(x: side, y: 174, width: size.width-side, height: max(0, size.height-204))
        settingsScroll.frame = CGRect(x: side, y: 122, width: size.width-side, height: max(0, size.height-122))
        settings.frame = CGRect(x: 0, y: 0, width: size.width-side, height: SettingsPage.height)
        done.frame = CGRect(x: size.width-30-80, y: 78, width: 80, height: 34)
        languages.setFrameOrigin(CGPoint(x: size.width-30-LanguageSwitch.size.width, y: 16))
        page.needsDisplay = true
        sidebar.needsDisplay = true
    }

    @objc private func retext() {
        search.placeholderString = L("按应用名、日期或文件名搜索", "Search by app, date or file name")
        done.title = L("完成", "Done")
        grid.reloadData()
        update()
        for v: NSView in [page, sidebar, settings, done] { v.needsDisplay = true }
    }

    @objc private func restyle() {
        Theme.style(window)
        search.textColor = Theme.ink.text
        for v: NSView in [page, sidebar, settings, done] { v.needsDisplay = true }
        for item in grid.visibleItems() { item.view.needsDisplay = true }
    }

    func show() {
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(showingSettings ? settings : grid)
    }
    func windowWillClose(_ notification: Notification) {
        settings.recorder.stop()
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
        loader.cancelAllOperations()
        closed?()
    }
    func windowDidBecomeKey(_ notification: Notification) {
        reload()
        settings.needsDisplay = true
    }
    func windowDidResignKey(_ notification: Notification) { settings.recorder.stop() }

    // MARK: 页面切换

    func showSettings() {
        guard !showingSettings else { return }
        showingSettings = true
        update()
        root.layoutSubtreeIfNeeded()
        settingsScroll.contentView.scroll(to: .zero)
        settingsScroll.reflectScrolledClipView(settingsScroll.contentView)
        window.makeFirstResponder(settings)
    }
    func showLibrary() {
        guard showingSettings else { return }
        settings.recorder.stop()
        showingSettings = false
        update()
        window.makeFirstResponder(grid)
    }
    @objc private func finishSettings() { showLibrary() }
    func choose(_ index: Int) {
        showLibrary()
        filter = index
        apply()
    }

    private func chooseFolder() {
        guard window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = Store.root.deletingLastPathComponent()
        panel.message = L("截图和录屏会存进所选文件夹里的 CaptureAnything 文件夹", "Captures go in a CaptureAnything folder inside the one you choose")
        panel.prompt = L("存到这里", "Save Here")
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let folder = panel.url { self?.relocate(folder) }
        }
    }

    /// 换存放位置，nil 是恢复默认。之前的文件留在原处，要告诉用户，免得以为丢了。
    func relocate(_ folder: URL?) {
        let old = Store.root, left = !Store.list().isEmpty
        do { try Store.use(folder) } catch {
            notify?(L("没能换到这个文件夹：\(error.localizedDescription)", "Couldn't use that folder: \(error.localizedDescription)"))
            return
        }
        reload()
        settings.needsDisplay = true
        let path = (Store.root.path as NSString).abbreviatingWithTildeInPath
        notify?(L("以后存到 \(path)", "Now saving to \(path)")
            + (left && old.path != Store.root.path ? L(" · 之前的还在原来的文件夹里", " · Earlier captures stay where they were") : ""))
    }

    func reload() {
        all = Store.list()
        apply()
    }

    private func apply() {
        let words = search.stringValue.lowercased().split(separator: " ")
        let next = all.filter { item in
            (filter == 0 || item.kind.rawValue == filter) && words.allSatisfy { item.name.lowercased().contains($0) }
        }
        if next != shown || next.isEmpty {
            shown = next
            grid.reloadData()
        }
        update()
    }

    private func update() {
        sidebar.selected = filter
        sidebar.settingsOpen = showingSettings
        sidebar.counts = [all.count] + (1...3).map { kind in all.filter { $0.kind.rawValue == kind }.count }
        let name = filter == 0 ? L("全部", "All") : Sidebar.names[filter]
        page.crumb = showingSettings ? (L("偏好", "Preferences"), L("设置", "Settings")) : (L("工作区", "Workspace"), name)
        page.title = showingSettings ? L("设置", "Settings") : name
        page.meta = showingSettings ? ""
            : L("\(shown.count) 项", shown.count == 1 ? "1 item" : "\(shown.count) items")
        page.searching = !showingSettings
        let labels = ["capture": L("截图", "Capture"), "library": L("截图库", "Library")]
        let capture = Hotkeys.label(for: "capture"), own = Hotkeys.label(for: "library")
        page.footer = (capture.isEmpty ? L("从菜单栏开始截图", "Start from the menu bar") : L("\(capture) 截图", "\(capture) to capture"))
            + L("，框好后再选复制、取字、长图或录屏", ", then copy, read text, scroll or record")
            + (own.isEmpty ? "" : L("    \(own) 截图库", "    \(own) library"))
        let taken = Hotkeys.actions.filter { Hotkeys.failed($0.id) }.compactMap { labels[$0.id] }
        if !taken.isEmpty {
            let names = taken.joined(separator: L("、", ", "))
            page.footer = L("⚠︎ 快捷键被占用：\(names)    ", "⚠︎ Shortcut already in use: \(names)    ") + page.footer
        }
        if !Store.reachable {
            page.footer = L("⚠︎ 找不到截图文件夹，到设置里看看存放位置    ", "⚠︎ Captures folder missing. Check Save to in Settings    ") + page.footer
        }
        search.isHidden = showingSettings
        scroll.isHidden = showingSettings
        settingsScroll.isHidden = !showingSettings
        done.isHidden = !showingSettings
        page.needsDisplay = true
    }
    func controlTextDidChange(_ obj: Notification) { apply() }

    // MARK: 列表

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { shown.count }
    func collectionView(_ collectionView: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let cell = collectionView.makeItem(withIdentifier: Cell.id, for: indexPath) as! Cell
        let item = shown[indexPath.item]
        let key = (item.version + " " + item.url.path) as NSString, cached = cache.object(forKey: key)
        cell.show(item, cached)
        if cached == nil {
            loader.addOperation { [weak self, weak cell] in
                guard let image = Store.thumbnail(item) else { return }
                OperationQueue.main.addOperation {
                    self?.cache.setObject(image, forKey: key)
                    if cell?.represented == item { cell?.update(image) }
                }
            }
        }
        return cell
    }
    func collectionView(_ collectionView: NSCollectionView,
                        pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        let item = shown[indexPath.item]
        if Store.unchanged(item) { return item.url as NSURL }
        DispatchQueue.main.async { [weak self] in self?.reload() }
        return nil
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
        add(one?.kind == .video ? L("播放", "Play") : L("打开并标注", "Open and Annotate"), #selector(openSelected))
        add(L("复制", "Copy"), #selector(copySelected))
        if chosen.contains(where: { $0.kind != .video }) { add(L("钉在屏幕上", "Pin to Screen"), #selector(pinSelected)) }
        add(L("在访达中显示", "Show in Finder"), #selector(reveal))
        if one != nil { add(L("重命名…", "Rename…"), #selector(rename)) }
        if let one, ["mp4", "mov"].contains(one.url.pathExtension.lowercased()) { add(L("导出 GIF", "Export GIF"), #selector(exportGIF)) }
        menu.addItem(.separator())
        add(L("移到废纸篓", "Move to Trash"), #selector(trash))
        return menu
    }

    @objc private func openSelected() {
        guard let item = chosen.first else { return }
        if item.kind == .video { NSWorkspace.shared.open(item.url) } else { edit?(item.url) }
    }
    @objc private func copySelected() {
        let items = chosen
        guard !items.isEmpty else { return }
        let single = items.count == 1 && items[0].url.pathExtension.lowercased() == "png"
        let data = single ? try? Data(contentsOf: items[0].url) : nil
        // 预览是复制前的最后一眼：文件被换过或删掉，就刷新出来让人重新看过再复制。
        guard items.allSatisfy(Store.unchanged) else {
            reload()
            notify?(L("文件有变化，已刷新，请确认后再复制", "The files changed. Check the refreshed previews, then copy again."))
            return
        }
        let copied = data.map { copyLocal($0, type: .png) } ?? copyFiles(items.map(\.url))
        notify?(copied ? L("已复制 \(items.count) 项", "Copied: \(items.count)") : L("无法写入剪贴板", "Couldn't write to the clipboard"))
    }
    @objc private func pinSelected() {
        for item in chosen where item.kind != .video { pin?(item.url) }
    }
    @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting(chosen.map(\.url)) }
    @objc private func trash() {
        let items = chosen
        guard !items.isEmpty else { return }
        var failure: Error?
        var moved = 0
        for item in items {
            do { try FileManager.default.trashItem(at: item.url, resultingItemURL: nil); moved += 1 }
            catch { failure = error }
        }
        reload()
        if let failure {
            let left = items.count - moved
            notify?(L("\(left) 项没能移到废纸篓：\(failure.localizedDescription)", "\(left) not moved to Trash: \(failure.localizedDescription)"))
        } else { notify?(L("已移到废纸篓 \(moved) 项", "Moved to Trash: \(moved)")) }
    }
    @objc private func rename() {
        guard let item = chosen.first else { return }
        let alert = NSAlert()
        alert.messageText = L("重命名", "Rename")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = item.name
        alert.accessoryView = field
        alert.addButton(withTitle: L("好", "OK"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            do { guard try Store.rename(item, to: field.stringValue) != nil else { return } }
            catch { self?.notify?(error.localizedDescription) }
            self?.reload()
        }
    }
    @objc private func exportGIF() {
        guard let item = chosen.first else { return }
        notify?(L("正在导出 GIF…", "Exporting GIF…"))
        let end = begin(), notify = notify   // 窗口先关掉时，结果仍要告诉用户
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Store.gif(from: item.url) }
            DispatchQueue.main.async { [weak self] in
                switch result {
                case .success: notify?(L("GIF 已保存", "GIF saved"))
                case .failure(let error): notify?(error.localizedDescription)
                }
                self?.reload()
                end()
            }
        }
    }
}

func openPrivacy(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
        NSWorkspace.shared.open(url)
    }
}
