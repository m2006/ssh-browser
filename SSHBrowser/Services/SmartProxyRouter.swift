import Foundation
import Network

enum SmartRouteAction: String, Codable, CaseIterable, Identifiable {
    case direct
    case proxy

    var id: String { rawValue }
    var title: String {
        switch self {
        case .direct: return "直连"
        case .proxy: return "走代理"
        }
    }
}

enum SmartUpstreamKind: String, Codable, CaseIterable, Identifiable {
    case ssh
    case httpProxy
    case socks5Proxy

    var id: String { rawValue }
    var title: String {
        switch self {
        case .ssh: return "我的 SSH"
        case .httpProxy: return "HTTP 代理"
        case .socks5Proxy: return "SOCKS5 代理"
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

struct SmartUpstreamEndpoint: Equatable {
    var kind: SmartUpstreamKind
    var host: String
    var port: UInt16
    var username: String
    var password: String
    /// Local SOCKS opened by SSH tunnel; used when kind == .ssh.
    var localSocksPort: UInt16?
}

/// Local SOCKS5 that picks direct vs upstream proxy per hostname (SwitchyOmega-style).
final class SmartProxyRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var rules: [SmartRouteRule] = []
    private var defaultAction: SmartRouteAction = .direct
    private var upstream: SmartUpstreamEndpoint?

    private(set) var port: UInt16?

    func update(rules: [SmartRouteRule], defaultAction: SmartRouteAction, upstream: SmartUpstreamEndpoint?) {
        lock.lock()
        self.rules = rules
        self.defaultAction = defaultAction
        self.upstream = upstream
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
        if ready.wait(timeout: .now() + 5) == .timedOut {
            listener.cancel()
            throw SSHTunnelError.message("智能切换本地端口启动超时。")
        }
        if let failed = failure.get() { throw failed }
        guard let raw = listener.port?.rawValue else {
            throw SSHTunnelError.message("智能切换本地端口没有打开。")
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

    private func snapshot() -> ([SmartRouteRule], SmartRouteAction, SmartUpstreamEndpoint?) {
        lock.lock()
        defer { lock.unlock() }
        return (rules, defaultAction, upstream)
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
                let target = try await SOCKS5Server.handshake(connection)
                let (rules, defaultAction, upstream) = snapshot()
                let action = Self.resolve(host: target.host, rules: rules, defaultAction: defaultAction)
                switch action {
                case .direct:
                    try await Relay.pipeDirect(client: connection, host: target.host, port: target.port)
                case .proxy:
                    guard let upstream else {
                        // Fail closed: never silently direct when a proxy rule matched.
                        connection.cancel()
                        return
                    }
                    try await Relay.pipeViaUpstream(client: connection, host: target.host, port: target.port, upstream: upstream)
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
    static func handshake(_ connection: NWConnection) async throws -> (host: String, port: Int) {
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
        try await NWIO.send(connection, Data([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]))
        return (host, port)
    }
}

private enum Relay {
    static func pipeDirect(client: NWConnection, host: String, port: Int) async throws {
        guard port > 0, port <= 65535, let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw SSHTunnelError.message("目标端口无效。")
        }
        let remote = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: NetworkTuning.parameters())
        remote.start(queue: .global(qos: .userInitiated))
        try await NWIO.waitReady(remote)
        await NWIO.bridge(client, remote)
    }

    static func pipeViaUpstream(client: NWConnection, host: String, port: Int, upstream: SmartUpstreamEndpoint) async throws {
        switch upstream.kind {
        case .ssh:
            guard let local = upstream.localSocksPort,
                  let localPort = NWEndpoint.Port(rawValue: local) else {
                throw SSHTunnelError.message("SSH 本地 SOCKS 还没就绪。")
            }
            let remote = NWConnection(host: "127.0.0.1", port: localPort, using: NetworkTuning.parameters())
            remote.start(queue: .global(qos: .userInitiated))
            try await NWIO.waitReady(remote)
            try await SOCKS5Client.connect(remote, host: host, port: port, username: "", password: "")
            await NWIO.bridge(client, remote)
        case .socks5Proxy:
            guard let upstreamPort = NWEndpoint.Port(rawValue: upstream.port) else {
                throw SSHTunnelError.message("SOCKS5 端口无效。")
            }
            let remote = NWConnection(
                host: NWEndpoint.Host(upstream.host),
                port: upstreamPort,
                using: NetworkTuning.parameters()
            )
            remote.start(queue: .global(qos: .userInitiated))
            try await NWIO.waitReady(remote)
            try await SOCKS5Client.connect(remote, host: host, port: port, username: upstream.username, password: upstream.password)
            await NWIO.bridge(client, remote)
        case .httpProxy:
            guard let upstreamPort = NWEndpoint.Port(rawValue: upstream.port) else {
                throw SSHTunnelError.message("HTTP 代理端口无效。")
            }
            let remote = NWConnection(
                host: NWEndpoint.Host(upstream.host),
                port: upstreamPort,
                using: NetworkTuning.parameters()
            )
            remote.start(queue: .global(qos: .userInitiated))
            try await NWIO.waitReady(remote)
            try await HTTPConnectClient.connect(remote, host: host, port: port, username: upstream.username, password: upstream.password)
            await NWIO.bridge(client, remote)
        }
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

private enum HTTPConnectClient {
    static func connect(_ connection: NWConnection, host: String, port: Int, username: String, password: String) async throws {
        var request = "CONNECT \(host):\(port) HTTP/1.1\r\nHost: \(host):\(port)\r\nProxy-Connection: keep-alive\r\n"
        if !username.isEmpty {
            let token = Data("\(username):\(password)".utf8).base64EncodedString()
            request += "Proxy-Authorization: Basic \(token)\r\n"
        }
        request += "\r\n"
        try await NWIO.send(connection, Data(request.utf8))
        var collected = Data()
        while true {
            let chunk = try await NWIO.readSome(connection, max: 1024)
            collected.append(chunk)
            if let range = collected.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: collected.subdata(in: collected.startIndex..<range.lowerBound), as: UTF8.self)
                guard head.split(separator: " ").dropFirst().first?.hasPrefix("2") == true else {
                    throw SSHTunnelError.message("HTTP CONNECT 被拒绝。")
                }
                return
            }
            if collected.count > 8192 {
                throw SSHTunnelError.message("HTTP CONNECT 响应过长。")
            }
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

    static func readSome(_ connection: NWConnection, max: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: max) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(throwing: SSHTunnelError.message("连接中断。"))
                } else {
                    continuation.resume(throwing: SSHTunnelError.message("连接中断。"))
                }
            }
        }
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
