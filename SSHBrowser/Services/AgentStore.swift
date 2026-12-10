import Foundation
import Network
import SwiftUI

struct AgentPageContext: Equatable {
    var title: String
    var url: URL?
    var text: String

    var summaryForPrompt: String {
        var parts: [String] = []
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            parts.append("标题：\(trimmedTitle)")
        }
        if let url {
            parts.append("网址：\(url.absoluteString)")
        }
        let body = Self.truncate(text, limit: 12000)
        if body.isEmpty {
            parts.append("正文：当前是新标签页或没有可读正文。")
        } else {
            parts.append("正文：\n\(body)")
        }
        return parts.joined(separator: "\n")
    }

    static func truncate(_ raw: String, limit: Int) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\r", with: "\n")
        let collapsed = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        guard collapsed.count > limit else { return collapsed }
        let idx = collapsed.index(collapsed.startIndex, offsetBy: limit)
        return String(collapsed[..<idx]) + "\n…（正文已截断）"
    }
}

struct AgentChatMessage: Identifiable, Equatable {
    enum Role: String, Equatable {
        case user
        case assistant
        case systemNote
    }

    let id: UUID
    var role: Role
    var text: String

    init(id: UUID = UUID(), role: Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

enum AgentAction: Equatable {
    case openURL(URL)
    case search(String)
    case newTab
}

@MainActor
final class AgentStore: ObservableObject {
    @Published var baseURL: String {
        didSet { defaults.set(baseURL, forKey: Keys.baseURL) }
    }
    @Published var modelName: String {
        didSet { defaults.set(modelName, forKey: Keys.modelName) }
    }
    @Published private(set) var hasAPIKey = false
    @Published var messages: [AgentChatMessage] = []
    @Published var isBusy = false
    @Published var lastError: String?

    private let defaults = UserDefaults.standard
    private let keychainAccount = "agent.openai.apiKey"

    private enum Keys {
        static let baseURL = "lan.browser.agent.baseURL"
        static let modelName = "lan.browser.agent.modelName"
    }

    init() {
        baseURL = defaults.string(forKey: Keys.baseURL) ?? ""
        modelName = defaults.string(forKey: Keys.modelName) ?? ""
        hasAPIKey = !(KeychainStore.load(account: keychainAccount) ?? "").isEmpty
    }

    var isConfigured: Bool {
        let endpoint = normalizedEndpoint
        return endpoint != nil && !modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasAPIKey
    }

    var statusLine: String {
        if isConfigured {
            let model = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
            return model.isEmpty ? "已配置" : model
        }
        return "未配置"
    }

    private var normalizedEndpoint: URL? {
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if raw.hasSuffix("/") { raw.removeLast() }
        if raw.lowercased().hasSuffix("/chat/completions") {
            return URL(string: raw)
        }
        if raw.lowercased().hasSuffix("/v1") {
            return URL(string: raw + "/chat/completions")
        }
        return URL(string: raw + "/chat/completions")
    }

    func apiKey() -> String? {
        KeychainStore.load(account: keychainAccount)
    }

    func setAPIKey(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            KeychainStore.delete(account: keychainAccount)
            hasAPIKey = false
        } else {
            try KeychainStore.save(trimmed, account: keychainAccount)
            hasAPIKey = true
        }
    }

    func clearConversation() {
        messages = []
        lastError = nil
    }

    func send(
        userText: String,
        page: AgentPageContext,
        proxySpec: BrowserProxySpec?,
        proxyExpected: Bool,
        perform: @escaping (AgentAction) async -> String
    ) async {
        let prompt = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        guard !isBusy else { return }

        guard isConfigured, let endpoint = normalizedEndpoint, let key = apiKey(), !key.isEmpty else {
            messages.append(AgentChatMessage(role: .systemNote, text: "还没有配置智能体接口。请到设置 → 智能体里填写地址、密钥和模型名。"))
            return
        }

        if proxyExpected && proxySpec == nil {
            messages.append(AgentChatMessage(role: .systemNote, text: "代理还没有就绪。选了代理时，智能体请求不会偷偷直连。"))
            return
        }

        messages.append(AgentChatMessage(role: .user, text: prompt))
        isBusy = true
        lastError = nil
        defer { isBusy = false }

        var apiMessages: [[String: Any]] = [
            [
                "role": "system",
                "content": """
                你是「澜浏览器」里的智能体助手。你可以阅读用户当前网页，回答问题或总结；也可以调用工具打开网址、用当前搜索引擎搜索、新建标签页。
                用简洁中文回答。需要操作浏览器时请调用工具，不要假装已经打开了页面。
                当前页面信息：
                \(page.summaryForPrompt)
                """
            ]
        ]

        for item in messages where item.role != .systemNote {
            switch item.role {
            case .user:
                apiMessages.append(["role": "user", "content": item.text])
            case .assistant:
                apiMessages.append(["role": "assistant", "content": item.text])
            case .systemNote:
                break
            }
        }

        let tools: [[String: Any]] = [
            [
                "type": "function",
                "function": [
                    "name": "open_url",
                    "description": "在当前浏览器打开一个网址",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "url": ["type": "string", "description": "完整 http/https 网址"]
                        ],
                        "required": ["url"]
                    ] as [String: Any]
                ] as [String: Any]
            ],
            [
                "type": "function",
                "function": [
                    "name": "search",
                    "description": "用浏览器当前选中的搜索引擎搜索关键词",
                    "parameters": [
                        "type": "object",
                        "properties": [
                            "query": ["type": "string", "description": "搜索关键词"]
                        ],
                        "required": ["query"]
                    ] as [String: Any]
                ] as [String: Any]
            ],
            [
                "type": "function",
                "function": [
                    "name": "new_tab",
                    "description": "新建一个标签页",
                    "parameters": [
                        "type": "object",
                        "properties": [:] as [String: Any]
                    ] as [String: Any]
                ] as [String: Any]
            ]
        ]

