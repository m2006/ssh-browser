import SwiftUI
import UIKit

/// 设置 → 智能体：人格、记忆、接口与模型的入口。
struct AgentSettingsHubView: View {
    @EnvironmentObject private var agent: AgentStore
    @EnvironmentObject private var profiles: AgentProfileStore
    @EnvironmentObject private var memory: AgentMemoryStore

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    AgentPersonaSettingsView()
                } label: {
                    HStack(spacing: 12) {
                        Text(profiles.active.emoji)
                            .font(.system(size: 22))
                            .frame(width: 34, height: 34)
                            .background(Color.primary.opacity(0.06), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profiles.active.name)
                            Text(profiles.active.role)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }

                NavigationLink {
                    AgentMemorySettingsView()
                } label: {
                    HStack {
                        Label("记忆", systemImage: "brain")
                        Spacer()
                        Text(memory.items.isEmpty ? "还没有" : "\(memory.items.count) 条")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("人格与记忆")
            } footer: {
                Text("人格决定回答风格；记忆是长期事实，只把和当前网站 / 服务器相关的部分带进提示词。")
            }

            Section {
                NavigationLink {
                    AgentSettingsView()
                        .environmentObject(agent)
                } label: {
                    HStack {
                        Label("接口与模型", systemImage: "slider.horizontal.3")
                        Spacer()
                        Text(agent.isConfigured ? agent.statusLine : "未配置")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } header: {
                Text("模型")
            } footer: {
                Text("使用任意 OpenAI 兼容接口。密钥只保存在本机钥匙串，不写入普通设置。")
            }

            Section("状态") {
                LabeledContent("接口") {
                    Text(agent.isConfigured ? "可用" : "未完成")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("当前人格") {
                    Text(profiles.active.name)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("智能体")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 人格

struct AgentPersonaSettingsView: View {
    @EnvironmentObject private var profiles: AgentProfileStore
    @State private var editing: AgentProfile?

    var body: some View {
        Form {
            Section {
                ForEach(profiles.profiles) { profile in
                    Button {
                        profiles.activeProfileID = profile.id
                    } label: {
                        HStack(spacing: 12) {
                            Text(profile.emoji)
                                .font(.system(size: 22))
                                .frame(width: 36, height: 36)
                                .background(Color.primary.opacity(0.06), in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(profile.name)
                                        .foregroundStyle(.primary)
                                    if profile.isBuiltIn {
                                        Text("内置")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                }
                                Text(profile.role)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if profiles.activeProfileID == profile.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        if !profile.isBuiltIn {
                            Button(role: .destructive) {
                                profiles.delete(id: profile.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        Button {
                            editing = profile
                        } label: {
                            Label("编辑", systemImage: "pencil")
                        }
                        .tint(.blue)
                    }
                }
            } header: {
                Text("选择人格")
            } footer: {
                Text("左滑可以编辑或删除。内置人格不能删除，但可以修改内容。")
            }

            Section {
                Button {
                    editing = profiles.addCopy()
                } label: {
                    Label("新建人格", systemImage: "plus")
                }
                Button("恢复内置人格") {
                    profiles.resetPresets()
                }
                .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("人格")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { profile in
            AgentProfileEditorView(profile: profile)
                .environmentObject(profiles)
        }
    }
}

private struct AgentProfileEditorView: View {
    @EnvironmentObject private var profiles: AgentProfileStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AgentProfile

    init(profile: AgentProfile) {
        _draft = State(initialValue: profile)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    TextField("名字", text: $draft.name)
                    TextField("头像 emoji", text: $draft.emoji)
                        .onChange(of: draft.emoji) { _, value in
                            if value.count > 2 {
                                draft.emoji = String(value.prefix(2))
                            }
                        }
                }

                Section("定位") {
                    TextField("一句话说明这个智能体做什么", text: $draft.role, axis: .vertical)
                        .lineLimit(1...3)
                }

                Section {
                    TextEditor(text: $draft.persona)
                        .frame(minHeight: 150)
                        .font(.body)
                } header: {
                    Text("人格与语气")
                } footer: {
                    Text("这段会作为系统提示词的一部分发给模型。可以写身份、语气、回答习惯和边界。")
                }

                Section("语言") {
                    Picker("回答语言", selection: $draft.language) {
                        Text("跟随用户").tag("auto")
                        Text("简体中文").tag("zh")
                        Text("English").tag("en")
                    }
                }
            }
            .navigationTitle(draft.name.isEmpty ? "编辑人格" : draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var updated = draft
                        updated.name = updated.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.role = updated.role.trimmingCharacters(in: .whitespacesAndNewlines)
                        if updated.name.isEmpty { updated.name = "未命名人格" }
                        if updated.role.isEmpty { updated.role = "自定义助手" }
                        profiles.update(updated)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 记忆

struct AgentMemorySettingsView: View {
    @EnvironmentObject private var memory: AgentMemoryStore
    @State private var showAdd = false
    @State private var editing: AgentMemoryItem?

    var body: some View {
        Form {
            if memory.items.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "brain")
                            .font(.system(size: 28))
                            .foregroundStyle(.tertiary)
                        Text("还没有记忆")
                            .font(.headline)
                        Text("可以把常用偏好、网站注意事项、服务器环境记下来，之后对话会自动带上。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                }
            } else {
                Section {
                    ForEach(memory.items) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                editing = item
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Image(systemName: item.scope.icon)
                                            .font(.caption2)
                                        Text(item.keyTitle)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                    }
                                    .foregroundStyle(.secondary)

                                    Text(item.text)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Toggle("", isOn: Binding(
                                get: { item.enabled },
                                set: { memory.setEnabled(id: item.id, enabled: $0) }
                            ))
                            .labelsHidden()
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                memory.remove(id: item.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("全局记忆每次对话都会带上；网站 / 服务器记忆只在对应页面或服务器下生效。点文字可以编辑。")
                }
            }
        }
        .navigationTitle("记忆")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAdd = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加记忆")
            }
        }
        .sheet(isPresented: $showAdd) {
            AgentMemoryEditorView(item: nil)
                .environmentObject(memory)
        }
        .sheet(item: $editing) { item in
            AgentMemoryEditorView(item: item)
                .environmentObject(memory)
        }
    }
}

private struct AgentMemoryEditorView: View {
    @EnvironmentObject private var memory: AgentMemoryStore
    @Environment(\.dismiss) private var dismiss
    private let original: AgentMemoryItem?

    @State private var scope: AgentMemoryScope
    @State private var key: String
    @State private var text: String

    init(item: AgentMemoryItem?) {
        original = item
        _scope = State(initialValue: item?.scope ?? .global)
        _key = State(initialValue: item?.key ?? "")
        _text = State(initialValue: item?.text ?? "")
    }

    private var canSave: Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if scope == .global { return true }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("作用范围", selection: $scope) {
                        ForEach(AgentMemoryScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    if scope != .global {
                        TextField(scope.keyPlaceholder, text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } footer: {
                    Text(scope == .global
                         ? "全局记忆会在每次对话里带上，适合写偏好和习惯。"
                         : "只有打开对应网站 / 连接对应服务器时才会带上。")
                }

                Section("内容") {
                    TextEditor(text: $text)
                        .frame(minHeight: 130)
                        .font(.body)
                }
            }
            .navigationTitle(original == nil ? "添加记忆" : "编辑记忆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if var item = original {
                            item.scope = scope
                            item.key = key
                            item.text = trimmed
                            memory.update(item)
                        } else {
                            memory.add(scope: scope, key: key, text: trimmed)
                        }
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}
