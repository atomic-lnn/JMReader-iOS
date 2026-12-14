import CoreGraphics
import Foundation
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

    /// 还原打散的漫画页图。GIF 或无需还原的图直接返回原始字节。
    static func descramble(
        imageData: Data,
        photoId: String,
        scrambleId: Int,
        filename: String
    ) -> Data {
        let lower = filename.lowercased()
        if lower.hasSuffix(".gif") {
            return imageData
        }
        let aid = Int(photoId) ?? 0
        let stem: String
        if let dot = filename.lastIndex(of: ".") {
            stem = String(filename[..<dot])
        } else {
            stem = filename
        }

        let num = sliceCount(scrambleId: scrambleId, photoId: aid, filenameWithoutExt: stem)
        guard num > 0 else {
            return imageData
        }

        guard let sourceImage = UIImage(data: imageData),
              let cgImage = sourceImage.cgImage else {
            return imageData
        }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > num else {
            return imageData
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: width, height: height),
            format: format
        )

        let over = height % num
        let baseMove = height / num

        let decoded = renderer.image { _ in
            for i in 0..<num {
                var move = baseMove
                let ySrc = height - (baseMove * (i + 1)) - over
                var yDst = baseMove * i
                if i == 0 {
                    move += over
                } else {
                    yDst += over
                }

                let cropRect = CGRect(x: 0, y: ySrc, width: width, height: move)
                if let slice = cgImage.cropping(to: cropRect) {
                    let drawRect = CGRect(x: 0, y: yDst, width: width, height: move)
                    UIImage(cgImage: slice).draw(in: drawRect)
                }
            }
        }

        return decoded.jpegData(compressionQuality: 0.92) ?? imageData
    }
}
