import SwiftUI

@main
struct JMReaderApp: App {
    @StateObject private var store = LocalStore()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(store)
                .preferredColorScheme(preferredScheme)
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

    @State private var selectedTab: AppTab = .home
    @State private var pendingSearchKeyword = ""
    @State private var hideFloatingDock = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch selectedTab {
                case .library:
                    LibraryView(onTagSearch: jumpToSearch, hideDock: $hideFloatingDock)
                case .home:
                    HomeView(onTagSearch: jumpToSearch, hideDock: $hideFloatingDock)
                case .settings:
                    SettingsView()
                case .search:
                    SearchView(
                        externalKeyword: $pendingSearchKeyword,
                        onTagSearch: jumpToSearch,
                        hideDock: $hideFloatingDock
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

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
    }

    private func dockTabButton(tab: AppTab, title: String, icon: String, activeIcon: String) -> some View {
        let active = (selectedTab == tab)
        return Button {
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

    private func jumpToSearch(_ keyword: String) {
        pendingSearchKeyword = keyword
        hideFloatingDock = false
        selectedTab = .search
    }
}
