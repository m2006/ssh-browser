import Citadel
import Crypto
import Foundation
import Network
import NIO
import NIOSSH

enum RouteMode: String, Codable, CaseIterable, Identifiable {
    case direct
    case ssh
    case smart

    var id: String { rawValue }

    var title: String {
        switch self {
        case .direct: return "本地直连"
        case .ssh: return "我的服务器"
        case .smart: return "规则分流"
        }
    }

    var detail: String {
        switch self {
        case .direct: return "网页直接走手机网络打开。"
        case .ssh: return "网页先到你自己的服务器，再由它访问目标网站。这不是系统 VPN。"
        case .smart: return "按域名规则分流：命中的域名走服务器，其余按默认动作直连或走服务器。规则要求走服务器但还没连上时不会偷偷直连。"
        }
    }

    var needsProxyConfig: Bool {
        self != .direct
    }
}

/// What WKWebView should use for `proxyConfigurations`.
enum BrowserProxySpec: Equatable {
    case localSocks(UInt16)
}

final class RouteGate: @unchecked Sendable {
    private let lock = NSLock()
    private var mode: RouteMode = .ssh
    private var port: UInt16?

    func snapshot() -> (RouteMode, UInt16?) {
        lock.lock()
        defer { lock.unlock() }
        return (mode, port)
    }

    func update(mode: RouteMode, port: UInt16?) {
        lock.lock()
        self.mode = mode
        self.port = port
        lock.unlock()
    }
}

@MainActor
final class RouteCenter: ObservableObject {
    @Published var mode: RouteMode {
        didSet {
            if mode != .ssh {
                suppressAutoConnect = false
            }
            if modeWantsSSH {
                // 从「我的 SSH」切到「智能分流」时 SSH 可能还要用，
                // 不要取消正在进行的连接或重连。
                refreshStatusForCurrentMode()
            } else {
                connectGeneration += 1
                hadConnection = false
                cancelReconnect()
                // 不用代理时立刻关掉 SSH，省电也避免残留的死连接。
                tunnel.stop()
                socksPort = nil
                refreshStatusForCurrentMode()
            }
            persist()
            apply()
            if modeWantsSSH {
                Task { await autoConnectIfNeeded() }
            }
        }
    }

    // SSH
    // 地址、端口、用户名一改就保存，不等连接成功或切换线路。
    @Published var host = "" {
        didSet { if host != oldValue { persistConnectionFields() } }
    }
    @Published var portText = "22" {
        didSet { if portText != oldValue { persistConnectionFields() } }
    }
    @Published var username = "" {
        didSet { if username != oldValue { persistConnectionFields() } }
    }
    @Published var password = ""
    @Published var privateKey = ""

    // Smart routing (direct vs SSH only)
    @Published var smartDefaultAction: SmartRouteAction = .direct
    @Published var smartRules: [SmartRouteRule] = []
    /// 内置预设：常见国内站点直连，其余走 SSH。手动规则优先。
    @Published var smartPresetEnabled: Bool {
        didSet {
            defaults.set(smartPresetEnabled, forKey: "lan.browser.smart.preset")
            saveSmartSettings()
        }
    }
    @Published private(set) var smartPort: UInt16?

    @Published var status = "未连接"
    @Published private(set) var socksPort: UInt16?
    @Published private(set) var isConnecting = false
    /// SSH 掉线后是否自动重连。
    @Published var autoReconnect: Bool {
        didSet { defaults.set(autoReconnect, forKey: "lan.browser.route.autoReconnect") }
    }
    /// 已记录的主机指纹（首次连接后写入）。
    @Published private(set) var hostKeyFingerprint: String?

    let gate: RouteGate
    private let tunnel = SSHTunnel()
    private let smartRouter = SmartProxyRouter()
    private let defaults = UserDefaults.standard
    /// 用户点过「断开」后，这一次前台期间不再自动连；冷启动会重新允许。
    private var suppressAutoConnect = false
    /// 本次前台是否成功连过；只有连过才在回前台时自动恢复，避免一打开就弹连接。
    private var hadConnection = false
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var healthTask: Task<Void, Never>?
    /// 每次连接 / 断开都会 +1，旧连接的结果直接丢弃，避免「断开后又被连上」。
    private var connectGeneration = 0
    private let pathMonitor = NWPathMonitor()
    private var lastPathKey: String?

