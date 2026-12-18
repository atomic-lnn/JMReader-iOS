import Foundation
import UIKit

enum JMAPIError: LocalizedError {
    case invalidURL
    case badHTTPStatus(Int)
    case missingData(String)
    case apiBusinessError(Int, String)
    case authRequired(String)
    case allDomainsFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "无效的请求地址"
        case .badHTTPStatus(let code):
            return "接口返回 HTTP \(code)"
        case .missingData(let msg):
            return msg
        case .apiBusinessError(let code, let msg):
            return msg.isEmpty ? "接口错误 code=\(code)" : msg
        case .authRequired(let msg):
            return msg
        case .allDomainsFailed(let detail):
            return "全部接口域名均连接失败：\(detail)"
        }
    }
}

actor JMAPIClient {
    private let transfers = ImageTransferPool()

    func lowDataConnection() async -> Bool { await transfers.prefersLowData() }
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

    private static let preferredAPIKey = "jmreader.preferredAPIDomain"
    private static let preferredImageKey = "jmreader.preferredImageDomain"
    private static let domainCooldown: TimeInterval = 90

    private struct CacheBox<Value> {
        let value: Value
        let expiresAt: Date
        var isValid: Bool { Date() < expiresAt }
    }

    private struct APIRequestOutcome: @unchecked Sendable {
        let data: Data?
        let response: HTTPURLResponse?
        let domain: String?
        let error: Error?
        let isTerminal: Bool
    }

    private struct ImageFetchOutcome: @unchecked Sendable {
        let data: Data?
        let domain: String?
        let error: Error?
    }

    private struct DynamicDomainOutcome: @unchecked Sendable {
        let domains: [String]?
        let error: Error?
    }

    private var settings: AppSettings
    private let session: URLSession
    private var activeAppVersion: String = JMCrypto.defaultAppVersion
    private var dynamicAPIDomains: [String] = []
    private var dynamicImageDomains: [String] = []
    private var preferredAPIDomain: String?
    private var preferredImageDomain: String?
    private var failedAPIDomains: [String: Date] = [:]
    private var failedImageDomains: [String: Date] = [:]
    private var authAVS: String?
    private var authJWT: String?
    private var serverSettingCache: CacheBox<JMServerSetting>?
    private var scrambleCache: [String: Int] = [:]
    private var serverScrambleId: Int?
    private var serverScrambleIdFetchedAt: Date = .distantPast
    private var photoCache: [String: PhotoDetail] = [:]
    private var albumCache: [String: CacheBox<AlbumDetail>] = [:]
    private var promoteCache: CacheBox<[PromoteSection]>?
    private var rankingCache: [String: CacheBox<RankingResponse>] = [:]
    private var hotTagsCache: CacheBox<[String]>?
    private var tagBlocksCache: CacheBox<[TagBlock]>?
    private var searchCache: [String: CacheBox<SearchResponse>] = [:]
    private var tagSearchCache: [String: CacheBox<[AlbumSummary]>] = [:]
    private let coverCacheDir: URL
    private let pageCacheDir: URL

    init(
        settings: AppSettings,
        cacheRoot: URL,
        initialAuthAVS: String? = nil,
        initialAuthJWT: String? = nil,
        initialDynamicDomains: [String] = [],
        initialDynamicImageDomains: [String] = []
    ) {
        self.settings = settings
        self.session = Self.makeSession()
        self.coverCacheDir = cacheRoot.appendingPathComponent("covers", isDirectory: true)
        self.pageCacheDir = cacheRoot.appendingPathComponent("pages", isDirectory: true)
        let cleanAVS = initialAuthAVS?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanJWT = initialAuthJWT?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authAVS = (cleanAVS?.isEmpty == false) ? cleanAVS : nil
        self.authJWT = (cleanJWT?.isEmpty == false) ? cleanJWT : nil
        var seenAPI = Set<String>()
        self.dynamicAPIDomains = initialDynamicDomains
            .map { Self.sanitizeDomain($0) }
            .filter { !$0.isEmpty && seenAPI.insert($0).inserted }
        var seenImg = Set<String>()
        self.dynamicImageDomains = initialDynamicImageDomains
            .map { Self.sanitizeDomain($0) }
            .filter { !$0.isEmpty && seenImg.insert($0).inserted }
        let defaults = UserDefaults.standard
        let savedAPI = defaults.string(forKey: Self.preferredAPIKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedImage = defaults.string(forKey: Self.preferredImageKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.preferredAPIDomain = (savedAPI?.isEmpty == false) ? savedAPI : nil
        self.preferredImageDomain = (savedImage?.isEmpty == false) ? savedImage : nil
        try? FileManager.default.createDirectory(at: coverCacheDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: pageCacheDir, withIntermediateDirectories: true)
    }

    func updateSettings(_ newSettings: AppSettings) {
        if newSettings.apiDomains != settings.apiDomains {
            setPreferredAPIDomain(nil)
            failedAPIDomains.removeAll()
            self.promoteCache = nil
            self.rankingCache.removeAll()
            self.hotTagsCache = nil
            self.tagBlocksCache = nil
            self.searchCache.removeAll()
            self.tagSearchCache.removeAll()
        }
        if newSettings.imageDomains != settings.imageDomains {
            setPreferredImageDomain(nil)
            failedImageDomains.removeAll()
        }
        self.settings = newSettings
    }

    func setDynamicDomains(_ domains: [String]) {
        var seen = Set<String>()
        self.dynamicAPIDomains = domains.map { Self.sanitizeDomain($0) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    func setDynamicImageDomains(_ domains: [String]) {
        var seen = Set<String>()
        self.dynamicImageDomains = domains.map { Self.sanitizeDomain($0) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func sanitizeDomain(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func cleanDomain(_ raw: String) -> String {
        Self.sanitizeDomain(raw)
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 12
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        // 禁用系统按域名隔离的 Cookie 自动托管，由客户端在多域名轮询时显式注入 AVS Cookie
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }

    private func setPreferredAPIDomain(_ domain: String?) {
        let cleaned = domain?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (cleaned?.isEmpty == false) ? cleaned : nil
        preferredAPIDomain = value
        if let value {
            UserDefaults.standard.set(value, forKey: Self.preferredAPIKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.preferredAPIKey)
        }
    }

    private func setPreferredImageDomain(_ domain: String?) {
        let cleaned = domain?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (cleaned?.isEmpty == false) ? cleaned : nil
        preferredImageDomain = value
        if let value {
            UserDefaults.standard.set(value, forKey: Self.preferredImageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.preferredImageKey)
        }
    }

    private func markAPIDomainFailure(_ domain: String) {
        failedAPIDomains[domain] = Date().addingTimeInterval(Self.domainCooldown)
    }

    private func clearAPIDomainFailure(_ domain: String) {
        failedAPIDomains.removeValue(forKey: domain)
    }

    private static func isNotFoundError(_ error: Error) -> Bool {
        if case JMAPIError.badHTTPStatus(let code) = error, code == 404 {
            return true
        }
        return false
    }

    private static func mapAllDomainsError(_ error: Error) -> Error {
        if let urlErr = error as? URLError,
           urlErr.code == .secureConnectionFailed || urlErr.code == .serverCertificateUntrusted || urlErr.code == .cannotConnectToHost {
            return JMAPIError.allDomainsFailed("\(error.localizedDescription)（请确认已开启代理/VPN 并放行禁漫域名，或在「我的 → 线路测速」检查连通性）")
        }
        if let jmErr = error as? JMAPIError, case .allDomainsFailed = jmErr {
            return jmErr
        }
        return JMAPIError.allDomainsFailed(error.localizedDescription)
    }

    func setAuth(avs: String?, jwtToken: String?) {
        let cleanAVS = avs?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanJWT = jwtToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.authAVS = (cleanAVS?.isEmpty == false) ? cleanAVS : nil
        self.authJWT = (cleanJWT?.isEmpty == false) ? cleanJWT : nil
        clearUserScopedCaches()
    }

    func clearAuth() {
        self.authAVS = nil
        self.authJWT = nil
        clearUserScopedCaches()
    }

    func hasAuth() -> Bool {
        authAVS != nil
    }

    private func clearUserScopedCaches() {
        albumCache.removeAll()
        promoteCache = nil
        rankingCache.removeAll()
        searchCache.removeAll()
        tagSearchCache.removeAll()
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
        var list: [String]
        if !custom.isEmpty {
            list = custom
        } else if !dynamicImageDomains.isEmpty {
            var seen = Set<String>()
            list = (dynamicImageDomains + Self.defaultImageDomains).filter { seen.insert($0).inserted }
        } else {
            list = Self.defaultImageDomains
        }
        if let preferred = preferredImageDomain, let idx = list.firstIndex(of: preferred), idx > 0 {
            list.remove(at: idx)
            list.insert(preferred, at: 0)
        }
        return list
    }

    private func orderedAPIDomains() -> [String] {
        let all = apiDomains()
        let now = Date()
        var fresh: [String] = []
        var cooling: [String] = []
        for domain in all {
            if let until = failedAPIDomains[domain], until > now {
                cooling.append(domain)
            } else {
                fresh.append(domain)
            }
        }
        return fresh + cooling
    }

    private func orderedImageDomains() -> [String] {
        let all = imageDomains()
        let now = Date()
        var fresh: [String] = []
        var cooling: [String] = []
        for domain in all {
            if let until = failedImageDomains[domain], until > now {
                cooling.append(domain)
            } else {
                fresh.append(domain)
            }
        }
        return fresh + cooling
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

    func hasSavedPreferredImageDomain() -> Bool {
        preferredImageDomain != nil
    }

    func currentAppVersion() -> String {
        activeAppVersion
    }

    /// 调用禁漫官方 GET /setting，同步最新客户端版本号、动态图床域名（img_host）与全局 scramble_id
    @discardableResult
    func syncServerSetting(forceRefresh: Bool = false) async throws -> JMServerSetting {
        if !forceRefresh, let box = serverSettingCache, box.isValid {
            return box.value
        }
        let data = try await requestJSON(path: "/setting", includeAuth: false)
        let rawVersion = Self.asString(data["jm3_version"], default: Self.asString(data["version"]))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawVersion.isEmpty, JMCrypto.isVersion(rawVersion, newerThan: activeAppVersion) {
            activeAppVersion = rawVersion
        }

        var hosts: [String] = []
        var seen = Set<String>()
        func addHost(_ raw: String) {
            let cleaned = Self.sanitizeDomain(raw)
            if !cleaned.isEmpty, cleaned.contains("."), seen.insert(cleaned).inserted {
                hosts.append(cleaned)
            }
        }
        addHost(Self.asString(data["img_host"]))
        for extra in Self.asStringArray(data["img_hosts"] ?? data["cdn_list"]) {
            addHost(extra)
        }
        if !hosts.isEmpty {
            setDynamicImageDomains(hosts)
        }

        let sid = Self.asInt(data["scramble_id"])
        let parsedScrambleId: Int? = sid > 0 ? sid : nil
        if let parsedScrambleId {
            serverScrambleId = parsedScrambleId
            serverScrambleIdFetchedAt = Date()
        }

        let setting = JMServerSetting(
            appVersion: activeAppVersion,
            imageHosts: hosts,
            scrambleId: parsedScrambleId
        )
        serverSettingCache = CacheBox(value: setting, expiresAt: Date().addingTimeInterval(21600))
        return setting
    }

    func selectAPIDomain(_ domain: String) {
        let cleaned = cleanDomain(domain)
        if !cleaned.isEmpty {
            failedAPIDomains.removeValue(forKey: cleaned)
            setPreferredAPIDomain(cleaned)
        }
    }

    func selectImageDomain(_ domain: String) {
        let cleaned = cleanDomain(domain)
        if !cleaned.isEmpty {
            failedImageDomains.removeValue(forKey: cleaned)
            setPreferredImageDomain(cleaned)
        }
    }

    private func applyAPIProbeSuccess(domain: String) {
        failedAPIDomains.removeValue(forKey: domain)
        setPreferredAPIDomain(domain)
    }

    private func applyAPIProbeFailure(domain: String) {
        failedAPIDomains[domain] = Date().addingTimeInterval(Self.domainCooldown)
    }

    private func applyImageProbeSuccess(domain: String) {
        failedImageDomains.removeValue(forKey: domain)
        setPreferredImageDomain(domain)
    }

    private func applyImageProbeFailure(domain: String) {
        failedImageDomains[domain] = Date().addingTimeInterval(Self.domainCooldown)
    }

    /// 从上游动态域名配置中心并行竞速拉取并解密最新 API 域名列表
    func refreshDynamicDomains() async throws -> [String] {
        let urlSession = session
        let ua = Self.apiUserAgent
        let urls = Self.domainServerURLs.compactMap { URL(string: $0) }
        guard !urls.isEmpty else {
            throw JMAPIError.allDomainsFailed("动态域名配置获取失败")
        }

        let outcome: DynamicDomainOutcome = await withTaskGroup(of: DynamicDomainOutcome.self) { group in
            for url in urls {
                group.addTask {
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 5.0
                    req.setValue(ua, forHTTPHeaderField: "User-Agent")
                    do {
                        let (data, resp) = try await urlSession.data(for: req)
                        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                            throw JMAPIError.badHTTPStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
                        }
                        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
                            throw JMAPIError.missingData("动态域名返回为空")
                        }
                        let parsed = try JMCrypto.decryptDomainServerText(text)
                        guard !parsed.isEmpty else {
                            throw JMAPIError.missingData("动态域名配置为空")
                        }
                        return DynamicDomainOutcome(domains: parsed, error: nil)
                    } catch {
                        return DynamicDomainOutcome(domains: nil, error: error)
                    }
                }
            }
            var lastError: Error = JMAPIError.allDomainsFailed("动态域名配置获取失败")
            for await result in group {
                if result.domains != nil {
                    group.cancelAll()
                    return result
                }
            if let error = result.error {
                lastError = error
            }
            }
            return DynamicDomainOutcome(domains: nil, error: lastError)
        }

        guard let parsed = outcome.domains else {
            throw outcome.error ?? JMAPIError.allDomainsFailed("动态域名配置获取失败")
        }
        setDynamicDomains(parsed)
        if let cur = preferredAPIDomain, !parsed.contains(cur) {
            setPreferredAPIDomain(parsed.first)
        } else if preferredAPIDomain == nil, let first = parsed.first {
            setPreferredAPIDomain(first)
        }
        failedAPIDomains.removeAll()
        return parsed
    }

    /// 并行测试所有 API 节点延迟并自动优选最快可用节点
    func probeAPIDomains() async -> [DomainProbeResult] {
        let candidates = orderedAPIDomains()
        let urlSession = session
        let ua = Self.apiUserAgent
        let appVer = activeAppVersion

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
                    let (token, tokenparam) = JMCrypto.tokenAndParam(timestamp: ts, appVersion: appVer)
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 4.5
                    req.setValue(ua, forHTTPHeaderField: "user-agent")
                    req.setValue(token, forHTTPHeaderField: "token")
                    req.setValue(tokenparam, forHTTPHeaderField: "tokenparam")
                    do {
                        let (data, resp) = try await urlSession.data(for: req)
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        let ms = Int(Date().timeIntervalSince(start) * 1000)
                        // 校验返回体为合法 JM 协议 JSON，防止 DNS 污染/WAF 200 HTML 误判为最快节点
                        let validJM: Bool = {
                            guard (200...299).contains(code),
                                  let root = JMCrypto.extractJSONObject(from: data),
                                  Self.asInt(root["code"]) == 200,
                                  let encoded = root["data"] as? String,
                                  !encoded.isEmpty else { return false }
                            return (try? JMCrypto.decryptResponseData(encoded, timestamp: ts)) != nil
                        }()
                        return DomainProbeResult(domain: domain, isImage: false, latencyMs: validJM ? ms : nil, reachable: validJM)
                    } catch {
                        return DomainProbeResult(domain: domain, isImage: false, latencyMs: nil, reachable: false)
                    }
                }
            }
            var arr: [DomainProbeResult] = []
            var bestLatency = Int.max
            for await r in group {
                arr.append(r)
                if r.reachable {
                    let ms = r.latencyMs ?? Int.max
                    if ms < bestLatency {
                        bestLatency = ms
                        self.applyAPIProbeSuccess(domain: r.domain)
                    }
                } else {
                    self.applyAPIProbeFailure(domain: r.domain)
                }
            }
            return arr
        }

        let sorted = results.sorted { a, b in
            if a.reachable != b.reachable { return a.reachable }
            return (a.latencyMs ?? Int.max) < (b.latencyMs ?? Int.max)
        }
        if let fastest = sorted.first, fastest.reachable {
            applyAPIProbeSuccess(domain: fastest.domain)
        }
        return sorted
    }

    /// 并行测试所有图片 CDN 延迟并自动优选最快节点
    func probeImageDomains() async -> [DomainProbeResult] {
        let candidates = orderedImageDomains()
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
            var bestLatency = Int.max
            for await r in group {
                arr.append(r)
                if r.reachable {
                    let ms = r.latencyMs ?? Int.max
                    if ms < bestLatency {
                        bestLatency = ms
                        self.applyImageProbeSuccess(domain: r.domain)
                    }
                } else {
                    self.applyImageProbeFailure(domain: r.domain)
                }
            }
            return arr
        }

        let sorted = results.sorted { a, b in
            if a.reachable != b.reachable { return a.reachable }
            return (a.latencyMs ?? Int.max) < (b.latencyMs ?? Int.max)
        }
        if let fastest = sorted.first, fastest.reachable {
            applyImageProbeSuccess(domain: fastest.domain)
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
        method: String = "GET",
        formBody: [String: String]? = nil,
        includeAuth: Bool = true,
        retryDomains: Bool = true,
        secret: String = JMCrypto.tokenSecret
    ) async throws -> [String: Any] {
        let (dict, _) = try await requestJSONWithResponse(
            path: path,
            query: query,
            method: method,
            formBody: formBody,
            includeAuth: includeAuth,
            retryDomains: retryDomains,
            secret: secret
        )
        return dict
    }

    private func requestJSONWithResponse(
        path: String,
        query: [String: String] = [:],
        method: String = "GET",
        formBody: [String: String]? = nil,
        includeAuth: Bool = true,
        retryDomains: Bool = true,
        secret: String = JMCrypto.tokenSecret
    ) async throws -> ([String: Any], HTTPURLResponse) {
        // 非幂等写操作虽不自动多节点并发重试，但仍应优先避开已冷却的故障节点
        let domains = Array(orderedAPIDomains().prefix(retryDomains ? 6 : 1))
        guard let firstDomain = domains.first else {
            throw JMAPIError.allDomainsFailed("无可用域名")
        }

        let appVer = activeAppVersion
        if !retryDomains || domains.count == 1 {
            do {
                let (plainData, http) = try await Self.performAPIRequest(
                    domain: firstDomain,
                    path: path,
                    query: query,
                    method: method,
                    formBody: formBody,
                    includeAuth: includeAuth,
                    secret: secret,
                    appVersion: appVer,
                    session: session,
                    authAVS: authAVS,
                    authJWT: authJWT,
                    timeout: 8.0
                )
                clearAPIDomainFailure(firstDomain)
                if firstDomain != preferredAPIDomain {
                    setPreferredAPIDomain(firstDomain)
                }
                return (try Self.parseJSONObject(plainData), http)
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                throw CancellationError()
            } catch let apiErr as JMAPIError {
                switch apiErr {
                case .apiBusinessError, .authRequired:
                    throw apiErr
                default:
                    if !Self.isNotFoundError(apiErr) {
                        markAPIDomainFailure(firstDomain)
                    }
                    throw Self.mapAllDomainsError(apiErr)
                }
            } catch {
                markAPIDomainFailure(firstDomain)
                throw Self.mapAllDomainsError(error)
            }
        }

        let staggerNs: UInt64 = 450_000_000
        let attemptTimeout: TimeInterval = 8.0
        let urlSession = session
        let currentAVS = authAVS
        let currentJWT = authJWT

        let outcome = await withTaskGroup(of: APIRequestOutcome.self) { group in
            for (idx, domain) in domains.enumerated() {
                group.addTask {
                    if idx > 0 {
                        do {
                            try await Task.sleep(nanoseconds: UInt64(idx) * staggerNs)
                        } catch {
                            return APIRequestOutcome(
                                data: nil,
                                response: nil,
                                domain: nil,
                                error: CancellationError(),
                                isTerminal: true
                            )
                        }
                    }
                    do {
                        let res = try await Self.performAPIRequest(
                            domain: domain,
                            path: path,
                            query: query,
                            method: method,
                            formBody: formBody,
                            includeAuth: includeAuth,
                            secret: secret,
                            appVersion: appVer,
                            session: urlSession,
                            authAVS: currentAVS,
                            authJWT: currentJWT,
                            timeout: attemptTimeout
                        )
                        return APIRequestOutcome(
                            data: res.0,
                            response: res.1,
                            domain: domain,
                            error: nil,
                            isTerminal: false
                        )
                    } catch is CancellationError {
                        return APIRequestOutcome(
                            data: nil,
                            response: nil,
                            domain: nil,
                            error: CancellationError(),
                            isTerminal: true
                        )
                    } catch let urlErr as URLError where urlErr.code == .cancelled {
                        return APIRequestOutcome(
                            data: nil,
                            response: nil,
                            domain: nil,
                            error: CancellationError(),
                            isTerminal: true
                        )
                    } catch let apiErr as JMAPIError {
                        switch apiErr {
                        case .apiBusinessError, .authRequired:
                            return APIRequestOutcome(
                                data: nil,
                                response: nil,
                                domain: domain,
                                error: apiErr,
                                isTerminal: true
                            )
                        default:
                            return APIRequestOutcome(
                                data: nil,
                                response: nil,
                                domain: domain,
                                error: apiErr,
                                isTerminal: false
                            )
                        }
                    } catch {
                        return APIRequestOutcome(
                            data: nil,
                            response: nil,
                            domain: domain,
                            error: error,
                            isTerminal: false
                        )
                    }
                }
            }

            var lastError: Error = JMAPIError.allDomainsFailed("无可用域名")
            for await result in group {
                if result.data != nil, let response = result.response, let domain = result.domain {
                    group.cancelAll()
                    self.clearAPIDomainFailure(domain)
                    self.setPreferredAPIDomain(domain)
                    return result
                }
                if result.isTerminal, let error = result.error {
                    group.cancelAll()
                    return result
                }
                if result.data != nil, result.response == nil || result.domain == nil {
                    group.cancelAll()
                    return APIRequestOutcome(
                        data: nil,
                        response: nil,
                        domain: nil,
                        error: JMAPIError.missingData("接口返回无效"),
                        isTerminal: true
                    )
                }
                if let domain = result.domain, let error = result.error, !result.isTerminal {
                    if !Self.isNotFoundError(error) {
                        self.markAPIDomainFailure(domain)
                    }
                    lastError = error
                }
            }
            return APIRequestOutcome(
                data: nil,
                response: nil,
                domain: nil,
                error: lastError,
                isTerminal: false
            )
        }

        guard let data = outcome.data, let response = outcome.response else {
            let error = outcome.error ?? JMAPIError.allDomainsFailed("无可用域名")
            if error is CancellationError {
                throw CancellationError()
            }
            throw outcome.isTerminal ? error : Self.mapAllDomainsError(error)
        }
        return (try Self.parseJSONObject(data), response)
    }

    private static func performAPIRequest(
        domain: String,
        path: String,
        query: [String: String],
        method: String,
        formBody: [String: String]?,
        includeAuth: Bool,
        secret: String,
        appVersion: String,
        session: URLSession,
        authAVS: String?,
        authJWT: String?,
        timeout: TimeInterval
    ) async throws -> (Data, HTTPURLResponse) {
        let ts = Int(Date().timeIntervalSince1970)
        let (token, tokenparam) = JMCrypto.tokenAndParam(timestamp: ts, appVersion: appVersion, secret: secret)
        guard let url = buildURL(domain: domain, path: path, query: query) else {
            throw JMAPIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue(apiUserAgent, forHTTPHeaderField: "user-agent")
        req.setValue("gzip, deflate", forHTTPHeaderField: "Accept-Encoding")
        req.setValue(token, forHTTPHeaderField: "token")
        req.setValue(tokenparam, forHTTPHeaderField: "tokenparam")

        if includeAuth {
            if let avs = authAVS, !avs.isEmpty {
                req.setValue("AVS=\(avs)", forHTTPHeaderField: "Cookie")
            }
            if let jwt = authJWT, !jwt.isEmpty, path != "/login" {
                req.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
            }
        }

        if let formBody {
            req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = Self.formURLEncoded(formBody).data(using: .utf8)
        }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw JMAPIError.badHTTPStatus(0)
        }
        guard (200...299).contains(http.statusCode) else {
            let serverErrMsg: String = {
                guard let errRoot = JMCrypto.extractJSONObject(from: data) else { return "" }
                return asString(errRoot["errorMsg"]).trimmingCharacters(in: .whitespacesAndNewlines)
            }()
            if http.statusCode == 401 {
                if path == "/login" {
                    throw JMAPIError.apiBusinessError(401, serverErrMsg.isEmpty ? "账号或密码错误" : serverErrMsg)
                }
                throw JMAPIError.authRequired(serverErrMsg.isEmpty ? "登录状态已过期，请重新登录" : serverErrMsg)
            }
            if !serverErrMsg.isEmpty {
                throw JMAPIError.apiBusinessError(http.statusCode, serverErrMsg)
            }
            throw JMAPIError.badHTTPStatus(http.statusCode)
        }

        guard let root = JMCrypto.extractJSONObject(from: data) else {
            throw JMAPIError.missingData("接口返回的不是合法 JSON")
        }

        let code = asInt(root["code"])
        if code != 200 {
            let errMsg = asString(root["errorMsg"])
            if code == 401 {
                throw JMAPIError.authRequired(errMsg.isEmpty ? "请先登录禁漫账号" : errMsg)
            }
            throw JMAPIError.apiBusinessError(code, errMsg)
        }

        guard let encoded = root["data"] as? String, !encoded.isEmpty else {
            let errMsg = asString(root["errorMsg"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !errMsg.isEmpty {
                throw JMAPIError.apiBusinessError(code, errMsg)
            }
            throw JMAPIError.missingData("接口未返回有效 data 字段")
        }

        let plainData = try JMCrypto.decryptResponseData(encoded, timestamp: ts)
        return (plainData, http)
    }

    private static func parseJSONObject(_ plainData: Data) throws -> [String: Any] {
        let obj = try JSONSerialization.jsonObject(with: plainData)
        if let dict = obj as? [String: Any] {
            return dict
        }
        return ["content": obj]
    }

    private static func formURLEncoded(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params.keys.sorted().map { key in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = (params[key] ?? "").addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }

    private static func extractAVSFromHeaders(_ http: HTTPURLResponse) -> String? {
        for (k, v) in http.allHeaderFields {
            guard String(describing: k).lowercased() == "set-cookie" else { continue }
            let raw = String(describing: v)
            if let range = raw.range(of: #"AVS=([^;,\s]+)"#, options: .regularExpression) {
                let token = String(raw[range]).replacingOccurrences(of: "AVS=", with: "")
                if !token.isEmpty { return token }
            }
        }
        return nil
    }

    // MARK: - Official JM Account Auth & User Endpoints

    func login(
        username: String,
        password: String
    ) async throws -> (profile: JMUserProfile, avs: String, jwtToken: String?) {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !password.isEmpty else {
            throw JMAPIError.missingData("请输入账号和密码")
        }

        // 登录请求严格不携带旧 AVS / Authorization，避免服务端回吐过期会话
        let (data, http) = try await requestJSONWithResponse(
            path: "/login",
            method: "POST",
            formBody: [
                "username": user,
                "password": password,
            ],
            includeAuth: false,
            retryDomains: true
        )

        let avsFromBody = Self.asString(data["s"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let avs = avsFromBody.isEmpty ? (Self.extractAVSFromHeaders(http) ?? "") : avsFromBody
        guard !avs.isEmpty else {
            let msg = Self.asString(data["message"])
            throw JMAPIError.missingData(msg.isEmpty ? "登录失败：服务端未返回有效会话凭证" : msg)
        }

        let jwtRaw = Self.asString(data["jwttoken"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let jwt = jwtRaw.isEmpty ? nil : jwtRaw

        let profile = JMUserProfile(
            uid: Self.asString(data["uid"]),
            username: Self.asString(data["username"], default: user),
            nickname: Self.asString(data["fname"]),
            email: Self.asString(data["email"]),
            photo: Self.asString(data["photo"]),
            level: Self.asInt(data["level"], default: 1),
            levelName: Self.asString(data["level_name"]),
            coin: Self.asInt(data["coin"]),
            exp: Self.asString(data["exp"]),
            nextLevelExp: Self.asInt(data["nextLevelExp"]),
            expPercent: Self.asInt(data["expPercent"]),
            albumFavorites: Self.asInt(data["album_favorites"]),
            albumFavoritesMax: Self.asInt(data["album_favorites_max"]),
            loggedInAt: Date().timeIntervalSince1970,
            isAVSOnly: false
        )

        setAuth(avs: avs, jwtToken: jwt)
        return (profile, avs, jwt)
    }

    func loginWithAVS(_ rawInput: String) async throws -> (profile: JMUserProfile, avs: String) {
        var cleaned = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = cleaned.range(of: #"AVS=([^;,\s]+)"#, options: .regularExpression) {
            cleaned = String(cleaned[range]).replacingOccurrences(of: "AVS=", with: "")
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ";\"' "))
        guard !cleaned.isEmpty else {
            throw JMAPIError.missingData("请输入有效的 AVS Cookie 值")
        }

        let prevAVS = authAVS
        let prevJWT = authJWT
        setAuth(avs: cleaned, jwtToken: nil)

        do {
            let favPage = try await favoriteFolder(page: 1, folderId: "0", order: .favoriteTime)
            let profile = JMUserProfile(
                uid: "",
                username: "AVS 会话用户",
                nickname: "AVS 会话用户",
                email: "",
                photo: "",
                level: 0,
                levelName: "Cookie 登录",
                coin: 0,
                exp: "",
                nextLevelExp: 0,
                expPercent: 0,
                albumFavorites: favPage.total,
                albumFavoritesMax: 0,
                loggedInAt: Date().timeIntervalSince1970,
                isAVSOnly: true
            )
            return (profile, cleaned)
        } catch {
            setAuth(avs: prevAVS, jwtToken: prevJWT)
            throw JMAPIError.authRequired("AVS 无效或已过期：\(error.localizedDescription)")
        }
    }

    func favoriteFolder(
        page: Int = 1,
        folderId: String = "0",
        order: JMFavoriteOrder = .favoriteTime
    ) async throws -> JMFavoritePage {
        guard authAVS != nil else {
            throw JMAPIError.authRequired("请先登录禁漫账号")
        }
        let data = try await requestJSON(
            path: "/favorite",
            query: [
                "page": String(max(1, page)),
                "folder_id": folderId.isEmpty ? "0" : folderId,
                "o": order.rawValue,
            ],
            includeAuth: true
        )
        let items = Self.parseSummaryList(data["list"] ?? data["content"])
        let total = Self.asInt(data["total"], default: items.count)

        var folders: [JMFavoriteFolder] = [JMFavoriteFolder(id: "0", name: "全部收藏")]
        var seen = Set<String>(["0"])
        if let rawFolders = data["folder_list"] as? [[String: Any]] {
            for row in rawFolders {
                let fid = Self.asString(row["FID"], default: Self.asString(row["0"]))
                let name = Self.asString(row["name"], default: Self.asString(row["2"]))
                if !fid.isEmpty && seen.insert(fid).inserted {
                    folders.append(JMFavoriteFolder(id: fid, name: name.isEmpty ? "收藏夹 \(fid)" : name))
                }
            }
        }
        return JMFavoritePage(items: items, folders: folders, total: total, page: max(1, page))
    }

    func toggleCloudFavorite(albumId: String) async throws -> (added: Bool, message: String) {
        guard authAVS != nil else {
            throw JMAPIError.authRequired("请先登录禁漫账号")
        }
        // 非幂等 Toggle 写操作禁用自动多域名重试，避免超时重发导致二次翻转
        let data = try await requestJSON(
            path: "/favorite",
            method: "POST",
            formBody: ["aid": albumId],
            includeAuth: true,
            retryDomains: false
        )
        let status = Self.asString(data["status"]).lowercased()
        let typeStr = Self.asString(data["type"]).lowercased()
        let msg = Self.asString(data["msg"])
        if !status.isEmpty && status != "ok" && status != "success" {
            throw JMAPIError.apiBusinessError(400, msg.isEmpty ? "云端收藏操作失败" : msg)
        }
        let added: Bool
        if typeStr == "add" {
            added = true
        } else if typeStr == "remove" || typeStr == "del" {
            added = false
        } else {
            let isRemoved = msg.contains("移除") || msg.contains("刪除") || msg.contains("删除") || msg.contains("取消")
            added = !isRemoved
        }
        albumCache.removeValue(forKey: albumId)
        return (added, msg.isEmpty ? (added ? "已加入云端收藏" : "已移出云端收藏") : msg)
    }

    func createFavoriteFolder(name: String) async throws -> String {
        guard authAVS != nil else { throw JMAPIError.authRequired("请先登录禁漫账号") }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw JMAPIError.missingData("收藏夹名称不能为空") }
        let data = try await requestJSON(
            path: "/favorite_folder",
            method: "POST",
            formBody: ["type": "add", "folder_name": trimmed],
            includeAuth: true,
            retryDomains: false
        )
        let status = Self.asString(data["status"]).lowercased()
        let msg = Self.asString(data["msg"])
        if !status.isEmpty && status != "ok" && status != "success" {
            throw JMAPIError.apiBusinessError(400, msg.isEmpty ? "新建收藏夹失败" : msg)
        }
        return msg.isEmpty ? "已创建收藏夹「\(trimmed)」" : msg
    }

    func renameFavoriteFolder(folderId: String, name: String) async throws -> String {
        guard authAVS != nil else { throw JMAPIError.authRequired("请先登录禁漫账号") }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw JMAPIError.missingData("收藏夹名称不能为空") }
        let data = try await requestJSON(
            path: "/favorite_folder",
            method: "POST",
            formBody: ["type": "edit", "folder_id": folderId, "folder_name": trimmed],
            includeAuth: true,
            retryDomains: false
        )
        let status = Self.asString(data["status"]).lowercased()
        let msg = Self.asString(data["msg"])
        if !status.isEmpty && status != "ok" && status != "success" {
            throw JMAPIError.apiBusinessError(400, msg.isEmpty ? "重命名失败" : msg)
        }
        return msg.isEmpty ? "已重命名为「\(trimmed)」" : msg
    }

    func deleteFavoriteFolder(folderId: String) async throws -> String {
        guard authAVS != nil else { throw JMAPIError.authRequired("请先登录禁漫账号") }
        let data = try await requestJSON(
            path: "/favorite_folder",
            method: "POST",
            formBody: ["type": "del", "folder_id": folderId],
            includeAuth: true,
            retryDomains: false
        )
        let status = Self.asString(data["status"]).lowercased()
        let msg = Self.asString(data["msg"])
        if !status.isEmpty && status != "ok" && status != "success" {
            throw JMAPIError.apiBusinessError(400, msg.isEmpty ? "删除失败（请先清空该收藏夹）" : msg)
        }
        return msg.isEmpty ? "已删除收藏夹" : msg
    }

    func moveFavoriteAlbum(albumId: String, folderId: String) async throws -> String {
        guard authAVS != nil else { throw JMAPIError.authRequired("请先登录禁漫账号") }
        guard !folderId.isEmpty && folderId != "0" else {
            throw JMAPIError.missingData("请选择一个自定义收藏夹")
        }
        let data = try await requestJSON(
            path: "/favorite_folder",
            method: "POST",
            formBody: ["type": "move", "folder_id": folderId, "aid": albumId],
            includeAuth: true,
            retryDomains: false
        )
        let status = Self.asString(data["status"]).lowercased()
        let msg = Self.asString(data["msg"])
        if !status.isEmpty && status != "ok" && status != "success" {
            throw JMAPIError.apiBusinessError(400, msg.isEmpty ? "移动收藏失败" : msg)
        }
        return msg.isEmpty ? "已移入目标收藏夹" : msg
    }

    func likeAlbum(id: String) async throws -> String {
        guard authAVS != nil else { throw JMAPIError.authRequired("请先登录禁漫账号") }
        let data = try await requestJSON(
            path: "/like",
            method: "POST",
            formBody: ["id": id],
            includeAuth: true,
            retryDomains: false
        )
        let status = Self.asString(data["status"]).lowercased()
        let msg = Self.asString(data["msg"])
        if !status.isEmpty && status != "ok" && status != "success" {
            throw JMAPIError.apiBusinessError(400, msg.isEmpty ? "点赞失败" : msg)
        }
        albumCache.removeValue(forKey: id)
        return msg.isEmpty ? "已点赞爱心" : msg
    }

    func dailyCheckin(userId: String) async throws -> JMDailyCheckinResult {
        guard authAVS != nil else { throw JMAPIError.authRequired("请先登录禁漫账号") }
        guard !userId.isEmpty else {
            throw JMAPIError.missingData("AVS 单独登录缺少 UID，请使用账号密码登录以支持每日签到")
        }
        let dailyInfo = try await requestJSON(
            path: "/daily",
            query: ["user_id": userId],
            includeAuth: true
        )
        let dailyId = Self.asString(dailyInfo["daily_id"])
        guard !dailyId.isEmpty else {
            throw JMAPIError.missingData("获取签到任务 ID 失败")
        }
        let res = try await requestJSON(
            path: "/daily_chk",
            method: "POST",
            formBody: ["user_id": userId, "daily_id": dailyId],
            includeAuth: true,
            retryDomains: false
        )
        let msg = Self.asString(res["msg"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let status = Self.asString(res["status"]).lowercased()
        let already = msg.contains("已經簽到") || msg.contains("已经签到") || msg.contains("已簽到") || msg.contains("已签到")
        if already {
            return JMDailyCheckinResult(
                alreadyCheckedIn: true,
                message: msg.isEmpty ? "今天已经签到过了" : msg
            )
        }
        let succeeded = msg.contains("Jcoin") || msg.contains("EXP") || msg.contains("成功") || status == "ok" || status == "success"
        guard succeeded else {
            throw JMAPIError.apiBusinessError(400, msg.isEmpty ? "签到失败，请稍后重试" : msg)
        }
        return JMDailyCheckinResult(
            alreadyCheckedIn: false,
            message: msg.isEmpty ? "每日签到成功" : msg
        )
    }

    func cloudWatchList(page: Int = 1) async throws -> (items: [AlbumSummary], total: Int) {
        guard authAVS != nil else { throw JMAPIError.authRequired("请先登录禁漫账号") }
        let data = try await requestJSON(
            path: "/watch_list",
            query: ["page": String(max(1, page))],
            includeAuth: true
        )
        let items = Self.parseSummaryList(data["list"] ?? data["content"])
        let total = Self.asInt(data["total"], default: items.count)
        return (items, total)
    }

    /// 获取作品评论列表（GET /forum?mode=manhua&aid=<albumId>&page=<page>）
    func albumComments(albumId: String, page: Int = 1) async throws -> JMForumPage {
        let aid = albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !aid.isEmpty else {
            return JMForumPage(items: [], total: 0, page: max(1, page))
        }
        let data = try await requestJSON(
            path: "/forum",
            query: [
                "mode": "manhua",
                "aid": aid,
                "page": String(max(1, page)),
            ],
            includeAuth: true
        )
        let rawList = (data["list"] as? [[String: Any]]) ?? (data["content"] as? [[String: Any]]) ?? []
        var comments: [JMForumComment] = []
        comments.reserveCapacity(rawList.count)
        for row in rawList {
            let cid = Self.asString(row["CID"], default: Self.asString(row["id"]))
            let content = Self.asString(row["content"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { continue }
            let username = Self.asString(row["username"])
            let nickname = Self.asString(row["nickname"], default: username)
            comments.append(JMForumComment(
                id: cid.isEmpty ? "\(aid)-\(page)-\(comments.count)" : cid,
                username: username,
                nickname: nickname.isEmpty ? "禁漫用户" : nickname,
                avatar: Self.asString(row["photo"]),
                content: content,
                addtime: Self.asString(row["addtime"]),
                likes: Self.asInt(row["likes"])
            ))
        }
        let total = Self.asInt(data["total"], default: comments.count)
        return JMForumPage(items: comments, total: total, page: max(1, page))
    }

    private func requestText(
        path: String,
        query: [String: String] = [:],
        secret: String = JMCrypto.scrambleTokenSecret
    ) async throws -> String {
        let domains = Array(orderedAPIDomains().prefix(6))
        guard !domains.isEmpty else {
            throw JMAPIError.allDomainsFailed("无可用域名")
        }
        let staggerNs: UInt64 = 450_000_000
        let attemptTimeout: TimeInterval = 6.0
        let urlSession = session
        let ua = Self.apiUserAgent
        let appVer = activeAppVersion
        let currentAVS = authAVS

        let outcome: (text: String, domain: String)? = await withTaskGroup(of: (text: String, domain: String)?.self) { group in
            for (idx, domain) in domains.enumerated() {
                group.addTask {
                    if idx > 0 {
                        do {
                            try await Task.sleep(nanoseconds: UInt64(idx) * staggerNs)
                        } catch {
                            return nil
                        }
                    }
                    if Task.isCancelled { return nil }
                    do {
                        let ts = Int(Date().timeIntervalSince1970)
                        let (token, tokenparam) = JMCrypto.tokenAndParam(timestamp: ts, appVersion: appVer, secret: secret)
                        guard let url = Self.buildURL(domain: domain, path: path, query: query) else {
                            return nil
                        }
                        var req = URLRequest(url: url)
                        req.httpMethod = "GET"
                        req.timeoutInterval = attemptTimeout
                        req.setValue(ua, forHTTPHeaderField: "user-agent")
                        req.setValue(token, forHTTPHeaderField: "token")
                        req.setValue(tokenparam, forHTTPHeaderField: "tokenparam")
                        if let avs = currentAVS, !avs.isEmpty {
                            req.setValue("AVS=\(avs)", forHTTPHeaderField: "Cookie")
                        }
                        let (data, resp) = try await urlSession.data(for: req)
                        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                            return nil
                        }
                        return (text: String(data: data, encoding: .utf8) ?? "", domain: domain)
                    } catch {
                        return nil
                    }
                }
            }
            for await result in group {
                if let result {
                    group.cancelAll()
                    return result
                }
            }
            return nil
        }

        if Task.isCancelled {
            throw CancellationError()
        }
        guard let outcome else {
            throw JMAPIError.allDomainsFailed("文本接口请求失败")
        }
        clearAPIDomainFailure(outcome.domain)
        if outcome.domain != preferredAPIDomain {
            setPreferredAPIDomain(outcome.domain)
        }
        return outcome.text
    }

    private static func buildURL(domain: String, path: String, query: [String: String]) -> URL? {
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

        // 中文简繁双轨并发搜索并按作品 ID 合并去重，保留真实错误信息避免全部失败时二次重跑全套域名超时
        let outcomes: [(idx: Int, result: Result<SearchResponse, Error>)] = await withTaskGroup(
            of: (Int, Result<SearchResponse, Error>).self
        ) { group in
            for (idx, variant) in variants.enumerated() {
                group.addTask {
                    do {
                        let resp = try await self.searchSingleVariant(
                            keyword: variant,
                            page: page,
                            order: order,
                            serverOrder: serverOrder,
                            scope: scope,
                            timeRange: timeRange,
                            localFavoriteIds: localFavoriteIds
                        )
                        return (idx, .success(resp))
                    } catch {
                        return (idx, .failure(error))
                    }
                }
            }
            var collected: [(Int, Result<SearchResponse, Error>)] = []
            for await entry in group {
                collected.append(entry)
            }
            return collected.sorted { $0.0 < $1.0 }
        }

        try Task.checkCancellation()

        var results: [(idx: Int, resp: SearchResponse)] = []
        var terminalError: Error? = nil
        var firstError: Error? = nil
        for entry in outcomes {
            switch entry.result {
            case .success(let resp):
                results.append((entry.idx, resp))
            case .failure(let err):
                if err is CancellationError {
                    throw CancellationError()
                }
                if firstError == nil { firstError = err }
                if let jmErr = err as? JMAPIError {
                    switch jmErr {
                    case .authRequired, .apiBusinessError:
                        if terminalError == nil { terminalError = jmErr }
                    default:
                        break
                    }
                }
            }
        }

        guard !results.isEmpty else {
            throw terminalError ?? firstError ?? JMAPIError.allDomainsFailed("搜索失败")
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
        let works = Self.asStringArray(data["works"])
        let actors = Self.asStringArray(data["actors"])
        let relatedAlbums = Self.parseSummaryList(data["related_list"])
        let desc = Self.asString(data["description"])
        let pageCount = Self.asInt(data["total_photos"])
        let views = Self.asString(data["total_views"])
        let likes = Self.asString(data["likes"])
        let commentCount = Self.asInt(data["comment_total"])
        let isFavorite = Self.asBool(data["is_favorite"])
        let isLiked = Self.asBool(data["liked"])

        var chapters: [ChapterItem] = []
        var seenChapterIds = Set<String>()
        if let series = data["series"] as? [[String: Any]], !series.isEmpty {
            for row in series {
                let cid = Self.asString(row["id"])
                guard !cid.isEmpty, seenChapterIds.insert(cid).inserted else { continue }
                let ctitle = Self.asString(row["name"]).trimmingCharacters(in: .whitespacesAndNewlines)
                let sortLabel = Self.asString(row["sort"]).trimmingCharacters(in: .whitespacesAndNewlines)
                let nextIndex = chapters.count + 1
                let fallbackTitle = sortLabel.isEmpty ? "第 \(nextIndex) 话" : "第 \(sortLabel) 话"
                chapters.append(ChapterItem(
                    id: cid,
                    title: ctitle.isEmpty ? fallbackTitle : ctitle,
                    index: nextIndex
                ))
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
            chapters: chapters,
            works: works,
            actors: actors,
            relatedAlbums: relatedAlbums,
            commentCount: commentCount,
            isFavorite: isFavorite,
            isLiked: isLiked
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
        let chapterTask = Task { try await requestJSON(path: "/chapter", query: ["id": pid]) }
        let scrambleTask = Task { await fetchScrambleId(photoId: pid) }
        let data = try await chapterTask.value
        let images = Self.asStringArray(data["images"])
        guard !images.isEmpty else { throw JMAPIError.missingData("未获取到章节图片，请重试") }
        let title = Self.asString(data["name"])
        let scrambleId = await scrambleTask.value
        let domain = imageDomains().first ?? Self.defaultImageDomains[0]

        let detail = PhotoDetail(
            id: pid,
            title: title,
            imageNames: images,
            scrambleId: scrambleId,
            imageDomain: domain
        )
        if photoCache.count >= 120 {
            photoCache.removeAll()
        }
        photoCache[pid] = detail
        return detail
    }

    private func fetchScrambleId(photoId: String) async -> Int {
        if let cached = scrambleCache[photoId] {
            return cached
        }
        let now = Date()
        if let known = serverScrambleId, now.timeIntervalSince(serverScrambleIdFetchedAt) < 21600 {
            if scrambleCache.count >= 200 { scrambleCache.removeAll() }
            scrambleCache[photoId] = known
            return known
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
                serverScrambleId = parsed
                serverScrambleIdFetchedAt = Date()
                if scrambleCache.count >= 200 { scrambleCache.removeAll() }
                scrambleCache[photoId] = parsed
                return parsed
            }
        }
        // 请求失败时仅返回兜底值而不永久写入缓存，便于下次重试恢复正确切片
        return ImageDescrambler.scramble220980
    }

    // MARK: - Images (Cover & Descrambled Page)

    private static func makeImageRequest(
        url: URL,
        refDomain: String,
        userAgent: String,
        timeout: TimeInterval
    ) -> URLRequest {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue("https://\(refDomain)/", forHTTPHeaderField: "Referer")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("com.JMComic3.app", forHTTPHeaderField: "X-Requested-With")
        req.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        return req
    }

    private func markImageDomainFailure(_ domain: String) {
        failedImageDomains[domain] = Date().addingTimeInterval(Self.domainCooldown)
    }

    private func clearImageDomainFailure(_ domain: String) {
        failedImageDomains.removeValue(forKey: domain)
    }

    /// 多图床域名错峰竞速：首选域名延迟超过 0.75s 未返回时自动并行启动下一个域名，首个成功结果胜出并取消其余请求。
    private func fetchImageWithFailover(
        candidates: [(domain: String, urls: [URL])],
        minBytes: Int
    ) async throws -> (data: Data, domain: String) {
        guard !candidates.isEmpty else {
            throw JMAPIError.missingData("图片加载失败")
        }

        // 仅让两条线路同时竞争。流量受限时只串行回退。
        let width = await transfers.prefersLowData() ? 1 : 2
        var failure: Error = JMAPIError.missingData("没有可用的图片线路")
        for start in stride(from: 0, to: candidates.count, by: width) {
            try Task.checkCancellation()
            do {
                return try await raceImages(Array(candidates[start..<min(start + width, candidates.count)]), minBytes: minBytes)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = error
            }
        }
        throw failure
    }

    private func raceImages(_ candidates: [(domain: String, urls: [URL])], minBytes: Int) async throws -> (data: Data, domain: String) {
        let staggerNs: UInt64 = 750_000_000
        let attemptTimeout: TimeInterval = 6.0
        let urlSession = session
        let ua = Self.apiUserAgent
        let refDomain = preferredAPIDomain ?? Self.defaultAPIDomains[0]

        let outcome = await withTaskGroup(of: ImageFetchOutcome.self) { group in
            for (idx, candidate) in candidates.enumerated() {
                group.addTask {
                    if idx > 0 {
                        do {
                            try await Task.sleep(nanoseconds: UInt64(idx) * staggerNs)
                        } catch {
                            return ImageFetchOutcome(
                                data: nil,
                                domain: candidate.domain,
                                error: CancellationError()
                            )
                        }
                    }

                    var lastError: Error = JMAPIError.missingData("图片加载失败")
                    for (urlIdx, url) in candidate.urls.enumerated() {
                        if Task.isCancelled {
                            return ImageFetchOutcome(
                                data: nil,
                                domain: candidate.domain,
                                error: CancellationError()
                            )
                        }
                        let req = Self.makeImageRequest(
                            url: url,
                            refDomain: refDomain,
                            userAgent: ua,
                            timeout: attemptTimeout
                        )
                        do {
                            let (data, resp) = try await urlSession.data(for: req)
                            guard let http = resp as? HTTPURLResponse else {
                                lastError = JMAPIError.badHTTPStatus(0)
                                break
                            }
                            if (200...299).contains(http.statusCode) {
                                guard data.count > minBytes, ImageValidation.isImage(data) else {
                                    lastError = JMAPIError.missingData("线路返回了无效图片")
                                    continue
                                }
                                return ImageFetchOutcome(
                                    data: data,
                                    domain: candidate.domain,
                                    error: nil
                                )
                            }
                            if http.statusCode == 404, urlIdx + 1 < candidate.urls.count {
                                continue
                            }
                            lastError = JMAPIError.badHTTPStatus(http.statusCode)
                            break
                        } catch is CancellationError {
                            return ImageFetchOutcome(
                                data: nil,
                                domain: candidate.domain,
                                error: CancellationError()
                            )
                        } catch let urlErr as URLError where urlErr.code == .cancelled {
                            return ImageFetchOutcome(
                                data: nil,
                                domain: candidate.domain,
                                error: CancellationError()
                            )
                        } catch {
                            lastError = error
                            break
                        }
                    }
                    return ImageFetchOutcome(
                        data: nil,
                        domain: candidate.domain,
                        error: lastError
                    )
                }
            }

            var lastError: Error = JMAPIError.missingData("图片加载失败")
            for await result in group {
                if let data = result.data, let domain = result.domain {
                    group.cancelAll()
                    self.clearImageDomainFailure(domain)
                    self.setPreferredImageDomain(domain)
                    return result
                }
                if let domain = result.domain, let error = result.error {
                    if error is CancellationError {
                        group.cancelAll()
                        return result
                    }
                    if !Self.isNotFoundError(error) {
                        self.markImageDomainFailure(domain)
                    }
                    lastError = error
                }
            }
            return ImageFetchOutcome(
                data: nil,
                domain: nil,
                error: lastError
            )
        }

        if let data = outcome.data, let domain = outcome.domain {
            return (data, domain)
        }
        let error = outcome.error ?? JMAPIError.missingData("图片加载失败")
        if error is CancellationError {
            throw CancellationError()
        }
        throw error
    }

    func prioritizePage(photoId: String, imageName: String) async {
        let file = pageCacheDir.appendingPathComponent(photoId, isDirectory: true)
            .appendingPathComponent("\(imageName).raw")
        await transfers.prioritize(file)
    }

    func clearCachedPage(photoId: String, imageName: String) {
        let chapterDir = pageCacheDir.appendingPathComponent(photoId, isDirectory: true)
        try? FileManager.default.removeItem(at: chapterDir.appendingPathComponent("\(imageName).raw"))
        try? FileManager.default.removeItem(at: chapterDir.appendingPathComponent("\(imageName).decoded.jpg"))
        PageMemoryCache.shared.remove(for: "\(photoId)/\(imageName)")
    }

    func fetchCoverData(albumId: String, forceRefresh: Bool = false) async throws -> Data {
        let cachedURL = coverCacheDir.appendingPathComponent("\(albumId).jpg")
        if !forceRefresh, let data = await Self.cachedImage(at: cachedURL) { return data }
        return try await transfers.data(for: cachedURL, priority: .cover) { [self] in
            try await performFetchCover(albumId: albumId, cachedURL: cachedURL)
        }
    }

    private static func cachedImage(at url: URL) async -> Data? {
        await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url) else { return nil }
            guard ImageValidation.isImage(data) else {
                try? FileManager.default.removeItem(at: url)
                return nil
            }
            return data
        }.value
    }

    private func performFetchCover(albumId: String, cachedURL: URL) async throws -> Data {
        var candidates: [(domain: String, urls: [URL])] = []
        for domain in orderedImageDomains() {
            var urls: [URL] = []
            for suffix in ["_3x4", ""] {
                if let url = URL(string: "https://\(domain)/media/albums/\(albumId)\(suffix).jpg") {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                candidates.append((domain: domain, urls: urls))
            }
        }
        let result = try await fetchImageWithFailover(candidates: candidates, minBytes: 32)
        try Task.checkCancellation()
        let urlToWrite = cachedURL
        let data = result.data
        await Task.detached(priority: .utility) {
            try? data.write(to: urlToWrite, options: .atomic)
        }.value
        return data
    }

    func fetchPageData(
        photoId: String,
        imageName: String,
        scrambleId: Int,
        forceRefresh: Bool = false
    ) async throws -> Data {
        let rawData = try await fetchRawPageData(
            photoId: photoId,
            imageName: imageName,
            forceRefresh: forceRefresh
        )
        guard ImageDescrambler.needsDescramble(photoId: photoId, scrambleId: scrambleId, filename: imageName) else {
            return rawData
        }
        let encoded = await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let decoded = ImageDescrambler.descrambleImage(
                imageData: rawData,
                photoId: photoId,
                scrambleId: scrambleId,
                filename: imageName
            ) else {
                return nil
            }
            return decoded.jpegData(compressionQuality: 0.92)
        }.value
        guard let encoded else {
            clearCachedPage(photoId: photoId, imageName: imageName)
            throw JMAPIError.missingData("页图还原失败")
        }
        return encoded
    }

    func fetchPageImage(
        photoId: String,
        imageName: String,
        scrambleId: Int,
        visible: Bool = true,
        forceRefresh: Bool = false
    ) async throws -> UIImage {
        let memoryKey = "\(photoId)/\(imageName)"
        if !forceRefresh, let cached = PageMemoryCache.shared.image(for: memoryKey) {
            return cached
        }
        if forceRefresh {
            PageMemoryCache.shared.remove(for: memoryKey)
        }

        let rawData = try await fetchRawPageData(
            photoId: photoId,
            imageName: imageName,
            forceRefresh: forceRefresh, priority: visible ? .visible : .prefetch
        )
        try Task.checkCancellation()
        let decoder = visible ? ImageDecoder.visiblePage : ImageDecoder.prefetch
        let decoded = await decoder.decode {
            ImageDescrambler.descrambleImage(
                imageData: rawData,
                photoId: photoId,
                scrambleId: scrambleId,
                filename: imageName,
                maxPixelDimension: 4096
            )
        }
        try Task.checkCancellation()
        guard let decoded else {
            clearCachedPage(photoId: photoId, imageName: imageName)
            if !forceRefresh {
                if let domain = preferredImageDomain { markImageDomainFailure(domain) }
                return try await fetchPageImage(photoId: photoId, imageName: imageName, scrambleId: scrambleId,
                                                visible: visible, forceRefresh: true)
            }
            throw JMAPIError.missingData("页图解码失败")
        }
        PageMemoryCache.shared.insert(decoded, for: memoryKey)
        try Task.checkCancellation()
        return decoded
    }

    private func fetchRawPageData(
        photoId: String, imageName: String, forceRefresh: Bool,
        priority: ImageTransferPool.Priority = .offline
    ) async throws -> Data {
        try Task.checkCancellation()
        let chapterDir = pageCacheDir.appendingPathComponent(photoId, isDirectory: true)
        let cachedFile = chapterDir.appendingPathComponent("\(imageName).raw")
        if forceRefresh {
            clearCachedPage(photoId: photoId, imageName: imageName)
        } else if let data = await Self.cachedImage(at: cachedFile) {
            return data
        }
        return try await transfers.data(for: cachedFile, priority: priority) { [self] in
            try await performFetchRawPage(photoId: photoId, imageName: imageName, cachedFile: cachedFile)
        }
    }

    private func performFetchRawPage(
        photoId: String,
        imageName: String,
        cachedFile: URL
    ) async throws -> Data {
        let encodedName = imageName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? imageName
        var candidates: [(domain: String, urls: [URL])] = []
        for domain in orderedImageDomains() {
            if let url = URL(string: "https://\(domain)/media/photos/\(photoId)/\(encodedName)") {
                candidates.append((domain: domain, urls: [url]))
            }
        }
        let result = try await fetchImageWithFailover(candidates: candidates, minBytes: 32)
        try Task.checkCancellation()
        let urlToWrite = cachedFile
        let rawData = result.data
        await Task.detached(priority: .utility) {
            let dir = urlToWrite.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? rawData.write(to: urlToWrite, options: .atomic)
        }.value
        return rawData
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
