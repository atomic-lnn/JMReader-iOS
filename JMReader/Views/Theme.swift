import SwiftUI
import UniformTypeIdentifiers

/// 自定义右滑返回手势。项目隐藏了系统导航栏，NavigationStack 的默认右滑返回被禁用；
/// 这个 ViewModifier 在页面左缘捕获右向拖动并调用 dismiss，恢复常见返回体验。
struct SwipeBackGesture: ViewModifier {
    let enabled: Bool
    let onBack: () -> Void
    @State private var dragOffset: CGFloat = 0
    @State private var isActive = false

    private let edgeWidth: CGFloat = 32
    private let triggerDistance: CGFloat = 76
    private let maximumDistance: CGFloat = 140

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                Color.clear
                    .frame(width: edgeWidth)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 24, coordinateSpace: .local)
                            .onChanged { value in
                                guard enabled, abs(value.translation.height) < abs(value.translation.width) * 0.65 else { return }
                                isActive = true
                                dragOffset = min(maximumDistance, max(0, value.translation.width))
                            }
                            .onEnded { value in
                                defer {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        dragOffset = 0
                                    }
                                    isActive = false
                                }
                                guard enabled, isActive, value.translation.width >= triggerDistance else { return }
                                onBack()
                            }
                    )
            }
            .overlay(alignment: .leading) {
                if enabled, isActive, dragOffset > 4 {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppTheme.text(.dark))
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial, in: Circle())
                        .offset(x: -17 + dragOffset * 0.42)
                        .opacity(min(1, dragOffset / triggerDistance))
                        .allowsHitTesting(false)
                        .animation(.easeOut(duration: 0.12), value: dragOffset)
                }
            }
    }
}

