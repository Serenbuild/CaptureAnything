import AppKit
import Vision

enum Privacy {
    // Local candidates only. Cover the whole Vision observation, even if a
    // pattern matched a short substring. OCR character boxes vary by script.
    private static let labels = "手机号|手机号码|电话|身份证|证件号|银行卡|卡号|家庭住址|收货地址|住址|姓名|联系人|邮箱|密码|验证码|密钥|password|api[_-]?key|access[_-]?token|authorization|verificationcode|passcode"
    /// 只有字段名、没有内容的一段，例如表单左栏的「密码：」。
    private static let bare = try! NSRegularExpression(pattern: "(?:\(labels))[：:=为是]?$", options: [.caseInsensitive])
    static let patterns: [(String,NSRegularExpression)] = [
        ("证件号", #"(?<![0-9])[1-9][0-9]{5}(?:18|19|20)[0-9]{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12][0-9]|3[01])[0-9]{3}[0-9X](?![0-9])"#),
        ("手机号", #"(?<![0-9])(?:\+?86)?1[3-9][0-9]{9}(?![0-9])"#),
        ("邮箱", #"[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}"#),
        ("长号码", #"(?<![0-9])[0-9]{13,19}(?![0-9])"#),
        ("网络地址", #"(?<![0-9])(?:[0-9]{1,3}\.){3}[0-9]{1,3}(?![0-9])"#),
        ("敏感字段", "(?:\(labels))[：:=为是]?[^：:=]{2,}")
    ].map { ($0.0, try! NSRegularExpression(pattern: $0.1, options: [.caseInsensitive])) }

    private static func normalized(_ text: String) -> String {
        text.precomposedStringWithCompatibilityMapping
            .filter { !$0.isWhitespace && !"-–—()（）".contains($0) }
    }
    private static func matches(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
    static func kind(_ text: String) -> String? {
        let text = normalized(text)
        return patterns.first { matches($0.1, text) }?.0
    }
    static func isLabel(_ text: String) -> Bool { matches(bare, normalized(text)) }

    static func candidates(_ image: CGImage) throws -> [CGRect] {
        let lines: [TextReader.Line]
        do { lines = try TextReader.lines(image) }
        catch CaptureError.text { return [] }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var boxes = [CGRect]()
        for row in TextReader.grouped(lines) {
            // Values and labels may come back as different observations.
            // Keep distant columns apart; a lone label claims the column after it.
            var runs = [[TextReader.Line]]()
            for line in row {
                if let last = runs.last?.last, line.rect.minX-last.rect.maxX < line.height*2.4 {
                    runs[runs.count-1].append(line)
                } else { runs.append([line]) }
            }
            let texts = runs.map { $0.map(\.text).joined() }
            for (i, run) in runs.enumerated() {
                // 表单里字段名和内容常隔得很远：前一栏只有字段名时，这一栏就是它的内容。
                let value = i > 0 && isLabel(texts[i-1]) && !isLabel(texts[i])
                guard value || kind(texts[i]) != nil else { continue }
                let rect = run.reduce(CGRect.null) { $0.union($1.rect) }
                let pad = max(4,rect.height*0.24)
                boxes.append(rect.insetBy(dx: -pad,dy: -pad).integral.intersection(bounds))
            }
        }
        return boxes
    }
}

func mosaic(_ image: CGImage, rect: CGRect, block: CGFloat) -> NSImage? {
    guard !rect.isEmpty, let crop = image.cropping(to: rect) else { return nil }
    let width = max(1,Int(rect.width / block))
    let height = max(1,Int(rect.height / block))
    guard let ctx = bitmap(width,height) else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(crop,in: CGRect(x: 0,y: 0,width: width,height: height))
    guard let tiny = ctx.makeImage() else { return nil }
    return NSImage(cgImage: tiny,size: NSSize(width: width,height: height))
}
