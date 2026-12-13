import SwiftUI
import UIKit

struct BrowserChrome: View {
    @EnvironmentObject private var model: BrowserModel
    @EnvironmentObject private var prefs: PreferencesStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var addressDraft = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        coreContent
            .tint(LanTheme.accent)
        .sheet(isPresented: $model.showTabs) { TabsSheet().environmentObject(model) }
        .sheet(isPresented: $model.showBookmarks) { BookmarksSheet().environmentObject(model) }
        .sheet(isPresented: $model.showHistory) { HistorySheet().environmentObject(model) }
        .sheet(isPresented: $model.showDownloads) {
            DownloadsSheet()
                .environmentObject(model)
                .environmentObject(model.fastDownloads)
        }
        .sheet(isPresented: $model.showServer) {
            ServerHomeView()
                .environmentObject(model)
                .environmentObject(model.routes)
        }
        .sheet(isPresented: $model.showRouteSettings) {
            RouteSettingsSheet()
                .environmentObject(model)
                .environmentObject(model.routes)
                .environmentObject(model.prefs)
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsSheet()
                .environmentObject(model)
                .environmentObject(model.routes)
                .environmentObject(model.prefs)
                .environmentObject(model.startPage)
                .environmentObject(model.favicons)
                .environmentObject(model.plugins)
                .environmentObject(model.blocker)
                .environmentObject(model.agentProfiles)
                .environmentObject(model.agentMemory)
        }
        .sheet(isPresented: $model.showAgent) {
            AgentQuickPanelView()
                .environmentObject(model)
                .environmentObject(model.agent)
                .environmentObject(model.agentProfiles)
                .environmentObject(model.agentMemory)
                .environmentObject(model.prefs)
                .presentationDetents([.fraction(0.86), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
        }
        .fullScreenCover(isPresented: $model.showAgentHome) {
            AgentHomeView()
                .environmentObject(model)
                .environmentObject(model.agent)
                .environmentObject(model.agentProfiles)
                .environmentObject(model.agentMemory)
                .environmentObject(model.prefs)
        }
        .sheet(item: shareItem) { item in
            ActivityView(items: [item.url])
        }
        .task {
            syncAddressDraft()
            if model.prefs.autoConnectSSH {
                await model.routes.autoConnectIfNeeded()
            }
            model.ensureStartPageLogos()
        }
        .onChange(of: model.routes.socksPort) { _, port in
            model.ensureStartPageLogos()
            if port != nil {
                model.loadPendingRestoredTab()
                model.retryFailedPageIfNeeded()
            }
        }
        .onChange(of: model.routes.proxyReady) { _, ready in
            if ready { model.loadPendingRestoredTab() }
        }
        .onChange(of: model.routes.mode) { _, _ in
            model.ensureStartPageLogos()
            if !model.activeTab.isStartPage, model.proxyReady {
                model.issue(.reload)
            }
        }
        .onChange(of: model.activeTabID) { _, _ in
            syncAddressDraft()
            model.isEditingAddress = false
            addressFocused = false
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else {
                model.agent.flushSession()
                return
            }
            Task {
                await model.routes.resumeIfNeeded()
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

    private var coreContent: some View {
        ZStack {
            webStack
            pageOverlay
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !model.activeTab.isStartPage {
                topChrome
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if model.showFind {
                    findBar
                }
                bottomToolbar
            }
        }
        .background(LanTheme.chrome(scheme).ignoresSafeArea())
        .overlay(alignment: .leading) {
            if model.showSidebar {
                sidebarOverlay
            }
        }
        .overlay(alignment: .top) {
            bannerOverlay
        }
        .animation(.easeOut(duration: 0.2), value: model.banner)
        .preferredColorScheme(model.preferredColorScheme)
    }

    @ViewBuilder
    private var pageOverlay: some View {
        if !model.routes.isReady(for: model.activeTab.url.host)
            && !model.activeTab.isStartPage
            && !model.activeTab.showsContent {
            routeWaitingView
        } else if case .failed(let message) = model.activeTab.phase, !model.activeTab.isStartPage {
            webErrorView(message)
        }

        if model.isEditingAddress && !addressDraft.isEmpty {
            suggestionsOverlay
        }

        if model.voiceActive {
            SiriEdgeGlowView(level: model.voice.level, phase: model.voice.phase)
                .zIndex(29)

            VoiceOverlayView()
                .environmentObject(model)
                .environmentObject(model.agent)
                .environmentObject(model.agentProfiles)
                .zIndex(30)
        }
    }

    @ViewBuilder
    private var bannerOverlay: some View {
        if let banner = model.banner {
            Text(banner)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(model.bannerGood ? Color.primary : Color.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(model.bannerGood ? Color(.secondarySystemBackground) : Color.red, in: Capsule())
                .padding(.top, 56)
                .padding(.horizontal, 24)
                .transition(.move(edge: .top).combined(with: .opacity))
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
            HStack(spacing: 8) {
                Button(action: openSidebar) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开侧边栏")

                addressCapsule
                    .frame(maxWidth: .infinity)
                agentChromeButton
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 10)

            ProgressLine()
                .environmentObject(model.progress)
                .frame(height: 2)

            if !model.routes.isReady(for: model.activeTab.url.host), model.activeTab.showsContent {
                proxyReconnectStrip
            }
        }
        .background {
            LanTheme.chrome(scheme)
                .ignoresSafeArea(edges: .top)
        }
    }

    /// 页面已经显示出来、但线路断开时的窄提示，不遮挡内容。
    private var proxyReconnectStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
                .font(.caption2.weight(.semibold))
            Text(model.routes.isConnecting ? "正在连接服务器，当前显示的是断开前的内容" : "线路未就绪，当前显示的是断开前的内容")
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.routes.upstreamMissing && !model.routes.isConnecting {
                Button("立即重连") {
                    Task { await model.routes.retryNow() }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
            } else {
                Button("查看") {
                    openSidebar()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(Color.orange.opacity(0.12))
    }

    private var agentChromeButton: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.primary)
            .frame(width: 32, height: 32)
            .background(Color(.secondarySystemBackground), in: Circle())
            .contentShape(Circle())
            .onTapGesture {
                model.showAgent = true
            }
            .onLongPressGesture(minimumDuration: 0.45) {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                model.startVoiceConversation()
            }
            .accessibilityLabel("智能体，轻点聊天，长按语音")
            .accessibilityAddTraits(.isButton)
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
                        .environmentObject(model.favicons)
                        .environmentObject(model.prefs)
                        .environmentObject(model.startPage)
                    } else {
                        BrowserWebView(
                            tabID: tab.id,
                            proxySpec: model.activeProxySpec,
                            proxyExpected: model.proxyExpected,
                            desktopMode: tab.desktopMode,
                            isIncognito: tab.isIncognito,
                            wantsWebDark: prefs.wantsWebDark(preferredScheme: model.preferredColorScheme),
                            forceWebDark: prefs.forceWebDark,
                            pluginRevision: model.plugins.revision,
                            blocker: model.blocker,
                            blockerRevision: model.blocker.revision,
                            blockInsecureHTTP: prefs.blockInsecureHTTP,
                            httpsUpgrade: model.blocker.httpsUpgrade,
                            autoTranslate: prefs.autoTranslate,
                            command: model.pendingCommand?.tabID == tab.id ? model.pendingCommand?.command : nil,
                            commandNonce: model.commandNonce,
                            pageCommand: model.agentPageCommand,
                            onPageResult: { id, result, error in
                                model.finishAgentPageScript(id: id, result: result, error: error)
                            },
                            onEvent: { event in handle(event, tabID: tab.id) }
                        )
                        .environmentObject(model.plugins)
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
                .background(LanTheme.elevated(scheme))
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
            barButton("plus") {
                model.newTab()
            }
            Button {
                model.showTabs = true
            } label: {
                TabCountBadge(count: model.tabs.count)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            Menu {
                Button { model.newTab() } label: { Label("新标签页", systemImage: "plus") }
                Button { model.newTab(incognito: true) } label: { Label("新无痕标签页", systemImage: "eyeglasses") }
                if model.canReopenClosedTab {
                    Button { model.reopenClosedTab() } label: { Label("重新打开关闭的标签页", systemImage: "arrow.uturn.backward") }
                }
                Button {
                    model.shareURL = model.activeTab.url
                } label: {
                    Label("分享链接", systemImage: "square.and.arrow.up")
                }
                .disabled(model.activeTab.isStartPage)
                Divider()
                Button { model.showBookmarks = true } label: { Label("书签", systemImage: "bookmark") }
                Button { model.showHistory = true } label: { Label("历史记录", systemImage: "clock") }
                Button { model.showDownloads = true } label: { Label("下载内容", systemImage: "arrow.down.circle") }
                if let action = siteRouteAction {
                    Divider()
                    Button {
                        toggleSiteRoute()
                    } label: {
                        Label(
                            action == .proxy ? "当前网站改为直连" : "当前网站改为走服务器",
                            systemImage: action == .proxy ? "arrow.triangle.branch" : "shield.lefthalf.filled"
                        )
                    }
                }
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
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background {
            LanTheme.chrome(scheme)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    /// 只有智能分流 + 普通网页才显示「当前网站」快捷开关。
    private var siteRouteAction: SmartRouteAction? {
        guard model.routes.mode == .smart,
              !model.activeTab.isStartPage,
              let host = model.activeTab.url.host,
              !host.isEmpty else { return nil }
        return model.routes.action(for: host)
    }

    private func toggleSiteRoute() {
        guard let host = model.activeTab.url.host, !host.isEmpty else { return }
        let next: SmartRouteAction = model.routes.action(for: host) == .proxy ? .direct : .proxy
        model.routes.setRule(host: host, action: next)
        model.flash(next == .proxy ? "\(host) 已改为走服务器" : "\(host) 已改为直连", good: true)
        if model.proxyReady {
            model.issue(.reload)
        }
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

    private var sidebarOverlay: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { closeSidebar() }
                .transition(.opacity)

            SidebarView(onClose: closeSidebar)
                .transition(.move(edge: .leading))
        }
    }

    private func openSidebar() {
        addressFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(.snappy(duration: 0.28)) {
            model.showSidebar = true
        }
    }

    private func closeSidebar() {
        withAnimation(.easeOut(duration: 0.22)) {
            model.showSidebar = false
        }
    }

    /// 线路未就绪时的页内状态，不再用浮动弹窗。
    private var routeWaitingView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text(model.routes.isConnecting ? "正在连接服务器…" : "线路还没有就绪")
                .font(.headline)
            Text(model.routes.blockedReason.isEmpty ? model.routes.status : model.routes.blockedReason)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            HStack(spacing: 12) {
                if model.routes.isConnecting {
                    Button("停止连接") {
                        model.routes.disconnect()
                    }
                    .buttonStyle(.bordered)
                } else if model.routes.mode != .direct {
                    Button("重试") {
                        Task { await model.routes.retryNow() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("线路设置") {
                    model.showRouteSettings = true
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LanBackground())
    }

    private func webErrorView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.icloud")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("网页没有打开")
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            HStack(spacing: 12) {
                Button("重新打开") {
                    model.issue(.reload)
                }
                .buttonStyle(.borderedProminent)
                Button("线路设置") {
                    model.showRouteSettings = true
                }
                .buttonStyle(.bordered)
                if message.contains("重定向") {
                    Button("清除网站数据") {
                        Task {
                            await model.clearSiteData(host: model.activeTab.url.host)
                            model.issue(.reload)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LanBackground())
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
                    addressDraft = prefs.showFullAddress
                        ? url.absoluteString
                        : AddressBar.displayHost(for: url)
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
        case .pageContext(let title, let url, let text):
            model.fulfillPageContext(title: title, url: url, text: text)
        case .fastDownload(let url, let suggestedName, let headers):
            model.fastDownloads.enqueue(
                url: url,
                fileName: suggestedName,
                headers: headers,
                proxySpec: model.activeProxySpec
            )
            model.flash("已加入高速下载", good: true)
        case .googleIdentity:
            // 账号集成已移除，网页登录仍按普通网站处理。
            break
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
                    .fill(Color.primary.opacity(progress.activeLoading ? 0.95 : 0))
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
    @EnvironmentObject private var startPage: StartPageStore
    @EnvironmentObject private var prefs: PreferencesStore
    @EnvironmentObject private var favicons: FaviconStore
    var isIncognito: Bool
    var onSearch: (String) -> Void
    var onOpen: (URL) -> Void
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 72), spacing: 18)]

    var body: some View {
        ZStack {
            backgroundLayer
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    HStack(spacing: 10) {
                        Button {
                            withAnimation(.snappy(duration: 0.28)) {
                                model.showSidebar = true
                            }
                        } label: {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(primaryText)
                                .frame(width: 34, height: 34)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("打开侧边栏")

                        Spacer()
                        Image(systemName: "sparkles")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(primaryText)
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial, in: Circle())
                            .contentShape(Circle())
                            .onTapGesture {
                                model.showAgent = true
                            }
                            .onLongPressGesture(minimumDuration: 0.45) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                model.startVoiceConversation()
                            }
                            .accessibilityLabel("智能体，轻点聊天，长按语音")
                            .accessibilityAddTraits(.isButton)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                    Spacer(minLength: isIncognito ? 36 : 48)

                    if startPage.showClock && !isIncognito {
                        StartPageClock(lightText: !startPage.backgroundKind.isLightBase || startPage.backgroundKind == .customImage)
                    }

                    if startPage.showTitle || isIncognito {
                        Text(isIncognito ? "无痕浏览" : "澜览")
                            .font(.system(size: 26, weight: .semibold, design: .rounded))
                            .foregroundStyle(primaryText)
                    }

                    if isIncognito {
                        Text("无痕标签不会保存浏览历史；关闭后网站数据会丢弃。")
                            .font(.footnote)
                            .foregroundStyle(secondaryText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }

                    searchBox
                        .padding(.horizontal, 24)
                        .padding(.top, 4)

                    if !isIncognito && startPage.showShortcuts {
                        shortcutsSection
                            .padding(.top, 8)
                    }

                    Spacer(minLength: 80)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var primaryText: Color {
        startPage.backgroundKind.isLightBase && startPage.backgroundKind != .customImage
            ? Color.primary
            : Color.white.opacity(0.95)
    }

    private var secondaryText: Color {
        startPage.backgroundKind.isLightBase && startPage.backgroundKind != .customImage
            ? Color.secondary
            : Color.white.opacity(0.7)
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        switch startPage.backgroundKind {
        case .solidDark:
            Color(red: 0.07, green: 0.08, blue: 0.10).ignoresSafeArea()
        case .solidLight:
            Color(red: 0.95, green: 0.96, blue: 0.98).ignoresSafeArea()
        case .gradientMidnight:
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.07, blue: 0.14), Color(red: 0.12, green: 0.14, blue: 0.28)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ).ignoresSafeArea()
        case .gradientOcean:
            LinearGradient(
                colors: [Color(red: 0.02, green: 0.18, blue: 0.28), Color(red: 0.08, green: 0.35, blue: 0.42)],
                startPoint: .top,
                endPoint: .bottom
            ).ignoresSafeArea()
        case .gradientDusk:
            LinearGradient(
                colors: [Color(red: 0.22, green: 0.10, blue: 0.24), Color(red: 0.45, green: 0.18, blue: 0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ).ignoresSafeArea()
        case .gradientForest:
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.16, blue: 0.12), Color(red: 0.10, green: 0.28, blue: 0.18)],
                startPoint: .top,
                endPoint: .bottom
            ).ignoresSafeArea()
        case .customImage:
            ZStack {
                Color.black.ignoresSafeArea()
                if let image = startPage.customImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .ignoresSafeArea()
                    Color.black.opacity(0.35).ignoresSafeArea()
                } else {
                    Color(red: 0.07, green: 0.08, blue: 0.10).ignoresSafeArea()
                }
            }
        }
    }

    private var searchBox: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(prefs.searchEngines) { engine in
                    Button {
                        prefs.selectEngine(engine.id)
                    } label: {
                        Label {
                            Text(engine.title)
                        } icon: {
                            SearchEngineLogoLabel(engine: engine, favicons: favicons)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    SearchEngineLogoView(engine: prefs.searchEngine, favicons: favicons, size: 22)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(primaryText.opacity(0.85))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }

            TextField("搜索或输入网址", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.webSearch)
                .submitLabel(.go)
                .focused($searchFocused)
                .foregroundStyle(primaryText)
                .onSubmit {
                    onSearch(query)
                    query = ""
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.5))
        .onAppear { model.ensureStartPageLogos() }
        .onChange(of: prefs.selectedSearchEngineID) { _, _ in
            model.ensureStartPageLogos()
        }
    }

    private var shortcutsSection: some View {
        let items = startPage.shortcuts
        let _ = favicons.revision
        return Group {
            if !items.isEmpty {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(items) { item in
                        Button {
                            if let url = URL(string: item.url) {
                                onOpen(url)
                            }
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(.ultraThinMaterial)
                                        .frame(width: 56, height: 56)
                                    SiteLogoView(
                                        image: favicons.image(forURLString: item.url),
                                        letter: favicons.letter(forURLString: item.url, title: item.title),
                                        size: 36,
                                        cornerRadius: 10
                                    )
                                }
                                Text(item.title)
                                    .font(.caption2)
                                    .foregroundStyle(secondaryText)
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
}

struct SearchEngineLogoView: View {
    let engine: SearchEngineItem
    @ObservedObject var favicons: FaviconStore
    var size: CGFloat = 22

    var body: some View {
        let _ = favicons.revision
        SiteLogoView(
            image: engine.customLogoImage() ?? (engine.logoHost.flatMap { favicons.image(forHost: $0) }),
            letter: String(engine.title.prefix(1)).uppercased(),
            size: size,
            cornerRadius: size * 0.28
        )
    }
}

private struct SearchEngineLogoLabel: View {
    let engine: SearchEngineItem
    @ObservedObject var favicons: FaviconStore

    var body: some View {
        SearchEngineLogoView(engine: engine, favicons: favicons, size: 18)
    }
}

private struct StartPageClock: View {
    var lightText: Bool
    @State private var now = Date()

    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 4) {
            Text(timeText)
                .font(.system(size: 44, weight: .light, design: .rounded))
                .monospacedDigit()
            Text(dateText)
                .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(lightText ? Color.white.opacity(0.95) : Color.primary)
        .onReceive(timer) { now = $0 }
    }

    private var timeText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f.string(from: now)
    }

    private var dateText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f.string(from: now)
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
