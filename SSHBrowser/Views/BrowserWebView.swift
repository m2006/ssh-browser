import Network
import SwiftUI
import UIKit
import WebKit
#if canImport(Translation)
import Translation
#endif

struct BrowserWebView: UIViewRepresentable {
    @EnvironmentObject private var plugins: PluginStore
    var tabID: UUID
    var proxySpec: BrowserProxySpec?
    var proxyExpected: Bool
    var desktopMode: Bool
    var isIncognito: Bool
    var wantsWebDark: Bool
    var forceWebDark: Bool
    var pluginRevision: Int
    var blocker: ContentBlocker
    var blockerRevision: Int
    var blockInsecureHTTP: Bool
    var httpsUpgrade: Bool
    var autoTranslate: Bool
    var command: BrowserCommand?
    var commandNonce: Int
    var pageCommand: AgentPageCommand?
    var onPageResult: (UUID, Any?, String?) -> Void
    var onEvent: (WebViewEvent) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(tabID: tabID, onEvent: onEvent)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isIncognito ? WKWebsiteDataStore.nonPersistent() : WKWebsiteDataStore.default()
        configuration.allowsInlineMediaPlayback = true
        Self.applyProxy(to: configuration.websiteDataStore, spec: proxySpec)

        let web = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.plugins = plugins
        context.coordinator.appliedPluginRevision = -1
        web.isOpaque = true
        web.backgroundColor = .systemBackground
        web.scrollView.backgroundColor = .systemBackground
        web.allowsBackForwardNavigationGestures = true
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        if desktopMode {
            web.customUserAgent = Coordinator.desktopUA
        }
        context.coordinator.attach(web)
        context.coordinator.appliedSpec = proxySpec
        context.coordinator.proxyExpected = proxyExpected
        context.coordinator.appliedNonce = -1 // force first command into updateUIView
        context.coordinator.desktopMode = desktopMode
        context.coordinator.wantsWebDark = wantsWebDark
        context.coordinator.forceWebDark = forceWebDark
        context.coordinator.blockInsecureHTTP = blockInsecureHTTP
        context.coordinator.httpsUpgrade = httpsUpgrade
        context.coordinator.autoTranslate = autoTranslate
        Self.applyWebAppearance(to: web, wantsDark: wantsWebDark)

        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.handleRefresh(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refresh
        context.coordinator.refreshControl = refresh
        Task {
            await plugins.applyToUserContentController(web.configuration.userContentController)
            await blocker.apply(to: web.configuration.userContentController)
        }
        context.coordinator.appliedPluginRevision = pluginRevision
        context.coordinator.appliedBlockerRevision = blockerRevision

        return web
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.tabID = tabID
        context.coordinator.onEvent = onEvent
        context.coordinator.proxyExpected = proxyExpected
        context.coordinator.plugins = plugins
        context.coordinator.blockInsecureHTTP = blockInsecureHTTP
        context.coordinator.httpsUpgrade = httpsUpgrade
        context.coordinator.autoTranslate = autoTranslate
        let pluginChanged = context.coordinator.appliedPluginRevision != pluginRevision
        let blockerChanged = context.coordinator.appliedBlockerRevision != blockerRevision
        if pluginChanged || blockerChanged {
            context.coordinator.appliedPluginRevision = pluginRevision
            context.coordinator.appliedBlockerRevision = blockerRevision
            Task {
                await plugins.applyToUserContentController(webView.configuration.userContentController)
                await blocker.apply(to: webView.configuration.userContentController)
            }
            if blockerChanged, webView.url != nil {
                // 规则只对新导航生效，切换后重新加载当前页。
                webView.reload()
            }
        }

        if context.coordinator.desktopMode != desktopMode {
            context.coordinator.desktopMode = desktopMode
            webView.customUserAgent = desktopMode ? Coordinator.desktopUA : nil
        }

        if context.coordinator.wantsWebDark != wantsWebDark || context.coordinator.forceWebDark != forceWebDark {
            context.coordinator.wantsWebDark = wantsWebDark
            context.coordinator.forceWebDark = forceWebDark
            Self.applyWebAppearance(to: webView, wantsDark: wantsWebDark)
            if webView.url != nil {
                Task { await context.coordinator.applyForceDarkIfNeeded(webView) }
            }
        }

        let specChanged = context.coordinator.appliedSpec != proxySpec
        if specChanged {
            context.coordinator.appliedSpec = proxySpec
            Self.applyProxy(to: webView.configuration.websiteDataStore, spec: proxySpec)
            if proxyExpected && proxySpec == nil {
                webView.stopLoading()
                // 页面已经显示出来时保留内容和 .ready 状态：
                // 顶栏只加一条「重连中」提示，不要在用户眼前把整页替换成错误页。
                if context.coordinator.lastPhase != .ready {
                    context.coordinator.emit(.phase(.failed("代理还没有就绪。")))
                }
                context.coordinator.emit(.loading(false, 0))
            } else if context.coordinator.appliedNonce == commandNonce, webView.url != nil {
                // Re-open current page through the new proxy without rebuilding the view.
                context.coordinator.emit(.phase(.loading))
                webView.reload()
            }
        }

        // 页面操作命令和普通 BrowserCommand 走不同的通道，不能共用同一个 nonce guard。
        if let pageCommand,
           pageCommand.tabID == tabID,
           context.coordinator.lastPageCommandID != pageCommand.id {
            context.coordinator.lastPageCommandID = pageCommand.id
            webView.evaluateJavaScript(pageCommand.script) { result, error in
                onPageResult(pageCommand.id, result, error?.localizedDescription)
            }
        }

        guard context.coordinator.appliedNonce != commandNonce else { return }
        context.coordinator.appliedNonce = commandNonce
        if let command {
            context.coordinator.handle(command, webView: webView)
        }
    }

