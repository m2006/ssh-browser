import SwiftUI

struct ServerLogsView: View {
    @EnvironmentObject private var routes: RouteCenter
    @Environment(\.colorScheme) private var scheme
    @State private var output = ""
    @State private var filter = ""
    @State private var loading = false
    @State private var error: String?

    private var filteredOutput: String {
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return output }
        return output
            .components(separatedBy: "\n")
            .filter { $0.lowercased().contains(q) }
            .joined(separator: "\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("筛选关键字", text: $filter)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(LanTheme.chip(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(LanBackground())

            if loading && output.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LanBackground())
            } else if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(16)
                    .background(LanBackground())
            } else {
                ScrollView {
                    Text(filteredOutput.isEmpty ? "没有日志。" : filteredOutput)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .background(LanBackground())
            }
        }
        .navigationTitle("日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(loading)
            }
        }
        .task { await load() }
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
            var result = try await routes.runReadOnlyCommand("journalctl -n 300 --no-pager -o short-iso || true")
            if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result = try await routes.runReadOnlyCommand("tail -n 300 /var/log/syslog || true")
            }
            if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result = try await routes.runReadOnlyCommand("tail -n 300 /var/log/messages || true")
            }
            output = result
        } catch {
            self.error = error.localizedDescription
        }
    }
}