    init(gate: RouteGate = RouteGate()) {
        self.gate = gate
        mode = RouteMode(rawValue: UserDefaults.standard.string(forKey: "lan.browser.route.mode") ?? "") ?? .ssh
        if UserDefaults.standard.object(forKey: "lan.browser.route.autoReconnect") == nil {
            autoReconnect = true
        } else {
            autoReconnect = UserDefaults.standard.bool(forKey: "lan.browser.route.autoReconnect")
        }
        if UserDefaults.standard.object(forKey: "lan.browser.smart.preset") == nil {
            smartPresetEnabled = true
        } else {
            smartPresetEnabled = UserDefaults.standard.bool(forKey: "lan.browser.smart.preset")
        }
        host = UserDefaults.standard.string(forKey: "lan.browser.ssh.host") ?? ""
        portText = UserDefaults.standard.string(forKey: "lan.browser.ssh.port") ?? "22"
        username = UserDefaults.standard.string(forKey: "lan.browser.ssh.user") ?? ""
        password = KeychainStore.load(account: "ssh-password") ?? ""
        privateKey = KeychainStore.load(account: "ssh-key") ?? ""

        if let raw = UserDefaults.standard.string(forKey: "lan.browser.smart.default"),
           let action = SmartRouteAction(rawValue: raw) {
            smartDefaultAction = action
        }
        if let data = UserDefaults.standard.data(forKey: "lan.browser.smart.rules"),
           let rules = try? JSONDecoder().decode([SmartRouteRule].self, from: data) {
            smartRules = rules
        }

        refreshStatusForCurrentMode()
        hostKeyFingerprint = SSHTunnel.storedFingerprint(for: host.trimmingCharacters(in: .whitespacesAndNewlines))
        apply()

        // SSH 掉线后立刻清掉死端口，并自动尝试恢复。
        tunnel.setOnUnexpectedDisconnect { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleTunnelDrop()
            }
        }
        startPathMonitor()
    }

    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let key: String
            if path.status == .satisfied {
                key = path.availableInterfaces.map { "\($0.type)" }.sorted().joined(separator: ",")
            } else {
                key = "offline"
            }
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.handlePathChange(key: key, satisfied: satisfied)
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "lan.route.path"))
    }

    private func handlePathChange(key: String, satisfied: Bool) {
        guard let previous = lastPathKey else {
            lastPathKey = key
            return
        }
        guard previous != key else { return }
        lastPathKey = key
        guard satisfied, modeWantsSSH, hadConnection, !isConnecting, !suppressAutoConnect else { return }

        // 切 Wi-Fi / 蜂窝或断网恢复：旧 TCP 很可能已经失效，主动重建一次。
        cancelReconnect()
        reconnectAttempt = 0
        if socksPort != nil {
            tunnel.stop()
            socksPort = nil
        }
        status = "网络已切换，正在重新连接…"
        apply()
        Task { await connect(automatic: true) }
    }

    var modeSummary: String { mode.title }

    /// 本地分流器：SSH 和智能分流都通过它对外提供**固定端口**。
    /// 端口不随 SSH 重连变化，WKWebView 的连接池不会拿着旧端口转圈。
    var frontPort: UInt16? { smartPort }

    /// Fail-closed: selected proxy must be ready before any page load.
    var proxyReady: Bool {
        switch mode {
        case .direct:
            return true
        case .ssh:
            return frontPort != nil && socksPort != nil
        case .smart:
            // 本地分流器起来即可；SSH 没连上时，只有规则命中「走 SSH」的域名失败，
            // 直连域名照常打开（按域名的 fail-closed）。
            return frontPort != nil
        }
    }

    /// 选中的线路需要 SSH，但还没连上。
    var upstreamMissing: Bool {
        modeWantsSSH && socksPort == nil
    }

    /// 某个 host 现在能不能真正打开（智能分流下直连域名不依赖 SSH）。
    func isReady(for host: String?) -> Bool {
        guard proxyReady else { return false }
        switch mode {
        case .direct:
            return true
        case .ssh:
            return socksPort != nil
        case .smart:
            guard let host, !host.isEmpty else {
                return socksPort != nil || !smartNeedsSSH
            }
            if action(for: host) == .proxy {
                return socksPort != nil
            }
            return true
        }
    }

    /// 手动规则在前，内置预设在后；同一条规则以手动为准。
    var effectiveSmartRules: [SmartRouteRule] {
        smartPresetEnabled ? smartRules + BuiltinRoutes.rules : smartRules
    }

    /// 开了内置预设时，未命中预设的域名一律走 SSH。
    var effectiveSmartDefault: SmartRouteAction {
        smartPresetEnabled ? .proxy : smartDefaultAction
    }

    /// 智能分流是否至少有一条走 SSH 的流量（没有就不需要连 SSH）。
    var smartNeedsSSH: Bool {
        effectiveSmartDefault == .proxy || effectiveSmartRules.contains(where: { $0.action == .proxy })
    }

    /// 某个 host 最终会走哪条线路（用于「当前网站」快捷开关）。
    func action(for host: String) -> SmartRouteAction {
        switch mode {
        case .direct:
            return .direct
        case .ssh:
            return .proxy
        case .smart:
            return SmartProxyRouter.resolve(
                host: host,
                rules: effectiveSmartRules,
                defaultAction: effectiveSmartDefault
            )
        }
    }

    var proxyExpected: Bool { mode.needsProxyConfig }

    var activeProxySpec: BrowserProxySpec? {
        switch mode {
        case .direct:
            return nil
        case .ssh, .smart:
            guard let frontPort else { return nil }
            return .localSocks(frontPort)
        }
    }

    var blockedReason: String {
        switch mode {
        case .direct:
            return ""
        case .ssh:
            if frontPort == nil {
                return "本地转发没启动。打开设置 → 服务器与线路检查配置，或重新选择一次线路。"
            }
            return "还没有连上你自己的服务器。到设置 → 服务器与线路里连接，或在下面重试。连上之前不会直连目标网站。"
        case .smart:
            if frontPort == nil {
                return "规则分流的本地转发还没启动。打开设置 → 服务器与线路检查规则，或稍后再试。"
            }
            return ""
        }
    }

    var canAutoConnect: Bool {
        let wantsSSH = mode == .ssh || (mode == .smart && smartNeedsSSH)
        guard wantsSSH else { return false }
        guard !suppressAutoConnect else { return false }
        guard socksPort == nil, !isConnecting else { return false }
        let hostOK = !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let userOK = !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let secretOK = !password.isEmpty || !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hostOK && userOK && secretOK
    }

    func autoConnectIfNeeded() async {
        guard canAutoConnect else { return }
        await connect(automatic: true)
    }

    /// 从后台回到前台：之前连过、但连接已掉时自动恢复；端口还在但可能假死时探测一次。
    func resumeIfNeeded() async {
        guard modeWantsSSH, hadConnection, !isConnecting, !suppressAutoConnect else {
            return
        }
        if socksPort != nil {
            // 先看 NIO 的连接状态。连接已经断了才算掉线。
            if !tunnel.isAlive {
                handleTunnelDrop()
                return
            }
            let first = await tunnel.probeAlive()
            if first { return }
            // 一次探测超时或通道创建失败，可能只是网页并发高、服务器忙。
            // 不据此断开；稍后再探测一次，并且只有连接本身已经断开才重连。
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard socksPort != nil else { return }
            if !tunnel.isAlive {
                handleTunnelDrop()
                return
            }
            _ = await tunnel.probeAlive()
            if socksPort != nil, !tunnel.isAlive {
                handleTunnelDrop()
            }
            return
        }
        reconnectAttempt = 0
        await connect(automatic: true)
    }

    /// 「重新连接」按钮：清掉退避计数，立即重试一次。
    func retryNow() async {
        cancelReconnect()
        suppressAutoConnect = false
        await connect()
    }

    func connect(automatic: Bool = false) async {
        guard modeWantsSSH else { return }
        guard !isConnecting else { return }
        connectGeneration += 1
        let generation = connectGeneration
        // 手动连接时顺手取消排队中的自动重连；如果是自动重连任务本身，
        // 它已经先把 reconnectTask 置空，这里不会误取消自己。
        reconnectTask?.cancel()
        reconnectTask = nil
        stopHealthMonitor()
        if !automatic {
            suppressAutoConnect = false
        }
        isConnecting = true
        // 连接期间先把旧端口摘掉，WebView 会显示「正在连接」，而不是拿着死端口转圈。
        if socksPort != nil {
            socksPort = nil
            apply()
        }
        defer { isConnecting = false }
        let port = Int(portText) ?? 22
        if !automatic {
            status = "正在连接 \(host)…"
        } else if status != "正在自动连接…" {
            status = "正在自动连接…"
        }
        do {
            let local = try await tunnel.connect(
                host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                port: port,
                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                privateKey: privateKey
            )
            guard generation == connectGeneration else {
                // 连接过程中用户断开或切了线路，丢弃这次结果。
                tunnel.stop()
                return
            }
            socksPort = local
            hadConnection = true
            reconnectAttempt = 0
            try? KeychainStore.save(password, account: "ssh-password")
            try? KeychainStore.save(privateKey, account: "ssh-key")
            hostKeyFingerprint = SSHTunnel.storedFingerprint(for: host.trimmingCharacters(in: .whitespacesAndNewlines))
            persist()
            status = automatic ? "已自动连上" : "已连上"
            apply()
            startHealthMonitor()
        } catch {
            guard generation == connectGeneration else { return }
            socksPort = nil
            status = automatic
                ? "自动连接失败：\(error.localizedDescription)"
                : "连接失败：\(error.localizedDescription)"
            apply()
            stopHealthMonitor()
            if automatic {
                scheduleReconnectIfNeeded()
            }
        }
    }

    func disconnect() {
        suppressAutoConnect = true
        hadConnection = false
        connectGeneration += 1
        cancelReconnect()
        tunnel.stop()
        socksPort = nil
        status = "已断开"
        apply()
    }

    /// 给上层只读运维命令使用；只读取当前 SSH 连接上的固定命令。
    func runReadOnlyCommand(_ command: String, timeout: TimeInterval = 15) async throws -> String {
        try await tunnel.runReadOnlyCommand(command, timeout: timeout)
    }

    /// 服务器是否已经通过 SSH 连上。
    var isSSHConnected: Bool { socksPort != nil && tunnel.isAlive }

    /// 1.9.0：服务器管理与编程智能体使用。命令经用户自己的 SSH 连接执行，不经过第三方。
    /// 危险操作的确认由调用方在执行前完成。
    func runServerCommand(_ command: String, timeout: TimeInterval = 30, maxBytes: Int = 512 * 1024) async throws -> String {
        guard socksPort != nil else {
            throw SSHTunnelError.message("服务器没有连接。先到「服务器」里连上 SSH。")
        }
        // 包一层，让非 0 退出码也把输出和退出码带回来，而不是只剩一个错误。
        let nl = String(UnicodeScalar(10))
        let wrapped = "{ " + command + nl + "} 2>&1; printf '\n__LAN_EXIT:%s\n' \"$?\""
        let raw = try await tunnel.runServerCommand(wrapped, timeout: timeout, maxBytes: maxBytes)
        return raw
    }

    // MARK: - 掉线与自动恢复

    private var modeWantsSSH: Bool {
        mode == .ssh || (mode == .smart && smartNeedsSSH)
    }

    /// SSH 在后台被系统或网络回收时，清理死端口并进入退避重连。
    private func handleTunnelDrop() {
        guard modeWantsSSH else { return }
        guard socksPort != nil else { return }
        // 让任何还没结束的连接尝试作废，避免它随后又把一个死端口写回来。
        connectGeneration += 1
        stopHealthMonitor()
        socksPort = nil
        apply()
        guard autoReconnect else {
            status = "连接已断开（自动重连已关闭）"
            return
        }
        status = "连接已断开，正在重连…"
        scheduleReconnectIfNeeded()
    }

    private func scheduleReconnectIfNeeded() {
        reconnectTask?.cancel()
        guard autoReconnect, modeWantsSSH, !suppressAutoConnect else { return }
        let delays: [Double] = [1, 2, 4, 8, 15, 30, 60]
        let delay = delays[min(reconnectAttempt, delays.count - 1)]
        reconnectAttempt += 1
        if reconnectAttempt > 2 {
            status = "连接已断开，正在重试（第 \(reconnectAttempt) 次）…"
        }
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.runScheduledReconnect()
        }
    }

    private func runScheduledReconnect() async {
        reconnectTask = nil
        await connect(automatic: true)
    }

    private func cancelReconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        stopHealthMonitor()
        reconnectAttempt = 0
    }

    /// 兜底：个别网络切换不会立刻触发 NIO 的 closeFuture，定时检查一次。
    /// 每 8 秒看通道状态，每 24 秒发一次轻量 keepalive（`true`），
    /// 用来发现「通道还在、但对端已经没了」的黑洞连接。
    private func startHealthMonitor() {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.socksPort != nil else { continue }
                // 只用 NIO 的通道状态判断。不要在浏览网页时额外 exec `true`：
                // 页面并发高时 channel 创建可能超时，会把正常连接误判成掉线。
                if !self.tunnel.isAlive {
                    self.handleTunnelDrop()
                }
            }
        }
    }

    private func stopHealthMonitor() {
        healthTask?.cancel()
        healthTask = nil
    }

    /// 清除已记录的主机指纹。下次连接会重新记录（用于服务器真的换了密钥时）。
    func forgetHostKey() {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        SSHTunnel.forgetFingerprint(for: trimmed)
        hostKeyFingerprint = nil
        status = "已清除主机指纹，下次连接会重新记录"
        objectWillChange.send()
    }

    func refreshStatusForCurrentMode() {
        switch mode {
        case .direct:
            status = "直连 · 走手机网络"
        case .ssh:
            if socksPort != nil {
                status = "已连上，本地 SOCKS \(frontPort ?? 0)"
            } else if isConnecting {
                // keep connecting text
            } else if status.hasPrefix("连接失败") || status.hasPrefix("自动连接失败") || status == "已断开" {
                // keep
            } else if frontPort != nil {
                status = "未连接服务器（网页不会直连）"
            } else {
                status = "未连接"
            }
        case .smart:
            if let frontPort {
                let ssh = socksPort != nil ? "SSH 已连接" : "SSH 未连接"
                let preset = smartPresetEnabled ? "内置预设+手动\(smartRules.count) 条" : "手动\(smartRules.count) 条"
                status = "规则分流 · \(preset) · 默认\(effectiveSmartDefault.title) · \(ssh)"
            } else {
                status = "规则分流未启动"
            }
        }
    }

    func saveSmartSettings() {
        persist()
        refreshStatusForCurrentMode()
        apply()
    }

    /// 一键设置「当前网站走 SSH / 直连」，新的规则放到最前面。
    func setRule(host: String, action: SmartRouteAction) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return }
        smartRules.removeAll { $0.pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == trimmed }
        smartRules.insert(SmartRouteRule(pattern: trimmed, action: action), at: 0)
        saveSmartSettings()
        if action == .proxy, mode == .smart, socksPort == nil {
            Task { await autoConnectIfNeeded() }
        }
    }

    func addSmartRule(pattern: String, action: SmartRouteAction) {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        smartRules.append(SmartRouteRule(pattern: trimmed, action: action))
        saveSmartSettings()
    }

    /// 新增一条空白规则，等待用户输入域名。
    func newSmartRule() {
        smartRules.append(SmartRouteRule(pattern: "", action: .proxy))
        saveSmartSettings()
    }

    func removeSmartRule(id: UUID) {
        smartRules.removeAll { $0.id == id }
        saveSmartSettings()
    }

    func updateSmartRule(_ rule: SmartRouteRule) {
        guard let idx = smartRules.firstIndex(where: { $0.id == rule.id }) else { return }
        smartRules[idx] = rule
        saveSmartSettings()
    }

    private func persistConnectionFields() {
        defaults.set(host, forKey: "lan.browser.ssh.host")
        defaults.set(portText, forKey: "lan.browser.ssh.port")
        defaults.set(username, forKey: "lan.browser.ssh.user")
    }

    private func persist() {
        defaults.set(mode.rawValue, forKey: "lan.browser.route.mode")
        defaults.set(host, forKey: "lan.browser.ssh.host")
        defaults.set(portText, forKey: "lan.browser.ssh.port")
        defaults.set(username, forKey: "lan.browser.ssh.user")
        defaults.set(smartDefaultAction.rawValue, forKey: "lan.browser.smart.default")
        if let data = try? JSONEncoder().encode(smartRules) {
            defaults.set(data, forKey: "lan.browser.smart.rules")
        }
    }

    private func apply() {
        gate.update(mode: mode, port: mode == .direct ? nil : frontPort)
        syncFrontRouter()
        objectWillChange.send()
    }

    /// 统一的前置分流器：
    /// - 「我的 SSH」= 所有域名都走 SSH；
    /// - 「智能分流」= 按规则；
    /// - 直连 = 不启动。
    ///
    /// 对外端口在整个运行期间保持不变，SSH 连上/断开只更新 upstream。
    private func syncFrontRouter() {
        guard mode != .direct else {
            smartRouter.stop()
            smartPort = nil
            return
        }
        let rules = mode == .smart ? effectiveSmartRules : []
        let defaultAction: SmartRouteAction = mode == .ssh ? .proxy : effectiveSmartDefault
        smartRouter.update(rules: rules, defaultAction: defaultAction, upstreamPort: socksPort)
        guard smartPort == nil else { return }
        do {
            smartPort = try smartRouter.start()
            status = mode == .smart
                ? "智能分流 · 本地 SOCKS \(smartPort ?? 0)"
                : "已就绪，等待 SSH 连接"
        } catch {
            smartPort = nil
            status = "\(mode.title)启动失败：\(error.localizedDescription)"
        }
    }
}

