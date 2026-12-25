import AppKit
import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// 区域录屏：ScreenCaptureKit 取帧，系统硬件编码写 H.264 MP4。画面和声音只落在本地文件。
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate {
    let url: URL
    private let screen: NSScreen
    private let area: CGRect
    private let audio: Bool
    private let queue = DispatchQueue(label: "com.serenbuild.CaptureAnything.record", qos: .userInitiated)
    // 这三样自检会换成自己准备的。
    var stream: SCStream?
    var writer: AVAssetWriter?
    var video: AVAssetWriterInput?
    private var sound: AVAssetWriterInput?
    private var last: CMSampleBuffer?
    private var started = false
    private var finished = false
    private let hud: NSPanel
    private let guide: NSPanel
    private let clock = NSTextField(labelWithString: L("正在开始…", "Starting…"))
    private var timer: Timer?
    private var since = Date()
    private var stopRequested = false
    /// 中途出错、只留下前面一部分。
    private(set) var interrupted = false
    /// 停止录制那一刻领的票，写完文件后凭它复制。
    private(set) var ticket: CopyTicket?
    var done: ((Result<URL, Error>) -> Void)?
    var windowNumbers: [Int] { [hud.windowNumber, guide.windowNumber] }

    init(screen: NSScreen, area: CGRect, url: URL, audio: Bool) {
        self.screen = screen
        self.area = area
        self.url = url
        self.audio = audio
        let frame = screen.frame
        let rect = CGRect(x: frame.minX+area.minX, y: frame.maxY-area.maxY, width: area.width, height: area.height)
        let safe = screen.visibleFrame
        let x = min(max(rect.midX - 110, safe.minX+5), safe.maxX-225)
        let y = rect.minY > safe.minY+56 ? rect.minY-48 : min(safe.maxY-44, rect.maxY+8)
        hud = NSPanel(contentRect: NSRect(x: x, y: y, width: 220, height: 40),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        guide = NSPanel(contentRect: rect.insetBy(dx: -2, dy: -2), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        super.init()
        for panel in [hud, guide] {
            panel.level = .floating
            panel.isOpaque = false
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView?.wantsLayer = true
        }
        guide.ignoresMouseEvents = true
        guide.hasShadow = false
        guide.contentView?.layer?.borderColor = NSColor.systemRed.cgColor
        guide.contentView?.layer?.borderWidth = 2
        let bar = hud.contentView!
        bar.layer?.cornerRadius = 10
        bar.layer?.backgroundColor = NSColor(white: 0.105, alpha: 0.97).cgColor
        bar.appearance = NSAppearance(named: .darkAqua)
        clock.frame = NSRect(x: 14, y: 11, width: 130, height: 18)
        clock.textColor = .white
        clock.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        bar.addSubview(clock)
        let stop = button(L("停止", "Stop"), self, #selector(finish))
        stop.frame = NSRect(x: 142, y: 4, width: 70, height: 32)
        bar.addSubview(stop)
    }

    func start() {
        guide.orderFrontRegardless()
        hud.orderFrontRegardless()
        Task { @MainActor in
            do { try await self.open() }
            catch { self.end(.failure(error)) }
        }
    }

    /// 每隔两秒把已录内容落成可播放的一段：断电、崩溃或磁盘写满时，前面的部分还在。
    static func writer(_ url: URL, width: Int, height: Int, audio: Bool) throws
        -> (AVAssetWriter, video: AVAssetWriterInput, sound: AVAssetWriterInput?) {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            // 分段写入时，末尾一段只有补的那一帧；允许帧重排会让系统写这一段时报错（-16341）。
            AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: false]
        ])
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        guard audio else { return (writer, video, nil) }
        let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000
        ])
        sound.expectsMediaDataInRealTime = true
        writer.add(sound)
        return (writer, video, sound)
    }

    /// 文件里已经写下的部分能不能播放。
    static func playable(_ url: URL) -> Bool {
        let asset = AVURLAsset(url: url)
        return asset.isPlayable && CMTimeGetSeconds(asset.duration) > 0
    }

    @MainActor private func open() async throws {
        // 边框和计时条不能录进画面。
        let source = try await Source.make(screen, excluding: windowNumbers)
        let config = SCStreamConfiguration()
        config.sourceRect = area
        config.width = max(2, Int(area.width * source.scale) / 2 * 2)
        config.height = max(2, Int(area.height * source.scale) / 2 * 2)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 5
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.capturesAudio = audio
        config.excludesCurrentProcessAudio = true

        let (writer, video, sound) = try Self.writer(url, width: config.width, height: config.height, audio: audio)
        self.sound = sound
        guard writer.startWriting() else { throw writer.error ?? CaptureError.recording }
        self.writer = writer
        self.video = video

        let stream = SCStream(filter: source.filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if audio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        try await stream.startCapture()
        self.stream = stream
        since = Date()
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        if stopRequested { finish() }
    }

    private func tick() {
        // 多半是磁盘写满：马上停下，别让人对着已经录不进去的画面继续操作。
        if writer?.status == .failed { finish(); return }
        let seconds = Int(Date().timeIntervalSince(since))
        clock.stringValue = String(format: L("● %02d:%02d  录制中", "● %02d:%02d  REC"), seconds/60, seconds%60)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !finished, let writer, writer.status == .writing, buffer.isValid else { return }
        if type == .screen {
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]],
                  let raw = attachments.first?[.status] as? Int,
                  SCFrameStatus(rawValue: raw) == .complete else { return }
            if !started {
                writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(buffer))
                started = true
            }
            last = buffer
            if video?.isReadyForMoreMediaData == true { video?.append(buffer) }
        } else if type == .audio, started, sound?.isReadyForMoreMediaData == true {
            sound?.append(buffer)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        // 从系统菜单栏点「停止共享」是正常结束；其余（显示器断开、系统中断等）都算没录完。
        let error = error as NSError
        let chosen = error.domain == SCStreamErrorDomain && error.code == SCStreamError.Code.userStopped.rawValue
        DispatchQueue.main.async {
            if !self.stopRequested && !chosen { self.interrupted = true }
            self.finish()
        }
    }

    @objc func finish() {
        guard !stopRequested || stream != nil else { return }
        if !stopRequested { ticket = CopyTicket() }
        stopRequested = true
        guard let stream else { return }   // 还没启动完，启动后立即停止。
        self.stream = nil
        timer?.invalidate()
        clock.stringValue = L("正在保存…", "Saving…")
        Task { @MainActor in
            try? await stream.stopCapture()
            self.queue.async { self.flush() }
        }
    }

    private func flush() {
        finished = true
        guard let writer, started, let video else {
            writer?.cancelWriting()
            DispatchQueue.main.async { self.end(.failure(CaptureError.recording)) }
            return
        }
        guard writer.status == .writing else {
            DispatchQueue.main.async { self.end(.failure(writer.error ?? CaptureError.recording)) }
            return
        }
        // 画面静止时系统不再发帧，补一帧到当前时刻，并写明就到这里结束：
        // 不写明的话，补的这一帧会照着前面静止的时长再撑一遍，视频比实际长。
        if let last {
            let now = CMClockGetTime(CMClockGetHostTimeClock()), latest = CMSampleBufferGetPresentationTimeStamp(last)
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: now, decodeTimeStamp: .invalid)
            var copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: last, sampleTimingEntryCount: 1,
                                                  sampleTimingArray: &timing, sampleBufferOut: &copy)
            if let copy, now > latest, video.isReadyForMoreMediaData { video.append(copy) }
            writer.endSession(atSourceTime: CMTimeMaximum(now, latest))
        }
        last = nil
        video.markAsFinished()
        sound?.markAsFinished()
        writer.finishWriting {
            DispatchQueue.main.async {
                self.end(writer.status == .completed ? .success(self.url)
                         : .failure(writer.error ?? CaptureError.recording))
            }
        }
    }

    private func end(_ result: Result<URL, Error>) {
        timer?.invalidate()
        guide.orderOut(nil)
        hud.orderOut(nil)
        var result = result
        if case .failure = result {
            if Self.playable(url) { interrupted = true; result = .success(url) }
            else { try? FileManager.default.removeItem(at: url) }
        }
        done?(result)
        done = nil
    }
}
