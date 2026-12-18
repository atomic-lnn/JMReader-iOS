import SwiftUI
import UIKit

final class CoverMemoryCache {
    static let shared = CoverMemoryCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 220
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func insert(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func clear() {
        cache.removeAllObjects()
    }
}

final class PageMemoryCache {
    static let shared = PageMemoryCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 24
        cache.totalCostLimit = 120 * 1024 * 1024
    }

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func insert(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    func remove(for key: String) {
        cache.removeObject(forKey: key as NSString)
    }

    func clear() {
        cache.removeAllObjects()
    }
}

struct CoverImageView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme

    let albumId: String
    var localFileURL: URL? = nil

    @State private var image: UIImage?
    @State private var failed = false

    private var cacheKey: String {
        localFileURL?.path ?? "cover:\(albumId)"
    }

    var body: some View {
        // 用 GeometryReader 严格锁死容器尺寸，避免任意奇异比例的封面图撑爆网格列宽或错位
        GeometryReader { geo in
            ZStack {
                Rectangle()
                    .fill(AppTheme.card(scheme))

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                } else if failed {
                    VStack(spacing: 4) {
                        Image(systemName: "photo")
                            .font(.title3)
                            .foregroundColor(AppTheme.textDim(scheme))
                        Text("无封面")
                            .font(.caption2)
                            .foregroundColor(AppTheme.textDim(scheme))
                    }
                } else {
                    ProgressView()
                        .tint(AppTheme.textDim(scheme))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: cacheKey) {
            if let hit = CoverMemoryCache.shared.image(for: cacheKey) {
                self.image = hit
                return
            }
            self.image = nil
            self.failed = false

            if let localURL = localFileURL {
                let loaded = await ImageDecoder.cover.decode {
                    guard let data = try? Data(contentsOf: localURL), !Task.isCancelled else { return nil }
                    return ImageSizingHelper.decode(data, maxPixelDimension: 480)
                }
                guard !Task.isCancelled else { return }
                if let loaded {
                    CoverMemoryCache.shared.insert(loaded, for: cacheKey)
                    self.image = loaded
                } else {
                    self.failed = true
                }
                return
            }

            do {
                for retry in [false, true] {
                    let data = try await store.api.fetchCoverData(albumId: albumId, forceRefresh: retry)
                    try Task.checkCancellation()
                    let ui = await ImageDecoder.cover.decode {
                        ImageSizingHelper.decode(data, maxPixelDimension: 480)
                    }
                    try Task.checkCancellation()
                    if let ui {
                        CoverMemoryCache.shared.insert(ui, for: cacheKey)
                        self.image = ui
                        return
                    }
                }
                self.failed = true
            } catch {
                if !Task.isCancelled {
                    self.failed = true
                }
            }
        }
    }
}
