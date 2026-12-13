import SwiftUI
import UIKit

/// 语音对话浮层：页面边缘流光 + 底部胶囊，不离开当前网页。
struct VoiceOverlayView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var agent: AgentStore
    @EnvironmentObject private var profiles: AgentProfileStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            dock
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .transition(.opacity)
    }

    private var dock: some View {
        HStack(spacing: 8) {
            AgentAvatarView(profile: profiles.active, size: 24)

            Text(model.voice.phase.title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)

            if !model.voice.liveTranscript.isEmpty {
                Text(model.voice.liveTranscript)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
            waveform

            Button {
                model.stopVoiceConversation()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(LanTheme.chip(scheme), in: Circle())
            }
            .accessibilityLabel("结束语音")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(LanTheme.elevated(scheme), in: Capsule())
        .overlay(Capsule().stroke(LanTheme.border(scheme), lineWidth: 0.5))
        .contentShape(Capsule())
        .onTapGesture {
            model.voice.interrupt()
        }
    }

    private var waveform: some View {
        HStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                Capsule()
                    .fill(Color.primary.opacity(0.8))
                    .frame(width: 2.5, height: barHeight(index))
            }
        }
        .frame(width: 24, height: 20)
        .animation(.easeOut(duration: 0.15), value: model.voice.level)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let base: [CGFloat] = [7, 14, 18, 12, 6]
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
