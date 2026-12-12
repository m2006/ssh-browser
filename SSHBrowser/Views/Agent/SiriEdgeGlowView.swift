import SwiftUI

/// Siri 风格的整屏边缘流光：宽而柔的多彩光带，沿屏幕边缘缓慢流动。
struct SiriEdgeGlowView: View {
    let level: CGFloat
    let phase: VoiceSessionController.Phase

    private let colors: [Color] = [
        Color(red: 1.00, green: 0.24, blue: 0.36),
        Color(red: 1.00, green: 0.52, blue: 0.20),
        Color(red: 1.00, green: 0.86, blue: 0.30),
        Color(red: 0.42, green: 1.00, blue: 0.52),
        Color(red: 0.25, green: 0.92, blue: 0.95),
        Color(red: 0.30, green: 0.55, blue: 1.00),
        Color(red: 0.62, green: 0.38, blue: 1.00),
        Color(red: 1.00, green: 0.35, blue: 0.85),
        Color(red: 1.00, green: 0.24, blue: 0.36)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let degrees = time * 52
            let breath = 0.62 + 0.20 * sin(time * 1.7)
            let boost = min(0.35, level * 0.8)
            let active = isActive

            ZStack {
                Color.black.opacity(active ? 0.10 : 0)

                ZStack {
                    // 外层：大面积柔光
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees)
                            ),
                            lineWidth: 34
                        )
                        .blur(radius: 34)
                        .opacity(active ? breath : 0)

                    // 第二层反向色彩，制造混色而不是单一蓝
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: Array(colors.reversed())),
                                center: .center,
                                angle: .degrees(-degrees * 0.7 + 48)
                            ),
                            lineWidth: 24
                        )
                        .blur(radius: 24)
                        .opacity(active ? 0.5 : 0)

                    // 中层：更亮的光带
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees + 14)
                            ),
                            lineWidth: 14
                        )
                        .blur(radius: 13)
                        .opacity(active ? 0.82 + boost : 0)

                    // 内层：细亮线
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees + 24)
                            ),
                            lineWidth: 3
                        )
                        .blur(radius: 2)
                        .opacity(active ? 0.95 : 0)
                }
                .padding(3)
                .scaleEffect(1 + min(0.012, level * 0.02))
                .hueRotation(.degrees(sin(time * 0.4) * 14))
            }
            .animation(.easeInOut(duration: 0.5), value: phase)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private var isActive: Bool {
        switch phase {
        case .listening, .thinking, .speaking:
            return true
        case .idle, .failed:
            return false
        }
    }
}
