import SwiftUI
import UIKit

enum SearchRoute: Hashable {
    case album(String)
    case search(SearchRequest)
}

struct SearchView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var externalRequest: SearchRequest?
    let onTagSearch: (SearchRequest) -> Void
    @Binding var hideDock: Bool

    @State private var navPath: [SearchRoute] = []
    @State private var query = ""
    @State private var activeKeyword = ""
    @State private var selectedCategory: JMComicCategory = .all
    @State private var scope: SearchScope = .all
    @State private var effectiveScope: SearchScope = .all
    @State private var timeRange: SearchTimeRange = .all
    @State private var order: SearchOrder = .latest
    @State private var items: [AlbumSummary] = []
    @State private var page = 1
    @State private var total = 0
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var hotTags: [String] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var searchGen = 0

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
                        if !activeKeyword.isEmpty || selectedCategory != .all {
                            Button {
                                resetToSearchHome()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text("返回")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundColor(AppTheme.text(scheme))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .glassPill(scheme)
                            }
                            .buttonStyle(.plain)
                        }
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
                                startSearch(query, reset: true)
                            }
                        if !query.isEmpty {
                            Button {
                                resetToSearchHome()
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
                                        startSearch(activeKeyword, reset: true)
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
                                            startSearch(activeKeyword, reset: true)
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
                                                startLoadCategory(selectedCategory, reset: true)
                                            } else {
                                                startSearch(activeKeyword, reset: true)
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

                    if !isBrowsingCategory && scope == .author && !activeKeyword.isEmpty {
                        authorFavoriteBanner(author: activeKeyword, sampleAlbumId: items.first?.id ?? "")
                            .padding(.horizontal, 18)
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
                                    startLoadCategory(selectedCategory, reset: true)
                                } else {
                                    startSearch(activeKeyword, reset: true)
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
                                let fallbackHint = (!isBrowsingCategory && effectiveScope != scope) ? "（已扩展综合）" : ""
                                Text(isBrowsingCategory ? "\(selectedCategory.title) · 共 \(total) 部 · \(order.title)" : "共 \(total) 条\(scopeSuffix)\(fallbackHint) · \(order.title)")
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
                                    NavigationLink(value: SearchRoute.album(album.id)) {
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
                                        startLoadCategory(selectedCategory, reset: false)
                                    } else {
                                        startSearch(activeKeyword, reset: false)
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
            .navigationDestination(for: SearchRoute.self) { route in
                switch route {
                case .album(let aid):
                    AlbumDetailView(albumId: aid) { req in
                        navPath.append(.search(req))
                    }
                case .search(let req):
                    ScopedSearchView(request: req) { aid in
                        navPath.append(.album(aid))
                    }
                }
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

    private func authorFavoriteBanner(author: String, sampleAlbumId: String) -> some View {
        let isFav = store.isFavoriteAuthor(author)
        return HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(AppTheme.textDim(scheme))
            VStack(alignment: .leading, spacing: 2) {
                Text(author)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(AppTheme.text(scheme))
                    .lineLimit(1)
                Text(isFav ? "已在书架「作者」中收藏" : "收藏该作者，随时追更全部作品")
                    .font(.caption2)
                    .foregroundColor(AppTheme.textDim(scheme))
            }
            Spacer(minLength: 8)
            Button {
                store.toggleFavoriteAuthor(author, sampleAlbumId: sampleAlbumId)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isFav ? "star.fill" : "star")
                        .foregroundColor(isFav ? AppTheme.starAccent(scheme) : AppTheme.accentForeground(scheme))
                    Text(isFav ? "已收藏" : "收藏作者")
                }
                .font(.caption.weight(.semibold))
                .foregroundColor(isFav ? AppTheme.text(scheme) : AppTheme.accentForeground(scheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isFav ? AppTheme.surface(scheme) : AppTheme.accent(scheme))
                )
                .overlay(
                    Capsule().stroke(isFav ? AppTheme.stroke(scheme) : Color.clear, lineWidth: 0.7)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppTheme.card(scheme))
        )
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
                                    startSearch(kw, reset: true)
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
                                    startSearch(tag, reset: true)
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

    private func resetToSearchHome() {
        searchTask?.cancel()
        searchGen += 1
        query = ""
        activeKeyword = ""
        selectedCategory = .all
        effectiveScope = scope
        items = []
        page = 1
        total = 0
        isLoading = false
        errorMessage = nil
    }

    private func selectCategory(_ cat: JMComicCategory) {
        searchTask?.cancel()
        searchGen += 1
        selectedCategory = cat
        query = ""
        activeKeyword = ""
        errorMessage = nil
        if cat == .all {
            items = []
            isLoading = false
            return
        }
        startLoadCategory(cat, reset: true)
    }

    private func startLoadCategory(_ cat: JMComicCategory, reset: Bool) {
        if isLoading && !reset { return }
        searchTask?.cancel()
        searchGen += 1
        let gen = searchGen
        isLoading = true
        errorMessage = nil
        if reset {
            items = []
        }
        let targetPage = reset ? 1 : (page + 1)
        let reqOrder = order
        searchTask = Task { @MainActor in
            do {
                let resp = try await store.api.categoryFilter(
                    category: cat,
                    order: reqOrder,
                    page: targetPage,
                    localFavoriteIds: store.favoriteIdSet
                )
                guard gen == searchGen, !Task.isCancelled else { return }
                if reset {
                    items = resp.items
                } else {
                    let existing = Set(items.map(\.id))
                    items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
                }
                page = resp.page
                total = resp.total
                isLoading = false
            } catch is CancellationError {
                if gen == searchGen { isLoading = false }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if gen == searchGen { isLoading = false }
            } catch {
                if gen == searchGen {
                    errorMessage = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func consumeExternalRequest() {
        guard let req = externalRequest else { return }
        externalRequest = nil
        let trimmed = req.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !navPath.isEmpty {
            navPath.append(.search(SearchRequest(keyword: trimmed, scope: req.scope)))
            return
        }
        query = trimmed
        scope = req.scope
        effectiveScope = req.scope
        selectedCategory = .all
        startSearch(trimmed, reset: true)
    }

    private func startSearch(_ keyword: String, reset: Bool) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isLoading && !reset { return }
        searchTask?.cancel()
        searchGen += 1
        let gen = searchGen
        isLoading = true
        errorMessage = nil
        activeKeyword = trimmed
        let reqOrder = order
        let reqScope = reset ? scope : effectiveScope
        let reqTime = timeRange
        if reset {
            effectiveScope = scope
            items = []
            store.addSearch(trimmed)
        }
        let targetPage = reset ? 1 : (page + 1)
        searchTask = Task { @MainActor in
            do {
                let resp = try await store.api.search(
                    keyword: trimmed,
                    page: targetPage,
                    order: reqOrder,
                    scope: reqScope,
                    timeRange: reqTime,
                    localFavoriteIds: store.favoriteIdSet
                )
                guard gen == searchGen, !Task.isCancelled else { return }
                if reset {
                    effectiveScope = resp.effectiveScope ?? reqScope
                    items = resp.items
                } else {
                    let existing = Set(items.map(\.id))
                    items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
                }
                page = resp.page
                total = resp.total
                isLoading = false
            } catch is CancellationError {
                if gen == searchGen { isLoading = false }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if gen == searchGen { isLoading = false }
            } catch {
                if gen == searchGen {
                    errorMessage = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }
}

/// 可压入任意 NavigationStack 的同作者 / 标签作品页，保证返回只退回上一级并保留滚动位置
struct ScopedSearchView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let request: SearchRequest
    let onOpenAlbum: (String) -> Void

    @State private var order: SearchOrder = .latest
    @State private var timeRange: SearchTimeRange = .all
    @State private var effectiveScope: SearchScope = .all
    @State private var items: [AlbumSummary] = []
    @State private var page = 1
    @State private var total = 0
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var didInitialLoad = false
    @State private var searchTask: Task<Void, Never>?
    @State private var searchGen = 0
    @State private var noticeText: String?

    private var columns: [GridItem] {
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 168, maximum: 220), spacing: 14)]
        }
        return [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
        ]
    }

    private var headerTitle: String {
        switch request.scope {
        case .author: return "@\(request.keyword)"
        case .tag: return "#\(request.keyword)"
        case .all: return request.keyword
        }
    }

    var body: some View {
        ZStack {
            AppTheme.ambientBackground(scheme)

            VStack(spacing: 0) {
                Color.clear.frame(height: 56)

                // 排序与时间范围控制条
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(SearchOrder.allCases) { item in
                                let active = (order == item)
                                Button {
                                    if order != item {
                                        order = item
                                        startSearch(reset: true)
                                    }
                                } label: {
                                    Text(item.title)
                                        .font(.system(size: 12, weight: active ? .semibold : .medium))
                                        .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule().fill(active ? AppTheme.accent(scheme) : AppTheme.card(scheme))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.leading, 18)
                        .padding(.trailing, 4)
                    }

                    Menu {
                        ForEach(SearchTimeRange.allCases) { range in
                            Button {
                                if timeRange != range {
                                    timeRange = range
                                    startSearch(reset: true)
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
                        .padding(.vertical, 6)
                        .background(Capsule().fill(AppTheme.card(scheme)))
                    }
                    .padding(.trailing, 18)
                }
                .padding(.top, 4)
                .padding(.bottom, 10)

                if let noticeText {
                    Text(noticeText)
                        .font(.caption.weight(.medium))
                        .foregroundColor(AppTheme.textDim(scheme))
                        .padding(.bottom, 6)
                }

                if let errorMessage, items.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 38))
                            .foregroundColor(AppTheme.textDim(scheme))
                        Text("加载失败")
                            .font(.headline)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button {
                            startSearch(reset: true)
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
                    ProgressView("正在查找「\(request.keyword)」…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundColor(AppTheme.textDim(scheme))
                        Text("暂无相关作品")
                            .font(.headline)
                        Text("可尝试切换排序或时间范围")
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        HStack {
                            let fallbackHint = effectiveScope != request.scope ? "（已自动扩展综合搜索）" : ""
                            Text("共 \(total) 部\(fallbackHint) · \(order.title)")
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                            Spacer()
                            if ChineseTextHelper.searchVariants(for: request.keyword).count > 1 {
                                Text("简繁已自动合并")
                                    .font(.caption2)
                                    .foregroundColor(AppTheme.textDim(scheme))
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 8)

                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(items) { album in
                                Button {
                                    onOpenAlbum(album.id)
                                } label: {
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
                        } else if items.count < total {
                            Button {
                                startSearch(reset: false)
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
                        Color.clear.frame(height: 36)
                    }
                }
            }

            // 顶部悬浮毛玻璃导航栏
            VStack(spacing: 0) {
                ZStack {
                    ScrollEdgeFade(edge: .top, height: 74)
                        .ignoresSafeArea(edges: .top)

                    HStack(spacing: 10) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(AppTheme.text(scheme))
                                .frame(width: 40, height: 40)
                                .liquidGlassCircle(scheme)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Text(headerTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(AppTheme.text(scheme))
                            .lineLimit(1)

                        Spacer()

                        if request.scope == .author {
                            let isFav = store.isFavoriteAuthor(request.keyword)
                            Button {
                                let on = store.toggleFavoriteAuthor(
                                    request.keyword,
                                    sampleAlbumId: items.first?.id ?? ""
                                )
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showNotice(on ? "已收藏作者「\(request.keyword)」" : "已取消收藏作者「\(request.keyword)」")
                            } label: {
                                Image(systemName: isFav ? "star.fill" : "star")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(isFav ? AppTheme.starAccent(scheme) : AppTheme.text(scheme))
                                    .frame(width: 40, height: 40)
                                    .liquidGlassCircle(scheme)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isFav ? "取消收藏作者" : "收藏作者")
                        } else {
                            Color.clear.frame(width: 40, height: 40)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                }
                Spacer()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            guard !didInitialLoad else { return }
            didInitialLoad = true
            effectiveScope = request.scope
            startSearch(reset: true)
        }
    }

    private func startSearch(reset: Bool) {
        let trimmed = request.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isLoading = false
            return
        }
        if isLoading && !reset { return }
        searchTask?.cancel()
        searchGen += 1
        let gen = searchGen
        isLoading = true
        errorMessage = nil
        let reqOrder = order
        let reqScope = reset ? request.scope : effectiveScope
        let reqTime = timeRange
        if reset {
            effectiveScope = request.scope
            items = []
        }
        let targetPage = reset ? 1 : (page + 1)

        searchTask = Task { @MainActor in
            do {
                let resp = try await store.api.search(
                    keyword: trimmed,
                    page: targetPage,
                    order: reqOrder,
                    scope: reqScope,
                    timeRange: reqTime,
                    localFavoriteIds: store.favoriteIdSet
                )
                guard gen == searchGen, !Task.isCancelled else { return }
                if reset {
                    effectiveScope = resp.effectiveScope ?? reqScope
                    items = resp.items
                } else {
                    let existing = Set(items.map(\.id))
                    items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
                }
                page = resp.page
                total = resp.total
                isLoading = false
            } catch is CancellationError {
                if gen == searchGen { isLoading = false }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if gen == searchGen { isLoading = false }
            } catch {
                if gen == searchGen {
                    errorMessage = error.localizedDescription
                    isLoading = false
                }
            }
        }
    }

    private func showNotice(_ text: String) {
        noticeText = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if noticeText == text {
                noticeText = nil
            }
        }
    }
}
