import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme

    @State private var apiDomainsText = ""
    @State private var imageDomainsText = ""
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var backupDoc = BackupDocument()
    @State private var alertMessage: String?
    @State private var showingDomainProbe = false
    @State private var showingLoginSheet = false
    @State private var showingLogoutConfirm = false
    @State private var isCheckingIn = false
    @State private var isRefreshingDomains = false
    @State private var isCheckingUpdate = false

    private var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.ambientBackground(scheme)

                Form {
                Section("禁漫官方账号") {
                    if let user = store.userProfile {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(AppTheme.accent(scheme))
                                    .frame(width: 44, height: 44)
                                    .overlay(
                                        Text(String(user.displayName.prefix(1)).uppercased())
                                            .font(.headline.weight(.bold))
                                            .foregroundColor(AppTheme.accentForeground(scheme))
                                    )

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(user.displayName)
                                            .font(.headline)
                                            .foregroundColor(AppTheme.text(scheme))
                                        if user.level > 0 {
                                            Text("Lv.\(user.level)")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundColor(AppTheme.accentForeground(scheme))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(AppTheme.accent(scheme)))
                                        }
                                    }
                                    Text(accountSubtitle(user))
                                        .font(.caption)
                                        .foregroundColor(AppTheme.textDim(scheme))
                                }
                                Spacer()
                            }

                            if !user.isAVSOnly && (user.coin > 0 || user.albumFavoritesMax > 0) {
                                HStack(spacing: 14) {
                                    Text("J币 \(user.coin)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundColor(AppTheme.textDim(scheme))
                                    if user.albumFavoritesMax > 0 {
                                        Text("云端收藏 \(user.albumFavorites)/\(user.albumFavoritesMax)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundColor(AppTheme.textDim(scheme))
                                    }
                                    if !user.levelName.isEmpty {
                                        Text(user.levelName)
                                            .font(.caption)
                                            .foregroundColor(AppTheme.textDim(scheme))
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)

                        if !user.isAVSOnly && !user.uid.isEmpty {
                            Button {
                                Task { await performDailyCheckin() }
                            } label: {
                                HStack {
                                    Label("每日签到领 J 币", systemImage: "calendar.badge.checkmark")
                                    Spacer()
                                    if isCheckingIn {
                                        ProgressView().scaleEffect(0.8)
                                    }
                                }
                            }
                            .disabled(isCheckingIn)
                        }

                        Button(role: .destructive) {
                            showingLogoutConfirm = true
                        } label: {
                            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } else {
                        Button {
                            showingLoginSheet = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.crop.circle.badge.plus")
                                    .font(.title2)
                                    .foregroundColor(AppTheme.text(scheme))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("登录禁漫官方账号")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(AppTheme.text(scheme))
                                    Text("解锁仅登录可见本子、云端收藏夹、点赞与每日签到")
                                        .font(.caption)
                                        .foregroundColor(AppTheme.textDim(scheme))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundColor(AppTheme.textDim(scheme))
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section("外观与阅读") {
                    Picker("配色主题", selection: Binding(
                        get: { store.settings.theme },
                        set: { val in store.updateSettings { $0.theme = val } }
                    )) {
                        ForEach(ThemePreference.allCases) { t in
                            Text(t.title).tag(t)
                        }
                    }

                    Picker("默认阅读模式", selection: Binding(
                        get: { store.settings.readerMode },
                        set: { val in store.updateSettings { $0.readerMode = val } }
                    )) {
                        ForEach(ReaderMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }

                    Picker("图片大小适配", selection: Binding(
                        get: { store.settings.imageScaleMode },
                        set: { val in store.updateSettings { $0.imageScaleMode = val } }
                    )) {
                        ForEach(ImageScaleMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Picker("连续滚动页间距", selection: Binding(
                        get: { store.settings.pageSpacing },
                        set: { val in store.updateSettings { $0.pageSpacing = val } }
                    )) {
                        ForEach(PageSpacingMode.allCases) { sp in
                            Text(sp.title).tag(sp)
                        }
                    }

                    Stepper(
                        "画面宽度占比：\(store.settings.readerWidthPercent)%",
                        value: Binding(
                            get: { store.settings.readerWidthPercent },
                            set: { val in store.updateSettings { $0.readerWidthPercent = val } }
                        ),
                        in: 60...100,
                        step: 5
                    )

                    Stepper(
                        "预取页数：\(store.settings.preloadPages) 页",
                        value: Binding(
                            get: { store.settings.preloadPages },
                            set: { val in store.updateSettings { $0.preloadPages = val } }
                        ),
                        in: 1...8
                    )

                    Toggle("自动记录阅读进度", isOn: Binding(
                        get: { store.settings.recordHistory },
                        set: { val in store.updateSettings { $0.recordHistory = val } }
                    ))

                    Toggle("阅读时屏幕常亮", isOn: Binding(
                        get: { store.settings.keepScreenAwake },
                        set: { val in store.updateSettings { $0.keepScreenAwake = val } }
                    ))

                    Toggle("深色模式压暗图片", isOn: Binding(
                        get: { store.settings.dimImagesInDarkMode },
                        set: { val in store.updateSettings { $0.dimImagesInDarkMode = val } }
                    ))
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section("隐私与便捷") {
                    Toggle("Face ID / 设备密码应用锁", isOn: Binding(
                        get: { store.settings.enableAppLock },
                        set: { val in store.updateSettings { $0.enableAppLock = val } }
                    ))

                    Toggle("剪贴板车号自动识别", isOn: Binding(
                        get: { store.settings.clipboardCodeDetect },
                        set: { val in store.updateSettings { $0.clipboardCodeDetect = val } }
                    ))
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section {
                    Toggle("启动时自动刷新域名", isOn: Binding(
                        get: { store.settings.autoRefreshDomains },
                        set: { val in store.updateSettings { $0.autoRefreshDomains = val } }
                    ))

                    Button {
                        guard !isRefreshingDomains else { return }
                        isRefreshingDomains = true
                        Task {
                            let list = await store.refreshDynamicDomainsIfNeeded(force: true)
                            isRefreshingDomains = false
                            if let list, !list.isEmpty {
                                alertMessage = "已更新 \(list.count) 条最新 API 域名。"
                            } else {
                                alertMessage = "动态域名刷新失败，将继续使用内置备用域名。"
                            }
                        }
                    } label: {
                        HStack {
                            Text("刷新动态域名列表")
                            Spacer()
                            if isRefreshingDomains {
                                ProgressView()
                            } else if let date = store.lastDomainRefreshDate {
                                Text(date, style: .relative)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    Button("节点与图床测速优选…") {
                        showingDomainProbe = true
                    }

                    TextField("自定义 API 域名（逗号分隔，留空用内置）", text: $apiDomainsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField("自定义图片域名（逗号分隔，留空用内置）", text: $imageDomainsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("应用域名设置") {
                        store.updateSettings {
                            $0.apiDomains = apiDomainsText.trimmingCharacters(in: .whitespacesAndNewlines)
                            $0.imageDomains = imageDomainsText.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        alertMessage = "域名设置已保存，下次请求立即生效。"
                    }
                } header: {
                    Text("网络与域名")
                } footer: {
                    Text("默认内置多组可用域名并支持云端加密列表热更新与测速优选，留空即可。")
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section("存储与数据") {
                    HStack {
                        Text("图片缓存")
                        Spacer()
                        Text("\(formatBytes(store.cacheSizeBytes)) · \(store.cacheFileCount) 文件")
                            .foregroundColor(.secondary)
                    }

                    Picker("图片缓存上限", selection: Binding(
                        get: { store.settings.cacheLimitMB },
                        set: { val in
                            store.updateSettings { $0.cacheLimitMB = val }
                            Task { await store.trimCacheIfNeeded() }
                        }
                    )) {
                        Text("256 MB").tag(256)
                        Text("512 MB").tag(512)
                        Text("1 GB").tag(1024)
                        Text("2 GB").tag(2048)
                        Text("不限").tag(0)
                    }

                    Button("清空图片缓存", role: .destructive) {
                        Task {
                            CoverMemoryCache.shared.clear()
                            PageMemoryCache.shared.clear()
                            await store.clearCache()
                            alertMessage = "图片缓存已清空（不影响离线下载的漫画）。"
                        }
                    }

                    Button("清空阅读历史", role: .destructive) {
                        store.clearHistory()
                        alertMessage = "阅读历史已清空。"
                    }
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section {
                    Button("导出备份（JSON）…") {
                        do {
                            backupDoc = BackupDocument(data: try store.exportBackupData())
                            showingExporter = true
                        } catch {
                            alertMessage = "导出失败：\(error.localizedDescription)"
                        }
                    }

                    Button("导入备份（兼容 Windows 桌面版）…") {
                        showingImporter = true
                    }
                } header: {
                    Text("备份与跨端同步")
                } footer: {
                    Text("与电脑版、Android 版 JMReader 备份格式互通，可互相导入作品收藏、收藏作者与阅读进度。")
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("v\(appVersion) (iOS 原生版)")
                            .foregroundColor(.secondary)
                    }

                    Button {
                        Task { await checkGitHubUpdate() }
                    } label: {
                        HStack {
                            Text("检查 GitHub 更新")
                            Spacer()
                            if isCheckingUpdate {
                                ProgressView()
                            }
                        }
                    }
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))
            }
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 80)
            }
            }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
            .onAppear {
                apiDomainsText = store.settings.apiDomains
                imageDomainsText = store.settings.imageDomains
                Task { await store.refreshCacheStats() }
            }
            .fileExporter(
                isPresented: $showingExporter,
                document: backupDoc,
                contentType: .json,
                defaultFilename: "jmreader-backup"
            ) { result in
                switch result {
                case .success:
                    alertMessage = "备份已导出，可在 Windows 电脑版 JMReader 中直接导入。"
                case .failure(let err):
                    alertMessage = "导出失败：\(err.localizedDescription)"
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.json]
            ) { result in
                switch result {
                case .success(let url):
                    let granted = url.startAccessingSecurityScopedResource()
                    defer {
                        if granted { url.stopAccessingSecurityScopedResource() }
                    }
                    do {
                        let data = try Data(contentsOf: url)
                        let stats = try store.importBackupData(data)
                        let authorPart = stats.favoriteAuthors > 0 ? " · \(stats.favoriteAuthors) 位作者" : ""
                        alertMessage = "导入成功：\(stats.favorites) 条收藏\(authorPart) · \(stats.history) 条历史"
                    } catch {
                        alertMessage = "导入失败：\(error.localizedDescription)"
                    }
                case .failure(let err):
                    alertMessage = "选择文件失败：\(err.localizedDescription)"
                }
            }
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
            .sheet(isPresented: $showingDomainProbe) {
                DomainProbeSheet()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showingLoginSheet) {
                LoginSheetView()
                    .environmentObject(store)
            }
            .confirmationDialog("确定退出当前禁漫账号？", isPresented: $showingLogoutConfirm, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    store.logout()
                    alertMessage = "已退出登录并清除本机钥匙串会话。"
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("退出后仅清除本机登录凭证，本地书架、历史与离线下载不受影响。")
            }
        }
    }

    private func accountSubtitle(_ user: JMUserProfile) -> String {
        if user.isAVSOnly {
            return "通过 AVS Cookie 登录 · 已关联云端会话"
        }
        var parts: [String] = []
        if !user.uid.isEmpty { parts.append("UID \(user.uid)") }
        if !user.username.isEmpty && user.username != user.displayName {
            parts.append("@\(user.username)")
        }
        return parts.isEmpty ? "已登录禁漫官方账号" : parts.joined(separator: " · ")
    }

    private func performDailyCheckin() async {
        guard !isCheckingIn else { return }
        isCheckingIn = true
        defer { isCheckingIn = false }
        do {
            let res = try await store.dailyCheckin()
            alertMessage = res.alreadyCheckedIn ? "今日已完成签到：\(res.message)" : "签到成功：\(res.message)"
        } catch {
            alertMessage = "签到失败：\(error.localizedDescription)"
        }
    }

    private func checkGitHubUpdate() async {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }
        guard let url = URL(string: "https://api.github.com/repos/atomic-lnn/JMReader-iOS/releases/latest") else {
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("JMReader-iOS", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 {
                alertMessage = "当前版本 v\(appVersion)（仓库暂无已发布的 Release）。"
                return
            }
            guard (200...299).contains(code),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                alertMessage = "检查更新失败（HTTP \(code)）。"
                return
            }
            let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if latest == appVersion {
                alertMessage = "当前已是最新版本 v\(appVersion)。"
            } else {
                alertMessage = "发现新版本 \(tag)（当前 v\(appVersion)），可前往 GitHub Releases 下载最新 .ipa。"
            }
        } catch {
            alertMessage = "检查更新失败：\(error.localizedDescription)"
        }
    }
}

private struct DomainProbeSheet: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.dismiss) private var dismiss

    @State private var apiResults: [DomainProbeResult] = []
    @State private var imageResults: [DomainProbeResult] = []
    @State private var preferredAPI: String = ""
    @State private var preferredImage: String = ""
    @State private var isProbing = false

    var body: some View {
        NavigationStack {
            List {
                Section("API 线路节点") {
                    if apiResults.isEmpty {
                        Text(isProbing ? "正在并发测速…" : "点击右上角开始测速")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(apiResults) { item in
                            probeRow(item, selected: item.domain == preferredAPI) {
                                preferredAPI = item.domain
                                Task { await store.api.selectAPIDomain(item.domain) }
                            }
                        }
                    }
                }

                Section("图片 CDN 节点") {
                    if imageResults.isEmpty {
                        Text(isProbing ? "正在并发测速…" : "点击右上角开始测速")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(imageResults) { item in
                            probeRow(item, selected: item.domain == preferredImage) {
                                preferredImage = item.domain
                                Task { await store.api.selectImageDomain(item.domain) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("节点测速与优选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(isProbing ? "测速中…" : "重新测速") {
                        Task { await runProbe() }
                    }
                    .disabled(isProbing)
                }
            }
            .task {
                await runProbe()
            }
        }
    }

    private func probeRow(_ item: DomainProbeResult, selected: Bool, onSelect: @escaping () -> Void) -> some View {
        Button(action: onSelect) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.domain)
                        .font(.subheadline)
                        .foregroundColor(.primary)
                    if item.reachable, let ms = item.latencyMs {
                        Text("\(ms) ms")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(ms < 800 ? .green : .orange)
                    } else {
                        Text("超时或不可用")
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.accentColor)
                }
            }
        }
    }

    private func runProbe() async {
        guard !isProbing else { return }
        isProbing = true
        async let apis = store.api.probeAPIDomains()
        async let imgs = store.api.probeImageDomains()
        let (aRes, iRes) = await (apis, imgs)
        apiResults = aRes
        imageResults = iRes
        preferredAPI = await store.api.currentPreferredAPIDomain() ?? ""
        preferredImage = await store.api.currentPreferredImageDomain() ?? ""
        isProbing = false
    }
}
