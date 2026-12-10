import Foundation
import Network
import SwiftUI
import UIKit

/// Site favicons / search-engine logos. Fetches each site's own icons only (HTML link rel + /favicon.ico).
/// Never uses third-party icon CDNs. Downloads go through the current in-app proxy when one is selected.
@MainActor
final class FaviconStore: ObservableObject {
    @Published private(set) var revision = 0

    private var memory: [String: UIImage] = [:]
    private var inflight: Set<String> = []
    private let folder: URL

    init() {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("Favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        purgeBrandedHostCaches()
    }

    /// Drop auto-fetched favicons for hosts that ship a built-in brand mark.
    private func purgeBrandedHostCaches() {
        for host in BrandLogo.brandedHosts {
            let key = Self.normalizeHost(host)
            try? FileManager.default.removeItem(at: fileURL(for: key))
            memory[key] = nil
        }
        // Also clear common aliases that normalize differently before www strip edge cases.
        for alias in ["www.bing.com", "bing.com", "cn.bing.com"] {
            let key = Self.normalizeHost(alias)
            try? FileManager.default.removeItem(at: fileURL(for: key))
            memory[key] = nil
        }
    }

    func image(forHost host: String) -> UIImage? {
        let key = Self.normalizeHost(host)
        guard !key.isEmpty else { return nil }
        // Built-in brand marks always beat a cached site favicon (Bing's favicon is a magnifier).
        if let brand = BrandLogo.image(forHost: key) {
            return brand
        }
        if let cached = memory[key] { return cached }
        let url = fileURL(for: key)
        guard FileManager.default.fileExists(atPath: url.path),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        memory[key] = image
        return image
    }

    func image(forURLString urlString: String) -> UIImage? {
        guard let host = URL(string: urlString)?.host else { return nil }
        return image(forHost: host)
    }

    func letter(forURLString urlString: String, title: String = "") -> String {
        let host = URL(string: urlString)?.host ?? title
        let cleaned = host.replacingOccurrences(of: "www.", with: "", options: .caseInsensitive)
        return String(cleaned.prefix(1)).uppercased()
    }

    /// Persist a user-picked logo for a host (search engine or shortcut).
    @discardableResult
    func setCustomImage(_ image: UIImage, forHost host: String) -> Bool {
        let key = Self.normalizeHost(host)
        guard !key.isEmpty else { return false }
        let resized = Self.resize(image, maxSide: 128)
        guard let data = resized.pngData() else { return false }
        do {
            try data.write(to: fileURL(for: key), options: .atomic)
            memory[key] = resized
            revision += 1
            return true
        } catch {
            return false
        }
    }

    func clearImage(forHost host: String) {
        let key = Self.normalizeHost(host)
        guard !key.isEmpty else { return }
        try? FileManager.default.removeItem(at: fileURL(for: key))
        memory[key] = nil
        revision += 1
    }

    /// Fetch and cache favicon when missing. No-op if proxy is required but not ready.
    func ensureFavicon(
        forURLString urlString: String,
        proxySpec: BrowserProxySpec?,
        proxyExpected: Bool
    ) async {
        guard let pageURL = Self.siteURL(from: urlString),
              let host = pageURL.host else { return }
        let key = Self.normalizeHost(host)
        guard !key.isEmpty else { return }
        if image(forHost: key) != nil { return }
        if inflight.contains(key) { return }
        if proxyExpected && proxySpec == nil { return }

        inflight.insert(key)
        defer { inflight.remove(key) }

        let session = ProxyURLSession.make(spec: proxySpec)
        var candidates: [URL] = []

        if let htmlData = try? await ProxyURLSession.data(session: session, url: pageURL),
           let html = String(data: htmlData, encoding: .utf8)
            ?? String(data: htmlData, encoding: .isoLatin1) {
            candidates.append(contentsOf: Self.extractIconURLs(from: html, base: pageURL))
        }
        if let favicon = URL(string: "/favicon.ico", relativeTo: pageURL)?.absoluteURL {
            candidates.append(favicon)
        }

        var seen = Set<String>()
        for candidate in candidates {
            let abs = candidate.absoluteString
            if seen.contains(abs) { continue }
            seen.insert(abs)
            guard let data = try? await ProxyURLSession.data(session: session, url: candidate),
                  let image = UIImage(data: data),
                  image.size.width >= 8, image.size.height >= 8 else { continue }
            let resized = Self.resize(image, maxSide: 128)
            if let png = resized.pngData() {
                try? png.write(to: fileURL(for: key), options: .atomic)
                memory[key] = resized
                revision += 1
                return
            }
        }
    }

    func ensureSearchEngineLogo(
        _ engine: SearchEngineItem,
        proxySpec: BrowserProxySpec?,
        proxyExpected: Bool
    ) async {
        if engine.customLogoImage() != nil { return }
        guard let host = engine.logoHost else { return }
        await ensureFavicon(
            forURLString: "https://\(host)/",
            proxySpec: proxySpec,
            proxyExpected: proxyExpected
        )
    }

    private func fileURL(for key: String) -> URL {
        folder.appendingPathComponent("\(key).png")
    }

    nonisolated static func normalizeHost(_ host: String) -> String {
        host.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "www.", with: "")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
    }

