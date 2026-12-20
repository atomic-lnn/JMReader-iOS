import LocalAuthentication
import SwiftUI
import UIKit

private struct IdentifiableAlbumID: Identifiable {
    let id: String
}

enum ClipboardPromptHistory {
    private static let changeCountKey = "jmreader.clipboard.lastChangeCount"
    private static let handledCodeKey = "jmreader.clipboard.lastHandledCode"

    static var lastChangeCount: Int {
        get { UserDefaults.standard.object(forKey: changeCountKey) as? Int ?? -1 }
        set { UserDefaults.standard.set(newValue, forKey: changeCountKey) }
    }

    static var lastHandledCode: String? {
        get { UserDefaults.standard.string(forKey: handledCodeKey) }
        set { UserDefaults.standard.set(newValue, forKey: handledCodeKey) }
    }

    static func markHandled(code: String, changeCount: Int) {
        lastChangeCount = changeCount
        lastHandledCode = code
    }
}

@main
struct JMReaderApp: App {
    @StateObject private var store = LocalStore()
    @Environment(\.scenePhase) private var scenePhase

    @State private var isLocked = false
    @State private var isPrivacyCovered = false
    @State private var isAuthenticating = false
    @State private var clipboardPromptCode: String?

    var body: some Scene {
        WindowGroup {
            ZStack {
                MainTabView(clipboardCode: $clipboardPromptCode)
                    .environmentObject(store)
                    .preferredColorScheme(preferredScheme)

                if isLocked || isPrivacyCovered {
                    ZStack {
                        Rectangle()
                            .fill(.ultraThinMaterial)
                            .ignoresSafeArea()

                        if isLocked {
                            VStack(spacing: 16) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.system(size: 46))
                                    .foregroundStyle(.primary)
                                Text("禁漫阅读器已锁定")
                                    .font(.headline)
                                Button("点击解锁") {
                                    authenticate()
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.primary)
                            }
                            .padding(28)
                            .liquidGlassPanel(preferredScheme ?? .light, cornerRadius: 28)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .onAppear {
                if store.settings.enableAppLock {
                    isLocked = true
                    authenticate()
                } else {
                    checkClipboardForJMCode()
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active {
                    store.flushSave()
                    if store.settings.enableAppLock {
                        isPrivacyCovered = true
                        if phase == .background {
                            isLocked = true
                        }
                    }
                } else {
                    isPrivacyCovered = false
                    if isLocked {
                        authenticate()
                    } else {
                        checkClipboardForJMCode()
                    }
                }
            }
        }
    }

    @MainActor
    private func authenticate() {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            isAuthenticating = false
            isLocked = false
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁禁漫阅读器以继续阅读") { success, _ in
            Task { @MainActor in
                isAuthenticating = false
                if success {
                    withAnimation(.easeOut(duration: 0.2)) {
                        isLocked = false
                    }
                    checkClipboardForJMCode()
                }
            }
        }
    }

    @MainActor
    private func checkClipboardForJMCode() {
        guard store.settings.clipboardCodeDetect else { return }
        let pb = UIPasteboard.general
        let changeCount = pb.changeCount
        guard changeCount != ClipboardPromptHistory.lastChangeCount else { return }
        ClipboardPromptHistory.lastChangeCount = changeCount

        pb.detectPatterns(for: [.number]) { result in
            guard case .success(let patterns) = result, patterns.contains(.number) else { return }
            Task { @MainActor in
                guard let text = UIPasteboard.general.string else { return }
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.count <= 40,
                      let regex = try? NSRegularExpression(pattern: #"(?:^|[^0-9])(?:JM|jm)?(\d{5,7})(?:$|[^0-9])"#),
                      let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                      let range = Range(match.range(at: 1), in: trimmed) else {
                    return
                }
                let code = String(trimmed[range])
                guard code != ClipboardPromptHistory.lastHandledCode else { return }
                ClipboardPromptHistory.markHandled(code: code, changeCount: UIPasteboard.general.changeCount)
                withAnimation(.easeInOut(duration: 0.2)) {
                    clipboardPromptCode = code
                }
            }
        }
    }

    private var preferredScheme: ColorScheme? {
        switch store.settings.theme {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AppTab: Int, CaseIterable {
    case library = 0    // 书架
    case home = 1       // 发现
    case settings = 2   // 我的/设置
    case search = 3     // 独立悬浮搜索圆钮
}

struct MainTabView: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.colorScheme) private var scheme

    @Binding var clipboardCode: String?

    @State private var selectedTab: AppTab = .home
    @State private var visitedTabs: Set<AppTab> = [.home]
    @State private var pendingSearchRequest: SearchRequest? = nil
    @State private var hideLibraryDock = false
    @State private var hideHomeDock = false
    @State private var hideSearchDock = false
    @State private var quickJumpAlbum: IdentifiableAlbumID?
    @Namespace private var dockNamespace
    #if DEBUG && targetEnvironment(simulator)
    @State private var showReaderFixture = ProcessInfo.processInfo.arguments.contains("-testReaderToolbar")
    @State private var showBackFixture = ProcessInfo.processInfo.arguments.contains("-testBackButton")
    #endif

    private var hideFloatingDock: Bool {
        switch selectedTab {
        case .library: return hideLibraryDock
        case .home: return hideHomeDock
        case .search: return hideSearchDock
        case .settings: return false
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                if visitedTabs.contains(.library) {
                    LibraryView(onTagSearch: jumpToSearch, hideDock: $hideLibraryDock)
                        .opacity(selectedTab == .library ? 1 : 0)
                        .allowsHitTesting(selectedTab == .library)
                        .accessibilityHidden(selectedTab != .library)
                        .zIndex(selectedTab == .library ? 1 : 0)
                }
                if visitedTabs.contains(.home) {
                    HomeView(onTagSearch: jumpToSearch, hideDock: $hideHomeDock)
                        .opacity(selectedTab == .home ? 1 : 0)
                        .allowsHitTesting(selectedTab == .home)
                        .accessibilityHidden(selectedTab != .home)
                        .zIndex(selectedTab == .home ? 1 : 0)
                }
                if visitedTabs.contains(.settings) {
                    SettingsView()
                        .opacity(selectedTab == .settings ? 1 : 0)
                        .allowsHitTesting(selectedTab == .settings)
                        .accessibilityHidden(selectedTab != .settings)
                        .zIndex(selectedTab == .settings ? 1 : 0)
                }
                if visitedTabs.contains(.search) {
                    SearchView(
                        externalRequest: $pendingSearchRequest,
                        onTagSearch: jumpToSearch,
                        hideDock: $hideSearchDock
                    )
                    .opacity(selectedTab == .search ? 1 : 0)
                    .allowsHitTesting(selectedTab == .search)
                    .accessibilityHidden(selectedTab != .search)
                    .zIndex(selectedTab == .search ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let code = clipboardCode {
                VStack {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(AppTheme.text(scheme))
                        Text("检测到车号 JM\(code)")
                            .font(.caption.weight(.medium))
                            .foregroundColor(AppTheme.text(scheme))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            clipboardCode = nil
                            quickJumpAlbum = IdentifiableAlbumID(id: code)
                        } label: {
                            Text("直达")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(AppTheme.accentForeground(scheme))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(AppTheme.accent(scheme)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            withAnimation(.easeOut(duration: 0.2)) {
                                clipboardCode = nil
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(AppTheme.textDim(scheme))
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭")
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 6)
                    .padding(.vertical, 5)
                    .liquidGlassPill(scheme, interactive: false)
                    .contentShape(Capsule())
                    .gesture(
                        DragGesture(minimumDistance: 16)
                            .onEnded { value in
                                if value.translation.height < -24 {
                                    withAnimation(.easeOut(duration: 0.2)) {
                                        clipboardCode = nil
                                    }
                                }
                            }
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    Spacer()
                }
                .zIndex(100)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if !hideFloatingDock {
                GlassGroup(spacing: 12) {
                    HStack(spacing: 12) {
                        HStack(spacing: 2) {
                            dockTabButton(tab: .library, title: "书架", icon: "book.closed", activeIcon: "book.fill")
                            dockTabButton(tab: .home, title: "发现", icon: "safari", activeIcon: "safari.fill")
                            dockTabButton(tab: .settings, title: "我的", icon: "person", activeIcon: "person.fill")
                        }
                        .padding(5)
                        .liquidGlassPill(scheme, interactive: true)
                        .glassMorphID("dock.tabs", in: dockNamespace)

                        Button {
                            visitedTabs.insert(.search)
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                selectedTab = .search
                            }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundColor(
                                    selectedTab == .search
                                        ? AppTheme.accentForeground(scheme)
                                        : AppTheme.text(scheme)
                                )
                                .frame(width: 58, height: 58)
                                .contentShape(Circle())
                        }
                        .liquidGlassButtonStyle()
                        .liquidGlassCircle(scheme, interactive: true, selected: selectedTab == .search)
                        .glassMorphID("dock.search", in: dockNamespace)
                        .accessibilityLabel("搜索")
                        .accessibilityIdentifier("dock.search")
                        .accessibilityAddTraits(selectedTab == .search ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .tint(AppTheme.accent(scheme))
        .sheet(item: $quickJumpAlbum) { item in
            QuickJumpAlbumSheet(albumId: item.id) {
                quickJumpAlbum = nil
            }
                .environmentObject(store)
        }
        #if DEBUG && targetEnvironment(simulator)
        .fullScreenCover(isPresented: $showReaderFixture) {
            ReaderToolbarFixture()
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $showBackFixture) {
            BackButtonFixture()
                .environmentObject(store)
        }
        #endif
    }

    private func dockTabButton(tab: AppTab, title: String, icon: String, activeIcon: String) -> some View {
        let active = (selectedTab == tab)
        return Button {
            visitedTabs.insert(tab)
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                selectedTab = tab
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: active ? activeIcon : icon)
                    .font(.system(size: 18, weight: active ? .semibold : .regular))
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .semibold : .regular))
            }
            .foregroundColor(active ? AppTheme.text(scheme) : AppTheme.textDim(scheme))
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background {
                if active {
                    Capsule()
                        .fill(scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.085))
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    Color.white.opacity(scheme == .dark ? 0.14 : 0.50),
                                    lineWidth: 0.5
                                )
                        }
                        .matchedGeometryEffect(id: "dock.activeTab", in: dockNamespace)
                }
            }
            .contentShape(Rectangle())
        }
        .liquidGlassButtonStyle()
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func jumpToSearch(_ req: SearchRequest) {
        visitedTabs.insert(.search)
        pendingSearchRequest = req
        selectedTab = .search
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct ReaderToolbarFixture: View {
    @EnvironmentObject private var store: LocalStore
    @State private var config: ReaderLaunchConfig?

    var body: some View {
        if let config {
            ReaderView(config: config)
        } else {
            ProgressView().task {
                let albumID = "reader-toolbar-fixture"
                let file = store.localFileURL(albumId: albumID, relativePath: "page.png")
                let bounds = CGRect(x: 0, y: 0, width: 200, height: 400)
                let data = UIGraphicsImageRenderer(bounds: bounds).pngData { context in
                    UIColor.lightGray.setFill()
                    context.fill(bounds)
                }
                do {
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: file, options: .atomic)
                } catch {
                    assertionFailure(error.localizedDescription)
                    return
                }
                let chapters = (1...2).map { index in
                    DownloadedChapter(id: String(index), title: "测试第\(index)话", index: index, files: ["page.png"])
                }
                let album = DownloadedAlbum(id: albumID, title: "阅读工具栏", chapters: chapters, updatedAt: 0)
                config = .offline(album, chapterIndex: 0, page: 1)
            }
        }
    }
}
#endif

private struct QuickJumpAlbumSheet: View {
    @EnvironmentObject private var store: LocalStore
    let albumId: String
    let onDismiss: () -> Void
    @State private var navPath: [SearchRoute] = []

    var body: some View {
        NavigationStack(path: $navPath) {
            AlbumDetailView(
                albumId: albumId,
                onTagSearch: { req in navPath.append(.search(req)) },
                onBack: {
                    if navPath.isEmpty {
                        onDismiss()
                    } else {
                        navPath.removeLast()
                    }
                }
            )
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
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct BackButtonFixture: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            AppTheme.ambientBackground(scheme)
            VStack {
                HStack {
                    GlassBackButton()
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                Spacer()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
#endif
