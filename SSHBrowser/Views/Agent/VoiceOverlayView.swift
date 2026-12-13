import SwiftUI
import UIKit

/// 语音对话浮层：页面边缘流光 + 底部胶囊，不离开当前网页。
struct VoiceOverlayView: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            HStack {
                Spacer()
                dock
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .transition(.opacity)
    }

    private var dock: some View {
        HStack(spacing: 7) {
            if case .failed = model.voice.phase {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            } else {
                waveform
            }

            Button {
                model.stopVoiceConversation()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(LanTheme.chip(scheme), in: Circle())
            }
            .accessibilityLabel("结束语音")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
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


}