    static func applyWebAppearance(to webView: WKWebView, wantsDark: Bool) {
        webView.overrideUserInterfaceStyle = wantsDark ? .dark : .unspecified
    }

    static func applyProxy(to store: WKWebsiteDataStore, spec: BrowserProxySpec?) {
        guard let spec else {
            store.proxyConfigurations = []
            return
        }
        switch spec {
        case .localSocks(let port):
            guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
                store.proxyConfigurations = []
                return
            }
            let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: endpointPort)
            store.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: endpoint)]
        }
    }

    enum WebViewEvent {
        case phase(WebPhase)
        case title(String)
        case url(URL)
        case loading(Bool, Double)
        case nav(canBack: Bool, canForward: Bool)
        case history(title: String, url: String)
        case download(DownloadItem)
        case toast(String, Bool)
        case translated(Bool)
        case snapshot(Data)
        case openURL(URL, newTab: Bool)
        case googleIdentity(email: String?, avatarDataURL: String?)
        case pageContext(title: String, url: URL?, text: String)
        case fastDownload(URL, String?, [String: String])
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        static let desktopUA =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        static let mobileUA =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

        var tabID: UUID
        var onEvent: (WebViewEvent) -> Void
        var appliedSpec: BrowserProxySpec?
        var lastPageCommandID: UUID?
        var lastPhase: WebPhase = .loading
        var appliedNonce = -1
        var appliedPluginRevision = -1
        var appliedBlockerRevision = -1
        weak var plugins: PluginStore?
        var proxyExpected = false
        var blockInsecureHTTP = false
        var httpsUpgrade = false
        var autoTranslate = false
        /// 同一标签页里每个主机只自动升级一次 http→https，避免重定向循环。
        var upgradedHosts: Set<String> = []
        var redirectCount = 0
        var fastDownloadHandled: Set<String> = []

        var suppressAutoTranslateOnce = false
        var desktopMode = false
        var wantsWebDark = false
        var forceWebDark = false
        weak var webView: WKWebView?
        weak var refreshControl: UIRefreshControl?

        private var progressObservation: NSKeyValueObservation?
        private var titleObservation: NSKeyValueObservation?
        private var urlObservation: NSKeyValueObservation?
        private var canBackObservation: NSKeyValueObservation?
        private var canForwardObservation: NSKeyValueObservation?
        private var loadingObservation: NSKeyValueObservation?
        private var lastProgressSent = 0.0
        private var lastProgressAt = Date.distantPast
        private var translationTask: Task<Void, Never>?
        private var warnedAutoTranslate = false

        private struct PendingDownload {
            let url: URL
            let name: String
            let source: String
        }

        private var pendingDownloads: [ObjectIdentifier: PendingDownload] = [:]

        init(tabID: UUID, onEvent: @escaping (WebViewEvent) -> Void) {
            self.tabID = tabID
            self.onEvent = onEvent
        }

        func attach(_ web: WKWebView) {
            webView = web
            progressObservation = web.observe(\.estimatedProgress, options: [.new]) { [weak self] web, _ in
                self?.emitProgress(web.isLoading, web.estimatedProgress)
            }
            titleObservation = web.observe(\.title, options: [.new]) { [weak self] web, _ in
                self?.emit(.title(web.title ?? ""))
            }
            urlObservation = web.observe(\.url, options: [.new]) { [weak self] web, _ in
                if let url = web.url { self?.emit(.url(url)) }
            }
            canBackObservation = web.observe(\.canGoBack, options: [.new]) { [weak self] web, _ in
                self?.emit(.nav(canBack: web.canGoBack, canForward: web.canGoForward))
            }
            canForwardObservation = web.observe(\.canGoForward, options: [.new]) { [weak self] web, _ in
                self?.emit(.nav(canBack: web.canGoBack, canForward: web.canGoForward))
            }
            loadingObservation = web.observe(\.isLoading, options: [.new]) { [weak self] web, _ in
                self?.emitProgress(web.isLoading, web.estimatedProgress)
            }
        }

        private func emitProgress(_ loading: Bool, _ progress: Double) {
            let now = Date()
            if loading, now.timeIntervalSince(lastProgressAt) < 0.08, abs(progress - lastProgressSent) < 0.03 {
                return
            }
            lastProgressAt = now
            lastProgressSent = progress
            emit(.loading(loading, progress))
        }

        func emit(_ event: WebViewEvent) {
            if case .phase(let phase) = event {
                lastPhase = phase
            }
            DispatchQueue.main.async { self.onEvent(event) }
        }

        @objc func handleRefresh(_ control: UIRefreshControl) {
            guard let webView else {
                control.endRefreshing()
                return
            }
            if proxyExpected && appliedSpec == nil {
                control.endRefreshing()
                emit(.phase(.failed("代理还没有就绪。")))
                return
            }
            webView.reload()
        }

        func handle(_ command: BrowserCommand, webView: WKWebView) {
            switch command {
            case .load(let url):
                if proxyExpected && appliedSpec == nil {
                    emit(.phase(.failed("代理还没有就绪。")))
                    emit(.loading(false, 0))
                    return
                }
                emit(.phase(.loading))
                emit(.translated(false))
                webView.load(URLRequest(url: url))
            case .reload:
                if proxyExpected && appliedSpec == nil {
                    emit(.phase(.failed("代理还没有就绪。")))
                    emit(.loading(false, 0))
                    return
                }
                emit(.phase(.loading))
                webView.reload()
            case .stop:
                webView.stopLoading()
                emit(.loading(false, webView.estimatedProgress))
                emit(.phase(.ready))
            case .goBack:
                guard !proxyExpected || appliedSpec != nil else { return }
                if webView.canGoBack { webView.goBack() }
            case .goForward:
                guard !proxyExpected || appliedSpec != nil else { return }
                if webView.canGoForward { webView.goForward() }
            case .find(let text, let backwards):
                Task { @MainActor in
                    let config = WKFindConfiguration()
                    config.caseSensitive = false
                    config.wraps = true
                    config.backwards = backwards
                    _ = try? await webView.find(text, configuration: config)
                }
            case .clearFind:
                Task { @MainActor in
                    let config = WKFindConfiguration()
                    _ = try? await webView.find("", configuration: config)
                }
            case .translateToChinese:
                Task { await translatePage(webView) }
            case .restoreOriginal:
                Task { await restorePage(webView) }
            case .setDesktopMode(let enabled):
                desktopMode = enabled
                webView.customUserAgent = enabled ? Self.desktopUA : nil
                if proxyExpected && appliedSpec == nil {
                    emit(.phase(.failed("代理还没有就绪。")))
                    return
                }
                emit(.phase(.loading))
                webView.reload()
            case .takeSnapshot:
                captureSnapshot(webView)
            case .probeGoogleIdentity:
                Task { await probeGoogleIdentity(webView) }
            case .extractPageContext:
                Task { await extractPageContext(webView) }
            }
        }


        func applyForceDarkIfNeeded(_ webView: WKWebView) async {
            let js: String
            if wantsWebDark && forceWebDark {
                js = """
                (function(){
                  if (document.getElementById('lan-force-dark')) return true;
                  const style = document.createElement('style');
                  style.id = 'lan-force-dark';
                  style.textContent = `
                    html { background: #111 !important; }
                    html.lan-force-dark, html.lan-force-dark body {
                      background-color: #111 !important;
                      color: #e8e8e8 !important;
                    }
                    html.lan-force-dark {
                      filter: invert(1) hue-rotate(180deg);
                    }
                    html.lan-force-dark img,
                    html.lan-force-dark video,
                    html.lan-force-dark picture,
                    html.lan-force-dark canvas,
                    html.lan-force-dark svg,
                    html.lan-force-dark embed,
                    html.lan-force-dark object,
                    html.lan-force-dark iframe,
                    html.lan-force-dark [style*="background-image"] {
                      filter: invert(1) hue-rotate(180deg) !important;
                    }
                  `;
                  document.documentElement.classList.add('lan-force-dark');
                  document.documentElement.appendChild(style);
                  return true;
                })();
                """
            } else {
                js = """
                (function(){
                  const style = document.getElementById('lan-force-dark');
                  if (style) style.remove();
                  document.documentElement.classList.remove('lan-force-dark');
                  return true;
                })();
                """
            }
            _ = try? await webView.evaluateJavaScript(js)
        }


        private func extractPageContext(_ webView: WKWebView) async {
            let js = #"""
            (function(){
              try {
                const title = document.title || '';
                const url = location.href || '';
                let text = '';
                const root = document.body || document.documentElement;
                if (root) {
                  text = root.innerText || root.textContent || '';
                }
                text = String(text).split(String.fromCharCode(160)).join(' ');
                if (text.length > 14000) text = text.slice(0, 14000);
                return { title: title, url: url, text: text };
              } catch (e) {
                return { title: document.title || '', url: location.href || '', text: '' };
              }
            })();
            """#
            var title = webView.title ?? ""
            var url = webView.url
            var text = ""
            if let raw = try? await webView.evaluateJavaScript(js) as? [String: Any] {
                if let t = raw["title"] as? String, !t.isEmpty { title = t }
                if let u = raw["url"] as? String, let parsed = URL(string: u) { url = parsed }
                if let body = raw["text"] as? String { text = body }
            }
            emit(.pageContext(title: title, url: url, text: text))
        }

        private func probeGoogleIdentity(_ webView: WKWebView) async {
            guard let host = webView.url?.host?.lowercased(), host.contains("google.") || host.contains("youtube.") else { return }
            let result = await GoogleIdentityProbe.run(in: webView)
            emit(.googleIdentity(email: result.email, avatarDataURL: result.avatarDataURL))
        }

        private func captureSnapshot(_ webView: WKWebView) {
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(origin: .zero, size: CGSize(width: webView.bounds.width, height: min(webView.bounds.height, webView.bounds.width * 1.35)))
            webView.takeSnapshot(with: config) { [weak self] image, _ in
                guard let image, let data = image.jpegData(compressionQuality: 0.55) else { return }
                self?.emit(.snapshot(data))
            }
        }

        // MARK: - 整页翻译

        private struct PageLanguageInfo {
            var lang: String
            var cjkCount: Int
            var latinCount: Int
            var shouldTranslate: Bool
        }

        private func translatePage(_ webView: WKWebView) async {
            guard #available(iOS 26.0, *) else {
                emit(.toast("本机整页翻译需要 iOS 26 及以上。", false))
                return
            }
            await runTranslation(webView, automatic: false)
        }

        /// 打开外文页面时自动翻译。翻过一次的页面由 `.translated` 状态控制，不会重复触发。
        private func autoTranslateIfNeeded(_ webView: WKWebView) async {
            guard autoTranslate else { return }
            if suppressAutoTranslateOnce {
                suppressAutoTranslateOnce = false
                return
            }
            guard webView.url?.scheme?.lowercased().hasPrefix("http") == true else { return }
            guard #available(iOS 26.0, *) else { return }
            let info = await pageLanguageInfo(webView)
            guard info.shouldTranslate else { return }
            await runTranslation(webView, automatic: true)
        }

        private func pageLanguageInfo(_ webView: WKWebView) async -> PageLanguageInfo {
            let js = #"""
            (function(){
              const lang = ((document.documentElement && document.documentElement.getAttribute('lang')) || navigator.language || '').toLowerCase();
              const text = document.body ? (document.body.innerText || '') : '';
              const sample = text.slice(0, 800);
              const cjk = (sample.match(/[\u4e00-\u9fff]/g) || []).length;
              const latin = (sample.match(/[A-Za-z]/g) || []).length;
              return { lang: lang, cjk: cjk, latin: latin };
            })();
            """#
            let raw = (try? await webView.evaluateJavaScript(js)) as? [String: Any]
            let lang = raw?["lang"] as? String ?? ""
            let cjk = raw?["cjk"] as? Int ?? 0
            let latin = raw?["latin"] as? Int ?? 0
            let looksChinese = lang.hasPrefix("zh") || (latin > 0 && cjk > latin)
            let looksForeign = !lang.hasPrefix("zh") && (latin > 0 || (!lang.isEmpty && cjk > 0))
            return PageLanguageInfo(
                lang: lang,
                cjkCount: cjk,
                latinCount: latin,
                shouldTranslate: !looksChinese && looksForeign
            )
        }

        /// 页面 `<html lang>` 决定翻译源语言；识别不到时按英文处理。
        static func translationSource(for lang: String) -> String {
            let code = lang.split(separator: "-").first.map(String.init) ?? ""
            if code.isEmpty || code == "zh" { return "en" }
            return code
        }

        @available(iOS 26.0, *)
        private func runTranslation(_ webView: WKWebView, automatic: Bool) async {
            #if canImport(Translation)
            do {
                _ = try await webView.evaluateJavaScript(Self.translatorBootstrapJS)
                let info = await pageLanguageInfo(webView)
                let source = Self.translationSource(for: info.lang)
                let count = try await translateNewNodes(webView, source: source)
                guard count > 0 else {
                    if !automatic { emit(.toast("这一页没有可翻译的文字。", false)) }
                    return
                }
                emit(.translated(true))
                if !automatic { emit(.toast("已用本机翻译成中文", true)) }
                startTranslationWatcher(webView, source: source)
            } catch {
                // 失败时清掉这一轮标记，下次还能重新收集这些节点。
                _ = try? await webView.evaluateJavaScript("window.__lanReset ? window.__lanReset() : false")
                if !automatic {
                    emit(.toast("本机翻译失败：\(error.localizedDescription)。可先在系统设置里下载对应语言包。", false))
                } else if !warnedAutoTranslate {
                    warnedAutoTranslate = true
                    emit(.toast("自动翻译失败：\(error.localizedDescription)。可在系统设置里下载对应语言包。", false))
                }
            }
            #else
            if !automatic { emit(.toast("当前系统没有本机翻译框架。", false)) }
            #endif
        }

        /// 收集还没翻译过的文字，分批翻译并写回；返回实际写入的节点数。
        @available(iOS 26.0, *)
        @discardableResult
        private func translateNewNodes(_ webView: WKWebView, source: String) async throws -> Int {
            var total = 0
            // 先翻当前视口附近的一批，剩下交给后台补翻，避免大页面卡住。
            for _ in 0..<8 {
                let raw = try await webView.evaluateJavaScript("window.__lanCollect ? window.__lanCollect() : []")
                guard let items = raw as? [[String: Any]], !items.isEmpty else { break }
                let ids = items.compactMap { $0["id"] as? String }
                let texts = items.compactMap { $0["text"] as? String }
                guard ids.count == texts.count, !texts.isEmpty else { break }
                let translated = try await OfflineTranslator.translate(texts, sourceIdentifier: source)
                guard translated.count == ids.count else { break }
                var payload: [[String: String]] = []
                payload.reserveCapacity(ids.count)
                for (index, id) in ids.enumerated() {
                    payload.append(["id": id, "text": translated[index]])
                }
                let data = try JSONSerialization.data(withJSONObject: payload)
                let json = String(data: data, encoding: .utf8) ?? "[]"
                let applied = (try? await webView.evaluateJavaScript("window.__lanApply ? window.__lanApply(\(json)) : 0")) as? Int ?? 0
                total += applied
            }
            return total
        }

        /// 侧边栏、无限滚动等内容是后加载的，翻译后在短时间内持续补翻。
        @available(iOS 26.0, *)
        private func startTranslationWatcher(_ webView: WKWebView, source: String) {
            translationTask?.cancel()
            translationTask = Task { [weak self, weak webView] in
                guard let self, let webView else { return }
                for _ in 0..<60 {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if Task.isCancelled { return }
                    let more = (try? await webView.evaluateJavaScript("window.__lanHasMore ? window.__lanHasMore() : false")) as? Bool ?? false
                    if more {
                        _ = try? await self.translateNewNodes(webView, source: source)
                    }
                }
            }
        }

        private func stopTranslationWatcher() {
            translationTask?.cancel()
            translationTask = nil
        }

        private func restorePage(_ webView: WKWebView) async {
            suppressAutoTranslateOnce = true
            stopTranslationWatcher()
            emit(.translated(false))
            emit(.toast("已恢复原文", true))
            webView.reload()
        }

        /// 页面里安装一次翻译工具函数：按文本节点收集，逐个 id 写回，避免同一父元素下多个文本节点互相覆盖。
        static let translatorBootstrapJS = #"""
        (function(){
          if (window.__lanT && window.__lanCollect && window.__lanApply) { return true; }
          const state = window.__lanT || (window.__lanT = {
            seen: (typeof WeakSet === 'function') ? new WeakSet() : null,
            pending: {},
            nextId: 0
          });
          const SKIP_TAGS = ['SCRIPT','STYLE','NOSCRIPT','CODE','PRE','TEXTAREA','INPUT','SELECT','OPTION','CANVAS','SVG','IFRAME'];
          const SKIP_SELECTOR = '[data-lan-skip],script,style,noscript,code,pre,textarea,input,select,option,canvas,svg,[contenteditable=""],[contenteditable="true"]';
          function eligible(node) {
            if (!node || node.nodeType !== Node.TEXT_NODE) return false;
            const parent = node.parentElement;
            if (!parent) return false;
            if (SKIP_TAGS.indexOf(parent.tagName) >= 0) return false;
            if (parent.closest && parent.closest(SKIP_SELECTOR)) return false;
            const value = node.nodeValue;
            if (!value) return false;
            const text = value.replace(/\s+/g, ' ').trim();
            if (!text) return false;
            // 至少含一个拉丁字母才值得翻译，纯数字 / 符号 / 中文直接跳过。
            if (!/[A-Za-z\u00C0-\u024F\u0400-\u04FF]/.test(text)) return false;
            return true;
          }
          function bulkEligible(node) {
            return eligible(node) && !(state.seen && state.seen.has(node));
          }
          window.__lanCollect = function(max) {
            max = max || 200;
            const out = [];
            const root = document.body || document.documentElement;
            if (!root) return out;
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
              acceptNode: function(node) {
                return bulkEligible(node) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
              }
            });
            let node;
            while (out.length < max && (node = walker.nextNode())) {
              if (state.seen) state.seen.add(node);
              const id = 'n' + (state.nextId++);
              state.pending[id] = node;
              out.push({ id: id, text: node.nodeValue.replace(/\s+/g, ' ').trim() });
            }
            return out;
          };
          window.__lanApply = function(items) {
            let count = 0;
            for (let i = 0; i < items.length; i++) {
              const item = items[i];
              const node = state.pending[item.id];
              if (!node) continue;
              delete state.pending[item.id];
              if (!node.nodeValue) continue;
              const before = node.nodeValue;
              const lead = (before.match(/^\s*/) || [''])[0];
              const trail = (before.match(/\s*$/) || [''])[0];
              node.nodeValue = lead + item.text + trail;
              count++;
            }
            return count;
          };
          window.__lanReset = function() {
            state.seen = (typeof WeakSet === 'function') ? new WeakSet() : null;
            state.pending = {};
            return true;
          };
          window.__lanHasMore = function() {
            const root = document.body || document.documentElement;
            if (!root) return false;
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
              acceptNode: function(node) {
                return bulkEligible(node) ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_REJECT;
              }
            });
            return !!walker.nextNode();
          };
          return true;
        })();
        """#

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            stopTranslationWatcher()
            redirectCount = 0
            emit(.phase(.loading))
            emit(.translated(false))
        }

        func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            redirectCount += 1
            if redirectCount > 12 {
                webView.stopLoading()
                emit(.loading(false, 0))
                emit(.phase(.failed("这个网站重定向次数太多。可能是 Cookie 被拦截，或者线路异常。点下方清除网站数据后再试。")))
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            refreshControl?.endRefreshing()
            redirectCount = 0
            fastDownloadHandled.removeAll()
            emit(.phase(.ready))
            emit(.nav(canBack: webView.canGoBack, canForward: webView.canGoForward))
            if let url = webView.url {
                emit(.history(title: webView.title ?? url.host ?? "", url: url.absoluteString))
            }
            Task { await self.applyForceDarkIfNeeded(webView) }
            Task { await self.autoTranslateIfNeeded(webView) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.captureSnapshot(webView)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            refreshControl?.endRefreshing()
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                emit(.phase(.ready))
                emit(.loading(false, webView.estimatedProgress))
                return
            }
            emit(.phase(.failed(webFailure(error, proxyExpected: proxyExpected, proxyApplied: appliedSpec != nil))))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            refreshControl?.endRefreshing()
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                emit(.phase(.ready))
                emit(.loading(false, 0))
                return
            }
            emit(.phase(.failed(webFailure(error, proxyExpected: proxyExpected, proxyApplied: appliedSpec != nil))))
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            emit(.phase(.failed("网页进程停了。点重新打开再试一次。")))
        }

        // MARK: - 新窗口（target=_blank / window.open）

        /// window.open("") 之后再改 location 的弹窗：先留一个隐藏的 WKWebView 接住第一次导航。
        private var popupRelays: [WKWebView] = []

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            let url = navigationAction.request.url
            let scheme = url?.scheme?.lowercased() ?? ""
            if let url, scheme == "http" || scheme == "https" {
                openPopupOnce(url)
                return nil
            }
            // about:blank 或空地址：用同一个配置建一个不显示的网页，等它跳到真实地址再开新标签。
            let relay = WKWebView(frame: .zero, configuration: configuration)
            relay.navigationDelegate = self
            relay.uiDelegate = self
            popupRelays.append(relay)
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak relay] in
                guard let self, let relay else { return }
                self.popupRelays.removeAll { $0 === relay }
            }
            return relay
        }

        func webViewDidClose(_ webView: WKWebView) {
            popupRelays.removeAll { $0 === webView }
        }

        private var lastPopupURL: String?
        private var lastPopupAt = Date.distantPast

        /// 同一次点击可能同时触发 createWebViewWith 和目标框架为空的导航，1 秒内同一地址只开一次。
        private func openPopupOnce(_ url: URL) {
            let now = Date()
            if lastPopupURL == url.absoluteString, now.timeIntervalSince(lastPopupAt) < 1 {
                return
            }
            lastPopupURL = url.absoluteString
            lastPopupAt = now
            emit(.openURL(url, newTab: true))
        }

        private func isPopupRelay(_ webView: WKWebView) -> Bool {
            popupRelays.contains { $0 === webView }
        }

        // MARK: - 网页弹窗 alert / confirm / prompt

        private func presenter(for webView: WKWebView) -> UIViewController? {
            var top = webView.window?.rootViewController
            if top == nil {
                top = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap { $0.windows }
                    .first { $0.isKeyWindow }?.rootViewController
            }
            while let presented = top?.presentedViewController, !presented.isBeingDismissed {
                top = presented
            }
            return top
        }

        private func dialogTitle(for frame: WKFrameInfo) -> String {
            let host = frame.securityOrigin.host
            return host.isEmpty ? "网页提示" : host
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            guard let presenter = presenter(for: webView) else {
                completionHandler()
                return
            }
            let alert = UIAlertController(title: dialogTitle(for: frame), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
            presenter.present(alert, animated: true)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            guard let presenter = presenter(for: webView) else {
                completionHandler(false)
                return
            }
            let alert = UIAlertController(title: dialogTitle(for: frame), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler(true) })
            presenter.present(alert, animated: true)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            guard let presenter = presenter(for: webView) else {
                completionHandler(nil)
                return
            }
            let alert = UIAlertController(title: dialogTitle(for: frame), message: prompt, preferredStyle: .alert)
            alert.addTextField { field in field.text = defaultText }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: "好", style: .default) { [weak alert] _ in
                completionHandler(alert?.textFields?.first?.text ?? "")
            })
            presenter.present(alert, animated: true)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if isPopupRelay(webView) {
                let url = navigationAction.request.url
                let scheme = url?.scheme?.lowercased() ?? ""
                if let url, scheme == "http" || scheme == "https" {
                    popupRelays.removeAll { $0 === webView }
                    openPopupOnce(url)
                }
                decisionHandler(.cancel)
                return
            }
            // 有些 target=_blank 导航不会走 createWebViewWith，目标框架为空时按新标签打开。
            if navigationAction.targetFrame == nil,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                decisionHandler(.cancel)
                openPopupOnce(url)
                return
            }
            if httpsUpgrade,
               !navigationAction.shouldPerformDownload,
               navigationAction.targetFrame?.isMainFrame ?? true,
               let url = navigationAction.request.url,
               url.scheme?.lowercased() == "http",
               !Self.isLocalHost(url.host),
               let host = url.host?.lowercased(),
               !upgradedHosts.contains(host),
               var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                components.scheme = "https"
                if let upgraded = components.url {
                    upgradedHosts.insert(host)
                    decisionHandler(.cancel)
                    webView.load(URLRequest(url: upgraded))
                    return
                }
            }

            if blockInsecureHTTP,
               !navigationAction.shouldPerformDownload,
               navigationAction.targetFrame?.isMainFrame ?? true,
               let url = navigationAction.request.url,
               url.scheme?.lowercased() == "http",
               !Self.isLocalHost(url.host) {
                decisionHandler(.cancel)
                emit(.phase(.failed("已拦截不安全的 HTTP 页面，避免被窃听。可在「设置 → 网络 → 连接安全」里关闭此保护。")))
                emit(.loading(false, 0))
                return
            }
            if navigationAction.shouldPerformDownload {
                if let url = navigationAction.request.url,
                   let scheme = url.scheme?.lowercased(),
                   (scheme == "http" || scheme == "https") {
                    decisionHandler(.cancel)
                    emitFastDownload(
                        url: url,
                        suggestedName: url.lastPathComponent.isEmpty ? nil : url.lastPathComponent,
                        webView: webView
                    )
                } else {
                    decisionHandler(.download)
                }
            } else {
                decisionHandler(.allow)
            }
        }

        static func isLocalHost(_ host: String?) -> Bool {
            guard let host = host?.lowercased() else { return false }
            if host == "localhost" || host == "::1" || host.hasSuffix(".local") { return true }
            let parts = host.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 4 else { return false }
            if parts[0] == 10 || parts[0] == 127 { return true }
            if parts[0] == 192 && parts[1] == 168 { return true }
            if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
            if parts[0] == 169 && parts[1] == 254 { return true }
            return false
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if navigationResponse.canShowMIMEType == false,
               let url = navigationResponse.response.url,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                decisionHandler(.cancel)
                emitFastDownload(url: url, suggestedName: navigationResponse.response.suggestedFilename, webView: webView)
            } else if navigationResponse.canShowMIMEType == false {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
            }
        }

        private func emitFastDownload(url: URL, suggestedName: String?, webView: WKWebView) {
            let key = url.absoluteString
            guard !fastDownloadHandled.contains(key) else { return }
            fastDownloadHandled.insert(key)
            let referer = webView.url?.absoluteString
            let host = url.host?.lowercased() ?? ""
            let userAgent = webView.customUserAgent ?? Self.mobileUA
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                var headers: [String: String] = [:]
                if let referer { headers["Referer"] = referer }
                if !userAgent.isEmpty { headers["User-Agent"] = userAgent }
                let relevant = cookies.filter { cookie in
                    let domain = cookie.domain.lowercased()
                        .trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    return host == domain || host.hasSuffix("." + domain)
                }
                if !relevant.isEmpty {
                    headers["Cookie"] = relevant
                        .map { "\($0.name)=\($0.value)" }
                        .joined(separator: "; ")
                }
                self?.emit(.fastDownload(url, suggestedName, headers))
            }
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        @available(iOS 15.0, *)
        func webView(_ webView: WKWebView, contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo, completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
            guard let link = elementInfo.linkURL else {
                completionHandler(nil)
                return
            }
            let config = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let openNew = UIAction(title: "在新标签页打开", image: UIImage(systemName: "plus.square.on.square")) { _ in
                    self?.emit(.openURL(link, newTab: true))
                }
                let copy = UIAction(title: "拷贝链接", image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.string = link.absoluteString
                    self?.emit(.toast("已拷贝链接", true))
                }
                return UIMenu(title: "", children: [openNew, copy])
            }
            completionHandler(config)
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
                .appendingPathComponent("Downloads", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                emit(.toast("下载失败：无法创建下载目录", false))
                completionHandler(nil)
                return
            }
            let raw = suggestedFilename.isEmpty
                ? (response.suggestedFilename ?? "download.bin")
                : suggestedFilename
            let name = Self.safeFileName(raw)
            var dest = dir.appendingPathComponent(name)
            var n = 1
            while FileManager.default.fileExists(atPath: dest.path) {
                let base = (name as NSString).deletingPathExtension
                let ext = (name as NSString).pathExtension
                dest = dir.appendingPathComponent(ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)")
                n += 1
            }
            pendingDownloads[ObjectIdentifier(download)] = PendingDownload(
                url: dest,
                name: dest.lastPathComponent,
                source: response.url?.absoluteString ?? download.originalRequest?.url?.absoluteString ?? ""
            )
            emit(.toast("开始下载 \(dest.lastPathComponent)…", true))
            completionHandler(dest)
        }

        func downloadDidFinish(_ download: WKDownload) {
            let key = ObjectIdentifier(download)
            guard let pending = pendingDownloads.removeValue(forKey: key) else {
                emit(.toast("下载完成，可在「下载」里查看。", true))
                return
            }
            let values = try? pending.url.resourceValues(forKeys: [.fileSizeKey])
            let size = Int64(values?.fileSize ?? 0)
            guard FileManager.default.fileExists(atPath: pending.url.path) else {
                emit(.toast("下载失败：文件没有写入磁盘", false))
                return
            }
            let item = DownloadItem(
                fileName: pending.name,
                sourceURL: pending.source,
                localPath: pending.url.path,
                byteCount: size
            )
            emit(.download(item))
            if size == 0 {
                emit(.toast("下载完成，但文件是空的：\(pending.name)", false))
            }
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            let key = ObjectIdentifier(download)
            if let pending = pendingDownloads.removeValue(forKey: key) {
                try? FileManager.default.removeItem(at: pending.url)
            }
            emit(.toast("下载失败：\(error.localizedDescription)", false))
        }

        /// 去掉路径分隔符和控制字符，避免网站给的文件名跳出下载目录。
        private static func safeFileName(_ raw: String) -> String {
            var name = (raw as NSString).lastPathComponent
            name = name.replacingOccurrences(of: "/", with: "_")
            name = name.replacingOccurrences(of: "\\", with: "_")
            name = name.replacingOccurrences(of: ":", with: "_")
            let control = CharacterSet.controlCharacters
            name = name.components(separatedBy: control).joined()
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name == "." || name == ".." {
                name = "download.bin"
            }
            if name.count > 160 {
                let ext = (name as NSString).pathExtension
                let base = (name as NSString).deletingPathExtension
                let keep = max(1, 150 - ext.count)
                name = String(base.prefix(keep)) + (ext.isEmpty ? "" : ".\(ext)")
            }
            return name
        }
    }
}

enum OfflineTranslator {
    @available(iOS 26.0, *)
    static func translate(_ texts: [String], sourceIdentifier: String = "en") async throws -> [String] {
        #if canImport(Translation)
        let source = Locale.Language(identifier: sourceIdentifier.isEmpty ? "en" : sourceIdentifier)
        let target = Locale.Language(identifier: "zh-Hans")
        let session = TranslationSession(installedSource: source, target: target)
        var output: [String] = []
        output.reserveCapacity(texts.count)
        let batchSize = 30
        var index = 0
        while index < texts.count {
            let end = min(index + batchSize, texts.count)
            let batch = Array(texts[index..<end])
            let requests = batch.map { TranslationSession.Request(sourceText: $0) }
            let responses = try await session.translations(from: requests)
            output.append(contentsOf: responses.map(\.targetText))
            index = end
        }
        return output
        #else
        throw SSHTunnelError.message("没有本机翻译框架。")
        #endif
    }
}

private func webFailure(_ error: Error, proxyExpected: Bool, proxyApplied: Bool) -> String {
    let ns = error as NSError
    if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
        return "这次打开被取消了。"
    }
    // 只有「该走代理、但代理端口还没准备好」才是线路问题；
    // 线路已经应用时，失败原因通常是目标网站、DNS 或 SSH 服务器本身。
    if proxyExpected && !proxyApplied {
        return "代理还没有就绪，网页没有打开。连上线路后会自动重试。"
    }
    if let url = error as? URLError {
        switch url.code {
        case .timedOut:
            return proxyApplied
                ? "连接超时。线路可能刚断开，或 SSH 服务器到目标网站太慢。点重新打开再试一次。"
                : "打开超时。检查网络后重试，或在设置 → 代理里改用「我的 SSH」。"
        case .cannotFindHost, .dnsLookupFailed:
            return proxyApplied
                ? "域名解析失败。可能是 SSH 服务器无法解析这个域名，或线路刚刚断开。"
                : "找不到这个网站，检查网址是否正确。"
        case .cannotConnectToHost:
            return proxyApplied
                ? "连不上目标网站。SSH 服务器到它的网络可能不通，或网站拒绝了服务器 IP。"
                : "连不上这个网站，检查网址或当前网络。"
        case .networkConnectionLost:
            return "连接中途断了。线路可能正在重连，稍等后点重新打开。"
        case .secureConnectionFailed:
            return "HTTPS 握手失败。可能是线路不稳定，或网站证书有问题。"
        case .notConnectedToInternet:
            return "手机当前没有网络。"
        default:
            break
        }
    }
    let detail = error.localizedDescription
    return detail.isEmpty ? "网页没有打开。" : detail
}
