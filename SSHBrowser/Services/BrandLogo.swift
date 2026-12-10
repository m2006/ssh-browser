import Foundation
import UIKit

/// Built-in brand marks that must beat a site's own favicon when that favicon is misleading
/// (e.g. Bing's /favicon is a magnifying glass, not the Fluent "b" ribbon).
enum BrandLogo {
    /// Host → asset catalog name. Hosts are already normalized (no www.).
    private static let assetByHost: [String: String] = [
        "bing.com": "BrandBing",
        "cn.bing.com": "BrandBing"
    ]

    static func assetName(forHost host: String) -> String? {
        let key = FaviconStore.normalizeHost(host)
        if let direct = assetByHost[key] { return direct }
        // Subdomains of a known brand host (e.g. www already stripped).
        for (brandHost, name) in assetByHost where key == brandHost || key.hasSuffix("." + brandHost) {
            return name
        }
        return nil
    }

    static func image(forHost host: String) -> UIImage? {
        guard let name = assetName(forHost: host) else { return nil }
        return UIImage(named: name)
    }

    static var brandedHosts: Set<String> {
        Set(assetByHost.keys)
    }
}
