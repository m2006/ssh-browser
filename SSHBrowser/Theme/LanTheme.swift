import SwiftUI

enum LanTheme {
    /// Soft system blue for links/progress — not neon green.
    /// 不用系统蓝：用主文字色做单色强调，避免「AI 蓝」。
    static let accent = Color.primary
    static let danger = Color.red
    /// 开关打开时的颜色：柔和绿色，不再用纯白或系统蓝。
    static let toggleOn = Color(red: 0.30, green: 0.74, blue: 0.52)
    static let controlTint = toggleOn

    static func backgroundColors(_ scheme: ColorScheme) -> [Color] {
        if scheme == .dark {
            return [
                Color(red: 0.035, green: 0.035, blue: 0.040),
                Color(red: 0.075, green: 0.075, blue: 0.082),
                Color(red: 0.050, green: 0.050, blue: 0.056)
            ]
        }
        return [
            Color(red: 0.975, green: 0.975, blue: 0.978),
            Color(red: 0.925, green: 0.925, blue: 0.930),
            Color(red: 0.955, green: 0.955, blue: 0.958)
        ]
    }

    static func background(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: backgroundColors(scheme),
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.78)
    }

    static func elevated(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.white.opacity(0.95)
    }

    static func separator(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
    }

    static func chip(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
    }

    static func userBubble(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.105) : Color.black.opacity(0.055)
    }

    static func userBubbleText(_ scheme: ColorScheme) -> Color {
        Color.primary
    }

    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
    }

    /// 顶栏 / 底栏：和页面背景同一套石墨色，避免深色下「上方纯黑、下方渐变」。
    static func chrome(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.045, green: 0.045, blue: 0.050)
            : Color(red: 0.965, green: 0.965, blue: 0.968)
    }
}

/// 全局背景：深色带一点蓝紫，浅色是柔和冷白，替代各页面的纯黑。
struct LanBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LanTheme.background(scheme)
            RadialGradient(
                colors: [
                    Color.white.opacity(scheme == .dark ? 0.035 : 0.0),
                    Color.clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 430
            )
        }
        .ignoresSafeArea()
    }
}

extension View {
    func lanPageBackground() -> some View {
        background(LanBackground())
    }

    func lanFormBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(LanBackground())
    }
}

struct ToolbarGlass: ViewModifier {
    var radius: CGFloat = 16

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                content.background {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                }
            }
        }
    }
}

struct CapsuleFieldGlass: ViewModifier {
    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: Capsule())
            } else {
                content.background {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
        }
    }
}

extension View {
    func toolbarGlass(radius: CGFloat = 16) -> some View {
        modifier(ToolbarGlass(radius: radius))
    }

    func capsuleFieldGlass() -> some View {
        modifier(CapsuleFieldGlass())
    }
}
