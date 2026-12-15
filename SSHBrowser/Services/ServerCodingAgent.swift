import Combine
import Foundation

enum ServerAgentRole: String, Codable {
    case user
    case assistant
    case step
    case note
}

struct ServerAgentMessage: Identifiable, Equatable {
    let id = UUID()
    var role: ServerAgentRole
    var text: String
}

struct ServerAgentConfirmation: Identifiable {
    let id = UUID()
    var title: String
    var detail: String
}

/// 服务器编程智能体。
/// - 通过已经连上的 SSH，在用户指定的项目目录里工作；
/// - 服务器上装了 codex / claude 等命令行编程工具时优先调用；
/// - 否则用澜览里已配置的智能体模型，通过工具读写项目文件、执行命令。
@MainActor
final class ServerCodingAgent: ObservableObject {
    @Published var projectDirectory: String {
        didSet { UserDefaults.standard.set(projectDirectory, forKey: "lan.browser.serverAgent.project") }
    }
    @Published private(set) var messages: [ServerAgentMessage] = []
    @Published private(set) var isBusy = false
    @Published private(set) var statusLine = ""
    @Published var pendingConfirmation: ServerAgentConfirmation?
    @Published private(set) var detectedTools: [String] = []
    @Published private(set) var changedFiles: [String] = []

    private weak var routes: RouteCenter?
    private weak var agent: AgentStore?
    private var confirmContinuation: CheckedContinuation<Bool, Never>?
    private var currentJob: String?
    private var stopRequested = false
    private var runTask: Task<Void, Never>?

    init() {
        projectDirectory = UserDefaults.standard.string(forKey: "lan.browser.serverAgent.project") ?? ""
    }

    func bind(routes: RouteCenter, agent: AgentStore) {
        self.routes = routes
        self.agent = agent
    }

    func clear() {
        guard !isBusy else { return }
        messages = []
        changedFiles = []
        statusLine = ""
    }

    // MARK: - 确认

    func resolveConfirmation(_ approved: Bool) {
        pendingConfirmation = nil
        let continuation = confirmContinuation
        confirmContinuation = nil
        continuation?.resume(returning: approved)
    }

    private func confirm(title: String, detail: String) async -> Bool {
        if stopRequested { return false }
        return await withCheckedContinuation { continuation in
            confirmContinuation = continuation
            pendingConfirmation = ServerAgentConfirmation(title: title, detail: detail)
        }
    }

    // MARK: - 运行

    func send(_ raw: String, proxySpec: BrowserProxySpec?, proxyExpected: Bool) {
        let prompt = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isBusy else { return }
        messages.append(ServerAgentMessage(role: .user, text: prompt))
        isBusy = true
        stopRequested = false
        runTask = Task { [weak self] in
            await self?.run(prompt: prompt, proxySpec: proxySpec, proxyExpected: proxyExpected)
            self?.isBusy = false
            self?.statusLine = ""
            self?.runTask = nil
        }
    }

    func stop() {
        guard isBusy else { return }
        stopRequested = true
        statusLine = "正在停止…"
        if confirmContinuation != nil {
            resolveConfirmation(false)
        }
        if let job = currentJob, let routes {
            Task {
                _ = try? await routes.runServerCommand(Self.killScript(job: job), timeout: 15)
            }
        }
        runTask?.cancel()
    }

    private func note(_ text: String) {
        messages.append(ServerAgentMessage(role: .note, text: text))
    }

    private func step(_ text: String) {
        messages.append(ServerAgentMessage(role: .step, text: text))
    }

