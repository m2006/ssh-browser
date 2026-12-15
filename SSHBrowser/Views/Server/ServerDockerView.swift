import SwiftUI

struct ServerContainerItem: Identifiable {
    let id: String
    let name: String
    let image: String
    let status: String
    let ports: String

    var running: Bool {
        status.lowercased().hasPrefix("up")
    }
}

struct ServerDockerView: View {
    @EnvironmentObject private var routes: RouteCenter
    @State private var containers: [ServerContainerItem] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if loading && containers.isEmpty {
                    ProgressView()
                }
            }

            Section("容器") {
                if containers.isEmpty && !loading && error == nil {
                    Text("没有容器，或者没有安装 Docker。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(containers) { item in
                    NavigationLink {
                        ServerContainerLogsView(containerName: item.name)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(item.running ? Color.green : Color.secondary)
                                .frame(width: 8, height: 8)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name)
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                    .lineLimit(1)
                                Text(item.image)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(item.status)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                if !item.ports.isEmpty {
                                    Text(item.ports)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
            }
        }
        .lanFormBackground()
        .navigationTitle("Docker")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard routes.socksPort != nil else {
            error = "先连接服务器。"
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let raw = try await routes.runServerCommand(
                "docker ps -a --format '{{.Names}}|{{.Image}}|{{.Status}}|{{.Ports}}|{{.ID}}'"
            )
            let (output, code) = ServerShell.splitExit(raw)
            if code != 0 {
                self.error = "读取 Docker 失败：" + output.trimmingCharacters(in: .whitespacesAndNewlines)
                containers = []
                return
            }
            containers = output.components(separatedBy: "\n").compactMap { line in
                let parts = line.components(separatedBy: "|")
                guard parts.count >= 5, !parts[0].isEmpty else { return nil }
                return ServerContainerItem(
                    id: parts[4],
                    name: parts[0],
                    image: parts[1],
                    status: parts[2],
                    ports: parts[3]
                )
            }
        } catch {
            self.error = "读取 Docker 失败：\(error.localizedDescription)"
            containers = []
        }
    }
}

struct ServerContainerLogsView: View {
    @EnvironmentObject private var routes: RouteCenter
    let containerName: String
    @State private var output = "正在读取…"
    @State private var error: String?
    @State private var pendingAction: ServerServiceAction?
    @State private var acting = false
    @State private var actionResult: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                actionButton("启动", verb: "start", icon: "play.fill")
                actionButton("停止", verb: "stop", icon: "stop.fill")
                actionButton("重启", verb: "restart", icon: "arrow.clockwise")
                if acting { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            if let actionResult {
                Text(actionResult)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
            Divider()
            logScroll
        }
        .background(LanBackground())
        .navigationTitle(containerName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .alert("确认操作？", isPresented: Binding(
            get: { pendingAction != nil },
            set: { if !$0 { pendingAction = nil } }
        )) {
            Button("取消", role: .cancel) { pendingAction = nil }
            Button(pendingAction?.title ?? "执行", role: .destructive) {
                guard let action = pendingAction else { return }
                pendingAction = nil
                Task { await perform(action) }
            }
        } message: {
            Text("将\(pendingAction?.title ?? "")容器 \(containerName)。")
        }
    }

    private func actionButton(_ title: String, verb: String, icon: String) -> some View {
        Button {
            pendingAction = ServerServiceAction(verb: verb, title: title)
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(acting || routes.socksPort == nil)
    }

    private func perform(_ action: ServerServiceAction) async {
        guard routes.socksPort != nil else {
            actionResult = "服务器没有连接，操作没有执行。"
            return
        }
        acting = true
        defer { acting = false }
        let name = ServerShell.quote(containerName)
        let command = "docker \(action.verb) \(name) || sudo -n docker \(action.verb) \(name)"
        do {
            let raw = try await routes.runServerCommand(command, timeout: 90)
            let (out, code) = ServerShell.splitExit(raw)
            let body = out.trimmingCharacters(in: .whitespacesAndNewlines)
            actionResult = code == 0
                ? "已\(action.title) \(containerName)。"
                : "\(action.title)失败：\(body.isEmpty ? "退出码 \(code)" : body)"
        } catch {
            actionResult = "\(action.title)失败：\(error.localizedDescription)"
        }
        await load()
    }

    private var logScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else {
                    Text(output)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
        }
        .background(LanBackground())
    }

    private func load() async {
        guard routes.socksPort != nil else {
            error = "先连接服务器。"
            return
        }
        do {
            let raw = try await routes.runServerCommand(
                "(docker logs --tail 300 " + ServerShell.quote(containerName) + " || sudo -n docker logs --tail 300 " + ServerShell.quote(containerName) + ") 2>&1 || true"
            )
            output = ServerShell.splitExit(raw).output
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
