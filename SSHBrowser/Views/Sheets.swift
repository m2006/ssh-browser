import SwiftUI

struct TabsSheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.tabs) { tab in
                    Button {
                        model.selectTab(tab.id)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tab.title.isEmpty ? "新标签" : tab.title)
                                .foregroundStyle(LanTheme.text)
                            Text(tab.url.absoluteString)
                                .font(.caption)
                                .foregroundStyle(LanTheme.secondary)
                                .lineLimit(1)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            model.closeTab(tab.id)
                        } label: {
                            Label("关闭", systemImage: "xmark")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LanTheme.bg)
            .navigationTitle("标签页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.newTab()
                        dismiss()
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct BookmarksSheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.bookmarks.items.isEmpty {
                    Text("还没有书签")
                        .foregroundStyle(LanTheme.secondary)
                }
                ForEach(model.bookmarks.items) { item in
                    Button {
                        if let url = URL(string: item.url) {
                            model.openURL(url)
                        }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).foregroundStyle(LanTheme.text)
                            Text(item.url).font(.caption).foregroundStyle(LanTheme.secondary).lineLimit(1)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            model.bookmarks.remove(item.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LanTheme.bg)
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct HistorySheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.history.items.isEmpty {
                    Text("还没有历史记录")
                        .foregroundStyle(LanTheme.secondary)
                }
                ForEach(model.history.items) { item in
                    Button {
                        if let url = URL(string: item.url) {
                            model.openURL(url)
                        }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).foregroundStyle(LanTheme.text)
                            Text(item.url).font(.caption).foregroundStyle(LanTheme.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LanTheme.bg)
            .navigationTitle("历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清除", role: .destructive) {
                        model.history.clear()
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct DownloadsSheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @State private var sharePath: URL?

    var body: some View {
        NavigationStack {
            List {
                if model.downloads.items.isEmpty {
                    Text("还没有下载文件")
                        .foregroundStyle(LanTheme.secondary)
                }
                ForEach(model.downloads.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.fileName).foregroundStyle(LanTheme.text)
                        Text(byteText(item.byteCount))
                            .font(.caption)
                            .foregroundStyle(LanTheme.secondary)
                        Button("分享") {
                            sharePath = URL(fileURLWithPath: item.localPath)
                        }
                        .foregroundStyle(LanTheme.accent)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            model.downloads.remove(item.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(LanTheme.bg)
            .navigationTitle("下载")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) {
                        model.downloads.clear()
                    }
                }
            }
            .sheet(item: Binding(
                get: { sharePath.map { FileShare(url: $0) } },
                set: { sharePath = $0?.url }
            )) { file in
                ActivityView(items: [file.url])
            }
        }
        .preferredColorScheme(.dark)
    }

    private func byteText(_ count: Int64) -> String {
        if count <= 0 { return "大小未知" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: count)
    }
}

private struct FileShare: Identifiable {
    let url: URL
    var id: String { url.path }
}

struct SettingsSheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss
    private var routes: RouteCenter { model.routes }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("线路")
                            .font(.headline)
                            .foregroundStyle(LanTheme.text)
                        ForEach(RouteMode.allCases) { mode in
                            Button {
                                routes.mode = mode
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(mode.title)
                                            .foregroundStyle(LanTheme.text)
                                        Text(mode.detail)
                                            .font(.footnote)
                                            .foregroundStyle(LanTheme.secondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer()
                                    if routes.mode == mode {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(LanTheme.accent)
                                    }
                                }
                                .padding(12)
                                .lanGlassField(radius: 14)
                            }
                        }
                    }
                    .lanCard()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("我的 SSH")
                            .font(.headline)
                            .foregroundStyle(LanTheme.text)
                        Text("只填写你自己的服务器。当前不做主机指纹校验，不要填别人的机器。密码和私钥保存在本机钥匙串。")
                            .font(.footnote)
                            .foregroundStyle(LanTheme.secondary)

                        field("服务器", text: Binding(get: { routes.host }, set: { routes.host = $0 }))
                        field("端口", text: Binding(get: { routes.portText }, set: { routes.portText = $0 }))
                            .keyboardType(.numberPad)
                        field("用户名", text: Binding(get: { routes.username }, set: { routes.username = $0 }))
                        SecureField("密码", text: Binding(get: { routes.password }, set: { routes.password = $0 }))
                            .padding(12)
                            .lanGlassField(radius: 12)
                            .foregroundStyle(LanTheme.text)
                        Text("或未加密私钥（OpenSSH Ed25519 / RSA）")
                            .font(.footnote)
                            .foregroundStyle(LanTheme.secondary)
                        TextEditor(text: Binding(get: { routes.privateKey }, set: { routes.privateKey = $0 }))
                            .frame(minHeight: 100)
                            .padding(8)
                            .lanGlassField(radius: 12)
                            .foregroundStyle(LanTheme.text)
                            .scrollContentBackground(.hidden)

                        Text(routes.status)
                            .font(.footnote)
                            .foregroundStyle(LanTheme.secondary)

                        HStack(spacing: 10) {
                            Button {
                                Task { await routes.connect() }
                            } label: {
                                Text(routes.isConnecting ? "连接中…" : "连接")
                            }
                            .buttonStyle(PrimaryButtonStyle(enabled: !routes.isConnecting))
                            .disabled(routes.isConnecting)

                            Button {
                                routes.disconnect()
                            } label: {
                                Text("断开")
                            }
                            .buttonStyle(QuietButtonStyle())
                        }
                    }
                    .lanCard()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("关于")
                            .font(.headline)
                            .foregroundStyle(LanTheme.text)
                        Text("澜浏览器 1.0.0")
                            .foregroundStyle(LanTheme.secondary)
                        Text("应用内 SSH 代理浏览器。不是系统 VPN。网页翻译优先用本机翻译，不会把页面发给第三方翻译网站。搜索默认走必应中国站，也会走当前线路。")
                            .font(.footnote)
                            .foregroundStyle(LanTheme.secondary)
                    }
                    .lanCard()
                }
                .padding(16)
            }
            .background(LanTheme.bg.ignoresSafeArea())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(LanTheme.secondary)
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(12)
                .lanGlassField(radius: 12)
                .foregroundStyle(LanTheme.text)
        }
    }
}
