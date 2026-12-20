import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL

    @State private var apiDomainsText = ""
    @State private var imageDomainsText = ""
    @State private var showingExporter = false
    @State private var showingImporter = false
    @State private var backupDoc = BackupDocument()
    @State private var alertMessage: String?
    @State private var updateReleaseURL: URL?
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
        ZStack {
            AppTheme.ambientBackground(scheme)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    accountCard

                    sectionLabel("阅读", top: 26)
                    groupCard {
                        pickerRow(
                            title: "外观主题",
                            hint: "纸白 / 墨黑，跟随系统外观",
                            selection: Binding(
                                get: { store.settings.theme },
                                set: { val in store.updateSettings { $0.theme = val } }
                            ),
                            options: ThemePreference.allCases,
                            optionTitle: { $0.title }
                        )
                        separator
                        pickerRow(
                            title: "默认阅读模式",
                            hint: "连续滚动 · 单页 · 双页",
                            selection: Binding(
                                get: { store.settings.readerMode },
                                set: { val in store.updateSettings { $0.readerMode = val } }
                            ),
                            options: ReaderMode.allCases,
                            optionTitle: { $0.title }
                        )
                        separator
                        pickerRow(
                            title: "图片大小适配",
                            hint: "适应宽度时阅读最省力",
                            selection: Binding(
                                get: { store.settings.imageScaleMode },
                                set: { val in store.updateSettings { $0.imageScaleMode = val } }
                            ),
                            options: ImageScaleMode.allCases,
                            optionTitle: { $0.title }
                        )
                    }

                    sectionLabel("舒适度", top: 22)
                    groupCard {
                        pickerRow(
                            title: "连续滚动页间距",
                            hint: "画面之间的留白密度",
                            selection: Binding(
                                get: { store.settings.pageSpacing },
                                set: { val in store.updateSettings { $0.pageSpacing = val } }
                            ),
                            options: PageSpacingMode.allCases,
                            optionTitle: { $0.title }
                        )
                        separator
                        stepperRow(
                            title: "画面宽度占比",
                            hint: "降低比例可在两侧留出呼吸空间",
                            value: store.settings.readerWidthPercent,
                            range: 60...100,
                            step: 5,
                            display: "\(store.settings.readerWidthPercent)%",
                            onCommit: { val in store.updateSettings { $0.readerWidthPercent = val } }
                        )
                        separator
                        stepperRow(
                            title: "预取页数",
                            hint: "蜂窝或低数据模式最多预取两页，双页模式会补齐画面",
                            value: store.settings.preloadPages,
                            range: 1...8,
                            step: 1,
                            display: "\(store.settings.preloadPages) 页",
                            onCommit: { val in store.updateSettings { $0.preloadPages = val } }
                        )
                        separator
                        toggleRow(
                            title: "自动记录阅读进度",
                            hint: "再次打开时回到上次位置",
                            isOn: Binding(
                                get: { store.settings.recordHistory },
                                set: { val in store.updateSettings { $0.recordHistory = val } }
                            )
                        )
                        separator
                        toggleRow(
                            title: "阅读时屏幕常亮",
                            hint: "翻阅长篇时避免频繁锁屏",
                            isOn: Binding(
                                get: { store.settings.keepScreenAwake },
                                set: { val in store.updateSettings { $0.keepScreenAwake = val } }
                            )
                        )
                        separator
                        toggleRow(
                            title: "深色模式压暗图片",
                            hint: "夜间降低亮图刺激",
                            isOn: Binding(
                                get: { store.settings.dimImagesInDarkMode },
                                set: { val in store.updateSettings { $0.dimImagesInDarkMode = val } }
                            )
                        )
                    }

                    sectionLabel("隐私与便捷", top: 22)
                    groupCard {
                        toggleRow(
                            title: "Face ID / 设备密码应用锁",
                            hint: "打开 App 时需要验证身份",
                            isOn: Binding(
                                get: { store.settings.enableAppLock },
                                set: { val in store.updateSettings { $0.enableAppLock = val } }
                            )
                        )
                        separator
                        toggleRow(
                            title: "剪贴板车号自动识别",
                            hint: "复制车号后回到 App 自动提示直达",
                            isOn: Binding(
                                get: { store.settings.clipboardCodeDetect },
                                set: { val in store.updateSettings { $0.clipboardCodeDetect = val } }
                            )
                        )
                    }

                    sectionLabel("网络与域名", top: 22)
                    groupCard {
                        toggleRow(
                            title: "启动时自动刷新域名",
                            hint: "保持线路列表处于最新状态",
                            isOn: Binding(
                                get: { store.settings.autoRefreshDomains },
                                set: { val in store.updateSettings { $0.autoRefreshDomains = val } }
                            )
                        )
                        separator
                        buttonRow(
                            title: "刷新动态域名列表",
                            hint: isRefreshingDomains
                                ? "正在从云端获取可用线路…"
                                : (store.lastDomainRefreshDate.map { "上次刷新：\($0.formatted(.relative(presentation: .named)))" } ?? "手动获取一次最新线路"),
                            showsProgress: isRefreshingDomains,
                            action: refreshDynamicDomains
                        )
                        separator
                        buttonRow(
                            title: "节点与图床测速优选…",
                            hint: "并发测试全部线路，优先使用最快的节点",
                            showsChevron: true,
                            action: { showingDomainProbe = true }
                        )
                        separator
                        VStack(alignment: .leading, spacing: 8) {
                            TextField("自定义 API 域名（逗号分隔，留空用内置）", text: $apiDomainsText)
                                .font(.system(size: 15))
                                .foregroundColor(AppTheme.text(scheme))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Rectangle()
                                .fill(AppTheme.text(scheme).opacity(0.07))
                                .frame(height: 1)
                            TextField("自定义图片域名（逗号分隔，留空用内置）", text: $imageDomainsText)
                                .font(.system(size: 15))
                                .foregroundColor(AppTheme.text(scheme))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        .padding(.horizontal, 15)
                        .padding(.vertical, 12)
                        separator
                        Button {
                            store.updateSettings {
                                $0.apiDomains = apiDomainsText.trimmingCharacters(in: .whitespacesAndNewlines)
                                $0.imageDomains = imageDomainsText.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            alertMessage = "域名设置已保存，下次请求立即生效。"
                        } label: {
                            Text("应用域名设置")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(AppTheme.text(scheme))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(GlassRowPressStyle())
                    }

                    sectionLabel("存储与数据", top: 22)
                    groupCard {
                        infoRow(
                            title: "图片缓存",
                            hint: "清理后再次阅读时会重新下载",
                            value: "\(formatBytes(store.cacheSizeBytes)) · \(store.cacheFileCount) 文件"
                        )
                        separator
                        pickerRow(
                            title: "图片缓存上限",
                            hint: "超出后会自动清理较久未用的图片",
                            selection: Binding(
                                get: { store.settings.cacheLimitMB },
                                set: { val in
                                    store.updateSettings { $0.cacheLimitMB = val }
                                    Task { await store.trimCacheIfNeeded() }
                                }
                            ),
                            options: [256, 512, 1024, 2048, 0],
                            optionTitle: { $0 == 0 ? "不限" : ($0 >= 1024 ? "\($0 / 1024) GB" : "\($0) MB") }
                        )
                        separator
                        buttonRow(
                            title: "清空图片缓存",
                            hint: "不影响离线下载的漫画",
                            tint: .primary,
                            action: {
                                Task {
                                    CoverMemoryCache.shared.clear()
                                    PageMemoryCache.shared.clear()
                                    await store.clearCache()
                                    alertMessage = "图片缓存已清空（不影响离线下载的漫画）。"
                                }
                            }
                        )
                        separator
                        buttonRow(
                            title: "清空阅读历史",
                            hint: "仅移除本地阅读记录",
                            tint: .primary,
                            action: {
                                store.clearHistory()
                                alertMessage = "阅读历史已清空。"
                            }
                        )
                    }

                    sectionLabel("备份与跨端同步", top: 22)
                    groupCard {
                        buttonRow(
                            title: "导出备份（JSON）…",
                            hint: "包含收藏、作者与阅读进度",
                            action: exportBackup
                        )
                        separator
                        buttonRow(
                            title: "导入备份（兼容 Windows 桌面版）…",
                            hint: "与电脑版、Android 版备份格式互通",
                            action: { showingImporter = true }
                        )
                    }

                    sectionLabel("关于", top: 22)
                    groupCard {
                        infoRow(
                            title: "版本",
                            hint: "JMReader for iOS · 原生 SwiftUI",
                            value: "v\(appVersion)"
                        )
                        separator
                        buttonRow(
                            title: "检查 GitHub 更新",
                            hint: "前往 Releases 获取最新安装包",
                            showsProgress: isCheckingUpdate,
                            action: { Task { await checkGitHubUpdate() } }
                        )
                    }

                    Text("JMReader · 原生 iOS")
                        .font(.system(size: 10.5))
                        .foregroundColor(AppTheme.text(scheme).opacity(0.26))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 22)
                        .padding(.bottom, 12)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 96)
            }
            .liquidScrollEdge()
        }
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
            set: {
                if !$0 {
                    alertMessage = nil
                    updateReleaseURL = nil
                }
            }
        )) {
            if let releaseURL = updateReleaseURL {
                Button("前往下载") {
                    openURL(releaseURL)
                }
                Button("稍后", role: .cancel) {}
            } else {
                Button("好", role: .cancel) {}
            }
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

    // MARK: - 页面组件

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Date.now, format: .dateTime.month().day().weekday())
                .font(.system(size: 11))
                .foregroundColor(AppTheme.text(scheme).opacity(0.68))
            Text("我的")
                .font(.system(size: 36, weight: .medium))
                .foregroundColor(AppTheme.text(scheme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
        .padding(.bottom, 16)
    }

    private var accountCard: some View {
        Group {
            if let user = store.userProfile {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        avatarView(user)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(user.displayName)
                                    .font(.system(size: 19, weight: .medium))
                                    .foregroundColor(AppTheme.text(scheme))
                                if user.level > 0 {
                                    Text("Lv.\(user.level)")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(AppTheme.text(scheme).opacity(0.66))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(AppTheme.text(scheme).opacity(0.07)))
                                }
                            }
                            Text(accountSubtitle(user))
                                .font(.caption)
                                .foregroundColor(AppTheme.text(scheme).opacity(0.46))
                                .lineLimit(1)
                        }
                        Spacer()
                    }

                    if !user.isAVSOnly && (user.coin > 0 || user.albumFavoritesMax > 0) {
                        HStack(spacing: 0) {
                            statBlock(value: "\(user.coin)", label: "J币")
                            if user.albumFavoritesMax > 0 {
                                statBlock(value: "\(user.albumFavorites)", label: "云端收藏")
                            }
                            if !user.levelName.isEmpty {
                                statBlock(value: user.levelName, label: "当前等级")
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    if !user.isAVSOnly && !user.uid.isEmpty {
                        Button {
                            Task { await performDailyCheckin() }
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "calendar.badge.checkmark")
                                    .font(.system(size: 14))
                                Text("每日签到领 J 币")
                                    .font(.system(size: 13.5))
                                Spacer()
                                if isCheckingIn {
                                    ProgressView()
                                        .scaleEffect(0.8)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .regular))
                                        .foregroundColor(AppTheme.text(scheme).opacity(0.3))
                                }
                            }
                            .foregroundColor(AppTheme.text(scheme))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .glassCard(scheme, cornerRadius: 17)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(GlassRowPressStyle())
                        .disabled(isCheckingIn)
                    }

                    Button {
                        showingLogoutConfirm = true
                    } label: {
                        Text("退出登录")
                            .font(.system(size: 13))
                            .foregroundColor(AppTheme.text(scheme).opacity(0.5))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(GlassRowPressStyle())
                }
                .padding(16)
            } else {
                Button {
                    showingLoginSheet = true
                } label: {
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(AppTheme.text(scheme).opacity(0.06))
                            .frame(width: 48, height: 48)
                            .overlay(
                                Image(systemName: "person.crop.circle.badge.plus")
                                    .font(.system(size: 19, weight: .regular))
                                    .foregroundColor(AppTheme.text(scheme).opacity(0.62))
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            Text("登录禁漫官方账号")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(AppTheme.text(scheme))
                            Text("解锁仅登录可见本子、云端收藏夹、点赞与每日签到")
                                .font(.caption)
                                .foregroundColor(AppTheme.text(scheme).opacity(0.68))
                                .lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundColor(AppTheme.text(scheme).opacity(0.3))
                    }
                    .padding(16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(GlassRowPressStyle())
            }
        }
        .contentCard(scheme, cornerRadius: 26)
    }

    private func avatarView(_ user: JMUserProfile) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.text(scheme).opacity(0.06))
            if !user.photo.isEmpty, let url = URL(string: user.photo) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        Text(String(user.displayName.prefix(1)).uppercased())
                            .font(.system(size: 19))
                            .foregroundColor(AppTheme.text(scheme).opacity(0.66))
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                Text(String(user.displayName.prefix(1)).uppercased())
                    .font(.system(size: 19))
                    .foregroundColor(AppTheme.text(scheme).opacity(0.66))
            }
        }
        .frame(width: 48, height: 48)
    }

    private func statBlock(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(AppTheme.text(scheme))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(AppTheme.text(scheme).opacity(0.44))
        }
        .frame(maxWidth: .infinity)
    }

    private func sectionLabel(_ title: String, top: CGFloat) -> some View {
        Text(title)
            .font(.caption)
            .foregroundColor(AppTheme.text(scheme).opacity(0.38))
            .padding(.leading, 8)
            .padding(.top, top)
            .padding(.bottom, 8)
    }

    private func groupCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentCard(scheme, cornerRadius: 22)
    }

    private var separator: some View {
        Rectangle()
            .fill(AppTheme.text(scheme).opacity(0.07))
            .frame(height: 1)
            .padding(.horizontal, 15)
    }

    // MARK: - 行组件

    private func infoRow(title: String, hint: String, value: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundColor(AppTheme.text(scheme))
                Text(hint)
                    .font(.caption)
                    .foregroundColor(AppTheme.text(scheme).opacity(0.68))
            }
            Spacer()
            Text(value)
                .font(.system(size: 12.5))
                .foregroundColor(AppTheme.text(scheme).opacity(0.68))
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
    }

    private func buttonRow(
        title: String,
        hint: String,
        tint: Color? = nil,
        showsProgress: Bool = false,
        showsChevron: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15))
                        .foregroundColor(tint ?? AppTheme.text(scheme))
                    Text(hint)
                        .font(.caption)
                        .foregroundColor((tint ?? AppTheme.text(scheme)).opacity(0.68))
                }
                Spacer()
                if showsProgress {
                    ProgressView()
                        .scaleEffect(0.85)
                } else if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(AppTheme.text(scheme).opacity(0.3))
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(GlassRowPressStyle())
    }

    private func toggleRow(title: String, hint: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundColor(AppTheme.text(scheme))
                Text(hint)
                    .font(.caption)
                    .foregroundColor(AppTheme.text(scheme).opacity(0.68))
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: AppTheme.toggleTint(scheme)))
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
    }

    private func pickerRow<Option: Hashable>(
        title: String,
        hint: String,
        selection: Binding<Option>,
        options: [Option],
        optionTitle: @escaping (Option) -> String
    ) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    selection.wrappedValue = option
                } label: {
                    if selection.wrappedValue == option {
                        Label(optionTitle(option), systemImage: "checkmark")
                    } else {
                        Text(optionTitle(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15))
                        .foregroundColor(AppTheme.text(scheme))
                    Text(hint)
                        .font(.caption)
                        .foregroundColor(AppTheme.text(scheme).opacity(0.68))
                }
                Spacer()
                Text(optionTitle(selection.wrappedValue))
                    .font(.system(size: 12.5))
                    .foregroundColor(AppTheme.text(scheme).opacity(0.68))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(AppTheme.text(scheme).opacity(0.3))
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
    }

    private func stepperRow(
        title: String,
        hint: String,
        value: Int,
        range: ClosedRange<Int>,
        step: Int,
        display: String,
        onCommit: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15))
                    .foregroundColor(AppTheme.text(scheme))
                Text(hint)
                    .font(.caption)
                    .foregroundColor(AppTheme.text(scheme).opacity(0.68))
            }
            Spacer()
            Text(display)
                .font(.system(size: 13).monospacedDigit())
                .foregroundColor(AppTheme.text(scheme).opacity(0.55))
            Stepper(
                "",
                value: Binding(get: { value }, set: onCommit),
                in: range,
                step: step
            )
            .labelsHidden()
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
    }

    // MARK: - 动作

    private func refreshDynamicDomains() {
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
    }

    private func exportBackup() {
        do {
            backupDoc = BackupDocument(data: try store.exportBackupData())
            showingExporter = true
        } catch {
            alertMessage = "导出失败：\(error.localizedDescription)"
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
        updateReleaseURL = nil
        defer { isCheckingUpdate = false }

        let repoBase = "https://github.com/atomic-lnn/JMReader-iOS"
        let releasesWebURL = URL(string: "\(repoBase)/releases/latest")!

        // 1. 优先通过网页 HEAD 重定向检测最新 Release（无 api.github.com 60次/小时限流）
        var headReq = URLRequest(url: releasesWebURL)
        headReq.httpMethod = "HEAD"
        headReq.timeoutInterval = 10
        headReq.setValue("JMReader-iOS", forHTTPHeaderField: "User-Agent")

        if let (_, resp) = try? await URLSession.shared.data(for: headReq),
           let http = resp as? HTTPURLResponse,
           (200...399).contains(http.statusCode),
           let finalURL = http.url,
           let tag = extractReleaseTag(from: finalURL) {
            presentUpdateResult(tag: tag, releaseURL: finalURL)
            return
        }

        // 2. 回退到 GitHub REST API
        guard let apiURL = URL(string: "https://api.github.com/repos/atomic-lnn/JMReader-iOS/releases/latest") else {
            return
        }
        var apiReq = URLRequest(url: apiURL)
        apiReq.timeoutInterval = 10
        apiReq.setValue("JMReader-iOS", forHTTPHeaderField: "User-Agent")
        apiReq.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: apiReq)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 {
                alertMessage = "当前版本 v\(appVersion)（仓库暂无已发布的正式 Release，或网络节点拦截了 GitHub API）。"
                return
            }
            if code == 403 {
                updateReleaseURL = releasesWebURL
                alertMessage = "当前出口 IP 触发了 GitHub API 频率限制（HTTP 403），可直接打开 Releases 页面查看。"
                return
            }
            guard (200...299).contains(code),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else {
                alertMessage = "检查更新失败（HTTP \(code)）。"
                return
            }
            let htmlURL = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesWebURL
            presentUpdateResult(tag: tag, releaseURL: htmlURL)
        } catch {
            alertMessage = "检查更新失败：\(error.localizedDescription)"
        }
    }

    private func extractReleaseTag(from url: URL) -> String? {
        let parts = url.pathComponents
        guard let tagIdx = parts.firstIndex(of: "tag"),
              tagIdx + 1 < parts.count else {
            return nil
        }
        let raw = parts[tagIdx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : raw
    }

    private func presentUpdateResult(tag: String, releaseURL: URL) {
        let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        if isVersion(latest, newerThan: appVersion) {
            updateReleaseURL = releaseURL
            alertMessage = "发现新版本 \(tag)（当前 v\(appVersion)），可前往 GitHub Releases 下载最新 .ipa。"
        } else {
            alertMessage = "当前已是最新版本 v\(appVersion)（最新 Release：\(tag)）。"
        }
    }

    private func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        let a = lhs.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let b = rhs.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}

/// 玻璃行的按压缩放/底色反馈（0.16s，弹性克制）。
private struct GlassRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Color.primary.opacity(configuration.isPressed ? 0.05 : 0)
            )
            .scaleEffect(configuration.isPressed ? 0.992 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

private struct DomainProbeSheet: View {
    @Environment(\.colorScheme) private var scheme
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
            .scrollContentBackground(.hidden)
            .background(AppTheme.ambientBackground(scheme))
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
                            .foregroundColor(.secondary)
                    } else {
                        Text("超时或不可用")
                            .font(.caption)
                            .foregroundColor(.primary)
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(AppTheme.accent(scheme))
                }
            }
        }
        .listRowBackground(Color.clear.glassCard(scheme, cornerRadius: 15).padding(.vertical, 2))
        .listRowSeparator(.hidden)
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