    private func run(prompt: String, proxySpec: BrowserProxySpec?, proxyExpected: Bool) async {
        guard let routes else { return }
        guard routes.socksPort != nil else {
            note("服务器没有连接。先到「服务器」里连上 SSH，再使用服务器智能体。这次没有执行任何操作。")
            return
        }
        let project = projectDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard project.hasPrefix("/") else {
            note("请先填写项目目录的绝对路径，例如 /home/ubuntu/my-project。服务器智能体只在你指定的目录里工作。")
            return
        }
        let qProject = ServerShell.quote(project)
        do {
            let check = try await routes.runServerCommand("if [ -d \(qProject) ]; then cd \(qProject) && pwd -P; else echo LAN_NO_DIR; fi")
            let (out, _) = ServerShell.splitExit(check)
            let real = out.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !real.contains("LAN_NO_DIR"), real.hasPrefix("/") else {
                note("项目目录不存在或不能进入：\(project)")
                return
            }
            statusLine = "正在检查服务器上的编程工具…"
            let tool = try await detectTool(routes: routes)
            if stopRequested { note("已停止。"); return }
            if let tool {
                statusLine = "正在调用服务器上的 \(tool)…"
                try await runRemoteCLI(tool: tool, project: real, prompt: prompt, routes: routes)
            } else {
                statusLine = "服务器上没有编程命令行工具，使用澜览配置的模型…"
                try await runModelLoop(project: real, prompt: prompt, proxySpec: proxySpec, proxyExpected: proxyExpected, routes: routes)
            }
        } catch {
            if stopRequested || Task.isCancelled {
                note("已停止。")
            } else {
                note("执行失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - 检测命令行工具

    private static let knownTools = ["codex", "claude", "gemini", "opencode", "aider", "qwen", "cursor-agent"]

    private func detectTool(routes: RouteCenter) async throws -> String? {
        let list = Self.knownTools.joined(separator: " ")
        let script = """
        export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:$HOME/.cargo/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"
        for t in \(list); do
          if command -v "$t" >/dev/null 2>&1; then echo "LAN_TOOL:$t"; fi
        done
        """
        let raw = try await routes.runServerCommand("bash -lc \(ServerShell.quote(script)) || sh -c \(ServerShell.quote(script))", timeout: 20)
        let found = ServerShell.splitExit(raw).output
            .components(separatedBy: "\n")
            .compactMap { line -> String? in
                guard line.hasPrefix("LAN_TOOL:") else { return nil }
                return String(line.dropFirst("LAN_TOOL:".count)).trimmingCharacters(in: .whitespaces)
            }
        detectedTools = found
        return Self.knownTools.first { found.contains($0) }
    }

    // MARK: - 后台任务

    private static func jobDir(_ job: String) -> String { "\"$HOME/.lanlan-agent/\(job)\"" }

    private static func killScript(job: String) -> String {
        let dir = jobDir(job)
        return """
        d=\(dir)
        if [ -f "$d/pid" ]; then
          p=$(cat "$d/pid")
          pkill -TERM -P "$p" 2>/dev/null || true
          kill -TERM "$p" 2>/dev/null || true
          sleep 1
          pkill -KILL -P "$p" 2>/dev/null || true
          kill -KILL "$p" 2>/dev/null || true
        fi
        """
    }

    /// 启动后台任务，轮询日志，直到结束或用户停止。
    private func launchAndWait(script: String, routes: RouteCenter, onOutput: (String) -> Void) async throws -> (log: String, stopped: Bool) {
        let job = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        currentJob = job
        defer { currentJob = nil }
        let dir = Self.jobDir(job)
        let start = """
        d=\(dir)
        mkdir -p "$d" && chmod 700 "$HOME/.lanlan-agent" "$d"
        cat > "$d/run.sh" <<'LAN_EOF'
        \(script)
        LAN_EOF
        nohup sh "$d/run.sh" > "$d/log" 2>&1 < /dev/null &
        echo $! > "$d/pid"
        echo LAN_STARTED
        """
        let started = try await routes.runServerCommand(start, timeout: 20)
        guard started.contains("LAN_STARTED") else {
            throw SSHTunnelError.message("没能在服务器上启动任务：\(started)")
        }
        var lastLog = ""
        var pollFailures = 0
        while true {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if stopRequested || Task.isCancelled {
                _ = try? await routes.runServerCommand(Self.killScript(job: job), timeout: 15)
                let log = (try? await readLog(job: job, routes: routes)) ?? lastLog
                _ = try? await routes.runServerCommand("rm -rf \(dir)", timeout: 15)
                return (log, true)
            }
            guard routes.socksPort != nil else {
                throw SSHTunnelError.message("SSH 连接断开了，无法继续读取服务器上的执行结果。")
            }
            let poll = """
            d=\(dir)
            p=$(cat "$d/pid" 2>/dev/null)
            if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then echo LAN_RUNNING; else echo LAN_DONE; fi
            echo LAN_LOG_BEGIN
            tail -c 200000 "$d/log" 2>/dev/null
            """
            let raw: String
            do {
                raw = try await routes.runServerCommand(poll, timeout: 30, maxBytes: 512 * 1024)
                pollFailures = 0
            } catch {
                pollFailures += 1
                if pollFailures > 20 {
                    throw SSHTunnelError.message("多次读取服务器上的执行结果失败。")
                }
                continue
            }
            let text = ServerShell.splitExit(raw).output
            guard let marker = text.range(of: "LAN_LOG_BEGIN") else { continue }
            var log = String(text[marker.upperBound...])
            if log.hasPrefix("\n") { log.removeFirst() }
            if log != lastLog {
                lastLog = log
                onOutput(log)
            }
            let head = String(text[..<marker.lowerBound])
            if head.contains("LAN_DONE") {
                _ = try? await routes.runServerCommand("rm -rf \(dir)", timeout: 15)
                return (log, false)
            }
        }
    }

    private func readLog(job: String, routes: RouteCenter) async throws -> String {
        let raw = try await routes.runServerCommand("tail -c 200000 \(Self.jobDir(job))/log 2>/dev/null", timeout: 20, maxBytes: 512 * 1024)
        return ServerShell.splitExit(raw).output
    }

    // MARK: - 项目改动记录

    private func snapshot(project: String, routes: RouteCenter) async -> String {
        let q = ServerShell.quote(project)
        let cmd = "cd \(q) && find . -path ./node_modules -prune -o -path ./.git -prune -o -type f -printf '%T@ %s %p\\n' 2>/dev/null | sort -k3 | head -c 400000"
        let raw = (try? await routes.runServerCommand(cmd, timeout: 60, maxBytes: 1024 * 1024)) ?? ""
        return ServerShell.splitExit(raw).output
    }

    private func diffSnapshots(_ before: String, _ after: String) -> [String] {
        func map(_ s: String) -> [String: String] {
            var result: [String: String] = [:]
            for line in s.components(separatedBy: "\n") {
                let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
                guard parts.count == 3 else { continue }
                result[parts[2]] = parts[0] + " " + parts[1]
            }
            return result
        }
        let a = map(before)
        let b = map(after)
        var changes: [String] = []
        for (path, sig) in b {
            if let old = a[path] {
                if old != sig { changes.append("修改 \(path)") }
            } else {
                changes.append("新增 \(path)")
            }
        }
        for path in a.keys where b[path] == nil {
            changes.append("删除 \(path)")
        }
        return changes.sorted()
    }

    private func reportChanges(_ changes: [String]) {
        changedFiles = changes
        if changes.isEmpty {
            step("项目目录里没有检测到文件改动。")
        } else {
            step("改动的文件：\n" + changes.prefix(200).joined(separator: "\n"))
        }
    }

    // MARK: - 调用服务器上的命令行编程工具

    private func runRemoteCLI(tool: String, project: String, prompt: String, routes: RouteCenter) async throws {
        if let reason = Self.destructiveIntent(prompt) {
            let ok = await confirm(title: "确认让 \(tool) 执行？", detail: "你的要求可能涉及\(reason)。\(tool) 会在 \(project) 里自行修改文件，执行过程中无法逐条拦截。")
            guard ok else {
                note("已取消，\(tool) 没有运行。")
                return
            }
        }
        let encoded = Data(prompt.utf8).base64EncodedString()
        let qProject = ServerShell.quote(project)
        let invocation: String
        switch tool {
        case "codex":
            invocation = #"codex exec --skip-git-repo-check --sandbox workspace-write -C \#(qProject) - < "$d/prompt.txt""#
        case "claude":
            invocation = #"claude -p --permission-mode acceptEdits < "$d/prompt.txt""#
        case "gemini":
            invocation = #"gemini --yolo -p "$(cat "$d/prompt.txt")""#
        case "aider":
            invocation = #"aider --yes --no-auto-commits --message "$(cat "$d/prompt.txt")""#
        case "opencode":
            invocation = #"opencode run "$(cat "$d/prompt.txt")""#
        default:
            invocation = #"\#(tool) -p "$(cat "$d/prompt.txt")""#
        }
        let script = """
        d=$(dirname "$0")
        d=$(cd "$d" && pwd)
        export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:$HOME/.cargo/bin:/usr/local/bin:/opt/homebrew/bin:$PATH"
        printf '%s' '\(encoded)' | (base64 -d 2>/dev/null || base64 -D) > "$d/prompt.txt"
        cd \(qProject) || { echo "LAN_NO_DIR"; exit 1; }
        echo "[澜览] 在 \(project) 调用 \(tool)"
        \(invocation)
        echo "[澜览] \(tool) 结束，退出码 $?"
        """
        step("使用服务器上已安装的 \(tool)，项目目录 \(project)。")
        let before = await snapshot(project: project, routes: routes)
        let index = messages.count
        messages.append(ServerAgentMessage(role: .assistant, text: ""))
        let result = try await launchAndWait(script: script, routes: routes) { [weak self] log in
            guard let self, self.messages.indices.contains(index) else { return }
            self.messages[index].text = Self.clip(log)
        }
        if messages.indices.contains(index) {
            let text = Self.clip(result.log)
            messages[index].text = text.isEmpty ? "（\(tool) 没有输出）" : text
        }
        let after = await snapshot(project: project, routes: routes)
        reportChanges(diffSnapshots(before, after))
        if result.stopped {
            note("已停止 \(tool)。")
        }
    }

    private static func destructiveIntent(_ prompt: String) -> String? {
        let lower = prompt.lowercased()
        let pairs: [(String, String)] = [
            ("删除", "删除文件"), ("删掉", "删除文件"), ("清空", "删除或清空"),
            ("delete", "删除文件"), ("remove", "删除文件"),
            ("覆盖", "覆盖文件"), ("重写", "覆盖文件"), ("overwrite", "覆盖文件"),
            ("重启", "重启服务"), ("restart", "重启服务"),
        ]
        return pairs.first { lower.contains($0.0) }?.1
    }

    private static func clip(_ text: String, limit: Int = 20_000) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= limit { return trimmed }
        return "…（前面已省略）\n" + String(trimmed.suffix(limit))
    }


    // MARK: - 给扩展使用的内部入口
    var boundAgent: AgentStore? { agent }
    var wantsStop: Bool { stopRequested || Task.isCancelled }
    func appendNote(_ text: String) { note(text) }
    func appendStep(_ text: String) { step(text) }
    func appendAssistant(_ text: String) { messages.append(ServerAgentMessage(role: .assistant, text: text)) }
    func askConfirm(title: String, detail: String) async -> Bool { await confirm(title: title, detail: detail) }
    func snapshotFiles(project: String, routes: RouteCenter) async -> String { await snapshot(project: project, routes: routes) }
    func diffFiles(_ a: String, _ b: String) -> [String] { diffSnapshots(a, b) }
    func publishChanges(_ changes: [String]) { reportChanges(changes) }
}

extension ServerCodingAgent {
    struct ModelReply {
        var content: String
        var toolCalls: [(id: String, name: String, arguments: String)]
    }

    func runModelLoop(
        project: String,
        prompt: String,
        proxySpec: BrowserProxySpec?,
        proxyExpected: Bool,
        routes: RouteCenter
    ) async throws {
        guard let agent = boundAgent else { return }
        let useSystem = agent.modelSource == .system
        var endpoint: URL?
        var key = ""
        if useSystem {
            guard LocalModelService.availability.isAvailable else {
                appendNote("本地系统模型不可用：\(LocalModelService.availability.detail)。服务器上也没有检测到编程命令行工具。")
                return
            }
        } else {
            guard let remote = Self.endpoint(from: agent.baseURL),
                  let remoteKey = agent.apiKey(), !remoteKey.isEmpty,
                  !agent.modelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                appendNote("还没有配置智能体接口，服务器上也没有检测到编程命令行工具。请到智能体 → 接口与模型里填写。")
                return
            }
            // 遵守现有线路规则：该走服务器却没就绪时，不偷偷直连。
            if proxyExpected {
                let ready = routes.isReady(for: remote.host)
                if !ready || proxySpec == nil {
                    appendNote("当前线路要求经过服务器，但线路还没有就绪。模型请求没有发出，也不会改成直连。")
                    return
                }
            }
            endpoint = remote
            key = remoteKey
        }

        appendStep("服务器上没有检测到 codex、claude 等编程工具，改用澜览配置的模型（\(agent.statusLine)）。项目目录 \(project)。")

        let jsonHint = #"每次只输出一个 JSON 对象，不要输出其他文字：调用工具时输出 {"tool":"工具名","arguments":{...}}，完成时输出 {"tool":"done","arguments":{"summary":"总结"}}。"#
        let system = """
        你是澜览里的服务器编程智能体。你通过 SSH 在服务器的项目目录 \(project) 里工作，只能访问这个目录及其子目录。
        \(useSystem ? jsonHint : "需要查看或修改项目时调用工具。")
        工具：
        - list_dir {"path": "相对目录，空表示项目根目录"}
        - read_file {"path": "相对路径"}
        - write_file {"path": "相对路径", "content": "完整的新内容"}
        - delete_file {"path": "相对路径"}
        - run_command {"command": "在项目目录执行的 shell 命令"}
        写入、删除文件和有风险的命令会先请用户确认；用户拒绝时不要重试同一操作。
        完成后用中文简要说明做了什么、改了哪些文件。
        """

        var history: [[String: Any]] = [
            ["role": "system", "content": system],
            ["role": "user", "content": prompt],
        ]
        var transcript = ""
        var touched: [String] = []
        let before = await snapshotFiles(project: project, routes: routes)

        for _ in 0..<24 {
            if wantsStop {
                appendNote("已停止。")
                await finishTouched(before: before, project: project, routes: routes, touched: touched)
                return
            }
            guard routes.socksPort != nil else {
                appendNote("SSH 连接断开了，已停止。")
                await finishTouched(before: before, project: project, routes: routes, touched: touched)
                return
            }
            let reply: ModelReply
            if useSystem {
                let text = try await localReply(system: system, user: prompt, transcript: transcript)
                reply = Self.parseJSONAction(text)
            } else if let endpoint {
                reply = try await remoteReply(endpoint: endpoint, key: key, model: agent.modelName, messages: history, proxySpec: proxySpec)
            } else {
                return
            }

            if reply.toolCalls.isEmpty {
                let text = reply.content.trimmingCharacters(in: .whitespacesAndNewlines)
                appendAssistant(text.isEmpty ? "模型没有返回内容。" : text)
                await finishTouched(before: before, project: project, routes: routes, touched: touched)
                return
            }

            if !useSystem {
                var assistant: [String: Any] = ["role": "assistant", "content": reply.content.isEmpty ? NSNull() : reply.content]
                assistant["tool_calls"] = reply.toolCalls.map {
                    ["id": $0.id, "type": "function", "function": ["name": $0.name, "arguments": $0.arguments]]
                }
                history.append(assistant)
            }
            if !reply.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !reply.toolCalls.isEmpty {
                appendAssistant(reply.content)
            }

            for call in reply.toolCalls {
                if call.name == "done" {
                    let args = Self.json(call.arguments)
                    let summary = (args["summary"] as? String) ?? ""
                    appendAssistant(summary.isEmpty ? "已完成。" : summary)
                    await finishTouched(before: before, project: project, routes: routes, touched: touched)
                    return
                }
                let result = await executeTool(name: call.name, arguments: call.arguments, project: project, routes: routes, touched: &touched)
                if wantsStop {
                    appendNote("已停止。")
                    await finishTouched(before: before, project: project, routes: routes, touched: touched)
                    return
                }
                if useSystem {
                    transcript += "\n工具 \(call.name) 参数 \(call.arguments) 的结果：\n\(Self.clipText(result, limit: 6000))\n"
                } else {
                    history.append(["role": "tool", "tool_call_id": call.id, "content": Self.clipText(result, limit: 12000)])
                }
            }
        }
        appendNote("步骤太多，已停止。可以拆成更小的要求再试。")
        await finishTouched(before: before, project: project, routes: routes, touched: touched)
    }

    private func finishTouched(before: String, project: String, routes: RouteCenter, touched: [String]) async {
        let after = await snapshotFiles(project: project, routes: routes)
        var changes = diffFiles(before, after)
        for item in touched where !changes.contains(item) {
            // 快照不支持的系统上，至少列出智能体自己写入或删除的文件。
            if changes.isEmpty { changes.append(item) }
        }
        publishChanges(changes)
    }

    private func localReply(system: String, user: String, transcript: String) async throws -> String {
        var output = ""
        try await LocalModelService.stream(
            instructions: system,
            prompt: user + "\n\n已执行的步骤：" + (transcript.isEmpty ? "（无）" : transcript)
        ) { delta in
            output = delta
        }
        return output
    }

    private func remoteReply(
        endpoint: URL,
        key: String,
        model: String,
        messages: [[String: Any]],
        proxySpec: BrowserProxySpec?
    ) async throws -> ModelReply {
        let config = URLSessionConfiguration.ephemeral
        config.proxyConfigurations = ProxyURLSession.proxyConfigurations(from: proxySpec)
        config.timeoutIntervalForRequest = 120
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": messages,
            "tools": Self.toolDefinitions,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let detail = String(decoding: data.prefix(400), as: UTF8.self)
            if http.statusCode == 400 || detail.lowercased().contains("tool") {
                return try await remoteReplyJSON(endpoint: endpoint, key: key, model: model, messages: messages, session: session)
            }
            throw SSHTunnelError.message("模型接口返回 \(http.statusCode)：\(detail)")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw SSHTunnelError.message("模型接口返回格式无法识别。")
        }
        let content = (message["content"] as? String) ?? ""
        var calls: [(String, String, String)] = []
        for item in (message["tool_calls"] as? [[String: Any]]) ?? [] {
            let id = (item["id"] as? String) ?? UUID().uuidString
            let function = item["function"] as? [String: Any]
            let name = (function?["name"] as? String) ?? ""
            let args = (function?["arguments"] as? String) ?? "{}"
            if !name.isEmpty { calls.append((id, name, args)) }
        }
        if calls.isEmpty {
            let parsed = Self.parseJSONAction(content)
            if !parsed.toolCalls.isEmpty { return parsed }
        }
        return ModelReply(content: content, toolCalls: calls)
    }

    private func remoteReplyJSON(endpoint: URL, key: String, model: String, messages: [[String: Any]], session: URLSession) async throws -> ModelReply {
        var converted = messages.filter { ($0["role"] as? String) != "tool" && ($0["tool_calls"] == nil) }
        let toolResults = messages.filter { ($0["role"] as? String) == "tool" }
            .compactMap { $0["content"] as? String }
        if !toolResults.isEmpty {
            converted.append(["role": "user", "content": "之前工具的结果：\n" + toolResults.suffix(6).joined(separator: "\n---\n")])
        }
        converted.append(["role": "user", "content": #"请只输出一个 JSON：{"tool":"工具名","arguments":{...}}，完成时输出 {"tool":"done","arguments":{"summary":"总结"}}。"#])
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": converted,
        ])
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SSHTunnelError.message("模型接口返回 \(http.statusCode)。")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw SSHTunnelError.message("模型接口返回格式无法识别。")
        }
        return Self.parseJSONAction((message["content"] as? String) ?? "")
    }

