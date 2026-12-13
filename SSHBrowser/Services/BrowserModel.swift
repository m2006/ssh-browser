import Combine
import Foundation
import SwiftUI
import UIKit
import WebKit

struct BrowserTab: Identifiable, Equatable {
    let id: UUID
    var url: URL
    var title: String
    var addressText: String
    var canGoBack: Bool
    var canGoForward: Bool
    var phase: WebPhase
    var translated: Bool
    var findText: String
    var isStartPage: Bool
    var desktopMode: Bool
    var isIncognito: Bool
    var snapshotJPEG: Data?
    /// 从上次会话恢复、还没真正加载过的标签页。
    var needsLoad: Bool = false

    /// 页面已经渲染过内容；此时线路抖动不要再用全屏遮罩盖住它。
    var showsContent: Bool {
        if case .ready = phase { return !needsLoad }
        return false
    }

    static func startPage(incognito: Bool = false) -> BrowserTab {
        BrowserTab(
            id: UUID(),
            url: URL(string: incognito ? "about:incognito" : "about:home")!,
            title: incognito ? "无痕标签页" : "新标签页",
            addressText: "",
            canGoBack: false,
            canGoForward: false,
            phase: .ready,
            translated: false,
            findText: "",
            isStartPage: true,
            desktopMode: false,
            isIncognito: incognito,
            snapshotJPEG: nil
        )
    }

    static func page(url: URL, incognito: Bool = false) -> BrowserTab {
        BrowserTab(
            id: UUID(),
            url: url,
            title: "新标签",
            addressText: url.absoluteString,
            canGoBack: false,
            canGoForward: false,
            phase: .loading,
            translated: false,
            findText: "",
            isStartPage: false,
            desktopMode: false,
            isIncognito: incognito,
            snapshotJPEG: nil
        )
    }
}

struct ClosedTabRecord: Identifiable, Equatable {
    let id: UUID
    var url: URL
    var title: String
    var isIncognito: Bool
}

enum WebPhase: Equatable {
    case loading
    case ready
    case failed(String)
}

enum BrowserCommand: Equatable {
    case load(URL)
    case reload
    case stop
    case goBack
    case goForward
    case find(String, backwards: Bool)
    case clearFind
    case translateToChinese
    case restoreOriginal
    case setDesktopMode(Bool)
    case takeSnapshot
    case probeGoogleIdentity
    case extractPageContext
}

/// Progress lives outside `tabs` so KVO progress does not refresh the WKWebView tree.
@MainActor
final class ProgressStore: ObservableObject {
    @Published private(set) var activeLoading = false
    @Published private(set) var activeProgress: Double = 0

    private var byTab: [UUID: (loading: Bool, progress: Double)] = [:]
    private var activeID: UUID?
    private var lastEmit = Date.distantPast

    func setActive(_ id: UUID) {
        activeID = id
        let state = byTab[id] ?? (false, 0)
        activeLoading = state.loading
        activeProgress = state.progress
    }

    func remove(_ id: UUID) {
        byTab[id] = nil
    }

    func update(tabID: UUID, loading: Bool, progress: Double) {
        byTab[tabID] = (loading, progress)
        guard tabID == activeID else { return }
        let now = Date()
        let shouldThrottle = loading && activeLoading && abs(progress - activeProgress) < 0.02
        if shouldThrottle && now.timeIntervalSince(lastEmit) < 0.08 {
            return
        }
        lastEmit = now
        if activeLoading != loading { activeLoading = loading }
        if abs(activeProgress - progress) > 0.001 { activeProgress = progress }
        if !loading {
            activeProgress = 0
        }
    }
}

