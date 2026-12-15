import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let onTagSearch: (String) -> Void
    @Binding var hideDock: Bool

    @State private var navPath: [String] = []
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
                    // 栞间风格顶部大标题 + 右上角毛玻璃「车号直达」胶囊
                    HStack(alignment: .center) {
                        Text("发现")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundColor(AppTheme.text(scheme))
                        Spacer()
                        Button {
                            directCodeInput = ""
                            showingDirectJump = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "number")
                                    .font(.system(size: 12, weight: .bold))
                                Text("车号直达")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .foregroundColor(AppTheme.text(scheme))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .liquidGlassPill(scheme)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                    // 栞间式轻盈白底胶囊分段（周榜 / 月榜 / 日榜）
                    HStack(spacing: 4) {
                        ForEach(RankingKind.allCases) { item in
                            let active = (kind == item)
                            Button {
                                if kind != item {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        kind = item
                                    }
                                    Task { await load(reset: true) }
                                }
                            } label: {
                                Text(item.title)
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
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(AppTheme.card(scheme))
                    )
                    .padding(.horizontal, 18)
                    .padding(.bottom, 10)

                    if fallbackNotice {
                        Text("今日榜单凌晨重置暂无数据，已自动显示本周热门")
                            .font(.caption)
                            .foregroundColor(AppTheme.textDim(scheme))
                            .padding(.bottom, 6)
                    }

                    if let errorMessage, items.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.system(size: 38))
                                .foregroundColor(AppTheme.textDim(scheme))
                            Text("榜单加载失败")
                                .font(.headline)
                                .foregroundColor(AppTheme.text(scheme))
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundColor(AppTheme.textDim(scheme))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                            Button {
                                Task { await load(reset: true) }
                            } label: {
                                Text("重试")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(AppTheme.accentForeground(scheme))
                                    .padding(.horizontal, 26)
                                    .padding(.vertical, 10)
                                    .background(Capsule().fill(AppTheme.accent(scheme)))
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if isLoading && items.isEmpty {
                        ProgressView("正在加载\(kind.title)…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 18) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { idx, album in
                                    NavigationLink(value: album.id) {
                                        AlbumCardView(
                                            albumId: album.id,
                                            title: album.title,
                                            subtitle: album.author.isEmpty ? "JM\(album.id)" : album.author,
                                            badge: String(format: "%02d", idx + 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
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
                                                .font(.caption.weight(.semibold))
                                                .foregroundColor(AppTheme.text(scheme))
                                                .padding(.horizontal, 20)
                                                .padding(.vertical, 9)
                                                .liquidGlassPill(scheme)
                                        }
                                        .buttonStyle(.plain)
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
                        .refreshable {
                            await load(reset: true)
                        }
                    }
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
            .navigationDestination(for: String.self) { aid in
                AlbumDetailView(albumId: aid, onTagSearch: onTagSearch)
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
                if items.isEmpty {
                    await load(reset: true)
                }
            }
        }
    }

    private func jumpByCode(_ raw: String) {
        let digits = raw.filter(\.isNumber)
        guard digits.count >= 4 else {
            directJumpError = "请输入有效的数字车号（如 422866）。"
            return
        }
        navPath.append(digits)
    }

    private func load(reset: Bool) async {
        if isLoading && !reset { return }
        isLoading = true
        errorMessage = nil
        let targetPage = reset ? 1 : (page + 1)
        let reqKind = kind
        do {
            let resp = try await store.api.ranking(kind: reqKind, category: .all, page: targetPage)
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
        } catch {
            if reqKind == kind {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }
}
