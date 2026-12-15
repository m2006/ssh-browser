import SwiftUI

struct ServerServiceItem: Identifiable {
    let name: String
    let load: String
    let active: String
    let sub: String
    let detail: String

    var id: String { name }
}

struct ServerServicesView: View {
    @EnvironmentObject private var routes: RouteCenter
    @State private var services: [ServerServiceItem] = []
    @State private var query = ""
    @State private var loading = false
    @State private var error: String?

    private var filtered: [ServerServiceItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return services }
        return services.filter {
            $0.name.lowercased().contains(q) || $0.detail.lowercased().contains(q)
        }
    }

    var body: some View {
        List {
            Section {
                TextField("筛选服务名 / 说明", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if loading && services.isEmpty {
                    ProgressView()
                }
            }

            Section("服务") {
                ForEach(filtered) { service in
                    NavigationLink {
                        ServerServiceDetailView(serviceName: service.name)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(color(for: service.active))
                                .frame(width: 8, height: 8)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(service.name)
                                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                                    .lineLimit(1)
                                Text("\(service.active) · \(service.sub)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if !service.detail.isEmpty {
                                    Text(service.detail)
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
        .navigationTitle("服务")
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
                "systemctl list-units --type=service --all --no-pager --no-legend --plain"
            )
            let (output, code) = ServerShell.splitExit(raw)
            if code != 0, output.contains("not found") || output.lowercased().contains("command not found") {
                self.error = "这台服务器没有 systemctl。"
            }
            services = parse(output)
        } catch {
            self.error = "读取服务失败：\(error.localizedDescription)"
        }
    }

    private func parse(_ output: String) -> [ServerServiceItem] {
        var result: [ServerServiceItem] = []
        for rawLine in output.components(separatedBy: "\n") {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("●") { line.removeFirst(); line = line.trimmingCharacters(in: .whitespaces) }
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true) { $0 == " " || $0 == "\t" }.map(String.init)
            guard parts.count >= 4, parts[0].contains(".") else { continue }
            if parts[0] == "UNIT" { continue }
            let detail = parts.count >= 5 ? parts[4] : ""
            result.append(ServerServiceItem(
                name: parts[0],
                load: parts[1],
                active: parts[2],
                sub: parts[3],
                detail: detail
            ))
        }
        return result.sorted { lhs, rhs in
            let lhsActive = lhs.active == "active"
            let rhsActive = rhs.active == "active"
            if lhsActive != rhsActive { return lhsActive }
            return lhs.name < rhs.name
        }
    }

    private func color(for active: String) -> Color {
        switch active {
        case "active": return .green
        case "failed": return .red
        case "activating", "reloading": return .orange
        default: return .secondary
        }
    }
}

struct ServerServiceAction: Identifiable {
    let verb: String
    let title: String
    var id: String { verb }
}

struct ServerServiceDetailView: View {
    @EnvironmentObject private var routes: RouteCenter
    let serviceName: String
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
            detailScroll
        }
        .background(LanBackground())
        .navigationTitle(serviceName)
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
            Text("将\(pendingAction?.title ?? "")服务 \(serviceName)。")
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

    private var detailScroll: some View {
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

    private func perform(_ action: ServerServiceAction) async {
        guard routes.socksPort != nil else {
            actionResult = "服务器没有连接，操作没有执行。"
            return
        }
        acting = true
        defer { acting = false }
        let unit = ServerShell.quote(serviceName)
        // 普通用户没有权限时，尝试免密 sudo；两者都失败就显示原因。
        let command = "systemctl \(action.verb) \(unit) || sudo -n systemctl \(action.verb) \(unit)"
        do {
            let raw = try await routes.runServerCommand(command, timeout: 60)
            let (output, code) = ServerShell.splitExit(raw)
            let body = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if code == 0 {
                actionResult = "已\(action.title) \(serviceName)。"
            } else {
                actionResult = "\(action.title)失败：\(body.isEmpty ? "退出码 \(code)" : body)"
            }
        } catch {
            actionResult = "\(action.title)失败：\(error.localizedDescription)"
        }
        await load()
    }

    private func load() async {
        guard routes.socksPort != nil else {
            error = "先连接服务器。"
            return
        }
        do {
            let raw = try await routes.runServerCommand(
                "systemctl status " + ServerShell.quote(serviceName) + " --no-pager --lines=80 || true"
            )
            output = ServerShell.splitExit(raw).output
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