@MainActor
final class BrowserModel: ObservableObject {
    @Published var tabs: [BrowserTab]
    @Published var activeTabID: UUID
    @Published var recentlyClosed: [ClosedTabRecord] = []
    @Published var showSidebar = false
    @Published var showTabs = false
    @Published var showBookmarks = false
    @Published var showHistory = false
    @Published var showDownloads = false
    @Published var showSettings = false
    @Published var showFind = false
    @Published var showGoogleAccount = false
    @Published var showAgent = false
    @Published var showAgentHome = false
    @Published var showServer = false
    @Published var showRouteSettings = false
    @Published var voiceActive = false
    @Published var shareURL: URL?
    @Published var banner: String?
    @Published var bannerGood = true
    @Published var pendingCommand: (tabID: UUID, command: BrowserCommand)?
    @Published var commandNonce = 0
    @Published var isEditingAddress = false

    let routes: RouteCenter
    let prefs: PreferencesStore
    let startPage: StartPageStore
    let bookmarks: BookmarkStore
    let history: HistoryStore
    let downloads: DownloadStore
    let fastDownloads = FastDownloadCenter()
    let progress: ProgressStore
    let googleAccount: GoogleAccountStore
    let favicons: FaviconStore
    let agent: AgentStore
    let agentProfiles: AgentProfileStore
    let agentMemory: AgentMemoryStore
    let voice = VoiceSessionController()
    let plugins: PluginStore
    let blocker: ContentBlocker
    private let avatarProbe = GoogleAvatarProbe()
    private var pageContextContinuation: CheckedContinuation<AgentPageContext, Never>?
    /// 智能体发往标签页的 JS 命令；同一时间只跑一条。
    @Published private(set) var agentPageCommand: AgentPageCommand?
    private var agentPageContinuation: CheckedContinuation<(Any?, String?), Never>?
    private var agentPageTimeoutTask: Task<Void, Never>?

    private var bannerTask: Task<Void, Never>?
    /// 把拦截器的变化转发给界面，确保开关后网页立即重新安装规则。
    private var blockerObserver: AnyCancellable?
    /// 代理状态（连接中/已连上/断开）也要能触发主界面重算。
    private var routesObserver: AnyCancellable?
    private var voiceObserver: AnyCancellable?
    /// 标签页会话自动保存。
    private var sessionSink: AnyCancellable?
    private var backgroundSink: AnyCancellable?
    /// 启动时恢复的标签页要等代理就绪后再加载。
    private var pendingInitialLoadTabID: UUID?

    private static let sessionKey = "lan.browser.session.tabs"

    private struct SavedTab: Codable {
        var url: String
        var title: String
        var desktopMode: Bool
    }

    private struct SavedSession: Codable {
        var tabs: [SavedTab]
        var activeIndex: Int
    }

