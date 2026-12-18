import ImageIO
import SwiftUI
import UIKit

actor ImageDecoder {
    static let visiblePage = ImageDecoder()
    static let prefetch = ImageDecoder()
    static let cover = ImageDecoder()

    func decode(_ work: @Sendable () -> UIImage?) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool(invoking: work)
    }
}

enum ImageSizingHelper {
    /// 使用 ImageIO 高效解码并按最大边长约束（防止超长条漫突破 GPU 纹理上限导致黑屏，封面也可省内存）
    static func decode(_ data: Data, maxPixelDimension: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else {
            return UIImage(data: data)
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? .infinity
            let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? .infinity
            if max(w, h) <= Double(maxPixelDimension) {
                let imageOpts: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
                if let cg = CGImageSourceCreateImageAtIndex(source, 0, imageOpts as CFDictionary) {
                    return UIImage(cgImage: cg)
                }
                return UIImage(data: data)
            }
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        return UIImage(data: data)
    }

    /// 判断图片是否为跨页宽图（横图）
    static func isWideSpread(_ image: UIImage) -> Bool {
        guard image.size.height > 0 else { return false }
        return (image.size.width / image.size.height) > 1.15
    }

    /// 判断图片是否为服务器按高度硬切产生的超扁边角碎片（高宽比 < 0.45，即宽高比 > 2.22）
    static func isThinSlice(_ image: UIImage) -> Bool {
        guard image.size.width > 0, image.size.height > 0 else { return false }
        return (image.size.height / image.size.width) < 0.45
    }

    /// 将主图与其紧邻的服务器硬切边角碎片垂直无缝拼接为一张完整长图
    static func stitchVertically(_ images: [UIImage]) -> UIImage {
        guard let first = images.first, images.count > 1, first.size.width > 0 else {
            return images.first ?? UIImage()
        }
        let targetW = first.size.width
        var scaledHeights: [CGFloat] = []
        var totalH: CGFloat = 0
        for img in images {
            guard img.size.width > 0, img.size.height > 0 else {
                scaledHeights.append(0)
                continue
            }
            let h = img.size.height * (targetW / img.size.width)
            scaledHeights.append(h)
            totalH += h
        }
        guard totalH > 0 else { return first }

        let maxEdge: CGFloat = 4096
        let ratio = min(1.0, maxEdge / max(targetW, totalH))
        let drawW = floor(targetW * ratio)
        let drawH = floor(totalH * ratio)
        guard drawW > 0, drawH > 0 else { return first }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: drawW, height: drawH), format: format)
        return renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: drawW, height: drawH))
            var y: CGFloat = 0
            for (idx, img) in images.enumerated() {
                let h = scaledHeights[idx] * ratio
                guard h > 0 else { continue }
                img.draw(in: CGRect(x: 0, y: y, width: drawW, height: h))
                y += h
            }
        }
    }

    /// 将两张单页图按日漫「左=下一页，右=当前页」等高拼接，用于双页模式原生双指缩放
    static func composeSpread(left: UIImage?, right: UIImage) -> UIImage {
        guard let left else { return right }
        let targetH = max(left.size.height, right.size.height)
        guard targetH > 0 else { return right }

        let leftW = left.size.width * (targetH / max(1, left.size.height))
        let rightW = right.size.width * (targetH / max(1, right.size.height))
        let gap: CGFloat = max(2, targetH * 0.002)
        let totalSize = CGSize(width: leftW + gap + rightW, height: targetH)

        // 限制合成图最大边在 GPU 安全范围内
        let maxEdge: CGFloat = 4096
        let ratio = min(1.0, maxEdge / max(totalSize.width, totalSize.height))
        let drawSize = CGSize(width: floor(totalSize.width * ratio), height: floor(totalSize.height * ratio))
        guard drawSize.width > 0, drawSize.height > 0 else { return right }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: drawSize, format: format)
        return renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: drawSize))
            left.draw(in: CGRect(x: 0, y: 0, width: leftW * ratio, height: drawSize.height))
            right.draw(in: CGRect(x: (leftW + gap) * ratio, y: 0, width: rightW * ratio, height: drawSize.height))
        }
    }
}

/// 原生 UIScrollView 漫画页容器：
/// - 支持四种缩放适配（适应宽度 / 完整适应 / 适应高度 / 铺满裁剪）
/// - 支持画面宽度占比（横屏 / iPad 可收窄居中）
/// - 支持原生双指缩放（1x~4x）、定点双击放大、放大后流畅拖拽、旋转屏幕自动重排
struct ZoomablePageView: UIViewRepresentable {
    let image: UIImage
    let scaleMode: ImageScaleMode
    let widthPercent: Int
    let onSingleTap: () -> Void
    var onZoomChanged: ((Bool) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap)
    }

    func makeUIView(context: Context) -> ZoomScrollContainer {
        let view = ZoomScrollContainer()
        view.delegate = context.coordinator
        view.onSingleTap = onSingleTap
        view.onZoomChanged = onZoomChanged
        view.configure(image: image, scaleMode: scaleMode, widthPercent: widthPercent)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ZoomScrollContainer, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateUIView(_ uiView: ZoomScrollContainer, context: Context) {
        context.coordinator.onSingleTap = onSingleTap
        uiView.onSingleTap = onSingleTap
        uiView.onZoomChanged = onZoomChanged
        uiView.configure(image: image, scaleMode: scaleMode, widthPercent: widthPercent)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onSingleTap: () -> Void

        init(onSingleTap: @escaping () -> Void) {
            self.onSingleTap = onSingleTap
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? ZoomScrollContainer)?.imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            guard let container = scrollView as? ZoomScrollContainer else { return }
            container.centerContent()
            container.reportZoomState()
        }
    }
}