        var collectedAssistant = ""
        var actionNotes: [String] = []

        for _ in 0..<4 {
            do {
                let modelID = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
                let response: ChatResponse
                do {
                    response = try await chatCompletions(
                        endpoint: endpoint,
                        apiKey: key,
                        model: modelID,
                        messages: apiMessages,
                        tools: tools,
                        proxySpec: proxySpec
                    )
                } catch {
                    let msg = error.localizedDescription.lowercased()
                    let maybeToolsRejected = msg.contains("400") || msg.contains("tool") || msg.contains("function")
                    guard maybeToolsRejected else { throw error }
                    // Some compatible gateways reject tools; fall back to plain chat once.
                    response = try await chatCompletions(
                        endpoint: endpoint,
                        apiKey: key,
                        model: modelID,
                        messages: apiMessages,
                        tools: nil,
                        proxySpec: proxySpec
                    )
                }

                if let toolCalls = response.toolCalls, !toolCalls.isEmpty {
                    var assistantToolMessage: [String: Any] = [
                        "role": "assistant",
                        "content": response.content ?? NSNull()
                    ]
                    if let content = response.content, !content.isEmpty {
                        collectedAssistant += content
                    }
                    let toolPayload: [[String: Any]] = toolCalls.map { call in
                        [
                            "id": call.id,
                            "type": "function",
                            "function": [
                                "name": call.name,
                                "arguments": call.argumentsJSON
                            ] as [String: Any]
                        ]
                    }
                    assistantToolMessage["tool_calls"] = toolPayload
                    apiMessages.append(assistantToolMessage)

                    for call in toolCalls {
                        let (action, note) = Self.parseToolCall(call)
                        let resultText: String
                        if let action {
                            resultText = await perform(action)
                            actionNotes.append(note)
                        } else {
                            resultText = note
                        }
                        apiMessages.append([
                            "role": "tool",
                            "tool_call_id": call.id,
                            "content": resultText
                        ])
                    }
                    continue
                }

                let reply = (response.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                var finalText = reply
                if finalText.isEmpty, !actionNotes.isEmpty {
                    finalText = actionNotes.joined(separator: "\n")
                } else if !actionNotes.isEmpty {
                    finalText = finalText + "\n\n" + actionNotes.joined(separator: "\n")
                }
                if finalText.isEmpty {
                    finalText = "我这边没有生成有效回复。可以换个说法再试一次。"
                }
                messages.append(AgentChatMessage(role: .assistant, text: finalText))
                return
            } catch {
                let message = error.localizedDescription
                lastError = message
                messages.append(AgentChatMessage(role: .systemNote, text: "请求失败：\(message)"))
                return
            }
        }

        if !actionNotes.isEmpty {
            messages.append(AgentChatMessage(role: .assistant, text: actionNotes.joined(separator: "\n")))
        } else if !collectedAssistant.isEmpty {
            messages.append(AgentChatMessage(role: .assistant, text: collectedAssistant))
        } else {
            messages.append(AgentChatMessage(role: .systemNote, text: "工具调用次数过多，已停止。"))
        }
    }

