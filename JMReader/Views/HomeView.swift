import SwiftUI

private enum HomeRoute: Hashable {
    case album(String)
    case promote(PromoteSection)
    case search(SearchRequest)
}

struct HomeView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let onTagSearch: (SearchRequest) -> Void
    @Binding var hideDock: Bool

    @State private var navPath: [HomeRoute] = []
    @State private var activeTab: DiscoverSectionTab = .promote
    @State private var visitedTabs: Set<DiscoverSectionTab> = [.promote]

    // 推荐（/promote）
    @State private var promoteSections: [PromoteSection] = []
    @State private var isLoadingPromote = false
    @State private var promoteError: String?

    // 最新（/latest）
    @State private var latestItems: [AlbumSummary] = []
    @State private var latestPage = 1
    @State private var latestHasMore = true
    @State private var isLoadingLatest = false
    @State private var latestError: String?

    // 热门榜（/categories/filter）
    @State private var kind: RankingKind = .week
    @State private var items: [AlbumSummary] = []
    @State private var page = 1
    @State private var total = 0
    @State private var fallbackNotice = false
    @State private var isLoading = false
    @State private var errorMessage: String?

    @State private var showingDirectJump = false
    @State private var directCodeInput = ""
    @State private var directJumpError: String?
    @Namespace private var tabNamespace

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
                    if visitedTabs.contains(.promote) {
                        promoteContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(activeTab == .promote ? 1 : 0)
                            .allowsHitTesting(activeTab == .promote)
                            .zIndex(activeTab == .promote ? 1 : 0)
                    }
                    if visitedTabs.contains(.latest) {
                        latestContent
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .opacity(activeTab == .latest ? 1 : 0)
                            .allowsHitTesting(activeTab == .latest)
                            .zIndex(activeTab == .latest ? 1 : 0)
                    }
                    if visitedTabs.contains(.ranking) {
                        VStack(spacing: 0) {
                            rankingContent
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .opacity(activeTab == .ranking ? 1 : 0)
                        .allowsHitTesting(activeTab == .ranking)
                        .zIndex(activeTab == .ranking ? 1 : 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) {
                    floatingHeader
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .alert("车号直达", isPresented: $showingDirectJump) {
                TextField("输入车号（如 422866 或 JM422866）", text: $directCodeInput)
                    .keyboardType(.asciiCapable)
                Button("取消", role: .cancel) {}
                Button("直达") {
                    jumpByCode(directCodeInput)
                }
            } message: {
                Text("输入作品车号直接打开详情页，支持自动提取纯数字。")
            }
            .alert("车号格式无效", isPresented: Binding(
                get: { directJumpError != nil },
                set: { if !$0 { directJumpError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(directJumpError ?? "")
            }
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .album(let aid):
                    AlbumDetailView(
                        albumId: aid,
                        onTagSearch: { req in navPath.append(.search(req)) },
                        onBack: { if !navPath.isEmpty { navPath.removeLast() } }
                    )
                case .promote(let section):
                    PromoteSectionDetailView(section: section)
                case .search(let req):
                    ScopedSearchView(
                        request: req,
                        onOpenAlbum: { aid in navPath.append(.album(aid)) },
                        onBack: { if !navPath.isEmpty { navPath.removeLast() } }
                    )
                }
            }
            .onChange(of: navPath) { path in
                withAnimation(.easeInOut(duration: 0.2)) {
                    hideDock = !path.isEmpty
                }
            }
            .onAppear {
                hideDock = !navPath.isEmpty
            }
            .task {
                ensureTabLoaded(activeTab)
            }
        }
    }

    // MARK: - 顶部悬浮 Liquid Glass 标题栏与三段切换

    private var floatingHeader: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center) {
                Text("发现")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundColor(AppTheme.text(scheme))
                Spacer()
                Button {
                    directCodeInput = ""
                    showingDirectJump = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "number")
                            .font(.system(size: 12, weight: .semibold))
                        Text("车号直达")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundColor(AppTheme.text(scheme))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Capsule())
                }
                .liquidGlassButtonStyle()
                .liquidGlassPill(scheme)
                .accessibilityIdentifier("home.directJump")
            }

            HStack(spacing: 3) {
                ForEach(DiscoverSectionTab.allCases) { tab in
                    let active = (activeTab == tab)
                    Button {
                        if activeTab != tab {
                            visitedTabs.insert(tab)
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                activeTab = tab
                            }
                            ensureTabLoaded(tab)
                        }
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                            .foregroundColor(active ? AppTheme.text(scheme) : AppTheme.textDim(scheme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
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
                                        .matchedGeometryEffect(id: "home.activeTab", in: tabNamespace)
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

    // MARK: - 推荐（/promote）

    @ViewBuilder
    private var promoteContent: some View {
        if let promoteError, promoteSections.isEmpty {
            errorStateView(title: "推荐加载失败", message: promoteError) {
                Task { await loadPromote() }
            }
        } else if isLoadingPromote && promoteSections.isEmpty {
            ProgressView("正在加载推荐内容…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(promoteSections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(section.title)
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundColor(AppTheme.text(scheme))
                                Spacer()
                                NavigationLink(value: HomeRoute.promote(section)) {
                                    HStack(spacing: 3) {
                                        Text("查看更多")
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.medium))
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(AppTheme.textDim(scheme))
                                }
                                .buttonStyle(GlassPressStyle())
                            }
                            .padding(.horizontal, 18)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(section.items) { album in
                                        NavigationLink(value: HomeRoute.album(album.id)) {
                                            AlbumCardView(
                                                albumId: album.id,
                                                title: album.title,
                                                subtitle: album.author.isEmpty ? "JM\(album.id)" : album.author
                                            )
                                            .frame(width: 132)
                                        }
                                        .buttonStyle(GlassPressStyle())
                                    }
                                }
                                .padding(.horizontal, 18)
                            }
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 96)
            }
            .liquidScrollEdge()
            .refreshable {
                await loadPromote(forceRefresh: true)
            }
        }
    }

    // MARK: - 最新（/latest）

    @ViewBuilder
    private var latestContent: some View {
        if let latestError, latestItems.isEmpty {
            errorStateView(title: "最新漫画加载失败", message: latestError) {
                Task { await loadLatest(reset: true) }
            }
        } else if isLoadingLatest && latestItems.isEmpty {
            ProgressView("正在加载最新漫画…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(latestItems) { album in
                        NavigationLink(value: HomeRoute.album(album.id)) {
                            AlbumCardView(
                                albumId: album.id,
                                title: album.title,
                                subtitle: album.author.isEmpty ? "JM\(album.id)" : album.author
                            )
                        }
                        .buttonStyle(GlassPressStyle())
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)

                if !latestItems.isEmpty {
                    HStack {
                        if isLoadingLatest {
                            ProgressView()
                        } else if latestHasMore {
                            Button {
                                Task { await loadLatest(reset: false) }
                            } label: {
                                Text("加载下一页（第 \(latestPage + 1) 页）")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 9)
                                    .liquidGlassPill(scheme)
                            }
                            .buttonStyle(GlassPressStyle())
                        } else {
                            Text("已显示全部 \(latestItems.count) 部作品")
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                        }
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 96)
                }
            }
            .liquidScrollEdge()
            .refreshable {
                await loadLatest(reset: true)
            }
        }
    }

    // MARK: - 热门榜（周/月/日/最多爱心/总排行/最多图片）

    @ViewBuilder
    private var rankingContent: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(RankingKind.allCases) { item in
                    let active = (kind == item)
                    Button {
                        if kind != item {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                kind = item
                                items = []
                                fallbackNotice = false
                            }
                            Task { await load(reset: true) }
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12.5, weight: active ? .medium : .regular))
                            .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6.5)
                            .glassChoice(scheme, selected: active)
                    }
                    .buttonStyle(GlassPressStyle())
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.bottom, 10)

        if fallbackNotice {
            Text("今日榜单凌晨重置暂无数据，已自动显示本周热门")
                .font(.caption)
                .foregroundColor(AppTheme.textDim(scheme))
                .padding(.bottom, 6)
        }

        if let errorMessage, items.isEmpty {
            errorStateView(title: "榜单加载失败", message: errorMessage) {
                Task { await load(reset: true) }
            }
        } else if isLoading && items.isEmpty {
            ProgressView("正在加载\(kind.title)…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, album in
                        NavigationLink(value: HomeRoute.album(album.id)) {
                            AlbumCardView(
                                albumId: album.id,
                                title: album.title,
                                subtitle: album.author.isEmpty ? "JM\(album.id)" : album.author,
                                badge: String(format: "%02d", idx + 1)
                            )
                        }
                        .buttonStyle(GlassPressStyle())
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)

                if !items.isEmpty {
                    HStack {
                        if isLoading {
                            ProgressView()
                        } else if items.count < total || items.count % 80 == 0 {
                            Button {
                                Task { await load(reset: false) }
                            } label: {
                                Text("加载下一页（第 \(page + 1) 页）")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 9)
                                    .liquidGlassPill(scheme)
                            }
                            .buttonStyle(GlassPressStyle())
                        } else {
                            Text("共 \(items.count) 部作品")
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                        }
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 96)
                }
            }
            .liquidScrollEdge()
            .refreshable {
                await load(reset: true, forceRefresh: true)
            }
        }
    }

    private func errorStateView(title: String, message: String, onRetry: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 38))
                .foregroundColor(AppTheme.textDim(scheme))
            Text(title)
                .font(.headline)
                .foregroundColor(AppTheme.text(scheme))
            Text(message)
                .font(.caption)
                .foregroundColor(AppTheme.textDim(scheme))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button(action: onRetry) {
                Text("重试")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(AppTheme.accentForeground(scheme))
                    .padding(.horizontal, 26)
                    .padding(.vertical, 10)
                    .glassChoice(scheme, selected: true)
            }
            .buttonStyle(GlassPressStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions & Loaders

    private func ensureTabLoaded(_ tab: DiscoverSectionTab) {
        switch tab {
        case .promote:
            if promoteSections.isEmpty && !isLoadingPromote {
                Task { await loadPromote() }
            }
        case .latest:
            if latestItems.isEmpty && !isLoadingLatest {
                Task { await loadLatest(reset: true) }
            }
        case .ranking:
            if items.isEmpty && !isLoading {
                Task { await load(reset: true) }
            }
        }
    }

    private func jumpByCode(_ raw: String) {
        let digits = raw.filter(\.isNumber)
        guard digits.count >= 4 else {
            directJumpError = "请输入有效的数字车号（如 422866）。"
            return
        }
        navPath.append(.album(digits))
    }

    private func loadPromote(forceRefresh: Bool = false) async {
        if isLoadingPromote { return }
        isLoadingPromote = true
        promoteError = nil
        do {
            promoteSections = try await store.api.promoteSections(forceRefresh: forceRefresh)
        } catch is CancellationError {
            isLoadingPromote = false
            return
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            isLoadingPromote = false
            return
        } catch {
            promoteError = error.localizedDescription
        }
        isLoadingPromote = false
    }

    private func loadLatest(reset: Bool) async {
        if isLoadingLatest && !reset { return }
        isLoadingLatest = true
        latestError = nil
        let targetPage = reset ? 1 : (latestPage + 1)
        do {
            let list = try await store.api.latest(page: targetPage)
            if reset {
                latestItems = list
                latestHasMore = !list.isEmpty
            } else {
                let existing = Set(latestItems.map(\.id))
                let fresh = list.filter { !existing.contains($0.id) }
                latestItems.append(contentsOf: fresh)
                latestHasMore = !list.isEmpty
            }
            latestPage = targetPage
        } catch is CancellationError {
            isLoadingLatest = false
            return
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            isLoadingLatest = false
            return
        } catch {
            latestError = error.localizedDescription
        }
        isLoadingLatest = false
    }

    private func load(reset: Bool, forceRefresh: Bool = false) async {
        if isLoading && !reset { return }
        isLoading = true
        errorMessage = nil
        let targetPage = reset ? 1 : (page + 1)
        let reqKind = kind
        do {
            let resp = try await store.api.ranking(
                kind: reqKind,
                category: .all,
                page: targetPage,
                forceRefresh: forceRefresh
            )
            guard reqKind == kind else { return }
            if reset {
                items = resp.items
            } else {
                let existing = Set(items.map(\.id))
                let fresh = resp.items.filter { !existing.contains($0.id) }
                items.append(contentsOf: fresh)
            }
            page = resp.page
            total = resp.total
            fallbackNotice = resp.fallbackToWeek
        } catch is CancellationError {
            isLoading = false
            return
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            isLoading = false
            return
        } catch {
            if reqKind == kind {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }
}

private struct PromoteSectionDetailView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let section: PromoteSection

    @State private var items: [AlbumSummary]
    @State private var page = 1
    @State private var total: Int
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var didInitialLoad = false

    init(section: PromoteSection) {
        self.section = section
        _items = State(initialValue: section.items)
        _total = State(initialValue: section.items.count)
    }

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
        ZStack(alignment: .top) {
            AppTheme.ambientBackground(scheme)

            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(items) { album in
                        NavigationLink(value: HomeRoute.album(album.id)) {
                            AlbumCardView(
                                albumId: album.id,
                                title: album.title,
                                subtitle: album.author.isEmpty ? "JM\(album.id)" : album.author
                            )
                        }
                        .buttonStyle(GlassPressStyle())
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 60)

                if isLoading {
                    ProgressView().padding(.vertical, 20)
                } else if let errorMessage, items.isEmpty {
                    VStack(spacing: 10) {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                        Button("重试") {
                            Task { await load(reset: true) }
                        }
                        .font(.caption.weight(.medium))
                    }
                    .padding(.vertical, 32)
                } else if items.count < total || (items.count > 0 && items.count % 20 == 0) {
                    Button {
                        Task { await load(reset: false) }
                    } label: {
                        Text("加载下一页（第 \(page + 1) 页）")
                            .font(.caption.weight(.medium))
                            .foregroundColor(AppTheme.text(scheme))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 9)
                            .liquidGlassPill(scheme)
                    }
                    .buttonStyle(GlassPressStyle())
                    .padding(.top, 18)
                }
                Color.clear.frame(height: 32)
            }
            .liquidScrollEdge()
            .refreshable {
                await load(reset: true)
            }
        }
        .swipeBack { goBack() }
        .overlay(alignment: .top) {
            // 顶部悬浮液态玻璃导航栏
            ZStack {
                ScrollEdgeFade(edge: .top, height: 68)
                    .ignoresSafeArea(edges: .top)

                GlassGroup(spacing: 10) {
                    HStack {
                        GlassBackButton(action: goBack)

                        Spacer()

                        Text(section.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(AppTheme.text(scheme))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .liquidGlassPill(scheme, interactive: false)

                        Spacer()

                        Color.clear.frame(width: 44, height: 44)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            guard !didInitialLoad else { return }
            didInitialLoad = true
            await load(reset: true)
        }
    }

    private func goBack() {
        dismiss()
    }

    private func load(reset: Bool) async {
        if isLoading && !reset { return }
        isLoading = true
        errorMessage = nil
        let targetPage = reset ? 1 : (page + 1)
        do {
            let res = try await store.api.promoteList(section: section, page: targetPage)
            if reset {
                if !res.items.isEmpty {
                    items = res.items
                }
            } else {
                let existing = Set(items.map(\.id))
                items.append(contentsOf: res.items.filter { !existing.contains($0.id) })
            }
            page = targetPage
            total = max(res.total, items.count)
        } catch is CancellationError {
            isLoading = false
            return
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            isLoading = false
            return
        } catch {
            if items.isEmpty {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }
}
