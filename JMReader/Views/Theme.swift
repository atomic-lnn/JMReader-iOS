import SwiftUI
import UniformTypeIdentifiers

/// 自定义右滑返回手势。项目隐藏了系统导航栏，NavigationStack 的默认右滑返回被禁用；
/// 这个 ViewModifier 在页面左缘捕获右向拖动并调用 dismiss，恢复常见返回体验。
struct SwipeBackGesture: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let enabled: Bool
    let onBack: () -> Void
    @State private var dragOffset: CGFloat = 0
    @State private var isActive = false

    private let edgeWidth: CGFloat = 32
    private let triggerDistance: CGFloat = 76
    private let maximumDistance: CGFloat = 140

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: 24, coordinateSpace: .global)
                    .onChanged { value in
                        guard enabled, value.translation.width > 0,
                              value.startLocation.x <= edgeWidth,
                              abs(value.translation.height) < abs(value.translation.width) * 0.65 else { return }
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
            .overlay(alignment: .leading) {
                if enabled, isActive, dragOffset > 4 {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AppTheme.text(scheme))
                        .frame(width: 38, height: 38)
                        .liquidGlassCircle(scheme, interactive: false)
                        .offset(x: -17 + dragOffset * 0.42)
                        .opacity(min(1, dragOffset / triggerDistance))
                        .allowsHitTesting(false)
                        .animation(.easeOut(duration: 0.12), value: dragOffset)
                }
            }
    }
}

