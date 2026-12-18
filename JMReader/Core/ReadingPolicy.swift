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

    struct Viewport: Equatable {
        private(set) var pages = Set<Int>()
        private var firstBelowLine: Int?

        var focus: Int? { firstBelowLine ?? pages.max() }

        mutating func include(page: Int, frame: CGRect, height: CGFloat) {
            guard height > 0, frame.maxY > 0, frame.minY < height else { return }
            pages.insert(page)
            if frame.maxY > height * 0.35 {
                firstBelowLine = min(page, firstBelowLine ?? page)
            }
        }

        mutating func merge(_ other: Viewport) {
            pages.formUnion(other.pages)
            if let candidate = other.firstBelowLine {
                firstBelowLine = min(candidate, firstBelowLine ?? candidate)
            }
        }
    }

    static func scrollHeight(width: CGFloat, size: CGSize?) -> CGFloat {
        guard let size, size.width > 0, size.height > 0 else { return max(120, width * 1.42) }
        return max(40, width * (size.height / size.width))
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
