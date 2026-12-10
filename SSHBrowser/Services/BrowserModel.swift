import Combine
import Foundation
import SwiftUI
import UIKit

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
    @Published var showTabs = false
    @Published var showBookmarks = false
    @Published var showHistory = false
    @Published var showDownloads = false
    @Published var showSettings = false
    @Published var showFind = false
    @Published var showGoogleAccount = false
    @Published var showAgent = false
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
    let progress: ProgressStore
    let googleAccount: GoogleAccountStore
    let favicons: FaviconStore
    let agent: AgentStore
    let plugins: PluginStore
    let blocker: ContentBlocker
    private let avatarProbe = GoogleAvatarProbe()
    private var pageContextContinuation: CheckedContinuation<AgentPageContext, Never>?

    private var bannerTask: Task<Void, Never>?
    /// 把拦截器的变化转发给界面，确保开关后网页立即重新安装规则。
    private var blockerObserver: AnyCancellable?

    init() {
        let routes = RouteCenter()
        self.routes = routes
        self.prefs = PreferencesStore()
        self.startPage = StartPageStore()
        self.bookmarks = BookmarkStore()
        self.history = HistoryStore()
        self.downloads = DownloadStore()
        self.progress = ProgressStore()
        self.googleAccount = GoogleAccountStore()
        self.favicons = FaviconStore()
        self.agent = AgentStore()
        self.plugins = PluginStore()
        self.blocker = ContentBlocker()
        let first = BrowserTab.startPage(incognito: prefs.incognitoOnLaunch)
        tabs = [first]
        activeTabID = first.id
        progress.setActive(first.id)
        // 启动时预编译内置拦截规则，避免第一次导航时还没装上规则。
        Task { await blocker.ensureCompiled() }
        blockerObserver = blocker.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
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

    func fulfillPageContext(title: String, url: URL?, text: String) {
        guard let cont = pageContextContinuation else { return }
        pageContextContinuation = nil
        cont.resume(returning: AgentPageContext(title: title, url: url, text: text))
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
