import CoreGraphics
import Foundation
import ImageIO
import UIKit

enum ImageDescrambler {
    static let scramble220980 = 220980
    static let scramble268850 = 268850
    static let scramble421926 = 421926

    /// 对应 jmcomic.JmImageTool.get_num：计算单张图片的垂直切分块数
    static func sliceCount(scrambleId: Int, photoId: Int, filenameWithoutExt: String) -> Int {
        if photoId < scrambleId {
            return 0
        }
        if photoId < scramble268850 {
            return 10
        }
        let modulo = photoId < scramble421926 ? 10 : 8
        let hash = JMCrypto.md5Hex("\(photoId)\(filenameWithoutExt)")
        guard let lastScalar = hash.unicodeScalars.last else {
            return 10
        }
        let code = Int(lastScalar.value)
        return (code % modulo) * 2 + 2
    }

    static func needsDescramble(photoId: String, scrambleId: Int, filename: String) -> Bool {
        if filename.lowercased().hasSuffix(".gif") {
            return false
        }
        let aid = Int(photoId) ?? 0
        let stem: String
        if let dot = filename.lastIndex(of: ".") {
            stem = String(filename[..<dot])
        } else {
            stem = filename
        }
        return sliceCount(scrambleId: scrambleId, photoId: aid, filenameWithoutExt: stem) > 0
    }

    /// 还原打散的漫画页图并直接返回解码后的 UIImage，避免 JPEG 重编码与二次解码。
    static func descrambleImage(
        imageData: Data,
        photoId: String,
        scrambleId: Int,
        filename: String,
        maxPixelDimension: CGFloat? = nil
    ) -> UIImage? {
        let lower = filename.lowercased()
        if lower.hasSuffix(".gif") {
            return UIImage(data: imageData)
        }
        let num = lower.hasSuffix(".gif")
            ? 0
            : sliceCount(scrambleId: scrambleId, photoId: Int(photoId) ?? 0, filenameWithoutExt: stem(of: filename))

        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(imageData as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: imageData)
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelW = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let pixelH = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let maxEdge = max(pixelW, pixelH)

        let cgImage: CGImage?
        if let maxPixelDimension, maxEdge > Double(maxPixelDimension) {
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension,
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
        } else {
            let imageOptions: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, imageOptions as CFDictionary)
        }

        guard let cgImage else {
            return num > 0 ? nil : UIImage(data: imageData)
        }
        guard num > 0 else {
            return UIImage(cgImage: cgImage)
        }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > num else {
            return num > 0 ? nil : UIImage(cgImage: cgImage)
        }

        let bands = ReadingPolicy.bands(original: pixelH > 0 ? Int(pixelH) : height, scaled: height, count: num)
        guard bands.count == num else { return nil }

        let hasAlpha: Bool
        switch cgImage.alphaInfo {
        case .premultipliedFirst, .premultipliedLast, .first, .last, .alphaOnly:
            hasAlpha = true
        default:
            hasAlpha = false
        }
        let alphaInfo: CGImageAlphaInfo = hasAlpha ? .premultipliedLast : .noneSkipLast
        let bitmapInfo = alphaInfo.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.interpolationQuality = .none
        context.setShouldAntialias(false)

        var destination = height
        for band in bands {
            destination -= band.count
            let sourceRect = CGRect(x: 0, y: band.lowerBound, width: width, height: band.count)
            guard let slice = cgImage.cropping(to: sourceRect) else { return nil }
            context.draw(slice, in: CGRect(x: 0, y: destination, width: width, height: band.count))
        }

        guard let output = context.makeImage() else {
            return nil
        }
        return UIImage(cgImage: output)
    }

    /// 还原打散的漫画页图并输出 JPEG 字节（用于离线下载与导出）。
    static func descramble(
        imageData: Data,
        photoId: String,
        scrambleId: Int,
        filename: String
    ) -> Data {
        guard needsDescramble(photoId: photoId, scrambleId: scrambleId, filename: filename) else {
            return imageData
        }
        return descrambleImage(
            imageData: imageData,
            photoId: photoId,
            scrambleId: scrambleId,
            filename: filename
        )?.jpegData(compressionQuality: 0.92) ?? imageData
    }

    private static func stem(of filename: String) -> String {
        if let dot = filename.lastIndex(of: ".") {
            return String(filename[..<dot])
        }
        return filename
    }
}
