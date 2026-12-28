import AppKit
import ScreenCaptureKit
import Vision
import ImageIO
import UniformTypeIdentifiers

enum CaptureError: LocalizedError {
    case screen, size, bitmap, text, recording, gifLength, folder
    var errorDescription: String? {
        switch self {
        case .screen: return L("找不到所选显示器，请重新框选。", "That display is gone. Please frame the area again.")
        case .size: return L("长截图选区至少 96 × 128 像素，最多 1600 万像素。请调整选区。", "A scrolling capture needs at least 96 × 128 pixels and at most 16 million. Adjust the selection.")
        case .bitmap: return L("无法生成图像，请缩小选区后重试。", "Couldn't create the image. Try a smaller area.")
        case .text: return L("没有识别到文字，剪贴板保持不变。", "No text found. The clipboard is unchanged.")
        case .recording: return L("录屏没有生成可用文件，请重试。", "The recording produced no usable file. Please try again.")
        case .gifLength: return L("GIF 只支持 60 秒以内的录屏。", "GIF export is limited to recordings of 60 seconds.")
        case .folder: return L("找不到截图文件夹，请到设置里重新选一个。", "The captures folder is missing. Choose another in Settings.")
        }
    }
}

struct Source {
    let filter: SCContentFilter
    let size: CGSize
    let scale: CGFloat

    static func content() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    static func make(_ screen: NSScreen, excluding windows: [Int] = [], excludingSelf: Bool = false,
                     content: SCShareableContent? = nil) async throws -> Source {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let id = screen.deviceDescription[key] as? NSNumber else { throw CaptureError.screen }
        let list: SCShareableContent
        if let content { list = content } else { list = try await Source.content() }
        guard let display = list.displays.first(where: { $0.displayID == id.uint32Value }) else {
            throw CaptureError.screen
        }
        // 只排除指定的浮层；贴图这类自家窗口应当能被截到。
        let own = ProcessInfo.processInfo.processIdentifier
        let excluded = list.windows.filter {
            windows.contains(Int($0.windowID)) || (excludingSelf && $0.owningApplication?.processID == own)
        }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        return Source(filter: filter, size: screen.frame.size, scale: screen.backingScaleFactor)
    }

    func capture(_ region: CGRect? = nil) async throws -> CGImage {
        let rect = region ?? CGRect(origin: .zero, size: size)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.sourceRect = rect
        config.width = Int((rect.width * scale).rounded())
        config.height = Int((rect.height * scale).rounded())
        config.pixelFormat = kCVPixelFormatType_32BGRA
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }
}

let pixelInfo = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

func bitmap(_ width: Int, _ height: Int) -> CGContext? {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
              bytesPerRow: width * 4, space: rgb, bitmapInfo: pixelInfo.rawValue)
}

func flattened(_ image: CGImage, paint: ((CGSize) -> Void)? = nil) throws -> CGImage {
    let size = CGSize(width: image.width, height: image.height)
    guard let ctx = bitmap(image.width, image.height) else { throw CaptureError.bitmap }
    ctx.draw(image, in: CGRect(origin: .zero, size: size))
    if let paint {
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        paint(size)
        NSGraphicsContext.restoreGraphicsState()
    }
    guard let result = ctx.makeImage() else { throw CaptureError.bitmap }
    return result
}

final class Joiner {
    let handle: OpaquePointer
    let width: Int
    let height: Int
    let context: CGContext
    var rows: Int { Int(sa_height(handle)) }
    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        guard let h = sa_new(Int32(width), Int32(height)) else { throw CaptureError.size }
        guard let c = bitmap(width, height) else { sa_free(h); throw CaptureError.bitmap }
        handle = h
        context = c
        guard push(image) > 0 else { throw CaptureError.bitmap }
    }
    deinit { sa_free(handle) }

    func push(_ frame: CGImage) -> Int {
        guard frame.width == width, frame.height == height, let data = context.data else { return -4 }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Int(sa_push(handle, data.assumingMemoryBound(to: UInt8.self), width * height * 4))
    }

    func finish() throws -> CGImage {
        let total = rows
        guard let pixels = sa_take(handle) else { throw CaptureError.bitmap }
        let bytes = Data(bytesNoCopy: pixels, count: width * total * 4, deallocator: .free)
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: total, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: rgb, bitmapInfo: pixelInfo,
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else { throw CaptureError.bitmap }
        return image
    }
}

