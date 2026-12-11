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
    var command: BrowserCommand?
    var commandNonce: Int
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
                context.coordinator.emit(.phase(.failed("代理还没有就绪。")))
                context.coordinator.emit(.loading(false, 0))
            } else if context.coordinator.appliedNonce == commandNonce, webView.url != nil {
                // Re-open current page through the new proxy without rebuilding the view.
                context.coordinator.emit(.phase(.loading))
                webView.reload()
            }
        }

        guard context.coordinator.appliedNonce != commandNonce else { return }
        context.coordinator.appliedNonce = commandNonce
        guard let command else { return }
        context.coordinator.handle(command, webView: webView)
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
        case .remoteSocks(let host, let port, let username, let password):
            guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
                store.proxyConfigurations = []
                return
            }
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: endpointPort)
            let config = ProxyConfiguration(socksv5Proxy: endpoint)
            if !username.isEmpty {
                config.applyCredential(username: username, password: password)
            }
            store.proxyConfigurations = [config]
        case .httpConnect(let host, let port, let username, let password):
            guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
                store.proxyConfigurations = []
                return
            }
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: endpointPort)
            let config = ProxyConfiguration(httpCONNECTProxy: endpoint)
            if !username.isEmpty {
                config.applyCredential(username: username, password: password)
            }
            store.proxyConfigurations = [config]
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
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        static let desktopUA =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

        var tabID: UUID
        var onEvent: (WebViewEvent) -> Void
        var appliedSpec: BrowserProxySpec?
        var appliedNonce = -1
        var appliedPluginRevision = -1
        var appliedBlockerRevision = -1
        weak var plugins: PluginStore?
        var proxyExpected = false
        var blockInsecureHTTP = false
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
                if webView.canGoBack { webView.goBack() }
            case .goForward:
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

        private func translatePage(_ webView: WKWebView) async {
            guard #available(iOS 26.0, *) else {
                emit(.toast("本机整页翻译需要 iOS 26 及以上。", false))
                return
            }
            #if canImport(Translation)
            do {
                let extractJS = """
                (function(){
                  if (!window.__lanOriginalHTML) {
                    window.__lanOriginalHTML = document.documentElement.outerHTML;
                  }
                  const nodes = [];
                  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
                    acceptNode: function(node) {
                      if (!node.parentElement) return NodeFilter.FILTER_REJECT;
                      const tag = node.parentElement.tagName;
                      if (['SCRIPT','STYLE','NOSCRIPT','CODE','PRE','TEXTAREA','INPUT'].includes(tag)) return NodeFilter.FILTER_REJECT;
                      if (node.parentElement.isContentEditable) return NodeFilter.FILTER_REJECT;
                      const t = (node.nodeValue || '').replace(/\\s+/g,' ').trim();
                      if (!t) return NodeFilter.FILTER_REJECT;
                      return NodeFilter.FILTER_ACCEPT;
                    }
                  });
                  let n; let i = 0;
                  while ((n = walker.nextNode()) && i < 350) {
                    nodes.push(n.nodeValue);
                    n.parentElement.setAttribute('data-lan-t', String(i));
                    i++;
                  }
                  return nodes;
                })();
                """
                let raw = try await webView.evaluateJavaScript(extractJS)
                guard let texts = raw as? [String], !texts.isEmpty else {
                    emit(.toast("这一页没有可翻译的文字。", false))
                    return
                }
                let translated = try await OfflineTranslator.translate(texts)
                let payloadData = try JSONSerialization.data(withJSONObject: translated)
                let payload = String(data: payloadData, encoding: .utf8) ?? "[]"
                let applyJS = """
                (function(parts){
                  for (let i = 0; i < parts.length; i++) {
                    const el = document.querySelector('[data-lan-t="' + i + '"]');
                    if (!el) continue;
                    for (const node of el.childNodes) {
                      if (node.nodeType === Node.TEXT_NODE && node.nodeValue && node.nodeValue.replace(/\\s+/g,' ').trim()) {
                        node.nodeValue = parts[i];
                        break;
                      }
                    }
                  }
                  return true;
                })(\(payload));
                """
                _ = try await webView.evaluateJavaScript(applyJS)
                emit(.translated(true))
                emit(.toast("已用本机翻译成中文", true))
            } catch {
                emit(.toast("本机翻译失败：\(error.localizedDescription)。可先在系统设置里下载中英文语言包。", false))
            }
            #else
            emit(.toast("当前系统没有本机翻译框架。", false))
            #endif
        }

        private func restorePage(_ webView: WKWebView) async {
            let js = """
            (function(){
              if (window.__lanOriginalHTML) {
                document.open();
                document.write(window.__lanOriginalHTML);
                document.close();
                return true;
              }
              return false;
            })();
            """
            let ok = (try? await webView.evaluateJavaScript(js)) as? Bool ?? false
            if ok {
                emit(.translated(false))
                emit(.toast("已恢复原文", true))
            } else {
                webView.reload()
                emit(.translated(false))
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            emit(.phase(.loading))
            emit(.translated(false))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            refreshControl?.endRefreshing()
            emit(.phase(.ready))
            emit(.nav(canBack: webView.canGoBack, canForward: webView.canGoForward))
            if let url = webView.url {
                emit(.history(title: webView.title ?? url.host ?? "", url: url.absoluteString))
            }
            Task { await self.applyForceDarkIfNeeded(webView) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.captureSnapshot(webView)
            }
            if let host = webView.url?.host?.lowercased(), host.contains("google.") || host.contains("youtube.") {
                Task { await self.probeGoogleIdentity(webView) }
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
            emit(.phase(.failed(webFailure(error, proxyExpected: proxyExpected))))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            refreshControl?.endRefreshing()
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                emit(.phase(.ready))
                emit(.loading(false, 0))
                return
            }
            emit(.phase(.failed(webFailure(error, proxyExpected: proxyExpected))))
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            emit(.phase(.failed("网页进程停了。点重新打开再试一次。")))
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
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
                decisionHandler(.download)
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
            if navigationResponse.canShowMIMEType == false {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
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
    static func translate(_ texts: [String]) async throws -> [String] {
        #if canImport(Translation)
        let source = Locale.Language(identifier: "en")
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

private func webFailure(_ error: Error, proxyExpected: Bool) -> String {
    let ns = error as NSError
    if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
        return "这次打开被取消了。"
    }
    if proxyExpected {
        return "网页没有通过当前代理打开。确认设置 → 代理里的线路已就绪，再点重新打开。"
    }
    if let url = error as? URLError {
        switch url.code {
        case .timedOut:
            return "打开超时。可以在设置里改成「我的 SSH」，连上你自己的服务器后再打开。"
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return "连不上这个网站。可以在设置里改成「我的 SSH」，连上你自己的服务器后再打开。"
        case .notConnectedToInternet:
            return "手机当前没有网络。"
        default:
            break
        }
    }
    return error.localizedDescription.isEmpty ? "网页没有打开。" : error.localizedDescription
}
