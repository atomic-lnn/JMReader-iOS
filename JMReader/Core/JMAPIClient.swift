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
        "www.cdnhjk.net",
        "www.cdngwc.cc",
        "www.cdngwc.club",
        "www.cdngwc.net",
    ]

    static let defaultImageDomains = [
        "cdn-msp.jmapiproxy2.cc",
        "cdn-msp.jmapiproxy1.cc",
        "cdn-msp.jmapinodeudzn.net",
        "cdn-msp3.jmapiproxy2.cc",
        "cdn-msp2.jmapiproxy2.cc",
    ]

    private static let apiUserAgent =
        "Mozilla/5.0 (Linux; Android 9; V1938CT Build/PQ3A.190705.11211812; wv) " +
        "AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/91.0.4472.114 Safari/537.36"

    private var settings: AppSettings
    private var session: URLSession
    private var preferredAPIDomain: String?
    private var scrambleCache: [String: Int] = [:]
    private var photoCache: [String: PhotoDetail] = [:]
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
        if newSettings.apiDomains != settings.apiDomains
            || newSettings.imageDomains != settings.imageDomains {
            self.settings = newSettings
            self.preferredAPIDomain = nil
        } else {
            self.settings = newSettings
        }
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
        var list = custom.isEmpty ? Self.defaultAPIDomains : custom
        if let preferred = preferredAPIDomain, let idx = list.firstIndex(of: preferred), idx > 0 {
            list.remove(at: idx)
            list.insert(preferred, at: 0)
        }
        return list
    }

    private func imageDomains() -> [String] {
        let custom = splitDomains(settings.imageDomains)
        return custom.isEmpty ? Self.defaultImageDomains : custom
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
                if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    preferredAPIDomain = domain
                    return String(data: data, encoding: .utf8) ?? ""
                }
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
        page: Int = 1
    ) async throws -> RankingResponse {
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

        return RankingResponse(
            items: items,
            total: total,
            page: page,
            kind: kind,
            fallbackToWeek: fallback
        )
    }

    func search(
        keyword: String,
        page: Int = 1,
        order: SearchOrder = .latest,
        localFavoriteIds: Set<String> = []
    ) async throws -> SearchResponse {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SearchResponse(items: [], total: 0, page: 1, keyword: "", order: order)
        }

        let serverOrder = (order == .favoriteFirst) ? SearchOrder.latest.rawValue : order.rawValue
        let variants = ChineseTextHelper.searchVariants(for: trimmed)

        // 若无简繁差异（纯数字车号、英文、或简繁同形字），仅发单次请求
        if variants.count <= 1 {
            return try await searchSingleVariant(
                keyword: trimmed,
                page: page,
                order: order,
                serverOrder: serverOrder,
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

        guard !results.isEmpty else {
            // 全部变体均失败时，用原词重跑一次以抛出明确错误信息
            return try await searchSingleVariant(
                keyword: trimmed,
                page: page,
                order: order,
                serverOrder: serverOrder,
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
        return SearchResponse(
            items: merged,
            total: max(maxTotal, merged.count),
            page: page,
            keyword: trimmed,
            order: order
        )
    }

    private func searchSingleVariant(
        keyword: String,
        page: Int,
        order: SearchOrder,
        serverOrder: String,
        localFavoriteIds: Set<String>
    ) async throws -> SearchResponse {
        let data = try await requestJSON(
            path: "/search",
            query: [
                "main_tag": "0",
                "search_query": keyword,
                "page": String(max(1, page)),
                "o": serverOrder,
                "t": "a",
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
            return SearchResponse(items: [summary], total: 1, page: 1, keyword: keyword, order: order)
        }

        var items = Self.parseSummaryList(data["content"], localFavoriteIds: localFavoriteIds)
        if order == .favoriteFirst {
            let favs = items.filter { $0.isFavorite }
            let others = items.filter { !$0.isFavorite }
            items = favs + others
        }
        let total = Self.asInt(data["total"], default: items.count)
        return SearchResponse(items: items, total: total, page: page, keyword: keyword, order: order)
    }

    func album(id: String, allowRedirect: Bool = true) async throws -> AlbumDetail {
        let aid = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = try await requestJSON(path: "/album", query: ["id": aid])
        let albumId = Self.asString(data["id"], default: aid)
        let seriesId = Self.asString(data["series_id"])
        if allowRedirect && !seriesId.isEmpty && seriesId != "0" && seriesId != albumId {
            return try await album(id: seriesId, allowRedirect: false)
        }

        let title = Self.asString(data["name"])
        guard !title.isEmpty else {
            throw JMAPIError.missingData("找不到本子 \(aid)，可能不存在或仅登录可见")
        }

        let authors = Self.asStringArray(data["author"])
        let tags = Self.asStringArray(data["tags"])
        let desc = Self.asString(data["description"])
        let pageCount = Self.asInt(data["total_photos"])
        let views = Self.asString(data["total_views"])
        let likes = Self.asString(data["likes"])

        var chapters: [ChapterItem] = []
        if let series = data["series"] as? [[String: Any]], !series.isEmpty {
            for (idx, row) in series.enumerated() {
                let cid = Self.asString(row["id"])
                let ctitle = Self.asString(row["name"])
                if !cid.isEmpty {
                    chapters.append(ChapterItem(
                        id: cid,
                        title: ctitle.isEmpty ? "第 \(idx + 1) 话" : ctitle,
                        index: idx + 1
                    ))
                }
            }
        }
        if chapters.isEmpty {
            chapters = [ChapterItem(id: albumId, title: title, index: 1)]
        }

        return AlbumDetail(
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

    func fetchCoverData(albumId: String) async throws -> Data {
        let cachedURL = coverCacheDir.appendingPathComponent("\(albumId).jpg")
        if let existing = try? Data(contentsOf: cachedURL), existing.count > 1024 {
            return existing
        }

        let domains = imageDomains()
        var lastError: Error = JMAPIError.missingData("封面加载失败")
        for domain in domains {
            for suffix in ["_3x4", ""] {
                guard let url = URL(string: "https://\(domain)/media/albums/\(albumId)\(suffix).jpg") else {
                    continue
                }
                var req = URLRequest(url: url)
                req.setValue("https://www.cdnhjk.net/", forHTTPHeaderField: "Referer")
                req.setValue(Self.apiUserAgent, forHTTPHeaderField: "User-Agent")
                do {
                    let (data, resp) = try await session.data(for: req)
                    if let http = resp as? HTTPURLResponse,
                       (200...299).contains(http.statusCode),
                       data.count > 2048 {
                        try? data.write(to: cachedURL, options: .atomic)
                        return data
                    }
                } catch {
                    lastError = error
                }
            }
        }
        throw lastError
    }

    func fetchPageData(photoId: String, imageName: String, scrambleId: Int) async throws -> Data {
        let chapterDir = pageCacheDir.appendingPathComponent(photoId, isDirectory: true)
        let cachedFile = chapterDir.appendingPathComponent("\(imageName).decoded.jpg")
        if let existing = try? Data(contentsOf: cachedFile), existing.count > 1024 {
            return existing
        }

        try? FileManager.default.createDirectory(at: chapterDir, withIntermediateDirectories: true)

        let domains = imageDomains()
        var lastError: Error = JMAPIError.missingData("页图加载失败")

        for domain in domains {
            guard let url = URL(string: "https://\(domain)/media/photos/\(photoId)/\(imageName)") else {
                continue
            }
            var req = URLRequest(url: url)
            req.setValue("https://www.cdnhjk.net/", forHTTPHeaderField: "Referer")
            req.setValue(Self.apiUserAgent, forHTTPHeaderField: "User-Agent")
            do {
                let (rawData, resp) = try await session.data(for: req)
                if let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   rawData.count > 512 {
                    let decoded = ImageDescrambler.descramble(
                        imageData: rawData,
                        photoId: photoId,
                        scrambleId: scrambleId,
                        filename: imageName
                    )
                    try? decoded.write(to: cachedFile, options: .atomic)
                    return decoded
                }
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
