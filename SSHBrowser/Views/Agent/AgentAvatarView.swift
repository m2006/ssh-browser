import SwiftUI

enum AgentPalette {
    static let gradients: [[Color]] = [
        [Color(red: 0.15, green: 0.42, blue: 0.95), Color(red: 0.35, green: 0.68, blue: 1.0)],
        [Color(red: 0.06, green: 0.56, blue: 0.55), Color(red: 0.20, green: 0.80, blue: 0.68)],
        [Color(red: 0.28, green: 0.32, blue: 0.78), Color(red: 0.52, green: 0.42, blue: 0.95)],
        [Color(red: 0.76, green: 0.42, blue: 0.16), Color(red: 0.95, green: 0.63, blue: 0.30)],
        [Color(red: 0.62, green: 0.22, blue: 0.52), Color(red: 0.86, green: 0.38, blue: 0.58)],
        [Color(red: 0.16, green: 0.52, blue: 0.36), Color(red: 0.36, green: 0.74, blue: 0.50)],
        [Color(red: 0.18, green: 0.24, blue: 0.33), Color(red: 0.40, green: 0.48, blue: 0.58)],
        [Color(red: 0.62, green: 0.18, blue: 0.20), Color(red: 0.90, green: 0.36, blue: 0.32)]
    ]

    static func gradient(_ index: Int) -> LinearGradient {
        let colors = gradients[abs(index) % gradients.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func swatch(_ index: Int) -> LinearGradient {
        gradient(index)
    }
}

/// 统一的人格头像：渐变圆底 + SF Symbol，不再使用 emoji。
struct AgentAvatarView: View {
    let profile: AgentProfile
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            Circle()
                .fill(AgentPalette.gradient(profile.paletteIndex))
            Circle()
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
            Image(systemName: profile.symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