    static func siteURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"), url.host != nil {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.path = "/"
            comps?.query = nil
            comps?.fragment = nil
            return comps?.url ?? url
        }
        if let url = URL(string: "https://\(trimmed)"), url.host != nil {
            return url
        }
        return nil
    }

    static func extractIconURLs(from html: String, base: URL) -> [URL] {
        let pattern = #"<link\b[^>]*>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        var scored: [(score: Int, url: URL)] = []
        regex.enumerateMatches(in: html, options: [], range: range) { match, _, _ in
            guard let match, let tagRange = Range(match.range, in: html) else { return }
            let tag = String(html[tagRange])
            let lower = tag.lowercased()
            guard lower.contains("rel=") else { return }
            let isApple = lower.contains("apple-touch-icon")
            let isIcon = lower.contains("icon")
            guard isApple || isIcon else { return }
            guard let href = firstAttr(tag, name: "href"),
                  let url = URL(string: href, relativeTo: base)?.absoluteURL else { return }
            var score = isApple ? 100 : 50
            if let sizes = firstAttr(tag, name: "sizes")?.lowercased(),
               let num = sizes.split(separator: "x").first.flatMap({ Int($0) }) {
                score += min(num, 256)
            }
            scored.append((score, url))
        }
        return scored.sorted { $0.score > $1.score }.map(\.url)
    }

    private static func firstAttr(_ tag: String, name: String) -> String? {
        let patterns = [
            "\(name)=\"([^\"]+)\"",
            "\(name)='([^']+)'",
            "\(name)=([^\\s>]+)"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..<tag.endIndex, in: tag)),
               match.numberOfRanges >= 2,
               let r = Range(match.range(at: 1), in: tag) {
                return String(tag[r])
            }
        }
        return nil
    }

    nonisolated static func resize(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let w = image.size.width
        let h = image.size.height
        let longest = max(w, h)
        guard longest > maxSide, longest > 0 else { return image }
        let scale = maxSide / longest
        let size = CGSize(width: max(1, w * scale), height: max(1, h * scale))
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

enum ProxyURLSession {
    static func make(spec: BrowserProxySpec?) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        config.httpMaximumConnectionsPerHost = 2
        config.proxyConfigurations = proxyConfigurations(from: spec)
        return URLSession(configuration: config)
    }

    static func data(session: URLSession, url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    static func proxyConfigurations(from spec: BrowserProxySpec?) -> [ProxyConfiguration] {
        guard let spec else { return [] }
        switch spec {
        case .localSocks(let port):
            guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return [] }
            let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: endpointPort)
            return [ProxyConfiguration(socksv5Proxy: endpoint)]
        case .remoteSocks(let host, let port, let username, let password):
            guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return [] }
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: endpointPort)
            let config = ProxyConfiguration(socksv5Proxy: endpoint)
            if !username.isEmpty {
                config.applyCredential(username: username, password: password)
            }
            return [config]
        case .httpConnect(let host, let port, let username, let password):
            guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return [] }
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: endpointPort)
            let config = ProxyConfiguration(httpCONNECTProxy: endpoint)
            if !username.isEmpty {
                config.applyCredential(username: username, password: password)
            }
            return [config]
        }
    }
}

struct SiteLogoView: View {
    let image: UIImage?
    let letter: String
    var size: CGFloat = 22
    var cornerRadius: CGFloat? = nil

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius ?? size * 0.28, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(width: size, height: size)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius ?? size * 0.28, style: .continuous))
            } else {
                Text(letter.isEmpty ? "?" : letter)
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}
