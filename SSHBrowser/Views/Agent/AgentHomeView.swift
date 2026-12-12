import SwiftUI
import UIKit

/// 侧边栏「智能体」进入的全屏页：人格、记忆、最近对话都从这里进。
struct AgentHomeView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var agent: AgentStore
    @EnvironmentObject private var profiles: AgentProfileStore
    @EnvironmentObject private var memory: AgentMemoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var goChat = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    profileCard
                    newChatCard
                    if !agent.messages.isEmpty {
                        recentConversationCard
                    }
                    managementSection
                    privacyNote
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("智能体")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            startNewChat()
                        } label: {
                            Label("新对话", systemImage: "square.and.pencil")
                        }
                        Button {
                            agent.clearConversation()
                            model.flash("已清空对话", good: true)
                        } label: {
                            Label("清空当前对话", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("更多")
                }
            }
            .navigationDestination(isPresented: $goChat) {
                AgentChatContentView()
                    .navigationTitle(profiles.active.name)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .preferredColorScheme(model.preferredColorScheme)
    }

    // MARK: - 人格

    private var profileCard: some View {
        NavigationLink {
            AgentPersonaSettingsView()
        } label: {
            HStack(spacing: 14) {
                Text(profiles.active.emoji)
                    .font(.system(size: 30))
                    .frame(width: 56, height: 56)
                    .background(Color.accentColor.opacity(0.14), in: Circle())

                VStack(alignment: .leading, spacing: 4) {
                    Text(profiles.active.name)
                        .font(.title3.weight(.semibold))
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
            .padding(16)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 新对话 / 最近对话

    private var newChatCard: some View {
        Button {
            startNewChat()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.bubble.fill")
                    .font(.system(size: 20, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("开始新对话")
                        .font(.headline)
                    Text("带上当前网页上下文")
                        .font(.caption)
                        .opacity(0.85)
                }
                Spacer()
                Image(systemName: "arrow.right")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(16)
            .background(
                LinearGradient(
                    colors: [Color.accentColor, Color.accentColor.opacity(0.78)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var recentConversationCard: some View {
        Button {
            goChat = true
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("继续上次对话", systemImage: "clock.arrow.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(agent.messages.count) 条")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Text(lastUserMessage)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var lastUserMessage: String {
        agent.messages.last(where: { $0.role == .user })?.text ?? "继续当前对话"
    }

    // MARK: - 管理

    private var managementSection: some View {
        VStack(spacing: 0) {
            NavigationLink {
                AgentMemorySettingsView()
            } label: {
                managementRow(
                    icon: "brain",
                    title: "记忆",
                    detail: memory.items.isEmpty ? "还没有记忆" : "\(memory.items.count) 条"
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
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }

    private func managementRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var privacyNote: some View {
        Text("智能体只会读取当前网页和对话内容；接口密钥保存在本机钥匙串。记忆可以随时编辑或删除。")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
    }

    private func startNewChat() {
        agent.clearConversation()
        goChat = true
    }
}
