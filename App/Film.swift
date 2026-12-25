import AppKit
import AVFoundation

/// 引导第一页的上手短片。单击暂停或继续，拖底边跳转，右上角关声音；片子在应用包里，不联网。
final class Film: NSView {
    let player: AVPlayer
    /// 看完过一遍。
    private(set) var watched = false
    var changed: (() -> Void)?

    private let cover = Cover()
    private var ticker: Any?
    private var ender: NSObjectProtocol?

    /// 包里没有片子（比如单独运行的测试程序）就返回 nil。
    init?(_ url: URL? = Bundle.main.url(forResource: "Guide", withExtension: "mp4")) {
        guard let url else { return nil }
        player = AVPlayer(url: url)
        super.init(frame: CGRect(x: 0, y: 0, width: 800, height: 450))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        cover.film = self
        cover.frame = bounds
        cover.autoresizingMask = [.width, .height]
        addSubview(cover)
        player.actionAtItemEnd = .pause
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in self?.update() }
        ender = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main) {
            [weak self] _ in
            self?.watched = true
            self?.update()
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func makeBackingLayer() -> CALayer { AVPlayerLayer(player: player) }
    deinit {
        if let ticker { player.removeTimeObserver(ticker) }
        if let ender { NotificationCenter.default.removeObserver(ender) }
    }

    var length: Double { let d = player.currentItem?.duration.seconds ?? 0; return d.isFinite ? d : 0 }
    var time: Double { player.currentTime().seconds }
    var atEnd: Bool { length > 0 && time > length - 0.1 }
    var playing: Bool { player.rate > 0 }

    func play() {
        if atEnd { seek(to: 0) }
        player.play()
        update()
    }
    func pause() { player.pause(); update() }
    func toggle() { playing ? pause() : play() }
    func seek(to second: Double) {
        player.seek(to: CMTime(seconds: min(max(second, 0), length), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        update()
    }
    private func update() { cover.needsDisplay = true; changed?() }

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: toggle()
        case 123: seek(to: time - 5)
        case 124: seek(to: time + 5)
        default: super.keyDown(with: event)
        }
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { playing ? L("暂停上手短片", "Pause the video") : L("播放上手短片", "Play the video") }
    override func accessibilityPerformPress() -> Bool { toggle(); return true }
}

/// 盖在画面上的控件。播放时只在指针移进来后出现，不挡片子。
private final class Cover: NSView {
    weak var film: Film?
    private var inside = false { didSet { needsDisplay = true } }
    private var seeking = false
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var speaker: CGRect { CGRect(x: bounds.maxX - 50, y: 14, width: 36, height: 36) }

    init() {
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { inside = true }
    override func mouseExited(with event: NSEvent) { inside = false }

    override func mouseDown(with event: NSEvent) {
        guard let film else { return }
        window?.makeFirstResponder(film)
        let p = convert(event.locationInWindow, from: nil)
        seeking = p.y > bounds.maxY - 22
        if speaker.contains(p) { film.player.isMuted.toggle(); needsDisplay = true }
        else if seeking { film.seek(to: film.length * p.x / bounds.width) }
        else { film.toggle() }
    }
    override func mouseDragged(with event: NSEvent) {
        guard seeking, let film else { return }
        film.seek(to: film.length * convert(event.locationInWindow, from: nil).x / bounds.width)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let film else { return }
        let muted = film.player.isMuted
        if inside || !film.playing || muted {
            symbol(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", in: speaker, 14, NSColor(white: 0.11, alpha: 0.8))
        }
        guard inside || !film.playing else { return }
        Draw.box(CGRect(x: 0, y: bounds.maxY - 6, width: bounds.width, height: 6), NSColor(white: 0.11, alpha: 0.35))
        if film.length > 0 { Draw.box(CGRect(x: 0, y: bounds.maxY - 6, width: bounds.width * film.time / film.length, height: 6), Theme.ink.accent) }
        if film.atEnd {   // 片尾正中是玫红的键帽，重播按钮换成深色、放到键帽下面
            symbol("arrow.counterclockwise", in: CGRect(x: bounds.midX - 28, y: 268, width: 56, height: 56), 22, NSColor(white: 0.11, alpha: 0.8))
        } else if !film.playing {
            symbol("play.fill", in: CGRect(x: bounds.midX - 38, y: bounds.midY - 38, width: 76, height: 76), 30, Theme.ink.accent)
        }
    }
    private func symbol(_ name: String, in rect: CGRect, _ size: CGFloat, _ back: NSColor) {
        Draw.box(rect, back, rect.height/2)
        let color = back == Theme.ink.accent ? Theme.ink.onAccent : .white
        guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: [color]))) else { return }
        icon.draw(in: CGRect(x: rect.midX - icon.size.width/2, y: rect.midY - icon.size.height/2, width: icon.size.width, height: icon.size.height),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
