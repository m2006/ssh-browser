import Foundation
import SwiftUI

struct BrowserTab: Identifiable, Equatable {
    let id: UUID
    var url: URL
    var title: String
    var addressText: String
    var canGoBack: Bool
    var canGoForward: Bool
    var isLoading: Bool
    var estimatedProgress: Double
    var phase: WebPhase
    var translated: Bool
    var findText: String

    static func fresh(url: URL = URL(string: "https://cn.bing.com")!) -> BrowserTab {
        BrowserTab(
            id: UUID(),
            url: url,
            title: "新标签",
            addressText: url.absoluteString,
            canGoBack: false,
            canGoForward: false,
            isLoading: false,
            estimatedProgress: 0,
            phase: .loading,
            translated: false,
            findText: ""
        )
    }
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
    case find(String)
    case clearFind
    case translateToChinese
    case restoreOriginal
    case snapshot
}

@MainActor
final class BrowserModel: ObservableObject {
    @Published var tabs: [BrowserTab]
    @Published var activeTabID: UUID
    @Published var showTabs = false
    @Published var showBookmarks = false
    @Published var showHistory = false
    @Published var showDownloads = false
    @Published var showSettings = false
    @Published var showFind = false
    @Published var shareURL: URL?
    @Published var banner: String?
    @Published var bannerGood = true
    @Published var pendingCommand: (tabID: UUID, command: BrowserCommand)?
    @Published var commandNonce = 0

    let routes: RouteCenter
    let bookmarks: BookmarkStore
    let history: HistoryStore
    let downloads: DownloadStore

    private var bannerTask: Task<Void, Never>?

    init() {
        let routes = RouteCenter()
        self.routes = routes
        self.bookmarks = BookmarkStore()
        self.history = HistoryStore()
        self.downloads = DownloadStore()
        let first = BrowserTab.fresh()
        tabs = [first]
        activeTabID = first.id
    }

    var activeTab: BrowserTab {
        tabs.first(where: { $0.id == activeTabID }) ?? tabs[0]
    }

    var activeIndex: Int {
        tabs.firstIndex(where: { $0.id == activeTabID }) ?? 0
    }

    func updateActive(_ mutate: (inout BrowserTab) -> Void) {
        guard let index = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        mutate(&tabs[index])
    }

    func updateTab(id: UUID, _ mutate: (inout BrowserTab) -> Void) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        mutate(&tabs[index])
    }

    func openAddress(_ raw: String) {
        let url = AddressBar.resolve(raw)
        updateActive {
            $0.url = url
            $0.addressText = url.absoluteString
            $0.translated = false
            $0.phase = .loading
        }
        issue(.load(url))
    }

    func openURL(_ url: URL, inNewTab: Bool = false) {
        if inNewTab {
            let tab = BrowserTab.fresh(url: url)
            tabs.append(tab)
            activeTabID = tab.id
            issue(.load(url), tabID: tab.id)
        } else {
            updateActive {
                $0.url = url
                $0.addressText = url.absoluteString
                $0.translated = false
                $0.phase = .loading
            }
            issue(.load(url))
        }
    }

    func newTab(url: URL = URL(string: "https://cn.bing.com")!) {
        let tab = BrowserTab.fresh(url: url)
        tabs.append(tab)
        activeTabID = tab.id
        showTabs = false
        issue(.load(url), tabID: tab.id)
    }

    func closeTab(_ id: UUID) {
        guard tabs.count > 1 else {
            let fresh = BrowserTab.fresh()
            tabs = [fresh]
            activeTabID = fresh.id
            issue(.load(fresh.url), tabID: fresh.id)
            return
        }
        tabs.removeAll { $0.id == id }
        if activeTabID == id {
            activeTabID = tabs[0].id
        }
    }

    func selectTab(_ id: UUID) {
        activeTabID = id
        showTabs = false
    }

    func issue(_ command: BrowserCommand, tabID: UUID? = nil) {
        pendingCommand = (tabID ?? activeTabID, command)
        commandNonce += 1
    }

    func toggleBookmark() {
        let tab = activeTab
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

    func flash(_ text: String, good: Bool = true) {
        banner = text
        bannerGood = good
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            banner = nil
        }
    }

    var proxyPort: UInt16? {
        routes.mode == .ssh ? routes.socksPort : nil
    }

    var proxyExpected: Bool {
        routes.mode == .ssh
    }

    var sshReady: Bool {
        routes.mode != .ssh || routes.socksPort != nil
    }
}
