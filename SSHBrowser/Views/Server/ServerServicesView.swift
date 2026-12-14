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
            let output = try await routes.runReadOnlyCommand(
                "systemctl list-units --type=service --all --no-pager --no-legend --plain"
            )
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

struct ServerServiceDetailView: View {
    @EnvironmentObject private var routes: RouteCenter
    let serviceName: String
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
        .navigationTitle(serviceName)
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
                "systemctl status " + ServerReadOnlyGuard.quote(serviceName) + " --no-pager --lines=80 || true"
            )
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