enum TextReader {
    struct Line {
        let text: String
        let rect: CGRect
        /// 逐字的框，只在需要划选时才取。
        var boxes = [CGRect]()
        var x: CGFloat { rect.minX }
        var y: CGFloat { rect.midY }
        var height: CGFloat { rect.height }
    }

    static func lines(_ image: CGImage, characters: Bool = false) throws -> [Line] {
        var lines = [Line]()
        // Keep only lines whose center falls in the current tile's core.
        for start in stride(from: 0, to: image.height, by: 1800) {
            try autoreleasepool {
                let end = min(start + 1800, image.height)
                let y = max(0, start - 128)
                let h = min(image.height, end + 128) - y
                guard let tile = image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: h)) else {
                    throw CaptureError.bitmap
                }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                let supported = try request.supportedRecognitionLanguages()
                let languages = ["zh-Hans", "zh-Hant", "en-US"].filter { supported.contains($0) }
                if !languages.isEmpty { request.recognitionLanguages = languages }
                try VNImageRequestHandler(cgImage: tile, options: [:]).perform([request])
                for obs in request.results ?? [] {
                    let box = obs.boundingBox
                    let cy = CGFloat(y) + (1 - box.midY) * CGFloat(h)
                    guard cy >= CGFloat(start), cy < CGFloat(end),
                          let best = obs.topCandidates(1).first, !best.string.isEmpty else { continue }
                    let text = best.string
                    func pixels(_ box: CGRect) -> CGRect {
                        CGRect(x: box.minX * CGFloat(image.width), y: CGFloat(y)+(1-box.maxY)*CGFloat(h),
                               width: box.width*CGFloat(image.width), height: box.height*CGFloat(h))
                    }
                    var line = Line(text: text, rect: pixels(box))
                    if characters {
                        line.boxes = text.indices.map { i in
                            guard let found = try? best.boundingBox(for: i..<text.index(after: i)),
                                  found.boundingBox.width > 0 else { return .zero }
                            return pixels(found.boundingBox)
                        }
                    }
                    lines.append(line)
                }
            }
        }
        guard !lines.isEmpty else { throw CaptureError.text }
        return lines
    }
    static func grouped(_ lines: [Line]) -> [[Line]] {
        var rows = [[Line]]()
        for line in lines.sorted(by: { $0.y < $1.y }) {
            if let first = rows.last?.first, line.y - first.y < 0.48 * min(first.height, line.height) {
                rows[rows.count - 1].append(line)
            } else { rows.append([line]) }
        }
        return rows.map { $0.sorted { $0.x < $1.x } }
    }
    /// 中日韩文字之间不插空格，其余按单词空格连接。
    static func join(_ pieces: [String]) -> String {
        func wide(_ c: Character?) -> Bool {
            guard let v = c?.unicodeScalars.first?.value else { return false }
            return (0x2E80...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v) || (0xFF00...0xFF60).contains(v)
        }
        return pieces.reduce("") { out, next in
            if out.isEmpty { return next }
            return out + (wide(out.last) || wide(next.first) ? "" : " ") + next
        }
    }

    /// 中文模型常把代码里的半角标点认成全角；两侧都是 ASCII 时改回来。
    static func narrow(_ text: String) -> String {
        let map: [Character: Character] = ["（": "(", "）": ")", "：": ":", "，": ",", "；": ";"]
        var out = Array(text)
        for i in out.indices {
            guard let half = map[out[i]] else { continue }
            let before = out[..<i].last { $0 != " " }, after = out[(i+1)...].first { $0 != " " }
            if before?.isASCII ?? true, after?.isASCII ?? true { out[i] = half }
        }
        return String(out)
    }

    static func read(_ image: CGImage) throws -> String {
        // 小选区先放大两倍，细小文字的识别率明显更好。
        var input = image
        if image.width < 700 && image.height < 300, let context = bitmap(image.width*2, image.height*2) {
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width*2, height: image.height*2))
            input = context.makeImage() ?? image
        }
        do {
            return try grouped(lines(input)).map { narrow(join($0.map(\.text))) }.joined(separator: "\n")
        } catch CaptureError.text {
            // 没有文字时顺带认一下二维码和条码。
            let request = VNDetectBarcodesRequest()
            try? VNImageRequestHandler(cgImage: input, options: [:]).perform([request])
            let codes = (request.results ?? []).compactMap(\.payloadStringValue)
            guard !codes.isEmpty else { throw CaptureError.text }
            return codes.joined(separator: "\n")
        }
    }
}

func png(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { throw CaptureError.bitmap }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CaptureError.bitmap }
    return data as Data
}
