import SwiftUI

enum AgentPalette {
    static let gradients: [[Color]] = [
        [Color(red: 0.18, green: 0.18, blue: 0.20), Color(red: 0.34, green: 0.34, blue: 0.37)],
        [Color(red: 0.27, green: 0.25, blue: 0.23), Color(red: 0.45, green: 0.42, blue: 0.38)],
        [Color(red: 0.20, green: 0.23, blue: 0.25), Color(red: 0.36, green: 0.41, blue: 0.44)],
        [Color(red: 0.34, green: 0.29, blue: 0.22), Color(red: 0.51, green: 0.45, blue: 0.33)],
        [Color(red: 0.28, green: 0.22, blue: 0.27), Color(red: 0.45, green: 0.36, blue: 0.43)],
        [Color(red: 0.22, green: 0.28, blue: 0.24), Color(red: 0.38, green: 0.46, blue: 0.40)],
        [Color(red: 0.24, green: 0.25, blue: 0.28), Color(red: 0.40, green: 0.42, blue: 0.46)],
        [Color(red: 0.30, green: 0.24, blue: 0.24), Color(red: 0.48, green: 0.38, blue: 0.37)]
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
