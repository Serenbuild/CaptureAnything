// 用应用自己的 Toolbar 和 Scrolling 渲染片子里的工具条与控制条：sh film/tools/ui.sh
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let suite = "capture-film-\(getpid())"
Theme.store = UserDefaults(suiteName: suite)!
Store.root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
/// crop 从左上角量。
func shot(_ view: NSView, _ name: String, _ scale: CGFloat = 3, _ crop: CGRect? = nil) {
    view.layoutSubtreeIfNeeded()
    let size = view.bounds.size
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width*scale), pixelsHigh: Int(size.height*scale), bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    view.cacheDisplay(in: view.bounds, to: rep)
    var image = rep
    if let r = crop { image = NSBitmapImageRep(cgImage: rep.cgImage!.cropping(to: CGRect(x: r.minX*scale, y: r.minY*scale, width: r.width*scale, height: r.height*scale))!) }
    try! image.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
    print(name, size)
}
MainActor.assumeIsolated {
    for zh in [true, false] {
        Language.forced = zh
        let p = zh ? "zh" : "en"
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        let bar = Toolbar(textKey: "")
        window.contentView!.addSubview(bar)
        func state(_ name: String, tool: Tool? = nil, undo: Bool = false, reviewing: Bool = false, busy: Bool = false, _ status: String) {
            bar.show(tool: tool, color: 0, width: 1, canUndo: undo, canRedo: false, reviewing: reviewing, busy: busy, status: status)
            shot(bar, "\(p)-\(name)")
        }
        let idle = L("双击或回车复制图片 · 其他操作点按钮 · 右键重选", "Double-click or Return copies · Right-click reframes")
        let draw = L("拖动绘制 · 拖标注移动 · 拖圆点缩放 · Delete 删除", "Drag to draw · Drag marks to move · Dots resize")
        state("idle", idle)
        state("copied", L("已复制 13 字 · 回车关闭 · 点空白处取消", "Copied 36 characters · Return closes"))
        state("rect", tool: .rectangle, draw); state("arrow", tool: .arrow, undo: true, draw)
        state("oval", tool: .oval, undo: true, draw); state("number", tool: .number, undo: true, draw)
        state("review", tool: .mask, undo: true, reviewing: true, L("将遮挡 2/2 处，点框切换，回车确认", "Masking 2/2 · Click to toggle · Return confirms"))
        state("masked", tool: .mask, undo: true, L("已遮挡 2 处，请检查有无遗漏", "Masked 2 · Check for anything missed"))
        let s = Scrolling(screen: NSScreen.main!, area: CGRect(x: 100, y: 100, width: 520, height: 340))
        s.caption.stringValue = ""
        s.hud.alphaValue = 0; s.hud.orderFrontRegardless()
        shot(s.hud.contentView!, "\(p)-hud")
        s.hud.orderOut(nil)
        // 设置页：四款主题各一张；框选颜色只有色块那一行会变，单独裁出来。偏好和截图库都用临时的。
        let library = Library(), page = library.window.contentView!
        library.showSettings()
        for skin in Skin.allCases { Theme.skin = skin; shot(page, "\(p)-skin-\(skin.rawValue)", 2) }
        Theme.skin = .rose
        for (i, preset) in Theme.framePresets.enumerated() {
            Theme.frameChoice = preset.color
            shot(page, "\(p)-frame-\(i)", 2, CGRect(x: 226, y: 310, width: 642, height: 74))
        }
        Theme.frameChoice = nil
    }
}
Theme.store.removePersistentDomain(forName: suite)
