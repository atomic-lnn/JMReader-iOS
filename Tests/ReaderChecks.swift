import Foundation
import CoreGraphics
import ImageIO

/// 使用 macOS 自带框架直接测试应用中的纯逻辑，避免依赖模拟器和外部网络。
@main
struct ReaderChecks {
    static func main() throws {
        let decoder = JSONDecoder()
        let old = try decoder.decode(DownloadedChapter.self, from: Data("""
        {"id":"2","index":1,"title":"Test","files":["001_2/0001.jpg","001_2/0003.jpg"]}
        """.utf8))
        let normalized = old.normalized()
        precondition(normalized.files == ["001_2/0001.jpg", "001_2/0002.jpg", "001_2/0003.jpg"])
        let verified = normalized.normalized(remoteCount: 4)
        precondition(verified.files.last == "001_2/0004.jpg" && verified.expectedCount == 4)
        precondition(verified.normalized() == verified)
        var state = try decoder.decode(PersistedState.self, from: Data("{}".utf8))
        precondition(state.pendingDownloads.isEmpty && state.bookDisplay.isEmpty)
        state.pendingDownloads["job"] = DownloadPlan(id: "book", title: "Book",
            chapters: [ChapterItem(id: "2", title: "Test", index: 1)])
        state.bookDisplay["book"] = BookDisplay(mode: .single, scale: .fitWidth, spacing: .seamless, width: 85)
        let restored = try decoder.decode(PersistedState.self, from: JSONEncoder().encode(state))
        precondition(restored.pendingDownloads["job"]?.chapters.first?.id == "2")
        precondition(restored.bookDisplay["book"]?.width == 85)

        for preload in 1...8 {
            let window = ReadingPolicy.window(center: 12, total: 24, preload: preload, double: false, limited: false)
            precondition(window.first == 12 && window.max() == 12 + preload)
            precondition(Set(window).count == window.count && window.min() == 10)
        }
        precondition(ReadingPolicy.window(center: 1, total: 50, preload: 8, double: false, limited: true) == [1, 2, 3])
        precondition(ReadingPolicy.window(center: 3, total: 3, preload: 8, double: true, limited: false) == [3, 2, 1])
        func viewport(at boundary: CGFloat) -> ReadingPolicy.Viewport {
            var top = ReadingPolicy.Viewport()
            var bottom = ReadingPolicy.Viewport()
            top.include(page: 4, frame: CGRect(x: 0, y: boundary - 500, width: 320, height: 500), height: 600)
            bottom.include(page: 5, frame: CGRect(x: 0, y: boundary, width: 320, height: 600), height: 600)
            bottom.merge(top)
            return bottom
        }
        let visible = viewport(at: 100)
        precondition(visible.focus == 5 && visible.pages == [4, 5])
        precondition(viewport(at: 101) == visible)
        precondition(viewport(at: 210).focus == 5 && viewport(at: 211).focus == 4)
        precondition(viewport(at: 0).pages == [5] && viewport(at: 600).pages == [4])
        var end = ReadingPolicy.Viewport()
        precondition(end.focus == nil)
        end.include(page: 8, frame: CGRect(x: 0, y: -100, width: 320, height: 150), height: 600)
        precondition(end.focus == 8)
        precondition(ReadingPolicy.scrollHeight(width: 320, size: CGSize(width: 640, height: 96)) == 48)
        precondition(ReadingPolicy.scrollHeight(width: 320, size: CGSize(width: 640, height: 32)) == 40)
        precondition(ReadingPolicy.scrollHeight(width: 320, size: .zero) == ReadingPolicy.scrollHeight(width: 320, size: nil))
        let bands = ReadingPolicy.bands(original: 5600, scaled: 4096, count: 14)
        precondition(bands.first?.lowerBound == 3803)
        precondition(bands.reversed().flatMap { Array($0) } == Array(0..<4096))
        precondition(ReadingPolicy.bands(original: 13, scaled: 13, count: 3) == [8..<13, 4..<8, 0..<4])
        precondition(JMComicCategory.allCases.count == 9 && SearchOrder.allCases.count == 9)
        precondition(SearchScope.allCases.count == 5 && SearchTimeRange.allCases.count == 4)

        // JMCrypto 协议工具与脏 JSON 容错校验
        precondition(JMCrypto.isVersion("2.1.16", newerThan: "2.1.15"))
        precondition(JMCrypto.isVersion("2.2.0", newerThan: "2.1.15"))
        precondition(!JMCrypto.isVersion("2.1.15", newerThan: "2.1.15"))
        precondition(!JMCrypto.isVersion("2.1.14", newerThan: "2.1.15"))
        let (_, tp) = JMCrypto.tokenAndParam(timestamp: 1700000000, appVersion: "2.1.18")
        precondition(tp == "1700000000,2.1.18")
        let dirtyJSON = Data("Warning: PHP Notice\n{\"code\":200,\"data\":\"abc\"}  \n".utf8)
        let parsed = JMCrypto.extractJSONObject(from: dirtyJSON)
        precondition((parsed?["code"] as? Int) == 200 && (parsed?["data"] as? String) == "abc")
        precondition(JMCrypto.extractJSONObject(from: Data("<html>WAF</html>".utf8)) == nil)
        state.cachedImageDomains = ["cdn-msp.jmdanjonproxy.vip"]
        let restoredWithImg = try decoder.decode(PersistedState.self, from: JSONEncoder().encode(state))
        precondition(restoredWithImg.cachedImageDomains == ["cdn-msp.jmdanjonproxy.vip"])

        precondition(!ImageValidation.isImage(Data(repeating: 65, count: 4096)))
        let context = CGContext(data: nil, width: 12, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let png = NSMutableData()
        let destination = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        precondition(ImageValidation.isImage(png as Data))
        print("Reader checks passed")
    }
}