final class ZoomScrollContainer: UIScrollView {
    let imageView = UIImageView()
    var onSingleTap: (() -> Void)?
    var onZoomChanged: ((Bool) -> Void)?

    private var currentImage: UIImage?
    private var currentScaleMode: ImageScaleMode = .fitWidth
    private var currentWidthPercent: Int = 100
    private var lastLayoutSize: CGSize = .zero
    private var lastReportedZoomed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        alwaysBounceVertical = false
        alwaysBounceHorizontal = false
        bouncesZoom = true
        decelerationRate = .fast
        minimumZoomScale = 1.0
        maximumZoomScale = 4.0
        contentInsetAdjustmentBehavior = .never

        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .black
        addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(singleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(image: UIImage, scaleMode: ImageScaleMode, widthPercent: Int) {
        let imageChanged = currentImage !== image
        let modeChanged = currentScaleMode != scaleMode || currentWidthPercent != widthPercent
        currentImage = image
        currentScaleMode = scaleMode
        currentWidthPercent = min(100, max(60, widthPercent))
        if imageChanged {
            imageView.image = image
        }
        if imageChanged || modeChanged {
            layoutFittedImage(resetZoom: true)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastLayoutSize && bounds.width > 0 && bounds.height > 0 {
            lastLayoutSize = bounds.size
            layoutFittedImage(resetZoom: true)
        } else {
            centerContent()
        }
    }

    private func layoutFittedImage(resetZoom: Bool) {
        guard let img = currentImage,
              bounds.width > 0,
              bounds.height > 0,
              img.size.width > 0,
              img.size.height > 0 else { return }

        if resetZoom {
            if zoomScale != 1.0 {
                setZoomScale(1.0, animated: false)
            }
            imageView.transform = .identity
        }

        let vw = bounds.width
        let vh = bounds.height
        let effectiveWidth = vw * CGFloat(currentWidthPercent) / 100.0
        let iw = img.size.width
        let ih = img.size.height

        let fittedSize: CGSize
        switch currentScaleMode {
        case .fitWidth:
            let scale = effectiveWidth / iw
            fittedSize = CGSize(width: effectiveWidth, height: ih * scale)
        case .fitScreen:
            let scale = min(effectiveWidth / iw, vh / ih)
            fittedSize = CGSize(width: iw * scale, height: ih * scale)
        case .fitHeight:
            let scale = vh / ih
            fittedSize = CGSize(width: iw * scale, height: vh)
        case .fillScreen:
            let scale = max(vw / iw, vh / ih)
            fittedSize = CGSize(width: iw * scale, height: ih * scale)
        }

        contentInset = .zero
        imageView.bounds = CGRect(origin: .zero, size: fittedSize)
        imageView.frame = CGRect(origin: .zero, size: fittedSize)
        contentSize = fittedSize
        centerContent()

        // 适应宽度/适应高度时，如果内容比屏幕高或宽，滚回自然起始位置（顶部 / 居中）
        if resetZoom {
            let offsetX = max(0, (fittedSize.width - vw) / 2.0)
            let offsetY: CGFloat = (currentScaleMode == .fillScreen)
                ? max(0, (fittedSize.height - vh) / 2.0)
                : 0
            setContentOffset(CGPoint(x: offsetX, y: offsetY), animated: false)
        }
        reportZoomState()
    }

    func reportZoomState() {
        let zoomed = zoomScale > 1.03
        if zoomed != lastReportedZoomed {
            lastReportedZoomed = zoomed
            onZoomChanged?(zoomed)
        }
    }

    func centerContent() {
        let vw = bounds.width
        let vh = bounds.height
        guard vw > 0, vh > 0 else { return }
        var frame = imageView.frame
        frame.origin.x = frame.size.width < vw ? (vw - frame.size.width) * 0.5 : 0
        frame.origin.y = frame.size.height < vh ? (vh - frame.size.height) * 0.5 : 0
        if imageView.frame.origin != frame.origin {
            imageView.frame = frame
        }
    }

    @objc private func handleSingleTap() {
        onSingleTap?()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if zoomScale > 1.05 {
            setZoomScale(1.0, animated: true)
            return
        }
        let targetScale: CGFloat = 2.2
        let point = gesture.location(in: imageView)
        let w = bounds.width / targetScale
        let h = bounds.height / targetScale
        let zoomRect = CGRect(x: point.x - w / 2.0, y: point.y - h / 2.0, width: w, height: h)
        zoom(to: zoomRect, animated: true)
    }
}
