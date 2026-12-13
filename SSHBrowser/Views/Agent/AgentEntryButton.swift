import SwiftUI
import UIKit

/// 顶栏 / 起始页的智能体入口。
/// 轻点聊天，长按语音；语音进行中时按钮周围呼吸，轻点打断，长按结束。
struct AgentEntryButton: View {
    enum Style {
        case toolbar
        case startPage(Color)
    }

    var style: Style = .toolbar
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.colorScheme) private var scheme
    @State private var suppressTap = false

    var body: some View {
        ZStack {
            if model.voiceActive {
                glow
                    .allowsHitTesting(false)
            }

            buttonSurface
            Image(systemName: model.voiceActive ? "waveform" : "water.waves")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(foreground)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onTapGesture {
            guard !suppressTap else { return }
            if model.voiceActive {
                model.voice.interrupt()
            } else {
                model.showAgent = true
            }
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            suppressTap = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if model.voiceActive {
                model.stopVoiceConversation()
            } else {
                model.startVoiceConversation()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                suppressTap = false
            }
        }
        .accessibilityLabel(model.voiceActive ? "语音对话进行中" : "智能体")
        .accessibilityHint(model.voiceActive ? "轻点打断，长按结束" : "轻点聊天，长按语音")
        .accessibilityAddTraits(.isButton)
    }

    private var glow: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let pulse = 0.5 + 0.5 * sin(time * 2.1)
            ZStack {
                Circle()
                    .fill(glowColor.opacity(0.08 + 0.05 * pulse))
                    .frame(width: size * 1.22, height: size * 1.22)
                    .blur(radius: 3.5)
                    .scaleEffect(1 + 0.05 * pulse)

                Circle()
                    .stroke(glowColor.opacity(0.16 + 0.10 * pulse), lineWidth: 0.8)
                    .frame(width: size + 3, height: size + 3)
                    .scaleEffect(1 + 0.025 * pulse)
            }
        }
    }

    private var size: CGFloat {
        switch style {
        case .toolbar: return 32
        case .startPage: return 34
        }
    }

    private var iconSize: CGFloat {
        size * 0.44
    }

    private var foreground: Color {
        switch style {
        case .toolbar:
            return .primary
        case .startPage(let color):
            return color
        }
    }

    private var glowColor: Color {
        scheme == .dark ? .white : .black
    }

    @ViewBuilder
    private var buttonSurface: some View {
        switch style {
        case .toolbar:
            Circle().fill(Color(.secondarySystemBackground))
        case .startPage:
            Circle().fill(.ultraThinMaterial)
        }
    }
}
