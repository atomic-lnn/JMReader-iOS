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

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.ambientBackground(scheme)

                Form {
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
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section {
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
                    Text("默认内置多组可用域名并自动故障切换，留空即可。")
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section("存储与数据") {
                    HStack {
                        Text("图片缓存")
                        Spacer()
                        Text("\(formatBytes(store.cacheSizeBytes)) · \(store.cacheFileCount) 文件")
                            .foregroundColor(.secondary)
                    }

                    Button("清空图片缓存", role: .destructive) {
                        Task {
                            CoverMemoryCache.shared.clear()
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
                    Text("与电脑版 JMReader 备份格式互通，可互相导入收藏与阅读进度。")
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))

                Section("关于") {
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("v1.0.0 (iOS 原生版)")
                            .foregroundColor(.secondary)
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
                        alertMessage = "导入成功：\(stats.favorites) 条收藏 · \(stats.history) 条历史"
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
        }
    }
}
