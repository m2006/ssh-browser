import AVFoundation
import SwiftUI
import UIKit

struct VoiceSettingsView: View {
    @EnvironmentObject private var voice: VoiceSessionController
    @Environment(\.colorScheme) private var scheme

    private var voices: [AVSpeechSynthesisVoice] {
        VoiceSessionController.availableVoices()
    }

    var body: some View {
        List {
            Section {
                VoiceRow(
                    title: "自动选择最佳音色",
                    subtitle: "优先使用系统里质量最高的中文 / 英文声音",
                    selected: voice.selectedVoiceID == nil
                ) {
                    voice.selectedVoiceID = nil
                } preview: {
                    voice.preview(
                        text: "你好，我是澜览。这是自动选择音色的试听。",
                        voiceID: nil
                    )
                }
            } footer: {
                Text("你在系统里下载了增强或高级音色后，自动选择会优先使用它们。")
            }

            Section("中文音色") {
                ForEach(chineseVoices, id: \.identifier) { item in
                    VoiceRow(
                        title: item.name,
                        subtitle: "\(languageTitle(item.language)) · \(VoiceSessionController.qualityTitle(item))",
                        selected: voice.selectedVoiceID == item.identifier
                    ) {
                        voice.selectedVoiceID = item.identifier
                    } preview: {
                        voice.preview(
                            text: "你好，我是澜览。这是当前音色的试听。",
                            voiceID: item.identifier
                        )
                    }
                }
            }

            Section("英文音色") {
                ForEach(englishVoices, id: \.identifier) { item in
                    VoiceRow(
                        title: item.name,
                        subtitle: "\(languageTitle(item.language)) · \(VoiceSessionController.qualityTitle(item))",
                        selected: voice.selectedVoiceID == item.identifier
                    ) {
                        voice.selectedVoiceID = item.identifier
                    } preview: {
                        voice.preview(
                            text: "Hi, this is Lan. This is a preview of the selected voice.",
                            voiceID: item.identifier
                        )
                    }
                }
            }

            Section {
                Text("想更好听：打开系统「设置 → 辅助功能 → 朗读内容 → 声音 → 中文」，下载增强或高级音色，回到这里就会出现在列表中。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } header: {
                Text("更好音色")
            }
        }
        .lanFormBackground()
        .navigationTitle("语音")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var chineseVoices: [AVSpeechSynthesisVoice] {
        voices.filter { $0.language.lowercased().hasPrefix("zh") }
    }

    private var englishVoices: [AVSpeechSynthesisVoice] {
        voices.filter { $0.language.lowercased().hasPrefix("en") }
    }

    private func languageTitle(_ code: String) -> String {
        switch code.lowercased() {
        case "zh-cn": return "普通话"
        case "zh-tw": return "台湾"
        case "zh-hk": return "粤语"
        case "en-us": return "美式"
        case "en-gb": return "英式"
        case "en-au": return "澳洲"
        default: return code
        }
    }
}

private struct VoiceRow: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let select: () -> Void
    let preview: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: select) {
                HStack(spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button(action: preview) {
                Image(systemName: "play.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("试听")
        }
        .padding(.vertical, 2)
    }
}
