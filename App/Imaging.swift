import AppKit
import ScreenCaptureKit
import Vision
import ImageIO
import UniformTypeIdentifiers

enum CaptureError: LocalizedError {
    case screen, size, bitmap, text
    var errorDescription: String? {
        switch self {
        case .screen: return "找不到所选显示器，请重新框选。"
        case .size: return "长截图选区至少 96 × 128 像素，最多 1600 万像素。请调整选区。"
        case .bitmap: return "无法生成图像，请缩小选区后重试。"
        case .text: return "没有识别到文字，剪贴板保持不变。"
        }
    }
}

struct Source {
    let filter: SCContentFilter
    let size: CGSize
    let scale: CGFloat

    static func make(_ screen: NSScreen) async throws -> Source {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let id = screen.deviceDescription[key] as? NSNumber else { throw CaptureError.screen }
        let list = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = list.displays.first(where: { $0.displayID == id.uint32Value }) else {
            throw CaptureError.screen
        }
        let excluded = list.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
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
        var x: CGFloat { rect.minX }
        var y: CGFloat { rect.midY }
        var height: CGFloat { rect.height }
    }

    static func lines(_ image: CGImage) throws -> [Line] {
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
                          let text = obs.topCandidates(1).first?.string, !text.isEmpty else { continue }
                    lines.append(Line(text: text, rect: CGRect(
                        x: box.minX * CGFloat(image.width), y: CGFloat(y)+(1-box.maxY)*CGFloat(h),
                        width: box.width*CGFloat(image.width), height: box.height*CGFloat(h))))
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
    static func read(_ image: CGImage) throws -> String {
        try grouped(lines(image)).map { $0.map { $0.text }.joined(separator: " ") }.joined(separator: "\n")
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
