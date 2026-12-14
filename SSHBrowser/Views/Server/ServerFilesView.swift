import SwiftUI

struct ServerFilesView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var routes: RouteCenter
    @Environment(\.colorScheme) private var scheme
    @State private var path = "/"
    @State private var entries: [String] = []
    @State private var preview = ""
    @State private var previewName = ""
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    TextField("/path/to/folder", text: $path)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13, design: .monospaced))
                    Button("打开") {
                        Task { await loadDirectory() }
                    }
                    .disabled(loading)
                }
                if !previewName.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(previewName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Button("关闭") {
                                preview = ""
                                previewName = ""
                            }
                            .font(.caption)
                        }
                        ScrollView {
                            Text(preview)
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 220)
                    }
                }
            }

            if let error {
                Section {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Section("目录") {
                if loading {
                    ProgressView()
                } else if entries.isEmpty {
                    Text("这个目录没有可显示的文件。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(entries, id: \.self) { entry in
                        let isDirectory = entry.hasSuffix("/")
                        Button {
                            let name = String(entry.dropLast(isDirectory ? 1 : 0))
                            if isDirectory {
                                path = join(path, name)
                                Task { await loadDirectory() }
                            } else {
                                Task { await readFile(join(path, name)) }
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isDirectory ? "folder" : "doc.text")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                Text(entry)
                                    .font(.system(size: 13, design: .monospaced))
                                    .lineLimit(1)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if isDirectory {
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .lanFormBackground()
        .navigationTitle("文件")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadDirectory()
        }
        .refreshable {
            await loadDirectory()
        }
    }

    private func loadDirectory() async {
        guard routes.socksPort != nil else {
            error = "先连接服务器。"
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        let command = "ls -1Ap --color=never " + ServerReadOnlyGuard.quote(path)
        do {
            let output = try await routes.runReadOnlyCommand(command)
            entries = output
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        } catch {
            self.error = error.localizedDescription
            entries = []
        }
    }

    private func readFile(_ file: String) async {
        guard routes.socksPort != nil else { return }
        error = nil
        do {
            let output = try await routes.runReadOnlyCommand(
                "head -c 200000 -- " + ServerReadOnlyGuard.quote(file)
            )
            preview = output
            previewName = file
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func join(_ base: String, _ name: String) -> String {
        if base == "/" { return "/" + name }
        return base.hasSuffix("/") ? base + name : base + "/" + name
    }
}