/// 栞间 (KanJian) × iOS 26 Liquid Glass 极简墨白毛玻璃主题：
/// - 浅色：纸白画布 (#F7F7F9) + 纯白卡片 + 极简墨黑 (#17181C) + 悬浮毛玻璃胶囊与滚动边缘模糊
/// - 深色：墨黑画布 (#0E0F12) + 炭灰卡片 + 柔白文字 (#F5F5F7) + 烟熏毛玻璃胶囊
enum AppTheme {
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.055, green: 0.059, blue: 0.071)   // #0E0F12
            : Color(red: 0.969, green: 0.969, blue: 0.976)   // #F7F7F9
    }

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.106, green: 0.110, blue: 0.129)   // #1B1C21
            : Color.white
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.137, green: 0.141, blue: 0.165)   // #23242A
            : Color(red: 0.937, green: 0.937, blue: 0.949)   // #EFEFF2
    }

    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.961, green: 0.961, blue: 0.969)   // #F5F5F7
            : Color(red: 0.090, green: 0.094, blue: 0.110)   // #17181C
    }

    static func accentForeground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.067, green: 0.071, blue: 0.086)
            : Color.white
    }

    static func starAccent(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 1.0, green: 0.624, blue: 0.039)
            : Color(red: 0.95, green: 0.56, blue: 0.04)
    }

    static func text(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.961, green: 0.961, blue: 0.969)
            : Color(red: 0.090, green: 0.094, blue: 0.110)
    }

    static func textDim(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.549, green: 0.561, blue: 0.596)   // #8C8F98
            : Color(red: 0.490, green: 0.498, blue: 0.522)   // #7D7F85
    }

    static func stroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.06)
    }

    static func glassBorder(_ scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [Color.white.opacity(0.95), Color.black.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    /// 极轻柔的纸感底色（保持墨白干净，同时在玻璃后形成细腻层次）
    @ViewBuilder
    static func ambientBackground(_ scheme: ColorScheme) -> some View {
        ZStack {
            background(scheme)
            if scheme == .dark {
                RadialGradient(
                    colors: [Color.white.opacity(0.045), .clear],
                    center: .top,
                    startRadius: 10,
                    endRadius: 340
                )
            } else {
                LinearGradient(
                    colors: [Color.white, background(scheme)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
    }
}

/// 纸感实心卡片（iOS 原生列表质感）：接近不透明的表面 + 极细阴影，圆角 14。
/// 玻璃感只保留给浮层（Dock、搜索条、按钮、底部继续阅读条），内容卡片不透底。
struct PaperCardModifier: ViewModifier {
    let scheme: ColorScheme
    let cornerRadius: CGFloat

    private var surface: Color {
        scheme == .dark
            ? Color(red: 0.11, green: 0.11, blue: 0.122)   // #1C1C1F
            : Color.white.opacity(0.94)
    }

    func body(content: Content) -> some View {
        content
            .background(surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.30 : 0.05),
                radius: 4,
                x: 0,
                y: 2
            )
    }
}

/// 顶部 / 底部滚动边缘模糊过渡遮罩（参考栞间「滚动边缘模糊」）
struct ScrollEdgeFade: View {
    @Environment(\.colorScheme) private var scheme
    let edge: VerticalEdge
    var height: CGFloat = 88

    var body: some View {
        let base = AppTheme.background(scheme)
        LinearGradient(
            colors: edge == .top
                ? [base.opacity(0.92), base.opacity(0.55), base.opacity(0)]
                : [base.opacity(0), base.opacity(0.65), base.opacity(0.96)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .allowsHitTesting(false)
    }
}

/// iOS 16 兼容的清透液态玻璃：低不透明度填充 + 高光描边 + 内高光 + 背景折射。
struct LiquidGlassPanel: ViewModifier {
    let scheme: ColorScheme
    let cornerRadius: CGFloat

    private var fillColor: Color {
        scheme == .dark
            ? Color.white.opacity(0.07)
            : Color.white.opacity(0.34)
    }

    private var strokeColor: Color {
        scheme == .dark
            ? Color.white.opacity(0.16)
            : Color.white.opacity(0.62)
    }

    private var topHighlight: Color {
        scheme == .dark
            ? Color.white.opacity(0.14)
            : Color.white.opacity(0.85)
    }

    private var bottomHighlight: Color {
        scheme == .dark
            ? Color.white.opacity(0.04)
            : Color.white.opacity(0.18)
    }

    func body(content: Content) -> some View {
        content
            .background(fillColor, in: shape)
            .overlay(
                shape
                    .strokeBorder(strokeColor, lineWidth: 1)
            )
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(LinearGradient(
                        colors: [topHighlight, .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(height: 1)
                    .frame(maxWidth: .infinity)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(LinearGradient(
                        colors: [.clear, bottomHighlight],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(height: 1)
                    .frame(maxWidth: .infinity)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.28 : 0.06),
                radius: 18,
                x: 0,
                y: 10
            )
            .background(.ultraThinMaterial, in: shape)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }
}

/// 无彩色背景光晕，用于让玻璃材质能透出背景层次。
struct GlassAmbientOrb: View {
    let scheme: ColorScheme
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [
                        scheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.78),
                        .clear,
                    ],
                    center: .center,
                    startRadius: 0,
                    endRadius: size * 0.5
                )
            )
            .frame(width: size, height: size)
            .blur(radius: 36)
            .allowsHitTesting(false)
    }
}

extension View {
    func liquidGlassPanel(_ scheme: ColorScheme, cornerRadius: CGFloat) -> some View {
        modifier(LiquidGlassPanel(scheme: scheme, cornerRadius: cornerRadius))
    }

    func paperCard(_ scheme: ColorScheme, cornerRadius: CGFloat = 14) -> some View {
        modifier(PaperCardModifier(scheme: scheme, cornerRadius: cornerRadius))
    }

    func swipeBack(enabled: Bool = true, onBack: @escaping () -> Void) -> some View {
        modifier(SwipeBackGesture(enabled: enabled, onBack: onBack))
    }

    /// 悬浮液态玻璃胶囊（用于底栏、顶部按钮、搜索条等）
    func liquidGlassPill(_ scheme: ColorScheme) -> some View {
        self
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(AppTheme.glassBorder(scheme), lineWidth: 0.6)
            )
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.30 : 0.07),
                radius: 8,
                x: 0,
                y: 3
            )
    }

    /// 悬浮液态玻璃圆形按钮（用于返回、更多、独立搜索圆钮）
    func liquidGlassCircle(_ scheme: ColorScheme) -> some View {
        self
            .background(.ultraThinMaterial, in: Circle())
            .overlay(
                Circle()
                    .stroke(AppTheme.glassBorder(scheme), lineWidth: 0.6)
            )
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.30 : 0.07),
                radius: 8,
                x: 0,
                y: 3
            )
    }

    /// 玻璃圆角卡片（用于列表容器、详情底栏、历史/下载卡片）
    func glassCard(_ scheme: ColorScheme, cornerRadius: CGFloat = 16) -> some View {
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(AppTheme.glassBorder(scheme), lineWidth: 0.5)
            )
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.30 : 0.05),
                radius: 8,
                x: 0,
                y: 3
            )
    }

    /// 轻量毛玻璃胶囊（用于标签与次级操作）
    func glassPill(_ scheme: ColorScheme) -> some View {
        self
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(AppTheme.glassBorder(scheme), lineWidth: 0.5)
            )
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.30 : 0.07),
                radius: 8,
                x: 0,
                y: 3
            )
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

func formatBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter.string(fromByteCount: bytes)
}
