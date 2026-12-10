import SwiftUI

enum LanTheme {
    static let bg = Color(red: 0.035, green: 0.043, blue: 0.067)
    static let bgRaised = Color(red: 0.067, green: 0.082, blue: 0.118)
    static let card = Color(red: 0.102, green: 0.122, blue: 0.173)
    static let stroke = Color.white.opacity(0.08)
    static let text = Color(red: 0.945, green: 0.957, blue: 0.980)
    static let secondary = Color(red: 0.655, green: 0.710, blue: 0.780)
    static let tertiary = Color(red: 0.455, green: 0.510, blue: 0.588)
    static let accent = Color(red: 0.275, green: 0.878, blue: 0.769)
    static let accentInk = Color(red: 0.035, green: 0.090, blue: 0.086)
    static let danger = Color(red: 1.0, green: 0.482, blue: 0.447)
}

struct LanBackground: ViewModifier {
    func body(content: Content) -> some View {
        ZStack {
            LanTheme.bg.ignoresSafeArea()
            Circle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 340, height: 340)
                .blur(radius: 90)
                .offset(x: -120, y: -360)
                .allowsHitTesting(false)
            Circle()
                .fill(LanTheme.accent.opacity(0.22))
                .frame(width: 320, height: 320)
                .blur(radius: 80)
                .offset(x: 150, y: -300)
                .allowsHitTesting(false)
            Ellipse()
                .fill(LanTheme.accent.opacity(0.08))
                .frame(width: 420, height: 220)
                .blur(radius: 70)
                .offset(y: 360)
                .allowsHitTesting(false)
            content
        }
    }
}

private struct LegacyGlassShape: View {
    var radius: CGFloat
    var fillOpacity: Double

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.white.opacity(fillOpacity))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.42),
                                Color.white.opacity(0.10),
                                Color.white.opacity(0.04)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.18), Color.white.opacity(0)],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
                    .frame(height: max(18, radius))
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .allowsHitTesting(false)
            }
    }
}

private struct LiquidGlassSurface: ViewModifier {
    var radius: CGFloat
    var interactive: Bool
    var tintAccent: Bool
    var elevated: Bool

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                liquid(content)
            } else {
                content.background {
                    LegacyGlassShape(radius: radius, fillOpacity: 0.05)
                }
            }
        }
        .shadow(color: elevated ? .black.opacity(0.22) : .clear, radius: elevated ? 16 : 0, y: elevated ? 8 : 0)
    }

    @available(iOS 26.0, *)
    @ViewBuilder
    private func liquid(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if tintAccent && interactive {
            content.glassEffect(.regular.tint(LanTheme.accent).interactive(), in: shape)
        } else if tintAccent {
            content.glassEffect(.regular.tint(LanTheme.accent), in: shape)
        } else if interactive {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

extension View {
    func lanScreen() -> some View { modifier(LanBackground()) }

    func lanCard(padding: CGFloat = 14, radius: CGFloat = 18) -> some View {
        self
            .padding(padding)
            .modifier(LiquidGlassSurface(radius: radius, interactive: false, tintAccent: false, elevated: true))
    }

    func lanGlassField(radius: CGFloat = 14) -> some View {
        self.modifier(LiquidGlassSurface(radius: radius, interactive: false, tintAccent: false, elevated: false))
    }

    func lanGlassPanel(radius: CGFloat = 16) -> some View {
        self.modifier(LiquidGlassSurface(radius: radius, interactive: false, tintAccent: false, elevated: false))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var enabled: Bool = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold, design: .rounded))
            .foregroundStyle(LanTheme.accentInk)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .modifier(LiquidGlassSurface(radius: 14, interactive: enabled, tintAccent: true, elevated: false))
            .opacity(enabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
    }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundStyle(LanTheme.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .modifier(LiquidGlassSurface(radius: 14, interactive: true, tintAccent: false, elevated: false))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(LanTheme.accent.opacity(configuration.isPressed ? 0.55 : 0.35), lineWidth: 1)
            )
    }
}
