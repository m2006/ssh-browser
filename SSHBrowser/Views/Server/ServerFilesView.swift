import SwiftUI

/// 1.9.0：文件可以浏览、打开编辑、保存、新建和删除。删除前确认。
struct ServerFilesView: View {
    @EnvironmentObject private var routes: RouteCenter
    @State private var path = "/"
    @State private var entries: [String] = []
    @State private var loading = false
    @State private var error: String?
    @State private var notice: String?
    @State private var editing: ServerFileEditTarget?
    @State private var pendingDelete: String?
    @State private var showNewFile = false
    @State private var showNewFolder = false
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    TextField("/path/to/folder", text: $path)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13, design: .monospaced))
                        .onSubmit { Task { await loadDirectory() } }
                    Button("打开") {
                        Task { await loadDirectory() }
                    }
                    .disabled(loading)
                    Button {
                        path = parent(path)
                        Task { await loadDirectory() }
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .disabled(loading || path == "/")
                }
            }

            if let error {
                Section {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            if let notice {
                Section {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                                path = ServerFiles.join(path, name)
                                Task { await loadDirectory() }
                            } else {
                                editing = ServerFileEditTarget(path: ServerFiles.join(path, name), isNew: false)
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
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                let name = String(entry.dropLast(isDirectory ? 1 : 0))
                                pendingDelete = ServerFiles.join(path, name)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                let name = String(entry.dropLast(isDirectory ? 1 : 0))
                                pendingDelete = ServerFiles.join(path, name)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
        .lanFormBackground()
        .navigationTitle("文件")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        newName = ""
                        showNewFile = true
                    } label: {
                        Label("新建文件", systemImage: "doc.badge.plus")
                    }
                    Button {
                        newName = ""
                        showNewFolder = true
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(routes.socksPort == nil)
            }
        }
        .task { await loadDirectory() }
        .refreshable { await loadDirectory() }
        .sheet(item: $editing) { target in
            ServerFileEditorView(target: target) {
                Task { await loadDirectory() }
            }
            .environmentObject(routes)
        }
        .alert("删除？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("取消", role: .cancel) { pendingDelete = nil }
            Button("删除", role: .destructive) {
                guard let target = pendingDelete else { return }
                pendingDelete = nil
                Task { await delete(target) }
            }
        } message: {
            Text("将删除 \(pendingDelete ?? "")。目录只能在为空时删除。此操作不能撤销。")
        }
        .alert("新建文件", isPresented: $showNewFile) {
            TextField("文件名", text: $newName)
                .textInputAutocapitalization(.never)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard validName(name) else {
                    error = "文件名不能为空，也不能包含 /。"
                    return
                }
                editing = ServerFileEditTarget(path: ServerFiles.join(path, name), isNew: true)
            }
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("文件夹名", text: $newName)
                .textInputAutocapitalization(.never)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard validName(name) else {
                    error = "文件夹名不能为空，也不能包含 /。"
                    return
                }
                Task { await createFolder(ServerFiles.join(path, name)) }
            }
        }
    }

    private func validName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    private func parent(_ p: String) -> String {
        var trimmed = p
        while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let idx = trimmed.lastIndex(of: "/") else { return "/" }
        let up = String(trimmed[..<idx])
        return up.isEmpty ? "/" : up
    }

    private func loadDirectory() async {
        guard routes.socksPort != nil else {
            error = "先连接服务器。"
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        let command = "ls -1Ap --color=never " + ServerShell.quote(path)
        do {
            let raw = try await routes.runServerCommand(command)
            let (output, code) = ServerShell.splitExit(raw)
            if code != 0 {
                error = output.trimmingCharacters(in: .whitespacesAndNewlines)
                entries = []
                return
            }
            entries = output
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0 != "./" && $0 != "../" }
        } catch {
            self.error = error.localizedDescription
            entries = []
        }
    }

    private func delete(_ target: String) async {
        do {
            try await ServerFiles.delete(target, routes: routes)
            notice = "已删除 \(target)"
            await loadDirectory()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func createFolder(_ target: String) async {
        do {
            try await ServerFiles.makeDirectory(target, routes: routes)
            notice = "已新建 \(target)"
            await loadDirectory()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ServerFileEditTarget: Identifiable {
    let path: String
    let isNew: Bool
    var id: String { path + (isNew ? "#new" : "") }
}

struct ServerFileEditorView: View {
    @EnvironmentObject private var routes: RouteCenter
    @Environment(\.dismiss) private var dismiss
    let target: ServerFileEditTarget
    var onSaved: () -> Void

    @State private var text = ""
    @State private var original = ""
    @State private var loading = true
    @State private var saving = false
    @State private var readOnly = false
    @State private var error: String?
    @State private var confirmOverwrite = false
    @State private var confirmDiscard = false
    @State private var existsAlready = false

    private var changed: Bool { text != original }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                if readOnly {
                    Text("文件超过 \(ServerFiles.maxEditBytes / 1024) KB，只显示开头部分，不能在这里保存。")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(8)
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TextEditor(text: $text)
                        .font(.system(size: 13, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .disabled(readOnly)
                        .padding(.horizontal, 6)
                }
            }
            .navigationTitle((target.path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        if changed { confirmDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if target.isNew && !existsAlready {
                            Task { await save() }
                        } else {
                            confirmOverwrite = true
                        }
                    } label: {
                        if saving { ProgressView() } else { Text("保存").fontWeight(.semibold) }
                    }
                    .disabled(loading || saving || readOnly || (!changed && !target.isNew))
                }
            }
            .task { await load() }
            .interactiveDismissDisabled(changed)
            .alert("覆盖原文件？", isPresented: $confirmOverwrite) {
                Button("取消", role: .cancel) {}
                Button("覆盖保存", role: .destructive) { Task { await save() } }
            } message: {
                Text("保存会覆盖 \(target.path) 的现有内容。")
            }
            .alert("放弃修改？", isPresented: $confirmDiscard) {
                Button("继续编辑", role: .cancel) {}
                Button("放弃", role: .destructive) { dismiss() }
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        guard routes.socksPort != nil else {
            error = "服务器没有连接。"
            readOnly = true
            return
        }
        do {
            existsAlready = try await ServerFiles.exists(target.path, routes: routes)
            if target.isNew && !existsAlready {
                text = ""
                original = ""
                return
            }
            let result = try await ServerFiles.read(target.path, routes: routes)
            text = result.text
            original = result.text
            readOnly = result.truncated
        } catch {
            self.error = error.localizedDescription
            readOnly = true
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await ServerFiles.write(target.path, text: text, routes: routes)
            original = text
            existsAlready = true
            error = nil
            onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
