import SwiftUI

/// Siri 风格的整屏边缘流光：宽而柔的多彩光带，沿屏幕边缘缓慢流动。
struct SiriEdgeGlowView: View {
    let level: CGFloat
    let phase: VoiceSessionController.Phase

    private let colors: [Color] = [
        Color(red: 1.00, green: 0.32, blue: 0.46),
        Color(red: 0.96, green: 0.40, blue: 0.92),
        Color(red: 0.48, green: 0.42, blue: 1.00),
        Color(red: 0.30, green: 0.80, blue: 1.00),
        Color(red: 0.42, green: 1.00, blue: 0.76),
        Color(red: 1.00, green: 0.86, blue: 0.36),
        Color(red: 1.00, green: 0.52, blue: 0.26),
        Color(red: 1.00, green: 0.32, blue: 0.46)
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
                    RoundedRectangle(cornerRadius: 46, style: .continuous)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees)
                            ),
                            lineWidth: 28
                        )
                        .blur(radius: 30)
                        .opacity(active ? breath : 0)

                    // 中层：更亮的光带
                    RoundedRectangle(cornerRadius: 46, style: .continuous)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees + 14)
                            ),
                            lineWidth: 10
                        )
                        .blur(radius: 11)
                        .opacity(active ? 0.75 + boost : 0)

                    // 内层：细亮线
                    RoundedRectangle(cornerRadius: 46, style: .continuous)
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees + 24)
                            ),
                            lineWidth: 1.5
                        )
                        .blur(radius: 1.2)
                        .opacity(active ? 0.9 : 0)
                }
                .padding(3)
                .scaleEffect(1 + min(0.012, level * 0.02))
                .hueRotation(.degrees(sin(time * 0.4) * 8))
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
