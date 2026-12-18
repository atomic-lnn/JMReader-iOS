import Foundation

/// 原生 iOS ICU 简繁互转工具（零依赖），用于线上双轨搜索与本地模糊筛选
enum ChineseTextHelper {
    private static let hansToHant = StringTransform(rawValue: "Hans-Hant")
    private static let hantToHans = StringTransform(rawValue: "Hant-Hans")

    static func toTraditional(_ text: String) -> String {
        text.applyingTransform(hansToHant, reverse: false) ?? text
    }

    static func toSimplified(_ text: String) -> String {
        text.applyingTransform(hantToHans, reverse: false) ?? text
    }

    /// 返回去重后的搜索变体列表：[原词, 繁体, 简体]（若无简繁差异则仅返回原词）
    static func searchVariants(for keyword: String) -> [String] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var result: [String] = [trimmed]
        let trad = toTraditional(trimmed)
        if !trad.isEmpty && !result.contains(trad) {
            result.append(trad)
        }
        let simp = toSimplified(trimmed)
        if !simp.isEmpty && !result.contains(simp) {
            result.append(simp)
        }
        return result
    }

    /// 本地不区分大小写、不区分简繁体的包含匹配
    static func matches(_ haystack: String, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        let normQ = toSimplified(q).lowercased()
        let normH = toSimplified(haystack).lowercased()
        return normH.contains(normQ)
    }
}

enum DiscoverSectionTab: String, CaseIterable, Identifiable {
    case promote = "promote"
    case latest = "latest"
    case ranking = "ranking"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .promote: return "推荐"
        case .latest: return "最新"
        case .ranking: return "热门榜"
        }
    }
}

struct PromoteSection: Identifiable, Hashable {
    let id: String
    let title: String
    let type: String
    let slug: String
    let items: [AlbumSummary]
}

enum RankingKind: String, CaseIterable, Identifiable, Codable {
    case week = "week"
    case month = "month"
    case day = "day"
    case likes = "likes"
    case views = "views"
    case pictures = "pictures"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: return "本周热门"
        case .month: return "本月热门"
        case .day: return "今日热门"
        case .likes: return "最多爱心"
        case .views: return "总排行"
        case .pictures: return "最多图片"
        }
    }

    var apiOrder: String {
        switch self {
        case .week: return "mv_w"
        case .month: return "mv_m"
        case .day: return "mv_t"
        case .likes: return "tf"
        case .views: return "mv"
        case .pictures: return "mp"
        }
    }
}

enum JMComicCategory: String, CaseIterable, Identifiable, Codable {
    case all = "0"
    case doujin = "doujin"
    case single = "single"
    case short = "short"
    case hanman = "hanman"
    case meiman = "meiman"
    case threeD = "3D"
    case cosplay = "another_cosplay"
    case another = "another"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .doujin: return "同人"
        case .single: return "单本"
        case .short: return "短篇"
        case .hanman: return "韩漫"
        case .meiman: return "美漫"
        case .threeD: return "3D"
        case .cosplay: return "Cosplay"
        case .another: return "其他"
        }
    }
}

enum SearchOrder: String, CaseIterable, Identifiable, Codable {
    case latest = "mr"
    case likes = "tf"
    case views = "mv"
    case week = "mv_w"
    case month = "mv_m"
    case pictures = "mp"
    case rating = "tr"
    case comments = "md"
    case favoriteFirst = "fav"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .latest: return "最新"
        case .likes: return "最多爱心"
        case .views: return "最多浏览"
        case .week: return "本周热门"
        case .month: return "本月热门"
        case .pictures: return "最多图片"
        case .rating: return "评分最高"
        case .comments: return "最多评论"
        case .favoriteFirst: return "本地收藏优先"
        }
    }

    var serverOrder: String {
        self == .favoriteFirst ? SearchOrder.likes.rawValue : rawValue
    }
}

enum SearchScope: String, CaseIterable, Identifiable, Codable {
    case all = "0"
    case author = "2"
    case tag = "3"
    case work = "1"
    case actor = "4"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "综合"
        case .author: return "作者"
        case .tag: return "标签"
        case .work: return "作品"
        case .actor: return "人物"
        }
    }
}

enum TagFilterMode: String, CaseIterable, Identifiable, Codable {
    case and = "and"
    case or = "or"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .and: return "同时具备"
        case .or: return "任一即可"
        }
    }
}

