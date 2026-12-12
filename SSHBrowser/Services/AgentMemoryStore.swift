import Foundation

enum AgentMemoryScope: String, Codable, CaseIterable, Identifiable {
    case global
    case site
    case server

    var id: String { rawValue }

    var title: String {
        switch self {
        case .global: return "全局"
        case .site: return "当前网站"
        case .server: return "当前服务器"
        }
    }

    var icon: String {
        switch self {
        case .global: return "person.crop.circle"
        case .site: return "globe"
        case .server: return "server.rack"
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .global: return "不需要域名"
        case .site: return "example.com"
        case .server: return "服务器地址或别名"
        }
    }
}

struct AgentMemoryItem: Identifiable, Codable, Equatable {
    var id: UUID
    var scope: AgentMemoryScope
    /// 网站作用域存 host，服务器作用域存地址；全局为空。
    var key: String
    var text: String
    var enabled: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        scope: AgentMemoryScope,
        key: String = "",
        text: String,
        enabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.scope = scope
        self.key = key
        self.text = text
        self.enabled = enabled
        self.createdAt = createdAt
    }

    var keyTitle: String {
        switch scope {
        case .global:
            return "全局"
        case .site:
            return key.isEmpty ? "未指定网站" : key
        case .server:
            return key.isEmpty ? "未指定服务器" : key
        }
    }
}

@MainActor
final class AgentMemoryStore: ObservableObject {
    @Published private(set) var items: [AgentMemoryItem]

    private let defaults = UserDefaults.standard
    private let storageKey = "lan.browser.agent.memory"

    init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([AgentMemoryItem].self, from: data) {
            items = decoded
        } else {
            items = []
        }
    }

    var enabledCount: Int {
        items.filter(\.enabled).count
    }

    func add(scope: AgentMemoryScope, key: String, text: String) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }
        let normalizedKey = Self.normalizedKey(key, scope: scope)
        items.insert(
            AgentMemoryItem(scope: scope, key: normalizedKey, text: trimmedText),
            at: 0
        )
        persist()
    }

    func update(_ item: AgentMemoryItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var updated = item
        updated.key = Self.normalizedKey(item.key, scope: item.scope)
        items[index] = updated
        persist()
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func setEnabled(id: UUID, enabled: Bool) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].enabled = enabled
        persist()
    }

    /// 只把和当前网页 / 服务器相关的记忆带进提示词，避免越用越贵。
    func contextLines(host: String?, server: String?, limit: Int = 12) -> [String] {
        let normalizedHost = host?.lowercased()
        let normalizedServer = server?.trimmingCharacters(in: .whitespacesAndNewlines)
        let relevant = items.filter { item in
            guard item.enabled else { return false }
            switch item.scope {
            case .global:
                return true
            case .site:
                guard let normalizedHost, !item.key.isEmpty else { return false }
                return Self.hostMatches(normalizedHost, pattern: item.key)
            case .server:
                guard let normalizedServer, !item.key.isEmpty else { return false }
                return item.key.lowercased() == normalizedServer.lowercased()
            }
        }
        return relevant.prefix(limit).map { item in
            let text = item.text.count > 500 ? String(item.text.prefix(500)) + "…" : item.text
            switch item.scope {
            case .global:
                return "全局：\(text)"
            case .site:
                return "网站 \(item.key)：\(text)"
            case .server:
                return "服务器 \(item.key)：\(text)"
            }
        }
    }

    private static func normalizedKey(_ raw: String, scope: AgentMemoryScope) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch scope {
        case .global:
            return ""
        case .site:
            let hostPart = trimmed
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .split(separator: "/").first.map(String.init) ?? trimmed
            return hostPart.lowercased()
        case .server:
            return trimmed
        }
    }

    private static func hostMatches(_ host: String, pattern: String) -> Bool {
        let normalized = pattern.lowercased()
        return host == normalized || host.hasSuffix("." + normalized)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
