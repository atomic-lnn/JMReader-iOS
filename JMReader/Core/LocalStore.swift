import Foundation
import SwiftUI

@MainActor
final class LocalStore: ObservableObject {
    @Published var settings: AppSettings = AppSettings()
    @Published var favorites: [FavoriteItem] = []
    @Published var history: [ReadingProgress] = []
    @Published var searches: [String] = []
    @Published var downloadedAlbums: [DownloadedAlbum] = []
    @Published var activeDownloads: [DownloadTaskState] = []
    @Published var cacheSizeBytes: Int64 = 0
    @Published var cacheFileCount: Int = 0

    let dataRoot: URL
    let cacheRoot: URL
    let downloadsRoot: URL
    let api: JMAPIClient

    private let stateFile: URL
    private var state = PersistedState()
    private var downloadTasks: [String: Task<Void, Never>] = [:]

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
           let decoded = try? JSONDecoder().decode(PersistedState.self, from: raw) {
            self.state = decoded
            initialSettings = decoded.settings
        }
        self.api = JMAPIClient(settings: initialSettings, cacheRoot: cacheRoot)
        self.syncPublished()
        Task { await refreshCacheStats() }
    }

    // MARK: - State Sync & Save

    private func syncPublished() {
        settings = state.settings
        favorites = state.favorites.values.sorted { $0.added > $1.added }
        history = state.history.values.sorted { $0.updated > $1.updated }
        searches = state.searches
        downloadedAlbums = state.downloads.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(state) {
            try? data.write(to: stateFile, options: .atomic)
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
        syncPublished()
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

    // MARK: - Offline Downloads

    func localFileURL(albumId: String, relativePath: String) -> URL {
        downloadsRoot
            .appendingPathComponent(albumId, isDirectory: true)
            .appendingPathComponent(relativePath)
    }

    func localCoverURL(for album: DownloadedAlbum) -> URL? {
        guard let firstFile = album.chapters.first?.files.first else { return nil }
        return localFileURL(albumId: album.id, relativePath: firstFile)
    }

    func startDownload(album: AlbumDetail, selectedChapterIds: Set<String>? = nil) {
        if activeDownloads.contains(where: { $0.albumId == album.id && $0.status == .running }) {
            return
        }
        let chapters: [ChapterItem]
        if let selected = selectedChapterIds, !selected.isEmpty {
            chapters = album.chapters.filter { selected.contains($0.id) }
        } else {
            chapters = album.chapters
        }
        guard !chapters.isEmpty else { return }

        let taskId = UUID().uuidString
        let jobState = DownloadTaskState(
            id: taskId,
            albumId: album.id,
            title: album.title,
            status: .running,
            chapterIndex: 0,
            chapterTotal: chapters.count,
            donePages: 0,
            totalPages: 0,
            failedPages: 0,
            errorMessage: ""
        )
        activeDownloads.insert(jobState, at: 0)

        let task = Task { [weak self] in
            guard let self else { return }
            await self.runDownload(taskId: taskId, album: album, chapters: chapters)
        }
        downloadTasks[taskId] = task
    }

    func cancelDownload(taskId: String) {
        downloadTasks[taskId]?.cancel()
        downloadTasks.removeValue(forKey: taskId)
        if let idx = activeDownloads.firstIndex(where: { $0.id == taskId }) {
            activeDownloads[idx].status = .cancelled
        }
    }

    func deleteDownloadedAlbum(id: String) {
        let dir = downloadsRoot.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        state.downloads.removeValue(forKey: id)
        syncPublished()
        save()
    }

    private func runDownload(taskId: String, album: AlbumDetail, chapters: [ChapterItem]) async {
        let albumDir = downloadsRoot.appendingPathComponent(album.id, isDirectory: true)
        try? FileManager.default.createDirectory(at: albumDir, withIntermediateDirectories: true)

        var existingChapters: [String: DownloadedChapter] = [:]
        if let old = state.downloads[album.id] {
            for ch in old.chapters {
                existingChapters[ch.id] = ch
            }
        }

        var totalPages = 0
        var donePages = 0
        var failedPages = 0

        for (seq, ch) in chapters.enumerated() {
            if Task.isCancelled { break }
            updateDownloadState(taskId) {
                $0.chapterIndex = seq + 1
            }

            do {
                let photo = try await api.chapter(photoId: ch.id)
                totalPages += photo.imageNames.count
                updateDownloadState(taskId) { $0.totalPages = totalPages }

                let folderName = String(format: "%03d_%@", ch.index, ch.id)
                let chDir = albumDir.appendingPathComponent(folderName, isDirectory: true)
                try? FileManager.default.createDirectory(at: chDir, withIntermediateDirectories: true)

                var savedFiles: [String] = []
                for (pIdx, imgName) in photo.imageNames.enumerated() {
                    if Task.isCancelled { break }
                    let fileName = String(format: "%04d.jpg", pIdx + 1)
                    let relPath = "\(folderName)/\(fileName)"
                    let destURL = albumDir.appendingPathComponent(relPath)

                    if FileManager.default.fileExists(atPath: destURL.path) {
                        savedFiles.append(relPath)
                        donePages += 1
                        updateDownloadState(taskId) { $0.donePages = donePages }
                        continue
                    }

                    var fetched: Data? = nil
                    for attempt in 0..<3 {
                        if Task.isCancelled { break }
                        if let data = try? await api.fetchPageData(
                            photoId: photo.id,
                            imageName: imgName,
                            scrambleId: photo.scrambleId
                        ) {
                            fetched = data
                            break
                        }
                        if attempt < 2 {
                            try? await Task.sleep(nanoseconds: UInt64(400_000_000 * (attempt + 1)))
                        }
                    }

                    if let data = fetched {
                        try? data.write(to: destURL, options: .atomic)
                        savedFiles.append(relPath)
                    } else {
                        failedPages += 1
                    }
                    donePages += 1
                    updateDownloadState(taskId) {
                        $0.donePages = donePages
                        $0.failedPages = failedPages
                    }
                }

                if !savedFiles.isEmpty {
                    existingChapters[ch.id] = DownloadedChapter(
                        id: ch.id,
                        title: ch.title,
                        index: ch.index,
                        files: savedFiles
                    )
                }
            } catch {
                updateDownloadState(taskId) {
                    $0.status = .failed
                    $0.errorMessage = error.localizedDescription
                }
                downloadTasks.removeValue(forKey: taskId)
                return
            }
        }

        let sorted = existingChapters.values.sorted { $0.index < $1.index }
        if !sorted.isEmpty {
            state.downloads[album.id] = DownloadedAlbum(
                id: album.id,
                title: album.title,
                chapters: sorted,
                updatedAt: Date().timeIntervalSince1970
            )
            syncPublished()
            save()
        }

        updateDownloadState(taskId) {
            if $0.status == .running {
                $0.status = Task.isCancelled ? .cancelled : .done
            }
        }
        downloadTasks.removeValue(forKey: taskId)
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
        let payload: [String: Any] = [
            "format": "jmreader-backup-v1",
            "exported_at": Date().timeIntervalSince1970,
            "favorites": favsDict,
            "history": histDict,
            "searches": state.searches,
            "settings": [
                "theme": state.settings.theme.rawValue,
                "reader_mode": state.settings.readerMode.rawValue,
                "preload": state.settings.preloadPages,
                "record_history": state.settings.recordHistory,
                "cache_limit_mb": state.settings.cacheLimitMB,
            ],
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }

    func importBackupData(_ data: Data) throws -> (favorites: Int, history: Int, searches: Int) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw JMAPIError.missingData("备份文件格式无效")
        }
        var favCount = 0
        if let favs = root["favorites"] as? [String: [String: Any]] {
            for (aid, row) in favs {
                let added = (row["added"] as? Double) ?? Date().timeIntervalSince1970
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
        var histCount = 0
        if let hist = root["history"] as? [String: [String: Any]] {
            for (aid, row) in hist {
                let updated = (row["updated"] as? Double) ?? 0
                if let cur = state.history[aid], cur.updated > updated { continue }
                let source = (row["source"] as? String) ?? ""
                if source == "local" { continue }
                state.history[aid] = ReadingProgress(
                    id: aid,
                    title: (row["title"] as? String) ?? "",
                    chapterIndex: (row["chapter_index"] as? Int) ?? 1,
                    chapterId: (row["chapter_id"] as? String) ?? "",
                    chapterTitle: (row["chapter_title"] as? String) ?? "",
                    chapterTotal: (row["chapter_total"] as? Int) ?? 1,
                    page: (row["page"] as? Int) ?? 1,
                    count: (row["count"] as? Int) ?? 1,
                    updated: updated,
                    isLocal: false
                )
                histCount += 1
            }
        }
        var searchCount = 0
        if let kwList = root["searches"] as? [String] {
            for kw in kwList {
                let s = kw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty && !state.searches.contains(s) {
                    state.searches.append(s)
                    searchCount += 1
                }
            }
            state.searches = Array(state.searches.prefix(12))
        }
        syncPublished()
        save()
        return (favCount, histCount, searchCount)
    }
}
