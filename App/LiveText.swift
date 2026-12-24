import AppKit

/// 选区里可以直接划选的文字。坐标都是选区图片的像素。
struct LiveText {
    struct Line {
        let text: [Character]
        let cells: [CGRect]
        let rect: CGRect
    }
    /// 第几行的第几个字之前。
    struct Position: Comparable {
        var line: Int
        var index: Int
        static func < (a: Position, b: Position) -> Bool { (a.line, a.index) < (b.line, b.index) }
    }

    /// 按阅读顺序排列；row 相同的几段在同一行上。
    let lines: [Line]
    private let row: [Int]
    var isEmpty: Bool { lines.isEmpty }
    var end: Position { Position(line: max(lines.count-1, 0), index: lines.last?.text.count ?? 0) }

    init(_ rows: [[Line]]) {
        lines = rows.flatMap { $0 }
        row = rows.enumerated().flatMap { i, line in Array(repeating: i, count: line.count) }
    }

    static func read(_ image: CGImage) throws -> LiveText {
        // 小选区先放大两倍再认，坐标再缩回来。
        var input = image, factor: CGFloat = 1
        if image.width < 700 && image.height < 300, let context = bitmap(image.width*2, image.height*2) {
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width*2, height: image.height*2))
            if let large = context.makeImage() { input = large; factor = 0.5 }
        }
        let found: [TextReader.Line]
        do { found = try TextReader.lines(input, characters: true) }
        catch CaptureError.text { return LiveText([]) }
        let shrink = CGAffineTransform(scaleX: factor, y: factor)
        return LiveText(TextReader.grouped(found).map { pieces in
            pieces.map { piece in
                let text = Array(TextReader.narrow(piece.text))
                let rect = piece.rect.applying(shrink)
                let boxes = piece.boxes.map { $0.applying(shrink) }
                return Line(text: text, cells: spread(boxes, text, in: rect), rect: rect)
            }
        })
    }

    /// 给每个字分一格。空格没有框；有的系统只给到整个单词的框，按字宽分开。
    static func spread(_ boxes: [CGRect], _ text: [Character], in line: CGRect) -> [CGRect] {
        var spans = [(CGFloat, CGFloat)?](repeating: nil, count: text.count)
        let font = NSFont.systemFont(ofSize: 20)
        func width(_ c: Character) -> CGFloat { (String(c) as NSString).size(withAttributes: [.font: font]).width }
        func divide(_ range: Range<Int>, _ from: CGFloat, _ to: CGFloat) {
            let widths = range.map { width(text[$0]) }
            let total = max(widths.reduce(0, +), 1)
            var x = from
            for (offset, i) in range.enumerated() {
                let next = x + (to - from) * widths[offset] / total
                spans[i] = (x, next)
                x = next
            }
        }
        var i = 0
        while i < text.count {
            guard boxes.indices.contains(i), boxes[i].width > 0 else { i += 1; continue }
            var j = i + 1
            while j < text.count && boxes.indices.contains(j) && boxes[j].minX == boxes[i].minX
                    && boxes[j].width == boxes[i].width { j += 1 }
            divide(i..<j, boxes[i].minX, boxes[i].maxX)
            i = j
        }
        i = 0
        while i < text.count {
            if spans[i] != nil { i += 1; continue }
            var j = i + 1
            while j < text.count && spans[j] == nil { j += 1 }
            let from = i > 0 ? spans[i-1]!.1 : line.minX
            let to = j < text.count ? spans[j]!.0 : line.maxX
            divide(i..<j, from, max(from, to))
            i = j
        }
        return spans.map { CGRect(x: $0!.0, y: line.minY, width: $0!.1 - $0!.0, height: line.height) }
    }

    /// 指针下面是不是文字。
    func line(at p: CGPoint) -> Int? {
        lines.firstIndex { $0.rect.insetBy(dx: -4, dy: -2).contains(p) }
    }

    /// 离指针最近的插入位置：拖到行外时停在行首或行尾。
    func caret(at p: CGPoint) -> Position {
        func gap(_ r: CGRect) -> (CGFloat, CGFloat) {
            (max(r.minY - p.y, p.y - r.maxY, 0), max(r.minX - p.x, p.x - r.maxX, 0))
        }
        guard let i = lines.indices.min(by: { gap(lines[$0].rect) < gap(lines[$1].rect) }) else {
            return Position(line: 0, index: 0)
        }
        let line = lines[i], half = line.rect.height / 2
        if p.y < line.rect.minY - half { return Position(line: i, index: 0) }
        if p.y > line.rect.maxY + half { return Position(line: i, index: line.text.count) }
        return Position(line: i, index: line.cells.filter { $0.midX < p.x }.count)
    }

    /// 双击取词。中文按词语切分。
    func word(at p: CGPoint) -> (Position, Position)? {
        guard let i = self.line(at: p), let hit = lines[i].cells.firstIndex(where: { p.x < $0.maxX }) else { return nil }
        let text = String(lines[i].text)
        var found = (hit, hit + 1)
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { _, range, _, stop in
            let from = text.distance(from: text.startIndex, to: range.lowerBound)
            let to = text.distance(from: text.startIndex, to: range.upperBound)
            if from <= hit && hit < to { found = (from, to); stop = true }
        }
        return (Position(line: i, index: found.0), Position(line: i, index: found.1))
    }

    /// 选中范围里每一行取哪几个字。跨行时只带上和首尾两行同一栏的内容，避免把旁边栏目卷进来。
    private func pieces(_ a: Position, _ b: Position) -> [(Int, Range<Int>)] {
        let from = min(a, b), to = max(a, b)
        guard !lines.isEmpty, from != to else { return [] }
        let first = lines[from.line].rect, last = lines[to.line].rect
        let left = min(first.minX, last.minX), right = max(first.maxX, last.maxX)
        return (from.line...to.line).compactMap { i in
            let line = lines[i]
            if i != from.line && i != to.line && (line.rect.maxX <= left || line.rect.minX >= right) { return nil }
            let start = i == from.line ? from.index : 0
            let stop = i == to.line ? to.index : line.text.count
            return start < stop ? (i, start..<stop) : nil
        }
    }

    /// hidden 返回 true 的字被遮挡了，既不高亮也不复制。
    func string(_ a: Position, _ b: Position, hidden: (CGRect) -> Bool) -> String {
        var out = [[String]](), previous = -1
        for (i, range) in pieces(a, b) {
            let kept = range.filter { !hidden(lines[i].cells[$0]) }.map { lines[i].text[$0] }
            let part = String(kept).trimmingCharacters(in: .whitespaces)
            if part.isEmpty { continue }
            if row[i] == previous { out[out.count-1].append(part) } else { out.append([part]) }
            previous = row[i]
        }
        return out.map { TextReader.join($0) }.joined(separator: "\n")
    }

    func highlights(_ a: Position, _ b: Position, hidden: (CGRect) -> Bool) -> [CGRect] {
        pieces(a, b).compactMap { i, range in
            let cells = range.map { lines[i].cells[$0] }.filter { !hidden($0) }
            return cells.isEmpty ? nil : cells.dropFirst().reduce(cells[0]) { $0.union($1) }
        }
    }
}
