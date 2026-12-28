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
        case .size: return L("长截图选区每边至少 128 像素，最多 1600 万像素。请调整选区。", "A scrolling capture needs at least 128 pixels each way and at most 16 million. Adjust the selection.")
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

/// 把连续几屏接成一张。横向时把画面转置，按同样的办法逐行比对，最后再转回来。
final class Joiner {
    let handle: OpaquePointer
    let width: Int
    let height: Int
    let context: CGContext
    let sideways: Bool
    private var turned = [UInt32]()
    /// 沿滚动方向已经接了多长：竖向是高，横向是宽。
    var rows: Int { Int(sa_height(handle)) }
    init(_ image: CGImage, sideways: Bool = false) throws {
        width = image.width
        height = image.height
        self.sideways = sideways
        guard let h = sideways ? sa_new(Int32(height), Int32(width)) : sa_new(Int32(width), Int32(height)) else { throw CaptureError.size }
        guard let c = bitmap(width, height) else { sa_free(h); throw CaptureError.bitmap }
        handle = h
        context = c
        if sideways { turned = [UInt32](repeating: 0, count: width * height) }
        guard push(image) > 0 else { throw CaptureError.bitmap }
    }
    deinit { sa_free(handle) }

    func push(_ frame: CGImage) -> Int {
        guard frame.width == width, frame.height == height, let data = context.data else { return -4 }
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        let count = width * height * 4
        guard sideways else { return Int(sa_push(handle, data.assumingMemoryBound(to: UInt8.self), count)) }
        return turned.withUnsafeMutableBufferPointer { out in
            sa_transpose(data.assumingMemoryBound(to: UInt32.self), Int32(width), Int32(height), out.baseAddress!)
            return out.withMemoryRebound(to: UInt8.self) { Int(sa_push(handle, $0.baseAddress!, count)) }
        }
    }

    func finish() throws -> CGImage {
        let total = rows
        guard var pixels = sa_take(handle) else { throw CaptureError.bitmap }
        let wide = sideways ? total : width, high = sideways ? height : total
        if sideways {
            turned = []
            guard let back = malloc(wide * high * 4) else { free(pixels); throw CaptureError.bitmap }
            pixels.withMemoryRebound(to: UInt32.self, capacity: wide * high) {
                sa_transpose($0, Int32(high), Int32(wide), back.assumingMemoryBound(to: UInt32.self))
            }
            free(pixels)
            pixels = back.assumingMemoryBound(to: UInt8.self)
        }
        let bytes = Data(bytesNoCopy: pixels, count: wide * high * 4, deallocator: .free)
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: wide * 4, space: rgb, bitmapInfo: pixelInfo,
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

    /// 又宽又扁的图（多半是横向长图）整张交给系统识别，小字会大片漏掉，所以左右也分块。
    /// 实测 11 点的字在 2800 像素宽的块里漏一半以上，1800 以内基本不漏。
    static let column = 1200, overlap = 300
    private static func flat(_ image: CGImage) -> Bool {
        image.width > 6400 || (image.width > 2000 && image.width*2 > image.height*5)
    }

    static func lines(_ image: CGImage, characters: Bool = false) throws -> [Line] {
        guard flat(image) else { return try strip(image, characters: characters) }
        var lines = [Line](), seam = [CGRect]()
        for start in stride(from: 0, to: image.width, by: column) {
            let x = max(0, start - overlap), end = min(start + column, image.width)
            guard let part = image.cropping(to: CGRect(x: x, y: 0, width: min(image.width, end + overlap) - x,
                                                       height: image.height)) else { throw CaptureError.bitmap }
            let found: [Line]
            do { found = try strip(part, characters: true) } catch CaptureError.text { seam = []; continue }
            var next = [CGRect]()
            let whole = CGFloat(2*overlap)
            for line in found {
                // 重叠的地方两块都会认，而且各有认漏的时候：任何一块认出来就留下，再按位置去掉重复的。
                var kept: Line?
                for word in words(line) {
                    let rect = word.rect.offsetBy(dx: CGFloat(x), dy: 0), near = rect.height/2
                    // 贴着块边的词可能被切掉一截，旁边那块里是完整的。
                    let cut = (start > 0 && word.rect.minX < near)
                        || (end < image.width && word.rect.maxX > CGFloat(part.width) - near)
                    if (cut && rect.width < whole - rect.height) || seam.contains(where: { same($0, rect) }) {
                        if let done = kept { lines.append(done); kept = nil }
                        continue
                    }
                    if rect.maxX > CGFloat(end - overlap) { next.append(rect) }
                    let gap = kept.map { $0.text.isEmpty || !word.spaced ? "" : " " } ?? ""
                    kept = Line(text: (kept?.text ?? "") + gap + word.text, rect: kept?.rect.union(rect) ?? rect,
                                boxes: (kept?.boxes ?? []) + (gap.isEmpty ? [] : [.zero])
                                    + word.boxes.map { $0.isEmpty ? .zero : $0.offsetBy(dx: CGFloat(x), dy: 0) })
                }
                if let kept { lines.append(kept) }
            }
            seam = next
        }
        guard !lines.isEmpty else { throw CaptureError.text }
        return lines
    }
    /// 右边那块里的 b 是不是左边已经有的 a；比 a 多出一截的不算。
    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        let common = a.intersection(b)
        return !common.isNull && b.maxX < a.maxX + b.height && common.width > 0.5*min(a.width, b.width) && common.height > 0.4*min(a.height, b.height)
    }
    /// 一行拆成词：连着的西文和数字算一个，中日韩文字逐字算。
    private static func words(_ line: Line) -> [(text: String, rect: CGRect, boxes: [CGRect], spaced: Bool)] {
        let text = Array(line.text), cells = LiveText.spread(line.boxes, text, in: line.rect)
        var out = [(text: String, rect: CGRect, boxes: [CGRect], spaced: Bool)](), spaced = false, joins = false
        for (i, c) in text.enumerated() {
            if c == " " { spaced = true; joins = false; continue }
            let latin = c.isASCII
            if latin && joins {
                out[out.count-1].text.append(c)
                out[out.count-1].rect = out[out.count-1].rect.union(cells[i])
                out[out.count-1].boxes.append(line.boxes[i])
            } else { out.append((String(c), cells[i], [line.boxes[i]], spaced)) }
            spaced = false
            joins = latin
        }
        return out
    }

    private static func strip(_ image: CGImage, characters: Bool) throws -> [Line] {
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
