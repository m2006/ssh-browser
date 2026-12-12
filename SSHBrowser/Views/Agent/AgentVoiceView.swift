import SwiftUI
import UIKit

/// 全屏语音对话。识别和朗读都在本机完成，只有文字会发给模型接口。
struct AgentVoiceView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var agent: AgentStore
    @EnvironmentObject private var profiles: AgentProfileStore
    @EnvironmentObject private var memory: AgentMemoryStore
    @Environment(\.dismiss) private var dismiss

    @StateObject private var voice = VoiceSessionController()
    @State private var started = false
    @State private var replyText = ""
    @State private var sendTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                header
                Spacer(minLength: 12)
                orb
                status
                transcript
                Spacer(minLength: 12)
                controls
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !started else { return }
            started = true
            voice.onFinalUtterance = handle
            Task { await voice.start() }
        }
        .onDisappear {
            sendTask?.cancel()
            voice.stop()
        }
    }

    private var background: some View {
        LinearGradient(
            colors: [
                Color(red: 0.04, green: 0.05, blue: 0.09),
                Color(red: 0.08, green: 0.12, blue: 0.20)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(profiles.active.emoji)
                .font(.system(size: 22))
                .frame(width: 40, height: 40)
                .background(.white.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(profiles.active.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(agent.isConfigured ? profiles.active.role : "未配置接口")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .accessibilityLabel("关闭语音")
        }
    }

    private var orb: some View {
        ZStack {
            Circle()
                .fill(Color.accentColor.opacity(0.16))
                .frame(width: 220, height: 220)
                .scaleEffect(1 + voice.level * 0.16)

            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 150, height: 150)
                .shadow(color: Color.accentColor.opacity(0.4), radius: 24, y: 8)
                .scaleEffect(1 + voice.level * 0.1)

            Image(systemName: phaseIcon)
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(height: 240)
        .onTapGesture {
            voice.interrupt()
        }
        .animation(.easeOut(duration: 0.18), value: voice.level)
        .accessibilityLabel("点击打断")
    }

    private var phaseIcon: String {
        switch voice.phase {
        case .listening: return "waveform"
        case .thinking: return "ellipsis"
        case .speaking: return "speaker.wave.2.fill"
        case .idle, .failed: return "phone"
        }
    }

    private var status: some View {
        VStack(spacing: 6) {
            Text(voice.phase.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))

            if case .failed(let message) = voice.phase {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .padding(.top, 2)
            } else {
                Text(model.proxyReady ? "线路已就绪" : "线路未就绪，回复可能失败")
                    .font(.caption2)
                    .foregroundStyle(model.proxyReady ? .white.opacity(0.45) : .orange.opacity(0.9))
            }
        }
        .padding(.top, 8)
    }

    private var transcript: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                if !voice.liveTranscript.isEmpty, voice.phase == .listening {
                    Text(voice.liveTranscript)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }

                if !replyText.isEmpty, voice.phase != .listening {
                    Text(replyText)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(6)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                }

                if voice.liveTranscript.isEmpty, replyText.isEmpty {
                    Text("你可以说：总结当前页面、帮我搜索…\n说完停一下，我会自动接话。")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.42))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
        }
        .frame(maxHeight: 170)
    }

    private var controls: some View {
        HStack(spacing: 28) {
            Button {
                voice.isMuted.toggle()
            } label: {
                controlIcon(
                    systemName: voice.isMuted ? "mic.slash.fill" : "mic.fill",
                    active: voice.isMuted
                )
            }
            .accessibilityLabel(voice.isMuted ? "取消静音" : "静音")

            Button {
                dismiss()
            } label: {
                controlIcon(systemName: "keyboard", active: false)
            }
            .accessibilityLabel("切回键盘")

            Button {
                dismiss()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 58, height: 58)
                    Image(systemName: "phone.down.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .accessibilityLabel("挂断")
        }
        .padding(.bottom, 4)
    }

    private func controlIcon(systemName: String, active: Bool) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(active ? Color.black : Color.white.opacity(0.9))
            .frame(width: 52, height: 52)
            .background(active ? Color.white : Color.white.opacity(0.1), in: Circle())
    }

    // MARK: - 对话

    private func handle(_ text: String) {
        guard agent.isConfigured else {
            let message = "还没有配置智能体接口。请到设置 → 智能体填写地址、密钥和模型名。"
            replyText = message
            voice.speak(message)
            return
        }
        sendTask?.cancel()
        replyText = ""
        sendTask = Task {
            let page = await model.requestPageContext()
            let memoryLines = memory.contextLines(
                host: model.activeTab.url.host,
                server: model.routes.host
            )
            await agent.send(
                userText: text,
                page: page,
                profile: profiles.active,
                memoryLines: memoryLines,
                proxySpec: model.activeProxySpec,
                proxyExpected: model.proxyExpected,
                proxyReady: model.proxyReady,
                perform: { action in
                    await model.performAgentAction(action)
                }
            )

            if Task.isCancelled { return }
            let reply = agent.messages.last(where: { $0.role != .user })?.text
                ?? "这次没有收到回复。"
            replyText = reply
            voice.speak(reply)
        }
    }
}