/// 统一的黑白灰纸墨主题 + iOS 26 原生 Liquid Glass 悬浮层规范。
enum AppTheme {
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.055, green: 0.059, blue: 0.071)   // #0E0F12
            : Color(red: 0.914, green: 0.910, blue: 0.898)   // #E9E8E5 柔纸浅灰（护眼不刺眼，且衬托液态玻璃高光）
    }

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.110, green: 0.114, blue: 0.133)   // #1C1D22
            : Color(red: 0.953, green: 0.949, blue: 0.941)   // #F3F2F0 柔和纸白卡片（非刺眼纯白）
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.145, green: 0.149, blue: 0.173)   // #25262C
            : Color(red: 0.875, green: 0.871, blue: 0.859)   // #DFDEDB
    }

    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.961, green: 0.961, blue: 0.969)   // #F5F5F7
            : Color(red: 0.125, green: 0.129, blue: 0.145)   // #202125
    }

    static func accentForeground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.067, green: 0.071, blue: 0.086)
            : Color(red: 0.965, green: 0.961, blue: 0.953)
    }

    /// 开关（Toggle）开启态轨道色：浅色延续纸墨深黑，深色使用低饱和冷钛灰，
    /// 保持全站黑白灰极简统一感，同时与白色滑块和深灰关闭态均有清晰反差。
    static func toggleTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.44, green: 0.47, blue: 0.54)   // #70788A 冷钛灰
            : Color(red: 0.18, green: 0.19, blue: 0.22)
    }

    static func starAccent(_ scheme: ColorScheme) -> Color {
        accent(scheme)
    }

    static func text(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.961, green: 0.961, blue: 0.969)
            : Color(red: 0.125, green: 0.129, blue: 0.145)
    }

    static func textDim(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(white: 0.72)
            : Color(red: 0.39, green: 0.39, blue: 0.41)
    }

    static func stroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.06)
    }

    /// 降级方案（iOS 16-18）的菲涅尔玻璃边缘高光：上缘更亮、下缘轻柔收光。
    static func legacyGlassRim(_ scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.34),
                    Color.white.opacity(0.10),
                    Color.white.opacity(0.05),
                    Color.white.opacity(0.18),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.96),
                    Color.white.opacity(0.42),
                    Color.black.opacity(0.06),
                    Color.white.opacity(0.68),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    static func ambientBackground(_ scheme: ColorScheme) -> some View {
        ZStack {
            background(scheme)
            RadialGradient(
                colors: [
                    (scheme == .dark ? Color(red: 0.24, green: 0.28, blue: 0.38) : Color(red: 0.72, green: 0.75, blue: 0.80))
                        .opacity(scheme == .dark ? 0.16 : 0.22),
                    .clear,
                ],
                center: UnitPoint(x: 0.92, y: 0.10),
                startRadius: 0,
                endRadius: 340
            )
            RadialGradient(
                colors: [
                    (scheme == .dark ? Color(red: 0.28, green: 0.24, blue: 0.34) : Color(red: 0.80, green: 0.77, blue: 0.73))
                        .opacity(scheme == .dark ? 0.11 : 0.22),
                    .clear,
                ],
                center: UnitPoint(x: 0.06, y: 0.78),
                startRadius: 0,
                endRadius: 300
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// 顶部 / 底部轻柔边缘过渡：保留背后彩色封面透射到液态玻璃，不再用高不透明纯色挡住折射。
struct ScrollEdgeFade: View {
    @Environment(\.colorScheme) private var scheme
    let edge: VerticalEdge
    var height: CGFloat = 68

    var body: some View {
        let base = AppTheme.background(scheme)
        let peakOpacity: Double = {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                return scheme == .dark ? 0.42 : 0.36
            }
            #endif
            return scheme == .dark ? 0.62 : 0.56
        }()
        let midOpacity = peakOpacity * 0.45

        LinearGradient(
            colors: edge == .top
                ? [base.opacity(peakOpacity), base.opacity(midOpacity), base.opacity(0)]
                : [base.opacity(0), base.opacity(midOpacity), base.opacity(peakOpacity)],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .allowsHitTesting(false)
    }
}

/// 将相邻的 Liquid Glass 悬浮控件放进同一个 GlassEffectContainer，实现 iOS 26 原生融合与形变。
struct GlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

/// 悬浮液态玻璃修饰器：
/// - iOS 26+（Xcode 26 / Swift 6.2+）：直接将原生 `.glassEffect(...)` 作用在内容视图上，保留真实镜面折射、边缘高光与触摸弹性交互，不叠额外硬边框与假阴影。
/// - iOS 16–18：多层次光学玻璃降级（ultraThinMaterial + 顶部内高光 + 菲涅尔描边 + 轻柔投影）。
private struct LiquidGlassModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let scheme: ColorScheme
    let shape: S
    let selected: Bool
    let interactive: Bool
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if reduceTransparency {
                content.background(
                    shape.fill(selected ? AppTheme.accent(scheme) : AppTheme.surface(scheme))
                        .overlay(shape.strokeBorder(AppTheme.stroke(scheme), lineWidth: 0.6))
                )
            } else {
                content.glassEffect(nativeGlass, in: shape)
            }
        } else {
            legacyBody(content)
        }
        #else
        legacyBody(content)
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private var nativeGlass: Glass {
        var glass: Glass = .regular
        if let tint {
            glass = glass.tint(tint)
        } else if selected {
            glass = glass.tint(AppTheme.accent(scheme))
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
    #endif

    @ViewBuilder
    private func legacyBody(_ content: Content) -> some View {
        content.background {
            Group {
                if reduceTransparency {
                    shape.fill(selected ? AppTheme.accent(scheme) : AppTheme.surface(scheme))
                } else if selected {
                    shape.fill((tint ?? AppTheme.accent(scheme)).opacity(0.92))
                        .background(.ultraThinMaterial, in: shape)
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay {
                            shape.fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(scheme == .dark ? 0.16 : 0.48),
                                        Color.white.opacity(scheme == .dark ? 0.03 : 0.10),
                                        Color.white.opacity(scheme == .dark ? 0.07 : 0.22),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        }
                }
            }
            .overlay {
                shape.strokeBorder(AppTheme.legacyGlassRim(scheme), lineWidth: 0.8)
            }
            .shadow(
                color: .black.opacity(scheme == .dark ? 0.26 : 0.08),
                radius: 10,
                y: 4
            )
            .allowsHitTesting(false)
        }
    }
}

/// 内容层卡片表面（遵循 Apple iOS 26 HIG：内容卡片保持干净克制，让悬浮其上的 Liquid Glass 控件形成鲜明层级与通透折射）。
private struct ContentSurfaceCardModifier: ViewModifier {
    let scheme: ColorScheme
    let cornerRadius: CGFloat

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content.background {
            shape
                .fill(AppTheme.surface(scheme).opacity(scheme == .dark ? 0.92 : 0.96))
                .overlay {
                    shape.strokeBorder(
                        scheme == .dark
                            ? Color.white.opacity(0.08)
                            : Color.black.opacity(0.05),
                        lineWidth: 0.6
                    )
                }
                .shadow(
                    color: .black.opacity(scheme == .dark ? 0.20 : 0.045),
                    radius: 8,
                    y: 2
                )
                .allowsHitTesting(false)
        }
    }
}

struct GlassBackButton: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    var action: (() -> Void)? = nil

    var body: some View {
        Button {
            if let action {
                action()
            } else {
                dismiss()
            }
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(AppTheme.text(scheme))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .liquidGlassButtonStyle()
        .liquidGlassCircle(scheme)
        .accessibilityLabel("返回")
        .accessibilityIdentifier("navigation.back")
    }
}

/// 专用于 Liquid Glass 控件的按钮样式：
/// iOS 26+ 交由系统 `.glassEffect(...interactive())` 原生呈现液体形变与高光扩散，不叠加额外的变暗/缩放干扰；
/// iOS 16–18 保持弹性按压反馈。
struct LiquidGlassButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            configuration.label
        } else {
            legacyBody(configuration)
        }
        #else
        legacyBody(configuration)
        #endif
    }

    private func legacyBody(_ configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(
                reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.80),
                value: configuration.isPressed
            )
    }
}

