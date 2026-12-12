import SwiftUI
import UIKit

/// 语音对话浮层：页面边缘流光 + 底部胶囊，不离开当前网页。
struct VoiceOverlayView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var agent: AgentStore
    @EnvironmentObject private var profiles: AgentProfileStore

    var body: some View {
        ZStack {
            edgeGlow
                .allowsHitTesting(false)

            VStack {
                Spacer(minLength: 0)
                dock
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .transition(.opacity)
    }

    private var edgeGlow: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let angle = Angle.degrees(context.date.timeIntervalSinceReferenceDate * 65)
            GeometryReader { _ in
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                Color.clear,
                                Color.accentColor.opacity(0.7),
                                Color.cyan.opacity(0.8),
                                Color.purple.opacity(0.65),
                                Color.clear
                            ]),
                            center: .center,
                            angle: angle
                        ),
                        lineWidth: 3
                    )
                    .blur(radius: 7)
                    .padding(5)

                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
                    .padding(5)
            }
        }
    }

    private var dock: some View {
        VStack(spacing: 8) {
            if !transcriptText.isEmpty {
                Text(transcriptText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        Color(.secondarySystemBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }

            HStack(spacing: 12) {
                AgentAvatarView(profile: profiles.active, size: 34)

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.voice.phase.title)
                        .font(.subheadline.weight(.medium))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)
                waveform
                Button {
                    model.stopVoiceConversation()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .accessibilityLabel("结束语音")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Color(.secondarySystemBackground),
                in: Capsule()
            )
            .overlay(Capsule().stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
            .contentShape(Capsule())
            .onTapGesture {
                model.voice.interrupt()
            }
        }
    }

    private var waveform: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                Capsule()
                    .fill(Color.accentColor.opacity(0.85))
                    .frame(width: 3, height: barHeight(index))
            }
        }
        .frame(width: 30, height: 26)
        .animation(.easeOut(duration: 0.15), value: model.voice.level)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let base: [CGFloat] = [10, 18, 24, 16, 8]
        let factor = 0.55 + model.voice.level * 2.2
        let idle = model.voice.phase == .listening || model.voice.phase == .speaking
        return max(4, base[index] * (idle ? factor : 0.5))
    }

    private var transcriptText: String {
        if !model.voice.liveTranscript.isEmpty {
            return model.voice.liveTranscript
        }
        if case .failed(let message) = model.voice.phase {
            return message
        }
        if let reply = agent.messages.last(where: { $0.role != .user })?.text,
           model.voice.phase == .speaking {
            return String(reply.prefix(120))
        }
        return ""
    }

    private var subtitle: String {
        if !agent.isConfigured {
            return "未配置接口"
        }
        if !model.routes.isReady(for: model.activeTab.url.host) {
            return "线路未就绪"
        }
        return "点击胶囊打断"
    }
}
