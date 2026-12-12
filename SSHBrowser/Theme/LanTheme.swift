import SwiftUI

enum LanTheme {
    /// Soft system blue for links/progress — not neon green.
    static let accent = Color.accentColor
    static let danger = Color.red

    static func backgroundColors(_ scheme: ColorScheme) -> [Color] {
        if scheme == .dark {
            return [
                Color(red: 0.035, green: 0.045, blue: 0.075),
                Color(red: 0.070, green: 0.090, blue: 0.150),
                Color(red: 0.055, green: 0.070, blue: 0.115)
            ]
        }
        return [
            Color(red: 0.975, green: 0.982, blue: 1.000),
            Color(red: 0.925, green: 0.945, blue: 0.985),
            Color(red: 0.950, green: 0.965, blue: 0.995)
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

    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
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
                    LanTheme.accent.opacity(scheme == .dark ? 0.10 : 0.055),
                    Color.clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 430
            )
            RadialGradient(
                colors: [
                    Color.purple.opacity(scheme == .dark ? 0.075 : 0.045),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 380
            )
            RadialGradient(
                colors: [
                    Color.teal.opacity(scheme == .dark ? 0.06 : 0.035),
                    Color.clear
                ],
                center: .bottomLeading,
                startRadius: 0,
                endRadius: 360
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