/// 用于非玻璃卡片与导航链接的轻柔按压反馈。
struct GlassPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.86 : 1)
            .animation(
                reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.83),
                value: configuration.isPressed
            )
    }
}

extension View {
    /// 悬浮液态玻璃面板（阅读器顶底栏、浮层面板、锁定卡等浮于内容之上的容器）
    func liquidGlassPanel(_ scheme: ColorScheme, cornerRadius: CGFloat, interactive: Bool = false) -> some View {
        modifier(
            LiquidGlassModifier(
                scheme: scheme,
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                selected: false,
                interactive: interactive,
                tint: nil
            )
        )
    }

    /// 悬浮液态玻璃胶囊（Dock、返回条、悬浮操作条、加载更多按钮等）
    func liquidGlassPill(_ scheme: ColorScheme, interactive: Bool = true) -> some View {
        modifier(
            LiquidGlassModifier(
                scheme: scheme,
                shape: Capsule(),
                selected: false,
                interactive: interactive,
                tint: nil
            )
        )
    }

    /// 悬浮液态玻璃圆形按钮（返回、筛选、更多、独立搜索圆钮）
    func liquidGlassCircle(_ scheme: ColorScheme, interactive: Bool = true, selected: Bool = false) -> some View {
        modifier(
            LiquidGlassModifier(
                scheme: scheme,
                shape: Circle(),
                selected: selected,
                interactive: interactive,
                tint: nil
            )
        )
    }

    /// 悬浮液态玻璃可选胶囊（支持选中态原生着色折射）
    func glassChoice(_ scheme: ColorScheme, selected: Bool, interactive: Bool = true) -> some View {
        modifier(
            LiquidGlassModifier(
                scheme: scheme,
                shape: Capsule(),
                selected: selected,
                interactive: interactive,
                tint: nil
            )
        )
    }

    func glassPill(_ scheme: ColorScheme, interactive: Bool = true) -> some View {
        liquidGlassPill(scheme, interactive: interactive)
    }

    /// 内容层干净卡片（设置分组、章节目录卡、历史/作者行、输入框等）
    func contentCard(_ scheme: ColorScheme, cornerRadius: CGFloat = 20) -> some View {
        modifier(ContentSurfaceCardModifier(scheme: scheme, cornerRadius: cornerRadius))
    }

    /// 兼容旧调用点：内容卡片统一走干净表面层，避免过度玻璃化破坏悬浮层层次
    func glassCard(_ scheme: ColorScheme, cornerRadius: CGFloat = 20) -> some View {
        contentCard(scheme, cornerRadius: cornerRadius)
    }

    /// iOS 26 原生滚动边缘柔化效果，让封面平滑流进悬浮液态玻璃背后
    @ViewBuilder
    func liquidScrollEdge() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// iOS 26 原生 Liquid Glass 形态融合 ID
    @ViewBuilder
    func glassMorphID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// 专用于 Liquid Glass 按钮：iOS 26+ 使用原生 `.plain` 避免自定义 ButtonStyle 与 `.glassEffect(.interactive())` 抢夺点击；iOS 16–18 使用弹性按压反馈。
    @ViewBuilder
    func liquidGlassButtonStyle() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.buttonStyle(.plain)
        } else {
            self.buttonStyle(LiquidGlassButtonStyle())
        }
        #else
        self.buttonStyle(LiquidGlassButtonStyle())
        #endif
    }

    func swipeBack(enabled: Bool = true, onBack: @escaping () -> Void) -> some View {
        modifier(SwipeBackGesture(enabled: enabled, onBack: onBack))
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