struct TagBlock: Identifiable, Hashable {
    var id: String { title }
    let title: String
    let tags: [String]
}

enum SearchTimeRange: String, CaseIterable, Identifiable, Codable {
    case all = "a"
    case today = "t"
    case week = "w"
    case month = "m"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部时间"
        case .today: return "今日"
        case .week: return "本周"
        case .month: return "本月"
        }
    }
}

struct SearchRequest: Identifiable, Hashable {
    let id = UUID()
    let keyword: String
    let scope: SearchScope
}

enum ReaderMode: String, CaseIterable, Identifiable, Codable {
    case scroll = "scroll"
    case single = "single"
    case double = "double"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scroll: return "连续滚动"
        case .single: return "单页"
        case .double: return "双页(右→左)"
        }
    }
}

enum ImageScaleMode: String, CaseIterable, Identifiable, Codable {
    case fitWidth = "fitWidth"
    case fitScreen = "fitScreen"
    case fitHeight = "fitHeight"
    case fillScreen = "fillScreen"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fitWidth: return "适应宽度"
        case .fitScreen: return "完整适应"
        case .fitHeight: return "适应高度"
        case .fillScreen: return "铺满裁剪"
        }
    }
}

enum PageSpacingMode: String, CaseIterable, Identifiable, Codable {
    case seamless = "seamless"
    case compact = "compact"
    case relaxed = "relaxed"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .seamless: return "无缝拼接"
        case .compact: return "紧凑"
        case .relaxed: return "宽松"
        }
    }

    var points: CGFloat {
        switch self {
        case .seamless: return 0
        case .compact: return 4
        case .relaxed: return 12
        }
    }
}

enum ThemePreference: String, CaseIterable, Identifiable, Codable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

struct AlbumSummary: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    var author: String = ""
    var isFavorite: Bool = false
}

struct RankingResponse {
    let items: [AlbumSummary]
    let total: Int
    let page: Int
    let kind: RankingKind
    let fallbackToWeek: Bool
}

struct SearchResponse {
    let items: [AlbumSummary]
    let total: Int
    let page: Int
    let keyword: String
    let order: SearchOrder
    var effectiveScope: SearchScope? = nil
    var hasMore: Bool = false
    var notice: String? = nil
    var isApproximate: Bool = false
}

struct ChapterItem: Identifiable, Hashable, Codable {
    let id: String
    let title: String
    let index: Int
}

struct AlbumDetail: Identifiable, Hashable {
    let id: String
    let title: String
    let authors: [String]
    let tags: [String]
    let description: String
    let pageCount: Int
    let views: String
    let likes: String
    let chapters: [ChapterItem]
    var works: [String] = []
    var actors: [String] = []
    var relatedAlbums: [AlbumSummary] = []
    var commentCount: Int = 0
    var isFavorite: Bool = false
    var isLiked: Bool = false
}

struct JMServerSetting: Equatable {
    let appVersion: String
    let imageHosts: [String]
    let scrambleId: Int?
}

struct JMForumComment: Identifiable, Hashable {
    let id: String
    let username: String
    let nickname: String
    let avatar: String
    let content: String
    let addtime: String
    let likes: Int
}

struct JMForumPage {
    let items: [JMForumComment]
    let total: Int
    let page: Int
}

struct PhotoDetail: Hashable {
    let id: String
    let title: String
    let imageNames: [String]
    let scrambleId: Int
    let imageDomain: String
}

struct ReadingProgress: Identifiable, Codable, Hashable {
    let id: String
    var title: String
    var chapterIndex: Int       // 1-based
    var chapterId: String
    var chapterTitle: String
    var chapterTotal: Int
    var page: Int               // 1-based
    var count: Int
    var updated: Double
    var isLocal: Bool = false
}

struct FavoriteItem: Identifiable, Codable, Hashable {
    let id: String
    var title: String
    var authors: [String]
    var added: Double
}

struct FavoriteAuthorItem: Identifiable, Codable, Hashable {
    var id: String { name }
    let name: String
    var sampleAlbumId: String
    var added: Double

