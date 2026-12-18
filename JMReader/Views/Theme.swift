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

/// 统一的黑白灰玻璃主题。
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
        accent(scheme)
    }

    static func text(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.961, green: 0.961, blue: 0.969)
            : Color(red: 0.090, green: 0.094, blue: 0.110)
    }

    static func textDim(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(white: 0.75)
            : Color(white: 0.34)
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

    static func ambientBackground(_ scheme: ColorScheme) -> some View {
        ZStack {
            background(scheme)
            RadialGradient(colors: [Color.primary.opacity(scheme == .dark ? 0.12 : 0.085), .clear],
                           center: UnitPoint(x: 0.95, y: 0.16), startRadius: 0, endRadius: 300)
            RadialGradient(colors: [Color.primary.opacity(0.07), .clear],
                           center: UnitPoint(x: 0.03, y: 0.72), startRadius: 0, endRadius: 260)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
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

/// 把材质和阴影放在内容后面，文字、图片和点击区域不参与模糊。
private struct GlassSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let scheme: ColorScheme
    let radius: CGFloat
    let selected: Bool

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    var body: some View {
        Group {
            if reduceTransparency {
                shape.fill(selected ? AppTheme.accent(scheme) : AppTheme.surface(scheme))
            } else if selected {
                shape.fill(AppTheme.accent(scheme).opacity(0.91))
                    .background(.ultraThinMaterial, in: shape)
            } else {
                material
            }
        }
        .overlay {
            shape.strokeBorder(AppTheme.glassBorder(scheme), lineWidth: 0.9)
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.18 : 0.055),
                radius: radius >= 20 && radius < 100 ? 10 : 4, y: 2)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var material: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            legacyMaterial
        }
        #else
        legacyMaterial
        #endif
    }

    private var legacyMaterial: some View {
        shape.fill(.ultraThinMaterial)
            .overlay {
                shape.fill(LinearGradient(
                    colors: [Color.white.opacity(scheme == .dark ? 0.11 : 0.34),
                             Color.white.opacity(scheme == .dark ? 0.025 : 0.09),
                             Color.white.opacity(scheme == .dark ? 0.06 : 0.20)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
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
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(AppTheme.text(scheme))
                .frame(width: 40, height: 40)
                .liquidGlassCircle(scheme)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(GlassPressStyle())
        .accessibilityLabel("返回")
        .accessibilityIdentifier("navigation.back")
    }
}

struct GlassPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.83),
                       value: configuration.isPressed)
    }
}

extension View {
    func liquidGlassPanel(_ scheme: ColorScheme, cornerRadius: CGFloat) -> some View {
        background(GlassSurface(scheme: scheme, radius: cornerRadius, selected: false))
    }

    func swipeBack(enabled: Bool = true, onBack: @escaping () -> Void) -> some View {
        modifier(SwipeBackGesture(enabled: enabled, onBack: onBack))
    }

    func glassChoice(_ scheme: ColorScheme, selected: Bool) -> some View {
        background(GlassSurface(scheme: scheme, radius: 999, selected: selected))
    }

    func liquidGlassPill(_ scheme: ColorScheme) -> some View { glassChoice(scheme, selected: false) }
    func liquidGlassCircle(_ scheme: ColorScheme) -> some View { liquidGlassPill(scheme) }
    func glassPill(_ scheme: ColorScheme) -> some View { liquidGlassPill(scheme) }

    func glassCard(_ scheme: ColorScheme, cornerRadius: CGFloat = 20) -> some View {
        liquidGlassPanel(scheme, cornerRadius: cornerRadius)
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
