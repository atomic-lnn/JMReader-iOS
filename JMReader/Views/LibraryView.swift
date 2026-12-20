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

private enum LibraryRoute: Hashable {
    case album(String)
    case search(SearchRequest)
}

struct LibraryView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case favorites = "收藏"
        case authors = "作者"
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

    @State private var navPath: [LibraryRoute] = []
    @State private var selectedTab: Tab = .favorites
    @State private var visitedTabs: Set<Tab> = [.favorites]
    @State private var filterText = ""
    @State private var showingFilterBar = false
    @State private var readerLaunch: ReaderLaunchConfig?
    @State private var shareItem: IdentifiableShareURL?
    @State private var libraryAlert: String?
    @State private var isBusyOfflineTask = false
    @Namespace private var tabNamespace

    // 云端收藏与观看记录状态（仅登录后展示）
    @State private var favoritesSource: Int = 0   // 0=本地书架, 1=云端收藏
    @State private var cloudFolderId: String = "0"
    @State private var cloudOrder: JMFavoriteOrder = .favoriteTime
    @State private var cloudItems: [AlbumSummary] = []
    @State private var cloudFolders: [JMFavoriteFolder] = [JMFavoriteFolder(id: "0", name: "全部收藏")]
    @State private var cloudPage: Int = 1
    @State private var cloudTotal: Int = 0
    @State private var cloudLoading = false
    @State private var cloudError: String? = nil
    @State private var showingNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var renamingFolder: JMFavoriteFolder? = nil
    @State private var renameFolderName = ""

    @State private var historySource: Int = 0     // 0=本地历史, 1=云端观看
    @State private var watchItems: [AlbumSummary] = []
    @State private var watchPage: Int = 1
    @State private var watchTotal: Int = 0
    @State private var watchLoading = false
    @State private var watchError: String? = nil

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

                ZStack {
                    if visitedTabs.contains(.favorites) {
                        favoritesContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(selectedTab == .favorites ? 1 : 0)
                            .allowsHitTesting(selectedTab == .favorites)
                            .zIndex(selectedTab == .favorites ? 1 : 0)
                    }
                    if visitedTabs.contains(.authors) {
                        authorsContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(selectedTab == .authors ? 1 : 0)
                            .allowsHitTesting(selectedTab == .authors)
                            .zIndex(selectedTab == .authors ? 1 : 0)
                    }
                    if visitedTabs.contains(.history) {
                        historyContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(selectedTab == .history ? 1 : 0)
                            .allowsHitTesting(selectedTab == .history)
                            .zIndex(selectedTab == .history ? 1 : 0)
                    }
                    if visitedTabs.contains(.offline) {
                        offlineContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(selectedTab == .offline ? 1 : 0)
                            .allowsHitTesting(selectedTab == .offline)
                            .zIndex(selectedTab == .offline ? 1 : 0)
                    }
                    if visitedTabs.contains(.downloads) {
                        downloadsContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(selectedTab == .downloads ? 1 : 0)
                            .allowsHitTesting(selectedTab == .downloads)
                            .zIndex(selectedTab == .downloads ? 1 : 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) {
                    floatingLibraryHeader
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: navPath) { path in
                withAnimation(.easeInOut(duration: 0.2)) {
                    hideDock = !path.isEmpty
                }
            }
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .album(let aid):
                    AlbumDetailView(
                        albumId: aid,
                        onTagSearch: { req in navPath.append(.search(req)) },
                        onBack: { if !navPath.isEmpty { navPath.removeLast() } }
                    )
                case .search(let req):
                    ScopedSearchView(
                        request: req,
                        onOpenAlbum: { aid in navPath.append(.album(aid)) },
                        onBack: { if !navPath.isEmpty { navPath.removeLast() } }
                    )
                }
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
            .alert("新建云端收藏夹", isPresented: $showingNewFolderAlert) {
                TextField("收藏夹名称", text: $newFolderName)
                Button("取消", role: .cancel) { newFolderName = "" }
                Button("创建") {
                    let name = newFolderName
                    newFolderName = ""
                    Task { await createCloudFolder(name: name) }
                }
            }
            .alert("重命名收藏夹", isPresented: Binding(
                get: { renamingFolder != nil },
                set: { if !$0 { renamingFolder = nil } }
            )) {
                TextField("新名称", text: $renameFolderName)
                Button("取消", role: .cancel) { renamingFolder = nil }
                Button("保存") {
                    if let target = renamingFolder {
                        let name = renameFolderName
                        renamingFolder = nil
                        Task { await renameCloudFolder(folder: target, newName: name) }
                    }
                }
            }
            .onChange(of: store.isLoggedIn) { loggedIn in
                if !loggedIn {
                    favoritesSource = 0
                    historySource = 0
                    cloudItems.removeAll()
                    cloudFolders = [JMFavoriteFolder(id: "0", name: "全部收藏")]
                    watchItems.removeAll()
                }
            }
            .onAppear {
                hideDock = !navPath.isEmpty
            }
        }
    }

    private var floatingLibraryHeader: some View {
        VStack(spacing: 10) {
            HStack {
                Text("书架")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundColor(AppTheme.text(scheme))
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.84)) {
                        showingFilterBar.toggle()
                        if !showingFilterBar { filterText = "" }
                    }
                } label: {
                    Image(systemName: showingFilterBar ? "xmark" : "line.3.horizontal.decrease")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AppTheme.text(scheme))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .liquidGlassButtonStyle()
                .liquidGlassCircle(scheme)
            }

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
                .padding(.vertical, 10)
                .liquidGlassPill(scheme, interactive: false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            HStack(spacing: 3) {
                ForEach(Tab.allCases) { tab in
                    let active = (selectedTab == tab)
                    Button {
                        visitedTabs.insert(tab)
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                            selectedTab = tab
                        }
                    } label: {
                        Text(tabLabel(tab))
                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundColor(active ? AppTheme.text(scheme) : AppTheme.textDim(scheme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 2)
                            .background {
                                if active {
                                    Capsule()
                                        .fill(scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.085))
                                        .overlay {
                                            Capsule()
                                                .strokeBorder(
                                                    Color.white.opacity(scheme == .dark ? 0.14 : 0.50),
                                                    lineWidth: 0.5
                                                )
                                        }
                                        .matchedGeometryEffect(id: "library.activeTab", in: tabNamespace)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .liquidGlassButtonStyle()
                }
            }
            .padding(4)
            .liquidGlassPill(scheme, interactive: true)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(alignment: .top) {
            ScrollEdgeFade(edge: .top, height: 112)
                .ignoresSafeArea(edges: .top)
        }
    }

    private var needle: String {
        filterText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tabLabel(_ tab: Tab) -> String {
        switch tab {
        case .favorites:
            return store.favorites.isEmpty ? "收藏" : "收藏 \(store.favorites.count)"
        case .authors:
            return store.favoriteAuthors.isEmpty ? "作者" : "作者 \(store.favoriteAuthors.count)"
        case .history:
            return "历史"
        case .offline:
            return store.downloadedAlbums.isEmpty ? "离线" : "离线 \(store.downloadedAlbums.count)"
        case .downloads:
            let activeCount = store.activeDownloads.filter { $0.status == .running }.count
            return activeCount > 0 ? "下载 \(activeCount)" : "下载"
        }
    }

    // MARK: - Favorites (参考栞间：顶部「最近在读」横卡 + 下方「我的藏书」两列大封面，登录后支持本地/云端切换)

    private var favoritesContent: some View {
        VStack(spacing: 8) {
            if store.isLoggedIn {
                HStack(spacing: 8) {
                    sourceChip("本地书架 (\(store.favorites.count))", active: favoritesSource == 0) {
                        favoritesSource = 0
                    }
                    sourceChip(
                        cloudTotal > 0 ? "云端收藏 (\(cloudTotal))" : "云端收藏",
                        active: favoritesSource == 1
                    ) {
                        favoritesSource = 1
                        if cloudItems.isEmpty && !cloudLoading {
                            Task { await loadCloudFavorites(reset: true) }
                        }
                    }
                    Spacer()
                    if favoritesSource == 1 {
                        Button {
                            Task { await loadCloudFavorites(reset: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.medium))
                                .foregroundColor(AppTheme.text(scheme))
                                .padding(7)
                                .glassPill(scheme)
                        }
                        .buttonStyle(GlassPressStyle())
                    }
                }
                .padding(.horizontal, 18)
            }

            if store.isLoggedIn && favoritesSource == 1 {
                cloudFavoritesContent
            } else {
                localFavoritesContent
            }
        }
    }

    private var localFavoritesContent: some View {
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
                            NavigationLink(value: LibraryRoute.album(recent.id)) {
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
                                            .font(.system(size: 17, weight: .medium))
                                            .foregroundColor(AppTheme.text(scheme))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Text("第 \(recent.chapterIndex) 话 · \(recent.page) / \(max(1, recent.count)) 页")
                                            .font(.caption)
                                            .foregroundColor(AppTheme.textDim(scheme))
                                        Spacer(minLength: 4)
                                        HStack(spacing: 4) {
                                            Text("继续阅读")
                                                .font(.subheadline.weight(.medium))
                                            Image(systemName: "arrow.right")
                                                .font(.caption.weight(.medium))
                                        }
                                        .foregroundColor(AppTheme.text(scheme))
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(12)
                                .glassCard(scheme, cornerRadius: 16)
                            }
                            .buttonStyle(GlassPressStyle())
                        }

                        // 「我的藏书」区块
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("我的藏书")
                                    .font(.system(size: 20, weight: .medium))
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

                                        NavigationLink(value: LibraryRoute.album(fav.id)) {
                                            AlbumCardView(
                                                albumId: fav.id,
                                                title: fav.title,
                                                subtitle: sub,
                                                progressRatio: ratio
                                            )
                                        }
                                        .buttonStyle(GlassPressStyle())
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
                .liquidScrollEdge()
            }
        }
    }

    // MARK: - Favorite Authors

    private var authorsContent: some View {
        let rows = store.favoriteAuthors.filter { item in
            needle.isEmpty || ChineseTextHelper.matches(item.name, query: needle)
        }
        return Group {
            if rows.isEmpty {
                emptyView(
                    icon: "person.crop.circle",
                    title: needle.isEmpty ? "还没有收藏作者" : "没有匹配的收藏作者",
                    hint: "在作品详情页或作者搜索页点击星标即可收藏喜欢的作者"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(rows) { author in
                            HStack(spacing: 12) {
                                NavigationLink(value: LibraryRoute.search(SearchRequest(keyword: author.name, scope: .author))) {
                                    HStack(spacing: 12) {
                                        if !author.sampleAlbumId.isEmpty {
                                            CoverImageView(albumId: author.sampleAlbumId)
                                                .frame(width: 52, height: 68)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        } else {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(AppTheme.card(scheme).opacity(scheme == .dark ? 0.92 : 0.94))
                                                .frame(width: 52, height: 68)
                                                .overlay(
                                                    Image(systemName: "person.fill")
                                                        .font(.system(size: 20))
                                                        .foregroundColor(AppTheme.textDim(scheme))
                                                )
                                        }

                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(author.name)
                                                .font(.subheadline)
                                                .foregroundColor(AppTheme.text(scheme))
                                                .lineLimit(2)
                                            Text("点击查看该作者全部作品")
                                                .font(.caption)
                                                .foregroundColor(AppTheme.textDim(scheme))
                                        }
                                        Spacer(minLength: 4)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(GlassPressStyle())

                                Button {
                                    store.removeFavoriteAuthor(author.name)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                } label: {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundColor(AppTheme.starAccent(scheme))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(GlassPressStyle())
                                .accessibilityLabel("取消收藏作者 \(author.name)")
                            }
                            .padding(10)
                            .glassCard(scheme, cornerRadius: 14)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
                .liquidScrollEdge()
            }
        }
    }

    // MARK: - History

    private var historyContent: some View {
        VStack(spacing: 8) {
            if store.isLoggedIn {
                HStack(spacing: 8) {
                    sourceChip("本地历史 (\(store.history.count))", active: historySource == 0) {
                        historySource = 0
                    }
                    sourceChip(
                        watchTotal > 0 ? "云端观看 (\(watchTotal))" : "云端观看",
                        active: historySource == 1
                    ) {
                        historySource = 1
                        if watchItems.isEmpty && !watchLoading {
                            Task { await loadCloudWatchList(reset: true) }
                        }
                    }
                    Spacer()
                    if historySource == 1 {
                        Button {
                            Task { await loadCloudWatchList(reset: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.medium))
                                .foregroundColor(AppTheme.text(scheme))
                                .padding(7)
                                .glassPill(scheme)
                        }
                        .buttonStyle(GlassPressStyle())
                    }
                }
                .padding(.horizontal, 18)
            }

            if store.isLoggedIn && historySource == 1 {
                cloudWatchListContent
            } else {
                localHistoryContent
            }
        }
    }

    private var localHistoryContent: some View {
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
                            NavigationLink(value: LibraryRoute.album(entry.id)) {
                                HStack(spacing: 12) {
                                    CoverImageView(albumId: entry.id)
                                        .frame(width: 60, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(entry.title.isEmpty ? "JM\(entry.id)" : entry.title)
                                            .font(.subheadline)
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
                            .buttonStyle(GlassPressStyle())
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
                .liquidScrollEdge()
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
                            .buttonStyle(GlassPressStyle())
                            .contextMenu {
                                Button {
                                    Task {
                                        guard !isBusyOfflineTask else { return }
                                        isBusyOfflineTask = true
                                        let stats = await store.verifyAndRepairDownloadedAlbum(id: album.id)
                                        isBusyOfflineTask = false
                                        if stats.unchecked > 0 {
                                            libraryAlert = "已检查本地记录，补齐 \(stats.repaired) 页，仍缺 \(stats.failed) 页。另有 \(stats.unchecked) 章无法核对总页数，请联网后重试。"
                                        } else if stats.broken == 0 {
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
                .liquidScrollEdge()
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
                    if store.activeDownloads.contains(where: { $0.status == .done || $0.status == .cancelled }) {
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
                                        .font(.subheadline.weight(.medium))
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
                                        Button("暂停") { store.pauseDownload(taskId: job.id) }
                                    } else if job.status == .paused || job.status == .failed {
                                        Button(job.status == .paused ? "继续" : "重试") {
                                            store.resumeDownload(taskId: job.id)
                                        }
                                    }
                                    if job.status != .done && job.status != .cancelled {
                                        Button("取消") { store.cancelDownload(taskId: job.id) }
                                    }
                                }

                                if !job.errorMessage.isEmpty {
                                    Text(job.errorMessage)
                                        .font(.caption2)
                                        .foregroundColor(.primary)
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
        case .paused:
            text = "已暂停"; color = .secondary
        case .done:
            text = job.failedPages > 0 ? "缺 \(job.failedPages) 页" : "已完成"
            color = AppTheme.text(scheme)
        case .failed:
            text = "失败"; color = .primary
        case .cancelled:
            text = "已取消"; color = .secondary
        }
        return Text(text)
            .font(.caption.weight(.medium))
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

    // MARK: - Cloud Favorites & Watch List

    private func sourceChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .medium : .regular))
                .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.text(scheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassChoice(scheme, selected: active)
        }
        .buttonStyle(GlassPressStyle())
    }

    private var cloudFavoritesContent: some View {
        let filtered = cloudItems.filter { item in
            needle.isEmpty
                || ChineseTextHelper.matches(item.title, query: needle)
                || ChineseTextHelper.matches(item.author, query: needle)
                || item.id.contains(needle)
        }

        return VStack(spacing: 8) {
            // 收藏夹分组横向选择条
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(cloudFolders) { folder in
                        let active = (cloudFolderId == folder.id)
                        Button {
                            if cloudFolderId != folder.id {
                                cloudFolderId = folder.id
                                Task { await loadCloudFavorites(reset: true) }
                            }
                        } label: {
                            Text(folder.name)
                                .font(.caption.weight(active ? .medium : .regular))
                                .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.text(scheme))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .glassChoice(scheme, selected: active)
                        }
                        .buttonStyle(GlassPressStyle())
                        .contextMenu {
                            if folder.id != "0" {
                                Button {
                                    renameFolderName = folder.name
                                    renamingFolder = folder
                                } label: {
                                    Label("重命名收藏夹", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    Task { await deleteCloudFolder(folder: folder) }
                                } label: {
                                    Label("删除空收藏夹", systemImage: "trash")
                                }
                            }
                        }
                    }

                    Button {
                        newFolderName = ""
                        showingNewFolderAlert = true
                    } label: {
                        Label("新建", systemImage: "folder.badge.plus")
                            .font(.caption.weight(.medium))
                            .foregroundColor(AppTheme.text(scheme))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .glassPill(scheme)
                    }
                    .buttonStyle(GlassPressStyle())
                }
                .padding(.horizontal, 18)
            }

            // 排序与同步操作条
            HStack(spacing: 8) {
                ForEach(JMFavoriteOrder.allCases) { ord in
                    sourceChip(ord.title, active: cloudOrder == ord) {
                        if cloudOrder != ord {
                            cloudOrder = ord
                            Task { await loadCloudFavorites(reset: true) }
                        }
                    }
                }
                Spacer()
                if !cloudItems.isEmpty {
                    Button {
                        let added = store.mergeCloudFavoritesIntoLocal(cloudItems)
                        libraryAlert = added > 0
                            ? "已将 \(added) 部云端作品同步合并到本地书架（原有本地收藏不受影响）。"
                            : "当前页云端作品均已在本地书架中。"
                    } label: {
                        Label("同步到本地", systemImage: "square.and.arrow.down")
                            .font(.caption.weight(.medium))
                            .foregroundColor(AppTheme.text(scheme))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .glassPill(scheme)
                    }
                    .buttonStyle(GlassPressStyle())
                }
            }
            .padding(.horizontal, 18)

            if cloudLoading && cloudItems.isEmpty {
                ProgressView("正在加载云端收藏…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, 70)
            } else if let cloudError, cloudItems.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "icloud.slash")
                        .font(.system(size: 34))
                        .foregroundColor(AppTheme.textDim(scheme))
                    Text(cloudError)
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("重试") {
                        Task { await loadCloudFavorites(reset: true) }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundColor(AppTheme.accentForeground(scheme))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .glassChoice(scheme, selected: true)
                    .buttonStyle(GlassPressStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 70)
            } else if filtered.isEmpty {
                emptyView(icon: "icloud", title: "该收藏夹暂无作品", hint: "在作品详情页点击云端图标即可同步收藏")
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(filtered) { item in
                                NavigationLink(value: LibraryRoute.album(item.id)) {
                                    AlbumCardView(
                                        albumId: item.id,
                                        title: item.title,
                                        subtitle: item.author.isEmpty ? "JM\(item.id)" : item.author,
                                        progressRatio: nil
                                    )
                                }
                                .buttonStyle(GlassPressStyle())
                                .contextMenu {
                                    Button {
                                        _ = store.mergeCloudFavoritesIntoLocal([item])
                                        libraryAlert = "已加入本地书架"
                                    } label: {
                                        Label("同时加入本地书架", systemImage: "star")
                                    }

                                    let customFolders = cloudFolders.filter { $0.id != "0" && $0.id != cloudFolderId }
                                    if !customFolders.isEmpty {
                                        Menu("移动到收藏夹") {
                                            ForEach(customFolders) { target in
                                                Button(target.name) {
                                                    Task { await moveCloudAlbum(item.id, to: target) }
                                                }
                                            }
                                        }
                                    }

                                    Button(role: .destructive) {
                                        Task { await removeCloudFavorite(item.id) }
                                    } label: {
                                        Label("移出云端收藏", systemImage: "icloud.slash")
                                    }
                                }
                            }
                        }

                        if cloudItems.count < cloudTotal {
                            Button {
                                Task { await loadCloudFavorites(reset: false) }
                            } label: {
                                HStack(spacing: 6) {
                                    if cloudLoading { ProgressView().scaleEffect(0.8) }
                                    Text(cloudLoading ? "加载中…" : "加载更多（\(cloudItems.count)/\(cloudTotal)）")
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundColor(AppTheme.text(scheme))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .glassPill(scheme)
                            }
                            .buttonStyle(GlassPressStyle())
                            .disabled(cloudLoading)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
            }
        }
    }

    private var cloudWatchListContent: some View {
        let filtered = watchItems.filter { item in
            needle.isEmpty
                || ChineseTextHelper.matches(item.title, query: needle)
                || ChineseTextHelper.matches(item.author, query: needle)
                || item.id.contains(needle)
        }

        return Group {
            if watchLoading && watchItems.isEmpty {
                ProgressView("正在加载云端观看记录…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, 70)
            } else if let watchError, watchItems.isEmpty {
                VStack(spacing: 12) {
                    Text(watchError)
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("重试") {
                        Task { await loadCloudWatchList(reset: true) }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundColor(AppTheme.accentForeground(scheme))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .glassChoice(scheme, selected: true)
                    .buttonStyle(GlassPressStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 70)
            } else if filtered.isEmpty {
                emptyView(icon: "clock.arrow.circlepath", title: "云端观看记录为空", hint: "登录账号阅读后的云端历史会显示在这里")
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(filtered) { item in
                                NavigationLink(value: LibraryRoute.album(item.id)) {
                                    AlbumCardView(
                                        albumId: item.id,
                                        title: item.title,
                                        subtitle: item.author.isEmpty ? "JM\(item.id)" : item.author,
                                        progressRatio: nil
                                    )
                                }
                                .buttonStyle(GlassPressStyle())
                            }
                        }

                        if watchItems.count < watchTotal {
                            Button {
                                Task { await loadCloudWatchList(reset: false) }
                            } label: {
                                HStack(spacing: 6) {
                                    if watchLoading { ProgressView().scaleEffect(0.8) }
                                    Text(watchLoading ? "加载中…" : "加载更多（\(watchItems.count)/\(watchTotal)）")
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundColor(AppTheme.text(scheme))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .glassPill(scheme)
                            }
                            .buttonStyle(GlassPressStyle())
                            .disabled(watchLoading)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 96)
                }
            }
        }
    }

    private func loadCloudFavorites(reset: Bool) async {
        guard !cloudLoading else { return }
        cloudLoading = true
        cloudError = nil
        let targetPage = reset ? 1 : cloudPage + 1
        do {
            let page = try await store.api.favoriteFolder(
                page: targetPage,
                folderId: cloudFolderId,
                order: cloudOrder
            )
            cloudFolders = page.folders
            store.cloudFolders = page.folders
            cloudTotal = page.total
            if reset {
                cloudItems = page.items
                cloudPage = 1
            } else {
                let existing = Set(cloudItems.map(\.id))
                cloudItems.append(contentsOf: page.items.filter { !existing.contains($0.id) })
                cloudPage = targetPage
            }
            store.cloudFavoriteIds.formUnion(page.items.map(\.id))
        } catch {
            cloudError = error.localizedDescription
        }
        cloudLoading = false
    }

    private func loadCloudWatchList(reset: Bool) async {
        guard !watchLoading else { return }
        watchLoading = true
        watchError = nil
        let targetPage = reset ? 1 : watchPage + 1
        do {
            let res = try await store.api.cloudWatchList(page: targetPage)
            watchTotal = res.total
            if reset {
                watchItems = res.items
                watchPage = 1
            } else {
                let existing = Set(watchItems.map(\.id))
                watchItems.append(contentsOf: res.items.filter { !existing.contains($0.id) })
                watchPage = targetPage
            }
        } catch {
            watchError = error.localizedDescription
        }
        watchLoading = false
    }

    private func createCloudFolder(name: String) async {
        do {
            let msg = try await store.api.createFavoriteFolder(name: name)
            libraryAlert = msg
            await loadCloudFavorites(reset: true)
        } catch {
            libraryAlert = "新建收藏夹失败：\(error.localizedDescription)"
        }
    }

    private func renameCloudFolder(folder: JMFavoriteFolder, newName: String) async {
        do {
            let msg = try await store.api.renameFavoriteFolder(folderId: folder.id, name: newName)
            libraryAlert = msg
            await loadCloudFavorites(reset: true)
        } catch {
            libraryAlert = "重命名失败：\(error.localizedDescription)"
        }
    }

    private func deleteCloudFolder(folder: JMFavoriteFolder) async {
        do {
            let msg = try await store.api.deleteFavoriteFolder(folderId: folder.id)
            if cloudFolderId == folder.id { cloudFolderId = "0" }
            libraryAlert = msg
            await loadCloudFavorites(reset: true)
        } catch {
            libraryAlert = "删除失败：\(error.localizedDescription)"
        }
    }

    private func moveCloudAlbum(_ albumId: String, to folder: JMFavoriteFolder) async {
        do {
            let msg = try await store.api.moveFavoriteAlbum(albumId: albumId, folderId: folder.id)
            libraryAlert = msg
            await loadCloudFavorites(reset: true)
        } catch {
            libraryAlert = "移动失败：\(error.localizedDescription)"
        }
    }

    private func removeCloudFavorite(_ albumId: String) async {
        do {
            let res = try await store.toggleCloudFavorite(albumId: albumId)
            cloudItems.removeAll { $0.id == albumId }
            cloudTotal = max(0, cloudTotal - 1)
            libraryAlert = res.message
        } catch {
            libraryAlert = "移出云端收藏失败：\(error.localizedDescription)"
        }
    }
}
