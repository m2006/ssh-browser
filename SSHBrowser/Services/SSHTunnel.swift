import Citadel
import Crypto
import Foundation
import Network
import NIO
import NIOSSH

enum RouteMode: String, Codable, CaseIterable, Identifiable {
    case direct
    case ssh
    case httpProxy
    case socks5Proxy
    case smart

    var id: String { rawValue }

    var title: String {
        switch self {
        case .direct: return "直连"
        case .ssh: return "我的 SSH"
        case .httpProxy: return "HTTP 代理"
        case .socks5Proxy: return "SOCKS5 代理"
        case .smart: return "智能切换"
        }
    }

    var detail: String {
        switch self {
        case .direct: return "网页直接走手机网络打开。"
        case .ssh: return "网页先到你自己的 SSH 服务器，再由它去打开目标网站。这不是系统 VPN。"
        case .httpProxy: return "网页经你自己的 HTTP CONNECT 代理服务器打开。不要填公共订阅，只填你自己的主机。"
        case .socks5Proxy: return "网页经你自己的 SOCKS5 代理服务器打开。不要填公共订阅，只填你自己的主机。"
        case .smart: return "按域名规则自动选直连或走你配置的代理。WKWebView 不能按请求分流，所以应用内用本地 SOCKS 转发做规则判断。按规则应走代理但代理未就绪时不会偷偷直连。"
        }
    }

    var needsProxyConfig: Bool {
        self != .direct
    }
}

