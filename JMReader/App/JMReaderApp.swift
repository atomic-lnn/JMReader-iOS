import LocalAuthentication
import SwiftUI
import UIKit

private struct IdentifiableAlbumID: Identifiable {
    let id: String
}

@main
struct JMReaderApp: App {
    @StateObject private var store = LocalStore()
    @Environment(\.scenePhase) private var scenePhase

    @State private var isLocked = false
    @State private var isPrivacyCovered = false
    @State private var isAuthenticating = false
    @State private var clipboardPromptCode: String?
    @State private var lastPasteboardChangeCount = -1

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
                            }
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
        guard changeCount != lastPasteboardChangeCount else { return }
        lastPasteboardChangeCount = changeCount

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
                        .zIndex(selectedTab == .library ? 1 : 0)
                }
                if visitedTabs.contains(.home) {
                    HomeView(onTagSearch: jumpToSearch, hideDock: $hideHomeDock)
                        .opacity(selectedTab == .home ? 1 : 0)
                        .allowsHitTesting(selectedTab == .home)
                        .zIndex(selectedTab == .home ? 1 : 0)
                }
                if visitedTabs.contains(.settings) {
                    SettingsView()
                        .opacity(selectedTab == .settings ? 1 : 0)
                        .allowsHitTesting(selectedTab == .settings)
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
                    .zIndex(selectedTab == .search ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let code = clipboardCode {
                VStack {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(AppTheme.text(scheme))
                        Text("检测到车号 JM\(code)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(AppTheme.text(scheme))
                        Spacer()
                        Button("直达") {
                            clipboardCode = nil
                            quickJumpAlbum = IdentifiableAlbumID(id: code)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(AppTheme.accentForeground(scheme))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(AppTheme.accent(scheme)))

                        Button {
                            withAnimation { clipboardCode = nil }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(AppTheme.textDim(scheme))
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlassPill(scheme)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if !hideFloatingDock {
                // 底部滚动边缘模糊 + 栞间标志性「悬浮玻璃三键胶囊 + 独立搜索圆钮」
                ZStack(alignment: .bottom) {
                    ScrollEdgeFade(edge: .bottom, height: 92)
                        .ignoresSafeArea(edges: .bottom)

                    HStack(spacing: 12) {
                        // 左侧主三键毛玻璃悬浮胶囊（书架 / 发现 / 我的）
                        HStack(spacing: 2) {
                            dockTabButton(tab: .library, title: "书架", icon: "book.closed", activeIcon: "book.fill")
                            dockTabButton(tab: .home, title: "发现", icon: "safari", activeIcon: "safari.fill")
                            dockTabButton(tab: .settings, title: "我的", icon: "person", activeIcon: "person.fill")
                        }
                        .padding(5)
                        .liquidGlassPill(scheme)

                        // 右侧独立圆形毛玻璃搜索按钮
                        Button {
                            visitedTabs.insert(.search)
                            withAnimation(.easeInOut(duration: 0.18)) {
                                selectedTab = .search
                            }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 20, weight: selectedTab == .search ? .bold : .medium))
                                .foregroundColor(
                                    selectedTab == .search
                                        ? AppTheme.accentForeground(scheme)
                                        : AppTheme.text(scheme)
                                )
                                .frame(width: 58, height: 58)
                                .background {
                                    if selectedTab == .search {
                                        Circle().fill(AppTheme.accent(scheme))
                                    } else {
                                        Circle()
                                            .fill(.ultraThinMaterial)
                                            .overlay(Circle().stroke(AppTheme.glassBorder(scheme), lineWidth: 0.9))
                                    }
                                }
                                .shadow(
                                    color: Color.black.opacity(scheme == .dark ? 0.36 : 0.09),
                                    radius: 12,
                                    x: 0,
                                    y: 5
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .tint(AppTheme.accent(scheme))
        .sheet(item: $quickJumpAlbum) { item in
            QuickJumpAlbumSheet(albumId: item.id)
                .environmentObject(store)
        }
    }

    private func dockTabButton(tab: AppTab, title: String, icon: String, activeIcon: String) -> some View {
        let active = (selectedTab == tab)
        return Button {
            visitedTabs.insert(tab)
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedTab = tab
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: active ? activeIcon : icon)
                    .font(.system(size: 18, weight: active ? .semibold : .regular))
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
            }
            .foregroundColor(active ? AppTheme.text(scheme) : AppTheme.textDim(scheme))
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background {
                if active {
                    Capsule()
                        .fill(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.075))
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func jumpToSearch(_ req: SearchRequest) {
        visitedTabs.insert(.search)
        pendingSearchRequest = req
        selectedTab = .search
    }
}

private struct QuickJumpAlbumSheet: View {
    @EnvironmentObject private var store: LocalStore
    let albumId: String
    @State private var navPath: [SearchRoute] = []

    var body: some View {
        NavigationStack(path: $navPath) {
            AlbumDetailView(albumId: albumId) { req in
                navPath.append(.search(req))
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
        }
    }
}
