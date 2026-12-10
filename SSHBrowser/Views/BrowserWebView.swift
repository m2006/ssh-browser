import Network
import SwiftUI
import WebKit
#if canImport(Translation)
import Translation
#endif

struct BrowserWebView: UIViewRepresentable {
    var tabID: UUID
    var url: URL
    var socksPort: UInt16?
    var proxyExpected: Bool
    var command: BrowserCommand?
    var commandNonce: Int
    var onEvent: (WebViewEvent) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(tabID: tabID, onEvent: onEvent)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        configuration.allowsInlineMediaPlayback = true
        applyProxy(to: configuration.websiteDataStore, port: socksPort)

        let web = WKWebView(frame: .zero, configuration: configuration)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.allowsBackForwardNavigationGestures = true
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        context.coordinator.attach(web)
        context.coordinator.appliedPort = socksPort
        context.coordinator.proxyExpected = proxyExpected
        context.coordinator.appliedNonce = commandNonce

        if proxyExpected && socksPort == nil {
            context.coordinator.emit(.phase(.failed("SSH 代理还没有连上。")))
        } else {
            context.coordinator.emit(.phase(.loading))
            web.load(URLRequest(url: url))
        }
        return web
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.tabID = tabID
        context.coordinator.onEvent = onEvent
        context.coordinator.proxyExpected = proxyExpected

        let portChanged = context.coordinator.appliedPort != socksPort
        if portChanged {
            context.coordinator.appliedPort = socksPort
            applyProxy(to: webView.configuration.websiteDataStore, port: socksPort)
            if proxyExpected && socksPort == nil {
                webView.stopLoading()
                context.coordinator.emit(.phase(.failed("SSH 代理还没有连上。")))
            } else if context.coordinator.appliedNonce == commandNonce {
                context.coordinator.emit(.phase(.loading))
                webView.load(URLRequest(url: url))
            }
        }

        guard context.coordinator.appliedNonce != commandNonce else { return }
        context.coordinator.appliedNonce = commandNonce
        guard let command else { return }
        context.coordinator.handle(command, webView: webView)
    }

    private func applyProxy(to store: WKWebsiteDataStore, port: UInt16?) {
        if let port, let endpointPort = NWEndpoint.Port(rawValue: port) {
            let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: endpointPort)
            store.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: endpoint)]
        } else {
            store.proxyConfigurations = []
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
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        var tabID: UUID
        var onEvent: (WebViewEvent) -> Void
        var appliedPort: UInt16?
        var appliedNonce = -1
        var proxyExpected = false
        weak var webView: WKWebView?
        private var progressObservation: NSKeyValueObservation?
        private var titleObservation: NSKeyValueObservation?
        private var urlObservation: NSKeyValueObservation?
        private var canBackObservation: NSKeyValueObservation?
        private var canForwardObservation: NSKeyValueObservation?
        private var loadingObservation: NSKeyValueObservation?
        private var pendingDownloadURL: URL?
        private var pendingDownloadSource = ""
        private var pendingDownloadName = ""

        init(tabID: UUID, onEvent: @escaping (WebViewEvent) -> Void) {
            self.tabID = tabID
            self.onEvent = onEvent
        }

        func attach(_ web: WKWebView) {
            webView = web
            progressObservation = web.observe(\.estimatedProgress, options: [.new]) { [weak self] web, _ in
                self?.emit(.loading(web.isLoading, web.estimatedProgress))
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
                self?.emit(.loading(web.isLoading, web.estimatedProgress))
            }
        }

        func emit(_ event: WebViewEvent) {
            DispatchQueue.main.async { self.onEvent(event) }
        }

        func handle(_ command: BrowserCommand, webView: WKWebView) {
            switch command {
            case .load(let url):
                if proxyExpected && appliedPort == nil {
                    emit(.phase(.failed("SSH 代理还没有连上。")))
                    return
                }
                emit(.phase(.loading))
                emit(.translated(false))
                webView.load(URLRequest(url: url))
            case .reload:
                if proxyExpected && appliedPort == nil {
                    emit(.phase(.failed("SSH 代理还没有连上。")))
                    return
                }
                emit(.phase(.loading))
                webView.reload()
            case .stop:
                webView.stopLoading()
                emit(.loading(false, webView.estimatedProgress))
            case .goBack:
                if webView.canGoBack { webView.goBack() }
            case .goForward:
                if webView.canGoForward { webView.goForward() }
            case .find(let text):
                Task { @MainActor in
                    let config = WKFindConfiguration()
                    config.caseSensitive = false
                    config.wraps = true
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
            case .snapshot:
                emit(.nav(canBack: webView.canGoBack, canForward: webView.canGoForward))
                emit(.loading(webView.isLoading, webView.estimatedProgress))
                if let url = webView.url { emit(.url(url)) }
                emit(.title(webView.title ?? ""))
            }
        }

        private func translatePage(_ webView: WKWebView) async {
            guard #available(iOS 26.0, *) else {
                emit(.toast("本机整页翻译需要 iOS 26 及以上（你的系统可以）。当前系统版本不够。", false))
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
                      if (['SCRIPT','STYLE','NOSCRIPT','CODE','PRE','TEXTAREA'].includes(tag)) return NodeFilter.FILTER_REJECT;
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
                    const el = document.querySelector('[data-lan-t=\"' + i + '\"]');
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
            emit(.phase(.ready))
            emit(.nav(canBack: webView.canGoBack, canForward: webView.canGoForward))
            if let url = webView.url {
                emit(.history(title: webView.title ?? url.host ?? "", url: url.absoluteString))
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            emit(.phase(.failed(webFailure(error, proxyExpected: proxyExpected))))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            emit(.phase(.failed(webFailure(error, proxyExpected: proxyExpected))))
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            emit(.phase(.failed("网页进程停了。点重新打开再试一次。")))
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
            }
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

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
                .appendingPathComponent("Downloads", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var name = suggestedFilename
            if name.isEmpty { name = response.suggestedFilename ?? "download.bin" }
            if name.isEmpty { name = "download.bin" }
            var dest = dir.appendingPathComponent(name)
            var n = 1
            while FileManager.default.fileExists(atPath: dest.path) {
                let base = (name as NSString).deletingPathExtension
                let ext = (name as NSString).pathExtension
                dest = dir.appendingPathComponent(ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)")
                n += 1
            }
            pendingDownloadURL = dest
            pendingDownloadName = name
            pendingDownloadSource = response.url?.absoluteString ?? download.originalRequest?.url?.absoluteString ?? ""
            completionHandler(dest)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let dest = pendingDownloadURL else {
                emit(.toast("下载完成，可在「下载」里分享。", true))
                return
            }
            let values = try? dest.resourceValues(forKeys: [.fileSizeKey])
            let size = Int64(values?.fileSize ?? 0)
            let item = DownloadItem(
                fileName: pendingDownloadName,
                sourceURL: pendingDownloadSource,
                localPath: dest.path,
                byteCount: size
            )
            emit(.download(item))
            pendingDownloadURL = nil
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            pendingDownloadURL = nil
            emit(.toast("下载失败：\(error.localizedDescription)", false))
        }
    }
}

enum OfflineTranslator {
    @available(iOS 26.0, *)
    static func translate(_ texts: [String]) async throws -> [String] {
        #if canImport(Translation)
        // Prefer TranslationSession when the SDK exposes a constructible session.
        // Fallback path uses sequential translate through a temporary session created for en -> zh-Hans.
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
        return "网页没有通过你的 SSH 代理打开。确认设置里的 SSH 仍显示已连上，再点重新打开。"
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
