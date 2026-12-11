import Foundation
import Network

/// 统一调整本地转发和上游连接的 TCP 参数。
///
/// Network.framework 的默认参数对代理转发并不理想：
/// - 不显式关闭 Nagle 时，小包会被合并，网页首屏和交互明显变慢；
/// - 连接阶段没有明确上限，目标不可达时可能挂很久；
/// - 没有 keepalive 时，NAT / 运营商回收空闲连接后，本地看起来还「连着」。
enum NetworkTuning {
    static func tcpOptions(connectTimeout: Int = 12, keepalive: Bool = true) -> NWProtocolTCP.Options {
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        options.connectionTimeout = connectTimeout
        options.enableKeepalive = keepalive
        options.keepaliveIdle = 30
        options.keepaliveInterval = 10
        options.keepaliveCount = 3
        return options
    }

    /// 出站连接：上游代理、直连目标站点。
    static func parameters(connectTimeout: Int = 12, keepalive: Bool = true) -> NWParameters {
        let parameters = NWParameters(tls: nil, tcp: tcpOptions(connectTimeout: connectTimeout, keepalive: keepalive))
        parameters.allowLocalEndpointReuse = true
        // 系统如果配置了 HTTP 代理 / PAC，也不要让它偷偷接管我们自己的转发连接。
        parameters.preferNoProxies = true
        return parameters
    }

    /// 本地监听器：只监听 127.0.0.1，让 WKWebView 能快速连进来。
    static func listenerParameters(connectTimeout: Int = 12) -> NWParameters {
        let parameters = parameters(connectTimeout: connectTimeout)
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        return parameters
    }
}
