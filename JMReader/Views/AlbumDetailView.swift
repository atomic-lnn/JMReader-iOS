import SwiftUI
import UIKit

struct AlbumDetailView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    let albumId: String
    let onTagSearch: (SearchRequest) -> Void

    @State private var detail: AlbumDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var chapterFilter = ""
    @State private var descendingOrder = false
    @State private var selectingChapters = false
    @State private var selectedChapterIds: Set<String> = []
    @State private var readerLaunch: ReaderLaunchConfig?
    @State private var noticeText: String?
    @State private var isLiking = false
    @State private var hasLiked = false
    @State private var isTogglingCloudFav = false
    @State private var showingLoginSheet = false

    var body: some View {
        ZStack {
            AppTheme.ambientBackground(scheme)

            if isLoading && detail == nil {
                ProgressView("加载详情…")
            } else if let errorMessage, detail == nil {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 38))
                        .foregroundColor(AppTheme.textDim(scheme))
                    Text("加载失败").font(.headline)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundColor(AppTheme.textDim(scheme))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    HStack(spacing: 10) {
                        Button {
                            Task { await load(forceRefresh: true) }
                        } label: {
                            Text("重试")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(AppTheme.accentForeground(scheme))
                                .padding(.horizontal, 24)
                                .padding(.vertical, 10)
                                .background(Capsule().fill(AppTheme.accent(scheme)))
                        }
                        .buttonStyle(.plain)

                        if !store.isLoggedIn {
                            Button {
                                showingLoginSheet = true
                            } label: {
                                Text("登录账号")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 10)
                                    .glassPill(scheme)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if let detail {
                detailScrollView(detail)
            }

            // 顶部悬浮毛玻璃导航栏（参考栞间详情页：左圆角返回 + 中间标题 + 右侧操作圆钮 + 边缘模糊）
            VStack(spacing: 0) {
                ZStack {
                    ScrollEdgeFade(edge: .top, height: 74)
                        .ignoresSafeArea(edges: .top)

                    HStack {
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

                        Text("作品详情")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(AppTheme.text(scheme))

                        Spacer()

                        if let detail {
                            let isFav = store.isFavorite(detail.id)
                            Menu {
                                Button {
                                    let on = store.toggleFavorite(
                                        id: detail.id,
                                        title: detail.title,
                                        authors: detail.authors
                                    )
                                    showNotice(on ? "已加入书架" : "已移出书架")
                                } label: {
                                    Label(isFav ? "移出书架" : "加入书架", systemImage: isFav ? "star.slash" : "star")
                                }

                                ForEach(detail.authors, id: \.self) { author in
                                    let authorFav = store.isFavoriteAuthor(author)
                                    Button {
                                        onTagSearch(SearchRequest(keyword: author, scope: .author))
                                    } label: {
                                        Label("搜索同作者：\(author)", systemImage: "person.text.rectangle")
                                    }
                                    Button {
                                        let on = store.toggleFavoriteAuthor(author, sampleAlbumId: detail.id)
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        showNotice(on ? "已收藏作者「\(author)」" : "已取消收藏作者「\(author)」")
                                    } label: {
                                        Label(
                                            authorFav ? "取消收藏作者：\(author)" : "收藏作者：\(author)",
                                            systemImage: authorFav ? "star.slash" : "star"
                                        )
                                    }
                                }

                                Button {
                                    store.startDownload(album: detail)
                                    showNotice("已加入离线下载队列")
                                } label: {
                                    Label("下载整本离线", systemImage: "arrow.down.circle")
                                }

                                if detail.chapters.count > 1 {
                                    Button {
                                        selectingChapters.toggle()
                                        if !selectingChapters { selectedChapterIds.removeAll() }
                                    } label: {
                                        Label(selectingChapters ? "完成选章" : "选章下载", systemImage: "checklist")
                                    }
                                }

                                Button {
                                    copyAlbumId(detail.id)
                                } label: {
                                    Label("复制车号 JM\(detail.id)", systemImage: "doc.on.doc")
                                }

                                if store.isLoggedIn {
                                    let isCloudFav = store.cloudFavoriteIds.contains(detail.id)
                                    Button {
                                        Task { await toggleCloudFav(detail.id) }
                                    } label: {
                                        Label(
                                            isCloudFav ? "移出云端收藏" : "同步到云端收藏",
                                            systemImage: isCloudFav ? "icloud.slash" : "icloud.and.arrow.up"
                                        )
                                    }

                                    let customFolders = store.cloudFolders.filter { $0.id != "0" }
                                    if !customFolders.isEmpty {
                                        Menu("移入云端收藏夹") {
                                            ForEach(customFolders) { folder in
                                                Button(folder.name) {
                                                    Task { await moveToCloudFolder(albumId: detail.id, folder: folder) }
                                                }
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .frame(width: 40, height: 40)
                                    .liquidGlassCircle(scheme)
                            }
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
        .swipeBack {
            dismiss()
        }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $readerLaunch) { cfg in
            ReaderView(config: cfg)
                .environmentObject(store)
        }
        .sheet(isPresented: $showingLoginSheet) {
            LoginSheetView()
                .environmentObject(store)
        }
        .onChange(of: store.isLoggedIn) { loggedIn in
            if loggedIn && detail == nil {
                Task { await load(forceRefresh: true) }
            }
        }
        .task(id: albumId) {
            await load()
        }
    }

    @ViewBuilder
    private func detailScrollView(_ detail: AlbumDetail) -> some View {
        let progress = store.progress(for: detail.id)
        let isFav = store.isFavorite(detail.id)
        let baseChapters = descendingOrder ? Array(detail.chapters.reversed()) : detail.chapters
        let filteredChapters = baseChapters.filter { ch in
            let needle = chapterFilter.trimmingCharacters(in: .whitespacesAndNewlines)
            if needle.isEmpty { return true }
            return ChineseTextHelper.matches(ch.title, query: needle) || "\(ch.index)".contains(needle)
        }

        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        // 头部图书信息
                        HStack(alignment: .top, spacing: 16) {
                            CoverImageView(albumId: detail.id)
                                .frame(width: 118, height: 158)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(AppTheme.stroke(scheme), lineWidth: 0.6)
                                )
                                .shadow(color: Color.black.opacity(scheme == .dark ? 0.45 : 0.14), radius: 12, y: 6)

                            VStack(alignment: .leading, spacing: 7) {
                                Text(detail.title)
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .fixedSize(horizontal: false, vertical: true)

                                if !detail.authors.isEmpty {
                                    Text(detail.authors.joined(separator: " / "))
                                        .font(.subheadline)
                                        .foregroundColor(AppTheme.textDim(scheme))
                                        .lineLimit(2)
                                }

                                HStack(spacing: 6) {
                                    Button {
                                        copyAlbumId(detail.id)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text("JM\(detail.id)")
                                                .font(.caption.monospacedDigit().weight(.medium))
                                            Image(systemName: "doc.on.doc")
                                                .font(.system(size: 10.5))
                                        }
                                        .foregroundColor(AppTheme.text(scheme))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(Capsule().fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)))
                                    }
                                    .buttonStyle(.plain)

                                    Text("· \(detail.chapters.count) 话" +
                                         (detail.pageCount > 0 ? " · \(detail.pageCount) 页" : ""))
                                        .font(.caption)
                                        .foregroundColor(AppTheme.textDim(scheme))
                                }

                                Spacer(minLength: 4)

                                HStack(spacing: 8) {
                                    Button {
                                        let on = store.toggleFavorite(
                                            id: detail.id,
                                            title: detail.title,
                                            authors: detail.authors
                                        )
                                        showNotice(on ? "已加入书架" : "已移出书架")
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: isFav ? "star.fill" : "star")
                                                .foregroundColor(isFav ? AppTheme.starAccent(scheme) : AppTheme.text(scheme))
                                            Text(isFav ? "已在书架" : "加入书架")
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(AppTheme.text(scheme))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .glassPill(scheme)
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        store.startDownload(album: detail)
                                        showNotice("已加入离线下载队列")
                                    } label: {
                                        Image(systemName: "arrow.down.circle")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(AppTheme.text(scheme))
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 7)
                                            .glassPill(scheme)
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        if store.isLoggedIn {
                                            Task { await likeCurrentAlbum(detail.id) }
                                        } else {
                                            showingLoginSheet = true
                                        }
                                    } label: {
                                        Image(systemName: hasLiked ? "heart.fill" : "heart")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(hasLiked ? .pink : AppTheme.text(scheme))
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 7)
                                            .glassPill(scheme)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isLiking)

                                    if store.isLoggedIn {
                                        let isCloudFav = store.cloudFavoriteIds.contains(detail.id)
                                        Button {
                                            Task { await toggleCloudFav(detail.id) }
                                        } label: {
                                            Image(systemName: isCloudFav ? "icloud.fill" : "icloud")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundColor(isCloudFav ? AppTheme.starAccent(scheme) : AppTheme.text(scheme))
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 7)
                                                .glassPill(scheme)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(isTogglingCloudFav)
                                    }
                                }
                            }
                        }
                        .padding(.top, 56)

                        if let noticeText {
                            Text(noticeText)
                                .font(.caption.weight(.medium))
                                .foregroundColor(AppTheme.textDim(scheme))
                                .frame(maxWidth: .infinity, alignment: .center)
                        }

                        // 作者与标签胶囊
                        if !detail.authors.isEmpty || !detail.tags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(detail.authors, id: \.self) { author in
                                        let authorFav = store.isFavoriteAuthor(author)
                                        HStack(spacing: 0) {
                                            Button {
                                                onTagSearch(SearchRequest(keyword: author, scope: .author))
                                            } label: {
                                                Text("@\(author)")
                                                    .font(.caption.weight(.semibold))
                                                    .padding(.leading, 11)
                                                    .padding(.trailing, 5)
                                                    .padding(.vertical, 6)
                                            }
                                            .buttonStyle(.plain)

                                            Button {
                                                let on = store.toggleFavoriteAuthor(author, sampleAlbumId: detail.id)
                                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                showNotice(on ? "已收藏作者「\(author)」" : "已取消收藏作者「\(author)」")
                                            } label: {
                                                Image(systemName: authorFav ? "star.fill" : "star")
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundColor(
                                                        authorFav
                                                            ? AppTheme.starAccent(scheme)
                                                            : AppTheme.accentForeground(scheme).opacity(0.85)
                                                    )
                                                    .padding(.leading, 4)
                                                    .padding(.trailing, 10)
                                                    .padding(.vertical, 6)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(authorFav ? "取消收藏作者 \(author)" : "收藏作者 \(author)")
                                        }
                                        .foregroundColor(AppTheme.accentForeground(scheme))
                                        .background(Capsule().fill(AppTheme.accent(scheme)))
                                        .contentShape(Capsule())
                                    }
                                    ForEach(detail.tags, id: \.self) { tag in
                                        Button("#\(tag)") {
                                            onTagSearch(SearchRequest(keyword: tag, scope: .tag))
                                        }
                                        .font(.caption)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .foregroundColor(AppTheme.text(scheme))
                                        .glassPill(scheme)
                                        .contentShape(Capsule())
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        // 简介
                        if !detail.description.isEmpty {
                            Text(detail.description)
                                .font(.footnote)
                                .foregroundColor(AppTheme.textDim(scheme))
                                .lineSpacing(4)
                        }

                        // 栞间风格「目录」区：左标题+总数，右 ⇅ 升序 / ⌖ 定位
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .center, spacing: 12) {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text("目录")
                                        .font(.system(size: 20, weight: .medium))
                                        .foregroundColor(AppTheme.text(scheme))
                                    Text("共 \(detail.chapters.count) 条")
                                        .font(.caption)
                                        .foregroundColor(AppTheme.textDim(scheme))
                                }

                                Spacer()

                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        descendingOrder.toggle()
                                    }
                                } label: {
                                    Label(descendingOrder ? "倒序" : "升序", systemImage: "arrow.up.arrow.down")
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(AppTheme.text(scheme))
                                }
                                .buttonStyle(.plain)

                                if let progress {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            proxy.scrollTo("ch-\(progress.chapterIndex)", anchor: .center)
                                        }
                                    } label: {
                                        Label("定位", systemImage: "scope")
                                            .font(.caption.weight(.medium))
                                            .foregroundColor(AppTheme.text(scheme))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            if detail.chapters.count > 8 {
                                TextField("过滤章节号或名称（简繁互通）…", text: $chapterFilter)
                                    .font(.subheadline)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                                    )
                            }

                            if selectingChapters {
                                HStack(spacing: 8) {
                                    Button("全选") {
                                        selectedChapterIds = Set(filteredChapters.map(\.id))
                                    }
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .glassPill(scheme)
                                    .foregroundColor(AppTheme.text(scheme))

                                    Button("清空") {
                                        selectedChapterIds.removeAll()
                                    }
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .glassPill(scheme)
                                    .foregroundColor(AppTheme.text(scheme))

                                    Spacer()

                                    Button {
                                        store.startDownload(album: detail, selectedChapterIds: selectedChapterIds)
                                        showNotice("已开始下载选定的 \(selectedChapterIds.count) 话")
                                        selectingChapters = false
                                        selectedChapterIds.removeAll()
                                    } label: {
                                        Text("下载所选 (\(selectedChapterIds.count))")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(AppTheme.accentForeground(scheme))
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(Capsule().fill(AppTheme.accent(scheme)))
                                            .opacity(selectedChapterIds.isEmpty ? 0.35 : 1)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(selectedChapterIds.isEmpty)
                                }
                            }

                            // 栞间式整洁白卡目录列表
                            VStack(spacing: 0) {
                                ForEach(Array(filteredChapters.enumerated()), id: \.element.id) { rowOffset, ch in
                                    let isCurrent = progress?.chapterIndex == ch.index
                                    let isRead = (progress?.chapterIndex ?? 0) > ch.index
                                    let checked = selectedChapterIds.contains(ch.id)

                                    Button {
                                        if selectingChapters {
                                            if checked {
                                                selectedChapterIds.remove(ch.id)
                                            } else {
                                                selectedChapterIds.insert(ch.id)
                                            }
                                        } else {
                                            let startPage = isCurrent ? max(1, progress?.page ?? 1) : 1
                                            let arrIdx = detail.chapters.firstIndex(where: { $0.id == ch.id }) ?? 0
                                            readerLaunch = .online(detail, chapterIndex: arrIdx, page: startPage)
                                        }
                                    } label: {
                                        HStack(spacing: 12) {
                                            if selectingChapters {
                                                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                    .foregroundColor(checked ? AppTheme.accent(scheme) : AppTheme.textDim(scheme))
                                            }
                                            Text("\(ch.index)")
                                                .font(.caption.monospacedDigit())
                                                .foregroundColor(AppTheme.textDim(scheme))
                                                .frame(width: 26, alignment: .leading)
                                            Text(ch.title)
                                                .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                                .foregroundColor(isRead ? AppTheme.textDim(scheme) : AppTheme.text(scheme))
                                                .lineLimit(1)
                                            Spacer()
                                            if isCurrent, let p = progress {
                                                Text("在读 \(p.page)/\(max(1, p.count))")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundColor(AppTheme.text(scheme))
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 4)
                                                    .background(Capsule().fill(AppTheme.surface(scheme).opacity(scheme == .dark ? 0.92 : 0.94)))
                                            } else if isRead {
                                                Image(systemName: "checkmark")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundColor(AppTheme.textDim(scheme))
                                            } else {
                                                Image(systemName: "chevron.right")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundColor(AppTheme.textDim(scheme).opacity(0.6))
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 13)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(isCurrent ? AppTheme.surface(scheme).opacity(scheme == .dark ? 0.92 : 0.94) : Color.clear)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .id("ch-\(ch.index)")

                                    if rowOffset < filteredChapters.count - 1 && !isCurrent {
                                        Divider()
                                            .padding(.leading, 52)
                                    }
                                }
                            }
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(AppTheme.surface(scheme).opacity(scheme == .dark ? 0.92 : 0.94))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(AppTheme.stroke(scheme), lineWidth: 0.5)
                            )
                            .shadow(color: Color.black.opacity(scheme == .dark ? 0.30 : 0.05), radius: 4, y: 2)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 108)
                }

                // 栞间标志性底部悬浮毛玻璃「继续阅读」胶囊条
                ZStack(alignment: .bottom) {
                    ScrollEdgeFade(edge: .bottom, height: 96)
                        .ignoresSafeArea(edges: .bottom)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2.5) {
                            if let progress {
                                let chTitle = detail.chapters.first { $0.index == progress.chapterIndex }?.title ?? "第 \(progress.chapterIndex) 话"
                                Text(chTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .lineLimit(1)
                                Text("上次读到 \(progress.page) / \(max(1, progress.count)) 页")
                                    .font(.caption)
                                    .foregroundColor(AppTheme.textDim(scheme))
                            } else {
                                Text(detail.chapters.first?.title ?? "第 1 话")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(AppTheme.text(scheme))
                                    .lineLimit(1)
                                Text("共 \(detail.chapters.count) 话 · 点击开始阅读")
                                    .font(.caption)
                                    .foregroundColor(AppTheme.textDim(scheme))
                            }
                        }
                        Spacer(minLength: 8)
                        Button {
                            if let progress {
                                let idx = detail.chapters.firstIndex(where: { $0.id == progress.chapterId })
                                    ?? max(0, min(progress.chapterIndex - 1, detail.chapters.count - 1))
                                readerLaunch = .online(detail, chapterIndex: idx, page: max(1, progress.page))
                            } else {
                                readerLaunch = .online(detail, chapterIndex: 0, page: 1)
                            }
                        } label: {
                            Text(progress != nil ? "继续阅读" : "开始阅读")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(AppTheme.accentForeground(scheme))
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                                .background(Capsule().fill(AppTheme.accent(scheme)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 8)
                    .padding(.vertical, 8)
                    .liquidGlassPill(scheme)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    private func load(forceRefresh: Bool = false) async {
        if !forceRefresh, detail?.id == albumId {
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            detail = try await store.api.album(id: albumId, forceRefresh: forceRefresh)
        } catch is CancellationError {
            return
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func copyAlbumId(_ id: String) {
        UIPasteboard.general.string = id
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showNotice("已复制车号 \(id)")
    }

    private func likeCurrentAlbum(_ id: String) async {
        guard !isLiking else { return }
        isLiking = true
        defer { isLiking = false }
        do {
            let msg = try await store.api.likeAlbum(id: id)
            hasLiked = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showNotice(msg)
        } catch {
            showNotice("点赞失败：\(error.localizedDescription)")
        }
    }

    private func toggleCloudFav(_ id: String) async {
        guard !isTogglingCloudFav else { return }
        isTogglingCloudFav = true
        defer { isTogglingCloudFav = false }
        do {
            let res = try await store.toggleCloudFavorite(albumId: id)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showNotice(res.message)
        } catch {
            showNotice("云端收藏失败：\(error.localizedDescription)")
        }
    }

    private func moveToCloudFolder(albumId: String, folder: JMFavoriteFolder) async {
        do {
            if !store.cloudFavoriteIds.contains(albumId) {
                _ = try? await store.toggleCloudFavorite(albumId: albumId)
            }
            let msg = try await store.api.moveFavoriteAlbum(albumId: albumId, folderId: folder.id)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showNotice(msg)
        } catch {
            showNotice("移入「\(folder.name)」失败：\(error.localizedDescription)")
        }
    }

    private func showNotice(_ text: String) {
        noticeText = text
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if noticeText == text {
                noticeText = nil
            }
        }
    }
}
