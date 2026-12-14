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
            let output = try await routes.runReadOnlyCommand(
                "docker ps -a --format '{{.Names}}|{{.Image}}|{{.Status}}|{{.Ports}}|{{.ID}}'"
            )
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

    var body: some View {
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
        .navigationTitle(containerName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard routes.socksPort != nil else {
            error = "先连接服务器。"
            return
        }
        do {
            output = try await routes.runReadOnlyCommand(
                "docker logs --tail 300 " + ServerReadOnlyGuard.quote(containerName) + " || true"
            )
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
