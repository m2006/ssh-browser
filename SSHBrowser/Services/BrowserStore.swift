import Foundation
import SwiftUI
import WebKit

struct BookmarkItem: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var title: String
    var url: String
    var createdAt: Date = Date()
}

struct HistoryItem: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var title: String
    var url: String
    var visitedAt: Date = Date()
}

struct DownloadItem: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var fileName: String
    var sourceURL: String
    var localPath: String
    var createdAt: Date = Date()
    var byteCount: Int64
}

enum SearchEngine: String, Codable, CaseIterable, Identifiable {
    case bing
    case baidu
    case google

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bing: return "必应"
        case .baidu: return "百度"
        case .google: return "Google"
        }
    }

    var detail: String {
        switch self {
        case .bing: return "地址栏关键词用必应搜索，走当前线路。"
        case .baidu: return "地址栏关键词用百度搜索，走当前线路。"
        case .google: return "地址栏关键词用 Google 搜索；走「我的 SSH」时更稳。"
        }
    }

    func searchURL(for query: String) -> URL {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        switch self {
        case .bing:
            return URL(string: "https://www.bing.com/search?q=\(q)")!
        case .baidu:
            return URL(string: "https://www.baidu.com/s?wd=\(q)")!
        case .google:
            return URL(string: "https://www.google.com/search?q=\(q)")!
        }
    }
}

enum NewTabMode: String, Codable, CaseIterable, Identifiable {
    case startPage
    case homepage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .startPage: return "起始页"
        case .homepage: return "主页"
        }
    }
}

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor
final class PreferencesStore: ObservableObject {
    @Published var searchEngine: SearchEngine {
        didSet { defaults.set(searchEngine.rawValue, forKey: Keys.searchEngine) }
    }
    @Published var newTabMode: NewTabMode {
        didSet { defaults.set(newTabMode.rawValue, forKey: Keys.newTabMode) }
    }
    @Published var homepage: String {
        didSet { defaults.set(homepage, forKey: Keys.homepage) }
    }
    @Published var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    @Published var webDarkMode: WebDarkMode {
        didSet { defaults.set(webDarkMode.rawValue, forKey: Keys.webDarkMode) }
    }
    @Published var forceWebDark: Bool {
        didSet { defaults.set(forceWebDark, forKey: Keys.forceWebDark) }
    }
    @Published var autoConnectSSH: Bool {
        didSet { defaults.set(autoConnectSSH, forKey: Keys.autoConnect) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let searchEngine = "lan.browser.prefs.searchEngine"
        static let newTabMode = "lan.browser.prefs.newTabMode"
        static let homepage = "lan.browser.prefs.homepage"
        static let appearance = "lan.browser.prefs.appearance"
        static let webDarkMode = "lan.browser.prefs.webDarkMode"
        static let forceWebDark = "lan.browser.prefs.forceWebDark"
        static let autoConnect = "lan.browser.prefs.autoConnect"
    }

    init() {
        searchEngine = SearchEngine(rawValue: defaults.string(forKey: Keys.searchEngine) ?? "") ?? .bing
        newTabMode = NewTabMode(rawValue: defaults.string(forKey: Keys.newTabMode) ?? "") ?? .startPage
        homepage = defaults.string(forKey: Keys.homepage) ?? "https://www.bing.com"
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        webDarkMode = WebDarkMode(rawValue: defaults.string(forKey: Keys.webDarkMode) ?? "") ?? .matchAppearance
        if defaults.object(forKey: Keys.forceWebDark) == nil {
            forceWebDark = false
        } else {
            forceWebDark = defaults.bool(forKey: Keys.forceWebDark)
        }
        if defaults.object(forKey: Keys.autoConnect) == nil {
            autoConnectSSH = true
        } else {
            autoConnectSSH = defaults.bool(forKey: Keys.autoConnect)
        }
    }

    var homepageURL: URL {
        AddressBar.resolve(homepage, engine: searchEngine)
    }

    /// Whether the web content should request / force a dark appearance right now.
    func wantsWebDark(preferredScheme: ColorScheme?) -> Bool {
        switch webDarkMode {
        case .off:
            return false
        case .alwaysDark:
            return true
        case .matchAppearance:
            if let preferredScheme { return preferredScheme == .dark }
            // Follow system when appearance is .system
            return UITraitCollection.current.userInterfaceStyle == .dark
        }
    }
}

@MainActor
final class BookmarkStore: ObservableObject {
    @Published private(set) var items: [BookmarkItem] = []
    private let key = "lan.browser.bookmarks"
    private let defaults = UserDefaults.standard

