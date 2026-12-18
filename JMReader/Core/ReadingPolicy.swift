import Foundation

enum ReadingPolicy {
    static func window(center: Int, total: Int, preload: Int, double: Bool, limited: Bool) -> [Int] {
        guard center > 0, center <= total else { return [] }
        let count = min(limited ? 2 : 8, max(1, preload))
        let ahead = min(total - center, double ? max(3, count + 1) : count)
        var pages = [center]
        for offset in 1...max(2, ahead) {
            if offset <= ahead { pages.append(center + offset) }
            if offset <= 2, center > offset { pages.append(center - offset) }
        }
        return pages
    }

    static func focus(_ frames: [Int: CGRect], height: CGFloat) -> Int? {
        let line = height * 0.35
        return frames.keys.sorted().first { page in
            guard let frame = frames[page] else { return false }
            return frame.maxY > line && frame.minY < height
        } ?? frames.keys.max()
    }

    // 按原图整数切片边界缩放，避免对缩略图再次取余造成条带错位。
    static func bands(original: Int, scaled: Int, count: Int) -> [Range<Int>] {
        guard count > 0, original >= count, scaled >= count else { return [] }
        let step = original / count
        let edges = (0..<count).map {
            Int((Double($0 * step) * Double(scaled) / Double(original)).rounded())
        } + [scaled]
        return (0..<count).reversed().map { edges[$0]..<edges[$0 + 1] }
    }
}
