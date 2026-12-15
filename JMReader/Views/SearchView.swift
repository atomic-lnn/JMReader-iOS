import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var externalRequest: SearchRequest?
    let onTagSearch: (SearchRequest) -> Void
    @Binding var hideDock: Bool

    @State private var navPath: [String] = []
    @State private var query = ""
    @State private var activeKeyword = ""
    @State private var selectedCategory: JMComicCategory = .all
    @State private var scope: SearchScope = .all
    @State private var timeRange: SearchTimeRange = .all
    @State private var order: SearchOrder = .latest
    @State private var items: [AlbumSummary] = []
    @State private var page = 1
    @State private var total = 0
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var hotTags: [String] = []

    private var columns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 14)]
        }
        return [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
        ]
    }

    private var isBrowsingCategory: Bool {
        activeKeyword.isEmpty && selectedCategory != .all
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ZStack {
                AppTheme.ambientBackground(scheme)

                VStack(spacing: 0) {
                    // 顶部大标题
                    HStack {
                        Text("搜索")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundColor(AppTheme.text(scheme))
                        Spacer()
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                    // 栞间式轻盈圆角搜索框
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(AppTheme.textDim(scheme))
                        TextField("搜索作品、作者、标签（简繁互通）或车号", text: $query)
                            .font(.system(size: 14))
                            .foregroundColor(AppTheme.text(scheme))
                            .submitLabel(.search)
                            .onSubmit {
                                selectedCategory = .all
                                Task { await runSearch(query, reset: true) }
                            }
                        if !query.isEmpty {
                            Button {
                                query = ""
                                activeKeyword = ""
                                items = []
                                page = 1
                                total = 0
                                isLoading = false
                                errorMessage = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(AppTheme.textDim(scheme))
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(AppTheme.card(scheme))
                    )
                    .padding(.horizontal, 18)

                    // 搜索维度（综合 / 作者 / 标签）+ 时间范围
                    HStack(spacing: 6) {
                        ForEach(SearchScope.allCases) { s in
                            let active = (scope == s)
                            Button {
                                if scope != s {
                                    scope = s
                                    if !activeKeyword.isEmpty {
                                        Task { await runSearch(activeKeyword, reset: true) }
                                    }
                                }
                            } label: {
                                Text(s.title)
                                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                                    .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5.5)
                                    .background(
                                        Capsule().fill(active ? AppTheme.accent(scheme) : AppTheme.card(scheme))
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer()

                        Menu {
                            ForEach(SearchTimeRange.allCases) { range in
                                Button {
                                    if timeRange != range {
                                        timeRange = range
                                        if !activeKeyword.isEmpty {
                                            Task { await runSearch(activeKeyword, reset: true) }
                                        }
                                    }
                                } label: {
                                    if timeRange == range {
                                        Label(range.title, systemImage: "checkmark")
                                    } else {
                                        Text(range.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(timeRange.title)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(timeRange == .all ? AppTheme.textDim(scheme) : AppTheme.text(scheme))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .background(Capsule().fill(AppTheme.card(scheme)))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)

                    // 分类筛选栏（搜索栏下方，参考栞间题材筛选风格）
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(JMComicCategory.allCases) { cat in
                                let active = (selectedCategory == cat && activeKeyword.isEmpty)
                                Button {
                                    selectCategory(cat)
                                } label: {
                                    Text(cat.title)
                                        .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                                        .foregroundColor(active ? AppTheme.text(scheme) : AppTheme.textDim(scheme))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background {
                                            if active {
                                                Capsule()
                                                    .fill(AppTheme.card(scheme))
                                                    .overlay(Capsule().stroke(AppTheme.stroke(scheme), lineWidth: 0.7))
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                    }

                    if !activeKeyword.isEmpty || selectedCategory != .all {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(SearchOrder.allCases) { item in
                                    let active = (order == item)
                                    Button {
                                        if order != item {
                                            order = item
                                            if isBrowsingCategory {
                                                Task { await loadCategory(selectedCategory, reset: true) }
                                            } else {
                                                Task { await runSearch(activeKeyword, reset: true) }
                                            }
                                        }
                                    } label: {
                                        Text(item.title)
                                            .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                                            .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6.5)
                                            .background {
                                                if active {
                                                    Capsule()
                                                        .fill(AppTheme.accent(scheme))
                                                } else {
                                                    Capsule()
                                                        .fill(AppTheme.card(scheme))
                                                }
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)
                        }
                        .padding(.bottom, 8)
                    }

                    if activeKeyword.isEmpty && selectedCategory == .all {
                        recentHistoryView
                    } else if let errorMessage, items.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 38))
                                .foregroundColor(AppTheme.textDim(scheme))
                            Text(isBrowsingCategory ? "分类加载失败" : "搜索失败")
                                .font(.headline)
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                            Button {
                                if isBrowsingCategory {
                                    Task { await loadCategory(selectedCategory, reset: true) }
                                } else {
                                    Task { await runSearch(activeKeyword, reset: true) }
                                }
                            } label: {
                                Text("重试")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(AppTheme.accentForeground(scheme))
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 10)
                                    .background(Capsule().fill(AppTheme.accent(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if isLoading && items.isEmpty {
                        ProgressView(isBrowsingCategory ? "正在加载「\(selectedCategory.title)」…" : "正在搜索「\(activeKeyword)」…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if items.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 36))
                                .foregroundColor(AppTheme.textDim(scheme))
                            Text("没有找到结果")
                                .font(.headline)
                            Text("换个关键词，或者输入 6-7 位车号直达")
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            HStack {
                                let scopeSuffix = scope == .all ? "" : " · \(scope.title)"
                                Text(isBrowsingCategory ? "\(selectedCategory.title) · 共 \(total) 部 · \(order.title)" : "共 \(total) 条\(scopeSuffix) · \(order.title)")
                                    .font(.caption)
                                    .foregroundColor(AppTheme.textDim(scheme))
                                Spacer()
                                if !isBrowsingCategory && ChineseTextHelper.searchVariants(for: activeKeyword).count > 1 {
                                    Text("简繁已自动合并")
                                        .font(.caption2)
                                        .foregroundColor(AppTheme.textDim(scheme))
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.bottom, 8)

                            LazyVGrid(columns: columns, spacing: 18) {
                                ForEach(items) { album in
                                    NavigationLink(value: album.id) {
                                        AlbumCardView(
                                            albumId: album.id,
                                            title: album.title,
                                            subtitle: album.author.isEmpty ? "JM\(album.id)" : album.author,
                                            badge: album.isFavorite ? "已收藏" : nil,
                                            isAccentBadge: album.isFavorite
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 18)

                            if isLoading {
                                ProgressView().padding(.vertical, 20)
                            } else if items.count < total || (isBrowsingCategory && items.count % 80 == 0) {
                                Button {
                                    if isBrowsingCategory {
                                        Task { await loadCategory(selectedCategory, reset: false) }
                                    } else {
                                        Task { await runSearch(activeKeyword, reset: false) }
                                    }
                                } label: {
                                    Text("加载更多（第 \(page + 1) 页）")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(AppTheme.text(scheme))
                                        .padding(.horizontal, 20)
                                        .padding(.vertical, 9)
                                        .liquidGlassPill(scheme)
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 18)
                            }
                            Color.clear.frame(height: 92)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: externalRequest) { _ in
                consumeExternalRequest()
            }
            .onChange(of: navPath) { path in
                withAnimation(.easeInOut(duration: 0.2)) {
                    hideDock = !path.isEmpty
                }
            }
            .navigationDestination(for: String.self) { aid in
                AlbumDetailView(albumId: aid, onTagSearch: onTagSearch)
            }
            .onAppear {
                hideDock = !navPath.isEmpty
                consumeExternalRequest()
            }
            .task {
                if hotTags.isEmpty {
                    hotTags = await store.api.hotTags()
                }
            }
        }
    }

    private var recentHistoryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !store.searches.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("最近搜索")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(AppTheme.text(scheme))
                            Spacer()
                            Button("清空") {
                                store.clearSearches()
                            }
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                            ForEach(store.searches, id: \.self) { kw in
                                Button {
                                    query = kw
                                    selectedCategory = .all
                                    Task { await runSearch(kw, reset: true) }
                                } label: {
                                    Text(kw)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .frame(maxWidth: .infinity)
                                        .foregroundColor(AppTheme.text(scheme))
                                        .glassPill(scheme)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if !hotTags.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("热门搜索")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(AppTheme.text(scheme))

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                            ForEach(hotTags, id: \.self) { tag in
                                Button {
                                    query = tag
                                    scope = .tag
                                    selectedCategory = .all
                                    Task { await runSearch(tag, reset: true) }
                                } label: {
                                    Text(tag)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .frame(maxWidth: .infinity)
                                        .foregroundColor(AppTheme.text(scheme))
                                        .glassPill(scheme)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if store.searches.isEmpty && hotTags.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundColor(AppTheme.textDim(scheme))
                        Text("输入关键词（简繁通用），或点上方分类浏览")
                            .font(.subheadline)
                            .foregroundColor(AppTheme.textDim(scheme))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 84)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
    }

    private func selectCategory(_ cat: JMComicCategory) {
        selectedCategory = cat
        query = ""
        activeKeyword = ""
        errorMessage = nil
        if cat == .all {
            items = []
            return
        }
        Task { await loadCategory(cat, reset: true) }
    }

    private func loadCategory(_ cat: JMComicCategory, reset: Bool) async {
        if isLoading && !reset { return }
        isLoading = true
        errorMessage = nil
        if reset {
            items = []
        }
        let targetPage = reset ? 1 : (page + 1)
        let reqOrder = order
        do {
            let resp = try await store.api.categoryFilter(
                category: cat,
                order: reqOrder,
                page: targetPage,
                localFavoriteIds: store.favoriteIdSet
            )
            guard selectedCategory == cat && activeKeyword.isEmpty && order == reqOrder else { return }
            if reset {
                items = resp.items
            } else {
                let existing = Set(items.map(\.id))
                items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
            }
            page = resp.page
            total = resp.total
        } catch {
            if selectedCategory == cat && order == reqOrder {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }

    private func consumeExternalRequest() {
        guard let req = externalRequest else { return }
        externalRequest = nil
        let trimmed = req.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !navPath.isEmpty {
            navPath.removeAll()
        }
        hideDock = false
        query = trimmed
        scope = req.scope
        selectedCategory = .all
        Task { await runSearch(trimmed, reset: true) }
    }

    private func runSearch(_ keyword: String, reset: Bool) async {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isLoading && !reset { return }
        isLoading = true
        errorMessage = nil
        activeKeyword = trimmed
        if reset {
            items = []
            store.addSearch(trimmed)
        }
        let targetPage = reset ? 1 : (page + 1)
        let reqOrder = order
        let reqScope = scope
        let reqTime = timeRange
        do {
            let resp = try await store.api.search(
                keyword: trimmed,
                page: targetPage,
                order: reqOrder,
                scope: reqScope,
                timeRange: reqTime,
                localFavoriteIds: store.favoriteIdSet
            )
            guard activeKeyword == trimmed && order == reqOrder && scope == reqScope && timeRange == reqTime else { return }
            if reset {
                items = resp.items
            } else {
                let existing = Set(items.map(\.id))
                items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
            }
            page = resp.page
            total = resp.total
        } catch {
            if activeKeyword == trimmed && order == reqOrder && scope == reqScope && timeRange == reqTime {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }
}
