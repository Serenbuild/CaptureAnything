import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum Prefs {
    static var defaults = UserDefaults.standard
    private static func flag(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }
    static var autoSave: Bool {
        get { flag("autoSave", true) }
        set { defaults.set(newValue, forKey: "autoSave") }
    }
    static var systemAudio: Bool {
        get { flag("systemAudio", false) }
        set { defaults.set(newValue, forKey: "systemAudio") }
    }
    /// 取字后先弹出结果窗口；关掉后直接复制。
    static var textWindow: Bool {
        get { flag("textWindow", true) }
        set { defaults.set(newValue, forKey: "textWindow") }
    }
}

/// 截图库就是一个普通文件夹（按月分子目录），不建数据库，访达里也能直接整理。
enum Store {
    enum Kind: Int {
        case shot = 1, long, video
    }
    struct Item {
        let url: URL
        let kind: Kind
        let date: Date
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    static var root = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CaptureAnything", isDirectory: true)

    static func destination(app: String, tag: String = "", ext: String, date: Date = Date()) throws -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM"
        let folder = root.appendingPathComponent(format.string(from: date), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let owner = String(app.map { "/:\n".contains($0) ? "-" : $0 }.prefix(40))
        let stem = [format.string(from: date), owner, tag].filter { !$0.isEmpty }.joined(separator: " ")
        var url = folder.appendingPathComponent(stem + "." + ext)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(stem) \(n).\(ext)")
            n += 1
        }
        return url
    }

    @discardableResult
    static func save(_ data: Data, app: String, tag: String = "") throws -> URL {
        let url = try destination(app: app, tag: tag, ext: "png")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func list() -> [Item] {
        let keys: [URLResourceKey] = [.creationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { return [] }
        var items = [Item]()
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let kind: Kind
            switch url.pathExtension.lowercased() {
            case "png", "jpg", "jpeg":
                // 长图靠文件名里的标签认，中英文两种都要认。
                let stem = url.deletingPathExtension().lastPathComponent
                let long = stem.contains("长图") || stem.range(of: #" Scrolling( \d+)?$"#, options: .regularExpression) != nil
                kind = long ? .long : .shot
            case "mp4", "mov", "gif": kind = .video
            default: continue
            }
            items.append(Item(url: url, kind: kind, date: values.creationDate ?? .distantPast))
        }
        return items.sorted { $0.date > $1.date }
    }

    static func thumbnail(_ item: Item, side: Int = 420) -> NSImage? {
        let image: CGImage?
        if item.url.pathExtension.lowercased() == "mp4" || item.url.pathExtension.lowercased() == "mov" {
            let maker = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
            maker.appliesPreferredTrackTransform = true
            maker.maximumSize = CGSize(width: side, height: side)
            image = try? maker.copyCGImage(at: .zero, actualTime: nil)
        } else {
            guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side
            ] as CFDictionary)
        }
        guard let image else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    static func load(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// 录屏转 GIF：10 帧/秒、最长边 960、最多 60 秒。
    static func gif(from video: URL) throws -> URL {
        let asset = AVURLAsset(url: video)
        let seconds = CMTimeGetSeconds(asset.duration)
        guard seconds > 0, seconds <= 60 else { throw CaptureError.gifLength }
        let fps = 10.0
        let count = max(1, Int(seconds * fps))
        var url = video.deletingPathExtension().appendingPathExtension("gif")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = video.deletingLastPathComponent()
                .appendingPathComponent("\(video.deletingPathExtension().lastPathComponent) \(n).gif")
            n += 1
        }
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil)
        else { throw CaptureError.bitmap }
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary:
            [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 960, height: 960)
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
        for i in 0..<count {
            try autoreleasepool {
                let frame = try maker.copyCGImage(at: CMTime(seconds: Double(i) / fps, preferredTimescale: 600),
                                                  actualTime: nil)
                CGImageDestinationAddImage(out, frame, [kCGImagePropertyGIFDictionary:
                    [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(out) else { throw CaptureError.bitmap }
        return url
    }
}