    init(name: String, sampleAlbumId: String = "", added: Double) {
        self.name = name
        self.sampleAlbumId = sampleAlbumId
        self.added = added
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        sampleAlbumId = try c.decodeIfPresent(String.self, forKey: .sampleAlbumId) ?? ""
        added = try c.decodeIfPresent(Double.self, forKey: .added) ?? 0
    }
}

struct DownloadedChapter: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let index: Int
    let files: [String]         // 每一页的预期路径，缺页也保留原位置
    var expectedCount: Int? = nil // 旧版曾压缩缺页，需要联网核对末页

    static func paths(folder: String, count: Int) -> [String] {
        (0..<count).map { folder + "/" + String(format: "%04d.jpg", $0 + 1) }
    }

    func normalized(remoteCount: Int? = nil) -> DownloadedChapter {
        if remoteCount == nil, expectedCount == files.count { return self }
        guard let first = files.first, let slash = first.lastIndex(of: "/") else { return self }
        let last = files.compactMap { Int(($0 as NSString).lastPathComponent.components(separatedBy: ".")[0]) }.max() ?? 0
        let count = max(files.count, last, remoteCount ?? expectedCount ?? 0)
        guard count > 0, count <= 100_000 else { return self }
        return DownloadedChapter(id: id, title: title, index: index,
            files: Self.paths(folder: String(first[..<slash]), count: count),
            expectedCount: remoteCount ?? expectedCount)
    }
}

struct DownloadedAlbum: Identifiable, Codable, Hashable {
    let id: String
    var title: String
    var chapters: [DownloadedChapter]
    var updatedAt: Double

    var totalImages: Int {
        chapters.reduce(0) { $0 + $1.files.count }
    }
}

struct DownloadPlan: Codable {
    let id: String
    let title: String
    let chapters: [ChapterItem]
}

struct DownloadTaskState: Identifiable {
    enum Status: String {
        case running
        case paused
        case done
        case failed
        case cancelled
    }

    let id: String
    let albumId: String
    var title: String
    var status: Status
    var chapterIndex: Int
    var chapterTotal: Int
    var donePages: Int
    var totalPages: Int
    var failedPages: Int
    var errorMessage: String
}

struct DomainProbeResult: Identifiable, Hashable {
    let domain: String
    let isImage: Bool
    let latencyMs: Int?
    let reachable: Bool
    var id: String { "\(isImage ? "img" : "api"):\(domain)" }
}

struct BookmarkItem: Identifiable, Codable, Hashable {
    let id: String
    let albumId: String
    let albumTitle: String
    let chapterId: String
    let chapterIndex: Int
    let chapterTitle: String
    let page: Int
    let createdAt: Double
}

struct JMUserProfile: Codable, Equatable {
    let uid: String
    let username: String
    let nickname: String
    let email: String
    let photo: String
    let level: Int
    let levelName: String
    let coin: Int
    let exp: String
    let nextLevelExp: Int
    let expPercent: Int
    let albumFavorites: Int
    let albumFavoritesMax: Int
    let loggedInAt: Double
    let isAVSOnly: Bool

    var displayName: String {
        let nick = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return nick.isEmpty ? username : nick
    }
}

struct JMFavoriteFolder: Identifiable, Hashable {
    let id: String      // "0" 表示全部收藏，其余为服务端 FID
    let name: String
}

struct JMFavoritePage {
    let items: [AlbumSummary]
    let folders: [JMFavoriteFolder]
    let total: Int
    let page: Int
}

enum JMFavoriteOrder: String, CaseIterable, Identifiable {
    case favoriteTime = "mr"
    case updateTime = "mp"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .favoriteTime: return "按收藏时间"
        case .updateTime: return "按更新时间"
        }
    }
}

struct JMDailyCheckinResult: Equatable {
    let alreadyCheckedIn: Bool
    let message: String
}