    init() {
        let routes = RouteCenter()
        self.routes = routes
        let prefs = PreferencesStore()
        self.prefs = prefs
        self.startPage = StartPageStore()
        self.bookmarks = BookmarkStore()
        self.history = HistoryStore()
        self.downloads = DownloadStore()
        self.progress = ProgressStore()
        fastDownloads.downloadStore = self.downloads
        self.googleAccount = GoogleAccountStore()
        self.favicons = FaviconStore()
        self.agent = AgentStore()
        self.agentProfiles = AgentProfileStore()
        self.agentMemory = AgentMemoryStore()
        self.plugins = PluginStore()
        self.blocker = ContentBlocker()
        let restored = Self.loadSavedSession(enabled: !prefs.incognitoOnLaunch)
        if restored.tabs.isEmpty {
            let first = BrowserTab.startPage(incognito: prefs.incognitoOnLaunch)
            tabs = [first]
            activeTabID = first.id
            progress.setActive(first.id)
        } else {
            tabs = restored.tabs
            activeTabID = restored.tabs[restored.activeIndex].id
            progress.setActive(activeTabID)
            pendingInitialLoadTabID = activeTabID
        }
        // 启动时预编译内置拦截规则，避免第一次导航时还没装上规则。
        Task { await blocker.ensureCompiled() }
        blockerObserver = blocker.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        routesObserver = routes.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        voiceObserver = voice.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        // 标签页在关闭 App 后仍然保留（无痕标签页除外）。
        sessionSink = Publishers.CombineLatest($tabs, $activeTabID)
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] tabs, activeID in
                Task { @MainActor in
                    self?.saveSession(tabs: tabs, activeID: activeID)
                }
            }
        backgroundSink = NotificationCenter.default
            .publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.saveSession(tabs: self.tabs, activeID: self.activeTabID)
                }
            }
        if routes.proxyReady {
            loadPendingRestoredTab()
        }
    }

    // MARK: - 标签页会话

    /// 只恢复普通标签页；无痕标签页从不落盘。
    private static func loadSavedSession(enabled: Bool) -> (tabs: [BrowserTab], activeIndex: Int) {
        guard enabled,
              let data = UserDefaults.standard.data(forKey: sessionKey),
              let session = try? JSONDecoder().decode(SavedSession.self, from: data),
              !session.tabs.isEmpty else {
            return ([], 0)
        }
        var tabs: [BrowserTab] = []
        for saved in session.tabs {
            guard let url = URL(string: saved.url),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { continue }
            var tab = BrowserTab.page(url: url)
            tab.title = saved.title.isEmpty ? (url.host ?? saved.url) : saved.title
            tab.desktopMode = saved.desktopMode
            tab.phase = .ready
            tab.needsLoad = true
            tabs.append(tab)
        }
        guard !tabs.isEmpty else { return ([], 0) }
        return (tabs, min(max(0, session.activeIndex), tabs.count - 1))
    }

    private func saveSession(tabs: [BrowserTab], activeID: UUID) {
        let restorable = tabs.filter {
            !$0.isIncognito && !$0.isStartPage && !$0.url.absoluteString.hasPrefix("about:")
        }
        guard !restorable.isEmpty else {
            // 「启动时进入无痕模式」不应该把上次的普通会话清掉。
            if !prefs.incognitoOnLaunch {
                UserDefaults.standard.removeObject(forKey: Self.sessionKey)
            }
            return
        }
        let saved = restorable.map {
            SavedTab(url: $0.url.absoluteString, title: $0.title, desktopMode: $0.desktopMode)
        }
        let activeIndex = restorable.firstIndex(where: { $0.id == activeID }) ?? 0
        if let data = try? JSONEncoder().encode(SavedSession(tabs: saved, activeIndex: activeIndex)) {
            UserDefaults.standard.set(data, forKey: Self.sessionKey)
        }
    }

    /// 启动时恢复的标签页要等代理就绪后再加载，避免留下空白页。
    func loadPendingRestoredTab() {
        guard let id = pendingInitialLoadTabID,
              let index = tabs.firstIndex(where: { $0.id == id }),
              tabs[index].needsLoad else { return }
        // 需要走 SSH 的页面等线路真的可用再加载，避免先失败一次再重试。
        guard routes.isReady(for: tabs[index].url.host) else { return }
        pendingInitialLoadTabID = nil
        tabs[index].needsLoad = false
        issue(.load(tabs[index].url), tabID: id)
    }

    /// SSH 刚连上时，如果当前页因为代理未就绪而失败，自动重试一次。
    func retryFailedPageIfNeeded() {
        guard !activeTab.isStartPage else { return }
        guard case .failed = activeTab.phase else { return }
        guard routes.isReady(for: activeTab.url.host) else { return }
        issue(.load(activeTab.url), tabID: activeTab.id)
    }

    var activeTab: BrowserTab {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    var preferredColorScheme: ColorScheme? {
        if activeTab.isIncognito { return .dark }
        return prefs.appearance.colorScheme
    }

    var canReopenClosedTab: Bool { !recentlyClosed.isEmpty }

    func updateActive(_ mutate: (inout BrowserTab) -> Void) {
        guard let index = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        mutate(&tabs[index])
    }

    func updateTab(id: UUID, _ mutate: (inout BrowserTab) -> Void) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        mutate(&tabs[index])
    }

    func openAddress(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let url = AddressBar.resolve(text, engine: prefs.searchEngine)
        navigate(to: url)
    }

    func navigate(to url: URL) {
        // Fail closed：线路没就绪时不要先把地址和标题改成目标网址，
        // 更不能悄悄用直连把它打开。
        guard routes.isReady(for: url.host) else {
            flash("线路还没有就绪，等代理连上后再打开。", good: false)
            return
        }
        updateActive {
            $0.url = url
            $0.addressText = url.absoluteString
            $0.title = url.host ?? "加载中"
            $0.translated = false
            $0.isStartPage = false
            $0.phase = .loading
        }
        isEditingAddress = false
        issue(.load(url))
    }

    func openURL(_ url: URL, inNewTab: Bool = false, incognito: Bool? = nil) {
        guard routes.isReady(for: url.host) else {
            flash("线路还没有就绪，等代理连上后再打开。", good: false)
            return
        }
        let useIncognito = incognito ?? activeTab.isIncognito
        if inNewTab {
            let tab = BrowserTab.page(url: url, incognito: useIncognito)
            tabs.append(tab)
            activeTabID = tab.id
            progress.setActive(tab.id)
            issue(.load(url), tabID: tab.id)
        } else {
            if useIncognito != activeTab.isIncognito {
                let tab = BrowserTab.page(url: url, incognito: useIncognito)
                tabs.append(tab)
                activeTabID = tab.id
                progress.setActive(tab.id)
                issue(.load(url), tabID: tab.id)
            } else {
                navigate(to: url)
            }
        }
    }

    func newTab(incognito: Bool = false) {
        if incognito {
            let tab = BrowserTab.startPage(incognito: true)
            tabs.append(tab)
            activeTabID = tab.id
            progress.setActive(tab.id)
            showTabs = false
            isEditingAddress = false
            return
        }
        switch prefs.newTabMode {
        case .startPage:
            let tab = BrowserTab.startPage()
            tabs.append(tab)
            activeTabID = tab.id
            progress.setActive(tab.id)
        case .homepage:
            let url = prefs.homepageURL
            let tab = BrowserTab.page(url: url)
            tabs.append(tab)
            activeTabID = tab.id
            progress.setActive(tab.id)
            issue(.load(url), tabID: tab.id)
        }
        showTabs = false
        isEditingAddress = false
    }

    func closeTab(_ id: UUID) {
        if let tab = tabs.first(where: { $0.id == id }), !tab.isStartPage {
            pushClosed(tab)
        }
        progress.remove(id)
        guard tabs.count > 1 else {
            let fresh = BrowserTab.startPage()
            tabs = [fresh]
            activeTabID = fresh.id
            progress.setActive(fresh.id)
            return
        }
        tabs.removeAll { $0.id == id }
        if activeTabID == id {
            activeTabID = tabs[0].id
            progress.setActive(tabs[0].id)
        }
    }

    func reopenClosedTab() {
        guard let record = recentlyClosed.first else { return }
        recentlyClosed.removeFirst()
        let tab = BrowserTab.page(url: record.url, incognito: record.isIncognito)
        var restored = tab
        restored.title = record.title
        tabs.append(restored)
        activeTabID = restored.id
        progress.setActive(restored.id)
        issue(.load(record.url), tabID: restored.id)
        showTabs = false
    }

    private func pushClosed(_ tab: BrowserTab) {
        let record = ClosedTabRecord(id: UUID(), url: tab.url, title: tab.title, isIncognito: tab.isIncognito)
        recentlyClosed.removeAll { $0.url == record.url && $0.isIncognito == record.isIncognito }
        recentlyClosed.insert(record, at: 0)
        if recentlyClosed.count > 20 {
            recentlyClosed = Array(recentlyClosed.prefix(20))
        }
    }

    func selectTab(_ id: UUID) {
        if activeTabID != id, !activeTab.isStartPage {
            issue(.takeSnapshot, tabID: activeTabID)
        }
        activeTabID = id
        progress.setActive(id)
        showTabs = false
        isEditingAddress = false
        if let index = tabs.firstIndex(where: { $0.id == id }), tabs[index].needsLoad {
            pendingInitialLoadTabID = id
            if routes.proxyReady {
                loadPendingRestoredTab()
            }
        }
    }

    func issue(_ command: BrowserCommand, tabID: UUID? = nil) {
        pendingCommand = (tabID ?? activeTabID, command)
        commandNonce += 1
    }

    func openGoogleSignIn() {
        showGoogleAccount = false
        showSettings = false
        // Google web session must live in the persistent (non-incognito) data store.
        if activeTab.isIncognito {
            let tab = BrowserTab.page(url: GoogleAccountStore.signInURL, incognito: false)
            tabs.append(tab)
            activeTabID = tab.id
            progress.setActive(tab.id)
            issue(.load(GoogleAccountStore.signInURL), tabID: tab.id)
        } else {
            navigate(to: GoogleAccountStore.signInURL)
        }
        flash("正在打开谷歌登录页（走当前线路）", good: true)
    }

    func openGoogleManage() {
        showGoogleAccount = false
        showSettings = false
        openURL(GoogleAccountStore.manageURL, inNewTab: true, incognito: false)
    }

    func openGmail() {
        showGoogleAccount = false
        showSettings = false
        // Opens Gmail in-app over the current route. No push / no background polling.
        if activeTab.isIncognito {
            openURL(GoogleAccountStore.gmailURL, inNewTab: true, incognito: false)
        } else {
            openURL(GoogleAccountStore.gmailURL, inNewTab: true, incognito: false)
        }
        flash("正在打开 Gmail（走当前线路）", good: true)
    }


    func requestPageContext() async -> AgentPageContext {
        if activeTab.isStartPage {
            return AgentPageContext(title: activeTab.title, url: nil, text: "")
        }
        return await withCheckedContinuation { (cont: CheckedContinuation<AgentPageContext, Never>) in
            pageContextContinuation?.resume(returning: AgentPageContext(
                title: activeTab.title,
                url: activeTab.isStartPage ? nil : activeTab.url,
                text: ""
            ))
            pageContextContinuation = cont
            issue(.extractPageContext)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                if let pending = self.pageContextContinuation {
                    self.pageContextContinuation = nil
                    pending.resume(returning: AgentPageContext(
                        title: self.activeTab.title,
                        url: self.activeTab.isStartPage ? nil : self.activeTab.url,
                        text: ""
                    ))
                }
            }
        }
    }

    // MARK: - 智能体页面操作

    func runAgentPageScript(tabID: UUID, script: String, timeout: TimeInterval = 4) async -> String {
        if agentPageContinuation != nil {
            resumePendingAgentPageScript(result: nil, error: "被新的页面操作替换")
        }
        let command = AgentPageCommand(id: UUID(), tabID: tabID, script: script)
        let (result, error) = await withCheckedContinuation { (continuation: CheckedContinuation<(Any?, String?), Never>) in
            agentPageContinuation = continuation
            agentPageCommand = command
            agentPageTimeoutTask?.cancel()
            agentPageTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard !Task.isCancelled, let self, self.agentPageCommand?.id == command.id else { return }
                self.resumePendingAgentPageScript(result: nil, error: "页面没有响应，可能正在加载。")
            }
        }
        if let error {
            return "页面操作失败：\(error)"
        }
        return AgentPageScripts.format(result: result)
    }

    func finishAgentPageScript(id: UUID, result: Any?, error: String?) {
        guard agentPageCommand?.id == id else { return }
        resumePendingAgentPageScript(result: result, error: error)
    }

    private func resumePendingAgentPageScript(result: Any?, error: String?) {
        guard let continuation = agentPageContinuation else { return }
        agentPageContinuation = nil
        agentPageCommand = nil
        agentPageTimeoutTask?.cancel()
        agentPageTimeoutTask = nil
        continuation.resume(returning: (result, error))
    }

    func fulfillPageContext(title: String, url: URL?, text: String) {
        guard let cont = pageContextContinuation else { return }
        pageContextContinuation = nil
        cont.resume(returning: AgentPageContext(title: title, url: url, text: text))
    }

    /// 清掉某个网站的 Cookie / 缓存 / 本地存储，用于重定向循环或登录异常。
    func clearSiteData(host: String?) async {
        guard let host, !host.isEmpty else { return }
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let target = records.filter { record in
            record.displayName.lowercased().contains(host.lowercased())
        }
        guard !target.isEmpty else { return }
        await store.removeData(ofTypes: types, for: target)
        flash("已清除 \(host) 的网站数据", good: true)
    }

    func fetchServerSnapshot() async throws -> ServerSnapshot {
        guard routes.mode == .ssh || routes.mode == .smart else {
            throw SSHTunnelError.message("当前是本地直连，没有服务器。")
        }
        guard !routes.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SSHTunnelError.message("还没有配置服务器。")
        }
        let command = #"""
        printf '__OS__\n'; ( . /etc/os-release 2>/dev/null; printf '%s\n' "${PRETTY_NAME:-unknown}" )
        printf '__UNAME__\n'; uname -srm
        printf '__UPTIME__\n'; (uptime -p 2>/dev/null || uptime)
        printf '__CPU__\n'; (nproc 2>/dev/null || getconf _NPROCESSORS_ONLN)
        printf '__LOAD__\n'; cat /proc/loadavg
        printf '__MEM__\n'; free -m 2>/dev/null | awk 'NR==2{print $2" "$3" "$4" "$7}'
        printf '__DISK__\n'; df -Pm / | awk 'NR==2{print $2" "$3" "$4" "$5}'
        printf '__HOST__\n'; hostname
        """#
        let output = try await routes.runReadOnlyCommand(command)
        return ServerSnapshot.parse(output)
    }

    // MARK: - 语音对话

    func startVoiceConversation() {
        guard !voiceActive else { return }
        voiceActive = true
        voice.onFinalUtterance = { [weak self] text in
            guard let self else { return }
            Task { @MainActor in
                await self.handleVoiceUtterance(text)
            }
        }
        Task { await voice.start() }
    }

    func stopVoiceConversation() {
        voice.onFinalUtterance = nil
        voice.stop()
        voiceActive = false
    }

    private func handleVoiceUtterance(_ text: String) async {
        guard voiceActive else { return }
        guard agent.isConfigured else {
            voice.speak("还没有配置智能体接口。请到设置里填写地址、密钥和模型名。")
            return
        }

        let page = await requestPageContext()
        let memoryLines = agentMemory.contextLines(
            host: activeTab.url.host,
            server: routes.host
        )
        await agent.send(
            userText: text,
            page: page,
            profile: agentProfiles.active,
            memoryLines: memoryLines,
            proxySpec: activeProxySpec,
            proxyExpected: proxyExpected,
            proxyReady: routes.isReady(for: activeTab.url.host),
            perform: { [weak self] action in
                guard let self else { return "操作已取消。" }
                return await self.performAgentAction(action)
            }
        )

        guard voiceActive else { return }
        let reply = agent.messages.last(where: { $0.role != .user })?.text
            ?? "这次没有收到回复。"
        voice.speak(reply)
    }

    func performAgentAction(_ action: AgentAction) async -> String {
        switch action {
        case .openURL(let url):
            openURL(url, inNewTab: false)
            return "已在当前标签打开 \(url.absoluteString)"
        case .search(let query):
            openAddress(query)
            return "已用当前搜索引擎搜索「\(query)」"
        case .newTab:
            newTab()
            return "已新建标签页"
        case .pageSnapshot:
            let text = await runAgentPageScript(tabID: activeTab.id, script: AgentPageScripts.snapshot)
            return "当前页面可交互元素：\n" + text
        case .clickElement(let id):
            return await runAgentPageScript(tabID: activeTab.id, script: AgentPageScripts.click(id: id))
        case .fillElement(let id, let text):
            return await runAgentPageScript(
                tabID: activeTab.id,
                script: AgentPageScripts.fill(id: id, text: text)
            )
        case .scrollPage(let direction):
            return await runAgentPageScript(tabID: activeTab.id, script: AgentPageScripts.scroll(direction: direction))
        case .serverStatus:
            do {
                let snapshot = try await fetchServerSnapshot()
                return snapshot.promptText
            } catch {
                return "读取服务器失败：\(error.localizedDescription)"
            }
        }
    }

    func refreshGoogleAvatarIfNeeded() {
        Task {
            await avatarProbe.refreshIfNeeded(
                account: googleAccount,
                proxySpec: activeProxySpec,
                proxyExpected: proxyExpected
            )
        }
    }

    func ensureStartPageLogos() {
        Task {
            let spec = activeProxySpec
            let expected = proxyExpected
            for engine in prefs.searchEngines {
                await favicons.ensureSearchEngineLogo(engine, proxySpec: spec, proxyExpected: expected)
            }
            for item in startPage.shortcuts {
                await favicons.ensureFavicon(forURLString: item.url, proxySpec: spec, proxyExpected: expected)
            }
        }
    }


    func toggleBookmark() {
        let tab = activeTab
        guard !tab.isStartPage else { return }
        if bookmarks.contains(url: tab.url.absoluteString) {
            if let item = bookmarks.items.first(where: { $0.url == tab.url.absoluteString }) {
                bookmarks.remove(item.id)
                flash("已取消书签", good: true)
            }
        } else {
            bookmarks.add(title: tab.title, url: tab.url.absoluteString)
            flash("已加入书签", good: true)
        }
    }

    func toggleDesktopMode() {
        let next = !activeTab.desktopMode
        updateActive { $0.desktopMode = next }
        issue(.setDesktopMode(next))
        flash(next ? "已请求桌面版网站" : "已恢复手机版网站", good: true)
    }

    func flash(_ text: String, good: Bool = true) {
        banner = text
        bannerGood = good
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            banner = nil
        }
    }

    var proxyExpected: Bool { routes.proxyExpected }

    var proxyReady: Bool { routes.proxyReady }

    var activeProxySpec: BrowserProxySpec? { routes.activeProxySpec }

    /// Kept for call sites that still say sshReady; means “proxy lane is ready”.
    var sshReady: Bool { routes.proxyReady }

    func addressSuggestions(for draft: String) -> [Suggestion] {
        let q = draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        var out: [Suggestion] = []
        var seen = Set<String>()
        for item in bookmarks.items {
            if item.title.lowercased().contains(q) || item.url.lowercased().contains(q) {
                if seen.insert(item.url).inserted {
                    out.append(Suggestion(title: item.title, url: item.url, kind: .bookmark))
                }
            }
            if out.count >= 8 { break }
        }
        if !activeTab.isIncognito {
            for item in history.items {
                if item.title.lowercased().contains(q) || item.url.lowercased().contains(q) {
                    if seen.insert(item.url).inserted {
                        out.append(Suggestion(title: item.title, url: item.url, kind: .history))
                    }
                }
                if out.count >= 12 { break }
            }
        }
        return out
    }

    struct Suggestion: Identifiable {
        enum Kind { case bookmark, history }
        var id: String { url + kindTitle }
        var title: String
        var url: String
        var kind: Kind
        var kindTitle: String { kind == .bookmark ? "书签" : "历史" }
    }
}
