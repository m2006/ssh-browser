import Foundation
import SwiftUI
import UIKit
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

struct SearchEngineItem: Identifiable, Codable, Equatable, Hashable {
    var id: String
    var title: String
    /// Search URL template. Use %s or {searchTerms} for the query.
    var template: String
    var isBuiltIn: Bool
    /// Optional user-picked logo file name under Documents/SearchEngineLogos/
    var customLogoFileName: String?

    var detail: String {
        if isBuiltIn {
            switch id {
            case "builtin.bing": return "地址栏关键词用必应搜索，走当前线路。"
            case "builtin.baidu": return "地址栏关键词用百度搜索，走当前线路。"
            case "builtin.google": return "地址栏关键词用 Google 搜索；走「我的 SSH」时更稳。"
            default: return "内置搜索引擎，走当前线路。"
            }
        }
        return "自定义搜索引擎。模板需包含 %s 或 {searchTerms}。"
    }

    var logoHost: String? {
        guard let url = URL(string: template.replacingOccurrences(of: "%s", with: "q")
            .replacingOccurrences(of: "{searchTerms}", with: "q")),
              let host = url.host else { return nil }
        return FaviconStore.normalizeHost(host)
    }

    func searchURL(for query: String) -> URL {
        // 不能直接用 .urlQueryAllowed：它允许 & = + # %，会把「C++」「a&b」「100%」这类关键词截断。
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#%")
        let q = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        var filled = template
        if filled.contains("{searchTerms}") {
            filled = filled.replacingOccurrences(of: "{searchTerms}", with: q)
        } else {
            filled = filled.replacingOccurrences(of: "%s", with: q)
        }
        if let url = URL(string: filled), url.scheme == "http" || url.scheme == "https" {
            return url
        }
        return URL(string: "https://www.bing.com/search?q=\(q)")
            ?? URL(string: "https://www.bing.com")!
    }

    static let builtins: [SearchEngineItem] = [
        SearchEngineItem(
            id: "builtin.bing",
            title: "必应",
            template: "https://www.bing.com/search?q=%s",
            isBuiltIn: true,
            customLogoFileName: nil
        ),
        SearchEngineItem(
            id: "builtin.baidu",
            title: "百度",
            template: "https://www.baidu.com/s?wd=%s",
            isBuiltIn: true,
            customLogoFileName: nil
        ),
        SearchEngineItem(
            id: "builtin.google",
            title: "Google",
            template: "https://www.google.com/search?q=%s",
            isBuiltIn: true,
            customLogoFileName: nil
        )
    ]