    static let toolDefinitions: [[String: Any]] = {
        func tool(_ name: String, _ desc: String, _ props: [String: Any], _ required: [String]) -> [String: Any] {
            [
                "type": "function",
                "function": [
                    "name": name,
                    "description": desc,
                    "parameters": ["type": "object", "properties": props, "required": required],
                ],
            ]
        }
        let str: [String: Any] = ["type": "string"]
        return [
            tool("list_dir", "列出项目内某个目录", ["path": str], []),
            tool("read_file", "读取项目内的文本文件", ["path": str], ["path"]),
            tool("write_file", "写入项目内的文件（完整内容）", ["path": str, "content": str], ["path", "content"]),
            tool("delete_file", "删除项目内的文件", ["path": str], ["path"]),
            tool("run_command", "在项目目录执行 shell 命令", ["command": str], ["command"]),
        ]
    }()

    static func json(_ raw: String) -> [String: Any] {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    static func parseJSONAction(_ text: String) -> ModelReply {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = body.firstIndex(of: "{"), let end = body.lastIndex(of: "}"), start < end {
            body = String(body[start...end])
        }
        let obj = json(body)
        if let tool = obj["tool"] as? String, !tool.isEmpty {
            let args = obj["arguments"] as? [String: Any] ?? [:]
            let data = (try? JSONSerialization.data(withJSONObject: args)) ?? Data("{}".utf8)
            return ModelReply(content: "", toolCalls: [(UUID().uuidString, tool, String(decoding: data, as: UTF8.self))])
        }
        return ModelReply(content: text, toolCalls: [])
    }

    static func endpoint(from baseURL: String) -> URL? {
        var raw = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if raw.hasSuffix("/") { raw.removeLast() }
        if raw.lowercased().hasSuffix("/chat/completions") { return URL(string: raw) }
        if raw.lowercased().hasSuffix("/v1") { return URL(string: raw + "/chat/completions") }
        return URL(string: raw + "/chat/completions")
    }

    static func clipText(_ text: String, limit: Int) -> String {
        if text.count <= limit { return text }
        return String(text.prefix(limit)) + "\n…（已截断）"
    }

    // MARK: - 工具执行

    /// 把相对路径解析到项目目录内；越界返回 nil。
    func resolvePath(_ raw: String, project: String) -> String? {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty || path == "." { return project }
        if path.hasPrefix("/") {
            let rootWithSlash = project.hasSuffix("/") ? project : project + "/"
            guard path == project || path.hasPrefix(rootWithSlash) else { return nil }
        } else {
            path = (project.hasSuffix("/") ? project : project + "/") + path
        }
        var parts: [String] = []
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                if !parts.isEmpty { parts.removeLast() }
                continue
            }
            parts.append(String(part))
        }
        let normalized = "/" + parts.joined(separator: "/")
        let root = project.count > 1 && project.hasSuffix("/") ? String(project.dropLast()) : project
        guard normalized == root || normalized.hasPrefix(root == "/" ? "/" : root + "/") else { return nil }
        return normalized
    }

    /// 再用服务器上的 realpath 检查符号链接没有跳出项目。
    func insideProject(_ path: String, project: String, routes: RouteCenter) async -> Bool {
        let qp = ServerShell.quote(path)
        let qr = ServerShell.quote(project)
        let cmd = #"r=$(realpath -m -- \#(qp) 2>/dev/null || echo \#(qp)); p=$(realpath -m -- \#(qr) 2>/dev/null || echo \#(qr)); case "$r" in "$p"|"$p"/*) echo LAN_IN;; *) echo LAN_OUT;; esac"#
        guard let raw = try? await routes.runServerCommand(cmd, timeout: 15) else { return false }
        return raw.contains("LAN_IN")
    }

    func executeTool(
        name: String,
        arguments: String,
        project: String,
        routes: RouteCenter,
        touched: inout [String]
    ) async -> String {
        let args = Self.json(arguments)
        switch name {
        case "list_dir":
            let rel = (args["path"] as? String) ?? ""
            guard let path = resolvePath(rel, project: project), await insideProject(path, project: project, routes: routes) else {
                appendStep("拒绝列出项目目录以外的路径：\(rel)")
                return "拒绝：路径在项目目录以外。"
            }
            appendStep("列出目录 \(path)")
            let raw = (try? await routes.runServerCommand("ls -1Ap --color=never -- \(ServerShell.quote(path))")) ?? "读取失败"
            return ServerShell.display(raw)

        case "read_file":
            let rel = (args["path"] as? String) ?? ""
            guard let path = resolvePath(rel, project: project), await insideProject(path, project: project, routes: routes) else {
                appendStep("拒绝读取项目目录以外的路径：\(rel)")
                return "拒绝：路径在项目目录以外。"
            }
            appendStep("读取 \(path)")
            do {
                let result = try await ServerFiles.read(path, routes: routes)
                return result.truncated ? result.text + "\n…（文件较大，只读取了开头）" : result.text
            } catch {
                return "读取失败：\(error.localizedDescription)"
            }

        case "write_file":
            let rel = (args["path"] as? String) ?? ""
            let content = (args["content"] as? String) ?? ""
            guard let path = resolvePath(rel, project: project) else {
                appendStep("拒绝写入项目目录以外的路径：\(rel)")
                return "拒绝：路径在项目目录以外。"
            }
            _ = try? await routes.runServerCommand("mkdir -p -- \(ServerShell.quote((path as NSString).deletingLastPathComponent))")
            guard await insideProject(path, project: project, routes: routes) else {
                appendStep("拒绝写入项目目录以外的路径：\(rel)")
                return "拒绝：路径在项目目录以外。"
            }
            let exists = (try? await ServerFiles.exists(path, routes: routes)) ?? false
            if exists {
                let ok = await askConfirm(title: "覆盖文件？", detail: "智能体要覆盖 \(path)。")
                guard ok else {
                    appendStep("用户拒绝覆盖 \(path)")
                    return "用户拒绝了覆盖这个文件。"
                }
            }
            do {
                try await ServerFiles.write(path, text: content, routes: routes)
                let label = (exists ? "覆盖 " : "新建 ") + path
                appendStep(label)
                touched.append(label)
                return "已写入 \(path)"
            } catch {
                appendStep("写入失败 \(path)：\(error.localizedDescription)")
                return "写入失败：\(error.localizedDescription)"
            }

        case "delete_file":
            let rel = (args["path"] as? String) ?? ""
            guard let path = resolvePath(rel, project: project), path != project,
                  await insideProject(path, project: project, routes: routes) else {
                appendStep("拒绝删除项目目录以外的路径：\(rel)")
                return "拒绝：路径在项目目录以外。"
            }
            let ok = await askConfirm(title: "删除文件？", detail: "智能体要删除 \(path)。此操作不能撤销。")
            guard ok else {
                appendStep("用户拒绝删除 \(path)")
                return "用户拒绝了删除。"
            }
            do {
                try await ServerFiles.delete(path, routes: routes)
                appendStep("删除 \(path)")
                touched.append("删除 " + path)
                return "已删除 \(path)"
            } catch {
                return "删除失败：\(error.localizedDescription)"
            }

        case "run_command":
            let command = (args["command"] as? String) ?? ""
            guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "命令是空的。" }
            // 命令可能用绝对路径或 .. 访问项目外，先提醒。
            let escapes = command.contains("../") || command.contains(" /") 
            if let reason = ServerShell.dangerReason(command) {
                let ok = await askConfirm(title: "执行命令？", detail: "\(reason)：\n\(command)")
                guard ok else {
                    appendStep("用户拒绝执行：\(command)")
                    return "用户拒绝了执行这条命令。"
                }
            } else if escapes {
                let ok = await askConfirm(title: "执行命令？", detail: "这条命令可能访问项目目录以外的路径：\n\(command)")
                guard ok else {
                    appendStep("用户拒绝执行：\(command)")
                    return "用户拒绝了执行这条命令。"
                }
            }
            appendStep("执行命令：$ \(command)")
            let wrapped = "cd \(ServerShell.quote(project)) && { \(command)\n}"
            do {
                let raw = try await routes.runServerCommand(wrapped, timeout: 300)
                let shown = ServerShell.display(raw)
                appendStep(Self.clipText(shown, limit: 3000))
                return shown
            } catch {
                appendStep("命令失败：\(error.localizedDescription)")
                return "命令失败：\(error.localizedDescription)"
            }

        default:
            return "不认识的工具：\(name)"
        }
    }
}
