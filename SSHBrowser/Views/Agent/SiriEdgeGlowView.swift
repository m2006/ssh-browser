import SwiftUI

/// Siri 风格的整屏边缘流光：宽而柔的多彩光带，沿屏幕边缘缓慢流动。
struct SiriEdgeGlowView: View {
    let level: CGFloat
    let phase: VoiceSessionController.Phase

    private let colors: [Color] = [
        Color(red: 0.42, green: 0.88, blue: 1.00),
        Color(red: 0.52, green: 0.62, blue: 1.00),
        Color(red: 0.78, green: 0.55, blue: 1.00),
        Color(red: 1.00, green: 0.58, blue: 0.82),
        Color(red: 1.00, green: 0.74, blue: 0.52),
        Color(red: 0.62, green: 1.00, blue: 0.78),
        Color(red: 0.42, green: 0.88, blue: 1.00)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let speaking = phase == .speaking
            let speed = speaking ? 100.0 : 45.0
            let degrees = time * speed
            let breath = 0.55 + 0.28 * (0.5 + 0.5 * sin(time * 1.55))
            let boost = min(0.25, level * 0.6)
            let active = isActive
            let hue = speaking ? sin(time * 1.3) * 120 : sin(time * 0.25) * 8

            ZStack {
                // 极轻的压暗，白底页面也能看到光，但不把页面染红。
                Color.black.opacity(active ? 0.025 : 0)

                // 外层柔光：只贴边，不往页面里铺。
                Rectangle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: colors),
                            center: .center,
                            angle: .degrees(degrees)
                        ),
                        lineWidth: 16
                    )
                    .blur(radius: 18)
                    .opacity(active ? 0.22 * breath : 0)

                // 中层光带
                Rectangle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: colors),
                            center: .center,
                            angle: .degrees(degrees + 18)
                        ),
                        lineWidth: 5
                    )
                    .blur(radius: 6)
                    .opacity(active ? 0.65 + boost : 0)

                // 细亮线
                Rectangle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(colors: colors),
                            center: .center,
                            angle: .degrees(degrees + 30)
                        ),
                        lineWidth: 1.6
                    )
                    .blur(radius: 0.7)
                    .opacity(active ? 0.95 : 0)
            }
            .hueRotation(.degrees(hue))
            .animation(.easeInOut(duration: 0.4), value: phase)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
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
