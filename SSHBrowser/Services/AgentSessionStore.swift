import Foundation

struct AgentSession: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var messages: [AgentChatMessage]
    /// 自动标题可以由首条用户消息更新；用户手动改过后不再覆盖。
    var titleIsAuto: Bool

    init(
        id: UUID = UUID(),
        title: String = "新对话",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [AgentChatMessage] = [],
        titleIsAuto: Bool = true
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.titleIsAuto = titleIsAuto
    }
}

@MainActor
final class AgentSessionStore: ObservableObject {
    @Published private(set) var sessions: [AgentSession]
    @Published private(set) var activeID: UUID

    private let fileURL: URL
    private let maxSessions = 50

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LanAgent", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("sessions.json")

        let loaded: [AgentSession]
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([AgentSession].self, from: data),
           !decoded.isEmpty {
            loaded = decoded.map { session in
                var session = session
                session.messages = session.messages.map { message in
                    var message = message
                    if message.isStreaming {
                        message.isStreaming = false
                        if message.text.isEmpty {
                            message.failed = true
                        }
                    }
                    return message
                }
                return session
            }
        } else {
            loaded = [AgentSession()]
        }
        sessions = loaded
        if let raw = UserDefaults.standard.string(forKey: "lan.browser.agent.activeSession"),
           let id = UUID(uuidString: raw),
           loaded.contains(where: { $0.id == id }) {
            activeID = id
        } else {
            activeID = loaded[0].id
        }
    }

    var active: AgentSession {
        sessions.first(where: { $0.id == activeID }) ?? sessions[0]
    }

    /// 首页只展示有内容的会话，避免一堆「新对话」。
    var visibleSessions: [AgentSession] {
        sessions
            .filter { !$0.messages.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func select(_ id: UUID) {
        guard sessions.contains(where: { $0.id == id }) else { return }
        activeID = id
    }

    @discardableResult
    func newSession() -> UUID {
        let session = AgentSession()
        sessions.insert(session, at: 0)
        activeID = session.id
        trim()
        save()
        return session.id
    }

    func updateActive(messages: [AgentChatMessage], titleHint: String?) {
        guard let index = sessions.firstIndex(where: { $0.id == activeID }) else { return }
        sessions[index].messages = messages
        sessions[index].updatedAt = Date()
        if sessions[index].titleIsAuto, let titleHint, !titleHint.isEmpty {
            sessions[index].title = titleHint
        }
        if sessions[index].messages.isEmpty {
            sessions[index].updatedAt = Date()
        }
        trim()
        save()
    }

    func rename(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].title = trimmed
        sessions[index].titleIsAuto = false
        save()
    }

    func delete(id: UUID) {
        sessions.removeAll { $0.id == id }
        if sessions.isEmpty {
            let session = AgentSession()
            sessions = [session]
            activeID = session.id
        } else if activeID == id {
            activeID = sessions[0].id
        }
        save()
    }

    func clearAll() {
        let session = AgentSession()
        sessions = [session]
        activeID = session.id
        save()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        try? data.write(to: fileURL, options: .atomic)
        UserDefaults.standard.set(activeID.uuidString, forKey: "lan.browser.agent.activeSession")
    }

    private func trim() {
        guard sessions.count > maxSessions else { return }
        sessions.sort { $0.updatedAt > $1.updatedAt }
        let keep = Array(sessions.prefix(maxSessions))
        sessions = keep
        if !keep.contains(where: { $0.id == activeID }), let first = keep.first {
            activeID = first.id
        }
    }
}
