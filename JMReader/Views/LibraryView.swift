import SwiftUI
import UIKit

private struct IdentifiableShareURL: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct LibraryView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case favorites = "收藏"
        case history = "历史"
        case offline = "离线"
        case downloads = "下载"
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let onTagSearch: (SearchRequest) -> Void
    @Binding var hideDock: Bool

    @State private var navPath: [String] = []
    @State private var selectedTab: Tab = .favorites
    @State private var filterText = ""
    @State private var showingFilterBar = false
    @State private var readerLaunch: ReaderLaunchConfig?
    @State private var shareItem: IdentifiableShareURL?
    @State private var libraryAlert: String?
    @State private var isBusyOfflineTask = false

    private var columns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 14)]
        }
        return [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
        ]
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                AppTheme.ambientBackground(scheme)

                VStack(spacing: 0) {
                    // 栞间风格书架大标题 + 右上角悬浮毛玻璃圆钮
                    HStack {
                        Text("书架")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundColor(AppTheme.text(scheme))
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showingFilterBar.toggle()
                                if !showingFilterBar { filterText = "" }
                            }
                        } label: {
                            Image(systemName: showingFilterBar ? "xmark" : "line.3.horizontal.decrease")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(AppTheme.text(scheme))
                                .frame(width: 40, height: 40)
                                .liquidGlassCircle(scheme)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                    if showingFilterBar {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 14))
                                .foregroundColor(AppTheme.textDim(scheme))
                            TextField("筛选当前列表（支持简繁互通）…", text: $filterText)
                                .font(.system(size: 13.5))
                                .foregroundColor(AppTheme.text(scheme))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppTheme.card(scheme)))
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)
                    }

                    // 栞间式轻盈胶囊分段
                    HStack(spacing: 4) {
                        ForEach(Tab.allCases) { tab in
                            let active = (selectedTab == tab)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    selectedTab = tab
                                }
                            } label: {
                                Text(tabLabel(tab))
                                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                                    .foregroundColor(active ? AppTheme.text(scheme) : AppTheme.textDim(scheme))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background {
                                        if active {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(AppTheme.surface(scheme))
                                                .shadow(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.06), radius: 4, y: 1)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3.5)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(AppTheme.card(scheme)))
                    .padding(.horizontal, 18)
                    .padding(.bottom, 10)

                    switch selectedTab {
                    case .favorites:
                        favoritesContent
                    case .history:
                        historyContent
                    case .offline:
                        offlineContent
                    case .downloads:
                        downloadsContent
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: navPath) { path in
                withAnimation(.easeInOut(duration: 0.2)) {
                    hideDock = !path.isEmpty
                }
            }
            .navigationDestination(for: String.self) { aid in
                AlbumDetailView(albumId: aid, onTagSearch: onTagSearch)
            }
            .fullScreenCover(item: $readerLaunch) { cfg in
                ReaderView(config: cfg)
                    .environmentObject(store)
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: [item.url])
            }
            .alert("提示", isPresented: Binding(
                get: { libraryAlert != nil },
                set: { if !$0 { libraryAlert = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(libraryAlert ?? "")
            }
            .onAppear {
                hideDock = !navPath.isEmpty
            }
        }
    }

    private var needle: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tabLabel(_ tab: Tab) -> String {
        switch tab {
        case .favorites:
            return store.favorites.isEmpty ? "收藏" : "收藏 \(store.favorites.count)"
        case .history:
            return "历史"
        case .offline:
            return store.downloadedAlbums.isEmpty ? "离线" : "离线 \(store.downloadedAlbums.count)"
        case .downloads:
            let activeCount = store.activeDownloads.filter { $0.status == .running }.count
            return activeCount > 0 ? "下载 \(activeCount)" : "下载"
        }
    }

    // MARK: - Favorites (参考栞间：顶部「最近在读」横卡 + 下方「我的藏书」两列大封面)

    private var favoritesContent: some View {
        let rows = store.favorites.filter { item in
            needle.isEmpty
                || ChineseTextHelper.matches(item.title, query: needle)
                || item.id.contains(needle)
                || item.authors.contains { ChineseTextHelper.matches($0, query: needle) }
        }
        let recent = store.history.first

        return Group {
            if rows.isEmpty && recent == nil {
                emptyView(icon: "star", title: "还没有收藏", hint: "在作品详情页点击星标即可收藏")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // 栞间标志性「最近在读」置顶大卡片
                        if let recent, needle.isEmpty {
                            NavigationLink(value: recent.id) {
                                HStack(alignment: .top, spacing: 14) {
                                    CoverImageView(albumId: recent.id)
                                        .frame(width: 98, height: 132)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .shadow(color: Color.black.opacity(scheme == .dark ? 0.35 : 0.12), radius: 8, y: 4)

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("最近在读")
                                            .font(.caption)
                                            .foregroundColor(AppTheme.textDim(scheme))
                                        Text(recent.title.isEmpty ? "JM\(recent.id)" : recent.title)
                                            .font(.system(size: 17, weight: .bold))
                                            .foregroundColor(AppTheme.text(scheme))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text("第 \(recent.chapterIndex) 话 · \(recent.page) / \(max(1, recent.count)) 页")
                                            .font(.caption)
                                            .foregroundColor(AppTheme.textDim(scheme))
                                        Spacer(minLength: 4)
                                        HStack(spacing: 4) {
                                            Text("继续阅读")
                                                .font(.subheadline.weight(.semibold))
                                            Image(systemName: "arrow.right")
                                                .font(.caption.weight(.bold))
                                        }
                                        .foregroundColor(AppTheme.text(scheme))
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(12)
                                .glassCard(scheme, cornerRadius: 16)
                            }
                            .buttonStyle(.plain)
                        }

                        // 「我的藏书」区块
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("我的藏书")
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundColor(AppTheme.text(scheme))
                                Text("\(rows.count)")
                                    .font(.subheadline)
                                    .foregroundColor(AppTheme.textDim(scheme))
                                Spacer()
                            }

                            if rows.isEmpty {
                                Text("暂无匹配收藏，在作品详情页点星标即可加入。")
                                    .font(.caption)
                                    .foregroundColor(AppTheme.textDim(scheme))
                                    .padding(.vertical, 20)
                            } else {
                                LazyVGrid(columns: columns, spacing: 18) {
                                    ForEach(rows) { fav in
                                        let prog = store.progress(for: fav.id)
                                        let ratio: Double? = {
                                            guard let prog, prog.count > 0 else { return nil }
                                            return Double(prog.page) / Double(prog.count)
                                        }()
                                        let sub: String = {
                                            if let prog {
                                                return "读到 第\(prog.chapterIndex)话"
                                            }
                                            return fav.authors.first ?? "未开始"
                                        }()

                                        NavigationLink(value: fav.id) {
                                            AlbumCardView(
                                                albumId: fav.id,
                                                title: fav.title,
                                                subtitle: sub,
                                                progressRatio: ratio
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
            }
        }
    }

    // MARK: - History

    private var historyContent: some View {
        let rows = store.history.filter { item in
            needle.isEmpty
                || ChineseTextHelper.matches(item.title, query: needle)
                || ChineseTextHelper.matches(item.chapterTitle, query: needle)
        }
        return Group {
            if rows.isEmpty {
                emptyView(icon: "clock", title: "还没有阅读记录", hint: "打开作品阅读后会自动记住章节和页码")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(rows) { entry in
                            NavigationLink(value: entry.id) {
                                HStack(spacing: 12) {
                                    CoverImageView(albumId: entry.id)
                                        .frame(width: 60, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(entry.title.isEmpty ? "JM\(entry.id)" : entry.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundColor(AppTheme.text(scheme))
                                            .lineLimit(2)

                                        Text("第 \(entry.chapterIndex)/\(max(1, entry.chapterTotal)) 话 · \(entry.page)/\(max(1, entry.count)) 页")
                                            .font(.caption)
                                            .foregroundColor(AppTheme.textDim(scheme))

                                        ProgressView(
                                            value: Double(min(entry.page, max(1, entry.count))),
                                            total: Double(max(1, entry.count))
                                        )
                                        .tint(AppTheme.accent(scheme))
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .glassCard(scheme, cornerRadius: 14)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
            }
        }
    }

    // MARK: - Offline

    private var offlineContent: some View {
        let rows = store.downloadedAlbums.filter { item in
            needle.isEmpty
                || ChineseTextHelper.matches(item.title, query: needle)
                || item.id.contains(needle)
        }
        return Group {
            if rows.isEmpty {
                emptyView(icon: "arrow.down.circle", title: "还没有离线漫画", hint: "在详情页点「下载整本」或「选章下载」，断网也能看")
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(rows) { album in
                            let hist = store.progress(for: album.id)
                            let ratio: Double? = {
                                guard let hist, hist.count > 0 else { return nil }
                                return Double(hist.page) / Double(hist.count)
                            }()
                            Button {
                                readerLaunch = offlineLaunch(for: album, hist: hist)
                            } label: {
                                AlbumCardView(
                                    albumId: album.id,
                                    title: album.title,
                                    subtitle: hist != nil ? "读到 第\(hist!.chapterIndex)话" : "JM\(album.id)",
                                    badge: "\(album.chapters.count)章·\(album.totalImages)页",
                                    progressRatio: ratio,
                                    localCoverURL: store.localCoverURL(for: album)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    Task {
                                        guard !isBusyOfflineTask else { return }
                                        isBusyOfflineTask = true
                                        let stats = await store.verifyAndRepairDownloadedAlbum(id: album.id)
                                        isBusyOfflineTask = false
                                        if stats.broken == 0 {
                                            libraryAlert = "《\(album.title)》共 \(stats.total) 页，全部完好无缺。"
                                        } else {
                                            libraryAlert = "共检查 \(stats.total) 页，发现 \(stats.broken) 页损坏，已成功补下 \(stats.repaired) 页" +
                                                (stats.failed > 0 ? "，仍有 \(stats.failed) 页失败。" : "。")
                                        }
                                    }
                                } label: {
                                    Label("检查完整性并补下坏页", systemImage: "checkmark.shield")
                                }

                                Button {
                                    Task {
                                        guard !isBusyOfflineTask else { return }
                                        isBusyOfflineTask = true
                                        do {
                                            let url = try await OfflineExportHelper.exportPDF(
                                                album: album,
                                                downloadsRoot: store.downloadsRoot
                                            )
                                            isBusyOfflineTask = false
                                            shareItem = IdentifiableShareURL(url: url)
                                        } catch {
                                            isBusyOfflineTask = false
                                            libraryAlert = "PDF 导出失败：\(error.localizedDescription)"
                                        }
                                    }
                                } label: {
                                    Label("导出为 PDF", systemImage: "doc.richtext")
                                }

                                Button(role: .destructive) {
                                    store.deleteDownloadedAlbum(id: album.id)
                                } label: {
                                    Label("删除离线文件", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
            }
        }
    }

    private func offlineLaunch(for album: DownloadedAlbum, hist: ReadingProgress?) -> ReaderLaunchConfig {
        if let hist,
           let i = album.chapters.firstIndex(where: { $0.id == hist.chapterId })
                ?? album.chapters.firstIndex(where: { $0.index == hist.chapterIndex }) {
            return .offline(album, chapterIndex: i, page: max(1, hist.page))
        }
        return .offline(album, chapterIndex: 0, page: 1)
    }

    // MARK: - Downloads Queue

    private var downloadsContent: some View {
        Group {
            if store.activeDownloads.isEmpty {
                emptyView(icon: "tray", title: "当前没有下载任务", hint: "在作品详情页点击下载后可在这里查看实时进度")
            } else {
                ScrollView {
                    if store.activeDownloads.contains(where: { $0.status != .running }) {
                        HStack {
                            Spacer()
                            Button("清除已完成") {
                                store.clearFinishedDownloads()
                            }
                            .font(.caption.weight(.medium))
                            .foregroundColor(AppTheme.textDim(scheme))
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 6)
                    }
                    LazyVStack(spacing: 10) {
                        ForEach(store.activeDownloads) { job in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(job.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(AppTheme.text(scheme))
                                        .lineLimit(1)
                                    Spacer()
                                    statusLabel(job)
                                }

                                if job.totalPages > 0 {
                                    ProgressView(
                                        value: Double(min(job.donePages, job.totalPages)),
                                        total: Double(max(1, job.totalPages))
                                    )
                                    .tint(AppTheme.accent(scheme))
                                }

                                HStack {
                                    Text("第 \(job.chapterIndex)/\(job.chapterTotal) 章 · \(job.donePages)/\(job.totalPages) 页" +
                                         (job.failedPages > 0 ? " · 缺 \(job.failedPages) 页" : ""))
                                        .font(.caption)
                                        .foregroundColor(AppTheme.textDim(scheme))
                                    Spacer()
                                    if job.status == .running {
                                        Button("取消") {
                                            store.cancelDownload(taskId: job.id)
                                        }
                                        .font(.caption)
                                        .foregroundColor(.red)
                                    }
                                }

                                if !job.errorMessage.isEmpty {
                                    Text(job.errorMessage)
                                        .font(.caption2)
                                        .foregroundColor(.red)
                                }
                            }
                            .padding(14)
                            .glassCard(scheme, cornerRadius: 16)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
            }
        }
    }

    private func statusLabel(_ job: DownloadTaskState) -> some View {
        let text: String
        let color: Color
        switch job.status {
        case .running:
            text = "下载中"; color = AppTheme.text(scheme)
        case .done:
            text = job.failedPages > 0 ? "缺 \(job.failedPages) 页" : "已完成"
            color = job.failedPages > 0 ? .orange : .green
        case .failed:
            text = "失败"; color = .red
        case .cancelled:
            text = "已取消"; color = .secondary
        }
        return Text(text)
            .font(.caption.weight(.semibold))
            .foregroundColor(color)
    }

    private func emptyView(icon: String, title: String, hint: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundColor(AppTheme.textDim(scheme))
            Text(title)
                .font(.headline)
                .foregroundColor(AppTheme.text(scheme))
            Text(hint)
                .font(.caption)
                .foregroundColor(AppTheme.textDim(scheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 70)
    }
}
