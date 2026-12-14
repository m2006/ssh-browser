import SwiftUI

struct ServerConsoleView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var routes: RouteCenter
    @Environment(\.colorScheme) private var scheme
    @State private var command = ""
    @State private var output = "只读终端。支持 ls / cat / tail / grep / df / free / ps / systemctl status / docker ps 等。\n"
    @State private var running = false
    @State private var history: [String] = []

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
                    TextField("输入只读命令", text: $command)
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
    }

    private func run() {
        let raw = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        if let error = ServerReadOnlyGuard.validate(raw) {
            output += "\n$ \(raw)\n\(error)\n"
            return
        }
        command = ""
        history.append(raw)
        running = true
        output += "\n$ \(raw)\n"
        Task {
            defer { running = false }
            do {
                let result = try await routes.runReadOnlyCommand(raw)
                output += result.trimmingCharacters(in: .newlines) + "\n"
            } catch {
                output += "错误：\(error.localizedDescription)\n"
            }
        }
    }
}
