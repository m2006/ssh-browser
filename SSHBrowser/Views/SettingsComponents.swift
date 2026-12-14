import SwiftUI
import UIKit

/// 设置页统一的分组卡片。
struct SettingsGroup<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !title.isEmpty {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }

            VStack(spacing: 0) {
                content
            }
            .background(
                LanTheme.surface(scheme),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(LanTheme.border(scheme), lineWidth: 0.5)
            )
        }
    }
}

/// 设置里的普通跳转行。
struct SettingsNavRow<Destination: View>: View {
    let icon: String
    let title: String
    var detail: String = ""
    let destination: Destination

    init(_ icon: String, _ title: String, detail: String = "", @ViewBuilder destination: () -> Destination) {
        self.icon = icon
        self.title = title
        self.detail = detail
        self.destination = destination()
    }

    var body: some View {
        NavigationLink {
            destination
        } label: {
            HStack(spacing: 12) {
                SettingsIcon(systemName: icon)
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                Spacer(minLength: 6)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 设置里的开关行。
struct SettingsToggleRow: View {
    let icon: String
    let title: String
    var detail: String = ""
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(systemName: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 6)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// 设置里的信息行（不可点）。
struct SettingsInfoRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(systemName: icon)
            Text(title)
                .font(.body)
            Spacer(minLength: 6)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

struct SettingsRowDivider: View {
    var body: some View {
        Divider()
            .padding(.leading, 50)
    }
}

/// 设置行的小图标底座。
struct SettingsIcon: View {
    @Environment(\.colorScheme) private var scheme
    let systemName: String

    init(systemName: String) {
        self.systemName = systemName
    }

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
            .background(LanTheme.chip(scheme), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// 设置 → 清除浏览数据。
struct ClearBrowsingDataSettingsView: View {
    @EnvironmentObject private var model: BrowserModel
    @State private var clearHistory = true
    @State private var clearCookies = true
    @State private var clearCache = true
    @State private var confirm = false
    @State private var working = false

    private var canClear: Bool { clearHistory || clearCookies || clearCache }

    var body: some View {
        Form {
            Section {
                Toggle("历史记录", isOn: $clearHistory)
                Toggle("Cookie 与网站数据", isOn: $clearCookies)
                Toggle("缓存", isOn: $clearCache)
            } footer: {
                Text("清除 Cookie 与网站数据会退出当前网页登录状态；不影响钥匙串里的 SSH / 智能体密钥。")
            }

            Section {
                Button("清除所选数据", role: .destructive) {
                    confirm = true
                }
                .disabled(!canClear || working)
            }
        }
        .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
        .navigationTitle("清除浏览数据")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清除所选浏览数据？", isPresented: $confirm, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                Task {
                    working = true
                    await clearSelected()
                    working = false
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func clearSelected() async {
        if clearHistory {
            model.history.clear()
        }
        await BrowsingDataCleaner.clear(history: model.history, cookies: clearCookies, cache: clearCache)
        model.flash("已清除所选数据", good: true)
    }
}
