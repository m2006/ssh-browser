import SwiftUI

struct ServerConsoleView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var routes: RouteCenter
    @Environment(\.colorScheme) private var scheme
    @State private var command = ""
    @State private var output = "可以执行命令。删除、覆盖、重启服务等会改动服务器的命令，执行前会先请你确认。\n"
    @State private var running = false
    @State private var history: [String] = []
    @State private var pendingCommand: String?
    @State private var pendingReason = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(output)
                        .font(.system(size: 12.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .id("output")
                }
                .background(LanBackground())
                .onChange(of: output) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo("output", anchor: .bottom)
                    }
                }
            }

            VStack(spacing: 8) {
                if !history.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(history.suffix(6), id: \.self) { item in
                                Button(item) {
                                    command = item
                                }
                                .font(.caption2.monospaced())
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(LanTheme.chip(scheme), in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("输入命令", text: $command)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 14, design: .monospaced))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(LanTheme.chip(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .onSubmit(run)

                    Button {
                        run()
                    } label: {
                        if running {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 28))
                        }
                    }
                    .disabled(running || command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || routes.socksPort == nil)
                }
            }
            .padding(12)
            .background(LanTheme.elevated(scheme))
            .overlay(alignment: .top) { Divider() }
        }
        .navigationTitle("终端")
        .navigationBarTitleDisplayMode(.inline)
        .alert("确认执行？", isPresented: Binding(
            get: { pendingCommand != nil },
            set: { if !$0 { pendingCommand = nil } }
        )) {
            Button("取消", role: .cancel) {
                let cmd = pendingCommand ?? command.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cmd.isEmpty {
                    output += "\n$ \(cmd)\n已取消，没有执行。\n"
                    command = ""
                }
                pendingCommand = nil
            }
            Button("执行", role: .destructive) {
                let cmd = pendingCommand ?? command.trimmingCharacters(in: .whitespacesAndNewlines)
                pendingCommand = nil
                if !cmd.isEmpty { execute(cmd) }
            }
        } message: {
            Text("\(pendingReason)：\n\(pendingCommand ?? "")")
        }
    }

    private func run() {
        let raw = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        guard raw.count <= 4000 else {
            output += "\n$ \(raw.prefix(80))…\n命令太长。\n"
            return
        }
        guard routes.socksPort != nil else {
            output += "\n$ \(raw)\n服务器没有连接，命令没有执行。\n"
            return
        }
        if let reason = ServerShell.dangerReason(raw) {
            pendingReason = reason
            pendingCommand = raw
            return
        }
        execute(raw)
    }

    private func execute(_ raw: String) {
        command = ""
        history.append(raw)
        running = true
        output += "\n$ \(raw)\n"
        Task {
            defer { running = false }
            do {
                let result = try await routes.runServerCommand(raw, timeout: 120)
                output += ServerShell.display(result) + "\n"
            } catch {
                output += "错误：\(error.localizedDescription)\n"
            }
        }
    }
}
