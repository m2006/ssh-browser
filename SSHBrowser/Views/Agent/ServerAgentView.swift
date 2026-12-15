import SwiftUI

/// 服务器编程智能体。浏览器仍是主界面，这里是从智能体页进入的辅助页。
struct ServerAgentView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var routes: RouteCenter
    @EnvironmentObject private var agent: AgentStore
    @StateObject private var coder = ServerCodingAgent()
    @Environment(\.colorScheme) private var scheme
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 0) {
            projectBar
            Divider()
            messageList
            Divider()
            composer
        }
        .background(LanBackground())
        .navigationTitle("服务器智能体")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("清空") { coder.clear() }
                    .disabled(coder.isBusy || coder.messages.isEmpty)
            }
        }
        .onAppear { coder.bind(routes: routes, agent: agent) }
        .alert(
            coder.pendingConfirmation?.title ?? "确认？",
            isPresented: Binding(
                get: { coder.pendingConfirmation != nil },
                set: { _ in }
            )
        ) {
            Button("拒绝", role: .cancel) { coder.resolveConfirmation(false) }
            Button("允许", role: .destructive) { coder.resolveConfirmation(true) }
        } message: {
            Text(coder.pendingConfirmation?.detail ?? "")
        }
    }

    private var projectBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                TextField("项目目录，例如 /home/ubuntu/my-project", text: $coder.projectDirectory)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(size: 13, design: .monospaced))
                    .disabled(coder.isBusy)
            }
            HStack(spacing: 6) {
                Circle()
                    .fill(routes.socksPort != nil ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(routes.socksPort != nil ? "SSH 已连接 · \(routes.host)" : "SSH 未连接")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("模型：\(agent.statusLine)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if coder.messages.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("让智能体在服务器的项目目录里写代码、改文件、执行命令。")
                                .font(.subheadline)
                            Text("先填写项目目录。服务器上装了 codex、claude 等命令行编程工具时会优先调用它；没有的话，使用澜览里已配置的智能体模型。删除、覆盖文件和有风险的命令会先请你确认。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .background(LanTheme.surface(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    ForEach(coder.messages) { message in
                        bubble(message)
                            .id(message.id)
                    }
                    if coder.isBusy, !coder.statusLine.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(coder.statusLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(14)
            }
            .onChange(of: coder.messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder
    private func bubble(_ message: ServerAgentMessage) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(message.text)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .textSelection(.enabled)
            }
        case .assistant:
            Text(message.text.isEmpty ? "…" : message.text)
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(LanTheme.surface(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .step:
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 3)
                Text(message.text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .note:
            Text(message.text)
                .font(.footnote)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("描述要做的修改或开发任务", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(LanTheme.chip(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if coder.isBusy {
                Button {
                    coder.stop()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.red)
                }
                .accessibilityLabel("停止")
            } else {
                Button {
                    let text = draft
                    draft = ""
                    coder.send(text, proxySpec: model.activeProxySpec, proxyExpected: model.proxyExpected)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 28))
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .background(LanTheme.elevated(scheme))
    }
}

/// 本地终端智能体：这一版只放入口。
struct LocalTerminalAgentPlaceholderView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "terminal")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("本地终端智能体")
                .font(.headline)
            Text("下一版再做。这一版不会在手机里安装本地 Linux 环境。现在可以先用「服务器智能体」，通过 SSH 在你的服务器上写代码。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LanBackground())
        .navigationTitle("本地终端")
        .navigationBarTitleDisplayMode(.inline)
    }
}
