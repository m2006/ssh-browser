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
            let speaking = phase == .speaking
            let speed = speaking ? 120.0 : 58.0
            let degrees = time * speed
            let breath = 0.58 + 0.30 * (0.5 + 0.5 * sin(time * 1.7))
            let boost = min(0.35, level * 0.8)
            let active = isActive
            let hue = speaking ? sin(time * 1.4) * 150 : sin(time * 0.3) * 10
            let thickness = 30 + min(10, level * 14)

            ZStack {
                Color.black.opacity(active ? 0.06 : 0)

                ZStack {
                    Rectangle()
                        .strokeBorder(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees)
                            ),
                            lineWidth: thickness
                        )
                        .blur(radius: 32)
                        .opacity(active ? breath : 0)

                    Rectangle()
                        .strokeBorder(
                            AngularGradient(
                                gradient: Gradient(colors: Array(colors.reversed())),
                                center: .center,
                                angle: .degrees(-degrees * 0.7 + 48)
                            ),
                            lineWidth: max(16, thickness * 0.7)
                        )
                        .blur(radius: 20)
                        .opacity(active ? 0.45 : 0)

                    Rectangle()
                        .strokeBorder(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees + 14)
                            ),
                            lineWidth: 12
                        )
                        .blur(radius: 10)
                        .opacity(active ? 0.85 + boost : 0)

                    Rectangle()
                        .strokeBorder(
                            AngularGradient(
                                gradient: Gradient(colors: colors),
                                center: .center,
                                angle: .degrees(degrees + 24)
                            ),
                            lineWidth: 2
                        )
                        .blur(radius: 1.2)
                        .opacity(active ? 0.95 : 0)
                }
                .hueRotation(.degrees(hue))
            }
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