/// 线程安全的错误暂存，避免在 Network 回调里直接写捕获变量。
final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Error?

    func set(_ error: Error) {
        lock.lock()
        value = error
        lock.unlock()
    }

    func get() -> Error? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

/// 计算 SSH 主机公钥的 SHA-256 指纹，结果与 `ssh-keygen -l -f` 的 SHA256 指纹一致。
enum HostKeyFingerprint {
    static func sha256(of key: NIOSSHPublicKey) -> String {
        var buffer = ByteBufferAllocator().buffer(capacity: 128)
        _ = key.write(to: &buffer)
        let bytes = buffer.readBytes(length: buffer.readableBytes) ?? []
        let digest = SHA256.hash(data: Data(bytes))
        var text = Data(digest).base64EncodedString()
        while text.hasSuffix("=") { text.removeLast() }
        return "SHA256:" + text
    }
}

/// 主机指纹保存在钥匙串里，按「主机名」区分。
enum HostKeyStore {
    static func load(host: String) -> String? {
        KeychainStore.load(account: account(host))
    }

    static func save(_ fingerprint: String, host: String) {
        try? KeychainStore.save(fingerprint, account: account(host))
    }

    static func forget(host: String) {
        KeychainStore.delete(account: account(host))
    }

    private static func account(_ host: String) -> String {
        "ssh-hostkey-" + host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

struct HostKeyMismatch: LocalizedError {
    let host: String
    let expected: String
    let actual: String

    var errorDescription: String? {
        "服务器指纹和上次不一致，可能有中间人在冒充。\n上次：\(expected)\n现在：\(actual)\n如果确认服务器换过密钥，可在「设置 → 网络 → 连接安全」里清除指纹后重连。"
    }
}

/// 首次连接即信任（TOFU）：第一次记录指纹，之后必须完全一致。
final class TOFUHostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let host: String

    init(host: String) {
        self.host = host
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let fingerprint = HostKeyFingerprint.sha256(of: hostKey)
        if let known = HostKeyStore.load(host: host) {
            if known == fingerprint {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(
                    HostKeyMismatch(host: host, expected: known, actual: fingerprint)
                )
            }
            return
        }
        HostKeyStore.save(fingerprint, host: host)
        validationCompletePromise.succeed(())
    }
}

final class SSHTunnel: @unchecked Sendable {
    private let lock = NSLock()
    private var client: SSHClient?
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    /// 每次连接 / 断开都会 +1。旧连接的回调靠它识别并忽略。
    private var generation = 0
    private var onUnexpectedDisconnect: (@Sendable () -> Void)?

