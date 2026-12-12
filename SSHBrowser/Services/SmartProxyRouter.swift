import Foundation
import Network

enum SmartRouteAction: String, Codable, CaseIterable, Identifiable {
    case direct
    case proxy

    var id: String { rawValue }
    var title: String {
        switch self {
        case .direct: return "直连"
        case .proxy: return "走 SSH"
        }
    }
}

struct SmartRouteRule: Identifiable, Codable, Equatable {
    var id: UUID
    var pattern: String
    var action: SmartRouteAction

    init(id: UUID = UUID(), pattern: String, action: SmartRouteAction) {
        self.id = id
        self.pattern = pattern
        self.action = action
    }
}

/// Local SOCKS5 that picks direct vs the SSH tunnel per hostname (SwitchyOmega-style).
final class SmartProxyRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var rules: [SmartRouteRule] = []
    private var defaultAction: SmartRouteAction = .direct
    /// Local SOCKS port opened by the SSH tunnel; nil when SSH is not connected.
    private var upstreamPort: UInt16?

    private(set) var port: UInt16?

    func update(rules: [SmartRouteRule], defaultAction: SmartRouteAction, upstreamPort: UInt16?) {
        lock.lock()
        self.rules = rules
        self.defaultAction = defaultAction
        self.upstreamPort = upstreamPort
        lock.unlock()
    }

    @discardableResult
    func start() throws -> UInt16 {
        stop()
        let parameters = NetworkTuning.listenerParameters()
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global(qos: .userInitiated))
            self?.accept(connection)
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
        if ready.wait(timeout: .now() + 2.5) == .timedOut {
            listener.cancel()
            throw SSHTunnelError.message("智能分流本地端口启动超时。")
        }
        if let failed = failure.get() { throw failed }
        guard let raw = listener.port?.rawValue else {
            throw SSHTunnelError.message("智能分流本地端口没有打开。")
        }
        lock.lock()
        self.listener = listener
        self.port = raw
        lock.unlock()
        return raw
    }

    func stop() {
        lock.lock()
        listener?.cancel()
        listener = nil
        port = nil
        let open = connections.values
        connections.removeAll()
        lock.unlock()
        open.forEach { $0.cancel() }
    }

    private func snapshot() -> ([SmartRouteRule], SmartRouteAction, UInt16?) {
        lock.lock()
        defer { lock.unlock() }
        return (rules, defaultAction, upstreamPort)
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        lock.lock()
        connections[id] = connection
        lock.unlock()
        Task {
            defer {
                lock.lock()
                connections[id] = nil
                lock.unlock()
            }
            do {
                // WebKit 会预先建立一些只连 TCP、不说话的空闲连接。
                // 没有超时的话它们会一直占着 Task 和连接表。
                let target = try await IOTimeout.seconds(10) {
                    try await SOCKS5Server.readRequest(connection)
                }
                let (rules, defaultAction, upstreamPort) = snapshot()
                let action = Self.resolve(host: target.host, rules: rules, defaultAction: defaultAction)
                switch action {
                case .direct:
                    try await Relay.pipeDirect(client: connection, host: target.host, port: target.port)
                case .proxy:
                    guard let upstreamPort else {
                        // Fail closed: never silently direct when a proxy rule matched.
                        // 回一个 SOCKS 失败码，浏览器会立即失败而不是等到超时。
                        await SOCKS5Server.reject(connection)
                        return
                    }
                    try await Relay.pipeViaSSH(
                        client: connection,
                        host: target.host,
                        port: target.port,
                        localSocksPort: upstreamPort
                    )
                }
            } catch {
                connection.cancel()
            }
        }
    }

    static func resolve(host: String, rules: [SmartRouteRule], defaultAction: SmartRouteAction) -> SmartRouteAction {
        let host = host.lowercased()
        for rule in rules {
            let pattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !pattern.isEmpty else { continue }
            if Self.host(host, matches: pattern) {
                return rule.action
            }
        }
        return defaultAction
    }

    static func host(_ host: String, matches pattern: String) -> Bool {
        if pattern.hasPrefix("*.") {
            let suffix = String(pattern.dropFirst(2))
            return host == suffix || host.hasSuffix("." + suffix)
        }
        if pattern.contains("/") {
            // Keep simple: treat as exact host text if user pastes CIDR-like text without implementing IP math.
            return host == pattern
        }
        return host == pattern || host.hasSuffix("." + pattern)
    }
}

