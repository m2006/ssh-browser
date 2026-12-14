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
            .background(LanBackground())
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
    @Environment(\.colorScheme) private var scheme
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
                                LanTheme.surface(scheme)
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
                .background(tab.isIncognito ? Color.black.opacity(0.35) : LanTheme.surface(scheme))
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
            .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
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
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        model.history.remove(item)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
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
    @EnvironmentObject private var fastDownloads: FastDownloadCenter
    @Environment(\.dismiss) private var dismiss
    @State private var sharePath: URL?
    @State private var newURL = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        TextField("粘贴 http/https 下载链接", text: $newURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Button("下载") {
                            startNewDownload()
                        }
                        .disabled(newURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } footer: {
                    Text("支持多连接分段下载、暂停和继续；下载完成后会出现在下面。")
                }

                if !fastDownloads.jobs.isEmpty {
                    Section("正在下载") {
                        ForEach(fastDownloads.jobs) { job in
                            FastDownloadRow(
                                job: job,
                                onPause: { fastDownloads.pause(job.id) },
                                onResume: {
                                    fastDownloads.resume(job.id, proxySpec: model.activeProxySpec)
                                },
                                onCancel: { fastDownloads.cancel(job.id) }
                            )
                        }
                    }
                }

                Section("已完成") {
                    if model.downloads.items.isEmpty {
                        ContentUnavailableView(
                            "还没有下载内容",
                            systemImage: "arrow.down.circle",
                            description: Text("网页里的下载会出现在这里。")
                        )
                    } else {
                        ForEach(model.downloads.items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.fileName)
                                        .lineLimit(1)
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
            }
            .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
            .navigationTitle("下载")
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

    private func startNewDownload() {
        let text = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            model.flash("下载链接无效", good: false)
            return
        }
        fastDownloads.enqueue(
            url: url,
            headers: [:],
            proxySpec: model.activeProxySpec
        )
        newURL = ""
    }

    private func byteText(_ count: Int64) -> String {
        if count <= 0 { return "大小未知" }
        return ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

private struct FastDownloadRow: View {
    let job: FastDownloadJob
    var onPause: () -> Void
    var onResume: () -> Void
    var onCancel: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(job.fileName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text(stateText)
                    .font(.caption2)
                    .foregroundStyle(stateColor)
                    .lineLimit(1)
            }

            if job.totalBytes > 0 {
                ProgressView(value: job.progress)
                    .tint(LanTheme.accent)
            } else {
                ProgressView()
                    .tint(LanTheme.accent)
            }

            HStack(spacing: 10) {
                Text(byteText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if job.speed > 0 {
                    Text("\(speedText)/s")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if job.supportsRanges {
                    Text("\(job.connections) 连接")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                controls
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var controls: some View {
        switch job.state {
        case .downloading, .preparing, .queued:
            Button(action: onPause) {
                Image(systemName: "pause.fill")
            }
            .buttonStyle(.borderless)
        case .paused, .failed(_):
            Button(action: onResume) {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
        }
        Button(role: .destructive, action: onCancel) {
            Image(systemName: "xmark")
        }
        .buttonStyle(.borderless)
    }

    private var stateText: String {
        switch job.state {
        case .queued, .preparing, .downloading, .paused:
            return job.state.title
        case .failed(let message):
            return message
        }
    }

    private var stateColor: Color {
        if case .failed = job.state { return .orange }
        if job.state == .paused { return .secondary }
        return .secondary
    }

    private var byteText: String {
        if job.totalBytes > 0 {
            return "\(ByteCountFormatter.string(fromByteCount: job.receivedBytes, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: job.totalBytes, countStyle: .file))"
        }
        return ByteCountFormatter.string(fromByteCount: job.receivedBytes, countStyle: .file)
    }

    private var speedText: String {
        ByteCountFormatter.string(fromByteCount: job.speed, countStyle: .file)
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

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    networkGroup
                    agentGroup
                    browsingGroup
                    privacyGroup
                    aboutGroup
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(LanBackground())
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(model.preferredColorScheme)
    }

    // MARK: - 网络

    private var networkGroup: some View {
        SettingsGroup("服务器与线路") {
            SettingsNavRow("network", "线路与服务器", detail: routes.modeSummary) {
                ProxySettingsView()
                    .environmentObject(model)
            }
            SettingsRowDivider()
            SettingsNavRow(
                "lock.shield",
                "连接安全",
                detail: prefs.blockInsecureHTTP ? "已拦截 HTTP" : "标准"
            ) {
                SecuritySettingsView()
                    .environmentObject(model)
                    .environmentObject(routes)
                    .environmentObject(prefs)
                    .environmentObject(blocker)
            }
        }
    }

    // MARK: - 智能体

    private var agentGroup: some View {
        SettingsGroup("智能体") {
            SettingsNavRow("sparkles", "人格、记忆与接口", detail: model.agentProfiles.active.name) {
                AgentSettingsHubView()
                    .environmentObject(model.agent)
                    .environmentObject(model.agentProfiles)
                    .environmentObject(model.agentMemory)
            }
            SettingsRowDivider()
            SettingsNavRow(
                "waveform",
                "语音",
                detail: model.voice.selectedVoiceID == nil ? "自动音色" : "已选择"
            ) {
                VoiceSettingsView()
                    .environmentObject(model.voice)
            }
        }
    }

    // MARK: - 浏览

    private var browsingGroup: some View {
        SettingsGroup("浏览与外观") {
            SettingsNavRow("magnifyingglass", "搜索引擎", detail: prefs.searchEngine.title) {
                SearchEngineSettingsView()
                    .environmentObject(prefs)
                    .environmentObject(model.favicons)
            }
            SettingsRowDivider()
            SettingsNavRow("rectangle.on.rectangle", "新标签页", detail: prefs.newTabMode.title) {
                StartPageSettingsView()
                    .environmentObject(model)
                    .environmentObject(model.startPage)
            }
            SettingsRowDivider()

            HStack(spacing: 12) {
                SettingsIcon(systemName: preferredSchemeIcon)
                Text("外观")
                    .font(.body)
                Spacer()
                Picker("外观", selection: Binding(get: { prefs.appearance }, set: { prefs.appearance = $0 })) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            SettingsRowDivider()

            HStack(spacing: 12) {
                SettingsIcon(systemName: "circle.lefthalf.filled")
                Text("网页深色")
                    .font(.body)
                Spacer()
                Picker("网页深色", selection: Binding(get: { prefs.webDarkMode }, set: { prefs.webDarkMode = $0 })) {
                    ForEach(WebDarkMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            SettingsRowDivider()
            SettingsToggleRow(
                icon: "moon.fill",
                title: "强制深色",
                detail: "不支持深色的网站也强制变暗",
                isOn: Binding(get: { prefs.forceWebDark }, set: { prefs.forceWebDark = $0 })
            )
            SettingsRowDivider()
            SettingsToggleRow(
                icon: "character.book.closed",
                title: "自动翻译外文页面",
                isOn: Binding(get: { prefs.autoTranslate }, set: { prefs.autoTranslate = $0 })
            )
            SettingsRowDivider()
            SettingsToggleRow(
                icon: "textformat",
                title: "地址栏显示完整网址",
                isOn: Binding(get: { prefs.showFullAddress }, set: { prefs.showFullAddress = $0 })
            )
        }
    }

    private var preferredSchemeIcon: String {
        model.preferredColorScheme == .dark ? "moon.stars" : "sun.max"
    }

    // MARK: - 隐私

    private var privacyGroup: some View {
        SettingsGroup("隐私与数据") {
            SettingsToggleRow(
                icon: "shield.lefthalf.filled",
                title: "广告与追踪拦截",
                isOn: Binding(get: { blocker.blockAds }, set: { blocker.blockAds = $0 })
            )
            SettingsRowDivider()
            SettingsNavRow("list.bullet.rectangle", "拦截规则", detail: blocker.summary) {
                BlockingSettingsView()
                    .environmentObject(blocker)
                    .environmentObject(model.plugins)
            }
            SettingsRowDivider()
            SettingsToggleRow(
                icon: "eyeglasses",
                title: "启动时进入无痕模式",
                isOn: Binding(get: { prefs.incognitoOnLaunch }, set: { prefs.incognitoOnLaunch = $0 })
            )
            SettingsRowDivider()
            SettingsNavRow("trash", "清除浏览数据") {
                ClearBrowsingDataSettingsView()
                    .environmentObject(model)
            }
        }
    }

    // MARK: - 扩展

    private var aboutGroup: some View {
        VStack(spacing: 16) {
            SettingsGroup("扩展") {
                SettingsNavRow(
                    "puzzlepiece.extension",
                    "插件与扩展",
                    detail: model.plugins.plugins.isEmpty
                        ? "未安装"
                        : "\(model.plugins.enabledCount)/\(model.plugins.plugins.count) 启用"
                ) {
                    PluginSettingsView()
                        .environmentObject(model.plugins)
                }
            }

            SettingsGroup("关于") {
                SettingsInfoRow(icon: "info.circle", title: "版本", value: appVersion)
                SettingsRowDivider()
                Link(destination: URL(string: "https://github.com/m2006/ssh-browser")!) {
                    HStack(spacing: 12) {
                        SettingsIcon(systemName: "chevron.left.forwardslash.chevron.right")
                        Text("开源项目")
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
            }

            Text("澜览只处理自己的网页流量，不是系统 VPN。广告拦截和网页翻译都在本机完成。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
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
                Toggle("拦截明文 HTTP 页面", isOn: Binding(get: { prefs.blockInsecureHTTP }, set: { prefs.blockInsecureHTTP = $0 }))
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
        .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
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
        .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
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
                Text("线路方式")
            }

            if routes.mode == .smart {
                Section {
                    Toggle(isOn: Binding(
                        get: { routes.smartPresetEnabled },
                        set: { routes.smartPresetEnabled = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("内置预设：国内直连、其余走服务器")
                            Text("\(BuiltinRoutes.count) 个常见国内域名")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if routes.smartPresetEnabled {
                        LabeledContent("默认动作") {
                            Text(routes.effectiveSmartDefault.title)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Picker("默认动作", selection: Binding(get: { routes.smartDefaultAction }, set: {
                            routes.smartDefaultAction = $0
                            routes.saveSmartSettings()
                        })) {
                            ForEach(SmartRouteAction.allCases) { action in
                                Text(action.title).tag(action)
                            }
                        }
                    }
                } header: {
                    Text("规则分流")
                } footer: {
                    if routes.smartPresetEnabled {
                        Text("内置列表里的国内域名直连，其余走服务器。下面的手动规则排在预设前面，可以单独把某个域名改成直连或走服务器。")
                    } else {
                        Text("没有命中下面任何规则时使用默认动作。「走服务器」的域名在服务器未连接时会失败，不会偷偷直连。")
                    }
                }

                Section {
                    ForEach(routes.smartRules) { rule in
                        HStack(spacing: 8) {
                            TextField("example.com", text: Binding(get: { rule.pattern }, set: { newValue in
                                var updated = rule
                                updated.pattern = newValue
                                routes.updateSmartRule(updated)
                            }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .font(.system(.body, design: .monospaced))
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
                            .fixedSize()
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                routes.removeSmartRule(id: rule.id)
                            } label: { Label("删除", systemImage: "trash") }
                        }
                    }
                    Button {
                        routes.newSmartRule()
                    } label: {
                        Label("添加域名规则", systemImage: "plus")
                    }
                } header: {
                    Text("手动规则（优先于预设）")
                } footer: {
                    Text("域名按后缀匹配：google.com 会匹配 www.google.com；*.youtube.com 只匹配子域。手动规则在预设之前，第一条命中生效。左滑可删除。")
                }
            }

            if routes.mode != .direct {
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
                    Text(routes.mode == .smart ? "规则分流 · 服务器" : "我的服务器")
                } footer: {
                    Text("应用内本地转发，不是系统 VPN。首次连接会记录服务器主机指纹，之后自动比对。密码和私钥保存在本机钥匙串。")
                }
            }
        }
        .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
        .navigationTitle("服务器与线路")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StartPageSettingsView: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var startPage: StartPageStore
    @EnvironmentObject private var prefs: PreferencesStore
    @State private var photoItem: PhotosPickerItem?
    @State private var editingShortcut: StartShortcut?
    @State private var draftTitle = ""
    @State private var draftURL = ""
    @State private var showAddShortcut = false

    var body: some View {
        Form {
            Section {
                Picker("新标签页打开", selection: Binding(get: { prefs.newTabMode }, set: { prefs.newTabMode = $0 })) {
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
            } header: {
                Text("打开方式")
            }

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
        .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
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
                                    .foregroundStyle(prefs.selectedSearchEngineID == engine.id ? LanTheme.accent : Color.secondary)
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
        .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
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
                Picker("回复来源", selection: $agent.modelSource) {
                    ForEach(AgentModelSource.allCases) { source in
                        Text(source.title).tag(source)
                    }
                }
                LabeledContent("状态") {
                    Text(agent.isConfigured ? "可用" : "未完成")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("模型来源")
            } footer: {
                Text(agent.modelSource == .system
                     ? "本地系统模型由 iOS 26 的 Apple Intelligence 提供，文字在本机生成，不上传。"
                     : "远程接口使用你自己填写的 OpenAI 兼容服务。")
            }

            if agent.modelSource == .remote {
                remoteSection
                statusSection
            } else {
                localSection
            }
        }
        .lanFormBackground()
        .toggleStyle(SwitchToggleStyle(tint: LanTheme.toggleOn))
        .navigationTitle("智能体")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var remoteSection: some View {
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
            Toggle("模型支持图片输入", isOn: $agent.supportsImages)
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
            Text("地址可填 https://api.openai.com/v1 或完整的 …/chat/completions。密钥不会写入普通设置，只进本机钥匙串。\n\n关闭「模型支持图片输入」后，图片会先用本机 OCR 转成文字再发送。")
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        Section("状态") {
            LabeledContent("配置") {
                Text(agent.isConfigured ? "可用" : "未完成")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var localSection: some View {
        Section {
            LabeledContent("模型") {
                Text("Apple Foundation Models")
                    .foregroundStyle(.secondary)
            }
            LabeledContent("可用性") {
                Text(LocalModelService.availability.detail)
                    .foregroundStyle(LocalModelService.availability.isAvailable ? Color.secondary : Color.orange)
                    .multilineTextAlignment(.trailing)
            }
        } header: {
            Text("本地系统模型")
        } footer: {
            Text("需要 iOS 26 和支持 Apple Intelligence 的设备；首次使用前请确认系统已开启 Apple Intelligence。不支持时会自动提示，不会偷偷改回远程接口。")
        }
    }
}
