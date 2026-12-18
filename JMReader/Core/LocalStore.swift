import Foundation
import SwiftUI

@MainActor
final class LocalStore: ObservableObject {
    @Published var settings: AppSettings = AppSettings()
    @Published var favorites: [FavoriteItem] = []
    @Published var favoriteAuthors: [FavoriteAuthorItem] = []
    @Published var history: [ReadingProgress] = []
    @Published var searches: [String] = []
    @Published var downloadedAlbums: [DownloadedAlbum] = []
    @Published var activeDownloads: [DownloadTaskState] = []
    @Published var bookmarks: [BookmarkItem] = []
    @Published var userProfile: JMUserProfile? = nil
    @Published var cloudFavoriteIds: Set<String> = []
    @Published var cloudFolders: [JMFavoriteFolder] = []
    @Published var lastDomainRefreshDate: Date? = nil
    @Published var cacheSizeBytes: Int64 = 0
    @Published var cacheFileCount: Int = 0

    let dataRoot: URL
    let cacheRoot: URL
    let downloadsRoot: URL
    let api: JMAPIClient

    private let stateFile: URL
    private var state = PersistedState()
    private var downloadTasks: [String: Task<Void, Never>] = [:]
    private var pendingSave: DispatchWorkItem?
    private var startupImageProbeTask: Task<Void, Never>? = nil
    private static let persistQueue = DispatchQueue(label: "com.jmreader.persist", qos: .utility)

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.dataRoot = docs.appendingPathComponent("JMReaderData", isDirectory: true)
        self.downloadsRoot = dataRoot.appendingPathComponent("downloads", isDirectory: true)
        self.cacheRoot = caches.appendingPathComponent("JMReaderCache", isDirectory: true)
        self.stateFile = dataRoot.appendingPathComponent("state.json")

