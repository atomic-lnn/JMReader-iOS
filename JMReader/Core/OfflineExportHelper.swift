import Foundation
import ImageIO
import UIKit

enum OfflineExportHelper {
    /// 校验本地图片文件是否存在且可被 ImageIO 正常识别像素尺寸
    static func isValidImageFile(at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 32 else {
            return false
        }
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, opts as CFDictionary),
              ImageValidation.isComplete(src) else { return false }
        return true
    }

    /// 将离线漫画各章图片合成为单个 PDF（零第三方依赖）
    static func exportPDF(album: DownloadedAlbum, downloadsRoot: URL) async throws -> URL {
        let albumDir = downloadsRoot.appendingPathComponent(album.id, isDirectory: true)
        var imageURLs: [URL] = []
        for ch in album.chapters.sorted(by: { $0.index < $1.index }) {
            for rel in ch.files {
                let url = albumDir.appendingPathComponent(rel)
                guard isValidImageFile(at: url) else {
                    throw JMAPIError.missingData("存在缺页，请先检查完整性并补下坏页")
                }
                imageURLs.append(url)
            }
        }
        guard !imageURLs.isEmpty else {
            throw JMAPIError.missingData("离线目录中没有可导出的有效图片")
        }

        let invalidChars = CharacterSet(charactersIn: "/\\:?*\"<>|")
        let cleanTitle = album.title
            .components(separatedBy: invalidChars)
            .joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = cleanTitle.isEmpty ? "JM\(album.id)" : String(cleanTitle.prefix(36))
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("JM\(album.id)_\(prefix).pdf")

        try await Task.detached(priority: .userInitiated) { [imageURLs] in
            try? FileManager.default.removeItem(at: outURL)
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 800, height: 1130))
            var completed = false
            var decodeFailed = false
            defer {
                if !completed { try? FileManager.default.removeItem(at: outURL) }
            }
            try renderer.writePDF(to: outURL) { ctx in
                for url in imageURLs {
                    let rendered = autoreleasepool { () -> Bool in
                        guard let data = try? Data(contentsOf: url),
                              let img = ImageSizingHelper.decode(data, maxPixelDimension: 2400),
                              img.size.width > 0,
                              img.size.height > 0 else { return false }
                        let pageW: CGFloat = min(1200, max(400, img.size.width))
                        let pageH: CGFloat = pageW * (img.size.height / img.size.width)
                        let rect = CGRect(x: 0, y: 0, width: pageW, height: pageH)
                        ctx.beginPage(withBounds: rect, pageInfo: [:])
                        img.draw(in: rect)
                        return true
                    }
                    guard rendered else {
                        decodeFailed = true
                        return
                    }
                }
            }
            if decodeFailed {
                throw JMAPIError.missingData("页面解码失败，请先修复离线文件")
            }
            completed = true
        }.value

        return outURL
    }
}