struct AppSettings: Codable, Equatable {
    var theme: ThemePreference = .light
    var readerMode: ReaderMode = .scroll
    var imageScaleMode: ImageScaleMode = .fitWidth
    var pageSpacing: PageSpacingMode = .seamless
    var readerWidthPercent: Int = 100
    var preloadPages: Int = 3
    var recordHistory: Bool = true
    var cacheLimitMB: Int = 1024
    var apiDomains: String = ""
    var imageDomains: String = ""
    var keepScreenAwake: Bool = true
    var dimImagesInDarkMode: Bool = false
    var autoRefreshDomains: Bool = true
    var enableAppLock: Bool = false
    var clipboardCodeDetect: Bool = true
    var autoStitchSlices: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        theme = try c.decodeIfPresent(ThemePreference.self, forKey: .theme) ?? .light
        readerMode = try c.decodeIfPresent(ReaderMode.self, forKey: .readerMode) ?? .scroll
        imageScaleMode = try c.decodeIfPresent(ImageScaleMode.self, forKey: .imageScaleMode) ?? .fitWidth
        pageSpacing = try c.decodeIfPresent(PageSpacingMode.self, forKey: .pageSpacing) ?? .seamless
        let rawWidth = try c.decodeIfPresent(Int.self, forKey: .readerWidthPercent) ?? 100
        readerWidthPercent = min(100, max(60, rawWidth))
        preloadPages = try c.decodeIfPresent(Int.self, forKey: .preloadPages) ?? 3
        recordHistory = try c.decodeIfPresent(Bool.self, forKey: .recordHistory) ?? true
        cacheLimitMB = try c.decodeIfPresent(Int.self, forKey: .cacheLimitMB) ?? 1024
        apiDomains = try c.decodeIfPresent(String.self, forKey: .apiDomains) ?? ""
        imageDomains = try c.decodeIfPresent(String.self, forKey: .imageDomains) ?? ""
        keepScreenAwake = try c.decodeIfPresent(Bool.self, forKey: .keepScreenAwake) ?? true
        dimImagesInDarkMode = try c.decodeIfPresent(Bool.self, forKey: .dimImagesInDarkMode) ?? false
        autoRefreshDomains = try c.decodeIfPresent(Bool.self, forKey: .autoRefreshDomains) ?? true
        enableAppLock = try c.decodeIfPresent(Bool.self, forKey: .enableAppLock) ?? false
        clipboardCodeDetect = try c.decodeIfPresent(Bool.self, forKey: .clipboardCodeDetect) ?? true
        autoStitchSlices = try c.decodeIfPresent(Bool.self, forKey: .autoStitchSlices) ?? true
    }
}

struct BookDisplay: Codable {
    let mode: ReaderMode
    let scale: ImageScaleMode
    let spacing: PageSpacingMode
    let width: Int
}

struct PersistedState: Codable {
    var bookDisplay: [String: BookDisplay] = [:]
    var settings: AppSettings = AppSettings()
    var favorites: [String: FavoriteItem] = [:]
    var favoriteAuthors: [String: FavoriteAuthorItem] = [:]
    var history: [String: ReadingProgress] = [:]
    var searches: [String] = []
    var downloads: [String: DownloadedAlbum] = [:]
    var pendingDownloads: [String: DownloadPlan] = [:]
    var bookmarks: [BookmarkItem] = []
    var cachedAPIDomains: [String] = []
    var cachedImageDomains: [String] = []
    var domainsUpdatedAt: Double = 0
    var userProfile: JMUserProfile? = nil

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bookDisplay = try c.decodeIfPresent([String: BookDisplay].self, forKey: .bookDisplay) ?? [:]
        pendingDownloads = try c.decodeIfPresent([String: DownloadPlan].self, forKey: .pendingDownloads) ?? [:]
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        favorites = try c.decodeIfPresent([String: FavoriteItem].self, forKey: .favorites) ?? [:]
        favoriteAuthors = try c.decodeIfPresent([String: FavoriteAuthorItem].self, forKey: .favoriteAuthors) ?? [:]
        history = try c.decodeIfPresent([String: ReadingProgress].self, forKey: .history) ?? [:]
        searches = try c.decodeIfPresent([String].self, forKey: .searches) ?? []
        downloads = try c.decodeIfPresent([String: DownloadedAlbum].self, forKey: .downloads) ?? [:]
        bookmarks = try c.decodeIfPresent([BookmarkItem].self, forKey: .bookmarks) ?? []
        cachedAPIDomains = try c.decodeIfPresent([String].self, forKey: .cachedAPIDomains) ?? []
        cachedImageDomains = try c.decodeIfPresent([String].self, forKey: .cachedImageDomains) ?? []
        domainsUpdatedAt = try c.decodeIfPresent(Double.self, forKey: .domainsUpdatedAt) ?? 0
        userProfile = try c.decodeIfPresent(JMUserProfile.self, forKey: .userProfile)
    }
}
