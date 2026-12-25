import AppKit
import AVFoundation
import QuartzCore
import VideoToolbox

/// 引导第一页的上手短片。单击暂停或继续，拖底部的进度条跳转，右上角关声音；片子在应用包里，不联网。
/// 不用 AVPlayerLayer：系统会把视频图层交给显示硬件单独叠加，屏幕上画面四周会露出一圈细黑边，截图里还看不到。
/// 这里把每一帧当普通图片放进窗口，和其他界面一起合成。
final class Film: NSView {
    let player: AVPlayer
    /// 看完过一遍。
    private(set) var watched = false
    var changed: (() -> Void)?
    /// 自检时不出声。
    static var quiet = false

    /// 屏幕上这一帧在片子里的时刻；还没有画面时是 nil。
    private(set) var shown: Double?
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    private let picture = NSView()
    private var link: CADisplayLink?
    private var still = 0
    private let cover = Cover()
    private var ticker: Any?
    private var ender: NSObjectProtocol?

    /// 包里没有片子（比如单独运行的测试程序）就返回 nil。
    init?(_ url: URL? = Bundle.main.url(forResource: "Guide", withExtension: "mp4")) {
        guard let url else { return nil }
        let item = AVPlayerItem(url: url)
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.isMuted = Self.quiet
        super.init(frame: CGRect(x: 0, y: 0, width: 800, height: 450))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        picture.wantsLayer = true
        picture.layerContentsRedrawPolicy = .never
        picture.frame = bounds
        picture.autoresizingMask = [.width, .height]
        addSubview(picture)
        cover.film = self
        cover.frame = bounds
        cover.autoresizingMask = [.width, .height]
        addSubview(cover)
        player.actionAtItemEnd = .pause
        let relay = Relay(self)
        link = displayLink(target: relay, selector: #selector(Relay.tick(_:)))
        link?.add(to: .main, forMode: .common)
        ticker = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in self?.update() }
        ender = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main) {
            [weak self] _ in
            self?.watched = true
            self?.update()
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        link?.invalidate()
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
        player.seek(to: CMTime(seconds: min(max(second, 0), length), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) {
            [weak self] _ in self?.update()
        }
        update()
    }
    private func update() {
        still = 0
        link?.isPaused = false
        present(CACurrentMediaTime())
        cover.needsDisplay = true
        changed?()
    }
    /// 把这一刻该显示的画面换上去；停住半秒后不再每帧来问。
    fileprivate func present(_ host: CFTimeInterval) {
        let now = output.itemTime(forHostTime: host)
        var at = CMTime.invalid, image: CGImage?
        if output.hasNewPixelBuffer(forItemTime: now), let buffer = output.copyPixelBuffer(forItemTime: now, itemTimeForDisplay: &at) {
            VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        }
        if let image {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.layer?.contents = image
            CATransaction.commit()
            shown = at.isValid ? at.seconds : now.seconds
            still = 0
        } else if !playing {
            still += 1
            if still > 30 && shown != nil { link?.isPaused = true }
        }
    }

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

/// 屏幕刷新的回调会一直持有它的目标，中间隔一层，窗口关了片子才能释放。
private final class Relay: NSObject {
    weak var film: Film?
    init(_ film: Film) { self.film = film }
    @objc func tick(_ link: CADisplayLink) { film?.present(link.targetTimestamp) }
}

/// 盖在画面上的控件。播放时只在指针移进来后出现，不挡片子。
private final class Cover: NSView {
    weak var film: Film?
    private var inside = false { didSet { needsDisplay = true } }
    private var seeking = false
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var speaker: CGRect { CGRect(x: bounds.maxX - 50, y: 14, width: 36, height: 36) }
    /// 进度条离四边都留出距离：贴边的深色条沿着圆角走，看着像一圈黑边。
    private var track: CGRect { CGRect(x: 24, y: bounds.maxY - 14, width: bounds.width - 48, height: 4) }
    /// 片子本身是玫瑰配色，控件跟着片子走，不跟应用的外观；白色衬底让它在深色和满屏红的画面上也看得清。
    private let ink = Skin.rose.ink
    private func seek(_ x: CGFloat) { if let film { film.seek(to: film.length * (x - track.minX) / track.width) } }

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
        seeking = p.y > track.minY - 10
        if speaker.contains(p) { film.player.isMuted.toggle(); needsDisplay = true }
        else if seeking { seek(p.x) }
        else { film.toggle() }
    }
    override func mouseDragged(with event: NSEvent) {
        if seeking { seek(convert(event.locationInWindow, from: nil).x) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let film else { return }
        let muted = film.player.isMuted
        if inside || !film.playing || muted {
            symbol(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", in: speaker, 14, NSColor(white: 0.11, alpha: 0.8))
        }
        guard inside || !film.playing else { return }
        Draw.box(track.insetBy(dx: -2, dy: -2), .white, 4)
        Draw.box(track, ink.rule, 2)
        if film.length > 0 {
            let done = track.width * min(max(film.time / film.length, 0), 1)
            Draw.box(CGRect(x: track.minX, y: track.minY, width: done, height: track.height), ink.accent, 2)
            let knob = CGRect(x: track.minX + done - 6, y: track.midY - 6, width: 12, height: 12)
            Draw.box(knob.insetBy(dx: -2, dy: -2), .white, 8)
            Draw.box(knob, ink.accent, 6)
        }
        if film.atEnd {   // 片尾正中是玫红的键帽，重播按钮换成深色、放到键帽下面
            symbol("arrow.counterclockwise", in: CGRect(x: bounds.midX - 28, y: 268, width: 56, height: 56), 22, NSColor(white: 0.11, alpha: 0.8))
        } else if !film.playing {
            let button = CGRect(x: bounds.midX - 38, y: bounds.midY - 38, width: 76, height: 76)
            Draw.box(button.insetBy(dx: -3, dy: -3), .white, 41)
            symbol("play.fill", in: button, 30, ink.accent)
        }
    }
    private func symbol(_ name: String, in rect: CGRect, _ size: CGFloat, _ back: NSColor) {
        Draw.box(rect, back, rect.height/2)
        guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold).applying(.init(paletteColors: [.white]))) else { return }
        icon.draw(in: CGRect(x: rect.midX - icon.size.width/2, y: rect.midY - icon.size.height/2, width: icon.size.width, height: icon.size.height),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