    init() {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([BookmarkItem].self, from: data) {
            items = decoded
        }
    }

    func add(title: String, url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("about:") else { return }
        if items.contains(where: { $0.url == trimmed }) { return }
        items.insert(BookmarkItem(title: title.isEmpty ? trimmed : title, url: trimmed), at: 0)
        save()
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    func contains(url: String) -> Bool {
        items.contains { $0.url == url }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var items: [HistoryItem] = []
    private let key = "lan.browser.history"
    private let defaults = UserDefaults.standard
    private let limit = 400

    init() {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([HistoryItem].self, from: data) {
            items = decoded
        }
    }

    func record(title: String, url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("about:") else { return }
        items.removeAll { $0.url == trimmed }
        items.insert(HistoryItem(title: title.isEmpty ? trimmed : title, url: trimmed), at: 0)
        if items.count > limit {
            items = Array(items.prefix(limit))
        }
        save()
    }

    func clear() {
        items = []
        save()
    }

    /// Recent unique hosts/pages for start-page shortcuts.
    func recentShortcuts(limit: Int = 8) -> [HistoryItem] {
        var seen = Set<String>()
        var out: [HistoryItem] = []
        for item in items {
            let host = URL(string: item.url)?.host ?? item.url
            if seen.insert(host).inserted {
                out.append(item)
                if out.count >= limit { break }
            }
        }
        return out
    }

    func groupedByDay() -> [(day: Date, items: [HistoryItem])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: items) { item -> Date in
            calendar.startOfDay(for: item.visitedAt)
        }
        return grouped.keys.sorted(by: >).map { day in
            (day, grouped[day]!.sorted { $0.visitedAt > $1.visitedAt })
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

@MainActor
final class DownloadStore: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []
    private let key = "lan.browser.downloads"
    private let defaults = UserDefaults.standard

    var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([DownloadItem].self, from: data) {
            items = decoded.filter { FileManager.default.fileExists(atPath: $0.localPath) }
        }
    }

    func add(fileName: String, sourceURL: String, localURL: URL, byteCount: Int64) {
        let item = DownloadItem(
            fileName: fileName,
            sourceURL: sourceURL,
            localPath: localURL.path,
            byteCount: byteCount
        )
        items.insert(item, at: 0)
        save()
    }

    func remove(_ id: UUID) {
        if let item = items.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(atPath: item.localPath)
        }
        items.removeAll { $0.id == id }
        save()
    }

    func clear() {
        for item in items {
            try? FileManager.default.removeItem(atPath: item.localPath)
        }
        items = []
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: key)
        }
    }
}

enum AddressBar {
    static func resolve(_ raw: String, engine: SearchEngine) -> URL {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return engine.searchURL(for: "")
        }
        if let url = URL(string: text), url.scheme == "http" || url.scheme == "https", url.host != nil {
            return url
        }
        if text.contains(" ") || !text.contains(".") || text.hasPrefix("?") {
            return engine.searchURL(for: text)
        }
        if text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://") {
            return URL(string: text) ?? engine.searchURL(for: text)
        }
        if let url = URL(string: "https://\(text)"), url.host != nil {
            return url
        }
        return engine.searchURL(for: text)
    }

    static func displayHost(for url: URL) -> String {
        if url.absoluteString.hasPrefix("about:") { return "新标签页" }
        return url.host ?? url.absoluteString
    }

    static func isSecure(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
    }
}

enum BrowsingDataCleaner {
    static func clear(history: HistoryStore, cookies: Bool, cache: Bool) async {
        var types = Set<String>()
        if cookies {
            types.insert(WKWebsiteDataTypeCookies)
            types.insert(WKWebsiteDataTypeLocalStorage)
            types.insert(WKWebsiteDataTypeSessionStorage)
            types.insert(WKWebsiteDataTypeIndexedDBDatabases)
            types.insert(WKWebsiteDataTypeWebSQLDatabases)
        }
        if cache {
            types.insert(WKWebsiteDataTypeDiskCache)
            types.insert(WKWebsiteDataTypeMemoryCache)
        }
        if !types.isEmpty {
            let store = WKWebsiteDataStore.default()
            let records = await store.dataRecords(ofTypes: types)
            await store.removeData(ofTypes: types, for: records)
        }
    }
}
