import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 逐帧写 GIF：每帧单独压缩后接到文件末尾，内存不随时长增长。
/// ImageIO 自带的多帧写法要把所有画面留到最后，60 秒的录屏会占两个多 GB。
final class GIFWriter {
    private let file: FileHandle

    init(_ url: URL, width: Int, height: Int) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CaptureError.bitmap }
        file = try FileHandle(forWritingTo: url)
        var head = Data("GIF89a".utf8)
        head += Self.word(width) + Self.word(height) + [0x70, 0, 0]          // 不用全局色表，每帧自带
        head += [0x21, 0xFF, 11] + Data("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]   // 无限循环
        try file.write(contentsOf: head)
    }
    deinit { try? file.close() }

    private static func word(_ value: Int) -> Data { Data([UInt8(value & 255), UInt8(value >> 8 & 255)]) }

    /// delay 的单位是百分之一秒。
    func add(_ image: CGImage, delay: Int) throws {
        let single = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(single, UTType.gif.identifier as CFString, 1, nil)
        else { throw CaptureError.bitmap }
        CGImageDestinationAddImage(out, image, nil)
        guard CGImageDestinationFinalize(out), let frame = Self.frame(in: [UInt8](single as Data))
        else { throw CaptureError.bitmap }
        // 画面控制块：保留上一帧，不用透明色。
        try file.write(contentsOf: Data([0x21, 0xF9, 4, 0x04]) + Self.word(delay) + [0, 0] + frame)
    }

    func finish() throws {
        try file.write(contentsOf: Data([0x3B]))
        try file.close()
    }

    /// 从单帧 GIF 里取出图像块，色表一律改成跟着这一帧走。
    static func frame(in bytes: [UInt8]) -> Data? {
        func table(_ flags: UInt8) -> Int { flags & 0x80 == 0 ? 0 : 3 << (Int(flags & 7) + 1) }
        /// 从 i 起跳过一串子块，返回结束标记之后的位置。
        func skip(_ start: Int) -> Int? {
            var i = start
            while i < bytes.count {
                if bytes[i] == 0 { return i + 1 }
                i += Int(bytes[i]) + 1
            }
            return nil
        }
        guard bytes.count > 13 else { return nil }
        let global = 13..<(13 + table(bytes[10]))
        var i = global.upperBound
        while i < bytes.count {
            if bytes[i] == 0x21 {
                guard let next = skip(i + 2) else { return nil }
                i = next
                continue
            }
            guard bytes[i] == 0x2C, i + 10 < bytes.count else { return nil }
            let flags = bytes[i+9], local = (i+10)..<(i+10+table(flags))
            guard let end = skip(local.upperBound + 1) else { return nil }
            let colors = local.isEmpty ? global : local
            guard !colors.isEmpty, colors.upperBound <= bytes.count else { return nil }
            let size = local.isEmpty ? bytes[10] & 7 : flags & 7
            return Data(bytes[i..<(i+9)]) + [flags & 0x40 | 0x80 | size] + bytes[colors] + bytes[local.upperBound..<end]
        }
        return nil
    }
}
