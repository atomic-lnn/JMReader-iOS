import SwiftUI
import UIKit

enum SearchRoute: Hashable {
    case album(String)
    case search(SearchRequest)
}

@MainActor
private final class SearchTaskController: ObservableObject {
    var task: Task<Void, Never>?
    var generation: Int = 0
    var didInitialLoad: Bool = false

    func beginNext() -> Int {
        task?.cancel()
        task = nil
        generation += 1
        return generation
    }

    func cancel() {
        task?.cancel()
        task = nil
        generation += 1
    }
}

struct SearchView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var externalRequest: SearchRequest?
    let onTagSearch: (SearchRequest) -> Void
    @Binding var hideDock: Bool

    @State private var navPath: [SearchRoute] = []
    @State private var isMultiTagMode = false

    // 关键词 / 分类搜索状态
    @State private var query = ""
    @State private var categoriesExpanded = false
    @State private var activeKeyword = ""
    @State private var selectedCategory: JMComicCategory = .all
    @State private var scope: SearchScope = .all
    @State private var effectiveScope: SearchScope = .all
    @State private var timeRange: SearchTimeRange = .all
    @State private var order: SearchOrder = .latest
    @State private var items: [AlbumSummary] = []
    @State private var page = 1
    @State private var total = 0
    @State private var hasMore = false
    @State private var searchNotice: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    // 搜索主页发现数据（热门词 + 官方分组标签表）
    @State private var hotTags: [String] = []
    @State private var tagBlocks: [TagBlock] = []
    @State private var expandedBlockTitles: Set<String> = ["热门标签"]

    // 多标签组合筛选状态（借鉴 NoAD-Smiple-JMReader）
    @State private var selectedTags: [String] = []
    @State private var customTagInput = ""
    @State private var tagFilterMode: TagFilterMode = .and
    @State private var tagOrder: SearchOrder = .latest
    @State private var tagTimeRange: SearchTimeRange = .all
    @State private var tagResults: [AlbumSummary] = []
    @State private var tagPage = 1
    @State private var tagTotal = 0
    @State private var tagHasMore = false
    @State private var tagIsApproximate = false
    @State private var tagHasSearched = false
    @State private var isTagPickerExpanded = true
    @State private var isTagLoading = false
    @State private var tagErrorMessage: String?

    @StateObject private var taskController = SearchTaskController()
    @StateObject private var tagTaskController = SearchTaskController()

    private let maxSelectedTags = 5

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
                    // 顶部大标题 + 左上角返回 / 多标签模式切换
                    HStack(spacing: 10) {
                        if isMultiTagMode {
                            GlassBackButton {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    isMultiTagMode = false
                                }
                            }
                        } else if !activeKeyword.isEmpty || selectedCategory != .all {
                            GlassBackButton {
                                resetToSearchHome()
                            }
                        }

                        Text(isMultiTagMode ? "多标签筛选" : "搜索")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundColor(AppTheme.text(scheme))
                            .lineLimit(1)
                        Spacer()

                        if !isMultiTagMode {
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    isMultiTagMode = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "tag")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(multiTagToggleTitle)
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundColor(AppTheme.text(scheme))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8)
                                .contentShape(Capsule())
                            }
                            .liquidGlassButtonStyle()
                            .liquidGlassPill(scheme)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                    if isMultiTagMode {
                        multiTagView
                    } else {
                        keywordSearchView
                    }
                }
            }
            .swipeBack(enabled: isMultiTagMode || !activeKeyword.isEmpty || selectedCategory != .all) {
                if isMultiTagMode {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        isMultiTagMode = false
                    }
                } else {
                    resetToSearchHome()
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
            .onAppear {
                hideDock = !navPath.isEmpty
                consumeExternalRequest()
            }
            .task {
                async let fetchedHot = store.api.hotTags()
                async let fetchedBlocks = store.api.tagBlocks()
                if hotTags.isEmpty {
                    hotTags = await fetchedHot
                }
                if tagBlocks.isEmpty {
                    let blocks = await fetchedBlocks
                    tagBlocks = blocks
                    if let first = blocks.first {
                        expandedBlockTitles.insert(first.title)
                    }
                }
            }
        }
    }

    private var multiTagToggleTitle: String {
        if isMultiTagMode {
            return "关键词"
        }
        return selectedTags.isEmpty ? "多标签" : "多标签(\(selectedTags.count))"
    }

    private var categoryPicker: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if categoriesExpanded || isBrowsingCategory {
                    Text(isBrowsingCategory ? "分类 · \(selectedCategory.title)" : "全部分类")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(JMComicCategory.allCases) { category in
                                categoryButton(category)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { categoriesExpanded.toggle() }
                } label: {
                    Label(categoriesExpanded ? "收起" : "全部分类", systemImage: categoriesExpanded ? "chevron.up" : "square.grid.2x2")
                        .font(.caption.weight(.medium))
                        .foregroundColor(AppTheme.text(scheme))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .contentShape(Capsule())
                }
                .liquidGlassButtonStyle()
                .glassPill(scheme)
            }
            if categoriesExpanded {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 8) {
                    ForEach(JMComicCategory.allCases) { category in
                        categoryButton(category)
                    }
                }
                .padding(10)
                .glassCard(scheme)
                .transition(.opacity)
            } else if isBrowsingCategory {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(JMComicCategory.allCases) { category in categoryButton(category) }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
    }

    private func categoryButton(_ category: JMComicCategory) -> some View {
        let selected = selectedCategory == category && activeKeyword.isEmpty
        return Button {
            categoriesExpanded = false
            selectCategory(category)
        } label: {
            Text(category.title)
                .font(.subheadline)
                .foregroundColor(selected ? AppTheme.accentForeground(scheme) : AppTheme.text(scheme))
                .padding(.horizontal, 12)
                .frame(maxWidth: categoriesExpanded ? .infinity : nil, minHeight: 36)
                .contentShape(Capsule())
        }
        .liquidGlassButtonStyle()
        .glassChoice(scheme, selected: selected)
    }

    // MARK: - 关键词 & 分类搜索视图

    @ViewBuilder
    private var keywordSearchView: some View {
        // 轻盈圆角搜索框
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
        .glassCard(scheme, cornerRadius: 16)
        .padding(.horizontal, 18)

        if !isBrowsingCategory {
            // 搜索维度（综合 / 作者 / 标签 / 作品 / 人物）+ 时间范围
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SearchScope.allCases) { s in
                            let active = (scope == s)
                            Button {
                                if scope != s {
                                    scope = s
                                    if !activeKeyword.isEmpty {
                                        startSearch(activeKeyword, reset: true, scopeOverride: s)
                                    }
                                }
                            } label: {
                                Text(s.title)
                                    .font(.system(size: 12, weight: active ? .medium : .regular))
                                    .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5.5)
                                    .glassChoice(scheme, selected: active)
                            }
                            .buttonStyle(GlassPressStyle())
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
                                if !activeKeyword.isEmpty {
                                    startSearch(activeKeyword, reset: true, timeRangeOverride: range)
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
                            .font(.system(size: 10, weight: .medium))
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(timeRange == .all ? AppTheme.textDim(scheme) : AppTheme.text(scheme))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .glassPill(scheme)
                }
                .padding(.trailing, 18)
            }
            .padding(.top, 8)

        }

        categoryPicker

        if !activeKeyword.isEmpty || selectedCategory != .all {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(SearchOrder.allCases) { item in
                        let active = (order == item)
                        Button {
                            if order != item {
                                order = item
                                if isBrowsingCategory {
                                    startLoadCategory(selectedCategory, reset: true, orderOverride: item)
                                } else {
                                    startSearch(activeKeyword, reset: true, orderOverride: item)
                                }
                            }
                        } label: {
                            Text(item.title)
                                .font(.system(size: 12.5, weight: active ? .medium : .regular))
                                .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6.5)
                                .glassChoice(scheme, selected: active)
                        }
                        .buttonStyle(GlassPressStyle())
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

        if let searchNotice, !isBrowsingCategory, !activeKeyword.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.caption)
                Text(searchNotice)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundColor(AppTheme.textDim(scheme))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassCard(scheme, cornerRadius: 16)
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
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(AppTheme.accentForeground(scheme))
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .glassChoice(scheme, selected: true)
                }
                .buttonStyle(GlassPressStyle())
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
                Text("换个关键词、切换维度，或输入 4-9 位车号直达")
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
                        .buttonStyle(GlassPressStyle())
                    }
                }
                .padding(.horizontal, 18)

                if isLoading {
                    ProgressView().padding(.vertical, 20)
                } else if hasMore || items.count < total || (isBrowsingCategory && items.count % 80 == 0) {
                    Button {
                        if isBrowsingCategory {
                            startLoadCategory(selectedCategory, reset: false)
                        } else {
                            startSearch(activeKeyword, reset: false)
                        }
                    } label: {
                        Text("加载更多（第 \(page + 1) 页）")
                            .font(.caption.weight(.medium))
                            .foregroundColor(AppTheme.text(scheme))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 9)
                            .liquidGlassPill(scheme)
                    }
                    .buttonStyle(GlassPressStyle())
                    .padding(.top, 18)
                }
                Color.clear.frame(height: 92)
            }
            .liquidScrollEdge()
        }
    }

    // MARK: - 多标签组合筛选视图（AND 交集 / OR 并集）

    private var multiTagView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 已选标签栏 + 操作按钮
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("已选标签 (\(selectedTags.count)/\(maxSelectedTags))")
                            .font(.caption.weight(.medium))
                            .foregroundColor(AppTheme.textDim(scheme))
                        Spacer()
                        if !selectedTags.isEmpty {
                            Button("清空") {
                                selectedTags.removeAll()
                                resetTagSearchState()
                            }
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                        }
                        Button(isTagPickerExpanded ? "收起标签表" : "展开标签表") {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                isTagPickerExpanded.toggle()
                            }
                        }
                        .font(.caption.weight(.medium))
                        .foregroundColor(AppTheme.text(scheme))
                    }

                    if !selectedTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(selectedTags, id: \.self) { tag in
                                    Button {
                                        removeSelectedTag(tag)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("#\(tag)")
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9.5, weight: .medium))
                                        }
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(AppTheme.accentForeground(scheme))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .glassChoice(scheme, selected: true)
                                    }
                                    .buttonStyle(GlassPressStyle())
                                }
                            }
                        }
                    }

                    // 自定义标签输入 + 开始筛选
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle")
                                .font(.system(size: 13))
                                .foregroundColor(AppTheme.textDim(scheme))
                            TextField("输入自定义标签，回车添加…", text: $customTagInput)
                                .font(.system(size: 13))
                                .foregroundColor(AppTheme.text(scheme))
                                .submitLabel(.done)
                                .onSubmit { addCustomTag() }
                            if !customTagInput.isEmpty {
                                Button("添加") {
                                    addCustomTag()
                                }
                                .font(.caption.weight(.medium))
                                .foregroundColor(AppTheme.text(scheme))
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .glassCard(scheme, cornerRadius: 16)

                        Button {
                            startTagSearch(reset: true)
                        } label: {
                            Text("筛选")
                                .font(.caption.weight(.medium))
                                .foregroundColor(AppTheme.accentForeground(scheme))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .glassChoice(scheme, selected: true)
                                .opacity(selectedTags.isEmpty ? 0.35 : 1)
                        }
                        .buttonStyle(GlassPressStyle())
                        .disabled(selectedTags.isEmpty)
                    }

                    // AND / OR 模式 + 时间范围
                    HStack(spacing: 6) {
                        ForEach(TagFilterMode.allCases) { m in
                            let active = (tagFilterMode == m)
                            Button {
                                if tagFilterMode != m {
                                    tagFilterMode = m
                                    if tagHasSearched && !selectedTags.isEmpty {
                                        startTagSearch(reset: true, modeOverride: m)
                                    }
                                }
                            } label: {
                                Text(m.title)
                                    .font(.system(size: 12, weight: active ? .medium : .regular))
                                    .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5.5)
                                    .glassChoice(scheme, selected: active)
                            }
                            .buttonStyle(GlassPressStyle())
                        }

                        Spacer()

                        Menu {
                            ForEach(SearchTimeRange.allCases) { range in
                                Button {
                                    if tagTimeRange != range {
                                        tagTimeRange = range
                                        if tagHasSearched && !selectedTags.isEmpty {
                                            startTagSearch(reset: true, timeRangeOverride: range)
                                        }
                                    }
                                } label: {
                                    if tagTimeRange == range {
                                        Label(range.title, systemImage: "checkmark")
                                    } else {
                                        Text(range.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(tagTimeRange.title)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(tagTimeRange == .all ? AppTheme.textDim(scheme) : AppTheme.text(scheme))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5.5)
                            .glassPill(scheme)
                        }
                    }

                    // 排序条
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(SearchOrder.allCases) { item in
                                let active = (tagOrder == item)
                                Button {
                                    if tagOrder != item {
                                        tagOrder = item
                                        if tagHasSearched && !selectedTags.isEmpty {
                                            startTagSearch(reset: true, orderOverride: item)
                                        }
                                    }
                                } label: {
                                    Text(item.title)
                                        .font(.system(size: 12, weight: active ? .medium : .regular))
                                        .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 5.5)
                                        .glassChoice(scheme, selected: active)
                                }
                                .buttonStyle(GlassPressStyle())
                            }
                        }
                    }
                }
                .padding(14)
                .glassCard(scheme, cornerRadius: 16)
                .padding(.horizontal, 18)

                // 官方分组标签选择器
                if isTagPickerExpanded {
                    if tagBlocks.isEmpty && hotTags.isEmpty {
                        ProgressView("正在加载标签表…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            if !hotTags.isEmpty {
                                tagPickerBlockCard(title: "热门标签", tags: hotTags, isMultiSelect: true)
                            }
                            ForEach(tagBlocks) { block in
                                tagPickerBlockCard(title: block.title, tags: block.tags, isMultiSelect: true)
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                }

                // 多标签筛选结果
                if isTagLoading && tagResults.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(selectedTags.count > 1 ? "正在抓取各标签前几页并计算\(tagFilterMode == .and ? "交集" : "并集")…" : "正在筛选…")
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else if let tagErrorMessage, tagResults.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 32))
                            .foregroundColor(AppTheme.textDim(scheme))
                        Text("标签筛选失败")
                            .font(.headline)
                        Text(tagErrorMessage)
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                            .multilineTextAlignment(.center)
                        Button {
                            startTagSearch(reset: true)
                        } label: {
                            Text("重试")
                                .font(.caption.weight(.medium))
                                .foregroundColor(AppTheme.accentForeground(scheme))
                                .padding(.horizontal, 20)
                                .padding(.vertical, 8)
                                .glassChoice(scheme, selected: true)
                        }
                        .buttonStyle(GlassPressStyle())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .padding(.horizontal, 24)
                } else if tagHasSearched && tagResults.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "tag.slash")
                            .font(.system(size: 32))
                            .foregroundColor(AppTheme.textDim(scheme))
                        Text("没有同时符合条件的漫画")
                            .font(.subheadline.weight(.medium))
                        Text(tagFilterMode == .and ? "可尝试减少标签数量，或切换为「任一即可」模式" : "换一组标签试试")
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                } else if !tagResults.isEmpty {
                    HStack {
                        let modeText = selectedTags.count > 1 ? "\(tagFilterMode.title) · " : ""
                        let approxText = tagIsApproximate ? "（前3页交并范围）" : ""
                        Text("\(modeText)共 \(tagTotal) 部\(approxText)")
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                        Spacer()
                    }
                    .padding(.horizontal, 18)

                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(tagResults) { album in
                            NavigationLink(value: SearchRoute.album(album.id)) {
                                AlbumCardView(
                                    albumId: album.id,
                                    title: album.title,
                                    subtitle: album.author.isEmpty ? "JM\(album.id)" : album.author,
                                    badge: album.isFavorite ? "已收藏" : nil,
                                    isAccentBadge: album.isFavorite
                                )
                            }
                            .buttonStyle(GlassPressStyle())
                        }
                    }
                    .padding(.horizontal, 18)

                    if isTagLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    } else if tagHasMore {
                        HStack {
                            Spacer()
                            Button {
                                startTagSearch(reset: false)
                            } label: {
                                Text("加载更多（第 \(tagPage + 1) 页）")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 9)
                                    .liquidGlassPill(scheme)
                            }
                            .buttonStyle(GlassPressStyle())
                            Spacer()
                        }
                        .padding(.top, 12)
                    }
                }

                Color.clear.frame(height: 92)
            }
            .padding(.top, 4)
        }
    }

    private func tagPickerBlockCard(title: String, tags: [String], isMultiSelect: Bool) -> some View {
        let isExpanded = expandedBlockTitles.contains(title)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    if expandedBlockTitles.contains(title) {
                        expandedBlockTitles.remove(title)
                    } else {
                        expandedBlockTitles.insert(title)
                    }
                }
            } label: {
                HStack {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(AppTheme.text(scheme))
                    Text("\(tags.count)")
                        .font(.caption2)
                        .foregroundColor(AppTheme.textDim(scheme))
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.medium))
                        .foregroundColor(AppTheme.textDim(scheme))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(GlassPressStyle())

            if isExpanded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 7)], spacing: 7) {
                    ForEach(tags, id: \.self) { tag in
                        let picked = isMultiSelect && selectedTags.contains(tag)
                        Button {
                            if isMultiSelect {
                                toggleSelectedTag(tag)
                            } else {
                                query = tag
                                scope = .tag
                                selectedCategory = .all
                                startSearch(tag, reset: true, scopeOverride: .tag)
                            }
                        } label: {
                            Text(tag)
                                .font(.caption.weight(picked ? .medium : .regular))
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity)
                                .foregroundColor(picked ? AppTheme.accentForeground(scheme) : AppTheme.text(scheme))
                                .contentShape(Capsule())
                        }
                        .liquidGlassButtonStyle()
                        .glassChoice(scheme, selected: picked)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .glassCard(scheme, cornerRadius: 14)
    }

    private func resetTagSearchState() {
        tagTaskController.cancel()
        tagResults = []
        tagPage = 1
        tagTotal = 0
        tagHasMore = false
        tagIsApproximate = false
        tagHasSearched = false
        tagErrorMessage = nil
        isTagLoading = false
        withAnimation(.easeInOut(duration: 0.18)) {
            isTagPickerExpanded = true
        }
    }

    private func toggleSelectedTag(_ tag: String) {
        if let idx = selectedTags.firstIndex(of: tag) {
            selectedTags.remove(at: idx)
            if selectedTags.isEmpty {
                resetTagSearchState()
            } else if tagHasSearched {
                startTagSearch(reset: true)
            }
        } else if selectedTags.count < maxSelectedTags {
            selectedTags.append(tag)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func removeSelectedTag(_ tag: String) {
        selectedTags.removeAll { $0 == tag }
        if selectedTags.isEmpty {
            resetTagSearchState()
        } else if tagHasSearched {
            startTagSearch(reset: true)
        }
    }

    private func addCustomTag() {
        let trimmed = customTagInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !selectedTags.contains(trimmed) && selectedTags.count < maxSelectedTags {
            selectedTags.append(trimmed)
        }
        customTagInput = ""
    }

    private func startTagSearch(
        reset: Bool,
        modeOverride: TagFilterMode? = nil,
        orderOverride: SearchOrder? = nil,
        timeRangeOverride: SearchTimeRange? = nil
    ) {
        guard !selectedTags.isEmpty else { return }
        if isTagLoading && !reset { return }
        let gen = tagTaskController.beginNext()
        let reqTags = selectedTags
        let reqMode = modeOverride ?? tagFilterMode
        let reqOrder = orderOverride ?? tagOrder
        let reqTime = timeRangeOverride ?? tagTimeRange
        let targetPage = reset ? 1 : (tagPage + 1)

        isTagLoading = true
        tagErrorMessage = nil
        tagHasSearched = true
        if reset {
            tagResults = []
            withAnimation(.easeInOut(duration: 0.18)) {
                isTagPickerExpanded = false
            }
        }

        tagTaskController.task = Task { @MainActor in
            do {
                let resp = try await store.api.tagSearch(
                    tags: reqTags,
                    mode: reqMode,
                    order: reqOrder,
                    timeRange: reqTime,
                    page: targetPage,
                    localFavoriteIds: store.favoriteIdSet
                )
                guard gen == tagTaskController.generation, !Task.isCancelled else { return }
                if reset {
                    tagResults = resp.items
                } else {
                    let existing = Set(tagResults.map(\.id))
                    tagResults.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
                }
                tagPage = resp.page
                tagTotal = resp.total
                tagHasMore = resp.hasMore
                tagIsApproximate = resp.isApproximate
                isTagLoading = false
            } catch is CancellationError {
                if gen == tagTaskController.generation { isTagLoading = false }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if gen == tagTaskController.generation { isTagLoading = false }
            } catch {
                if gen == tagTaskController.generation {
                    tagErrorMessage = error.localizedDescription
                    isTagLoading = false
                }
            }
        }
    }

    // MARK: - 作者收藏横条 & 搜索首页

    private func authorFavoriteBanner(author: String, sampleAlbumId: String) -> some View {
        let isFav = store.isFavoriteAuthor(author)
        return HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(AppTheme.textDim(scheme))
            VStack(alignment: .leading, spacing: 2) {
                Text(author)
                    .font(.subheadline.weight(.medium))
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
                .font(.caption.weight(.medium))
                .foregroundColor(isFav ? AppTheme.text(scheme) : AppTheme.accentForeground(scheme))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassChoice(scheme, selected: !isFav)
                .overlay(
                    Capsule().stroke(isFav ? AppTheme.stroke(scheme) : Color.clear, lineWidth: 0.7)
                )
            }
            .buttonStyle(GlassPressStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassCard(scheme, cornerRadius: 16)
    }

    private var recentHistoryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !store.searches.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("最近搜索")
                                .font(.subheadline.weight(.medium))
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
                                .buttonStyle(GlassPressStyle())
                            }
                        }
                    }
                }

                if !hotTags.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("热门搜索")
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(AppTheme.text(scheme))
                            Spacer()
                            Button("多标签组合 →") {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    isMultiTagMode = true
                                }
                            }
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                            ForEach(hotTags, id: \.self) { tag in
                                Button {
                                    query = tag
                                    scope = .tag
                                    selectedCategory = .all
                                    startSearch(tag, reset: true, scopeOverride: .tag)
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
                                .buttonStyle(GlassPressStyle())
                            }
                        }
                    }
                }

                if !tagBlocks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("标签分类")
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(AppTheme.text(scheme))
                            Spacer()
                            Button("多选筛选 →") {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    isMultiTagMode = true
                                }
                            }
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                        }

                        ForEach(tagBlocks) { block in
                            tagPickerBlockCard(title: block.title, tags: block.tags, isMultiSelect: false)
                        }
                    }
                }

                if store.searches.isEmpty && hotTags.isEmpty && tagBlocks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundColor(AppTheme.textDim(scheme))
                        Text("输入关键词（简繁通用）或车号，或点上方分类浏览")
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

    // MARK: - Actions & Search Loaders

    private func resetToSearchHome() {
        taskController.cancel()
        query = ""
        activeKeyword = ""
        selectedCategory = .all
        effectiveScope = scope
        items = []
        page = 1
        total = 0
        hasMore = false
        searchNotice = nil
        isLoading = false
        errorMessage = nil
    }

    private func selectCategory(_ cat: JMComicCategory) {
        selectedCategory = cat
        timeRange = .all
        scope = .all
        query = ""
        activeKeyword = ""
        searchNotice = nil
        errorMessage = nil
        if cat == .all {
            taskController.cancel()
            items = []
            hasMore = false
            isLoading = false
            return
        }
        startLoadCategory(cat, reset: true)
    }

    private func startLoadCategory(
        _ cat: JMComicCategory,
        reset: Bool,
        orderOverride: SearchOrder? = nil
    ) {
        if isLoading && !reset { return }
        let gen = taskController.beginNext()
        isLoading = true
        errorMessage = nil
        if reset {
            items = []
            hasMore = false
        }
        let targetPage = reset ? 1 : (page + 1)
        let reqOrder = orderOverride ?? order
        taskController.task = Task { @MainActor in
            do {
                let resp = try await store.api.categoryFilter(
                    category: cat,
                    order: reqOrder,
                    page: targetPage,
                    localFavoriteIds: store.favoriteIdSet
                )
                guard gen == taskController.generation, !Task.isCancelled else { return }
                if reset {
                    items = resp.items
                } else {
                    let existing = Set(items.map(\.id))
                    items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
                }
                page = resp.page
                total = resp.total
                hasMore = resp.items.count >= 80 || items.count < resp.total
                isLoading = false
            } catch is CancellationError {
                if gen == taskController.generation { isLoading = false }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if gen == taskController.generation { isLoading = false }
            } catch {
                if gen == taskController.generation {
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
        isMultiTagMode = false
        query = trimmed
        scope = req.scope
        effectiveScope = req.scope
        selectedCategory = .all
        startSearch(trimmed, reset: true, scopeOverride: req.scope)
    }

    private func startSearch(
        _ keyword: String,
        reset: Bool,
        scopeOverride: SearchScope? = nil,
        orderOverride: SearchOrder? = nil,
        timeRangeOverride: SearchTimeRange? = nil
    ) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isLoading && !reset { return }
        let gen = taskController.beginNext()
        isLoading = true
        errorMessage = nil
        categoriesExpanded = false
        activeKeyword = trimmed
        let reqOrder = orderOverride ?? order
        let baseScope = scopeOverride ?? scope
        let reqScope = reset ? baseScope : effectiveScope
        let reqTime = timeRangeOverride ?? timeRange
        if reset {
            effectiveScope = baseScope
            items = []
            hasMore = false
            searchNotice = nil
            store.addSearch(trimmed)
        }
        let targetPage = reset ? 1 : (page + 1)
        taskController.task = Task { @MainActor in
            do {
                let resp = try await store.api.search(
                    keyword: trimmed,
                    page: targetPage,
                    order: reqOrder,
                    scope: reqScope,
                    timeRange: reqTime,
                    localFavoriteIds: store.favoriteIdSet
                )
                guard gen == taskController.generation, !Task.isCancelled else { return }
                if reset {
                    effectiveScope = resp.effectiveScope ?? reqScope
                    items = resp.items
                    searchNotice = resp.notice
                } else {
                    let existing = Set(items.map(\.id))
                    items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
                }
                page = resp.page
                total = resp.total
                hasMore = resp.hasMore
                isLoading = false
            } catch is CancellationError {
                if gen == taskController.generation { isLoading = false }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if gen == taskController.generation { isLoading = false }
            } catch {
                if gen == taskController.generation {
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
    var onBack: (() -> Void)? = nil

    @State private var order: SearchOrder = .latest
    @State private var timeRange: SearchTimeRange = .all
    @State private var effectiveScope: SearchScope = .all
    @State private var items: [AlbumSummary] = []
    @State private var page = 1
    @State private var total = 0
    @State private var hasMore = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var noticeText: String?
    @StateObject private var taskController = SearchTaskController()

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
        case .work: return "作品：\(request.keyword)"
        case .actor: return "人物：\(request.keyword)"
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
                                        startSearch(reset: true, orderOverride: item)
                                    }
                                } label: {
                                    Text(item.title)
                                        .font(.system(size: 12, weight: active ? .medium : .regular))
                                        .foregroundColor(active ? AppTheme.accentForeground(scheme) : AppTheme.textDim(scheme))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .glassChoice(scheme, selected: active)
                                }
                                .buttonStyle(GlassPressStyle())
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
                                    startSearch(reset: true, timeRangeOverride: range)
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
                                .font(.system(size: 10, weight: .medium))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(timeRange == .all ? AppTheme.textDim(scheme) : AppTheme.text(scheme))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .glassPill(scheme)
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
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(AppTheme.accentForeground(scheme))
                                .padding(.horizontal, 24)
                                .padding(.vertical, 10)
                                .glassChoice(scheme, selected: true)
                        }
                        .buttonStyle(GlassPressStyle())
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
                                .buttonStyle(GlassPressStyle())
                            }
                        }
                        .padding(.horizontal, 18)

                        if isLoading {
                            ProgressView().padding(.vertical, 20)
                        } else if hasMore || items.count < total {
                            Button {
                                startSearch(reset: false)
                            } label: {
                                Text("加载更多（第 \(page + 1) 页）")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 9)
                                    .liquidGlassPill(scheme)
                            }
                            .buttonStyle(GlassPressStyle())
                            .padding(.top, 18)
                        }
                        Color.clear.frame(height: 36)
                    }
                    .liquidScrollEdge()
                }
            }
        }
        .swipeBack { goBack() }
        .overlay(alignment: .top) {
            // 顶部悬浮液态玻璃导航栏
            VStack(spacing: 0) {
                ZStack {
                    ScrollEdgeFade(edge: .top, height: 68)
                        .ignoresSafeArea(edges: .top)

                    GlassGroup(spacing: 10) {
                        HStack(spacing: 10) {
                            GlassBackButton(action: goBack)

                            Spacer()

                            Text(headerTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(AppTheme.text(scheme))
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .liquidGlassPill(scheme, interactive: false)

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
                                        .frame(width: 44, height: 44)
                                        .contentShape(Circle())
                                }
                                .liquidGlassButtonStyle()
                                .liquidGlassCircle(scheme)
                                .accessibilityLabel(isFav ? "取消收藏作者" : "收藏作者")
                            } else {
                                Color.clear.frame(width: 44, height: 44)
                            }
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
            guard !taskController.didInitialLoad else { return }
            taskController.didInitialLoad = true
            effectiveScope = request.scope
            startSearch(reset: true)
        }
    }

    private func goBack() {
        if let onBack {
            onBack()
        } else {
            dismiss()
        }
    }

    private func startSearch(
        reset: Bool,
        orderOverride: SearchOrder? = nil,
        timeRangeOverride: SearchTimeRange? = nil
    ) {
        let trimmed = request.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isLoading = false
            return
        }
        if isLoading && !reset { return }
        let gen = taskController.beginNext()
        isLoading = true
        errorMessage = nil
        let reqOrder = orderOverride ?? order
        let reqScope = reset ? request.scope : effectiveScope
        let reqTime = timeRangeOverride ?? timeRange
        if reset {
            effectiveScope = request.scope
            items = []
            hasMore = false
        }
        let targetPage = reset ? 1 : (page + 1)

        taskController.task = Task { @MainActor in
            do {
                let resp = try await store.api.search(
                    keyword: trimmed,
                    page: targetPage,
                    order: reqOrder,
                    scope: reqScope,
                    timeRange: reqTime,
                    localFavoriteIds: store.favoriteIdSet
                )
                guard gen == taskController.generation, !Task.isCancelled else { return }
                if reset {
                    effectiveScope = resp.effectiveScope ?? reqScope
                    items = resp.items
                } else {
                    let existing = Set(items.map(\.id))
                    items.append(contentsOf: resp.items.filter { !existing.contains($0.id) })
                }
                page = resp.page
                total = resp.total
                hasMore = resp.hasMore
                isLoading = false
            } catch is CancellationError {
                if gen == taskController.generation { isLoading = false }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if gen == taskController.generation { isLoading = false }
            } catch {
                if gen == taskController.generation {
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