private enum SOCKS5Server {
    static func readRequest(_ connection: NWConnection) async throws -> (host: String, port: Int) {
        let hello = try await NWIO.read(connection, 2)
        guard hello[0] == 5 else { throw SSHTunnelError.message("不是 SOCKS5。") }
        let methods = Int(hello[1])
        if methods > 0 { _ = try await NWIO.read(connection, methods) }
        try await NWIO.send(connection, Data([5, 0]))
        let head = try await NWIO.read(connection, 4)
        guard head[0] == 5, head[1] == 1 else { throw SSHTunnelError.message("只支持 CONNECT。") }
        let host: String
        switch head[3] {
        case 1:
            host = try await NWIO.read(connection, 4).map(String.init).joined(separator: ".")
        case 3:
            let length = Int(try await NWIO.read(connection, 1)[0])
            host = String(decoding: try await NWIO.read(connection, length), as: UTF8.self)
        case 4:
            let raw = try await NWIO.read(connection, 16)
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
        let portBytes = try await NWIO.read(connection, 2)
        let port = Int(portBytes[0]) << 8 | Int(portBytes[1])
        return (host, port)
    }

    /// 目标真的连上了，才回 SOCKS 成功。避免浏览器先开始 TLS、随后才收到失败。
    static func succeed(_ connection: NWConnection) async throws {
        try await NWIO.send(connection, Data([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]))
    }

    /// 回「general failure」，让浏览器立刻知道这条连接不可用。
    static func reject(_ connection: NWConnection) async {
        try? await NWIO.send(connection, Data([5, 1, 0, 1, 0, 0, 0, 0, 0, 0]))
        connection.cancel()
    }
}

/// 和 TunnelRace 同样的思路：给不支持取消的 `await` 加硬超时。
private enum IOTimeout {
    struct TimedOut: Error {}

    static func seconds<T>(_ seconds: TimeInterval, _ operation: @escaping () async throws -> T) async throws -> T {
        let once = IOOnce()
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
                continuation.resume(throwing: TimedOut())
            }
        }
    }
}

private enum Relay {
    static func pipeDirect(client: NWConnection, host: String, port: Int) async throws {
        guard port > 0, port <= 65535, let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw SSHTunnelError.message("目标端口无效。")
        }
        let remote = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: NetworkTuning.parameters())
        remote.start(queue: .global(qos: .userInitiated))
        do {
            try await NWIO.waitReady(remote)
            try await SOCKS5Server.succeed(client)
        } catch {
            await SOCKS5Server.reject(client)
            throw error
        }
        await NWIO.bridge(client, remote)
    }

    static func pipeViaSSH(client: NWConnection, host: String, port: Int, localSocksPort: UInt16) async throws {
        guard let localPort = NWEndpoint.Port(rawValue: localSocksPort) else {
            throw SSHTunnelError.message("SSH 本地 SOCKS 端口无效。")
        }
        let remote = NWConnection(host: "127.0.0.1", port: localPort, using: NetworkTuning.parameters())
        remote.start(queue: .global(qos: .userInitiated))
        do {
            try await NWIO.waitReady(remote)
            try await SOCKS5Client.connect(remote, host: host, port: port, username: "", password: "")
            try await SOCKS5Server.succeed(client)
        } catch {
            await SOCKS5Server.reject(client)
            throw error
        }
        await NWIO.bridge(client, remote)
    }
}

