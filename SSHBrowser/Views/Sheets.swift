import SwiftUI
import UIKit

struct TabsSheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(model.tabs) { tab in
                        TabCard(tab: tab) {
                            model.selectTab(tab.id)
                            dismiss()
                        } onClose: {
                            model.closeTab(tab.id)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("标签页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            model.newTab()
                            dismiss()
                        } label: {
                            Label("新标签页", systemImage: "plus")
                        }
                        Button {
                            model.newTab(incognito: true)
                            dismiss()
                        } label: {
                            Label("新无痕标签页", systemImage: "eyeglasses")
                        }
                        if model.canReopenClosedTab {
                            Button {
                                model.reopenClosedTab()
                                dismiss()
                            } label: {
                                Label("重新打开关闭的标签页", systemImage: "arrow.uturn.backward")
                            }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .preferredColorScheme(model.preferredColorScheme)
    }
}

private struct TabCard: View {
    let tab: BrowserTab
    var onSelect: () -> Void
    var onClose: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let data = tab.snapshotJPEG, let ui = UIImage(data: data) {
                            Image(uiImage: ui)
                                .resizable()
                                .scaledToFill()
                        } else {
                            ZStack {
                                Color(.secondarySystemBackground)
                                Image(systemName: tab.isStartPage ? "plus.square.on.square" : "globe")
                                    .font(.largeTitle)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
                    .clipped()

                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.45))
                            .font(.system(size: 22))
                            .padding(8)
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(tab.title.isEmpty ? "新标签页" : tab.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        if tab.isIncognito {
                            Image(systemName: "eyeglasses")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(tab.isStartPage ? (tab.isIncognito ? "无痕起始页" : "起始页") : (tab.url.host ?? tab.url.absoluteString))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tab.isIncognito ? Color.black.opacity(0.35) : Color(.secondarySystemBackground))
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tab.isIncognito ? Color.purple.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

struct BookmarksSheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.bookmarks.items.isEmpty {
                    ContentUnavailableView("还没有书签", systemImage: "bookmark", description: Text("浏览时点菜单里的书签，或从当前页加入。"))
                } else {
                    ForEach(model.bookmarks.items) { item in
                        Button {
                            if let url = URL(string: item.url) {
                                model.openURL(url)
                            }
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                Text(item.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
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
            }
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !model.activeTab.isStartPage {
                        Button {
                            model.toggleBookmark()
                        } label: {
                            Image(systemName: model.bookmarks.contains(url: model.activeTab.url.absoluteString) ? "bookmark.fill" : "bookmark")
                        }
                    }
                }
            }
        }
        .preferredColorScheme(model.preferredColorScheme)
    }
}

struct HistorySheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.history.items.isEmpty {
                    ContentUnavailableView("还没有历史记录", systemImage: "clock", description: Text("打开过的网页会出现在这里。"))
                } else {
                    ForEach(model.history.groupedByDay(), id: \.day) { group in
                        Section(dayTitle(group.day)) {
                            ForEach(group.items) { item in
                                Button {
                                    if let url = URL(string: item.url) {
                                        model.openURL(url)
                                    }
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.title)
                                        Text(item.url)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("历史记录")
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
        .preferredColorScheme(model.preferredColorScheme)
    }

    private func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "今天" }
        if cal.isDateInYesterday(day) { return "昨天" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateStyle = .medium
        return f.string(from: day)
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
                    ContentUnavailableView("还没有下载内容", systemImage: "arrow.down.circle", description: Text("网页里的下载会出现在这里。"))
                } else {
                    ForEach(model.downloads.items) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.fileName)
                                Text(byteText(item.byteCount))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("分享") {
                                sharePath = URL(fileURLWithPath: item.localPath)
                            }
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
            }
            .navigationTitle("下载内容")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if !model.downloads.items.isEmpty {
                        Button("清空", role: .destructive) {
                            model.downloads.clear()
                        }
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
        .preferredColorScheme(model.preferredColorScheme)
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
    @State private var confirmClear = false
    @State private var clearHistory = true
    @State private var clearCookies = true
    @State private var clearCache = true

    private var routes: RouteCenter { model.routes }
    private var prefs: PreferencesStore { model.prefs }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        GoogleAvatarView(account: model.googleAccount, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.googleAccount.statusTitle)
                            Text("网页登录 · 非 Chrome 同步")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(model.googleAccount.isSignedIn ? "管理" : "登录") {
                            dismiss()
                            model.openGoogleSignIn()
                        }
                    }
                    if model.googleAccount.isSignedIn {
                        Button("退出此浏览器的谷歌登录", role: .destructive) {
                            Task {
                                await model.googleAccount.signOutWebSession()
                                model.flash("已退出谷歌网页登录", good: true)
                            }
                        }
                    }
                } header: {
                    Text("谷歌账号")
                } footer: {
                    Text("在应用内打开 Google 登录页。不会收集谷歌密码，也不能同步官方 Chrome 的书签与密码。")
                }