    private struct ToolCall {
        var id: String
        var name: String
        var argumentsJSON: String
    }

    private struct ChatResponse {
        var content: String?
        var toolCalls: [ToolCall]?
    }


    private func makeSession(proxySpec: BrowserProxySpec?) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 90
        config.httpMaximumConnectionsPerHost = 2
        config.proxyConfigurations = ProxyURLSession.proxyConfigurations(from: proxySpec)
        return URLSession(configuration: config)
    }

    private func chatCompletions(
        endpoint: URL,
        apiKey: String,
        model: String,
        messages: [[String: Any]],
        tools: [[String: Any]]?,
        proxySpec: BrowserProxySpec?
    ) async throws -> ChatResponse {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60

        var body: [String: Any] = [
            "model": model,
            "messages": messages
        ]
        if let tools, !tools.isEmpty {
            body["tools"] = tools
            body["tool_choice"] = "auto"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let session = makeSession(proxySpec: proxySpec)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AgentError("没有收到有效的 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let snippet = String(data: data, encoding: .utf8)?.prefix(280) ?? ""
            throw AgentError("接口返回 \(http.statusCode)\(snippet.isEmpty ? "" : "：\(snippet)")")
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AgentError("接口返回格式无法识别")
        }

        let content = message["content"] as? String
        var toolCalls: [ToolCall] = []
        if let rawTools = message["tool_calls"] as? [[String: Any]] {
            for item in rawTools {
                let id = (item["id"] as? String) ?? UUID().uuidString
                let function = item["function"] as? [String: Any]
                let name = (function?["name"] as? String) ?? ""
                let args: String
                if let s = function?["arguments"] as? String {
                    args = s
                } else if let obj = function?["arguments"],
                          let data = try? JSONSerialization.data(withJSONObject: obj),
                          let s = String(data: data, encoding: .utf8) {
                    args = s
                } else {
                    args = "{}"
                }
                guard !name.isEmpty else { continue }
                toolCalls.append(ToolCall(id: id, name: name, argumentsJSON: args))
            }
        }
        return ChatResponse(content: content, toolCalls: toolCalls.isEmpty ? nil : toolCalls)
    }

    private static func parseToolCall(_ call: ToolCall) -> (AgentAction?, String) {
        let args = decodeJSONObject(call.argumentsJSON) ?? [:]
        switch call.name {
        case "open_url":
            let raw = ((args["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"), url.host != nil else {
                return (nil, "打开网址失败：不是有效的 http/https 链接。")
            }
            return (.openURL(url), "已打开 \(url.absoluteString)")
        case "search":
            let query = ((args["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                return (nil, "搜索失败：关键词是空的。")
            }
            return (.search(query), "已搜索「\(query)」")
        case "new_tab":
            return (.newTab, "已新建标签页")
        default:
            return (nil, "未知工具：\(call.name)")
        }
    }

    private static func decodeJSONObject(_ raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }
}

struct AgentError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