private enum SOCKS5Client {
    static func connect(_ connection: NWConnection, host: String, port: Int, username: String, password: String) async throws {
        guard !host.isEmpty, host.utf8.count <= 255 else {
            throw SSHTunnelError.message("目标域名无效。")
        }
        guard username.utf8.count <= 255, password.utf8.count <= 255 else {
            throw SSHTunnelError.message("SOCKS5 用户名或密码过长。")
        }
        if username.isEmpty {
            try await NWIO.send(connection, Data([5, 1, 0]))
            let choice = try await NWIO.read(connection, 2)
            guard choice[0] == 5, choice[1] == 0 else { throw SSHTunnelError.message("SOCKS5 握手失败。") }
        } else {
            try await NWIO.send(connection, Data([5, 1, 2]))
            let choice = try await NWIO.read(connection, 2)
            guard choice[0] == 5, choice[1] == 2 else { throw SSHTunnelError.message("SOCKS5 需要用户名密码。") }
            var auth = Data([1, UInt8(username.utf8.count)])
            auth.append(contentsOf: username.utf8)
            auth.append(UInt8(password.utf8.count))
            auth.append(contentsOf: password.utf8)
            try await NWIO.send(connection, auth)
            let authReply = try await NWIO.read(connection, 2)
            guard authReply[1] == 0 else { throw SSHTunnelError.message("SOCKS5 认证失败。") }
        }

        var request = Data([5, 1, 0, 3, UInt8(host.utf8.count)])
        request.append(contentsOf: host.utf8)
        request.append(UInt8((port >> 8) & 0xff))
        request.append(UInt8(port & 0xff))
        try await NWIO.send(connection, request)
        let reply = try await NWIO.read(connection, 4)
        guard reply[0] == 5, reply[1] == 0 else { throw SSHTunnelError.message("SOCKS5 连接目标失败。") }
        switch reply[3] {
        case 1: _ = try await NWIO.read(connection, 4 + 2)
        case 3:
            let len = Int(try await NWIO.read(connection, 1)[0])
            _ = try await NWIO.read(connection, len + 2)
        case 4: _ = try await NWIO.read(connection, 16 + 2)
        default: break
        }
    }
}

private enum NWIO {
    static func read(_ connection: NWConnection, _ count: Int) async throws -> Data {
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

    static func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    static func waitReady(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    connection.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                case .cancelled:
                    connection.stateUpdateHandler = nil
                    continuation.resume(throwing: SSHTunnelError.message("连接已取消。"))
                default:
                    break
                }
            }
        }
    }

    static func bridge(_ a: NWConnection, _ b: NWConnection) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                // 客户端方向结束：服务端不需要再等，直接收掉。
                await pump(from: a, to: b)
                b.cancel()
            }
            group.addTask {
                // 服务端方向结束：先给客户端发 FIN，让已排队的数据发完，
                // 否则下载大文件会在最后一段被截断。
                await pump(from: b, to: a)
                a.send(
                    content: nil,
                    contentContext: .defaultMessage,
                    isComplete: true,
                    completion: .contentProcessed { _ in }
                )
            }
            await group.waitForAll()
        }
        a.cancel()
        b.cancel()
    }

    private static func pump(from: NWConnection, to: NWConnection) async {
        while true {
            let (chunk, finished) = await receive(from)
            if let chunk, !chunk.isEmpty {
                let ok: Bool = await withCheckedContinuation { continuation in
                    to.send(content: chunk, completion: .contentProcessed { error in
                        continuation.resume(returning: error == nil)
                    })
                }
                if !ok { return }
            }
            if finished { return }
        }
    }

    /// 一次读取。`finished` 为真时，`chunk` 里可能还有最后一段数据。
    private static func receive(_ connection: NWConnection) async -> (chunk: Data?, finished: Bool) {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if error != nil {
                    continuation.resume(returning: (nil, true))
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: (data, isComplete))
                } else {
                    // 没有数据且没有报错，只可能是对端已经结束。
                    continuation.resume(returning: (nil, true))
                }
            }
        }
    }
}


/// 「只放行一次」的锁：超时和正常完成谁先到谁生效。
private final class IOOnce: @unchecked Sendable {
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