                Section {
                    Picker("线路", selection: Binding(get: { routes.mode }, set: { routes.mode = $0 })) {
                        ForEach(RouteMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    LabeledContent("状态") {
                        Text(routes.status)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    TextField("服务器", text: Binding(get: { routes.host }, set: { routes.host = $0 }))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("端口", text: Binding(get: { routes.portText }, set: { routes.portText = $0 }))
                        .keyboardType(.numberPad)
                    TextField("用户名", text: Binding(get: { routes.username }, set: { routes.username = $0 }))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: Binding(get: { routes.password }, set: { routes.password = $0 }))
                    TextField("未加密私钥（OpenSSH Ed25519 / RSA）", text: Binding(get: { routes.privateKey }, set: { routes.privateKey = $0 }), axis: .vertical)
                        .lineLimit(3...8)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                    Toggle("打开时自动连接", isOn: Binding(get: { prefs.autoConnectSSH }, set: { prefs.autoConnectSSH = $0 }))
                    HStack {
                        Button(routes.isConnecting ? "连接中…" : "连接") {
                            Task { await routes.connect() }
                        }
                        .disabled(routes.isConnecting)
                        Spacer()
                        Button("断开", role: .destructive) {
                            routes.disconnect()
                        }
                    }
                } header: {
                    Text("SSH 代理")
                } footer: {
                    Text("应用内 SOCKS 代理，不是系统 VPN。主机指纹目前不校验。密码和私钥保存在本机钥匙串。")
                }

                Section("搜索引擎") {
                    Picker("搜索引擎", selection: Binding(get: { prefs.searchEngine }, set: { prefs.searchEngine = $0 })) {
                        ForEach(SearchEngine.allCases) { engine in
                            Text(engine.title).tag(engine)
                        }
                    }
                    Text(prefs.searchEngine.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("新标签页 / 主页") {
                    Picker("新标签页", selection: Binding(get: { prefs.newTabMode }, set: { prefs.newTabMode = $0 })) {
                        ForEach(NewTabMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    if prefs.newTabMode == .homepage {
                        TextField("主页网址", text: Binding(get: { prefs.homepage }, set: { prefs.homepage = $0 }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }
                }

                Section("外观") {
                    Picker("外观", selection: Binding(get: { prefs.appearance }, set: { prefs.appearance = $0 })) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Toggle("历史记录", isOn: $clearHistory)
                    Toggle("Cookie 与网站数据", isOn: $clearCookies)
                    Toggle("缓存", isOn: $clearCache)
                    Button("清除浏览数据…", role: .destructive) {
                        confirmClear = true
                    }
                    .disabled(!clearHistory && !clearCookies && !clearCache)
                } header: {
                    Text("隐私")
                } footer: {
                    Text("可分开勾选要清除的内容。")
                }

                Section("关于") {
                    LabeledContent("版本", value: "1.1.0")
                    Text("澜浏览器是带应用内 SSH 代理的完整浏览器，不是系统 VPN，也不是 Google 官方 Chrome。网页翻译用本机翻译，不会把页面发给第三方翻译网站。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            .confirmationDialog("清除所选浏览数据？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清除", role: .destructive) {
                    Task { await clearSelected() }
                }
                Button("取消", role: .cancel) {}
            }
        }
        .preferredColorScheme(model.preferredColorScheme)
    }

    private func clearSelected() async {
        if clearHistory {
            model.history.clear()
        }
        await BrowsingDataCleaner.clear(history: model.history, cookies: clearCookies, cache: clearCache)
        if clearCookies {
            await model.googleAccount.refreshFromCookies()
            if !model.googleAccount.isSignedIn {
                model.googleAccount.clearLocalIdentity()
            }
        }
        model.flash("已清除所选数据", good: true)
    }
}