    /// 注册「非用户主动断开」的回调，用于清理本地端口并触发自动重连。
    func setOnUnexpectedDisconnect(_ handler: (@Sendable () -> Void)?) {
        lock.lock()
        onUnexpectedDisconnect = handler
        lock.unlock()
    }

    var isAlive: Bool {
        lock.lock()
        let ssh = client
        lock.unlock()
        return ssh?.isConnected ?? false
    }

    /// 轻量存活探测：在 SSH 上执行 `true`。
    /// - 返回 false：通道创建超时，说明连接已经假死；
    /// - 返回 true：命令成功，或服务器不允许 exec 但连接本身还在。
    func probeAlive() async -> Bool {
        lock.lock()
        let ssh = client
        lock.unlock()
        guard let ssh, ssh.isConnected else { return false }
        do {
            _ = try await TunnelRace.timeout(seconds: 12) {
                try await ssh.executeCommand("true", maxResponseSize: 512, mergeStreams: true)
            }
            return true
        } catch is TunnelTimeout {
            return false
        } catch SSHClientError.channelCreationFailed {
            // 通道都创建不出来，说明连接已经假死。
            return false
        } catch {
            // 服务器禁用了 exec / shell 也会报错，但连接本身还在，不算掉线。
            return ssh.isConnected
        }
    }