/// What WKWebView should use for `proxyConfigurations`.
enum BrowserProxySpec: Equatable {
    case localSocks(UInt16)
    case remoteSocks(host: String, port: UInt16, username: String, password: String)
    case httpConnect(host: String, port: UInt16, username: String, password: String)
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
            cancelReconnect()
            hadConnection = false
            persist()
            refreshStatusForCurrentMode()
            apply()
        }
    }

    // SSH
    @Published var host = ""
    @Published var portText = "22"
    @Published var username = ""
    @Published var password = ""
    @Published var privateKey = ""

    // HTTP CONNECT proxy
    @Published var httpHost = ""
    @Published var httpPortText = "8080"
    @Published var httpUsername = ""
    @Published var httpPassword = ""

    // External SOCKS5 proxy
    @Published var socks5Host = ""
    @Published var socks5PortText = "1080"
    @Published var socks5Username = ""
    @Published var socks5Password = ""

    // Smart switch
    @Published var smartDefaultAction: SmartRouteAction = .direct
    @Published var smartUpstreamKind: SmartUpstreamKind = .ssh
    @Published var smartRules: [SmartRouteRule] = []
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

    init(gate: RouteGate = RouteGate()) {
        self.gate = gate
        mode = RouteMode(rawValue: UserDefaults.standard.string(forKey: "lan.browser.route.mode") ?? "") ?? .ssh
        if UserDefaults.standard.object(forKey: "lan.browser.route.autoReconnect") == nil {
            autoReconnect = true
        } else {
            autoReconnect = UserDefaults.standard.bool(forKey: "lan.browser.route.autoReconnect")
        }
        host = UserDefaults.standard.string(forKey: "lan.browser.ssh.host") ?? ""
        portText = UserDefaults.standard.string(forKey: "lan.browser.ssh.port") ?? "22"
        username = UserDefaults.standard.string(forKey: "lan.browser.ssh.user") ?? ""
        password = KeychainStore.load(account: "ssh-password") ?? ""
        privateKey = KeychainStore.load(account: "ssh-key") ?? ""

        httpHost = UserDefaults.standard.string(forKey: "lan.browser.http.host") ?? ""
        httpPortText = UserDefaults.standard.string(forKey: "lan.browser.http.port") ?? "8080"
        httpUsername = UserDefaults.standard.string(forKey: "lan.browser.http.user") ?? ""
        httpPassword = KeychainStore.load(account: "http-proxy-password") ?? ""

        socks5Host = UserDefaults.standard.string(forKey: "lan.browser.socks5.host") ?? ""
        socks5PortText = UserDefaults.standard.string(forKey: "lan.browser.socks5.port") ?? "1080"
        socks5Username = UserDefaults.standard.string(forKey: "lan.browser.socks5.user") ?? ""
        socks5Password = KeychainStore.load(account: "socks5-proxy-password") ?? ""

        if let raw = UserDefaults.standard.string(forKey: "lan.browser.smart.default"),
           let action = SmartRouteAction(rawValue: raw) {
            smartDefaultAction = action
        }
        if let raw = UserDefaults.standard.string(forKey: "lan.browser.smart.upstream"),
           let kind = SmartUpstreamKind(rawValue: raw) {
            smartUpstreamKind = kind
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
    }

    var modeSummary: String { mode.title }

    var httpConfigured: Bool {
        !httpHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && UInt16(httpPortText.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
    }

    var socks5Configured: Bool {
        !socks5Host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && UInt16(socks5PortText.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
    }

    /// Fail-closed: selected proxy must be ready before any page load.
    var proxyReady: Bool {
        switch mode {
        case .direct:
            return true
        case .ssh:
            return socksPort != nil
        case .httpProxy:
            return httpConfigured
        case .socks5Proxy:
            return socks5Configured
        case .smart:
            guard smartPort != nil else { return false }
            if smartDefaultAction == .proxy || smartRules.contains(where: { $0.action == .proxy }) {
                return smartUpstreamReady
            }
            return true
        }
    }

    var smartUpstreamReady: Bool {
        switch smartUpstreamKind {
        case .ssh:
            return socksPort != nil
        case .httpProxy:
            return httpConfigured
        case .socks5Proxy:
            return socks5Configured
        }
    }

    var proxyExpected: Bool { mode.needsProxyConfig }

    var activeProxySpec: BrowserProxySpec? {
        switch mode {
        case .direct:
            return nil
        case .ssh:
            guard let socksPort else { return nil }
            return .localSocks(socksPort)
        case .httpProxy:
            guard httpConfigured,
                  let port = UInt16(httpPortText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            return .httpConnect(
                host: httpHost.trimmingCharacters(in: .whitespacesAndNewlines),
                port: port,
                username: httpUsername.trimmingCharacters(in: .whitespacesAndNewlines),
                password: httpPassword
            )
        case .socks5Proxy:
            guard socks5Configured,
                  let port = UInt16(socks5PortText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            return .remoteSocks(
                host: socks5Host.trimmingCharacters(in: .whitespacesAndNewlines),
                port: port,
                username: socks5Username.trimmingCharacters(in: .whitespacesAndNewlines),
                password: socks5Password
            )
        case .smart:
            guard let smartPort else { return nil }
            return .localSocks(smartPort)
        }
    }

    var blockedReason: String {
        switch mode {
        case .direct:
            return ""
        case .ssh:
            return "打开设置 → 代理，填写你自己的 SSH 服务器并连接。选了「我的 SSH」时不会直连目标网站。"
        case .httpProxy:
            return "打开设置 → 代理，填写你自己的 HTTP 代理主机和端口。没配好时不会直连目标网站。"
        case .socks5Proxy:
            return "打开设置 → 代理，填写你自己的 SOCKS5 代理主机和端口。没配好时不会直连目标网站。"
        case .smart:
            if smartPort == nil {
                return "智能切换本地转发还没启动。打开设置 → 代理检查规则，或稍后再试。"
            }
            return "智能切换需要代理线路，但当前线路还没就绪。按规则应走代理时不会偷偷直连。请先配好并连接「\(smartUpstreamKind.title)」。"
        }
    }

    var canAutoConnect: Bool {
        let wantsSSH = mode == .ssh || (mode == .smart && smartUpstreamKind == .ssh)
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
        status = "正在自动连接…"
        await connect(automatic: true)
    }

    /// 从后台回到前台：之前连过、但连接已掉时，自动恢复一次。
    func resumeIfNeeded() async {
        guard modeWantsSSH, hadConnection, socksPort == nil, !isConnecting, !suppressAutoConnect else {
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
        // 手动连接时顺手取消排队中的自动重连；如果是自动重连任务本身，
        // 它已经先把 reconnectTask 置空，这里不会误取消自己。
        reconnectTask?.cancel()
        reconnectTask = nil
        stopHealthMonitor()
        if !automatic {
            suppressAutoConnect = false
        }
        isConnecting = true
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
            socksPort = local
            hadConnection = true
            reconnectAttempt = 0
            try? KeychainStore.save(password, account: "ssh-password")
            try? KeychainStore.save(privateKey, account: "ssh-key")
            hostKeyFingerprint = SSHTunnel.storedFingerprint(for: host.trimmingCharacters(in: .whitespacesAndNewlines))
            persist()
            status = automatic ? "已自动连上，本地 SOCKS \(local)" : "已连上，本地 SOCKS \(local)"
            apply()
            startHealthMonitor()
        } catch {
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
        cancelReconnect()
        tunnel.stop()
        socksPort = nil
        status = "已断开"
        apply()
    }

    // MARK: - 掉线与自动恢复

    private var modeWantsSSH: Bool {
        mode == .ssh || (mode == .smart && smartUpstreamKind == .ssh)
    }

    /// SSH 在后台被系统或网络回收时，清理死端口并进入退避重连。
    private func handleTunnelDrop() {
        guard modeWantsSSH else { return }
        guard socksPort != nil else { return }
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
        guard reconnectAttempt < 6 else {
            status = "自动重连失败，请检查代理设置后手动连接"
            return
        }
        let delays: [Double] = [1, 2, 4, 8, 15, 30]
        let delay = delays[min(reconnectAttempt, delays.count - 1)]
        reconnectAttempt += 1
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
    private func startHealthMonitor() {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.socksPort != nil else { continue }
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

    func saveExternalProxySecrets() {
        try? KeychainStore.save(httpPassword, account: "http-proxy-password")
        try? KeychainStore.save(socks5Password, account: "socks5-proxy-password")
        persist()
        refreshStatusForCurrentMode()
        apply()
    }

    func refreshStatusForCurrentMode() {
        switch mode {
        case .direct:
            status = "直连 · 走手机网络"
        case .ssh:
            if let socksPort {
                status = "已连上，本地 SOCKS \(socksPort)"
            } else if isConnecting {
                // keep connecting text
            } else if status.hasPrefix("连接失败") || status.hasPrefix("自动连接失败") || status == "已断开" {
                // keep
            } else {
                status = "未连接"
            }
        case .httpProxy:
            status = httpConfigured
                ? "HTTP 代理已配置 · \(httpHost.trimmingCharacters(in: .whitespacesAndNewlines)):\(httpPortText)"
                : "HTTP 代理未配置完整"
        case .socks5Proxy:
            status = socks5Configured
                ? "SOCKS5 代理已配置 · \(socks5Host.trimmingCharacters(in: .whitespacesAndNewlines)):\(socks5PortText)"
                : "SOCKS5 代理未配置完整"
        case .smart:
            if let smartPort {
                let up = smartUpstreamReady ? smartUpstreamKind.title : "\(smartUpstreamKind.title)·未就绪"
                status = "智能切换 · 本地 SOCKS \(smartPort) · 默认\(smartDefaultAction.title) · 代理线路 \(up) · \(smartRules.count) 条规则"
            } else {
                status = "智能切换未启动"
            }
        }
    }

    func saveSmartSettings() {
        persist()
        refreshStatusForCurrentMode()
        apply()
    }

    func addSmartRule(pattern: String, action: SmartRouteAction) {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        smartRules.append(SmartRouteRule(pattern: trimmed, action: action))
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

    private func persist() {
        defaults.set(mode.rawValue, forKey: "lan.browser.route.mode")
        defaults.set(host, forKey: "lan.browser.ssh.host")
        defaults.set(portText, forKey: "lan.browser.ssh.port")
        defaults.set(username, forKey: "lan.browser.ssh.user")
        defaults.set(httpHost, forKey: "lan.browser.http.host")
        defaults.set(httpPortText, forKey: "lan.browser.http.port")
        defaults.set(httpUsername, forKey: "lan.browser.http.user")
        defaults.set(socks5Host, forKey: "lan.browser.socks5.host")
        defaults.set(socks5PortText, forKey: "lan.browser.socks5.port")
        defaults.set(socks5Username, forKey: "lan.browser.socks5.user")
        defaults.set(smartDefaultAction.rawValue, forKey: "lan.browser.smart.default")
        defaults.set(smartUpstreamKind.rawValue, forKey: "lan.browser.smart.upstream")
        if let data = try? JSONEncoder().encode(smartRules) {
            defaults.set(data, forKey: "lan.browser.smart.rules")
        }
    }

    private func apply() {
        gate.update(mode: mode, port: mode == .ssh ? socksPort : nil)
        syncSmartRouter()
        objectWillChange.send()
    }

    private func syncSmartRouter() {
        guard mode == .smart else {
            smartRouter.stop()
            smartPort = nil
            return
        }
        let upstream: SmartUpstreamEndpoint?
        switch smartUpstreamKind {
        case .ssh:
            upstream = SmartUpstreamEndpoint(
                kind: .ssh,
                host: host,
                port: UInt16(portText) ?? 22,
                username: username,
                password: password,
                localSocksPort: socksPort
            )
        case .httpProxy:
            guard httpConfigured, let port = UInt16(httpPortText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                upstream = nil
                break
            }
            upstream = SmartUpstreamEndpoint(
                kind: .httpProxy,
                host: httpHost.trimmingCharacters(in: .whitespacesAndNewlines),
                port: port,
                username: httpUsername.trimmingCharacters(in: .whitespacesAndNewlines),
                password: httpPassword,
                localSocksPort: nil
            )
        case .socks5Proxy:
            guard socks5Configured, let port = UInt16(socks5PortText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                upstream = nil
                break
            }
            upstream = SmartUpstreamEndpoint(
                kind: .socks5Proxy,
                host: socks5Host.trimmingCharacters(in: .whitespacesAndNewlines),
                port: port,
                username: socks5Username.trimmingCharacters(in: .whitespacesAndNewlines),
                password: socks5Password,
                localSocksPort: nil
            )
        }
        smartRouter.update(rules: smartRules, defaultAction: smartDefaultAction, upstream: upstream)
        if smartPort == nil {
            do {
                smartPort = try smartRouter.start()
            } catch {
                smartPort = nil
                status = "智能切换启动失败：\(error.localizedDescription)"
            }
        } else {
            // Keep listener; only rules/upstream were updated above.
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
        let settings = SSHClientSettings(
            host: host,
            port: port,
            authenticationMethod: { auth },
            // 不再无条件信任：首次记录指纹，之后必须一致，避免中间人冒充。
            hostKeyValidator: .custom(TOFUHostKeyValidator(host: host))
        )
        let ssh = try await SSHClient.connect(to: settings)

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
        if ready.wait(timeout: .now() + 5) == .timedOut {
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
                let target = try await SOCKS5.handshake(connection)
                try await openTunnel(target: target, connection: connection, ssh: ssh)
            } catch {
                connection.cancel()
            }
            lock.lock()
            connections[id] = nil
            lock.unlock()
        }
    }

    private func openTunnel(target: (String, Int), connection: NWConnection, ssh: SSHClient) async throws {
        let pipe = TunnelBridge(connection: connection)
        let origin = try SocketAddress(ipAddress: "127.0.0.1", port: 0)
        let channel = try await ssh.createDirectTCPIPChannel(
            using: .init(targetHost: target.0, targetPort: target.1, originatorAddress: origin)
        ) { channel in
            channel.pipeline.addHandler(pipe)
        }
        pipe.startReading(channel: channel)
    }
}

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
    static func handshake(_ connection: NWConnection) async throws -> (String, Int) {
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
        try await send(connection, Data([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]))
        return (host, port)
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
