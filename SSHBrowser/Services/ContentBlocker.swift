import Foundation
import SwiftUI
import WebKit

/// 内置的一键内容拦截。
///
/// 全部规则编译成 `WKContentRuleList`（和 Safari 内容拦截器同一套机制）后装进每个网页，
/// 不联网、不上传任何数据。规则只做两件事：拦截常见广告/追踪域名、把 http 升级成 https。
final class ContentBlocker: ObservableObject {
    static let adsIdentifier = "app.lan.sshbrowser.blocker.ads.v1"
    static let httpsIdentifier = "app.lan.sshbrowser.blocker.https.v1"

    /// 规则变化时递增，网页据此重新安装规则。
    @Published private(set) var revision = 0
    @Published private(set) var lastError: String?

    /// 一键拦截网页广告与追踪脚本。
    @Published var blockAds: Bool {
        didSet {
            defaults.set(blockAds, forKey: Keys.blockAds)
            bump()
        }
    }

    /// 能升级的 http 页面自动换成 https。
    @Published var httpsUpgrade: Bool {
        didSet {
            defaults.set(httpsUpgrade, forKey: Keys.httpsUpgrade)
            bump()
        }
    }

    private let defaults = UserDefaults.standard
    private let ruleStore = WKContentRuleListStore.default()
    private var adsList: WKContentRuleList?
    private var httpsList: WKContentRuleList?

    private enum Keys {
        static let blockAds = "lan.browser.blocker.ads"
        static let httpsUpgrade = "lan.browser.blocker.https"
    }

    init() {
        let defaults = UserDefaults.standard
        // 首次使用时默认开启：拦截广告和 HTTPS 优先都对用户更安全。
        if defaults.object(forKey: Keys.blockAds) == nil {
            defaults.set(true, forKey: Keys.blockAds)
        }
        if defaults.object(forKey: Keys.httpsUpgrade) == nil {
            defaults.set(true, forKey: Keys.httpsUpgrade)
        }
        blockAds = defaults.bool(forKey: Keys.blockAds)
        httpsUpgrade = defaults.bool(forKey: Keys.httpsUpgrade)
    }

    var isAnyEnabled: Bool { blockAds || httpsUpgrade }

    var summary: String {
        switch (blockAds, httpsUpgrade) {
        case (true, true): return "广告拦截 · HTTPS 优先"
        case (true, false): return "广告拦截已开启"
        case (false, true): return "HTTPS 优先已开启"
        case (false, false): return "未开启"
        }
    }

    /// 内置广告/追踪域名数量，用于设置页展示。
    static var adDomainCount: Int { adsDomains.count }

    func bump() {
        revision += 1
        Task { await ensureCompiled() }
    }

    /// 从磁盘缓存或即时编译，保证规则可用。
    @MainActor
    func ensureCompiled() async {
        guard blockAds || httpsUpgrade else { return }
        if blockAds, adsList == nil {
            adsList = await compile(identifier: Self.adsIdentifier, rules: Self.adsRules)
        }
        if httpsUpgrade, httpsList == nil {
            httpsList = await compile(identifier: Self.httpsIdentifier, rules: Self.httpsRules)
        }
    }

    /// 把已启用的规则装进网页。调用前请先清空旧规则（PluginStore 已负责）。
    @MainActor
    func apply(to controller: WKUserContentController) async {
        guard isAnyEnabled else { return }
        await ensureCompiled()
        if blockAds, let adsList {
            controller.add(adsList)
        }
        if httpsUpgrade, let httpsList {
            controller.add(httpsList)
        }
    }

    // MARK: - 规则编译

    @MainActor
    private func compile(identifier: String, rules: String) async -> WKContentRuleList? {
        guard let ruleStore else { return nil }
        if let cached = await lookup(identifier) { return cached }

        return await withCheckedContinuation { continuation in
            ruleStore.compileContentRuleList(
                forIdentifier: identifier,
                encodedContentRuleList: rules
            ) { list, error in
                if let error {
                    Task { @MainActor in
                        self.lastError = "内置规则编译失败：\(error.localizedDescription)"
                    }
                }
                continuation.resume(returning: list)
            }
        }
    }

    @MainActor
    private func lookup(_ identifier: String) async -> WKContentRuleList? {
        guard let ruleStore else { return nil }
        return await withCheckedContinuation { continuation in
            ruleStore.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
                continuation.resume(returning: list)
            }
        }
    }

    // MARK: - 规则内容

    /// 常见广告、联盟、统计与追踪域名。只拦资源，不改页面布局。
    static let adsDomains: [String] = [
        // Google 广告与统计
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "googletagservices.com",
        "googletagmanager.com",
        "google-analytics.com",
        "adservice.google.com",
        "2mdn.net",
        // 通用广告交易平台
        "adnxs.com",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "casalemedia.com",
        "adsrvr.org",
        "33across.com",
        "smartadserver.com",
        "teads.tv",
        "3lift.com",
        "sharethrough.com",
        "bidswitch.net",
        "adform.net",
        "amazon-adsystem.com",
        "moatads.com",
        "serving-sys.com",
        "flashtalking.com",
        "sizmek.com",
        // 内容推荐 / 原生广告
        "taboola.com",
        "outbrain.com",
        "revcontent.com",
        "zergnet.com",
        "mgid.com",
        "media.net",
        // 用户追踪
        "scorecardresearch.com",
        "quantserve.com",
        "bluekai.com",
        "demdex.net",
        "omtrdc.net",
        "everesttech.net",
        "krxd.net",
        "exelator.com",
        "adsymptotic.com",
        // 低质弹窗 / 联盟
        "popads.net",
        "propellerads.com",
        "adsterra.com",
        "juicyads.com",
        "exoclick.com",
        "trafficjunky.net",
        "onclckds.com",
        // 移动广告 SDK
        "adcolony.com",
        "applovin.com",
        "vungle.com",
        "chartboost.com",
        "inmobi.com",
        "tapjoy.com",
        // 国内常见的广告与统计
        "pos.baidu.com",
        "cpro.baidu.com",
        "hm.baidu.com",
        "union.baidu.com",
        "tanx.com",
        "alimama.com",
        "mmstat.com",
        "cnzz.com",
        "umeng.com",
        "gdt.qq.com"
    ]

    static var adsRules: String {
        // 注意：不能用 if-domain —— 它匹配的是「页面」域名，不是资源地址，
        // 结果是一条广告都拦不到。这里按资源 URL 的主机名匹配。
        let rules: [[String: Any]] = adsDomains.map { domain in
            let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
            return [
                "trigger": [
                    "url-filter": "^https?://([^/]+\\.)?" + escaped + "[:/]"
                ],
                "action": ["type": "block"]
            ]
        }
        return jsonString(rules)
    }

    static var httpsRules: String {
        // 只升级主文档。局域网地址（路由器后台、NAS、.local）不升级，
        // 否则这些只支持 http 的设备会直接打不开。
        let rules: [[String: Any]] = [
            [
                "trigger": [
                    "url-filter": "^http://",
                    "unless-top-url": [
                        "^http://localhost[:/]",
                        "^http://127\\.",
                        "^http://\\[::1\\]",
                        "^http://10\\.",
                        "^http://192\\.168\\.",
                        "^http://172\\.(1[6-9]|2[0-9]|3[01])\\.",
                        "^http://[^/]+\\.local[:/]"
                    ]
                ] as [String: Any],
                "action": ["type": "make-https"] as [String: Any]
            ]
        ]
        return jsonString(rules)
    }

    private static func jsonString(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }
}