    // MARK: - 主机指纹（首次连接即信任）

    static func storedFingerprint(for host: String) -> String? {
        HostKeyStore.load(host: host)
    }

    static func forgetFingerprint(for host: String) {
        HostKeyStore.forget(host: host)
    }

    func connect(host: String, port: Int, username: String, password: String, privateKey: String) async throws -> UInt16 {
        stop()
        guard !host.isEmpty, !username.isEmpty else {
            throw SSHTunnelError.message("填写服务器地址和用户名。")
        }
        let auth = try SSHCredentials.method(username: username, password: password, privateKey: privateKey)
        var settings = SSHClientSettings(
            host: host,
            port: port,
            authenticationMethod: { auth },
            // 不再无条件信任：首次记录指纹，之后必须一致，避免中间人冒充。
            hostKeyValidator: .custom(TOFUHostKeyValidator(host: host))
        )
        // 默认 30 秒会让「正在连接」卡很久；15 秒足够完成正常的 TCP + SSH 握手。
        settings.connectTimeout = .seconds(15)
        // connectTimeout 只覆盖 TCP 建连。服务器接受 TCP 但 SSH 握手卡住时，
        // Citadel 会一直等下去，界面就会永远停在「正在连接代理…」。这里再加一道硬上限。
        let ssh: SSHClient
        do {
            ssh = try await TunnelRace.timeout(seconds: 25) {
                try await SSHClient.connect(to: settings)
            }
        } catch is TunnelTimeout {
            throw SSHTunnelError.message("连接超时。检查服务器地址、端口和当前网络，然后再试一次。")
        }

        lock.lock()
        generation += 1
        let currentGeneration = generation
        client = ssh
        lock.unlock()

        // SSH 掉线（切网、休眠、NAT 回收、服务器踢人）时：
        // 1. 关掉本地监听和所有转发连接，让 WKWebView 立刻失败而不是挂住；
        // 2. 通知上层清理端口，由上层决定是否自动重连。
        ssh.onDisconnect { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let isCurrent = self.generation == currentGeneration && self.client === ssh
            let handler = isCurrent ? self.onUnexpectedDisconnect : nil
            if isCurrent {
                self.listener?.cancel()
                self.listener = nil
                let open = Array(self.connections.values)
                self.connections.removeAll()
                self.client = nil
                self.lock.unlock()
                ssh.onDisconnect(perform: {})
                open.forEach { $0.cancel() }
            } else {
                self.lock.unlock()
            }
            handler?()
        }

        do {
            let local = try startListener(ssh: ssh)
            // 监听器启动期间连接可能已经断开，避免把死端口交给 WKWebView。
            guard ssh.isConnected else {
                stop()
                throw SSHTunnelError.message("SSH 连接已断开，请重试。")
            }
            return local
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        lock.lock()
        generation += 1
        listener?.cancel()
        listener = nil
        let open = connections.values
        connections.removeAll()
        let ssh = client
        client = nil
        lock.unlock()
        open.forEach { $0.cancel() }
        // 清掉回调，避免旧连接继续触发「意外断开」或形成闭包自引用。
        ssh?.onDisconnect(perform: {})
        Task { try? await ssh?.close() }
    }

    private func startListener(ssh: SSHClient) throws -> UInt16 {
        let parameters = NetworkTuning.listenerParameters()
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global(qos: .userInitiated))
            self?.accept(connection, ssh: ssh)
        }
        let ready = DispatchSemaphore(value: 0)
        let failure = ErrorBox()
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ready.signal()
            case .failed(let error):
                failure.set(error)
                ready.signal()
            default:
                break
            }
        }
        listener.start(queue: .global(qos: .userInitiated))
        if ready.wait(timeout: .now() + 3) == .timedOut {
            listener.cancel()
            throw SSHTunnelError.message("本地转发启动超时，请重试。")
        }
        if let failed = failure.get() { throw failed }
        guard let raw = listener.port?.rawValue else { throw SSHTunnelError.message("本地端口没有打开。") }
        lock.lock()
        self.listener = listener
        lock.unlock()
        return raw
    }

    private func accept(_ connection: NWConnection, ssh: SSHClient) {
        let id = UUID()
        lock.lock()
        connections[id] = connection
        lock.unlock()
        Task {
            do {
                let target = try await SOCKS5.readRequest(connection)
                try await openTunnel(target: target, connection: connection, ssh: ssh)
            } catch {
                await SOCKS5.reject(connection)
                connection.cancel()
            }
            lock.lock()
            connections[id] = nil
            lock.unlock()
        }
    }

    /// 只读运维命令：固定命令由上层拼好，不接受页面内容直接传入。
    func runReadOnlyCommand(_ command: String, timeout: TimeInterval = 15) async throws -> String {
        lock.lock()
        let ssh = client
        lock.unlock()
        guard let ssh, ssh.isConnected else {
            throw SSHTunnelError.message("服务器没有连接。")
        }
        do {
            let buffer = try await TunnelRace.timeout(seconds: timeout) {
                try await ssh.executeCommand(command, maxResponseSize: 128 * 1024, mergeStreams: true)
            }
            return String(decoding: buffer.readableBytesView, as: UTF8.self)
        } catch is TunnelTimeout {
            throw SSHTunnelError.message("服务器响应超时。")
        }
    }

    func runServerCommand(_ command: String, timeout: TimeInterval = 30, maxBytes: Int = 512 * 1024) async throws -> String {
        lock.lock()
        let ssh = client
        lock.unlock()
        guard let ssh, ssh.isConnected else {
            throw SSHTunnelError.message("服务器没有连接。")
        }
        do {
            let buffer = try await TunnelRace.timeout(seconds: timeout) {
                try await ssh.executeCommand(command, maxResponseSize: maxBytes, mergeStreams: true)
            }
            return String(decoding: buffer.readableBytesView, as: UTF8.self)
        } catch is TunnelTimeout {
            throw SSHTunnelError.message("服务器响应超时（\(Int(timeout)) 秒）。命令可能仍在服务器上运行。")
        } catch SSHClientError.commandExecFailed {
            // 退出码非 0 时 Citadel 会抛错；把原因交给上层显示。
            throw SSHTunnelError.message("命令执行失败（退出码非 0，或服务器拒绝执行）。")
        }
    }

    private func openTunnel(target: (String, Int), connection: NWConnection, ssh: SSHClient) async throws {
        let pipe = TunnelBridge(connection: connection)
        let origin = try SocketAddress(ipAddress: "127.0.0.1", port: 0)
        do {
            // Citadel 打开通道时自身没有超时。连接假死时这个 await 会一直挂着，
            // WebView 就会卡在「正在连接代理」。这里自己加 20 秒上限。
            let channel = try await TunnelRace.timeout(seconds: 20) {
                let channel = try await ssh.createDirectTCPIPChannel(
                    using: .init(targetHost: target.0, targetPort: target.1, originatorAddress: origin)
                ) { channel in
                    channel.pipeline.addHandler(pipe)
                }
                // 超时后这条通道已经没人用了，直接关掉，避免泄漏。
                if Task.isCancelled {
                    channel.close(promise: nil)
                    throw CancellationError()
                }
                return channel
            }
            // 通道真的建立了才回 SOCKS 成功，避免浏览器先开始 TLS 再收到失败。
            try await SOCKS5.succeed(connection)
            pipe.startReading(channel: channel)
        } catch is TunnelTimeout {
            // 单个目标地址超时只影响这一条连接，不再据此断开整条 SSH 隧道。
            throw TunnelTimeout()
        }
    }

}

