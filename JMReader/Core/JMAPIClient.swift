import Foundation

enum JMAPIError: LocalizedError {
    case invalidURL
    case badHTTPStatus(Int)
    case missingData(String)
    case allDomainsFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "无效的请求地址"
        case .badHTTPStatus(let code):
            return "接口返回 HTTP \(code)"
        case .missingData(let msg):
            return msg
        case .allDomainsFailed(let detail):
            return "全部接口域名均连接失败：\(detail)"
        }
    }
}

actor JMAPIClient {
    static let defaultAPIDomains = [
        "www.cdnutc.club",
        "www.cdnutc.cc",
        "www.cdngwc.net",
        "www.cdngwc.club",
        "www.cdnutc.me",
        "www.cdnhjk.net",
    ]

    static let defaultImageDomains = [
        "cdn-msp.jmdanjonproxy.vip",
        "cdn-msp2.jmdanjonproxy.vip",
        "cdn-msp.jmdanjonproxy.xyz",
        "cdn-msp.jmapiproxy3.cc",
        "cdn-msp.jmapiproxy1.cc",
        "cdn-msp.jmapiproxy2.cc",
    ]

    static let domainServerURLs = [
        "https://rup4a04-c01.tos-ap-southeast-1.bytepluses.com/newsvr-2025.txt",
        "https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt",
        "https://rup4a04-c03.tos-cn-beijing.bytepluses.com.cn/newsvr-2025.txt",
    ]

    private static let apiUserAgent =
        "Mozilla/5.0 (Linux; Android 9; V1938CT Build/PQ3A.190705.11211812; wv) " +
        "AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/91.0.4472.114 Safari/537.36"

    private struct CacheBox<Value> {
        let value: Value
        let expiresAt: Date
        var isValid: Bool { Date() < expiresAt }
    }

    private var settings: AppSettings
    private let session: URLSession
    private var dynamicAPIDomains: [String] = []
    private var preferredAPIDomain: String?
    private var preferredImageDomain: String?
    private var scrambleCache: [String: Int] = [:]
    private var photoCache: [String: PhotoDetail] = [:]
    private var albumCache: [String: CacheBox<AlbumDetail>] = [:]
    private var promoteCache: CacheBox<[PromoteSection]>?
    private var rankingCache: [String: CacheBox<RankingResponse>] = [:]
    private var hotTagsCache: CacheBox<[String]>?
    private var tagBlocksCache: CacheBox<[TagBlock]>?
    private var searchCache: [String: CacheBox<SearchResponse>] = [:]
    private var tagSearchCache: [String: CacheBox<[AlbumSummary]>] = [:]
    private var inFlightCovers: [String: Task<Data, Error>] = [:]
    private var inFlightPages: [String: Task<Data, Error>] = [:]
    private let coverCacheDir: URL
    private let pageCacheDir: URL

    init(settings: AppSettings, cacheRoot: URL) {
        self.settings = settings
        self.session = Self.makeSession()
        self.coverCacheDir = cacheRoot.appendingPathComponent("covers", isDirectory: true)
        self.pageCacheDir = cacheRoot.appendingPathComponent("pages", isDirectory: true)
        try? FileManager.default.createDirectory(at: coverCacheDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: pageCacheDir, withIntermediateDirectories: true)
    }

    func updateSettings(_ newSettings: AppSettings) {
        if newSettings.apiDomains != settings.apiDomains {
            self.preferredAPIDomain = nil
            self.promoteCache = nil
            self.rankingCache.removeAll()
            self.hotTagsCache = nil
            self.tagBlocksCache = nil
            self.searchCache.removeAll()
            self.tagSearchCache.removeAll()
        }
        if newSettings.imageDomains != settings.imageDomains {
            self.preferredImageDomain = nil
        }
        self.settings = newSettings
    }

    func setDynamicDomains(_ domains: [String]) {
        var seen = Set<String>()
        self.dynamicAPIDomains = domains.map { cleanDomain($0) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func cleanDomain(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 45
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    private func apiDomains() -> [String] {
        let custom = splitDomains(settings.apiDomains)
        var list: [String]
        if !custom.isEmpty {
            list = custom
        } else if !dynamicAPIDomains.isEmpty {
            var seen = Set<String>()
            list = (dynamicAPIDomains + Self.defaultAPIDomains).filter { seen.insert($0).inserted }
        } else {
            list = Self.defaultAPIDomains
        }
        if let preferred = preferredAPIDomain, let idx = list.firstIndex(of: preferred), idx > 0 {
            list.remove(at: idx)
            list.insert(preferred, at: 0)
        }
        return list
    }

    private func imageDomains() -> [String] {
        let custom = splitDomains(settings.imageDomains)
        var list = custom.isEmpty ? Self.defaultImageDomains : custom
        if let preferred = preferredImageDomain, let idx = list.firstIndex(of: preferred), idx > 0 {
            list.remove(at: idx)
            list.insert(preferred, at: 0)
        }
        return list
    }

    func currentAPIDomains() -> [String] {
        apiDomains()
    }

    func currentImageDomains() -> [String] {
        imageDomains()
    }

    func currentPreferredAPIDomain() -> String? {
        preferredAPIDomain ?? apiDomains().first
    }

    func currentPreferredImageDomain() -> String? {
        preferredImageDomain ?? imageDomains().first
    }

    func selectAPIDomain(_ domain: String) {
        let cleaned = cleanDomain(domain)
        if !cleaned.isEmpty {
            preferredAPIDomain = cleaned
        }
    }

    func selectImageDomain(_ domain: String) {
        let cleaned = cleanDomain(domain)
        if !cleaned.isEmpty {
            preferredImageDomain = cleaned
        }
    }

    /// 从上游动态域名配置中心拉取并解密最新 API 域名列表
    func refreshDynamicDomains() async throws -> [String] {
        var lastError: Error = JMAPIError.allDomainsFailed("动态域名配置获取失败")
        for urlStr in Self.domainServerURLs {
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue(Self.apiUserAgent, forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw JMAPIError.badHTTPStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
                }
                guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
                    throw JMAPIError.missingData("动态域名返回为空")
                }
                let parsed = try JMCrypto.decryptDomainServerText(text)
                if !parsed.isEmpty {
                    setDynamicDomains(parsed)
                    if let cur = preferredAPIDomain, !parsed.contains(cur) {
                        preferredAPIDomain = parsed.first
                    }
                    return parsed
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// 并行测试所有 API 节点延迟并自动优选最快可用节点
    func probeAPIDomains() async -> [DomainProbeResult] {
        let candidates = apiDomains()
        let urlSession = session
        let ua = Self.apiUserAgent

        let results = await withTaskGroup(of: DomainProbeResult.self) { group in
            for domain in candidates {
                group.addTask {
                    let start = Date()
                    var comps = URLComponents()
                    comps.scheme = "https"
                    comps.host = domain
                    comps.path = "/categories/filter"
                    comps.queryItems = [
                        URLQueryItem(name: "page", value: "1"),
                        URLQueryItem(name: "order", value: ""),
                        URLQueryItem(name: "c", value: "0"),
                        URLQueryItem(name: "o", value: "mv_w"),
                    ]
                    guard let url = comps.url else {
                        return DomainProbeResult(domain: domain, isImage: false, latencyMs: nil, reachable: false)
                    }
                    let ts = Int(Date().timeIntervalSince1970)
                    let (token, tokenparam) = JMCrypto.tokenAndParam(timestamp: ts)
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 4.5
                    req.setValue(ua, forHTTPHeaderField: "user-agent")
                    req.setValue(token, forHTTPHeaderField: "token")
                    req.setValue(tokenparam, forHTTPHeaderField: "tokenparam")
                    do {
                        let (_, resp) = try await urlSession.data(for: req)
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        let ms = Int(Date().timeIntervalSince(start) * 1000)
                        let ok = (200...299).contains(code)
                        return DomainProbeResult(domain: domain, isImage: false, latencyMs: ok ? ms : nil, reachable: ok)
                    } catch {
                        return DomainProbeResult(domain: domain, isImage: false, latencyMs: nil, reachable: false)
                    }
                }
            }
            var arr: [DomainProbeResult] = []
            for await r in group { arr.append(r) }
            return arr
        }

        let sorted = results.sorted { a, b in
            if a.reachable != b.reachable { return a.reachable }
            return (a.latencyMs ?? Int.max) < (b.latencyMs ?? Int.max)
        }
        if let fastest = sorted.first, fastest.reachable {
            preferredAPIDomain = fastest.domain
        }
        return sorted
    }

    /// 并行测试所有图片 CDN 延迟并自动优选最快节点
    func probeImageDomains() async -> [DomainProbeResult] {
        let candidates = imageDomains()
        let urlSession = session
        let ua = Self.apiUserAgent
        let ref = "https://\(preferredAPIDomain ?? Self.defaultAPIDomains[0])/"

        let results = await withTaskGroup(of: DomainProbeResult.self) { group in
            for domain in candidates {
                group.addTask {
                    let start = Date()
                    guard let url = URL(string: "https://\(domain)/media/albums/422866_3x4.jpg") else {
                        return DomainProbeResult(domain: domain, isImage: true, latencyMs: nil, reachable: false)
                    }
                    var req = URLRequest(url: url)
                    req.httpMethod = "GET"
                    req.timeoutInterval = 5.0
                    req.setValue(ua, forHTTPHeaderField: "User-Agent")
                    req.setValue(ref, forHTTPHeaderField: "Referer")
                    req.setValue("com.JMComic3.app", forHTTPHeaderField: "X-Requested-With")
                    req.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
                    do {
                        let (data, resp) = try await urlSession.data(for: req)
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        let ms = Int(Date().timeIntervalSince(start) * 1000)
                        let ok = (200...299).contains(code) && data.count > 1024
                        return DomainProbeResult(domain: domain, isImage: true, latencyMs: ok ? ms : nil, reachable: ok)
                    } catch {
                        return DomainProbeResult(domain: domain, isImage: true, latencyMs: nil, reachable: false)
                    }
                }
            }
            var arr: [DomainProbeResult] = []
            for await r in group { arr.append(r) }
            return arr
        }

        let sorted = results.sorted { a, b in
            if a.reachable != b.reachable { return a.reachable }
            return (a.latencyMs ?? Int.max) < (b.latencyMs ?? Int.max)
        }
        if let fastest = sorted.first, fastest.reachable {
            preferredImageDomain = fastest.domain
        }
        return sorted
    }

    private func splitDomains(_ raw: String) -> [String] {
        raw.replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .replacingOccurrences(of: " ", with: ",")
            .split(separator: ",")
            .map {
                String($0)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "https://", with: "")
                    .replacingOccurrences(of: "http://", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            }
            .filter { !$0.isEmpty }
    }

    // MARK: - Core API Request

    private func requestJSON(
        path: String,
        query: [String: String] = [:],
        secret: String = JMCrypto.tokenSecret
    ) async throws -> [String: Any] {
        let domains = apiDomains()
        var lastError: Error = JMAPIError.allDomainsFailed("无可用域名")

        for domain in domains {
            try Task.checkCancellation()
            do {
                let ts = Int(Date().timeIntervalSince1970)
                let (token, tokenparam) = JMCrypto.tokenAndParam(timestamp: ts, secret: secret)
                guard let url = buildURL(domain: domain, path: path, query: query) else {
                    throw JMAPIError.invalidURL
                }
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.setValue(Self.apiUserAgent, forHTTPHeaderField: "user-agent")
                req.setValue("gzip, deflate", forHTTPHeaderField: "Accept-Encoding")
                req.setValue(token, forHTTPHeaderField: "token")
                req.setValue(tokenparam, forHTTPHeaderField: "tokenparam")

                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    throw JMAPIError.badHTTPStatus(0)
                }
                guard (200...299).contains(http.statusCode) else {
                    throw JMAPIError.badHTTPStatus(http.statusCode)
                }

                guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw JMAPIError.missingData("接口返回的不是合法 JSON")
                }

                let code = Self.asInt(root["code"])
                if code != 200 {
                    let errMsg = Self.asString(root["errorMsg"])
                    throw JMAPIError.missingData(errMsg.isEmpty ? "接口错误 code=\(code)" : errMsg)
                }

                guard let encoded = root["data"] as? String, !encoded.isEmpty else {
                    throw JMAPIError.missingData("接口未返回有效 data 字段")
                }

                let plainData = try JMCrypto.decryptResponseData(encoded, timestamp: ts)
                let obj = try JSONSerialization.jsonObject(with: plainData)
                preferredAPIDomain = domain
                if let dict = obj as? [String: Any] {
                    return dict
                }
                return ["content": obj]
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                throw CancellationError()
            } catch {
                lastError = error
                continue
            }
        }
        throw JMAPIError.allDomainsFailed(lastError.localizedDescription)
    }

    private func requestText(
        path: String,
        query: [String: String] = [:],
        secret: String = JMCrypto.scrambleTokenSecret
    ) async throws -> String {
        let domains = apiDomains()
        var lastError: Error = JMAPIError.allDomainsFailed("无可用域名")

        for domain in domains {
            try Task.checkCancellation()
            do {
                let ts = Int(Date().timeIntervalSince1970)
                let (token, tokenparam) = JMCrypto.tokenAndParam(timestamp: ts, secret: secret)
                guard let url = buildURL(domain: domain, path: path, query: query) else {
                    throw JMAPIError.invalidURL
                }
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.setValue(Self.apiUserAgent, forHTTPHeaderField: "user-agent")
                req.setValue(token, forHTTPHeaderField: "token")
                req.setValue(tokenparam, forHTTPHeaderField: "tokenparam")

                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    throw JMAPIError.badHTTPStatus(0)
                }
                guard (200...299).contains(http.statusCode) else {
                    throw JMAPIError.badHTTPStatus(http.statusCode)
                }
                preferredAPIDomain = domain
                return String(data: data, encoding: .utf8) ?? ""
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func buildURL(domain: String, path: String, query: [String: String]) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = domain
        comps.path = path.hasPrefix("/") ? path : "/\(path)"
        if !query.isEmpty {
            comps.queryItems = query.keys.sorted().map { URLQueryItem(name: $0, value: query[$0]) }
        }
        return comps.url
    }

    // MARK: - Public Queries

    func ranking(
        kind: RankingKind,
        category: JMComicCategory = .all,
        page: Int = 1,
        forceRefresh: Bool = false
    ) async throws -> RankingResponse {
        let cacheKey = "\(kind.rawValue):\(category.rawValue):\(page)"
        if !forceRefresh, let box = rankingCache[cacheKey], box.isValid {
            return box.value
        }
        let data = try await requestJSON(
            path: "/categories/filter",
            query: [
                "page": String(max(1, page)),
                "order": "",
                "c": category.rawValue,
                "o": kind.apiOrder,
            ]
        )
        var items = Self.parseSummaryList(data["content"])
        var total = Self.asInt(data["total"], default: items.count)
        var fallback = false

        // 今日榜单凌晨重置返回空时自动回退到本周热门
        if kind == .day && items.isEmpty {
            let weekData = try await requestJSON(
                path: "/categories/filter",
                query: [
                    "page": String(max(1, page)),
                    "order": "",
                    "c": category.rawValue,
                    "o": RankingKind.week.apiOrder,
                ]
            )
            items = Self.parseSummaryList(weekData["content"])
            total = Self.asInt(weekData["total"], default: items.count)
            fallback = true
        }

        let resp = RankingResponse(
            items: items,
            total: total,
            page: page,
            kind: kind,
            fallbackToWeek: fallback
        )
        if !resp.items.isEmpty {
            if rankingCache.count >= 40 {
                rankingCache = rankingCache.filter { $0.value.isValid }
                if rankingCache.count >= 40 {
                    rankingCache.removeAll()
                }
            }
            rankingCache[cacheKey] = CacheBox(value: resp, expiresAt: Date().addingTimeInterval(600))
        }
        return resp
    }

    func categoryFilter(
        category: JMComicCategory,
        order: SearchOrder,
        page: Int = 1,
        localFavoriteIds: Set<String> = []
    ) async throws -> RankingResponse {
        let data = try await requestJSON(
            path: "/categories/filter",
            query: [
                "page": String(max(1, page)),
                "order": "",
                "c": category.rawValue,
                "o": order.serverOrder,
            ]
        )
        var items = Self.parseSummaryList(data["content"], localFavoriteIds: localFavoriteIds)
        if order == .favoriteFirst {
            let favs = items.filter { $0.isFavorite }
            let others = items.filter { !$0.isFavorite }
            items = favs + others
        }
        let total = Self.asInt(data["total"], default: items.count)
        return RankingResponse(
            items: items,
            total: total,
            page: page,
            kind: .week,
            fallbackToWeek: false
        )
    }

    func promoteSections(forceRefresh: Bool = false) async throws -> [PromoteSection] {
        if !forceRefresh, let box = promoteCache, box.isValid {
            return box.value
        }
        let data = try await requestJSON(path: "/promote", query: ["page": "0"])
        guard let arr = data["content"] as? [[String: Any]] else { return [] }
        var sections: [PromoteSection] = []
        for row in arr {
            let title = Self.asString(row["title"])
            let type = Self.asString(row["type"])
            if type == "library" || type == "novels" { continue }
            let items = Self.parseSummaryList(row["content"])
            guard !items.isEmpty else { continue }
            let rawId = Self.asString(row["id"])
            let slug = Self.asString(row["slug"])
            let sectionId = (type == "category_id" && !slug.isEmpty) ? slug : (rawId.isEmpty ? title : rawId)
            sections.append(PromoteSection(
                id: sectionId,
                title: title.isEmpty ? "推荐" : title,
                type: type,
                slug: slug,
                items: items
            ))
        }
        if !sections.isEmpty {
            promoteCache = CacheBox(value: sections, expiresAt: Date().addingTimeInterval(600))
        }
        return sections
    }

    func promoteList(section: PromoteSection, page: Int = 1) async throws -> (items: [AlbumSummary], total: Int) {
        if section.type == "category_id" && !section.slug.isEmpty {
            let data = try await requestJSON(
                path: "/categories/filter",
                query: [
                    "page": String(max(1, page)),
                    "order": "",
                    "c": section.slug,
                    "o": "mr",
                ]
            )
            let items = Self.parseSummaryList(data["content"])
            let total = Self.asInt(data["total"], default: items.count)
            return (items, total)
        }
        let data = try await requestJSON(
            path: "/promote_list",
            query: [
                "id": section.id,
                "page": String(max(1, page)),
            ]
        )
        let items = Self.parseSummaryList(data["list"] ?? data["content"])
        let total = Self.asInt(data["total"], default: items.count)
        return (items, total)
    }

    func latest(page: Int = 1) async throws -> [AlbumSummary] {
        let data = try await requestJSON(path: "/latest", query: ["page": String(max(1, page))])
        return Self.parseSummaryList(data["content"] ?? data["list"])
    }

    func hotTags(forceRefresh: Bool = false) async -> [String] {
        if !forceRefresh, let box = hotTagsCache, box.isValid {
            return box.value
        }
        guard let data = try? await requestJSON(path: "/hot_tags") else { return [] }
        let tags = Self.asStringArray(data["content"])
        if !tags.isEmpty {
            hotTagsCache = CacheBox(value: tags, expiresAt: Date().addingTimeInterval(3600))
        }
        return tags
    }

    /// 官方分组标签表（GET /categories -> blocks），用于搜索首页标签云与多标签筛选
    func tagBlocks(forceRefresh: Bool = false) async -> [TagBlock] {
        if !forceRefresh, let box = tagBlocksCache, box.isValid {
            return box.value
        }
        guard let data = try? await requestJSON(path: "/categories") else { return [] }
        guard let rawBlocks = data["blocks"] as? [[String: Any]] else { return [] }
        var blocks: [TagBlock] = []
        var seenTitles = Set<String>()
        for row in rawBlocks {
            let title = Self.asString(row["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let tags = Self.asStringArray(row["content"])
            guard !title.isEmpty, !tags.isEmpty, seenTitles.insert(title).inserted else { continue }
            blocks.append(TagBlock(title: title, tags: tags))
        }
        if !blocks.isEmpty {
            tagBlocksCache = CacheBox(value: blocks, expiresAt: Date().addingTimeInterval(3600))
        }
        return blocks
    }

    private static func extractDirectJMId(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let stripped: String
        if s.lowercased().hasPrefix("jm") {
            stripped = String(s.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            stripped = s
        }
        guard stripped.count >= 4, stripped.count <= 9, stripped.allSatisfy(\.isNumber) else {
            return nil
        }
        return stripped
    }

    private func applyFavorites(_ items: [AlbumSummary], localFavoriteIds: Set<String>, order: SearchOrder) -> [AlbumSummary] {
        var updated = items.map { item -> AlbumSummary in
            var copy = item
            if localFavoriteIds.contains(item.id) {
                copy.isFavorite = true
            }
            return copy
        }
        if order == .favoriteFirst {
            let favs = updated.filter { $0.isFavorite }
            let others = updated.filter { !$0.isFavorite }
            updated = favs + others
        }
        return updated
    }

    func search(
        keyword: String,
        page: Int = 1,
        order: SearchOrder = .latest,
        scope: SearchScope = .all,
        timeRange: SearchTimeRange = .all,
        localFavoriteIds: Set<String> = []
    ) async throws -> SearchResponse {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SearchResponse(items: [], total: 0, page: 1, keyword: "", order: order)
        }

        let cacheKey = "\(trimmed)|\(page)|\(order.serverOrder)|\(scope.rawValue)|\(timeRange.rawValue)"
        if let box = searchCache[cacheKey], box.isValid {
            var cached = box.value
            let refreshed = applyFavorites(cached.items, localFavoriteIds: localFavoriteIds, order: order)
            cached = SearchResponse(
                items: refreshed,
                total: cached.total,
                page: cached.page,
                keyword: cached.keyword,
                order: order,
                effectiveScope: cached.effectiveScope,
                hasMore: cached.hasMore,
                notice: cached.notice,
                isApproximate: cached.isApproximate
            )
            return cached
        }

        // 综合模式下输入纯数字车号或 JM+数字：先尝试精确定位，未命中再回退关键词搜索
        var lookupNotice: String? = nil
        if scope == .all && page == 1, let directId = Self.extractDirectJMId(trimmed) {
            try Task.checkCancellation()
            do {
                let detail = try await album(id: directId)
                let summary = AlbumSummary(
                    id: detail.id,
                    title: detail.title,
                    author: detail.authors.first ?? "",
                    isFavorite: localFavoriteIds.contains(detail.id)
                )
                let exact = SearchResponse(
                    items: [summary],
                    total: 1,
                    page: 1,
                    keyword: trimmed,
                    order: order,
                    effectiveScope: .all,
                    hasMore: false,
                    notice: "已通过车号 JM\(detail.id) 精确定位"
                )
                storeSearchCache(key: cacheKey, response: exact)
                return exact
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                throw CancellationError()
            } catch JMAPIError.missingData(_) {
                lookupNotice = "未找到车号 JM\(directId)（可能车号有误或仅登录可见），以下为关键词搜索结果"
            } catch {
                lookupNotice = "车号 JM\(directId) 精确定位失败，已自动回退关键词搜索"
            }
        }

        var response = try await searchWithScope(
            trimmed: trimmed,
            page: page,
            order: order,
            scope: scope,
            timeRange: timeRange,
            localFavoriteIds: localFavoriteIds
        )
        if response.items.isEmpty && page == 1 && scope == .author {
            try Task.checkCancellation()
            do {
                let fallback = try await searchWithScope(
                    trimmed: trimmed,
                    page: page,
                    order: order,
                    scope: .all,
                    timeRange: timeRange,
                    localFavoriteIds: localFavoriteIds
                )
                if !fallback.items.isEmpty {
                    response = fallback
                    response.effectiveScope = .all
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                throw CancellationError()
            } catch {
                // 回退综合搜索失败时保留原始空结果
            }
        }
        if let lookupNotice {
            response.notice = lookupNotice
        }
        if !response.items.isEmpty {
            storeSearchCache(key: cacheKey, response: response)
        }
        return response
    }

    private func storeSearchCache(key: String, response: SearchResponse) {
        if searchCache.count >= 64 {
            searchCache = searchCache.filter { $0.value.isValid }
            if searchCache.count >= 64 {
                searchCache.removeAll()
            }
        }
        searchCache[key] = CacheBox(value: response, expiresAt: Date().addingTimeInterval(300))
    }

    /// 多标签组合筛选（借鉴 NoAD-Smiple-JMReader：单标签直走原生 main_tag=3；多标签各取前 3 页在本地做交集/并集）
    func tagSearch(
        tags: [String],
        mode: TagFilterMode = .and,
        order: SearchOrder = .latest,
        timeRange: SearchTimeRange = .all,
        page: Int = 1,
        pageSize: Int = 80,
        localFavoriteIds: Set<String> = []
    ) async throws -> SearchResponse {
        var cleaned: [String] = []
        for raw in tags {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty && !cleaned.contains(t) {
                cleaned.append(t)
            }
            if cleaned.count >= 5 { break }
        }
        guard !cleaned.isEmpty else {
            return SearchResponse(items: [], total: 0, page: 1, keyword: "", order: order, effectiveScope: .tag)
        }

        // 单标签直接走原生标签搜索，支持完整翻页
        if cleaned.count == 1 {
            return try await search(
                keyword: cleaned[0],
                page: page,
                order: order,
                scope: .tag,
                timeRange: timeRange,
                localFavoriteIds: localFavoriteIds
            )
        }

        let maxPagesPerTag = 3
        let cacheKey = "\(cleaned.joined(separator: ","))|\(mode.rawValue)|\(order.serverOrder)|\(timeRange.rawValue)"
        let combined: [AlbumSummary]
        if let box = tagSearchCache[cacheKey], box.isValid {
            combined = box.value
        } else {
            let target = (page + 1) * pageSize
            var seen: [String: AlbumSummary] = [:]
            var ranks: [String: [String: Int]] = [:]
            var exhausted: [String: Bool] = [:]
            var accumulatedCount: [String: Int] = [:]
            for t in cleaned {
                ranks[t] = [:]
                exhausted[t] = false
                accumulatedCount[t] = 0
            }

            for pageNo in 1...maxPagesPerTag {
                var progressed = false
                for tag in cleaned {
                    if exhausted[tag] == true { continue }
                    try Task.checkCancellation()
                    let resp = try await searchWithScope(
                        trimmed: tag,
                        page: pageNo,
                        order: order,
                        scope: .tag,
                        timeRange: timeRange,
                        localFavoriteIds: localFavoriteIds
                    )
                    let batch = resp.items
                    if batch.count < pageSize {
                        exhausted[tag] = true
                    }
                    if batch.isEmpty { continue }
                    progressed = true
                    let base = accumulatedCount[tag] ?? 0
                    accumulatedCount[tag] = base + batch.count
                    for (offset, item) in batch.enumerated() {
                        if ranks[tag]?[item.id] == nil {
                            ranks[tag]?[item.id] = base + offset
                        }
                        if seen[item.id] == nil {
                            seen[item.id] = item
                        }
                    }
                }
                if !progressed { break }
                let matchedIds = Self.combinedTagIds(seen: seen, ranks: ranks, tags: cleaned, mode: mode)
                if matchedIds.count >= target || exhausted.values.allSatisfy({ $0 }) {
                    break
                }
            }

            var keepIds = Self.combinedTagIds(seen: seen, ranks: ranks, tags: cleaned, mode: mode)
            keepIds.sort { a, b in
                let rankA = cleaned.compactMap { ranks[$0]?[a] }.min() ?? Int.max
                let rankB = cleaned.compactMap { ranks[$0]?[b] }.min() ?? Int.max
                return rankA < rankB
            }
            combined = keepIds.compactMap { seen[$0] }
            if tagSearchCache.count >= 32 {
                tagSearchCache = tagSearchCache.filter { $0.value.isValid }
                if tagSearchCache.count >= 32 {
                    tagSearchCache.removeAll()
                }
            }
            tagSearchCache[cacheKey] = CacheBox(value: combined, expiresAt: Date().addingTimeInterval(3600))
        }

        let ordered = applyFavorites(combined, localFavoriteIds: localFavoriteIds, order: order)
        let start = max(0, (page - 1) * pageSize)
        let end = min(ordered.count, start + pageSize)
        let pageItems = start < end ? Array(ordered[start..<end]) : []
        return SearchResponse(
            items: pageItems,
            total: ordered.count,
            page: page,
            keyword: cleaned.joined(separator: " + "),
            order: order,
            effectiveScope: .tag,
            hasMore: end < ordered.count,
            notice: nil,
            isApproximate: true
        )
    }

    private static func combinedTagIds(
        seen: [String: AlbumSummary],
        ranks: [String: [String: Int]],
        tags: [String],
        mode: TagFilterMode
    ) -> [String] {
        switch mode {
        case .and:
            return seen.keys.filter { aid in
                tags.allSatisfy { ranks[$0]?[aid] != nil }
            }
        case .or:
            return Array(seen.keys)
        }
    }

    private func searchWithScope(
        trimmed: String,
        page: Int,
        order: SearchOrder,
        scope: SearchScope,
        timeRange: SearchTimeRange,
        localFavoriteIds: Set<String>
    ) async throws -> SearchResponse {
        let serverOrder = order.serverOrder
        let variants = ChineseTextHelper.searchVariants(for: trimmed)

        // 若无简繁差异（纯数字车号、英文、或简繁同形字），仅发单次请求
        if variants.count <= 1 {
            return try await searchSingleVariant(
                keyword: trimmed,
                page: page,
                order: order,
                serverOrder: serverOrder,
                scope: scope,
                timeRange: timeRange,
                localFavoriteIds: localFavoriteIds
            )
        }

        // 中文简繁双轨并发搜索并按作品 ID 合并去重，确保输简体也能搜到繁体条目，反之亦然
        let results: [(idx: Int, resp: SearchResponse)] = await withTaskGroup(
            of: (Int, SearchResponse?).self
        ) { group in
            for (idx, variant) in variants.enumerated() {
                group.addTask {
                    let resp = try? await self.searchSingleVariant(
                        keyword: variant,
                        page: page,
                        order: order,
                        serverOrder: serverOrder,
                        scope: scope,
                        timeRange: timeRange,
                        localFavoriteIds: localFavoriteIds
                    )
                    return (idx, resp)
                }
            }
            var collected: [(Int, SearchResponse)] = []
            for await (idx, resp) in group {
                if let resp {
                    collected.append((idx, resp))
                }
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        try Task.checkCancellation()

        guard !results.isEmpty else {
            // 全部变体均失败时，用原词重跑一次以抛出明确错误信息
            return try await searchSingleVariant(
                keyword: trimmed,
                page: page,
                order: order,
                serverOrder: serverOrder,
                scope: scope,
                timeRange: timeRange,
                localFavoriteIds: localFavoriteIds
            )
        }

        // 交错合并多变体结果并按 ID 去重，既保留原词优先，也把繁/简命中的高相关作品靠前呈现
        var seen = Set<String>()
        var merged: [AlbumSummary] = []
        let lists = results.map(\.resp.items)
        let maxLen = lists.map(\.count).max() ?? 0
        for rowIdx in 0..<maxLen {
            for list in lists where rowIdx < list.count {
                let item = list[rowIdx]
                if seen.insert(item.id).inserted {
                    merged.append(item)
                }
            }
        }

        if order == .favoriteFirst {
            let favs = merged.filter { $0.isFavorite }
            let others = merged.filter { !$0.isFavorite }
            merged = favs + others
        }

        let maxTotal = results.map(\.resp.total).max() ?? merged.count
        let anyHasMore = results.contains { $0.resp.hasMore }
        return SearchResponse(
            items: merged,
            total: max(maxTotal, merged.count),
            page: page,
            keyword: trimmed,
            order: order,
            hasMore: anyHasMore || merged.count >= 80
        )
    }

    private func searchSingleVariant(
        keyword: String,
        page: Int,
        order: SearchOrder,
        serverOrder: String,
        scope: SearchScope,
        timeRange: SearchTimeRange,
        localFavoriteIds: Set<String>
    ) async throws -> SearchResponse {
        let data = try await requestJSON(
            path: "/search",
            query: [
                "main_tag": scope.rawValue,
                "search_query": keyword,
                "page": String(max(1, page)),
                "o": serverOrder,
                "t": timeRange.rawValue,
            ]
        )

        // 直接搜纯数字车号时，接口返回 redirect_aid
        let redirectAid = Self.asString(data["redirect_aid"])
        if !redirectAid.isEmpty && redirectAid != "0" {
            let detail = try await album(id: redirectAid)
            let summary = AlbumSummary(
                id: detail.id,
                title: detail.title,
                author: detail.authors.first ?? "",
                isFavorite: localFavoriteIds.contains(detail.id)
            )
            return SearchResponse(
                items: [summary],
                total: 1,
                page: 1,
                keyword: keyword,
                order: order,
                hasMore: false,
                notice: "已通过车号 JM\(detail.id) 精确定位"
            )
        }

        var items = Self.parseSummaryList(data["content"], localFavoriteIds: localFavoriteIds)
        if order == .favoriteFirst {
            let favs = items.filter { $0.isFavorite }
            let others = items.filter { !$0.isFavorite }
            items = favs + others
        }
        let total = Self.asInt(data["total"], default: items.count)
        let hasMore = (items.count >= 80) || (page * 80 < total)
        return SearchResponse(
            items: items,
            total: total,
            page: page,
            keyword: keyword,
            order: order,
            hasMore: hasMore
        )
    }

    func album(id: String, allowRedirect: Bool = true, forceRefresh: Bool = false) async throws -> AlbumDetail {
        let aid = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if !forceRefresh, let box = albumCache[aid], box.isValid {
            return box.value
        }
        let data = try await requestJSON(path: "/album", query: ["id": aid])
        let albumId = Self.asString(data["id"], default: aid)
        let seriesId = Self.asString(data["series_id"])
        if allowRedirect && !seriesId.isEmpty && seriesId != "0" && seriesId != albumId {
            let redirected = try await album(id: seriesId, allowRedirect: false, forceRefresh: forceRefresh)
            albumCache[aid] = CacheBox(value: redirected, expiresAt: Date().addingTimeInterval(1800))
            return redirected
        }

        let title = Self.asString(data["name"])
        guard !title.isEmpty else {
            throw JMAPIError.missingData("找不到本子 \(aid)，可能不存在或仅登录可见")
        }

        let authors = Self.asAuthorList(data["author"])
        let tags = Self.asStringArray(data["tags"])
        let desc = Self.asString(data["description"])
        let pageCount = Self.asInt(data["total_photos"])
        let views = Self.asString(data["total_views"])
        let likes = Self.asString(data["likes"])

        var chapters: [ChapterItem] = []
        if let series = data["series"] as? [[String: Any]], !series.isEmpty {
            for row in series {
                let cid = Self.asString(row["id"])
                let ctitle = Self.asString(row["name"])
                if !cid.isEmpty {
                    let nextIndex = chapters.count + 1
                    chapters.append(ChapterItem(
                        id: cid,
                        title: ctitle.isEmpty ? "第 \(nextIndex) 话" : ctitle,
                        index: nextIndex
                    ))
                }
            }
        }
        if chapters.isEmpty {
            chapters = [ChapterItem(id: albumId, title: title, index: 1)]
        }

        let detail = AlbumDetail(
            id: albumId,
            title: title,
            authors: authors,
            tags: tags,
            description: desc,
            pageCount: pageCount,
            views: views,
            likes: likes,
            chapters: chapters
        )
        if albumCache.count >= 60 {
            albumCache = albumCache.filter { $0.value.isValid }
            if albumCache.count >= 60 {
                albumCache.removeAll()
            }
        }
        let box = CacheBox(value: detail, expiresAt: Date().addingTimeInterval(1800))
        albumCache[aid] = box
        albumCache[albumId] = box
        return detail
    }

    func chapter(photoId: String) async throws -> PhotoDetail {
        let pid = photoId.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cached = photoCache[pid] {
            return cached
        }
        let data = try await requestJSON(path: "/chapter", query: ["id": pid])
        let images = Self.asStringArray(data["images"])
        let title = Self.asString(data["name"])
        let scrambleId = await fetchScrambleId(photoId: pid)
        let domain = imageDomains().first ?? Self.defaultImageDomains[0]

        let detail = PhotoDetail(
            id: pid,
            title: title,
            imageNames: images,
            scrambleId: scrambleId,
            imageDomain: domain
        )
        photoCache[pid] = detail
        return detail
    }

    private func fetchScrambleId(photoId: String) async -> Int {
        if let cached = scrambleCache[photoId] {
            return cached
        }
        let ts = Int(Date().timeIntervalSince1970)
        if let html = try? await requestText(
            path: "/chapter_view_template",
            query: [
                "id": photoId,
                "mode": "vertical",
                "page": "0",
                "app_img_shunt": "1",
                "express": "off",
                "v": String(ts),
            ],
            secret: JMCrypto.scrambleTokenSecret
        ) {
            if let regex = try? NSRegularExpression(pattern: #"var\s+scramble_id\s*=\s*(\d+);"#),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html),
               let parsed = Int(html[range]) {
                scrambleCache[photoId] = parsed
                return parsed
            }
        }
        scrambleCache[photoId] = ImageDescrambler.scramble220980
        return ImageDescrambler.scramble220980
    }

    // MARK: - Images (Cover & Descrambled Page)

    private func makeImageRequest(url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        let refDomain = preferredAPIDomain ?? Self.defaultAPIDomains[0]
        req.setValue("https://\(refDomain)/", forHTTPHeaderField: "Referer")
        req.setValue(Self.apiUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("com.JMComic3.app", forHTTPHeaderField: "X-Requested-With")
        req.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        return req
    }

    func clearCachedPage(photoId: String, imageName: String) {
        let cachedFile = pageCacheDir
            .appendingPathComponent(photoId, isDirectory: true)
            .appendingPathComponent("\(imageName).decoded.jpg")
        try? FileManager.default.removeItem(at: cachedFile)
    }

    func fetchCoverData(albumId: String) async throws -> Data {
        let cachedURL = coverCacheDir.appendingPathComponent("\(albumId).jpg")
        if let existing = try? Data(contentsOf: cachedURL), existing.count > 1024 {
            return existing
        }

        if let existingTask = inFlightCovers[albumId] {
            return try await existingTask.value
        }

        let task = Task<Data, Error> {
            try await self.performFetchCover(albumId: albumId, cachedURL: cachedURL)
        }
        inFlightCovers[albumId] = task
        defer { inFlightCovers.removeValue(forKey: albumId) }
        return try await task.value
    }

    private func performFetchCover(albumId: String, cachedURL: URL) async throws -> Data {
        let domains = imageDomains()
        var lastError: Error = JMAPIError.missingData("封面加载失败")
        for domain in domains {
            for suffix in ["_3x4", ""] {
                guard let url = URL(string: "https://\(domain)/media/albums/\(albumId)\(suffix).jpg") else {
                    continue
                }
                let req = makeImageRequest(url: url)
                do {
                    let (data, resp) = try await session.data(for: req)
                    if let http = resp as? HTTPURLResponse,
                       (200...299).contains(http.statusCode),
                       data.count > 2048 {
                        preferredImageDomain = domain
                        try? data.write(to: cachedURL, options: .atomic)
                        return data
                    } else if let http = resp as? HTTPURLResponse {
                        lastError = JMAPIError.badHTTPStatus(http.statusCode)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch let urlErr as URLError where urlErr.code == .cancelled {
                    throw CancellationError()
                } catch {
                    lastError = error
                }
            }
        }
        throw lastError
    }

    func fetchPageData(
        photoId: String,
        imageName: String,
        scrambleId: Int,
        forceRefresh: Bool = false
    ) async throws -> Data {
        let chapterDir = pageCacheDir.appendingPathComponent(photoId, isDirectory: true)
        let cachedFile = chapterDir.appendingPathComponent("\(imageName).decoded.jpg")
        if forceRefresh {
            try? FileManager.default.removeItem(at: cachedFile)
        } else if let existing = try? Data(contentsOf: cachedFile), existing.count > 1024 {
            return existing
        }

        let key = "\(photoId)/\(imageName)"
        if !forceRefresh, let existingTask = inFlightPages[key] {
            return try await existingTask.value
        }

        try? FileManager.default.createDirectory(at: chapterDir, withIntermediateDirectories: true)

        let task = Task<Data, Error> {
            try await self.performFetchPage(
                photoId: photoId,
                imageName: imageName,
                scrambleId: scrambleId,
                cachedFile: cachedFile
            )
        }
        inFlightPages[key] = task
        defer { inFlightPages.removeValue(forKey: key) }
        return try await task.value
    }

    private func performFetchPage(
        photoId: String,
        imageName: String,
        scrambleId: Int,
        cachedFile: URL
    ) async throws -> Data {
        let domains = imageDomains()
        var lastError: Error = JMAPIError.missingData("页图加载失败")
        let encodedName = imageName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? imageName

        for domain in domains {
            guard let url = URL(string: "https://\(domain)/media/photos/\(photoId)/\(encodedName)") else {
                continue
            }
            let req = makeImageRequest(url: url)
            do {
                let (rawData, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   rawData.count > 512 {
                    preferredImageDomain = domain
                    let decoded = await Task.detached(priority: .userInitiated) {
                        ImageDescrambler.descramble(
                            imageData: rawData,
                            photoId: photoId,
                            scrambleId: scrambleId,
                            filename: imageName
                        )
                    }.value
                    try? decoded.write(to: cachedFile, options: .atomic)
                    return decoded
                } else if let http = resp as? HTTPURLResponse {
                    lastError = JMAPIError.badHTTPStatus(http.statusCode)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - JSON Helpers

    private static func parseSummaryList(
        _ raw: Any?,
        localFavoriteIds: Set<String> = []
    ) -> [AlbumSummary] {
        guard let arr = raw as? [[String: Any]] else { return [] }
        return arr.compactMap { row in
            let aid = asString(row["id"])
            guard !aid.isEmpty else { return nil }
            let title = asString(row["name"])
            let author = asString(row["author"])
            let serverFav = asBool(row["is_favorite"])
            return AlbumSummary(
                id: aid,
                title: title,
                author: author,
                isFavorite: localFavoriteIds.contains(aid) || serverFav
            )
        }
    }

    private static func asString(_ value: Any?, default fallback: String = "") -> String {
        if let s = value as? String { return s }
        if let i = value as? Int { return String(i) }
        if let n = value as? NSNumber { return n.stringValue }
        return fallback
    }

    private static func asInt(_ value: Any?, default fallback: Int = 0) -> Int {
        if let i = value as? Int { return i }
        if let s = value as? String, let i = Int(s.trimmingCharacters(in: .whitespaces)) { return i }
        if let n = value as? NSNumber { return n.intValue }
        return fallback
    }

    private static func asBool(_ value: Any?) -> Bool {
        if let b = value as? Bool { return b }
        if let i = value as? Int { return i != 0 }
        if let s = value as? String {
            return ["1", "true", "yes", "on"].contains(s.trimmingCharacters(in: .whitespaces).lowercased())
        }
        return false
    }

    private static func asAuthorList(_ value: Any?) -> [String] {
        if let arr = value as? [String] {
            return arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let arr = value as? [Any] {
            return arr.map { asString($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            return trimmed
                .components(separatedBy: CharacterSet(charactersIn: ",，、"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return []
    }

    private static func asStringArray(_ value: Any?) -> [String] {
        if let arr = value as? [String] {
            return arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let arr = value as? [Any] {
            return arr.map { asString($0) }.filter { !$0.isEmpty }
        }
        if let s = value as? String {
            return s.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        }
        return []
    }
}
