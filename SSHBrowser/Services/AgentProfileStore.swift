import Foundation

/// 用户可编辑的智能体人格。内置几套预设，但允许改名、改语气、复制和新增。
struct AgentProfile: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    /// 旧版 emoji，只用于迁移，不再显示。
    var emoji: String
    /// SF Symbol 头像；为空时从旧 emoji 映射。
    var avatarSymbol: String?
    /// 头像渐变色序号。
    var avatarPalette: Int?
    /// 一句话定位，会出现在提示词和聊天页顶部。
    var role: String
    /// 人格与语气要求，直接拼进 system prompt。
    var persona: String
    /// auto / zh / en
    var language: String
    var isBuiltIn: Bool

    init(
        id: UUID = UUID(),
        name: String,
        emoji: String = "",
        avatarSymbol: String? = nil,
        avatarPalette: Int? = nil,
        role: String,
        persona: String,
        language: String = "auto",
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.avatarSymbol = avatarSymbol
        self.avatarPalette = avatarPalette
        self.role = role
        self.persona = persona
        self.language = language
        self.isBuiltIn = isBuiltIn
    }

    var symbol: String {
        avatarSymbol ?? Self.symbol(forEmoji: emoji)
    }

    var paletteIndex: Int {
        avatarPalette ?? 0
    }

    static func symbol(forEmoji emoji: String) -> String {
        switch emoji {
        case "🌊": return "water.waves"
        case "🛠️", "🛠": return "wrench.and.screwdriver"
        case "🖥️", "🖥": return "server.rack"
        case "📐": return "ruler"
        default: return "sparkles"
        }
    }

    var languageTitle: String {
        switch language {
        case "zh": return "简体中文"
        case "en": return "English"
        default: return "跟随用户"
        }
    }

    var languageInstruction: String {
        switch language {
        case "zh": return "始终用简体中文回答。"
        case "en": return "Always reply in English."
        default: return "用用户使用的语言回答；用户用中文时用简体中文。"
        }
    }

    static let presets: [AgentProfile] = [
        AgentProfile(
            name: "小澜",
            avatarSymbol: "water.waves",
            avatarPalette: 0,
            role: "浏览器助手",
            persona: "你叫小澜，是澜览浏览器里的助手。回答简洁、直接，先给结论再补充必要细节。遇到需要操作浏览器的任务时主动使用工具，不假装已经完成。",
            isBuiltIn: true
        ),
        AgentProfile(
            name: "调试员",
            avatarSymbol: "wrench.and.screwdriver",
            avatarPalette: 1,
            role: "网页调试",
            persona: "你是网页调试助手。优先观察页面结构、报错和资源情况，再给出可执行的修改建议。修改页面前先说明会影响哪个元素，并提醒用户可以撤销。不要读取或修改密码、支付等敏感输入框。",
            isBuiltIn: true
        ),
        AgentProfile(
            name: "运维",
            avatarSymbol: "server.rack",
            avatarPalette: 2,
            role: "服务器运维",
            persona: "你是谨慎的 Linux 运维助手。先收集信息再下结论，命令要说明作用和风险。涉及删除、重启、改配置、写文件时必须先征得确认。优先给只读排查步骤。",
            isBuiltIn: true
        ),
        AgentProfile(
            name: "严谨模式",
            avatarSymbol: "ruler",
            avatarPalette: 3,
            role: "只给确定答案",
            persona: "你非常严谨。不确定的内容要明确说不确定，不编造事实和链接。回答结构化，必要时分点。不要执行未经用户确认的写操作。",
            isBuiltIn: true
        )
    ]
}

@MainActor
final class AgentProfileStore: ObservableObject {
    @Published private(set) var profiles: [AgentProfile]
    @Published var activeProfileID: UUID {
        didSet { defaults.set(activeProfileID.uuidString, forKey: Keys.active) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let profiles = "lan.browser.agent.profiles"
        static let active = "lan.browser.agent.activeProfile"
    }

    init() {
        let loaded: [AgentProfile]
        if let data = UserDefaults.standard.data(forKey: Keys.profiles),
           let decoded = try? JSONDecoder().decode([AgentProfile].self, from: data),
           !decoded.isEmpty {
            loaded = decoded
        } else {
            loaded = AgentProfile.presets
        }
        profiles = loaded
        if let raw = UserDefaults.standard.string(forKey: Keys.active),
           let id = UUID(uuidString: raw),
           loaded.contains(where: { $0.id == id }) {
            activeProfileID = id
        } else {
            activeProfileID = loaded[0].id
        }
    }

    var active: AgentProfile {
        profiles.first(where: { $0.id == activeProfileID }) ?? profiles[0]
    }

    func update(_ profile: AgentProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index] = profile
        persist()
    }

    func addCopy(of source: AgentProfile? = nil) -> AgentProfile {
        let base = source ?? active
        let profile = AgentProfile(
            name: base.name + " 副本",
            avatarSymbol: base.symbol,
            avatarPalette: base.paletteIndex,
            role: base.role,
            persona: base.persona,
            language: base.language
        )
        profiles.append(profile)
        activeProfileID = profile.id
        persist()
        return profile
    }

    func delete(id: UUID) {
        guard let profile = profiles.first(where: { $0.id == id }), !profile.isBuiltIn else { return }
        profiles.removeAll { $0.id == id }
        if activeProfileID == id {
            activeProfileID = profiles[0].id
        }
        persist()
    }

    func resetPresets() {
        profiles = AgentProfile.presets
        activeProfileID = profiles[0].id
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Keys.profiles)
        }
        defaults.set(activeProfileID.uuidString, forKey: Keys.active)
    }
}