/// 给不支持取消的 `await` 加一个硬超时。
///
/// 不能用 `withThrowingTaskGroup`：结构化并发离开作用域时会等所有子任务结束，
/// 而假死的 SSH 通道不会响应取消，等于没超时。这里用「谁先完成谁续期一次」的方式。
private enum TunnelRace {
    static func timeout<T>(
        seconds: TimeInterval,
        _ operation: @escaping () async throws -> T
    ) async throws -> T {
        let once = TunnelOnce()
        return try await withCheckedThrowingContinuation { continuation in
            let task = Task {
                do {
                    let value = try await operation()
                    if once.claim() { continuation.resume(returning: value) }
                } catch {
                    if once.claim() { continuation.resume(throwing: error) }
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                guard once.claim() else { return }
                task.cancel()
                continuation.resume(throwing: TunnelTimeout())
            }
        }
    }
}

private struct TunnelTimeout: Error {}

private final class TunnelBridge: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "lan.tunnel.bridge")
    private var channel: Channel?
    private var receiveArmed = false
    private var channelWritable = true

    init(connection: NWConnection) {
        self.connection = connection
    }

    func startReading(channel: Channel) {
        queue.async {
            self.channel = channel
            self.channelWritable = channel.isWritable
            self.pump()
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        var buffer = unwrapInboundIn(data)
        guard let bytes = buffer.readBytes(length: buffer.readableBytes) else { return }
        connection.send(content: Data(bytes), completion: .contentProcessed { _ in })
    }

    /// SSH 通道写不动时暂停读取本地连接，避免大文件下载把内存堆爆。
    func channelWritabilityChanged(context: ChannelHandlerContext) {
        let writable = context.channel.isWritable
        queue.async {
            self.channelWritable = writable
            if writable { self.pump() }
        }
        context.fireChannelWritabilityChanged()
    }

    func channelInactive(context: ChannelHandlerContext) {
        queue.async {
            self.connection.cancel()
        }
    }

    /// 只在 `queue` 上调用，`receiveArmed` / `channelWritable` 不会被多线程同时改。
    private func pump() {
        guard !receiveArmed, channelWritable, let channel else { return }
        receiveArmed = true
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                self.receiveArmed = false
                if let data, !data.isEmpty {
                    var buffer = channel.allocator.buffer(capacity: data.count)
                    buffer.writeBytes(data)
                    channel.writeAndFlush(buffer, promise: nil)
                }
                if isComplete || error != nil {
                    channel.close(promise: nil)
                    return
                }
                self.pump()
            }
        }
    }
}

