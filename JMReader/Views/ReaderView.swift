import SwiftUI
import UIKit

private struct DisplayPageGroup: Identifiable, Hashable {
    let pages: [Int]
    var id: Int { pages[0] }
}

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

private struct VisiblePagePreference: PreferenceKey {
    static let defaultValue = ReadingPolicy.Viewport()
    static func reduce(value: inout ReadingPolicy.Viewport, nextValue: () -> ReadingPolicy.Viewport) {
        value.merge(nextValue())
    }
}

struct ReaderView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var visiblePages = Set<Int>()
    @State private var lowData = false
    @State private var bookOnly = false
    @State private var zoomedPages = Set<Int>()
    @State private var hideTask: Task<Void, Never>?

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
    @State private var pagePixelSizes: [Int: CGSize] = [:]
    @State private var failedPages: Set<Int> = []

    @State private var readMode: ReaderMode = .scroll
    @State private var scaleMode: ImageScaleMode = .fitWidth
    @State private var pageSpacing: PageSpacingMode = .seamless
    @State private var widthPercent: Int = 100
    @State private var autoStitchSlices: Bool = true

    @State private var showBars = true
    @State private var showDisplayPanel = false
    @State private var showChapterSheet = false
    @State private var sliderJumpTrigger: Int? = nil
    @State private var isLoadingChapter = true
    @State private var chapterError: String?
    @State private var chapterGen = 0
    @State private var pendingScrollTarget: Int? = nil
    @State private var spreadCache: [String: UIImage] = [:]
    @State private var stitchedCache: [String: UIImage] = [:]
    @State private var dismissedSliceHint: Bool = false
    @State private var pageTasks: [Int: Task<Void, Never>] = [:]
    @State private var availableImageDomains: [String] = []
    @State private var selectedImageDomain: String = ""
    @State private var drawerTab: Int = 0
    @State private var keepAwake: Bool = true
    @State private var dimInDark: Bool = false
    @State private var pendingProgressSave: Task<Void, Never>? = nil

    // 连续滚动模式下的缩放与水平拖拽
    @State private var scrollZoom: CGFloat = 1.0
    @State private var scrollBaseZoom: CGFloat = 1.0
    @State private var scrollPanX: CGFloat = 0
    @State private var scrollBasePanX: CGFloat = 0
    @State private var doublePageZoomed: Bool = false

    private var canSwipeBack: Bool {
        readMode == .scroll && scrollZoom <= 1.03
    }

    var body: some View {
        ZStack {
            (barScheme == .dark ? Color.black : AppTheme.background(.light))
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
                        .foregroundColor(.primary)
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
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(AppTheme.accentForeground(barScheme))
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .glassChoice(barScheme, selected: true)
                    }
                    .buttonStyle(GlassPressStyle())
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
        }
        .swipeBack(enabled: canSwipeBack) {
            flushProgressSave()
            dismiss()
        }
        .overlay {
            if showBars {
                VStack(spacing: 0) {
                    topBar
                    if hasDetectedThinSlices && !dismissedSliceHint {
                        sliceHintBanner
                            .padding(.top, 10)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer(minLength: 0)
                    GlassGroup(spacing: 10) {
                        VStack(spacing: 0) {
                            if showDisplayPanel {
                                ScrollView {
                                    displaySettingsPanel
                                }
                                .frame(maxHeight: 430)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            bottomBar
                        }
                    }
                }
                .environment(\.colorScheme, barScheme)
                .transition(.opacity)
            } else if hasDetectedThinSlices && !dismissedSliceHint {
                VStack(spacing: 0) {
                    sliceHintBanner
                        .padding(.top, 12)
                    Spacer()
                }
                .environment(\.colorScheme, barScheme)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: phase) { value in
            if value != .active {
                flushProgressSave()
                store.flushSave()
            }
        }
        .onChange(of: currentPage) { _ in
            if totalPages > 0 { scheduleProgressSave() }
            if showBars { scheduleHide() }
        }
        .onChange(of: readMode) { _ in
            zoomedPages.removeAll()
            doublePageZoomed = false
            visiblePages.removeAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            PageMemoryCache.shared.clear()
            CoverMemoryCache.shared.clear()
            let needed = visiblePages.union([currentPage, currentPage < totalPages ? currentPage + 1 : currentPage])
            loadedImages = loadedImages.filter { needed.contains($0.key) }
            stitchedCache.removeAll()
        }
        .onChange(of: showBars) { _ in scheduleHide() }
        .onChange(of: showDisplayPanel) { _ in scheduleHide() }
        .onChange(of: showChapterSheet) { _ in scheduleHide() }
        .onChange(of: isLoadingChapter) { _ in scheduleHide() }
        .onChange(of: voiceOver) { _ in scheduleHide() }
        .statusBarHidden(!showBars)
        .sheet(isPresented: $showChapterSheet) {
            chapterDrawerSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .task {
            let saved = store.display(for: config.albumId)
            bookOnly = saved != nil
            readMode = saved?.mode ?? store.settings.readerMode
            scaleMode = saved?.scale ?? store.settings.imageScaleMode
            pageSpacing = saved?.spacing ?? store.settings.pageSpacing
            widthPercent = saved?.width ?? store.settings.readerWidthPercent
            autoStitchSlices = store.settings.autoStitchSlices
            keepAwake = store.settings.keepScreenAwake
            dimInDark = store.settings.dimImagesInDarkMode
            UIApplication.shared.isIdleTimerDisabled = keepAwake
            availableImageDomains = await store.api.currentImageDomains()
            selectedImageDomain = await store.api.currentPreferredImageDomain() ?? availableImageDomains.first ?? ""
            let startIdx = max(0, min(config.chapterIndex, max(0, config.chapters.count - 1)))
            await openChapter(startIdx, targetPage: max(1, config.initialPage))
        }
        .onDisappear {
            hideTask?.cancel()
            UIApplication.shared.isIdleTimerDisabled = false
            pageTasks.values.forEach { $0.cancel() }
            pageTasks.removeAll()
            flushProgressSave()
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
            let viewportHeight = pendingScrollTarget == nil ? geo.size.height : 0

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: pageSpacing.points) {
                        ForEach(1...max(1, totalPages), id: \.self) { pageNum in
                            scrollPageCell(pageNum, pageWidth: pageW)
                                .id(pageNum)
                                .background {
                                    GeometryReader { page in
                                        let frame = page.frame(in: .named("readerViewport"))
                                        var viewport = ReadingPolicy.Viewport()
                                        viewport.include(page: pageNum, frame: frame, height: viewportHeight)
                                        return Color.clear.preference(key: VisiblePagePreference.self, value: viewport)
                                    }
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
                .coordinateSpace(name: "readerViewport")
                .onPreferenceChange(VisiblePagePreference.self) { viewport in
                    guard pendingScrollTarget == nil, let focus = viewport.focus, focus <= totalPages,
                          viewport.pages != visiblePages || currentPage != focus else { return }
                    if visiblePages != viewport.pages { visiblePages = viewport.pages }
                    if currentPage != focus { currentPage = focus }
                    loadWindow(around: focus)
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
                        let gen = chapterGen
                        DispatchQueue.main.async {
                            guard gen == chapterGen, pendingScrollTarget == target else { return }
                            proxy.scrollTo(target, anchor: .top)
                            DispatchQueue.main.async {
                                if gen == chapterGen { pendingScrollTarget = nil }
                            }
                        }
                    }
                }
                .onChange(of: sliderJumpTrigger) { target in
                    if let target {
                        pendingScrollTarget = nil
                        proxy.scrollTo(target, anchor: .top)
                        sliderJumpTrigger = nil
                    }
                }
            }
        }
        .ignoresSafeArea(edges: .vertical)
    }

    private var singlePageReaderView: some View {
        let groups = displayGroups
        let selectionBinding = Binding<Int>(
            get: { groupStartPage(for: currentPage, in: groups) },
            set: { newPage in
                if currentPage != newPage {
                    currentPage = newPage
                }
            }
        )

        return GeometryReader { geo in
            TabView(selection: selectionBinding) {
                ForEach(groups) { group in
                    let startPage = group.id
                    let sKey = stitchKey(for: group.pages)
                    let isMulti = group.pages.count > 1
                    let allReady = isMulti && group.pages.allSatisfy { loadedImages[$0] != nil }
                    let displayImg = isMulti ? (stitchedCache[sKey] ?? loadedImages[startPage]) : loadedImages[startPage]

                    ZStack {
                        Color.black
                        if let img = displayImg {
                            ZoomablePageView(
                                image: img,
                                scaleMode: scaleMode,
                                widthPercent: widthPercent,
                                onSingleTap: toggleBars,
                                onZoomChanged: { zoomed in
                                    if zoomed { zoomedPages.insert(startPage) }
                                    else { zoomedPages.remove(startPage) }
                                }
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
                        } else if failedPages.contains(startPage) {
                            retryPlaceholder(startPage)
                        } else {
                            ProgressView("第 \(startPage) 页")
                                .tint(.white)
                                .foregroundColor(.white.opacity(0.75))
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .tag(startPage)
                    .task(id: allReady ? sKey : "") {
                        guard allReady, stitchedCache[sKey] == nil else { return }
                        let imgs = group.pages.compactMap { loadedImages[$0] }
                        guard imgs.count == group.pages.count else { return }
                        let stitched = await Task.detached(priority: .userInitiated) { () -> UIImage in
                            ImageSizingHelper.stitchVertically(imgs)
                        }.value
                        guard sKey.hasPrefix("\(chapterGen)-") else { return }
                        storeStitchedImage(stitched, forKey: sKey)
                    }
                    .onDisappear { zoomedPages.remove(startPage) }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onChange(of: currentPage) { page in
            loadWindow(around: page)
        }
    }

    private var doublePageReaderView: some View {
        let groups = displayGroups
        let curIdx = groupIndex(for: currentPage, in: groups)
        let curGroup = curIdx < groups.count ? groups[curIdx] : DisplayPageGroup(pages: [currentPage])
        let curStart = curGroup.id
        let curStitchKey = stitchKey(for: curGroup.pages)
        let curMulti = curGroup.pages.count > 1
        let curAllReady = curGroup.pages.allSatisfy { loadedImages[$0] != nil }
        let curResolved = curMulti ? (stitchedCache[curStitchKey] ?? loadedImages[curStart]) : loadedImages[curStart]

        let nextGroup: DisplayPageGroup? = (curIdx + 1 < groups.count) ? groups[curIdx + 1] : nil
        let nextMulti = (nextGroup?.pages.count ?? 0) > 1
        let nextStitchKey = nextGroup.map { stitchKey(for: $0.pages) } ?? ""
        let nextAllReady = nextGroup.map { grp in grp.pages.allSatisfy { loadedImages[$0] != nil } } ?? false
        let nextResolved = nextGroup.flatMap { grp in
            nextMulti ? (stitchedCache[nextStitchKey] ?? loadedImages[grp.id]) : loadedImages[grp.id]
        }

        return GeometryReader { geo in
            ZStack {
                Color.black

                if let curImg = curResolved {
                    let currentIsSpread = ImageSizingHelper.isWideSpread(curImg)
                    let currentIsTall = curImg.size.width > 0 && (curImg.size.height / curImg.size.width) > 2.4
                    let currentIsThin = !autoStitchSlices && ImageSizingHelper.isThinSlice(curImg)
                    let singleOnly = currentIsSpread || currentIsTall || currentIsThin

                    let canPairNext = !singleOnly && nextGroup != nil
                    let validNextImg: UIImage? = canPairNext ? nextResolved : nil
                    let wantsSpread = validNextImg.map { img in
                        let isTall = img.size.width > 0 && (img.size.height / img.size.width) > 2.4
                        let isThin = !autoStitchSlices && ImageSizingHelper.isThinSlice(img)
                        return !ImageSizingHelper.isWideSpread(img) && !isTall && !isThin
                    } ?? false

                    let spreadKey = "\(curStitchKey)|\(nextStitchKey)"
                    let spreadTaskKey = "\(spreadKey)|\(curAllReady ? 1 : 0)|\(nextAllReady ? 1 : 0)|\(wantsSpread ? 1 : 0)"
                    let displayImage = wantsSpread ? (spreadCache[spreadKey] ?? curImg) : curImg

                    ZoomablePageView(
                        image: displayImage,
                        scaleMode: scaleMode == .fitWidth ? .fitScreen : scaleMode,
                        widthPercent: widthPercent,
                        onSingleTap: toggleBars,
                        onZoomChanged: { doublePageZoomed = $0 }
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .id("spread-\(chapterIndex)-\(curStart)")
                    .task(id: spreadTaskKey) {
                        var rightImg = curImg
                        if curMulti, curAllReady {
                            if let cached = stitchedCache[curStitchKey] {
                                rightImg = cached
                            } else {
                                let imgs = curGroup.pages.compactMap { loadedImages[$0] }
                                if imgs.count == curGroup.pages.count {
                                    let stitched = await Task.detached(priority: .userInitiated) { () -> UIImage in
                                        ImageSizingHelper.stitchVertically(imgs)
                                    }.value
                                    guard curStitchKey.hasPrefix("\(chapterGen)-") else { return }
                                    storeStitchedImage(stitched, forKey: curStitchKey)
                                    rightImg = stitched
                                }
                            }
                        }

                        guard wantsSpread, let nextGrp = nextGroup else { return }
                        var leftImg = validNextImg
                        if nextMulti, nextAllReady {
                            if let cached = stitchedCache[nextStitchKey] {
                                leftImg = cached
                            } else {
                                let imgs = nextGrp.pages.compactMap { loadedImages[$0] }
                                if imgs.count == nextGrp.pages.count {
                                    let stitched = await Task.detached(priority: .userInitiated) { () -> UIImage in
                                        ImageSizingHelper.stitchVertically(imgs)
                                    }.value
                                    guard nextStitchKey.hasPrefix("\(chapterGen)-") else { return }
                                    storeStitchedImage(stitched, forKey: nextStitchKey)
                                    leftImg = stitched
                                }
                            }
                        }

                        guard let left = leftImg, spreadCache[spreadKey] == nil else { return }
                        let right = rightImg
                        let composed = await Task.detached(priority: .userInitiated) { () -> UIImage in
                            ImageSizingHelper.composeSpread(left: left, right: right)
                        }.value
                        guard spreadKey.hasPrefix("\(chapterGen)-") else { return }
                        spreadCache = [spreadKey: composed]
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 44)
                            .onEnded { val in
                                let horizontal = abs(val.translation.width) > abs(val.translation.height) * 1.4
                                guard !doublePageZoomed, horizontal else { return }
                                if val.translation.width > 44 {
                                    doublePageZoomed = false
                                    advanceDoubleGroup(from: curIdx, delta: wantsSpread ? 2 : 1, groups: groups)
                                } else if val.translation.width < -44 {
                                    doublePageZoomed = false
                                    let prevSingleOnly: Bool = {
                                        guard curIdx > 0 else { return true }
                                        let prevGrp = groups[curIdx - 1]
                                        let pKey = stitchKey(for: prevGrp.pages)
                                        let prevImg = (prevGrp.pages.count > 1 ? stitchedCache[pKey] : nil) ?? loadedImages[prevGrp.id]
                                        return prevImg.map { img in
                                            let isTall = img.size.width > 0 && (img.size.height / img.size.width) > 2.4
                                            let isThin = !autoStitchSlices && ImageSizingHelper.isThinSlice(img)
                                            return ImageSizingHelper.isWideSpread(img) || isTall || isThin
                                        } ?? false
                                    }()
                                    advanceDoubleGroup(from: curIdx, delta: prevSingleOnly ? -1 : -2, groups: groups)
                                }
                            }
                    )
                } else if failedPages.contains(curStart) {
                    retryPlaceholder(curStart)
                } else {
                    ProgressView("第 \(curStart) 页")
                        .tint(.white)
                        .foregroundColor(.white.opacity(0.75))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onAppear {
            loadWindow(around: curStart)
        }
    }

    private func scrollPageCell(_ pageNum: Int, pageWidth: CGFloat) -> some View {
        let exactHeight = ReadingPolicy.scrollHeight(width: pageWidth, size: pagePixelSizes[pageNum])
        let image = loadedImages[pageNum]
        let failed = image == nil && failedPages.contains(pageNum)
        return ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fit)
            } else if failed {
                AppTheme.card(scheme)
                retryPlaceholder(pageNum)
            } else {
                AppTheme.card(scheme).opacity(0.5)
                if exactHeight >= 80 {
                    VStack(spacing: 8) {
                        ProgressView().tint(AppTheme.textDim(scheme))
                        Text("第 \(pageNum) 页")
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                    }
                }
            }
        }
        .frame(width: pageWidth, height: failed ? min(max(120, exactHeight), 440) : exactHeight)
    }

    private func retryPlaceholder(_ pageNum: Int) -> some View {
        Button {
            failedPages.remove(pageNum)
            loadPage(pageNum, force: true, forceRefresh: true)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "arrow.clockwise")
                    .font(.title2)
                Text(localFiles.isEmpty ? "第 \(pageNum) 页加载失败，点击重试" : "第 \(pageNum) 页缺失，点击联网补下")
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
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(AppTheme.accentForeground(scheme))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 10)
                        .glassChoice(scheme, selected: true)
                }
                .buttonStyle(GlassPressStyle())
            } else {
                Button {
                    flushProgressSave()
                    dismiss()
                } label: {
                    Text("返回详情")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(AppTheme.text(scheme))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .glassPill(scheme)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(GlassPressStyle())
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .glassCard(scheme, cornerRadius: 16)
    }

    // MARK: - 栞间风格毛玻璃顶底栏 + 画面面板 + 目录抽屉

    private var sliceHintBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "rectangle.split.1x2")
                .font(.caption)
                .foregroundColor(.primary)

            Text(autoStitchSlices ? "检测到切片长图，已自动拼合碎片" : "检测到切片长图，建议切换连续滚动")
                .font(.caption)
                .foregroundColor(AppTheme.text(barScheme))
                .lineLimit(1)

            Button {
                pendingScrollTarget = currentPage > 1 ? currentPage : nil
                pageSpacing = .seamless
                readMode = .scroll
                resetScrollZoom()
                dismissedSliceHint = true
                saveDisplay()
                loadWindow(around: currentPage)
            } label: {
                Text("连续滚动")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(AppTheme.accentForeground(barScheme))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(AppTheme.accent(barScheme)))
            }
            .buttonStyle(GlassPressStyle())

            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    dismissedSliceHint = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.medium))
                    .foregroundColor(AppTheme.textDim(barScheme))
                    .padding(4)
            }
            .buttonStyle(GlassPressStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlassPill(barScheme, interactive: false)
        .padding(.horizontal, 16)
    }

    /// 单页 / 双页模式画布恒为纯黑，浅色主题下毛玻璃顶底栏与设置面板强制使用深色配色，避免黑底毛玻璃配深色字看不清
    private var barScheme: ColorScheme {
        readMode == .scroll ? scheme : .dark
    }

    private var topBar: some View {
        HStack(spacing: 2) {
            Button {
                flushProgressSave()
                dismiss()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(AppTheme.text(barScheme))
                    .frame(width: 54, height: 54)
                    .contentShape(Rectangle())
            }
            .buttonStyle(GlassPressStyle())
            .accessibilityLabel("返回")
            .accessibilityIdentifier("reader.back")

            VStack(alignment: .leading, spacing: 2) {
                Text(config.title)
                    .font(.subheadline.weight(.medium))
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
                        .frame(width: 54, height: 54)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 4)
        .liquidGlassPanel(barScheme, cornerRadius: 26)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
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
                            guard mode != readMode else { return }
                            pendingScrollTarget = mode == .scroll && currentPage > 1 ? currentPage : nil
                            readMode = mode
                            resetScrollZoom()
                            saveDisplay()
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
                                saveDisplay()
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    pillButton(autoStitchSlices ? "切片自动拼合：开" : "切片自动拼合：关", active: autoStitchSlices) {
                        autoStitchSlices.toggle()
                        spreadCache.removeAll()
                        store.updateSettings { $0.autoStitchSlices = autoStitchSlices }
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
                                saveDisplay()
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
                                saveDisplay()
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

            Toggle("为本书单独记住显示设置", isOn: Binding(
                get: { bookOnly },
                set: { enabled in
                    bookOnly = enabled
                    if enabled { saveDisplay() }
                    else { store.setDisplay(nil, for: config.albumId) }
                }
            ))
            .font(.subheadline)
            .tint(AppTheme.toggleTint(barScheme))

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
                                            Capsule().fill(
                                                active
                                                    ? AppTheme.accent(barScheme)
                                                    : AppTheme.text(barScheme).opacity(barScheme == .dark ? 0.12 : 0.08)
                                            )
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(GlassPressStyle())
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .liquidGlassPanel(barScheme, cornerRadius: 26)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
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
                    Capsule().fill(
                        active
                            ? AppTheme.accent(barScheme)
                            : AppTheme.text(barScheme).opacity(barScheme == .dark ? 0.12 : 0.08)
                    )
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(GlassPressStyle())
    }

    private var bottomBar: some View {
        VStack(spacing: 6) {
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
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(chapterIndex <= 0)

                Text("\(currentPage)")
                    .font(.caption.monospacedDigit().weight(.medium))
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
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(chapterIndex + 1 >= config.chapters.count)
            }

            Divider()

            // 第二行：⚙ 设置（画面适配）  |  ☰ 目录（快速切章）
            HStack(spacing: 0) {
                Button {
                    hideTask?.cancel()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showDisplayPanel.toggle()
                    }
                } label: {
                    Label("设置", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(showDisplayPanel ? .medium : .regular))
                        .foregroundColor(AppTheme.text(barScheme))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityIdentifier("reader.settings")

                Button {
                    hideTask?.cancel()
                    showDisplayPanel = false
                    showChapterSheet = true
                } label: {
                    Label("目录", systemImage: "list.bullet")
                        .font(.subheadline)
                        .foregroundColor(AppTheme.text(barScheme))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(GlassPressStyle())
                .accessibilityIdentifier("reader.chapters")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .liquidGlassPanel(barScheme, cornerRadius: 26)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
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
                                        .font(.subheadline.weight(idx == chapterIndex ? .medium : .regular))
                                        .foregroundColor(AppTheme.text(scheme))
                                    Spacer()
                                    if idx == chapterIndex {
                                        Text("当前")
                                            .font(.caption2.weight(.medium))
                                            .foregroundColor(AppTheme.accentForeground(scheme))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .glassChoice(scheme, selected: true)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("reader.chapter.\(idx)")
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear.glassCard(scheme).padding(.vertical, 2))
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
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear.glassCard(scheme).padding(.vertical, 2))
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
            .scrollContentBackground(.hidden)
            .background(AppTheme.ambientBackground(scheme))
            .navigationTitle(drawerTab == 0 ? "目录（共 \(config.chapters.count) 话）" : "本书书签")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Helpers & Loading

    private func saveDisplay() {
        if bookOnly {
            store.setDisplay(BookDisplay(mode: readMode, scale: scaleMode, spacing: pageSpacing, width: widthPercent),
                             for: config.albumId)
        } else {
            store.updateSettings {
                $0.readerMode = readMode
                $0.imageScaleMode = scaleMode
                $0.pageSpacing = pageSpacing
                $0.readerWidthPercent = widthPercent
            }
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-testReaderToolbar") { return }
        #endif
        guard showBars, !isLoadingChapter, chapterError == nil, !voiceOver,
              !showDisplayPanel, !showChapterSheet else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, !voiceOver, showBars, !showDisplayPanel, !showChapterSheet else { return }
            withAnimation(.easeOut(duration: 0.18)) { showBars = false }
        }
    }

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

    private var hasDetectedThinSlices: Bool {
        guard readMode != .scroll else { return false }
        var thinCount = 0
        for size in pagePixelSizes.values where size.width > 0 && (size.height / size.width) < 0.45 {
            thinCount += 1
            if thinCount >= 2 { return true }
        }
        if let curSize = pagePixelSizes[currentPage], curSize.width > 0, (curSize.height / curSize.width) < 0.45 {
            return true
        }
        return false
    }

    private func isAttachableSlice(_ pageNum: Int, after basePage: Int) -> Bool {
        guard autoStitchSlices,
              let baseSize = pagePixelSizes[basePage],
              let sliceSize = pagePixelSizes[pageNum],
              baseSize.width > 0, baseSize.height > 0,
              sliceSize.width > 0, sliceSize.height > 0 else { return false }
        let baseRatio = baseSize.height / baseSize.width
        let sliceRatio = sliceSize.height / sliceSize.width
        let maxW = max(baseSize.width, sliceSize.width)
        let widthDiff = abs(baseSize.width - sliceSize.width)
        return baseRatio >= 0.87 && sliceRatio < 0.45 && widthDiff <= max(20, maxW * 0.08)
    }

    private func stitchedPageRun(startingAt startPage: Int) -> [Int] {
        var run = [startPage]
        guard autoStitchSlices,
              let baseSize = pagePixelSizes[startPage],
              baseSize.width > 0 else { return run }
        var combinedRatio = baseSize.height / baseSize.width
        var next = startPage + 1
        while next <= totalPages, run.count < 3, isAttachableSlice(next, after: startPage) {
            guard let nextSize = pagePixelSizes[next], nextSize.width > 0 else { break }
            let nextRatio = nextSize.height / nextSize.width
            guard combinedRatio + nextRatio <= 2.6 else { break }
            run.append(next)
            combinedRatio += nextRatio
            next += 1
        }
        return run
    }

    private var displayGroups: [DisplayPageGroup] {
        let count = max(1, totalPages)
        guard autoStitchSlices, readMode != .scroll else {
            return (1...count).map { DisplayPageGroup(pages: [$0]) }
        }
        var result: [DisplayPageGroup] = []
        var p = 1
        while p <= count {
            let run = stitchedPageRun(startingAt: p)
            result.append(DisplayPageGroup(pages: run))
            p += run.count
        }
        return result
    }

    private func groupStartPage(for rawPage: Int, in groups: [DisplayPageGroup]) -> Int {
        groups.first(where: { $0.pages.contains(rawPage) })?.id ?? rawPage
    }

    private func groupIndex(for rawPage: Int, in groups: [DisplayPageGroup]) -> Int {
        groups.firstIndex(where: { $0.pages.contains(rawPage) }) ?? 0
    }

    private func stitchKey(for pages: [Int]) -> String {
        "\(chapterGen)-\(pages.map(String.init).joined(separator: "+"))"
    }

    private func storeStitchedImage(_ img: UIImage, forKey key: String) {
        if stitchedCache.count > 14 {
            stitchedCache.removeAll()
        }
        stitchedCache[key] = img
    }

    private func advanceDoubleGroup(from idx: Int, delta: Int, groups: [DisplayPageGroup]) {
        if delta > 0 {
            let nextIdx = idx + delta
            if nextIdx < groups.count {
                let nextPage = groups[nextIdx].id
                currentPage = nextPage
                loadWindow(around: nextPage)
            } else if chapterIndex + 1 < config.chapters.count {
                Task { await openChapter(chapterIndex + 1, targetPage: 1) }
            }
        } else {
            if idx > 0 {
                let targetIdx = max(0, idx + delta)
                let nextPage = groups[targetIdx].id
                currentPage = nextPage
                loadWindow(around: nextPage)
            } else if chapterIndex > 0 {
                Task { await openChapter(chapterIndex - 1, targetPage: Int.max) }
            }
        }
    }

    private func openChapter(_ index: Int, targetPage: Int) async {
        guard index >= 0 && index < config.chapters.count else { return }
        if totalPages > 0 {
            flushProgressSave()
        }
        visiblePages.removeAll()
        zoomedPages.removeAll()
        chapterGen += 1
        let gen = chapterGen
        pageTasks.values.forEach { $0.cancel() }
        pageTasks.removeAll()
        chapterIndex = index
        currentPage = targetPage == Int.max ? 1 : max(1, targetPage)
        totalPages = 0
        photoDetail = nil
        localFiles = []
        loadedImages.removeAll()
        pagePixelSizes.removeAll()
        failedPages.removeAll()
        spreadCache.removeAll()
        stitchedCache.removeAll()
        dismissedSliceHint = false
        doublePageZoomed = false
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
            let limited = await store.api.lowDataConnection()
            guard gen == chapterGen, !Task.isCancelled else { return }
            lowData = limited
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
        let ordered = ReadingPolicy.window(center: center, total: totalPages, preload: store.settings.preloadPages,
                                           double: readMode == .double, limited: localFiles.isEmpty && lowData)
        let visible = readMode == .scroll ? visiblePages : Set<Int>()
        let keep = Set(ordered).union(visible)
        for key in pageTasks.keys.filter({ !keep.contains($0) }) {
            pageTasks.removeValue(forKey: key)?.cancel()
        }
        for key in loadedImages.keys.filter({ !keep.contains($0) }) {
            loadedImages.removeValue(forKey: key)
        }
        let priorityPages = visible.union([center])
        if let photo = photoDetail {
            for page in priorityPages where pageTasks[page] != nil && photo.imageNames.indices.contains(page - 1) {
                Task { await store.api.prioritizePage(photoId: photo.id, imageName: photo.imageNames[page - 1]) }
            }
        }
        loadPage(center)
        for page in visible where page != center {
            loadPage(page)
        }
        for page in ordered where !priorityPages.contains(page) {
            loadPage(page)
        }
    }

    private func isPageVisible(_ page: Int) -> Bool {
        page == currentPage || (readMode == .scroll && visiblePages.contains(page)) ||
            (readMode == .double && page == currentPage + 1)
    }

    private func loadPage(_ pageNum: Int, force: Bool = false, forceRefresh: Bool = false) {
        guard pageNum >= 1 && pageNum <= totalPages else { return }
        if !force && (loadedImages[pageNum] != nil || pageTasks[pageNum] != nil || failedPages.contains(pageNum)) {
            return
        }
        if force {
            pageTasks[pageNum]?.cancel()
            pageTasks.removeValue(forKey: pageNum)
        }
        let gen = chapterGen

        if !localFiles.isEmpty {
            let url = localFiles[pageNum - 1]
            let chapterId = config.chapters[chapterIndex].id
            pageTasks[pageNum] = Task {
                if forceRefresh {
                    _ = await store.repairPage(albumId: config.albumId, chapterId: chapterId, index: pageNum - 1)
                    guard gen == chapterGen && !Task.isCancelled else { return }
                }
                let decoder = isPageVisible(pageNum) ? ImageDecoder.visiblePage : ImageDecoder.prefetch
                let img = await decoder.decode {
                    guard let data = try? Data(contentsOf: url), !Task.isCancelled else { return nil }
                    return ImageSizingHelper.decode(data, maxPixelDimension: 4096)
                }
                guard gen == chapterGen && !Task.isCancelled else { return }
                pageTasks.removeValue(forKey: pageNum)
                if let img {
                    if img.size.width > 0, pagePixelSizes[pageNum] != img.size {
                        pagePixelSizes[pageNum] = img.size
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
            return
        }
        let imgName = photo.imageNames[pageNum - 1]
        let pid = photo.id
        let sid = photo.scrambleId

        pageTasks[pageNum] = Task {
            do {
                if !isPageVisible(pageNum) { try await Task.sleep(nanoseconds: 75_000_000) }
                let ui = try await store.api.fetchPageImage(
                    photoId: pid,
                    imageName: imgName,
                    scrambleId: sid,
                    visible: isPageVisible(pageNum),
                    forceRefresh: forceRefresh
                )
                guard gen == chapterGen && !Task.isCancelled else { return }
                pageTasks.removeValue(forKey: pageNum)
                if ui.size.width > 0, pagePixelSizes[pageNum] != ui.size {
                    pagePixelSizes[pageNum] = ui.size
                }
                loadedImages[pageNum] = ui
                failedPages.remove(pageNum)
            } catch {
                guard gen == chapterGen && !Task.isCancelled else { return }
                pageTasks.removeValue(forKey: pageNum)
                failedPages.insert(pageNum)
            }
        }
    }

    private func scheduleProgressSave() {
        pendingProgressSave?.cancel()
        pendingProgressSave = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled else { return }
            saveCurrentProgress()
        }
    }

    private func flushProgressSave() {
        pendingProgressSave?.cancel()
        pendingProgressSave = nil
        saveCurrentProgress()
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
