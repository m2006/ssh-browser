import PhotosUI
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
    @EnvironmentObject private var routes: RouteCenter
    @EnvironmentObject private var prefs: PreferencesStore
    @EnvironmentObject private var blocker: ContentBlocker
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @State private var clearHistory = true
    @State private var clearCookies = true
    @State private var clearCache = true

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.1"
    }

    var body: some View {
        NavigationStack {
            Form {
                accountSection
                networkSection
                privacySection
                browsingSection
                agentSection
                aboutSection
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

    // MARK: - 账号

    private var accountSection: some View {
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
            Text("账号")
        } footer: {
            Text("只保存网页登录状态，不收集谷歌密码，也不会上传账号信息。")
        }
    }

    // MARK: - 网络

    private var networkSection: some View {
        Section {
            NavigationLink {
                ProxySettingsView()
                    .environmentObject(model)
            } label: {
                HStack {
                    Label("代理", systemImage: "network")
                    Spacer()
                    Text(routes.modeSummary).foregroundStyle(.secondary)
                }
            }

            NavigationLink {
                SecuritySettingsView()
                    .environmentObject(model)
                    .environmentObject(routes)
                    .environmentObject(prefs)
                    .environmentObject(blocker)
            } label: {
                HStack {
                    Label("连接安全", systemImage: "lock.shield")
                    Spacer()
                    Text(prefs.blockInsecureHTTP ? "已拦截 HTTP" : "标准")
                        .foregroundStyle(.secondary)
                }
            }

            LabeledContent("状态") {
                Text(routes.status)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        } header: {
            Text("网络")
        } footer: {
            Text("应用内代理，不是系统 VPN。选了代理但还没就绪时，不会偷偷直连目标网站。")
        }
    }

    // MARK: - 隐私与安全

    private var privacySection: some View {
        Section {
            Toggle(isOn: Binding(get: { blocker.blockAds }, set: { blocker.blockAds = $0 })) {
                Label("一键拦截广告与追踪", systemImage: "shield.lefthalf.filled")
            }

            NavigationLink {
                BlockingSettingsView()
                    .environmentObject(blocker)
                    .environmentObject(model.plugins)
            } label: {
                HStack {
                    Text("拦截规则")
                    Spacer()
                    Text(blocker.summary).foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: Binding(get: { prefs.incognitoOnLaunch }, set: { prefs.incognitoOnLaunch = $0 })) {
                Label("启动时进入无痕模式", systemImage: "eyeglasses")
            }

            Toggle("历史记录", isOn: $clearHistory)
            Toggle("Cookie 与网站数据", isOn: $clearCookies)
            Toggle("缓存", isOn: $clearCache)
            Button("清除浏览数据…", role: .destructive) {
                confirmClear = true
            }
            .disabled(!clearHistory && !clearCookies && !clearCache)
        } header: {
            Text("隐私与安全")
        } footer: {
            Text("广告拦截规则完全在本机编译运行，不联网、不上报。无痕标签页使用独立存储，关闭后不留记录。")
        }
    }

    // MARK: - 浏览与外观

    private var browsingSection: some View {
        Section {
            NavigationLink {
                SearchEngineSettingsView()
                    .environmentObject(model)
                    .environmentObject(prefs)
                    .environmentObject(model.favicons)
            } label: {
                HStack {
                    Text("搜索引擎")
                    Spacer()
                    Text(prefs.searchEngine.title)
                        .foregroundStyle(.secondary)
                }
            }

            NavigationLink {
                StartPageSettingsView()
                    .environmentObject(model)
            } label: {
                Text("新标签页主题")
            }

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

            Picker("外观", selection: Binding(get: { prefs.appearance }, set: { prefs.appearance = $0 })) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Picker("网页深色", selection: Binding(get: { prefs.webDarkMode }, set: { prefs.webDarkMode = $0 })) {
                ForEach(WebDarkMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Text(prefs.webDarkMode.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Toggle("强制深色（不支持深色的网站）", isOn: Binding(get: { prefs.forceWebDark }, set: { prefs.forceWebDark = $0 }))
        } header: {
            Text("浏览与外观")
        } footer: {
            Text("网页深色优先让站点自己的配色生效。强制深色只在本机改样式，不会把页面发给第三方。")
        }
    }

    // MARK: - 智能体

    private var agentSection: some View {
        Section {
            NavigationLink {
                AgentSettingsView()
                    .environmentObject(model.agent)
            } label: {
                HStack {
                    Label("智能体", systemImage: "sparkles")
                    Spacer()
                    Text(model.agent.statusLine)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            NavigationLink {
                PluginSettingsView()
                    .environmentObject(model.plugins)
            } label: {
                HStack {
                    Label("插件与扩展", systemImage: "puzzlepiece.extension")
                    Spacer()
                    Text(model.plugins.plugins.isEmpty ? "未安装" : "\(model.plugins.enabledCount)/\(model.plugins.plugins.count) 启用")
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("扩展能力")
        } footer: {
            Text("智能体使用你自己填写的接口，密钥只存在本机钥匙串。插件只运行页面内的 content_scripts，不能读取你的其他 App 数据。")
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            LabeledContent("版本", value: appVersion)
            Text("澜览是带应用内代理的完整浏览器，不是系统 VPN，也不是 Google 官方 Chrome。网页翻译用本机翻译，不会把页面发给第三方翻译网站。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("关于")
        }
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

// MARK: - 连接安全

struct SecuritySettingsView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var routes: RouteCenter
    @EnvironmentObject private var prefs: PreferencesStore
    @EnvironmentObject private var blocker: ContentBlocker
    @State private var confirmForget = false

    var body: some View {
        Form {
            Section {
                Toggle("HTTPS 优先", isOn: Binding(get: { blocker.httpsUpgrade }, set: { blocker.httpsUpgrade = $0 }))
                Toggle("拦截明文 HTTP 页面", isOn: Binding(get: { prefs.blockInsecureHTTP }, set: { prefs.blockInsecureHTTP = $0 }))
                Toggle("地址栏显示完整网址", isOn: Binding(get: { prefs.showFullAddress }, set: { prefs.showFullAddress = $0 }))
            } header: {
                Text("网页安全")
            } footer: {
                Text("HTTPS 优先会把能升级的 http 页面自动换成 https。拦截 HTTP 会直接阻止明文页面，避免在公共 Wi-Fi 下被窃听。")
            }

            Section {
                if let fingerprint = routes.hostKeyFingerprint {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已信任的主机指纹")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(fingerprint)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    Button("清除指纹", role: .destructive) {
                        confirmForget = true
                    }
                } else {
                    Text("还没有记录过 SSH 主机指纹。第一次连接时会自动记录。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("SSH 主机校验")
            } footer: {
                Text("首次连接会记录服务器指纹，之后每次连接都会比对。如果服务器密钥被换掉，连接会被拒绝，防止中间人冒充。")
            }
        }
        .navigationTitle("连接安全")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清除主机指纹？", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                routes.forgetHostKey()
                model.flash("已清除主机指纹", good: true)
            }
            Button("取消", role: .cancel) {}
        }
    }
}

// MARK: - 广告与追踪拦截

struct BlockingSettingsView: View {
    @EnvironmentObject private var blocker: ContentBlocker
    @EnvironmentObject private var plugins: PluginStore

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { blocker.blockAds }, set: { blocker.blockAds = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("广告与追踪拦截")
                        Text("内置 \(ContentBlocker.adDomainCount) 个常见广告 / 统计域名")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Toggle("HTTPS 优先", isOn: Binding(get: { blocker.httpsUpgrade }, set: { blocker.httpsUpgrade = $0 }))
            } footer: {
                Text("开启后对新打开的页面生效。规则在本机编译，不上传任何浏览数据。")
            }

            Section {
                NavigationLink {
                    PluginSettingsView()
                        .environmentObject(plugins)
                } label: {
                    HStack {
                        Text("自定义拦截规则")
                        Spacer()
                        Text(plugins.plugins.isEmpty ? "未安装" : "\(plugins.plugins.count) 个插件")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("进阶")
            } footer: {
                Text("可导入 Safari 拦截规则 JSON 或简易广告规则列表，补充内置规则没覆盖的站点。")
            }

            if let error = blocker.lastError, !error.isEmpty {
                Section {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("广告与追踪拦截")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ProxySettingsView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var routes: RouteCenter
    @EnvironmentObject private var prefs: PreferencesStore

    var body: some View {
        Form {
            Section {
                Picker("线路", selection: Binding(get: { routes.mode }, set: { routes.mode = $0 })) {
                    ForEach(RouteMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                Text(routes.mode.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                LabeledContent("状态") {
                    Text(routes.status)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("代理方式")
            }

            if routes.mode == .ssh {
                Section {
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
                    Toggle("掉线后自动重连", isOn: Binding(get: { routes.autoReconnect }, set: { routes.autoReconnect = $0 }))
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
                    Text("我的 SSH")
                } footer: {
                    Text("应用内本地 SOCKS，不是系统 VPN。首次连接会记录 SSH 主机指纹，之后自动比对。密码和私钥保存在本机钥匙串。关闭「掉线后自动重连」时，断线会停在未连接状态。")
                }
            }

            if routes.mode == .httpProxy {
                Section {
                    TextField("主机", text: Binding(get: { routes.httpHost }, set: {
                        routes.httpHost = $0
                        routes.saveExternalProxySecrets()
                    }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    TextField("端口", text: Binding(get: { routes.httpPortText }, set: {
                        routes.httpPortText = $0
                        routes.saveExternalProxySecrets()
                    }))
                    .keyboardType(.numberPad)
                    TextField("用户名（可选）", text: Binding(get: { routes.httpUsername }, set: {
                        routes.httpUsername = $0
                        routes.saveExternalProxySecrets()
                    }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    SecureField("密码（可选）", text: Binding(get: { routes.httpPassword }, set: {
                        routes.httpPassword = $0
                        routes.saveExternalProxySecrets()
                    }))
                } header: {
                    Text("HTTP 代理")
                } footer: {
                    Text("使用系统 ProxyConfiguration 的 HTTP CONNECT。只填你自己的代理服务器；不要订阅第三方公共列表。用户名密码会交给系统代理配置。")
                }
            }

            if routes.mode == .socks5Proxy {
                Section {
                    TextField("主机", text: Binding(get: { routes.socks5Host }, set: {
                        routes.socks5Host = $0
                        routes.saveExternalProxySecrets()
                    }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    TextField("端口", text: Binding(get: { routes.socks5PortText }, set: {
                        routes.socks5PortText = $0
                        routes.saveExternalProxySecrets()
                    }))
                    .keyboardType(.numberPad)
                    TextField("用户名（可选）", text: Binding(get: { routes.socks5Username }, set: {
                        routes.socks5Username = $0
                        routes.saveExternalProxySecrets()
                    }))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    SecureField("密码（可选）", text: Binding(get: { routes.socks5Password }, set: {
                        routes.socks5Password = $0
                        routes.saveExternalProxySecrets()
                    }))
                } header: {
                    Text("SOCKS5 代理")
                } footer: {
                    Text("直接配给 WebView，不再套一层 SSH。只填你自己的 SOCKS5 服务器。")
                }
            
            if routes.mode == .smart {
                Section {
                    Picker("默认动作", selection: Binding(get: { routes.smartDefaultAction }, set: {
                        routes.smartDefaultAction = $0
                        routes.saveSmartSettings()
                    })) {
                        ForEach(SmartRouteAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    Picker("代理线路", selection: Binding(get: { routes.smartUpstreamKind }, set: {
                        routes.smartUpstreamKind = $0
                        routes.saveSmartSettings()
                    })) {
                        ForEach(SmartUpstreamKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                } header: {
                    Text("智能切换")
                } footer: {
                    Text("没有命中规则时用默认动作。按规则应走代理但线路未就绪时，这条连接会失败，不会偷偷直连。WKWebView 本身不能按请求分流，所以这里用本地 SOCKS 转发。")
                }

                Section {
                    ForEach(routes.smartRules) { rule in
                        HStack {
                            TextField("域名", text: Binding(get: { rule.pattern }, set: { newValue in
                                var updated = rule
                                updated.pattern = newValue
                                routes.updateSmartRule(updated)
                            }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            Picker("", selection: Binding(get: { rule.action }, set: { newValue in
                                var updated = rule
                                updated.action = newValue
                                routes.updateSmartRule(updated)
                            })) {
                                ForEach(SmartRouteAction.allCases) { action in
                                    Text(action.title).tag(action)
                                }
                            }
                            .labelsHidden()
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                routes.removeSmartRule(id: rule.id)
                            } label: { Label("删除", systemImage: "trash") }
                        }
                    }
                    Button("添加规则") {
                        routes.addSmartRule(pattern: "example.com", action: .proxy)
                    }
                } header: {
                    Text("规则")
                } footer: {
                    Text("域名用后缀匹配，例如 google.com 会匹配 www.google.com；也可用 *.youtube.com。")
                }

                if routes.smartUpstreamKind == .ssh {
                    Section {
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
                        HStack {
                            Button(routes.isConnecting ? "连接中…" : "连接") {
                                Task { await routes.connect() }
                            }
                            .disabled(routes.isConnecting)
                            Spacer()
                            Button("断开", role: .destructive) { routes.disconnect() }
                        }
                    } header: {
                        Text("智能切换 · 我的 SSH")
                    }
                }

                if routes.smartUpstreamKind == .httpProxy {
                    Section {
                        TextField("主机", text: Binding(get: { routes.httpHost }, set: { routes.httpHost = $0; routes.saveExternalProxySecrets() }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("端口", text: Binding(get: { routes.httpPortText }, set: { routes.httpPortText = $0; routes.saveExternalProxySecrets() }))
                            .keyboardType(.numberPad)
                        TextField("用户名（可选）", text: Binding(get: { routes.httpUsername }, set: { routes.httpUsername = $0; routes.saveExternalProxySecrets() }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密码（可选）", text: Binding(get: { routes.httpPassword }, set: { routes.httpPassword = $0; routes.saveExternalProxySecrets() }))
                    } header: {
                        Text("智能切换 · HTTP 代理")
                    }
                }

                if routes.smartUpstreamKind == .socks5Proxy {
                    Section {
                        TextField("主机", text: Binding(get: { routes.socks5Host }, set: { routes.socks5Host = $0; routes.saveExternalProxySecrets() }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("端口", text: Binding(get: { routes.socks5PortText }, set: { routes.socks5PortText = $0; routes.saveExternalProxySecrets() }))
                            .keyboardType(.numberPad)
                        TextField("用户名（可选）", text: Binding(get: { routes.socks5Username }, set: { routes.socks5Username = $0; routes.saveExternalProxySecrets() }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密码（可选）", text: Binding(get: { routes.socks5Password }, set: { routes.socks5Password = $0; routes.saveExternalProxySecrets() }))
                    } header: {
                        Text("智能切换 · SOCKS5 代理")
                    }
                }
            }
}
        }
        .navigationTitle("代理")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StartPageSettingsView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var startPage: StartPageStore
    @State private var photoItem: PhotosPickerItem?
    @State private var editingShortcut: StartShortcut?
    @State private var draftTitle = ""
    @State private var draftURL = ""
    @State private var showAddShortcut = false

    var body: some View {
        Form {
            Section {
                Picker("背景", selection: Binding(get: { startPage.backgroundKind }, set: { kind in
                    if kind != .customImage {
                        startPage.backgroundKind = kind
                    } else if startPage.customImage != nil {
                        startPage.backgroundKind = .customImage
                    }
                })) {
                    ForEach(StartBackgroundKind.allCases.filter { $0 != .customImage }) { kind in
                        Text(kind.title).tag(kind)
                    }
                    if startPage.customImage != nil {
                        Text(StartBackgroundKind.customImage.title).tag(StartBackgroundKind.customImage)
                    }
                }
                PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                    Label(startPage.customImage == nil ? "从相册选择背景" : "更换相册背景", systemImage: "photo")
                }
                if startPage.customImage != nil {
                    Button("移除相册背景", role: .destructive) {
                        startPage.clearCustomImage()
                    }
                }
            } header: {
                Text("背景")
            } footer: {
                Text("内置纯色和柔和渐变；也可以选一张相册图片。背景只保存在本机。")
            }

            Section("显示内容") {
                Toggle("显示时间日期", isOn: Binding(get: { startPage.showClock }, set: { startPage.showClock = $0 }))
                Toggle("显示「澜览」标题", isOn: Binding(get: { startPage.showTitle }, set: { startPage.showTitle = $0 }))
                Toggle("显示快捷方式", isOn: Binding(get: { startPage.showShortcuts }, set: { startPage.showShortcuts = $0 }))
            }

            Section {
                ForEach(startPage.shortcuts) { item in
                    Button {
                        editingShortcut = item
                        draftTitle = item.title
                        draftURL = item.url
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).foregroundStyle(.primary)
                            Text(item.url)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            startPage.removeShortcut(item.id)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
                Button {
                    draftTitle = ""
                    draftURL = ""
                    showAddShortcut = true
                } label: {
                    Label("添加快捷方式", systemImage: "plus")
                }
                Button("恢复默认快捷方式") {
                    startPage.resetShortcuts()
                }
            } header: {
                Text("快捷方式")
            } footer: {
                Text("新标签页中间可以切换搜索引擎；这里的快捷方式可以自己增删改名。")
            }
        }
        .navigationTitle("新标签页主题")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    if startPage.saveCustomImage(image) {
                        model.flash("已更新新标签页背景", good: true)
                    } else {
                        model.flash("保存背景失败", good: false)
                    }
                }
                photoItem = nil
            }
        }
        .sheet(item: $editingShortcut) { item in
            NavigationStack {
                Form {
                    TextField("名称", text: $draftTitle)
                    TextField("网址", text: $draftURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                .navigationTitle("编辑快捷方式")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { editingShortcut = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            startPage.updateShortcut(item.id, title: draftTitle, url: draftURL)
                            editingShortcut = nil
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showAddShortcut) {
            NavigationStack {
                Form {
                    TextField("名称", text: $draftTitle)
                    TextField("网址", text: $draftURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                .navigationTitle("添加快捷方式")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showAddShortcut = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("添加") {
                            startPage.addShortcut(title: draftTitle, url: draftURL)
                            showAddShortcut = false
                        }
                        .disabled(draftURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
}

struct SearchEngineSettingsView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var prefs: PreferencesStore
    @EnvironmentObject private var favicons: FaviconStore
    @State private var showAdd = false
    @State private var editing: SearchEngineItem?
    @State private var draftTitle = ""
    @State private var draftTemplate = ""
    @State private var formError: String?
    @State private var logoTargetID: String?
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        Form {
            Section {
                ForEach(prefs.searchEngines) { engine in
                    HStack(spacing: 12) {
                        Button {
                            prefs.selectEngine(engine.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: prefs.selectedSearchEngineID == engine.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(prefs.selectedSearchEngineID == engine.id ? Color.accentColor : Color.secondary)
                                SearchEngineLogoView(engine: engine, favicons: favicons, size: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(engine.title).foregroundStyle(.primary)
                                    Text(engine.template)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                        Menu {
                            Button("更换 Logo") { logoTargetID = engine.id }
                            if engine.customLogoFileName != nil {
                                Button("恢复自动 Logo", role: .destructive) {
                                    prefs.clearEngineLogo(id: engine.id)
                                    model.ensureStartPageLogos()
                                }
                            }
                            if !engine.isBuiltIn {
                                Button("编辑") {
                                    editing = engine
                                    draftTitle = engine.title
                                    draftTemplate = engine.template
                                    formError = nil
                                }
                                Button("删除", role: .destructive) {
                                    prefs.removeEngine(id: engine.id)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Button {
                    draftTitle = ""
                    draftTemplate = "https://example.com/search?q=%s"
                    formError = nil
                    showAdd = true
                } label: {
                    Label("添加搜索引擎", systemImage: "plus")
                }
            } footer: {
                Text("模板示例：https://www.example.com/search?q=%s 或使用 {searchTerms}。添加后会尝试抓取该站点自己的 favicon（走当前线路）。")
            }
        }
        .navigationTitle("搜索引擎")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.ensureStartPageLogos() }
        .sheet(isPresented: $showAdd) { engineEditor(isNew: true) }
        .sheet(item: $editing) { _ in engineEditor(isNew: false) }
        .sheet(isPresented: Binding(
            get: { logoTargetID != nil },
            set: { if !$0 { logoTargetID = nil; photoItem = nil } }
        )) {
            NavigationStack {
                Form {
                    PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                        Label("从相册选择 Logo", systemImage: "photo")
                    }
                    Text("Logo 只保存在本机，用于新标签页搜索框和设置列表。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .navigationTitle("更换 Logo")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") {
                            logoTargetID = nil
                            photoItem = nil
                        }
                    }
                }
            }
            .presentationDetents([.medium])
            .onChange(of: photoItem) { _, item in
                guard let item, let target = logoTargetID else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        if prefs.setEngineLogo(id: target, image: image) {
                            model.flash("已更新搜索引擎 Logo", good: true)
                        } else {
                            model.flash("保存 Logo 失败", good: false)
                        }
                    }
                    photoItem = nil
                    logoTargetID = nil
                }
            }
        }
    }

    @ViewBuilder
    private func engineEditor(isNew: Bool) -> some View {
        NavigationStack {
            Form {
                TextField("名称", text: $draftTitle)
                TextField("搜索网址模板", text: $draftTemplate)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                if let formError {
                    Text(formError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Text("在网址里用 %s 或 {searchTerms} 表示要搜索的词。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle(isNew ? "添加搜索引擎" : "编辑搜索引擎")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        showAdd = false
                        editing = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "添加" : "保存") {
                        if isNew {
                            if let err = prefs.addEngine(title: draftTitle, template: draftTemplate) {
                                formError = err
                            } else {
                                showAdd = false
                                model.ensureStartPageLogos()
                            }
                        } else if let editing {
                            if let err = prefs.updateEngine(id: editing.id, title: draftTitle, template: draftTemplate) {
                                formError = err
                            } else {
                                self.editing = nil
                                model.ensureStartPageLogos()
                            }
                        }
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}


struct AgentSettingsView: View {
    @EnvironmentObject private var agent: AgentStore
    @State private var apiKeyDraft = ""
    @State private var saveMessage: String?
    @State private var revealKey = false

    var body: some View {
        Form {
            Section {
                TextField("接口地址", text: $agent.baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("模型名", text: $agent.modelName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if revealKey {
                    TextField("API 密钥", text: $apiKeyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField(agent.hasAPIKey ? "API 密钥（已保存，输入新值可替换）" : "API 密钥", text: $apiKeyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Toggle("显示密钥", isOn: $revealKey)
                Button("保存密钥") {
                    do {
                        try agent.setAPIKey(apiKeyDraft)
                        apiKeyDraft = ""
                        saveMessage = agent.hasAPIKey ? "密钥已保存到钥匙串" : "已清除密钥"
                    } catch {
                        saveMessage = error.localizedDescription
                    }
                }
                if agent.hasAPIKey {
                    Button("清除密钥", role: .destructive) {
                        try? agent.setAPIKey("")
                        apiKeyDraft = ""
                        saveMessage = "已清除密钥"
                    }
                }
                if let saveMessage {
                    Text(saveMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("OpenAI 兼容接口")
            } footer: {
                Text("地址可填 https://api.openai.com/v1 或完整的 …/chat/completions。密钥不会写入普通设置，只进本机钥匙串。澜览不内置任何第三方密钥。")
            }

            Section("状态") {
                LabeledContent("配置") {
                    Text(agent.isConfigured ? "可用" : "未完成")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("智能体")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if apiKeyDraft.isEmpty {
                apiKeyDraft = ""
            }
        }
    }
}
