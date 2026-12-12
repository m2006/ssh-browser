import SwiftUI

struct RouteSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ProxySettingsView()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") { dismiss() }
                    }
                }
        }
    }
}

/// 服务器工作台首页。1.5.7 先展示连接状态，1.6 接入概览 / 终端 / 文件 / 服务。
struct ServerHomeView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var routes: RouteCenter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusCard
                    infoCard
                    comingSoonCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(LanBackground())
            .navigationTitle("服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.14))
                        .frame(width: 46, height: 46)
                    Image(systemName: "server.rack")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(statusColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(serverTitle)
                        .font(.headline)
                    Text(routes.mode.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
            }

            Text(routes.status)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                if routes.isConnecting {
                    Button {
                        routes.disconnect()
                    } label: {
                        Label("停止连接", systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                } else if routes.socksPort != nil {
                    Button {
                        routes.disconnect()
                    } label: {
                        Label("断开", systemImage: "bolt.slash")
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button {
                        Task { await routes.connect() }
                    } label: {
                        Label("连接", systemImage: "bolt.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        model.showRouteSettings = true
                    }
                } label: {
                    Label("线路设置", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16)
        .background(
            LanTheme.surface(scheme),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(LanTheme.border(scheme), lineWidth: 0.5)
        )
    }

    private var infoCard: some View {
        SettingsGroup("当前服务器") {
            SettingsInfoRow(icon: "globe", title: "地址", value: serverAddress)
            SettingsRowDivider()
            SettingsInfoRow(icon: "person", title: "用户", value: routes.username.isEmpty ? "未填写" : routes.username)
            SettingsRowDivider()
            SettingsInfoRow(icon: "number", title: "端口", value: routes.portText)
            if let fingerprint = routes.hostKeyFingerprint {
                SettingsRowDivider()
                SettingsInfoRow(icon: "checkmark.shield", title: "主机指纹", value: String(fingerprint.prefix(16)) + "…")
            }
        }
    }

    private var comingSoonCard: some View {
        SettingsGroup("服务器运维") {
            SettingsInfoRow(icon: "gauge.with.dots.needle.33percent", title: "概览", value: "1.6")
            SettingsRowDivider()
            SettingsInfoRow(icon: "terminal", title: "终端", value: "1.6")
            SettingsRowDivider()
            SettingsInfoRow(icon: "folder", title: "文件", value: "1.6")
            SettingsRowDivider()
            SettingsInfoRow(icon: "shippingbox", title: "Docker / 服务 / 日志", value: "1.6")
        }
    }

    private var serverTitle: String {
        let host = routes.host.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty ? "还没有配置服务器" : host
    }

    private var serverAddress: String {
        let host = routes.host.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty ? "未填写" : "\(host):\(routes.portText)"
    }

    private var statusColor: Color {
        if routes.socksPort != nil { return .green }
        if routes.isConnecting { return .orange }
        return .secondary
    }
}