    static func validate(title: String, template: String) -> String? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let tmpl = template.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "请填写名称" }
        if tmpl.isEmpty { return "请填写搜索网址模板" }
        guard let url = URL(string: tmpl.replacingOccurrences(of: "%s", with: "test")
            .replacingOccurrences(of: "{searchTerms}", with: "test")),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return "模板必须是 http/https 网址"
        }
        if !(tmpl.contains("%s") || tmpl.contains("{searchTerms}")) {
            return "模板里要用 %s 或 {searchTerms} 表示关键词"
        }
        return nil
    }

    static var logosDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SearchEngineLogos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func customLogoURL() -> URL? {
        guard let name = customLogoFileName, !name.isEmpty else { return nil }
        return Self.logosDirectory.appendingPathComponent(name)
    }

    func customLogoImage() -> UIImage? {
        guard let url = customLogoURL(),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    @discardableResult
    mutating func saveCustomLogo(_ image: UIImage) -> Bool {
        let resized = FaviconStore.resize(image, maxSide: 128)
        guard let data = resized.pngData() else { return false }
        let fileName = "\(id).png"
        let url = Self.logosDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: .atomic)
            customLogoFileName = fileName
            return true
        } catch {
            return false
        }
    }

    mutating func clearCustomLogo() {
        if let url = customLogoURL() {
            try? FileManager.default.removeItem(at: url)
        }
        customLogoFileName = nil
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
    @Published var searchEngines: [SearchEngineItem] {
        didSet { saveEngines() }
    }
    @Published var selectedSearchEngineID: String {
        didSet { defaults.set(selectedSearchEngineID, forKey: Keys.selectedEngine) }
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
    /// 启动时直接进入无痕模式。
    @Published var incognitoOnLaunch: Bool {
        didSet { defaults.set(incognitoOnLaunch, forKey: Keys.incognitoOnLaunch) }
    }
    /// 地址栏显示完整网址，而不是只显示域名。
    @Published var showFullAddress: Bool {
        didSet { defaults.set(showFullAddress, forKey: Keys.showFullAddress) }
    }
    /// 拦截明文 http 页面，避免在不知情的情况下被窃听。
    @Published var blockInsecureHTTP: Bool {
        didSet { defaults.set(blockInsecureHTTP, forKey: Keys.blockInsecureHTTP) }
    }
    /// 打开外文页面时自动用本机翻译成中文。
    @Published var autoTranslate: Bool {
        didSet { defaults.set(autoTranslate, forKey: Keys.autoTranslate) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let engines = "lan.browser.prefs.searchEngines.v2"
        static let selectedEngine = "lan.browser.prefs.selectedSearchEngine"
        static let searchEngineLegacy = "lan.browser.prefs.searchEngine"
        static let newTabMode = "lan.browser.prefs.newTabMode"
        static let homepage = "lan.browser.prefs.homepage"
        static let appearance = "lan.browser.prefs.appearance"
        static let webDarkMode = "lan.browser.prefs.webDarkMode"
        static let forceWebDark = "lan.browser.prefs.forceWebDark"
        static let autoConnect = "lan.browser.prefs.autoConnect"
        static let incognitoOnLaunch = "lan.browser.prefs.incognitoOnLaunch"
        static let showFullAddress = "lan.browser.prefs.showFullAddress"
        static let blockInsecureHTTP = "lan.browser.prefs.blockInsecureHTTP"
        static let autoTranslate = "lan.browser.prefs.autoTranslate"
    }

    var searchEngine: SearchEngineItem {
        searchEngines.first(where: { $0.id == selectedSearchEngineID })
            ?? searchEngines.first
            ?? SearchEngineItem.builtins[0]
    }

    init() {
        let loadedEngines: [SearchEngineItem]
        if let data = defaults.data(forKey: Keys.engines),
           let decoded = try? JSONDecoder().decode([SearchEngineItem].self, from: data),
           !decoded.isEmpty {
            loadedEngines = Self.mergeBuiltins(decoded)
        } else {
            loadedEngines = SearchEngineItem.builtins
        }

        let selectedID: String
        if let selected = defaults.string(forKey: Keys.selectedEngine),
           loadedEngines.contains(where: { $0.id == selected }) {
            selectedID = selected
        } else if let legacy = defaults.string(forKey: Keys.searchEngineLegacy) {
            switch legacy {
            case "google": selectedID = "builtin.google"
            case "baidu": selectedID = "builtin.baidu"
            default: selectedID = "builtin.bing"
            }
            defaults.set(selectedID, forKey: Keys.selectedEngine)
        } else {
            selectedID = "builtin.bing"
        }

        searchEngines = loadedEngines
        selectedSearchEngineID = selectedID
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
        incognitoOnLaunch = defaults.bool(forKey: Keys.incognitoOnLaunch)
        showFullAddress = defaults.bool(forKey: Keys.showFullAddress)
        blockInsecureHTTP = defaults.bool(forKey: Keys.blockInsecureHTTP)
        autoTranslate = defaults.bool(forKey: Keys.autoTranslate)
    }

    func selectEngine(_ id: String) {
        guard searchEngines.contains(where: { $0.id == id }) else { return }
        selectedSearchEngineID = id
    }

    func addEngine(title: String, template: String) -> String? {
        if let err = SearchEngineItem.validate(title: title, template: template) { return err }
        let item = SearchEngineItem(
            id: "custom.\(UUID().uuidString)",
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            template: template.trimmingCharacters(in: .whitespacesAndNewlines),
            isBuiltIn: false,
            customLogoFileName: nil
        )
        searchEngines.append(item)
        selectedSearchEngineID = item.id
        return nil
    }

    func updateEngine(id: String, title: String, template: String) -> String? {
        guard let index = searchEngines.firstIndex(where: { $0.id == id }) else { return "找不到该搜索引擎" }
        if searchEngines[index].isBuiltIn {
            return "内置搜索引擎不能改名称和模板"
        }
        if let err = SearchEngineItem.validate(title: title, template: template) { return err }
        searchEngines[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        searchEngines[index].template = template.trimmingCharacters(in: .whitespacesAndNewlines)
        return nil
    }

    func removeEngine(id: String) {
        guard let index = searchEngines.firstIndex(where: { $0.id == id }) else { return }
        guard !searchEngines[index].isBuiltIn else { return }
        searchEngines[index].clearCustomLogo()
        searchEngines.remove(at: index)
        if selectedSearchEngineID == id {
            selectedSearchEngineID = searchEngines.first?.id ?? "builtin.bing"
        }
    }

    func setEngineLogo(id: String, image: UIImage) -> Bool {
        guard let index = searchEngines.firstIndex(where: { $0.id == id }) else { return false }
        var engine = searchEngines[index]
        guard engine.saveCustomLogo(image) else { return false }
        searchEngines[index] = engine
        return true
    }

    func clearEngineLogo(id: String) {
        guard let index = searchEngines.firstIndex(where: { $0.id == id }) else { return }
        searchEngines[index].clearCustomLogo()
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
            return UITraitCollection.current.userInterfaceStyle == .dark
        }
    }

    private func saveEngines() {
        if let data = try? JSONEncoder().encode(searchEngines) {
            defaults.set(data, forKey: Keys.engines)
        }
    }

    private static func mergeBuiltins(_ stored: [SearchEngineItem]) -> [SearchEngineItem] {
        var byID = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for builtin in SearchEngineItem.builtins {
            if var existing = byID[builtin.id] {
                existing.title = builtin.title
                existing.template = builtin.template
                existing.isBuiltIn = true
                byID[builtin.id] = existing
            } else {
                byID[builtin.id] = builtin
            }
        }
        var result: [SearchEngineItem] = []
        for builtin in SearchEngineItem.builtins {
            if let item = byID.removeValue(forKey: builtin.id) {
                result.append(item)
            }
        }
        for item in stored where !item.isBuiltIn && !result.contains(where: { $0.id == item.id }) {
            result.append(item)
        }
        return result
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

    /// 删除单条历史记录。
    func remove(_ item: HistoryItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    /// 删除同一天的全部记录（历史页按天分组）。
    func remove(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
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
    static func normalizeSiteURL(_ raw: String) -> URL {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"), url.host != nil {
            return url
        }
        if text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://") {
            return URL(string: text) ?? URL(string: "https://www.bing.com")!
        }
        if let url = URL(string: "https://\(text)"), url.host != nil {
            return url
        }
        return URL(string: "https://www.bing.com")!
    }

    static func resolve(_ raw: String, engine: SearchEngineItem) -> URL {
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