private enum SOCKS5 {
    static func readRequest(_ connection: NWConnection) async throws -> (String, Int) {
        let hello = try await read(connection, 2)
        guard hello[0] == 5 else { throw SSHTunnelError.message("不是 SOCKS5。") }
        let methods = Int(hello[1])
        if methods > 0 { _ = try await read(connection, methods) }
        try await send(connection, Data([5, 0]))
        let head = try await read(connection, 4)
        guard head[0] == 5, head[1] == 1 else { throw SSHTunnelError.message("只支持 CONNECT。") }
        let host: String
        switch head[3] {
        case 1:
            host = try await read(connection, 4).map(String.init).joined(separator: ".")
        case 3:
            let length = Int(try await read(connection, 1)[0])
            host = String(decoding: try await read(connection, length), as: UTF8.self)
        case 4:
            let raw = try await read(connection, 16)
            var parts: [String] = []
            var index = raw.startIndex
            while index < raw.endIndex {
                let next = raw.index(index, offsetBy: 2)
                let value = (UInt16(raw[index]) << 8) | UInt16(raw[raw.index(after: index)])
                parts.append(String(format: "%x", value))
                index = next
            }
            host = parts.joined(separator: ":")
        default:
            throw SSHTunnelError.message("不认识的地址类型。")
        }
        let portBytes = try await read(connection, 2)
        let port = Int(portBytes[0]) << 8 | Int(portBytes[1])
        return (host, port)
    }

