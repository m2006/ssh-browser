import SwiftUI
import UIKit

/// 侧边栏「智能体」进入的全屏页：人格、记忆、最近对话都从这里进。
struct AgentHomeView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var agent: AgentStore
    @EnvironmentObject private var profiles: AgentProfileStore
    @EnvironmentObject private var memory: AgentMemoryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var goChat = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    profileRow
                    newChatRow

                    if !agent.sessionList.isEmpty {
                        sectionTitle("最近")
                        sessionList
                    }

                    sectionTitle("编程与服务器")
                    codingCard

                    sectionTitle("管理")
                    managementCard
                    privacyNote
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(LanBackground())
            .navigationTitle("智能体")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        startNewChat()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("新对话")
                }
            }
            .navigationDestination(isPresented: $goChat) {
                AgentChatContentView(attachPageByDefault: false)
                    .navigationTitle(profiles.active.name)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .preferredColorScheme(model.preferredColorScheme)
    }

    // MARK: - 人格

    private var profileRow: some View {
        NavigationLink {
            AgentPersonaSettingsView()
        } label: {
            HStack(spacing: 12) {
                AgentAvatarView(profile: profiles.active, size: 46)

                VStack(alignment: .leading, spacing: 2) {
                    Text(profiles.active.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(profiles.active.role)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(agent.isConfigured ? agent.modelName : "未配置接口")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(
                LanTheme.surface(scheme),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(LanTheme.border(scheme), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var newChatRow: some View {
        Button {
            startNewChat()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.bubble.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
                    .background(Color.primary.opacity(0.08), in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text("新对话")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("可选附带当前网页")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
                Image(systemName: "arrow.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(
                LanTheme.surface(scheme),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(LanTheme.border(scheme), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var sessionList: some View {
        VStack(spacing: 0) {
            ForEach(Array(agent.sessionList.prefix(8))) { session in
                Button {
                    agent.selectSession(session.id)
                    goChat = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 34, height: 34)
                            .background(LanTheme.chip(scheme), in: Circle())

                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(relativeDate(session.updatedAt))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                        Text("\(session.messages.count)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button(role: .destructive) {
                        agent.deleteSession(session.id)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }

                if session.id != agent.sessionList.prefix(8).last?.id {
                    Divider().padding(.leading, 60)
                }
            }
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

    private func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    // MARK: - 管理

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 6)
            .padding(.leading, 4)
    }

    private var codingCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                ServerAgentView()
            } label: {
                managementRow(
                    icon: "server.rack",
                    title: "服务器智能体",
                    detail: "在服务器项目里写代码"
                )
            }
            Divider().padding(.leading, 52)

            NavigationLink {
                LocalTerminalAgentPlaceholderView()
            } label: {
                managementRow(
                    icon: "terminal",
                    title: "本地终端智能体",
                    detail: "下一版再做"
                )
            }
        }
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
        )
    }

    private var managementCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                AgentMemorySettingsView()
            } label: {
                managementRow(
                    icon: "brain",
                    title: "记忆",
                    detail: memory.items.isEmpty ? "还没有" : "\(memory.items.count) 条"
                )
            }
            Divider().padding(.leading, 52)

            NavigationLink {
                AgentPersonaSettingsView()
            } label: {
                managementRow(
                    icon: "person.crop.circle",
                    title: "人格",
                    detail: "\(profiles.profiles.count) 个"
                )
            }
            Divider().padding(.leading, 52)

            NavigationLink {
                AgentSettingsView()
                    .environmentObject(agent)
            } label: {
                managementRow(
                    icon: "slider.horizontal.3",
                    title: "接口与模型",
                    detail: agent.isConfigured ? "已配置" : "未配置"
                )
            }
        }
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
        )
    }

    private func managementRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(LanTheme.chip(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
            Spacer()
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private var privacyNote: some View {
        Text("智能体只会读取当前网页和对话内容；接口密钥保存在本机钥匙串。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.horizontal, 8)
    }

    private func startNewChat() {
        agent.startNewSession()
        goChat = true
    }
}
