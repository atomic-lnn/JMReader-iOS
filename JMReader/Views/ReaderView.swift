import SwiftUI
import UIKit

struct ReaderLaunchConfig: Identifiable {
    let id = UUID()
    let albumId: String
    let title: String
    let chapters: [ChapterItem]
    let localAlbum: DownloadedAlbum?
    let chapterIndex: Int
    let initialPage: Int

    static func online(_ detail: AlbumDetail, chapterIndex: Int, page: Int) -> ReaderLaunchConfig {
        ReaderLaunchConfig(
            albumId: detail.id,
            title: detail.title,
            chapters: detail.chapters,
            localAlbum: nil,
            chapterIndex: chapterIndex,
            initialPage: page
        )
    }

    static func offline(_ local: DownloadedAlbum, chapterIndex: Int, page: Int) -> ReaderLaunchConfig {
        let items = local.chapters.map { ChapterItem(id: $0.id, title: $0.title, index: $0.index) }
        return ReaderLaunchConfig(
            albumId: local.id,
            title: local.title,
            chapters: items,
            localAlbum: local,
            chapterIndex: chapterIndex,
            initialPage: page
        )
    }
}

struct ReaderView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    let config: ReaderLaunchConfig

    @State private var chapterIndex: Int = 0
    @State private var currentPage: Int = 1
    @State private var totalPages: Int = 0
    @State private var photoDetail: PhotoDetail?
    @State private var localFiles: [URL] = []
    @State private var loadedImages: [Int: UIImage] = [:]
    @State private var pageAspectRatios: [Int: CGFloat] = [:]
    @State private var failedPages: Set<Int> = []
    @State private var inFlightPages: Set<Int> = []

    @State private var readMode: ReaderMode = .scroll
    @State private var scaleMode: ImageScaleMode = .fitWidth
    @State private var pageSpacing: PageSpacingMode = .seamless
    @State private var widthPercent: Int = 100

    @State private var showBars = true
    @State private var showDisplayPanel = false
    @State private var showChapterSheet = false
    @State private var sliderJumpTrigger: Int? = nil
    @State private var isLoadingChapter = true
    @State private var chapterError: String?
    @State private var chapterGen = 0
    @State private var pendingScrollTarget: Int? = nil
    @State private var spreadCache: [String: UIImage] = [:]
    @State private var pageTasks: [Int: Task<Void, Never>] = [:]
    @State private var availableImageDomains: [String] = []
    @State private var selectedImageDomain: String = ""
    @State private var drawerTab: Int = 0
    @State private var keepAwake: Bool = true
    @State private var dimInDark: Bool = false

    // 连续滚动模式下的缩放与水平拖拽
    @State private var scrollZoom: CGFloat = 1.0
    @State private var scrollBaseZoom: CGFloat = 1.0
    @State private var scrollPanX: CGFloat = 0
    @State private var scrollBasePanX: CGFloat = 0
    @State private var doublePageZoomed: Bool = false

    private let keepRadius = 6

    var body: some View {
        ZStack {
            (barScheme == .dark ? Color.black : Color(red: 0.96, green: 0.96, blue: 0.97))
                .ignoresSafeArea()

            if isLoadingChapter {
                VStack(spacing: 12) {
                    ProgressView().tint(AppTheme.text(barScheme))
                    Text("正在加载章节…")
                        .font(.subheadline)
                        .foregroundColor(AppTheme.textDim(barScheme))
                }
            } else if let chapterError {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundColor(.orange)
                    Text("章节加载失败")
                        .font(.headline)
                        .foregroundColor(AppTheme.text(barScheme))
                    Text(chapterError)
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(barScheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button {
                        Task { await openChapter(chapterIndex, targetPage: currentPage) }
                    } label: {
                        Text("重试")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(AppTheme.accentForeground(barScheme))
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(AppTheme.accent(barScheme)))
                    }
                    .buttonStyle(.plain)
                }
            } else if totalPages == 0 {
                Text("本章节暂无图片")
                    .font(.subheadline)
                    .foregroundColor(AppTheme.textDim(barScheme))
            } else {
                readerContent
                    .overlay {
                        if scheme == .dark && dimInDark {
                            Color.black.opacity(0.24)
                                .allowsHitTesting(false)
                                .ignoresSafeArea()
                        }
                    }
            }

            if showBars {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    if showDisplayPanel {
                        displaySettingsPanel
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    bottomBar
                }
                .environment(\.colorScheme, barScheme)
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showBars)
        .sheet(isPresented: $showChapterSheet) {
            chapterDrawerSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .task {
            readMode = store.settings.readerMode
            scaleMode = store.settings.imageScaleMode
            pageSpacing = store.settings.pageSpacing
            widthPercent = store.settings.readerWidthPercent
            keepAwake = store.settings.keepScreenAwake
            dimInDark = store.settings.dimImagesInDarkMode
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            availableImageDomains = await store.api.currentImageDomains()
            selectedImageDomain = await store.api.currentPreferredImageDomain() ?? availableImageDomains.first ?? ""
            let startIdx = max(0, min(config.chapterIndex, max(0, config.chapters.count - 1)))
            await openChapter(startIdx, targetPage: max(1, config.initialPage))
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            pageTasks.values.forEach { $0.cancel() }
            pageTasks.removeAll()
            saveCurrentProgress()
            store.flushSave()
            Task { await store.trimCacheIfNeeded(protectedPhotoId: nil) }
        }
    }

    // MARK: - Reader Modes

    @ViewBuilder
    private var readerContent: some View {
        switch readMode {
        case .scroll:
            scrollReaderView.id(chapterGen)
        case .single:
            singlePageReaderView
        case .double:
            doublePageReaderView
        }
    }

    private var scrollReaderView: some View {
        GeometryReader { geo in
            let containerW = max(1, geo.size.width)
            let pageW = containerW * CGFloat(min(100, max(60, widthPercent))) / 100.0
            let maxPan = max(0, (pageW * scrollZoom - containerW) * 0.5)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: pageSpacing.points) {
                        ForEach(1...max(1, totalPages), id: \.self) { pageNum in
                            scrollPageCell(pageNum, pageWidth: pageW)
                                .id(pageNum)
                                .onAppear {
                                    if pendingScrollTarget == nil && currentPage != pageNum {
                                        currentPage = pageNum
                                        saveCurrentProgress()
                                    }
                                    loadWindow(around: pageNum)
                                }
                        }
                        chapterEndCard
                            .frame(width: min(pageW, 460))
                            .padding(.vertical, 28)
                            .padding(.horizontal, 16)
                    }
                    .frame(width: containerW)
                    .scaleEffect(scrollZoom, anchor: .center)
                    .offset(x: scrollPanX)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { val in
                            let next = min(3.2, max(1.0, scrollBaseZoom * val))
                            scrollZoom = next
                            let limit = max(0, (pageW * next - containerW) * 0.5)
                            scrollPanX = min(limit, max(-limit, scrollPanX))
                        }
                        .onEnded { _ in
                            scrollBaseZoom = scrollZoom
                            if scrollZoom <= 1.03 {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    scrollZoom = 1.0
                                    scrollBaseZoom = 1.0
                                    scrollPanX = 0
                                    scrollBasePanX = 0
                                }
                            } else {
                                scrollBasePanX = scrollPanX
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { val in
                            guard scrollZoom > 1.05, maxPan > 0 else { return }
                            if abs(val.translation.width) > abs(val.translation.height) * 0.8 {
                                scrollPanX = min(maxPan, max(-maxPan, scrollBasePanX + val.translation.width))
                            }
                        }
                        .onEnded { _ in
                            scrollBasePanX = scrollPanX
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if scrollZoom > 1.08 {
                            scrollZoom = 1.0
                            scrollBaseZoom = 1.0
                            scrollPanX = 0
                            scrollBasePanX = 0
                        } else {
                            scrollZoom = 1.85
                            scrollBaseZoom = 1.85
                        }
                    }
                }
                .onTapGesture {
                    toggleBars()
                }
                .onAppear {
                    if let target = pendingScrollTarget {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            proxy.scrollTo(target, anchor: .top)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                pendingScrollTarget = nil
                            }
                        }
                    }
                }
                .onChange(of: sliderJumpTrigger) { target in
                    if let target {
                        proxy.scrollTo(target, anchor: .top)
                        sliderJumpTrigger = nil
                    }
                }
            }
        }
        .ignoresSafeArea(edges: .vertical)
    }

    private var singlePageReaderView: some View {
        GeometryReader { geo in
            TabView(selection: $currentPage) {
                ForEach(1...max(1, totalPages), id: \.self) { pageNum in
                    ZStack {
                        Color.black
                        if let img = loadedImages[pageNum] {
                            ZoomablePageView(
                                image: img,
                                scaleMode: scaleMode,
                                widthPercent: widthPercent,
                                onSingleTap: toggleBars
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
                        } else if failedPages.contains(pageNum) {
                            retryPlaceholder(pageNum)
                        } else {
                            ProgressView("第 \(pageNum) 页")
                                .tint(.white)
                                .foregroundColor(.white.opacity(0.75))
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .tag(pageNum)
                    .onAppear {
                        loadWindow(around: pageNum)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onChange(of: currentPage) { page in
            loadWindow(around: page)
            saveCurrentProgress()
        }
    }

    private var doublePageReaderView: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                if let curImg = loadedImages[currentPage] {
                    let currentIsSpread = ImageSizingHelper.isWideSpread(curImg)
                    let currentIsTall = curImg.size.width > 0 && (curImg.size.height / curImg.size.width) > 2.4
                    let singleOnly = currentIsSpread || currentIsTall
                    let nextPageNum = currentPage + 1
                    let nextImg = (!singleOnly && nextPageNum <= totalPages) ? loadedImages[nextPageNum] : nil
                    let wantsSpread = nextImg.map { img in
                        let isTall = img.size.width > 0 && (img.size.height / img.size.width) > 2.4
                        return !ImageSizingHelper.isWideSpread(img) && !isTall
                    } ?? false
                    let spreadKey = "\(chapterGen)-\(currentPage)"
                    let displayImage = wantsSpread ? (spreadCache[spreadKey] ?? curImg) : curImg

                    ZoomablePageView(
                        image: displayImage,
                        scaleMode: scaleMode == .fitWidth ? .fitScreen : scaleMode,
                        widthPercent: widthPercent,
                        onSingleTap: toggleBars,
                        onZoomChanged: { doublePageZoomed = $0 }
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .id("spread-\(chapterIndex)-\(currentPage)")
                    .task(id: wantsSpread ? spreadKey : "") {
                        guard wantsSpread, spreadCache[spreadKey] == nil, let left = nextImg else { return }
                        let right = curImg
                        let composed = await Task.detached(priority: .userInitiated) { () -> UIImage in
                            ImageSizingHelper.composeSpread(left: left, right: right)
                        }.value
                        guard spreadKey == "\(chapterGen)-\(currentPage)" else { return }
                        spreadCache = [spreadKey: composed]
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 44)
                            .onEnded { val in
                                let horizontal = abs(val.translation.width) > abs(val.translation.height) * 1.4
                                guard !doublePageZoomed, horizontal else { return }
                                if val.translation.width > 44 {
                                    doublePageZoomed = false
                                    advanceDoublePage(step: wantsSpread ? 2 : 1)
                                } else if val.translation.width < -44 {
                                    doublePageZoomed = false
                                    let prevSingleOnly = loadedImages[currentPage - 1].map { img in
                                        let isTall = img.size.width > 0 && (img.size.height / img.size.width) > 2.4
                                        return ImageSizingHelper.isWideSpread(img) || isTall
                                    } ?? false
                                    advanceDoublePage(step: prevSingleOnly ? -1 : -2)
                                }
                            }
                    )
                } else if failedPages.contains(currentPage) {
                    retryPlaceholder(currentPage)
                } else {
                    ProgressView("第 \(currentPage) 页")
                        .tint(.white)
                        .foregroundColor(.white.opacity(0.75))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onAppear {
            loadWindow(around: currentPage)
        }
    }

    @ViewBuilder
    private func scrollPageCell(_ pageNum: Int, pageWidth: CGFloat) -> some View {
        let ratio = pageAspectRatios[pageNum] ?? 1.42
        let exactHeight = max(120, pageWidth * ratio)

        if let img = loadedImages[pageNum] {
            let imgRatio = img.size.width > 0 ? (img.size.height / img.size.width) : ratio
            Image(uiImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: pageWidth, height: max(40, pageWidth * imgRatio))
        } else if failedPages.contains(pageNum) {
            retryPlaceholder(pageNum)
                .frame(width: pageWidth, height: min(exactHeight, 440))
                .background(AppTheme.card(scheme))
        } else {
            ZStack {
                AppTheme.card(scheme).opacity(0.5)
                VStack(spacing: 8) {
                    ProgressView().tint(AppTheme.textDim(scheme))
                    Text("第 \(pageNum) 页")
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(scheme))
                }
            }
            .frame(width: pageWidth, height: exactHeight)
        }
    }

    private func retryPlaceholder(_ pageNum: Int) -> some View {
        Button {
            failedPages.remove(pageNum)
            loadPage(pageNum, force: true, forceRefresh: true)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "arrow.clockwise")
                    .font(.title2)
                Text("第 \(pageNum) 页加载失败，点击重试")
                    .font(.caption)
            }
            .foregroundColor(AppTheme.textDim(scheme))
            .padding()
        }
    }

    private var chapterEndCard: some View {
        VStack(spacing: 12) {
            let hasNext = chapterIndex + 1 < config.chapters.count
            Text(hasNext ? "本章已读完" : "已是最后一章")
                .font(.headline)
                .foregroundColor(AppTheme.text(scheme))
            if hasNext {
                let nextCh = config.chapters[chapterIndex + 1]
                Text("下一话：\(nextCh.title)")
                    .font(.caption)
                    .foregroundColor(AppTheme.textDim(scheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Button {
                    Task { await openChapter(chapterIndex + 1, targetPage: 1) }
                } label: {
                    Text("继续阅读下一话 →")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(AppTheme.accentForeground(scheme))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(AppTheme.accent(scheme)))
                }
                .buttonStyle(.plain)
            } else {
                Button("返回详情") {
                    saveCurrentProgress()
                    dismiss()
                }
                .font(.subheadline.weight(.medium))
                .foregroundColor(AppTheme.text(scheme))
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .glassPill(scheme)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .glassCard(scheme, cornerRadius: 16)
    }

    // MARK: - 栞间风格毛玻璃顶底栏 + 画面面板 + 目录抽屉

    /// 单页 / 双页模式画布恒为纯黑，浅色主题下毛玻璃顶底栏与设置面板强制使用深色配色，避免黑底毛玻璃配深色字看不清
    private var barScheme: ColorScheme {
        readMode == .scroll ? scheme : .dark
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                saveCurrentProgress()
                dismiss()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(AppTheme.text(barScheme))
                    .frame(width: 34, height: 34)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(config.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(AppTheme.text(barScheme))
                    .lineLimit(1)
                if chapterIndex < config.chapters.count {
                    Text(config.chapters[chapterIndex].title)
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(barScheme))
                        .lineLimit(1)
                }
            }

            Spacer()

            if chapterIndex < config.chapters.count {
                let ch = config.chapters[chapterIndex]
                let bookmarked = store.isBookmarked(albumId: config.albumId, chapterId: ch.id, page: currentPage)
                Button {
                    store.toggleBookmark(
                        albumId: config.albumId,
                        albumTitle: config.title,
                        chapterId: ch.id,
                        chapterIndex: ch.index,
                        chapterTitle: ch.title,
                        page: currentPage
                    )
                } label: {
                    Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(bookmarked ? AppTheme.starAccent(barScheme) : AppTheme.text(barScheme))
                        .frame(width: 34, height: 34)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(AppTheme.stroke(barScheme)),
            alignment: .bottom
        )
    }

    private var displaySettingsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("阅读模式")
                    .font(.caption)
                    .foregroundColor(AppTheme.textDim(barScheme))
                HStack(spacing: 8) {
                    ForEach(ReaderMode.allCases) { mode in
                        pillButton(mode.title, active: readMode == mode) {
                            pendingScrollTarget = currentPage > 1 ? currentPage : nil
                            readMode = mode
                            resetScrollZoom()
                            store.updateSettings { $0.readerMode = mode }
                            loadWindow(around: currentPage)
                        }
                    }
                }
            }

            if readMode != .scroll {
                VStack(alignment: .leading, spacing: 6) {
                    Text("图片大小适配")
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(barScheme))
                    HStack(spacing: 6) {
                        ForEach(ImageScaleMode.allCases) { mode in
                            pillButton(mode.title, active: scaleMode == mode) {
                                scaleMode = mode
                                store.updateSettings { $0.imageScaleMode = mode }
                            }
                        }
                    }
                }
            }

            if readMode == .scroll {
                VStack(alignment: .leading, spacing: 6) {
                    Text("页间留白（条漫推荐无缝）")
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(barScheme))
                    HStack(spacing: 8) {
                        ForEach(PageSpacingMode.allCases) { sp in
                            pillButton(sp.title, active: pageSpacing == sp) {
                                pageSpacing = sp
                                store.updateSettings { $0.pageSpacing = sp }
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("画面宽度占比")
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(barScheme))
                    Spacer()
                    Text("\(widthPercent)%")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(AppTheme.text(barScheme))
                }
                Slider(
                    value: Binding(
                        get: { Double(widthPercent) },
                        set: { val in
                            let rounded = Int((val / 5.0).rounded()) * 5
                            let clamped = min(100, max(60, rounded))
                            if clamped != widthPercent {
                                widthPercent = clamped
                                resetScrollZoom()
                                store.updateSettings { $0.readerWidthPercent = clamped }
                            }
                        }
                    ),
                    in: 60...100,
                    step: 5
                )
                .tint(AppTheme.accent(barScheme))
            }

            HStack(spacing: 8) {
                pillButton(keepAwake ? "屏幕常亮：开" : "屏幕常亮：关", active: keepAwake) {
                    keepAwake.toggle()
                    UIApplication.shared.isIdleTimerDisabled = keepAwake
                    store.updateSettings { $0.keepScreenAwake = keepAwake }
                }
                pillButton(dimInDark ? "深色压暗：开" : "深色压暗：关", active: dimInDark) {
                    dimInDark.toggle()
                    store.updateSettings { $0.dimImagesInDarkMode = dimInDark }
                }
            }

            if config.localAlbum == nil && !availableImageDomains.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("图床分流（切线即刻重试）")
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(barScheme))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(availableImageDomains.enumerated()), id: \.element) { idx, domain in
                                let active = (selectedImageDomain == domain)
                                Button {
                                    selectedImageDomain = domain
                                    Task {
                                        await store.api.selectImageDomain(domain)
                                        let retryList = Array(failedPages)
                                        failedPages.removeAll()
                                        if loadedImages[currentPage] == nil {
                                            loadPage(currentPage, force: true, forceRefresh: true)
                                        }
                                        for p in retryList where p != currentPage {
                                            loadPage(p, force: true, forceRefresh: true)
                                        }
                                    }
                                } label: {
                                    Text("线路 \(idx + 1)")
                                        .font(.caption.weight(active ? .semibold : .regular))
                                        .foregroundColor(active ? AppTheme.accentForeground(barScheme) : AppTheme.text(barScheme))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(active ? AppTheme.accent(barScheme) : AppTheme.card(barScheme))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(AppTheme.stroke(barScheme)),
            alignment: .top
        )
    }

    private func pillButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .regular))
                .foregroundColor(active ? AppTheme.accentForeground(barScheme) : AppTheme.text(barScheme))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.horizontal, 6)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? AppTheme.accent(barScheme) : AppTheme.card(barScheme))
                )
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            // 第一行：‹  当前页  [———●——]  总页数  ›（还原栞间阅读器底栏）
            HStack(spacing: 10) {
                Button {
                    if chapterIndex > 0 {
                        Task { await openChapter(chapterIndex - 1, targetPage: 1) }
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(chapterIndex > 0 ? AppTheme.text(barScheme) : AppTheme.textDim(barScheme).opacity(0.4))
                        .frame(width: 28, height: 28)
                }
                .disabled(chapterIndex <= 0)

                Text("\(currentPage)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundColor(AppTheme.text(barScheme))

                if totalPages > 1 {
                    Slider(
                        value: Binding(
                            get: { Double(currentPage) },
                            set: { val in
                                let target = max(1, min(totalPages, Int(val.rounded())))
                                if target != currentPage {
                                    currentPage = target
                                    sliderJumpTrigger = target
                                    loadWindow(around: target)
                                }
                            }
                        ),
                        in: 1...Double(max(1, totalPages)),
                        step: 1
                    )
                    .tint(AppTheme.accent(barScheme))
                } else {
                    Spacer()
                }

                Text("\(totalPages)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(AppTheme.textDim(barScheme))

                Button {
                    if chapterIndex + 1 < config.chapters.count {
                        Task { await openChapter(chapterIndex + 1, targetPage: 1) }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(chapterIndex + 1 < config.chapters.count ? AppTheme.text(barScheme) : AppTheme.textDim(barScheme).opacity(0.4))
                        .frame(width: 28, height: 28)
                }
                .disabled(chapterIndex + 1 >= config.chapters.count)
            }

            Divider()

            // 第二行：⚙ 设置（画面适配）  |  ☰ 目录（快速切章）
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showDisplayPanel.toggle()
                    }
                } label: {
                    Label("设置", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(showDisplayPanel ? .semibold : .regular))
                        .foregroundColor(AppTheme.text(barScheme))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)

                Button {
                    showDisplayPanel = false
                    showChapterSheet = true
                } label: {
                    Label("目录", systemImage: "list.bullet")
                        .font(.subheadline)
                        .foregroundColor(AppTheme.text(barScheme))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(AppTheme.stroke(barScheme)),
            alignment: .top
        )
    }

    private var chapterDrawerSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("抽屉视图", selection: $drawerTab) {
                    Text("目录 (\(config.chapters.count))").tag(0)
                    Text("书签 (\(store.bookmarks(for: config.albumId).count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if drawerTab == 0 {
                    List {
                        ForEach(Array(config.chapters.enumerated()), id: \.element.id) { idx, ch in
                            Button {
                                showChapterSheet = false
                                if idx != chapterIndex {
                                    Task { await openChapter(idx, targetPage: 1) }
                                }
                            } label: {
                                HStack {
                                    Text("\(ch.index)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundColor(AppTheme.textDim(scheme))
                                        .frame(width: 28, alignment: .leading)
                                    Text(ch.title)
                                        .font(.subheadline.weight(idx == chapterIndex ? .semibold : .regular))
                                        .foregroundColor(AppTheme.text(scheme))
                                    Spacer()
                                    if idx == chapterIndex {
                                        Text("当前")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(AppTheme.accentForeground(scheme))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(AppTheme.accent(scheme)))
                                    }
                                }
                            }
                        }
                    }
                } else {
                    let bms = store.bookmarks(for: config.albumId)
                    if bms.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bookmark")
                                .font(.system(size: 34))
                                .foregroundColor(AppTheme.textDim(scheme))
                            Text("还没有书签")
                                .font(.headline)
                            Text("阅读时点击右上角书签图标即可收藏当前页")
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List {
                            ForEach(bms) { bm in
                                Button {
                                    showChapterSheet = false
                                    if let idx = config.chapters.firstIndex(where: { $0.id == bm.chapterId })
                                        ?? config.chapters.firstIndex(where: { $0.index == bm.chapterIndex }) {
                                        if idx != chapterIndex {
                                            Task { await openChapter(idx, targetPage: bm.page) }
                                        } else {
                                            let target = min(max(1, bm.page), max(1, totalPages))
                                            currentPage = target
                                            sliderJumpTrigger = target
                                            loadWindow(around: target)
                                        }
                                    }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(bm.chapterTitle.isEmpty ? "第 \(bm.chapterIndex) 话" : bm.chapterTitle)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundColor(AppTheme.text(scheme))
                                            Text("第 \(bm.page) 页")
                                                .font(.caption)
                                                .foregroundColor(AppTheme.textDim(scheme))
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.up.right")
                                            .font(.caption)
                                            .foregroundColor(AppTheme.textDim(scheme))
                                    }
                                }
                            }
                            .onDelete { offsets in
                                for idx in offsets {
                                    store.removeBookmark(id: bms[idx].id)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(drawerTab == 0 ? "目录（共 \(config.chapters.count) 话）" : "本书书签")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Helpers & Loading

    private func toggleBars() {
        withAnimation(.easeInOut(duration: 0.2)) {
            if showBars {
                showDisplayPanel = false
            }
            showBars.toggle()
        }
    }

    private func resetScrollZoom() {
        scrollZoom = 1.0
        scrollBaseZoom = 1.0
        scrollPanX = 0
        scrollBasePanX = 0
    }

    private func advanceDoublePage(step: Int) {
        if step > 0 {
            let next = currentPage + step
            if next <= totalPages {
                currentPage = next
                loadWindow(around: next)
                saveCurrentProgress()
            } else if chapterIndex + 1 < config.chapters.count {
                Task { await openChapter(chapterIndex + 1, targetPage: 1) }
            }
        } else {
            if currentPage > 1 {
                let next = max(1, currentPage + step)
                currentPage = next
                loadWindow(around: next)
                saveCurrentProgress()
            } else if chapterIndex > 0 {
                Task { await openChapter(chapterIndex - 1, targetPage: Int.max) }
            }
        }
    }

    private func openChapter(_ index: Int, targetPage: Int) async {
        guard index >= 0 && index < config.chapters.count else { return }
        if totalPages > 0 {
            saveCurrentProgress()
        }
        chapterGen += 1
        let gen = chapterGen
        pageTasks.values.forEach { $0.cancel() }
        pageTasks.removeAll()
        chapterIndex = index
        currentPage = max(1, targetPage)
        totalPages = 0
        photoDetail = nil
        localFiles = []
        loadedImages.removeAll()
        pageAspectRatios.removeAll()
        failedPages.removeAll()
        inFlightPages.removeAll()
        spreadCache.removeAll()
        pendingScrollTarget = nil
        chapterError = nil
        isLoadingChapter = true
        resetScrollZoom()

        if let local = config.localAlbum {
            guard index < local.chapters.count else {
                chapterError = "离线文件中找不到该章节"
                isLoadingChapter = false
                return
            }
            let ch = local.chapters[index]
            localFiles = ch.files.map { store.localFileURL(albumId: local.id, relativePath: $0) }
            totalPages = localFiles.count
            currentPage = min(max(1, targetPage), max(1, totalPages))
            pendingScrollTarget = currentPage > 1 ? currentPage : nil
            isLoadingChapter = false
            loadWindow(around: currentPage)
            return
        }

        let ch = config.chapters[index]
        do {
            let detail = try await store.api.chapter(photoId: ch.id)
            guard gen == chapterGen else { return }
            photoDetail = detail
            totalPages = detail.imageNames.count
            currentPage = min(max(1, targetPage), max(1, totalPages))
            pendingScrollTarget = currentPage > 1 ? currentPage : nil
            isLoadingChapter = false
            loadWindow(around: currentPage)
        } catch {
            guard gen == chapterGen else { return }
            chapterError = error.localizedDescription
            isLoadingChapter = false
        }
    }

    private func loadWindow(around center: Int) {
        guard totalPages > 0 else { return }
        let preload = max(1, store.settings.preloadPages)
        let ahead = min(totalPages, center + preload + 1)
        let behind = max(1, center - 2)
        for p in behind...ahead {
            loadPage(p, force: false)
        }
        let lo = max(1, center - keepRadius)
        let hi = min(totalPages, center + keepRadius)
        for key in Array(loadedImages.keys) where key < lo || key > hi {
            loadedImages.removeValue(forKey: key)
        }
        for key in Array(pageTasks.keys) where key < lo || key > hi {
            pageTasks[key]?.cancel()
            pageTasks.removeValue(forKey: key)
            inFlightPages.remove(key)
        }
    }

    private func loadPage(_ pageNum: Int, force: Bool, forceRefresh: Bool = false) {
        guard pageNum >= 1 && pageNum <= totalPages else { return }
        if !force && (loadedImages[pageNum] != nil || inFlightPages.contains(pageNum)) {
            return
        }
        if force {
            pageTasks[pageNum]?.cancel()
            pageTasks.removeValue(forKey: pageNum)
        }
        inFlightPages.insert(pageNum)
        let gen = chapterGen

        if !localFiles.isEmpty {
            let url = localFiles[pageNum - 1]
            pageTasks[pageNum] = Task {
                let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    guard let data = try? Data(contentsOf: url) else { return nil }
                    return ImageSizingHelper.decode(data, maxPixelDimension: 4096)
                }.value
                guard gen == chapterGen && !Task.isCancelled else { return }
                pageTasks.removeValue(forKey: pageNum)
                inFlightPages.remove(pageNum)
                if let img {
                    if img.size.width > 0 {
                        pageAspectRatios[pageNum] = img.size.height / img.size.width
                    }
                    loadedImages[pageNum] = img
                    failedPages.remove(pageNum)
                } else {
                    failedPages.insert(pageNum)
                }
            }
            return
        }

        guard let photo = photoDetail, pageNum - 1 < photo.imageNames.count else {
            inFlightPages.remove(pageNum)
            return
        }
        let imgName = photo.imageNames[pageNum - 1]
        let pid = photo.id
        let sid = photo.scrambleId

        pageTasks[pageNum] = Task {
            do {
                let data = try await store.api.fetchPageData(
                    photoId: pid,
                    imageName: imgName,
                    scrambleId: sid,
                    forceRefresh: forceRefresh
                )
                if Task.isCancelled { return }
                let ui = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    ImageSizingHelper.decode(data, maxPixelDimension: 4096)
                }.value
                guard gen == chapterGen && !Task.isCancelled else { return }
                pageTasks.removeValue(forKey: pageNum)
                inFlightPages.remove(pageNum)
                if let ui {
                    if ui.size.width > 0 {
                        pageAspectRatios[pageNum] = ui.size.height / ui.size.width
                    }
                    loadedImages[pageNum] = ui
                    failedPages.remove(pageNum)
                } else {
                    failedPages.insert(pageNum)
                }
            } catch {
                guard gen == chapterGen && !Task.isCancelled else { return }
                pageTasks.removeValue(forKey: pageNum)
                inFlightPages.remove(pageNum)
                failedPages.insert(pageNum)
            }
        }
    }

    private func saveCurrentProgress() {
        guard totalPages > 0, chapterIndex < config.chapters.count else { return }
        let ch = config.chapters[chapterIndex]
        var chapterTotal = config.chapters.count
        if config.localAlbum != nil, let old = store.progress(for: config.albumId) {
            chapterTotal = max(chapterTotal, old.chapterTotal)
        }
        chapterTotal = max(chapterTotal, ch.index)
        store.saveProgress(ReadingProgress(
            id: config.albumId,
            title: config.title,
            chapterIndex: ch.index,
            chapterId: ch.id,
            chapterTitle: ch.title,
            chapterTotal: chapterTotal,
            page: currentPage,
            count: totalPages,
            updated: Date().timeIntervalSince1970,
            isLocal: config.localAlbum != nil
        ))
    }
}
