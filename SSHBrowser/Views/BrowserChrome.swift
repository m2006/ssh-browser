import SwiftUI
import UIKit

struct BrowserChrome: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var addressDraft = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            topChrome
            ZStack {
                webStack
                if !model.sshReady && !model.activeTab.isStartPage {
                    statusOverlay(
                        title: "SSH 代理还没有连上",
                        message: "打开设置，填写你自己的服务器并连接。选了「我的 SSH」时不会直连目标网站。"
                    )
                } else if case .failed(let message) = model.activeTab.phase, !model.activeTab.isStartPage {
                    statusOverlay(title: "网页没有打开", message: message, retry: true)
                }

                if model.isEditingAddress && !addressDraft.isEmpty {
                    suggestionsOverlay
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.showFind {
                findBar
            }
            bottomToolbar
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .overlay(alignment: .top) {
            if let banner = model.banner {
                Text(banner)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(model.bannerGood ? Color.accentColor : Color.red, in: Capsule())
                    .padding(.top, 56)
                    .padding(.horizontal, 24)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.banner)
        .preferredColorScheme(model.preferredColorScheme)
        .tint(Color.accentColor)
        .sheet(isPresented: $model.showTabs) { TabsSheet().environmentObject(model) }
        .sheet(isPresented: $model.showBookmarks) { BookmarksSheet().environmentObject(model) }
        .sheet(isPresented: $model.showHistory) { HistorySheet().environmentObject(model) }
        .sheet(isPresented: $model.showDownloads) { DownloadsSheet().environmentObject(model) }
        .sheet(isPresented: $model.showSettings) { SettingsSheet().environmentObject(model) }
        .sheet(isPresented: $model.showGoogleAccount) { GoogleAccountSheet().environmentObject(model) }
        .sheet(item: shareItem) { item in
            ActivityView(items: [item.url])
        }
        .task {
            syncAddressDraft()
            await model.googleAccount.refreshFromCookies()
            if model.prefs.autoConnectSSH {
                await model.routes.autoConnectIfNeeded()
            }
        }
        .onChange(of: model.activeTabID) { _, _ in
            syncAddressDraft()
            model.isEditingAddress = false
            addressFocused = false
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                if model.prefs.autoConnectSSH {
                    await model.routes.autoConnectIfNeeded()
                }
            }
        }
        .onChange(of: addressFocused) { _, focused in
            model.isEditingAddress = focused
            if focused {
                addressDraft = model.activeTab.isStartPage ? "" : model.activeTab.addressText
            } else if !model.isEditingAddress {
                syncAddressDraft()
            }
        }
    }

    private var shareItem: Binding<ShareBox?> {
        Binding(
            get: { model.shareURL.map { ShareBox(url: $0) } },
            set: { model.shareURL = $0?.url }
        )
    }

    // MARK: - Top Chrome (Chrome-like)

    private var topChrome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                addressCapsule
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 8)

            ProgressLine()
                .environmentObject(model.progress)
                .frame(height: 2)
        }
        .background(.bar)
    }

    private var addressCapsule: some View {
        HStack(spacing: 8) {
            Image(systemName: leadingIcon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)

            TextField("搜索或输入网址", text: $addressDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.webSearch)
                .submitLabel(.go)
                .font(.system(size: 15, weight: .regular))
                .focused($addressFocused)
                .onSubmit(submitAddress)

            if model.progress.activeLoading && !model.isEditingAddress {
                Button {
                    model.issue(.stop)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
            } else if model.isEditingAddress && !addressDraft.isEmpty {
                Button {
                    addressDraft = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                }
            } else if !model.activeTab.isStartPage {
                Button {
                    model.issue(.reload)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }

    private var leadingIcon: String {
        if model.isEditingAddress || model.activeTab.isStartPage || addressDraft.isEmpty {
            return "magnifyingglass"
        }
        return AddressBar.isSecure(model.activeTab.url) ? "lock.fill" : "globe"
    }

    // MARK: - Web / Start

    private var webStack: some View {
        ZStack {
            ForEach(model.tabs) { tab in
                Group {
                    if tab.isStartPage {
                        StartPageView(
                            isIncognito: tab.isIncognito,
                            onSearch: { query in
                                addressDraft = query
                                model.openAddress(query)
                            },
                            onOpen: { url in
                                model.openURL(url)
                            }
                        )
                        .environmentObject(model)
                    } else {
                        BrowserWebView(
                            tabID: tab.id,
                            socksPort: model.proxyPort,
                            proxyExpected: model.proxyExpected,
                            desktopMode: tab.desktopMode,
                            isIncognito: tab.isIncognito,
                            command: model.pendingCommand?.tabID == tab.id ? model.pendingCommand?.command : nil,
                            commandNonce: model.commandNonce,
                            onEvent: { event in handle(event, tabID: tab.id) }
                        )
                    }
                }
                .opacity(tab.id == model.activeTabID ? 1 : 0)
                .allowsHitTesting(tab.id == model.activeTabID)
                // Keep inactive webviews from participating in hit-testing / focus.
                .zIndex(tab.id == model.activeTabID ? 1 : 0)
            }
        }
    }

    private var suggestionsOverlay: some View {
        VStack(spacing: 0) {
            let items = model.addressSuggestions(for: addressDraft)
            if !items.isEmpty {
                List {
                    ForEach(items) { item in
                        Button {
                            addressFocused = false
                            model.isEditingAddress = false
                            if let url = URL(string: item.url) {
                                model.openURL(url)
                                addressDraft = item.url
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.kind == .bookmark ? "bookmark.fill" : "clock.arrow.circlepath")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).foregroundStyle(.primary).lineLimit(1)
                                    Text(item.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .frame(maxHeight: 280)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.horizontal, 12)
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .background(Color.black.opacity(0.08).ignoresSafeArea().onTapGesture {
            addressFocused = false
            model.isEditingAddress = false
        })
    }

    // MARK: - Bottom (Chrome-like)

    private var bottomToolbar: some View {
        HStack(spacing: 0) {
            barButton("chevron.backward", enabled: model.activeTab.canGoBack && !model.activeTab.isStartPage) {
                model.issue(.goBack)
            }
            barButton("chevron.forward", enabled: model.activeTab.canGoForward && !model.activeTab.isStartPage) {
                model.issue(.goForward)
            }
            barButton("square.and.arrow.up", enabled: !model.activeTab.isStartPage) {
                model.shareURL = model.activeTab.url
            }
            Button {
                model.showTabs = true
            } label: {
                TabCountBadge(count: model.tabs.count)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            Menu {
                Button { model.showGoogleAccount = true } label: {
                    Label(model.googleAccount.isSignedIn ? model.googleAccount.statusTitle : "谷歌账号", systemImage: "person.crop.circle")
                }
                Divider()
                Button { model.newTab() } label: { Label("新标签页", systemImage: "plus") }
                Button { model.newTab(incognito: true) } label: { Label("新无痕标签页", systemImage: "eyeglasses") }
                if model.canReopenClosedTab {
                    Button { model.reopenClosedTab() } label: { Label("重新打开关闭的标签页", systemImage: "arrow.uturn.backward") }
                }
                Button { model.showHistory = true } label: { Label("历史记录", systemImage: "clock") }
                Button { model.showDownloads = true } label: { Label("下载内容", systemImage: "arrow.down.circle") }
                Button { model.showBookmarks = true } label: { Label("书签", systemImage: "bookmark") }
                Divider()
                Button {
                    if model.activeTab.translated {
                        model.issue(.restoreOriginal)
                    } else {
                        model.issue(.translateToChinese)
                    }
                } label: {
                    Label(model.activeTab.translated ? "恢复原文" : "翻译成中文", systemImage: "character.book.closed")
                }
                .disabled(model.activeTab.isStartPage)
                Button {
                    model.showFind = true
                } label: {
                    Label("页内查找", systemImage: "text.magnifyingglass")
                }
                .disabled(model.activeTab.isStartPage)
                Button {
                    model.toggleDesktopMode()
                } label: {
                    Label(model.activeTab.desktopMode ? "手机版网站" : "桌面版网站", systemImage: "desktopcomputer")
                }
                .disabled(model.activeTab.isStartPage)
                Divider()
                Button { model.showSettings = true } label: { Label("设置", systemImage: "gearshape") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
        .padding(.bottom, 2)
        .background(.bar)
    }

    private var findBar: some View {
        HStack(spacing: 8) {
            TextField("在页面中查找", text: Binding(
                get: { model.activeTab.findText },
                set: { value in model.updateActive { $0.findText = value } }
            ))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .padding(10)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onSubmit {
                model.issue(.find(model.activeTab.findText, backwards: false))
            }

            Button {
                model.issue(.find(model.activeTab.findText, backwards: true))
            } label: {
                Image(systemName: "chevron.up")
            }
            Button {
                model.issue(.find(model.activeTab.findText, backwards: false))
            } label: {
                Image(systemName: "chevron.down")
            }
            Button("完成") {
                model.issue(.clearFind)
                model.showFind = false
            }
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func barButton(_ system: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.35))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
        .disabled(!enabled)
    }

    private func submitAddress() {
        addressFocused = false
        model.isEditingAddress = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        model.openAddress(addressDraft)
        syncAddressDraft()
    }

    private func syncAddressDraft() {
        if model.activeTab.isStartPage {
            addressDraft = ""
        } else if !model.isEditingAddress {
            addressDraft = AddressBar.displayHost(for: model.activeTab.url)
            // Show host when idle; full URL when focused (handled in onChange).
        }
    }

    private func statusOverlay(title: String, message: String, retry: Bool = false) -> some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if retry {
                Button("重新打开") {
                    model.issue(.reload)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding()
    }

    private func handle(_ event: BrowserWebView.WebViewEvent, tabID: UUID) {
        switch event {
        case .phase(let phase):
            model.updateTab(id: tabID) { $0.phase = phase }
        case .title(let title):
            model.updateTab(id: tabID) { $0.title = title.isEmpty ? $0.title : title }
        case .url(let url):
            model.updateTab(id: tabID) {
                $0.url = url
                $0.isStartPage = false
                if tabID == model.activeTabID && !model.isEditingAddress {
                    $0.addressText = url.absoluteString
                    addressDraft = AddressBar.displayHost(for: url)
                } else {
                    $0.addressText = url.absoluteString
                }
            }
        case .loading(let loading, let progress):
            model.progress.update(tabID: tabID, loading: loading, progress: progress)
        case .nav(let canBack, let canForward):
            model.updateTab(id: tabID) {
                $0.canGoBack = canBack
                $0.canGoForward = canForward
            }
        case .history(let title, let url):
            if let tab = model.tabs.first(where: { $0.id == tabID }), !tab.isIncognito {
                model.history.record(title: title, url: url)
            }
        case .download(let item):
            model.downloads.add(
                fileName: item.fileName,
                sourceURL: item.sourceURL,
                localURL: URL(fileURLWithPath: item.localPath),
                byteCount: item.byteCount
            )
            model.flash("已下载 \(item.fileName)", good: true)
        case .toast(let text, let good):
            model.flash(text, good: good)
        case .translated(let flag):
            model.updateTab(id: tabID) { $0.translated = flag }
        case .snapshot(let data):
            model.updateTab(id: tabID) { $0.snapshotJPEG = data }
        case .openURL(let url, let newTab):
            model.openURL(url, inNewTab: newTab)
        case .googleIdentity(let hint):
            Task {
                await model.googleAccount.refreshFromCookies()
                model.googleAccount.adoptIdentityHint(hint)
            }
        }
    }
}

struct ProgressLine: View {
    @EnvironmentObject private var progress: ProgressStore

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width * (progress.activeLoading ? max(0.04, progress.activeProgress) : 0)
            ZStack(alignment: .leading) {
                Color.clear
                Rectangle()
                    .fill(Color.accentColor.opacity(progress.activeLoading ? 0.95 : 0))
                    .frame(width: width)
                    .animation(.easeOut(duration: 0.12), value: progress.activeProgress)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct TabCountBadge: View {
    var count: Int

    var body: some View {
        Text("\(min(count, 99))")
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(.primary)
            .frame(width: 22, height: 18)
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(Color.primary, lineWidth: 1.6)
            )
    }
}

struct StartPageView: View {
    @EnvironmentObject private var model: BrowserModel
    var isIncognito: Bool
    var onSearch: (String) -> Void
    var onOpen: (URL) -> Void
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 18)]

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                HStack {
                    Spacer()
                    Button {
                        model.showGoogleAccount = true
                    } label: {
                        GoogleAvatarView(account: model.googleAccount)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                Text(isIncognito ? "无痕浏览" : "澜浏览器")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)

                if isIncognito {
                    Text("无痕标签不会保存浏览历史；关闭后网站数据会丢弃。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索或输入网址", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.webSearch)
                        .submitLabel(.go)
                        .focused($searchFocused)
                        .onSubmit {
                            onSearch(query)
                            query = ""
                        }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color(.secondarySystemBackground), in: Capsule())
                .padding(.horizontal, 28)

                if !isIncognito {
                    shortcutsSection
                }
                Spacer(minLength: 40)
            }
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground))
    }

    private var shortcutsSection: some View {
        let bookmarks = Array(model.bookmarks.items.prefix(8))
        let recent = model.history.recentShortcuts(limit: max(0, 8 - bookmarks.count))
        let items: [(title: String, url: String)] =
            bookmarks.map { ($0.title, $0.url) } + recent.map { ($0.title, $0.url) }

        return Group {
            if !items.isEmpty {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        Button {
                            if let url = URL(string: item.url) {
                                onOpen(url)
                            }
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color(.secondarySystemBackground))
                                        .frame(width: 56, height: 56)
                                    Text(shortcutLetter(item.title, url: item.url))
                                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.primary)
                                }
                                Text(shortcutTitle(item.title, url: item.url))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: 72)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 28)
            }
        }
    }

    private func shortcutLetter(_ title: String, url: String) -> String {
        let host = URL(string: url)?.host ?? title
        let cleaned = host.replacingOccurrences(of: "www.", with: "")
        return String(cleaned.prefix(1)).uppercased()
    }

    private func shortcutTitle(_ title: String, url: String) -> String {
        if let host = URL(string: url)?.host {
            return host.replacingOccurrences(of: "www.", with: "")
        }
        return title
    }
}

struct GoogleAvatarView: View {
    @ObservedObject var account: GoogleAccountStore
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle()
                .fill(account.isSignedIn ? Color.accentColor.opacity(0.9) : Color(.tertiarySystemFill))
                .frame(width: size, height: size)
            if account.isSignedIn {
                Text(account.avatarText)
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .accessibilityLabel(account.isSignedIn ? account.statusTitle : "谷歌账号")
    }
}

struct GoogleAccountSheet: View {
    @EnvironmentObject private var model: BrowserModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        GoogleAvatarView(account: model.googleAccount, size: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.googleAccount.statusTitle)
                                .font(.headline)
                            Text(model.googleAccount.isSignedIn
                                 ? "此浏览器里的谷歌网页已登录。不是官方 Chrome 同步。"
                                 : "登录后可在本应用内使用谷歌网页服务。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Button("登录 / 管理账号") {
                        dismiss()
                        model.openGoogleSignIn()
                    }
                    if model.googleAccount.isSignedIn {
                        Button("打开 Google 账号主页") {
                            dismiss()
                            model.openGoogleManage()
                        }
                        Button("退出此浏览器的谷歌登录", role: .destructive) {
                            Task {
                                await model.googleAccount.signOutWebSession()
                                model.flash("已退出谷歌网页登录", good: true)
                            }
                        }
                    }
                } footer: {
                    Text("会在应用内打开 Google 自己的登录页（accounts.google.com），走当前线路。澜浏览器不会收集谷歌密码，也不会接入 Chrome 同步。")
                }
            }
            .navigationTitle("谷歌账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await model.googleAccount.refreshFromCookies() }
        }
        .preferredColorScheme(model.preferredColorScheme)
    }
}

private struct ShareBox: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ActivityView: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