        try? FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: downloadsRoot, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)

        var initialSettings = AppSettings()
        if let raw = try? Data(contentsOf: stateFile),
           var decoded = try? JSONDecoder().decode(PersistedState.self, from: raw) {
            let oldDownloads = decoded.downloads
            for (id, album) in oldDownloads {
                let chapters = album.chapters.map { $0.normalized() }
                decoded.downloads[id]?.chapters = chapters
                // 旧版离线进度对应压缩后的数组下标，将它迁移回原始页码。
                if var progress = decoded.history[id], progress.isLocal, progress.page > 0,
                   let index = album.chapters.firstIndex(where: { $0.id == progress.chapterId }),
                   album.chapters[index].files.indices.contains(progress.page - 1) {
                    let path = album.chapters[index].files[progress.page - 1]
                    if let page = chapters[index].files.firstIndex(of: path) {
                        progress.page = page + 1
                        progress.count = chapters[index].files.count
                        decoded.history[id] = progress
                    }
                }
            }
            self.state = decoded
            initialSettings = decoded.settings
        }
        let creds = KeychainStore.load()
        let initialAVS = (creds?.avs.isEmpty == false) ? creds?.avs : nil
        let initialJWT = (creds?.jwtToken?.isEmpty == false) ? creds?.jwtToken : nil
        // 同步注入初始登录凭证与缓存域名，消除冷启动首个请求抢在 setAuth/setDynamicDomains 前发出的竞态
        self.api = JMAPIClient(
            settings: initialSettings,
            cacheRoot: cacheRoot,
            initialAuthAVS: initialAVS,
            initialAuthJWT: initialJWT,
            initialDynamicDomains: state.cachedAPIDomains,
            initialDynamicImageDomains: state.cachedImageDomains
        )
        activeDownloads = state.pendingDownloads.map { taskId, plan in
            Self.job(taskId, plan: plan, status: .paused)
        }
        if let initialAVS, !initialAVS.isEmpty {
            if state.userProfile == nil {
                state.userProfile = JMUserProfile(
                    uid: "",
                    username: "已登录用户",
                    nickname: "已登录用户",
                    email: "",
                    photo: "",
                    level: 0,
                    levelName: "",
                    coin: 0,
                    exp: "",
                    nextLevelExp: 0,
                    expPercent: 0,
                    albumFavorites: 0,
                    albumFavoritesMax: 0,
                    loggedInAt: Date().timeIntervalSince1970,
                    isAVSOnly: initialJWT == nil
                )
            }
        } else if state.userProfile != nil {
            state.userProfile = nil
        }
        if state.domainsUpdatedAt > 0 {
            self.lastDomainRefreshDate = Date(timeIntervalSince1970: state.domainsUpdatedAt)
        }
        self.syncPublished()
        Task {
            _ = await api.lowDataConnection()
            let domainsTask = Task { await refreshDynamicDomainsIfNeeded(force: false) }
            await trimCacheIfNeeded()
            _ = await domainsTask.value
            await syncServerSettingIfNeeded(force: false)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if startupImageProbeTask == nil,
               !(await api.hasSavedPreferredImageDomain()) {
                startupImageProbeTask = Task { [api] in
                    _ = await api.probeImageDomains()
                }
            }
        }
    }

    // MARK: - State Sync & Save

    private func syncPublished() {
        settings = state.settings
        favorites = state.favorites.values.sorted { $0.added > $1.added }
        favoriteAuthors = state.favoriteAuthors.values.sorted { $0.added > $1.added }
        history = state.history.values.sorted { $0.updated > $1.updated }
        searches = state.searches
        downloadedAlbums = state.downloads.values.sorted { $0.updatedAt > $1.updatedAt }
        bookmarks = state.bookmarks.sorted { $0.createdAt > $1.createdAt }
        userProfile = state.userProfile
    }

    // MARK: - Official JM Account Auth

    var isLoggedIn: Bool {
        userProfile != nil
    }

    @discardableResult
    func login(username: String, password: String) async throws -> JMUserProfile {
        let res = try await api.login(username: username, password: password)
        KeychainStore.save(JMAuthCredentials(avs: res.avs, jwtToken: res.jwtToken))
        state.userProfile = res.profile
        userProfile = res.profile
        save()
        Task { await refreshCloudFolders() }
        return res.profile
    }

    @discardableResult
    func loginWithAVS(_ rawAVS: String) async throws -> JMUserProfile {
        let res = try await api.loginWithAVS(rawAVS)
        KeychainStore.save(JMAuthCredentials(avs: res.avs, jwtToken: nil))
        state.userProfile = res.profile
        userProfile = res.profile
        save()
        Task { await refreshCloudFolders() }
        return res.profile
    }

    func logout() {
        KeychainStore.clear()
        state.userProfile = nil
        userProfile = nil
        cloudFavoriteIds.removeAll()
        cloudFolders.removeAll()
        save()
        Task { await api.clearAuth() }
    }

    func dailyCheckin() async throws -> JMDailyCheckinResult {
        guard let profile = userProfile else {
            throw JMAPIError.authRequired("请先登录禁漫账号")
        }
        return try await api.dailyCheckin(userId: profile.uid)
    }

    func refreshCloudFolders() async {
        guard isLoggedIn else { return }
        if let page = try? await api.favoriteFolder(page: 1, folderId: "0", order: .favoriteTime) {
            cloudFolders = page.folders
            cloudFavoriteIds.formUnion(page.items.map(\.id))
        }
    }

    func toggleCloudFavorite(albumId: String) async throws -> (added: Bool, message: String) {
        let res = try await api.toggleCloudFavorite(albumId: albumId)
        if res.added {
            cloudFavoriteIds.insert(albumId)
        } else {
            cloudFavoriteIds.remove(albumId)
        }
        return res
    }

    @discardableResult
    func mergeCloudFavoritesIntoLocal(_ items: [AlbumSummary]) -> Int {
        var addedCount = 0
        let now = Date().timeIntervalSince1970
        for item in items {
            if state.favorites[item.id] == nil {
                state.favorites[item.id] = FavoriteItem(
                    id: item.id,
                    title: item.title,
                    authors: item.author.isEmpty ? [] : [item.author],
                    added: now
                )
                addedCount += 1
            }
        }
        if addedCount > 0 {
            syncPublished()
            save()
        }
        return addedCount
    }

    private func save() {
        pendingSave?.cancel()
        let snapshot = state
        let url = stateFile
        let work = DispatchWorkItem { LocalStore.writeState(snapshot, to: url) }
        pendingSave = work
        Self.persistQueue.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// 立即落盘（进入后台、退出阅读器时调用）
    func flushSave() {
        pendingSave?.cancel()
        pendingSave = nil
        let snapshot = state
        let url = stateFile
        Self.persistQueue.async { LocalStore.writeState(snapshot, to: url) }
    }

    nonisolated private static func writeState(_ snapshot: PersistedState, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - Settings

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        mutate(&state.settings)
        settings = state.settings
        save()
        let updated = state.settings
        Task { await api.updateSettings(updated) }
    }

    func display(for id: String) -> BookDisplay? { state.bookDisplay[id] }

    func setDisplay(_ display: BookDisplay?, for id: String) {
        state.bookDisplay[id] = display
        save()
    }

    // MARK: - Favorites

    var favoriteIdSet: Set<String> {
        Set(state.favorites.keys)
    }

    func isFavorite(_ aid: String) -> Bool {
        state.favorites[aid] != nil
    }

    @discardableResult
    func toggleFavorite(id: String, title: String, authors: [String] = []) -> Bool {
        if state.favorites[id] != nil {
            state.favorites.removeValue(forKey: id)
            syncPublished()
            save()
            return false
        } else {
            state.favorites[id] = FavoriteItem(
                id: id,
                title: title,
                authors: authors,
                added: Date().timeIntervalSince1970
            )
            syncPublished()
            save()
            return true
        }
    }

    // MARK: - Favorite Authors

    func isFavoriteAuthor(_ name: String) -> Bool {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        return state.favoriteAuthors[key] != nil
    }

    @discardableResult
    func toggleFavoriteAuthor(_ name: String, sampleAlbumId: String = "") -> Bool {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        if state.favoriteAuthors[key] != nil {
            state.favoriteAuthors.removeValue(forKey: key)
            syncPublished()
            save()
            return false
        } else {
            state.favoriteAuthors[key] = FavoriteAuthorItem(
                name: key,
                sampleAlbumId: sampleAlbumId.trimmingCharacters(in: .whitespacesAndNewlines),
                added: Date().timeIntervalSince1970
            )
            syncPublished()
            save()
            return true
        }
    }

    func removeFavoriteAuthor(_ name: String) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if state.favoriteAuthors.removeValue(forKey: key) != nil {
            syncPublished()
            save()
        }
    }

    // MARK: - Reading History

    func progress(for aid: String) -> ReadingProgress? {
        state.history[aid]
    }

    func saveProgress(_ entry: ReadingProgress) {
        guard state.settings.recordHistory else { return }
        var item = entry
        item.updated = Date().timeIntervalSince1970
        state.history[item.id] = item
        if state.history.count > 200 {
            let keep = state.history.values.sorted { $0.updated > $1.updated }.prefix(200)
            state.history = Dictionary(uniqueKeysWithValues: keep.map { ($0.id, $0) })
        }
        history = state.history.values.sorted { $0.updated > $1.updated }
        save()
    }

    func clearHistory() {
        state.history.removeAll()
        syncPublished()
        save()
    }

    // MARK: - Search History

    func addSearch(_ keyword: String) {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        state.searches.removeAll { $0 == kw }
        state.searches.insert(kw, at: 0)
        if state.searches.count > 12 {
            state.searches = Array(state.searches.prefix(12))
        }
        syncPublished()
        save()
    }

    func clearSearches() {
        state.searches.removeAll()
        syncPublished()
        save()
    }

    // MARK: - Bookmarks

    func bookmarks(for albumId: String) -> [BookmarkItem] {
        bookmarks.filter { $0.albumId == albumId }
    }

    func isBookmarked(albumId: String, chapterId: String, page: Int) -> Bool {
        state.bookmarks.contains {
            $0.albumId == albumId && $0.chapterId == chapterId && $0.page == page
        }
    }

    @discardableResult
    func toggleBookmark(
        albumId: String,
        albumTitle: String,
        chapterId: String,
        chapterIndex: Int,
        chapterTitle: String,
        page: Int
    ) -> Bool {
        if let idx = state.bookmarks.firstIndex(where: {
            $0.albumId == albumId && $0.chapterId == chapterId && $0.page == page
        }) {
            state.bookmarks.remove(at: idx)
            syncPublished()
            save()
            return false
        } else {
            let item = BookmarkItem(
                id: UUID().uuidString,
                albumId: albumId,
                albumTitle: albumTitle,
                chapterId: chapterId,
                chapterIndex: chapterIndex,
                chapterTitle: chapterTitle,
                page: page,
                createdAt: Date().timeIntervalSince1970
            )
            state.bookmarks.insert(item, at: 0)
            syncPublished()
            save()
            return true
        }
    }

    func removeBookmark(id: String) {
        state.bookmarks.removeAll { $0.id == id }
        syncPublished()
        save()
    }

    // MARK: - Dynamic Domain Refresh

    func refreshDynamicDomainsIfNeeded(force: Bool = false) async -> [String]? {
        if !force {
            guard state.settings.autoRefreshDomains else { return nil }
            let age = Date().timeIntervalSince1970 - state.domainsUpdatedAt
            if age < 86400 && !state.cachedAPIDomains.isEmpty {
                return nil
            }
        }
        guard let domains = try? await api.refreshDynamicDomains(), !domains.isEmpty else {
            return nil
        }
        state.cachedAPIDomains = domains
        state.domainsUpdatedAt = Date().timeIntervalSince1970
        lastDomainRefreshDate = Date(timeIntervalSince1970: state.domainsUpdatedAt)
        save()
        await syncServerSettingIfNeeded(force: force)
        return domains
    }

    func syncServerSettingIfNeeded(force: Bool = false) async {
        guard let setting = try? await api.syncServerSetting(forceRefresh: force) else { return }
        if !setting.imageHosts.isEmpty && setting.imageHosts != state.cachedImageDomains {
            state.cachedImageDomains = setting.imageHosts
            save()
        }
    }

    // MARK: - Offline Downloads

    func localFileURL(albumId: String, relativePath: String) -> URL {
        downloadsRoot
            .appendingPathComponent(albumId, isDirectory: true)
            .appendingPathComponent(relativePath)
    }

    func localCoverURL(for album: DownloadedAlbum) -> URL? {
        let coverURL = downloadsRoot
            .appendingPathComponent(album.id, isDirectory: true)
            .appendingPathComponent("cover.jpg")
        if FileManager.default.fileExists(atPath: coverURL.path) {
            return coverURL
        }
        guard let firstFile = album.chapters.first?.files.first else { return nil }
        return localFileURL(albumId: album.id, relativePath: firstFile)
    }

    private static func job(_ id: String, plan: DownloadPlan, status: DownloadTaskState.Status) -> DownloadTaskState {
        DownloadTaskState(id: id, albumId: plan.id, title: plan.title, status: status,
                          chapterIndex: 0, chapterTotal: plan.chapters.count, donePages: 0,
                          totalPages: 0, failedPages: 0, errorMessage: "")
    }

    func clearFinishedDownloads() {
        activeDownloads.removeAll { state.pendingDownloads[$0.id] == nil }
    }

    func startDownload(album: AlbumDetail, selectedChapterIds: Set<String>? = nil) {
        let selected = selectedChapterIds ?? []
        let chapters = album.chapters.filter { selected.isEmpty || selected.contains($0.id) }
        guard !chapters.isEmpty else { return }
        if let old = state.pendingDownloads.first(where: { $0.value.id == album.id }) {
            guard downloadTasks[old.key] == nil else { return }
            let ids = Set((chapters + old.value.chapters).map(\.id))
            state.pendingDownloads[old.key] = DownloadPlan(id: album.id, title: album.title,
                chapters: album.chapters.filter { ids.contains($0.id) })
            resumeDownload(taskId: old.key)
            return
        }
        let taskId = UUID().uuidString
        let plan = DownloadPlan(id: album.id, title: album.title, chapters: chapters)
        state.pendingDownloads[taskId] = plan
        activeDownloads.insert(Self.job(taskId, plan: plan, status: .paused), at: 0)
        resumeDownload(taskId: taskId)
    }

    func resumeDownload(taskId: String) {
        guard let plan = state.pendingDownloads[taskId], downloadTasks[taskId] == nil else { return }
        updateDownloadState(taskId) { $0 = Self.job(taskId, plan: plan, status: .running) }
        flushSave()
        downloadTasks[taskId] = Task { [weak self] in
            guard let self else { return }
            await self.runDownload(taskId: taskId, album: plan)
            if !Task.isCancelled { self.downloadTasks.removeValue(forKey: taskId) }
        }
    }

    func pauseDownload(taskId: String) {
        downloadTasks.removeValue(forKey: taskId)?.cancel()
        updateDownloadState(taskId) { $0.status = .paused }
        flushSave()
    }

    func cancelDownload(taskId: String) {
        downloadTasks.removeValue(forKey: taskId)?.cancel()
        state.pendingDownloads.removeValue(forKey: taskId)
        updateDownloadState(taskId) { $0.status = .cancelled }
        flushSave()
    }

    func deleteDownloadedAlbum(id: String) {
        for job in activeDownloads.filter({ $0.albumId == id }) {
            cancelDownload(taskId: job.id)
        }
        let dir = downloadsRoot.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        state.downloads.removeValue(forKey: id)
        syncPublished()
        save()
    }

    private func runDownload(taskId: String, album: DownloadPlan) async {
        let dir = downloadsRoot.appendingPathComponent(album.id, isDirectory: true)
        let client = api
        do {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let cover = dir.appendingPathComponent("cover.jpg")
            if !FileManager.default.fileExists(atPath: cover.path),
               let data = try? await client.fetchCoverData(albumId: album.id), !Task.isCancelled {
                try? data.write(to: cover, options: .atomic)
            }

            for (seq, ch) in album.chapters.enumerated() {
                try Task.checkCancellation()
                updateDownloadState(taskId) { $0.chapterIndex = seq + 1 }
                let photo = try await client.chapter(photoId: ch.id)
                try Task.checkCancellation()
                guard !photo.imageNames.isEmpty else { throw JMAPIError.missingData("章节没有可下载的页面") }
                let folder = String(format: "%03d_%@", ch.index, ch.id)
                try FileManager.default.createDirectory(at: dir.appendingPathComponent(folder), withIntermediateDirectories: true)
                let paths = DownloadedChapter.paths(folder: folder, count: photo.imageNames.count)
                let chapter = DownloadedChapter(id: ch.id, title: ch.title, index: ch.index,
                                                files: paths, expectedCount: paths.count)
                let missing = await Self.missingPages(paths, in: dir)
                try Task.checkCancellation()
                updateDownloadState(taskId) {
                    $0.totalPages += paths.count
                    $0.donePages += paths.count - missing.count
                }

                // 保存完整目录，暂停或退出后仍能按照原始页码恢复。
                var record = state.downloads[album.id] ?? DownloadedAlbum(
                    id: album.id, title: album.title, chapters: [], updatedAt: 0)
                record.chapters.removeAll { $0.id == ch.id }
                record.chapters.append(chapter)
                record.chapters.sort { $0.index < $1.index }
                record.updatedAt = Date().timeIntervalSince1970
                state.downloads[album.id] = record
                downloadedAlbums = state.downloads.values.sorted { $0.updatedAt > $1.updatedAt }
                save()

                await withTaskGroup(of: Bool.self) { group in
                    var pending = missing.makeIterator()
                    for _ in 0..<min(3, missing.count) {
                        guard let index = pending.next() else { break }
                        group.addTask {
                            await Self.downloadOnePage(api: client, photo: photo, index: index,
                                                       destURL: dir.appendingPathComponent(paths[index]))
                        }
                    }
                    for await ok in group {
                        guard !Task.isCancelled else { group.cancelAll(); break }
                        updateDownloadState(taskId) {
                            $0.donePages += 1
                            if !ok { $0.failedPages += 1 }
                        }
                        if let index = pending.next() {
                            group.addTask {
                                await Self.downloadOnePage(api: client, photo: photo, index: index,
                                                           destURL: dir.appendingPathComponent(paths[index]))
                            }
                        }
                    }
                }
            }
            try Task.checkCancellation()
            if activeDownloads.first(where: { $0.id == taskId })?.failedPages == 0 {
                state.pendingDownloads.removeValue(forKey: taskId)
                updateDownloadState(taskId) { $0.status = .done }
            } else {
                updateDownloadState(taskId) { $0.status = .failed; $0.errorMessage = "部分页面缺失，可重试补齐" }
            }
            flushSave()
        } catch {
            guard !Task.isCancelled else { return }
            updateDownloadState(taskId) { $0.status = .failed; $0.errorMessage = error.localizedDescription }
        }
    }

    nonisolated private static func missingPages(_ paths: [String], in dir: URL) async -> [Int] {
        await Task.detached(priority: .utility) {
            paths.indices.filter { !OfflineExportHelper.isValidImageFile(at: dir.appendingPathComponent(paths[$0])) }
        }.value
    }

    nonisolated private static func downloadOnePage(api: JMAPIClient, photo: PhotoDetail, index: Int,
                                                     destURL: URL, refresh: Bool = false) async -> Bool {
        guard photo.imageNames.indices.contains(index) else { return false }
        for attempt in 0..<3 {
            guard !Task.isCancelled else { return false }
            do {
                let data = try await api.fetchPageData(photoId: photo.id, imageName: photo.imageNames[index],
                                                       scrambleId: photo.scrambleId, forceRefresh: refresh || attempt > 0)
                try Task.checkCancellation()
                try data.write(to: destURL, options: .atomic)
                if OfflineExportHelper.isValidImageFile(at: destURL) { return true }
            } catch {
                if Task.isCancelled { return false }
            }
            if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(400_000_000 * (attempt + 1))) }
        }
        return false
    }

    func downloadedAlbumSizeBytes(id: String) async -> Int64 {
        let albumDir = downloadsRoot.appendingPathComponent(id, isDirectory: true)
        return await Task.detached(priority: .utility) { () -> Int64 in
            let fm = FileManager.default
            guard let enumerator = fm.enumerator(
                at: albumDir,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
            ) else { return 0 }
            var total: Int64 = 0
            for case let url as URL in enumerator {
                if let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                   vals.isRegularFile == true {
                    total += Int64(vals.fileSize ?? 0)
                }
            }
            return total
        }.value
    }

    func repairPage(albumId: String, chapterId: String, index: Int) async -> Bool {
        guard let chapter = state.downloads[albumId]?.chapters.first(where: { $0.id == chapterId }),
              chapter.files.indices.contains(index),
              let photo = try? await api.chapter(photoId: chapterId),
              state.downloads[albumId] != nil, !Task.isCancelled else { return false }
        let file = localFileURL(albumId: albumId, relativePath: chapter.files[index])
        return await Self.downloadOnePage(api: api, photo: photo, index: index, destURL: file, refresh: true)
    }

    func verifyAndRepairDownloadedAlbum(id: String) async -> (total: Int, broken: Int, repaired: Int, failed: Int, unchecked: Int) {
        guard let album = state.downloads[id] else { return (0, 0, 0, 0, 1) }
        let dir = downloadsRoot.appendingPathComponent(id, isDirectory: true)
        var total = 0, broken = 0, repaired = 0, unchecked = 0
        for old in album.chapters {
            var ch = old
            var photo: PhotoDetail?
            if old.expectedCount == nil {
                photo = try? await api.chapter(photoId: old.id)
                if let count = photo?.imageNames.count, count > 0 {
                    ch = old.normalized(remoteCount: count)
                    if let i = state.downloads[id]?.chapters.firstIndex(of: old) {
                        state.downloads[id]?.chapters[i] = ch
                        syncPublished()
                        save()
                    }
                } else {
                    unchecked += 1
                }
            }
            let missing = await Self.missingPages(ch.files, in: dir)
            total += ch.files.count
            broken += missing.count
            guard !missing.isEmpty else { continue }
            if photo == nil { photo = try? await api.chapter(photoId: ch.id) }
            guard let photo else { continue }
            for index in missing {
                guard state.downloads[id] != nil, !Task.isCancelled else { break }
                if await Self.downloadOnePage(api: api, photo: photo, index: index,
                                              destURL: dir.appendingPathComponent(ch.files[index]), refresh: true) {
                    repaired += 1
                }
            }
        }
        return (total, broken, repaired, broken - repaired, unchecked)
    }

    private func updateDownloadState(_ taskId: String, _ mutate: (inout DownloadTaskState) -> Void) {
        if let idx = activeDownloads.firstIndex(where: { $0.id == taskId }) {
            mutate(&activeDownloads[idx])
        }
    }

    // MARK: - Cache Management

    func refreshCacheStats() async {
        let root = cacheRoot
        let (size, count) = await Task.detached(priority: .utility) { () -> (Int64, Int) in
            let fm = FileManager.default
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
            ) else { return (0, 0) }
            var total: Int64 = 0
            var files = 0
            for case let url as URL in enumerator {
                if let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                   vals.isRegularFile == true {
                    total += Int64(vals.fileSize ?? 0)
                    files += 1
                }
            }
            return (total, files)
        }.value
        self.cacheSizeBytes = size
        self.cacheFileCount = count
    }

    func clearCache() async {
        let root = cacheRoot
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            if let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                for url in items {
                    try? fm.removeItem(at: url)
                }
            }
            try? fm.createDirectory(at: root.appendingPathComponent("covers"), withIntermediateDirectories: true)
            try? fm.createDirectory(at: root.appendingPathComponent("pages"), withIntermediateDirectories: true)
        }.value
        await refreshCacheStats()
    }

    /// 按 cacheLimitMB 自动淘汰磁盘缓存：先淘汰页图（跳过正在阅读的章节），再淘汰封面
    func trimCacheIfNeeded(protectedPhotoId: String? = nil) async {
        let limitMB = state.settings.cacheLimitMB
        let limitBytes: Int64 = limitMB > 0 ? Int64(limitMB) * 1024 * 1024 : Int64.max
        let targetBytes: Int64 = limitMB > 0 ? Int64(Double(limitBytes) * 0.85) : Int64.max
        let root = cacheRoot

        let stats = await Task.detached(priority: .utility) { () -> (size: Int64, count: Int) in
            let fm = FileManager.default
            struct CachedEntry {
                let url: URL
                let size: Int64
                let date: TimeInterval
                let isCover: Bool
            }

            let pagesRoot = root.appendingPathComponent("pages", isDirectory: true)
            let coversRoot = root.appendingPathComponent("covers", isDirectory: true)
            var entries: [CachedEntry] = []
            var totalBytes: Int64 = 0
            var fileCount = 0

            func collect(from dir: URL, isCover: Bool) {
                guard let enumerator = fm.enumerator(
                    at: dir,
                    includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentAccessDateKey, .contentModificationDateKey]
                ) else { return }
                for case let url as URL in enumerator {
                    guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentAccessDateKey, .contentModificationDateKey]),
                          vals.isRegularFile == true else { continue }
                    let size = Int64(vals.fileSize ?? 0)
                    totalBytes += size
                    fileCount += 1
                    if !isCover, let protectedPhotoId, url.deletingLastPathComponent().lastPathComponent == protectedPhotoId {
                        continue
                    }
                    let ts = (vals.contentAccessDate ?? vals.contentModificationDate ?? .distantPast).timeIntervalSince1970
                    entries.append(CachedEntry(url: url, size: size, date: ts, isCover: isCover))
                }
            }

            collect(from: pagesRoot, isCover: false)
            collect(from: coversRoot, isCover: true)

            guard limitMB > 0, totalBytes > limitBytes else {
                return (totalBytes, fileCount)
            }

            let sorted = entries.sorted { a, b in
                if a.isCover != b.isCover { return !a.isCover }
                return a.date < b.date
            }
            for item in sorted {
                if totalBytes <= targetBytes { break }
                if (try? fm.removeItem(at: item.url)) != nil {
                    totalBytes -= item.size
                    fileCount -= 1
                }
            }
            return (totalBytes, fileCount)
        }.value

        self.cacheSizeBytes = max(0, stats.size)
        self.cacheFileCount = max(0, stats.count)
    }

    // MARK: - Backup / Restore (兼容 Windows 桌面版 jmreader-backup-v1)

    func exportBackupData() throws -> Data {
        var favsDict: [String: Any] = [:]
        for (k, v) in state.favorites {
            favsDict[k] = [
                "id": v.id,
                "title": v.title,
                "authors": v.authors,
                "added": v.added,
            ]
        }
        var histDict: [String: Any] = [:]
        for (k, v) in state.history {
            histDict[k] = [
                "id": v.id,
                "title": v.title,
                "chapter_index": v.chapterIndex,
                "chapter_id": v.chapterId,
                "chapter_title": v.chapterTitle,
                "chapter_total": v.chapterTotal,
                "page": v.page,
                "count": v.count,
                "updated": v.updated,
            ]
        }
        let bookmarkArr: [[String: Any]] = state.bookmarks.map { b in
            [
                "id": b.id,
                "album_id": b.albumId,
                "album_title": b.albumTitle,
                "chapter_id": b.chapterId,
                "chapter_index": b.chapterIndex,
                "chapter_title": b.chapterTitle,
                "page": b.page,
                "created_at": b.createdAt,
            ]
        }
        var favAuthorsDict: [String: Any] = [:]
        for (k, v) in state.favoriteAuthors {
            favAuthorsDict[k] = [
                "name": v.name,
                "sample_album_id": v.sampleAlbumId,
                "added": v.added,
            ]
        }
        let payload: [String: Any] = [
            "format": "jmreader-backup-v1",
            "exported_at": Date().timeIntervalSince1970,
            "favorites": favsDict,
            "favorite_authors": favAuthorsDict,
            "history": histDict,
            "searches": state.searches,
            "bookmarks": bookmarkArr,
            "settings": [
                "theme": state.settings.theme.rawValue,
                "reader_mode": state.settings.readerMode.rawValue,
                "preload": state.settings.preloadPages,
                "record_history": state.settings.recordHistory,
                "cache_limit_mb": state.settings.cacheLimitMB,
                "keep_screen_awake": state.settings.keepScreenAwake,
                "dim_images_in_dark_mode": state.settings.dimImagesInDarkMode,
            ],
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }

    func importBackupData(_ data: Data) throws -> (favorites: Int, favoriteAuthors: Int, history: Int, searches: Int) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw JMAPIError.missingData("备份文件格式无效")
        }
        var favCount = 0
        if let favs = root["favorites"] as? [String: [String: Any]] {
            for (aid, row) in favs {
                let added = Self.numDouble(row["added"], default: Date().timeIntervalSince1970)
                if let cur = state.favorites[aid], cur.added > added { continue }
                state.favorites[aid] = FavoriteItem(
                    id: aid,
                    title: (row["title"] as? String) ?? "",
                    authors: (row["authors"] as? [String]) ?? [],
                    added: added
                )
                favCount += 1
            }
        }
        var favAuthorCount = 0
        if let favAuthors = root["favorite_authors"] as? [String: [String: Any]] {
            for (rawKey, row) in favAuthors {
                let name = ((row["name"] as? String) ?? rawKey).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { continue }
                let added = Self.numDouble(row["added"], default: Date().timeIntervalSince1970)
                if let cur = state.favoriteAuthors[name], cur.added > added { continue }
                let sampleId = ((row["sample_album_id"] as? String) ?? (row["sampleAlbumId"] as? String) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                state.favoriteAuthors[name] = FavoriteAuthorItem(
                    name: name,
                    sampleAlbumId: sampleId,
                    added: added
                )
                favAuthorCount += 1
            }
        }
        var histCount = 0
        if let hist = root["history"] as? [String: [String: Any]] {
            for (aid, row) in hist {
                let updated = Self.numDouble(row["updated"], default: 0)
                if let cur = state.history[aid], cur.updated > updated { continue }
                let source = (row["source"] as? String) ?? ""
                if source == "local" { continue }
                state.history[aid] = ReadingProgress(
                    id: aid,
                    title: (row["title"] as? String) ?? "",
                    chapterIndex: Self.numInt(row["chapter_index"], default: 1),
                    chapterId: (row["chapter_id"] as? String) ?? "",
                    chapterTitle: (row["chapter_title"] as? String) ?? "",
                    chapterTotal: Self.numInt(row["chapter_total"], default: 1),
                    page: Self.numInt(row["page"], default: 1),
                    count: Self.numInt(row["count"], default: 1),
                    updated: updated,
                    isLocal: false
                )
                histCount += 1
            }
        }
        var searchCount = 0
        if let kwList = root["searches"] as? [String] {
            var merged: [String] = []
            for kw in kwList {
                let s = kw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && !merged.contains(s) {
                    merged.append(s)
                    if !state.searches.contains(s) { searchCount += 1 }
                }
            }
            for s in state.searches where !merged.contains(s) {
                merged.append(s)
            }
            state.searches = Array(merged.prefix(12))
        }
        if let bms = root["bookmarks"] as? [[String: Any]] {
            for row in bms {
                let bid = (row["id"] as? String) ?? UUID().uuidString
                let albumId = (row["album_id"] as? String) ?? ""
                let chapterId = (row["chapter_id"] as? String) ?? ""
                let page = Self.numInt(row["page"], default: 1)
                guard !albumId.isEmpty, !chapterId.isEmpty else { continue }
                let exists = state.bookmarks.contains {
                    $0.id == bid || ($0.albumId == albumId && $0.chapterId == chapterId && $0.page == page)
                }
                if !exists {
                    state.bookmarks.append(BookmarkItem(
                        id: bid,
                        albumId: albumId,
                        albumTitle: (row["album_title"] as? String) ?? "",
                        chapterId: chapterId,
                        chapterIndex: Self.numInt(row["chapter_index"], default: 1),
                        chapterTitle: (row["chapter_title"] as? String) ?? "",
                        page: page,
                        createdAt: Self.numDouble(row["created_at"], default: Date().timeIntervalSince1970)
                    ))
                }
            }
        }
        if let cfg = root["settings"] as? [String: Any] {
            if let t = cfg["theme"] as? String, let parsed = ThemePreference(rawValue: t) {
                state.settings.theme = parsed
            }
            if let rm = cfg["reader_mode"] as? String, let parsed = ReaderMode(rawValue: rm) {
                state.settings.readerMode = parsed
            }
            if cfg["preload"] != nil {
                state.settings.preloadPages = min(8, max(1, Self.numInt(cfg["preload"], default: state.settings.preloadPages)))
            }
            if let rh = cfg["record_history"] as? Bool {
                state.settings.recordHistory = rh
            }
            if cfg["cache_limit_mb"] != nil {
                state.settings.cacheLimitMB = max(0, Self.numInt(cfg["cache_limit_mb"], default: state.settings.cacheLimitMB))
            }
            if let ka = cfg["keep_screen_awake"] as? Bool {
                state.settings.keepScreenAwake = ka
            }
            if let dim = cfg["dim_images_in_dark_mode"] as? Bool {
                state.settings.dimImagesInDarkMode = dim
            }
            let updatedSettings = state.settings
            Task { await api.updateSettings(updatedSettings) }
        }
        syncPublished()
        save()
        return (favCount, favAuthorCount, histCount, searchCount)
    }

    private static func numDouble(_ value: Any?, default fallback: Double) -> Double {
        if let d = value as? Double { return d }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String, let d = Double(s.trimmingCharacters(in: .whitespaces)) { return d }
        return fallback
    }

    private static func numInt(_ value: Any?, default fallback: Int) -> Int {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String, let i = Int(s.trimmingCharacters(in: .whitespaces)) { return i }
        return fallback
    }
}