    static func succeed(_ connection: NWConnection) async throws {
        try await send(connection, Data([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]))
    }

    static func reject(_ connection: NWConnection) async {
        try? await send(connection, Data([5, 1, 0, 1, 0, 0, 0, 0, 0, 0]))
        connection.cancel()
    }

    private static func read(_ connection: NWConnection, _ count: Int) async throws -> Data {
        var collected = Data()
        while collected.count < count {
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: count - collected.count) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, !data.isEmpty {
                        continuation.resume(returning: data)
                    } else if isComplete {
                        continuation.resume(throwing: SSHTunnelError.message("连接中断。"))
                    } else {
                        continuation.resume(returning: Data())
                    }
                }
            }
            if chunk.isEmpty { throw SSHTunnelError.message("连接中断。") }
            collected.append(chunk)
        }
        return collected
    }

    private static func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }
}

private enum SSHCredentials {
    static func method(username: String, password: String, privateKey: String) throws -> SSHAuthenticationMethod {
        let key = privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            if let ed = try? OpenSSHPrivateKey.ed25519(key) {
                return .ed25519(username: username, privateKey: ed)
            }
            if let rsa = try? Insecure.RSA.PrivateKey(sshRsa: key) {
                return .rsa(username: username, privateKey: rsa)
            }
            throw SSHTunnelError.message("私钥需要是未加密的 OpenSSH Ed25519 或 RSA。加密私钥请改用密码。")
        }
        guard !password.isEmpty else { throw SSHTunnelError.message("填写密码或私钥。") }
        return .passwordBased(username: username, password: password)
    }
}

private enum OpenSSHPrivateKey {
    static func ed25519(_ pem: String) throws -> Curve25519.Signing.PrivateKey {
        let body = pem
            .split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("-----") }
            .joined()
        guard let data = Data(base64Encoded: body) else { throw SSHTunnelError.message("私钥无法解析。") }
        var bytes = [UInt8](data)
        let magic = Array("openssh-key-v1".utf8) + [0]
        guard bytes.starts(with: magic) else { throw SSHTunnelError.message("不是 OpenSSH 私钥。") }
        bytes.removeFirst(magic.count)
        let cipher = try takeString(&bytes)
        let kdf = try takeString(&bytes)
        _ = try takeString(&bytes)
        guard cipher == Array("none".utf8), kdf == Array("none".utf8) else { throw SSHTunnelError.message("私钥有口令，当前只接受未加密私钥。") }
        guard takeU32(&bytes) == 1 else { throw SSHTunnelError.message("私钥格式不对。") }
        _ = try takeString(&bytes)
        var secret = [UInt8](try takeString(&bytes))
        _ = takeU32(&secret)
        _ = takeU32(&secret)
        let kind = try takeString(&secret)
        guard kind == Array("ssh-ed25519".utf8) else { throw SSHTunnelError.message("不是 Ed25519。") }
        _ = try takeString(&secret)
        let priv = try takeString(&secret)
        guard priv.count >= 32 else { throw SSHTunnelError.message("Ed25519 私钥太短。") }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: priv.prefix(32))
    }

    private static func takeU32(_ bytes: inout [UInt8]) -> UInt32 {
        guard bytes.count >= 4 else { return 0 }
        let value = bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        bytes.removeFirst(4)
        return value
    }

    private static func takeString(_ bytes: inout [UInt8]) throws -> [UInt8] {
        let length = Int(takeU32(&bytes))
        guard bytes.count >= length else { throw SSHTunnelError.message("私钥被截断。") }
        let slice = Array(bytes.prefix(length))
        bytes.removeFirst(length)
        return slice
    }
}

struct SSHTunnelError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
    static func message(_ text: String) -> SSHTunnelError { SSHTunnelError(message: text) }
}


/// 「只放行一次」的锁：超时和正常完成谁先到谁生效。
private final class TunnelOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
