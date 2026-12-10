import Foundation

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
        guard !trimmed.isEmpty else { return }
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
    private let limit = 300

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
    /// 把地址栏输入变成可打开的 URL。看起来像搜索词时用必应中国站。
    static func resolve(_ raw: String) -> URL {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return URL(string: "https://cn.bing.com")!
        }
        if let url = URL(string: text), url.scheme == "http" || url.scheme == "https", url.host != nil {
            return url
        }
        if text.contains(" ") || !text.contains(".") || text.hasPrefix("?") {
            let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
            return URL(string: "https://cn.bing.com/search?q=\(query)")!
        }
        if text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://") {
            return URL(string: text) ?? URL(string: "https://cn.bing.com")!
        }
        if let url = URL(string: "https://\(text)"), url.host != nil {
            return url
        }
        let query = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        return URL(string: "https://cn.bing.com/search?q=\(query)")!
    }
}
