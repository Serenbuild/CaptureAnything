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
    /// 用户自己选的截图文件夹；没选过就是 nil，用默认位置。
    static var folder: String? {
        get { defaults.string(forKey: "folder") }
        set { defaults.set(newValue, forKey: "folder") }
    }
}

/// 截图库就是一个普通文件夹（按月分子目录），不建数据库，访达里也能直接整理。
enum Store {
    enum Kind: Int {
        case shot = 1, long, video
    }
    struct Item: Equatable {
        let url: URL
        let kind: Kind
        let date: Date
        /// 文件内容的版本：同一个路径被换成别的内容，也要当成变化。
        let version: String
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    /// 默认位置：「图片」里的 CaptureAnything。
    static var standard = place(in: FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0])
    static var root = Prefs.folder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? standard

    /// 选中的文件夹里再放一层 CaptureAnything：选了桌面或照片目录时，截图库不会把别的图片也列进来。
    static func place(in folder: URL) -> URL {
        folder.lastPathComponent.lowercased() == "captureanything" ? folder
            : folder.appendingPathComponent("CaptureAnything", isDirectory: true)
    }

    /// 换存放位置，nil 是恢复默认。先试写一次，写不进去就报错，位置不变。已有的文件不动。
    static func use(_ folder: URL?) throws {
        let next = folder.map { place(in: $0.standardizedFileURL) } ?? standard
        try prepare(next)
        let probe = next.appendingPathComponent(".\(UUID().uuidString)")
        try Data().write(to: probe)
        try? FileManager.default.removeItem(at: probe)
        Prefs.folder = next.path == standard.path ? nil : next.path
        root = next
    }

    /// 自选的文件夹可能被删掉、改名，或者在一块没插上的硬盘里。
    static var reachable: Bool { reachable(root) }
    private static func reachable(_ folder: URL) -> Bool {
        folder.path == standard.path || FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path)
    }
    /// 上一级不在了就报错，不去凭空重建一条旧路径。
    static func prepare(_ folder: URL = root) throws {
        guard reachable(folder) else { throw CaptureError.folder }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    static func destination(app: String, tag: String = "", ext: String, date: Date = Date()) throws -> URL {
        try prepare()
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
                kind = isLong(url) ? .long : .shot
            case "mp4", "mov", "gif": kind = .video
            default: continue
            }
            guard let version = version(url) else { continue }
            items.append(Item(url: url, kind: kind, date: values.creationDate ?? .distantPast, version: version))
        }
        return items.sorted { $0.date > $1.date }
    }

    private static func version(_ url: URL) -> String? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return "\(info.st_ino) \(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
    }
    /// 文件还在，而且和列出来时是同一份内容。
    static func unchanged(_ item: Item) -> Bool { version(item.url) == item.version }

    /// 长图靠文件名里的标签认，中英文两种都要认；改名后标签没了，就看文件上留的记号。
    private static let longMark = CA_IDENTIFIER + ".long"
    private static func isLong(_ url: URL) -> Bool {
        let stem = url.deletingPathExtension().lastPathComponent
        return stem.contains("长图") || stem.range(of: #" Scrolling( \d+)?$"#, options: .regularExpression) != nil
            || getxattr(url.path, longMark, nil, 0, 0, 0) >= 0
    }

    /// 改名，返回新位置；名字为空或没变时返回 nil。
    static func rename(_ item: Item, to text: String) throws -> URL? {
        // 以点开头的文件会被当成隐藏文件，从截图库里消失。
        let name = String(text.replacingOccurrences(of: "/", with: "-")
            .drop { $0 == "." || $0.isWhitespace }).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.name else { return nil }
        let target = item.url.deletingLastPathComponent()
            .appendingPathComponent(name).appendingPathExtension(item.url.pathExtension)
        try FileManager.default.moveItem(at: item.url, to: target)
        if item.kind == .long { setxattr(target.path, longMark, "1", 1, 0, 0) }
        return target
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
        // 写完整了才换成正式的名字，中途失败不留半截文件。
        let draft = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: draft) }
        var out: GIFWriter?
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 960, height: 960)
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
        for i in 0..<count {
            try autoreleasepool {
                let frame = try maker.copyCGImage(at: CMTime(seconds: Double(i) / fps, preferredTimescale: 600),
                                                  actualTime: nil)
                if out == nil { out = try GIFWriter(draft, width: frame.width, height: frame.height) }
                try out?.add(frame, delay: Int(100 / fps))
            }
        }
        try out?.finish()
        try FileManager.default.moveItem(at: draft, to: url)
        return url
    }
}
