import Foundation
import UIKit
import WebKit

/// Tracks Google *web* sign-in inside this browser's persistent WKWebsiteDataStore.
/// Not Chrome Sync. We never collect Google passwords in our own forms.
@MainActor
final class GoogleAccountStore: ObservableObject {
    static let signInURL = URL(string: "https://accounts.google.com/")!
    static let manageURL = URL(string: "https://myaccount.google.com/")!
    static let gmailURL = URL(string: "https://mail.google.com/")!

    @Published private(set) var isSignedIn = false
    /// Email or name only when confidently read from the page; otherwise nil → UI shows「已登录」.
    @Published private(set) var accountLabel: String?
    @Published private(set) var avatarImage: UIImage?
    @Published var lastNote: String?

    private let labelKey = "lan.browser.google.accountLabel"
    private let defaults = UserDefaults.standard

    static var avatarFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GoogleAccountAvatar.jpg")
    }

    init() {
        let saved = defaults.string(forKey: labelKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let saved, !saved.isEmpty {
            accountLabel = saved
        }
        reloadAvatarFromDisk()
    }

    var hasLocalAvatar: Bool { avatarImage != nil }

    var avatarText: String {
        if let accountLabel, let first = accountLabel.first {
            return String(first).uppercased()
        }
        return isSignedIn ? "G" : ""
    }

    var statusTitle: String {
        if isSignedIn {
            return accountLabel ?? "已登录"
        }
        return "未登录"
    }

    func refreshFromCookies() async {
        let store = WKWebsiteDataStore.default()
        let cookies = await store.httpCookieStore.allCookies()
        let googleCookies = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            return domain == "google.com"
                || domain.hasSuffix(".google.com")
                || domain == "youtube.com"
                || domain.hasSuffix(".youtube.com")
        }
        let authNames: Set<String> = [
            "SID", "HSID", "SSID", "APISID", "SAPISID",
            "__Secure-1PSID", "__Secure-3PSID", "LSID"
        ]
        let signed = googleCookies.contains { authNames.contains($0.name) }
        isSignedIn = signed
        if !signed {
            accountLabel = nil
            defaults.removeObject(forKey: labelKey)
            clearLocalAvatar()
        }
    }

    /// Accept a label only when it looks like an email or a short non-generic name from the page.
    func adoptIdentityHint(_ raw: String?) {
        guard isSignedIn || raw != nil else { return }
        guard let raw else { return }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 80 else { return }
        let lowered = text.lowercased()
        let banned = ["google", "sign in", "登录", "my account", "google account", "账号"]
        if banned.contains(where: { lowered == $0 || lowered.hasPrefix($0 + " ") }) { return }
        if text.contains("@") {
            accountLabel = text
            defaults.set(text, forKey: labelKey)
            isSignedIn = true
            return
        }
        if isSignedIn {
            accountLabel = text
            defaults.set(text, forKey: labelKey)
        }
    }

    func adoptAvatarDataURL(_ raw: String?) {
        guard let raw, raw.hasPrefix("data:image") else { return }
        guard let comma = raw.firstIndex(of: ",") else { return }
        let b64 = String(raw[raw.index(after: comma)...])
        guard let data = Data(base64Encoded: b64, options: [.ignoreUnknownCharacters]),
              let image = UIImage(data: data),
              image.size.width >= 8 else { return }
        saveAvatar(image)
    }

    func adoptAvatarImage(_ image: UIImage?) {
        guard let image, image.size.width >= 8 else { return }
        saveAvatar(image)
    }

    private func saveAvatar(_ image: UIImage) {
        let side = min(image.size.width, image.size.height)
        let cropped: UIImage
        if abs(image.size.width - image.size.height) > 1 {
            let rect = CGRect(
                x: (image.size.width - side) / 2,
                y: (image.size.height - side) / 2,
                width: side,
                height: side
            )
            let scale = image.scale
            let pixelRect = CGRect(
                x: rect.origin.x * scale,
                y: rect.origin.y * scale,
                width: rect.size.width * scale,
                height: rect.size.height * scale
            )
            if let cg = image.cgImage?.cropping(to: pixelRect) {
                cropped = UIImage(cgImage: cg, scale: scale, orientation: image.imageOrientation)
            } else {
                cropped = image
            }
        } else {
            cropped = image
        }
        let resized = FaviconStore.resize(cropped, maxSide: 128)
        guard let jpeg = resized.jpegData(compressionQuality: 0.9) else { return }
        do {
            try jpeg.write(to: Self.avatarFileURL, options: .atomic)
            avatarImage = resized
        } catch {
            avatarImage = resized
        }
    }

    private func reloadAvatarFromDisk() {
        let url = Self.avatarFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let image = UIImage(contentsOfFile: url.path) else {
            avatarImage = nil
            return
        }
        avatarImage = image
    }

    func clearLocalAvatar() {
        avatarImage = nil
        try? FileManager.default.removeItem(at: Self.avatarFileURL)
    }

    func clearLocalIdentity() {
        accountLabel = nil
        defaults.removeObject(forKey: labelKey)
        clearLocalAvatar()
    }

    func signOutWebSession() async {
        let store = WKWebsiteDataStore.default()
        let types: Set<String> = [
            WKWebsiteDataTypeCookies,
            WKWebsiteDataTypeLocalStorage,
            WKWebsiteDataTypeSessionStorage,
            WKWebsiteDataTypeIndexedDBDatabases
        ]
        let records = await store.dataRecords(ofTypes: types)
        let googleRecords = records.filter { record in
            let name = record.displayName.lowercased()
            return name.contains("google") || name.contains("youtube") || name.contains("gstatic")
        }
        if !googleRecords.isEmpty {
            await store.removeData(ofTypes: types, for: googleRecords)
        }
        let cookies = await store.httpCookieStore.allCookies()
        for cookie in cookies where cookie.domain.lowercased().contains("google") || cookie.domain.lowercased().contains("youtube") {
            await store.httpCookieStore.deleteCookie(cookie)
        }
        isSignedIn = false
        clearLocalIdentity()
        lastNote = "已退出此浏览器里的谷歌网页登录"
    }
}


/// Hidden WKWebView that loads Google pages with the persistent data store + current proxy to read avatar.
@MainActor
final class GoogleAvatarProbe: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var hostView: UIView?
    private var continuation: CheckedContinuation<Void, Never>?
    private var finished = false
    private weak var account: GoogleAccountStore?
    private var proxySpec: BrowserProxySpec?
    private var pendingURLs: [URL] = []
    private var attemptIndex = 0

    func refreshIfNeeded(
        account: GoogleAccountStore,
        proxySpec: BrowserProxySpec?,
        proxyExpected: Bool
    ) async {
        await account.refreshFromCookies()
        guard account.isSignedIn, !account.hasLocalAvatar else { return }
        if proxyExpected && proxySpec == nil { return }

        self.account = account
        self.proxySpec = proxySpec
        finished = false
        attemptIndex = 0
        pendingURLs = [
            URL(string: "https://www.google.com/")!,
            URL(string: "https://myaccount.google.com/")!
        ]

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        BrowserWebView.applyProxy(to: configuration.websiteDataStore, spec: proxySpec)

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        web.navigationDelegate = self
        web.isOpaque = true
        web.backgroundColor = .systemBackground
        // Keep a real size and stay in the hierarchy (off-screen) so layout / snapshot / async JS work.
        attachOffscreen(web)
        self.webView = web

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            self.continuation = cont
            loadNext()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 22_000_000_000)
                self.finish()
            }
        }
    }

    private func attachOffscreen(_ web: WKWebView) {
        detachHost()
        guard let window = keyWindow() else {
            web.isHidden = true
            return
        }
        let host = UIView(frame: CGRect(x: -2000, y: 0, width: 390, height: 844))
        host.isUserInteractionEnabled = false
        host.alpha = 0.01
        web.frame = host.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(web)
        window.addSubview(host)
        hostView = host
    }

    private func detachHost() {
        hostView?.removeFromSuperview()
        hostView = nil
    }

    private func keyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let key = scenes.flatMap(\.windows).first(where: { $0.isKeyWindow }) {
            return key
        }
        return scenes.flatMap(\.windows).first
    }

    private func loadNext() {
        guard attemptIndex < pendingURLs.count, let web = webView else {
            finish()
            return
        }
        let url = pendingURLs[attemptIndex]
        attemptIndex += 1
        web.load(URLRequest(url: url))
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        detachHost()
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            await harvest(from: webView)
            if account?.hasLocalAvatar == true {
                finish()
                return
            }
            // Retry once on the same page after scripts settle.
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            await harvest(from: webView)
            if account?.hasLocalAvatar == true {
                finish()
                return
            }
            if attemptIndex < pendingURLs.count {
                loadNext()
            } else {
                finish()
            }
        }
    }

    private func harvest(from webView: WKWebView) async {
        let result = await GoogleIdentityProbe.run(in: webView)
        if let account {
            account.adoptIdentityHint(result.email)
            account.adoptAvatarDataURL(result.avatarDataURL)
        }
        if account?.hasLocalAvatar != true, let urlString = result.avatarURL, let url = URL(string: urlString) {
            if let image = await GoogleAvatarDownloader.download(
                url: url,
                proxySpec: proxySpec
            ) {
                account?.adoptAvatarImage(image)
            }
        }
        if account?.hasLocalAvatar != true, let rect = result.avatarRect, rect.width >= 8, rect.height >= 8 {
            if let image = await snapshotAvatar(webView: webView, rect: rect) {
                account?.adoptAvatarImage(image)
            }
        }
    }

    private func snapshotAvatar(webView: WKWebView, rect: CGRect) async -> UIImage? {
        await withCheckedContinuation { cont in
            let config = WKSnapshotConfiguration()
            // Slightly pad so we don't clip anti-aliased edges.
            let pad: CGFloat = 2
            config.rect = CGRect(
                x: max(0, rect.origin.x - pad),
                y: max(0, rect.origin.y - pad),
                width: min(webView.bounds.width, rect.width + pad * 2),
                height: min(webView.bounds.height, rect.height + pad * 2)
            )
            config.afterScreenUpdates = true
            webView.takeSnapshot(with: config) { image, _ in
                cont.resume(returning: image)
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            if attemptIndex < pendingURLs.count {
                loadNext()
            } else {
                finish()
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            if attemptIndex < pendingURLs.count {
                loadNext()
            } else {
                finish()
            }
        }
    }
}


/// Downloads a Google avatar image over the current proxy, attaching WKWebsiteDataStore cookies for that host.
/// Cookies are only used for this download and are never logged or reused as API tokens.
enum GoogleAvatarDownloader {
    static func download(url: URL, proxySpec: BrowserProxySpec?) async -> UIImage? {
        let store = WKWebsiteDataStore.default()
        let cookies = await store.httpCookieStore.allCookies()
        let host = (url.host ?? "").lowercased()
        let matched = cookies.filter { cookie in
            cookieMatchesHost(cookie, host: host)
        }
        let session = ProxyURLSession.make(spec: proxySpec)
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        let headerFields = HTTPCookie.requestHeaderFields(with: matched)
        for (key, value) in headerFields {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            guard let image = UIImage(data: data), image.size.width >= 8 else { return nil }
            return image
        } catch {
            return nil
        }
    }

    private static func cookieMatchesHost(_ cookie: HTTPCookie, host: String) -> Bool {
        var domain = cookie.domain.lowercased()
        if domain.hasPrefix(".") {
            domain = String(domain.dropFirst())
        }
        if host == domain { return true }
        if host.hasSuffix("." + domain) { return true }
        // googleusercontent cookies sometimes sit on .google.com
        if host.contains("googleusercontent.com") {
            return domain == "google.com" || domain.hasSuffix(".google.com") || domain.contains("googleusercontent")
        }
        return false
    }
}


enum GoogleIdentityProbe {
    struct Result {
        var email: String?
        var avatarDataURL: String?
        /// Remote avatar URL when in-page fetch could not produce a data URL (e.g. CORS).
        var avatarURL: String?
        /// Element bounds in web view coordinates for snapshot crop fallback.
        var avatarRect: CGRect?
    }

    static func run(in webView: WKWebView) async -> Result {
        let discoverJS = #"""
        (function(){
          try {
            let email = null;
            const text = (document.body && (document.body.innerText || '')) || '';
            const mail = text.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i);
            if (mail && mail[0] && mail[0].length < 80) email = mail[0];

            const ariaCandidates = Array.from(document.querySelectorAll('[aria-label]'));
            for (const el of ariaCandidates) {
              const label = el.getAttribute('aria-label') || '';
              const m = label.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i);
              if (m) { email = m[0]; break; }
            }
            if (!email) {
              const imgAlt = document.querySelector('img[alt*="@"]');
              if (imgAlt) {
                const alt = imgAlt.getAttribute('alt') || '';
                const m = alt.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i);
                if (m) email = m[0];
              }
            }

            function pickSrcFromImg(img) {
              if (!img) return null;
              let src = img.currentSrc || img.src || img.getAttribute('src') || '';
              if (!src && img.srcset) {
                const first = String(img.srcset).split(',')[0] || '';
                src = first.trim().split(' ')[0] || '';
              }
              return src || null;
            }

            function looksLikeAvatar(src) {
              if (!src) return false;
              const s = String(src);
              return s.indexOf('googleusercontent.com') !== -1
                || s.indexOf('lh3.google') !== -1
                || s.indexOf('lh4.google') !== -1
                || s.indexOf('lh5.google') !== -1
                || s.indexOf('lh6.google') !== -1
                || /\/a\//.test(s);
            }

            let avatarSrc = null;
            let avatarEl = null;

            const imgs = Array.from(document.querySelectorAll('img'));
            for (const img of imgs) {
              const src = pickSrcFromImg(img);
              if (looksLikeAvatar(src)) { avatarSrc = src; avatarEl = img; break; }
            }

            if (!avatarSrc) {
              const accountButtons = Array.from(document.querySelectorAll(
                'a[aria-label*="Google 账号"], a[aria-label*="Google Account"], a[aria-label*="Google account"], button[aria-label*="Google 账号"], button[aria-label*="Google Account"], a[href*="accounts.google"], header img, [data-ogsc] img'
              ));
              for (const btn of accountButtons) {
                const img = btn.tagName === 'IMG' ? btn : btn.querySelector('img');
                const src = pickSrcFromImg(img);
                if (src) { avatarSrc = src; avatarEl = img || btn; break; }
                const bg = window.getComputedStyle(btn).backgroundImage || '';
                const m = bg.match(/url\(["']?(.*?)["']?\)/);
                if (m && m[1] && looksLikeAvatar(m[1])) { avatarSrc = m[1]; avatarEl = btn; break; }
              }
            }

            if (!avatarSrc) {
              const html = document.documentElement ? document.documentElement.innerHTML : '';
              const m = html.match(/https:\/\/lh[0-9]\.googleusercontent\.com\/[^"'\s<>]+/);
              if (m) avatarSrc = m[0].replace(/&amp;/g, '&');
            }

            if (!avatarSrc) {
              for (const img of imgs) {
                const el = img;
                const bg = window.getComputedStyle(el.parentElement || el).backgroundImage || '';
                const m = bg.match(/url\(["']?(.*?)["']?\)/);
                if (m && m[1] && looksLikeAvatar(m[1])) { avatarSrc = m[1]; avatarEl = el.parentElement || el; break; }
              }
            }

            let rect = null;
            if (avatarEl && avatarEl.getBoundingClientRect) {
              const r = avatarEl.getBoundingClientRect();
              if (r && r.width >= 8 && r.height >= 8) {
                rect = { x: r.x, y: r.y, width: r.width, height: r.height };
              }
            }

            return { email: email, avatarSrc: avatarSrc, rect: rect };
          } catch (e) {
            return { email: null, avatarSrc: null, rect: null };
          }
        })();
        """#

        var email: String?
        var avatarSrc: String?
        var avatarRect: CGRect?

        if let raw = try? await webView.evaluateJavaScript(discoverJS) as? [String: Any] {
            email = raw["email"] as? String
            avatarSrc = raw["avatarSrc"] as? String
            if let rect = raw["rect"] as? [String: Any] {
                let x = (rect["x"] as? Double) ?? (rect["x"] as? NSNumber)?.doubleValue ?? -1
                let y = (rect["y"] as? Double) ?? (rect["y"] as? NSNumber)?.doubleValue ?? -1
                let w = (rect["width"] as? Double) ?? (rect["width"] as? NSNumber)?.doubleValue ?? 0
                let h = (rect["height"] as? Double) ?? (rect["height"] as? NSNumber)?.doubleValue ?? 0
                if x >= 0, y >= 0, w >= 8, h >= 8 {
                    avatarRect = CGRect(x: x, y: y, width: w, height: h)
                }
            }
        }

        var avatarDataURL: String?
        var remoteURL: String?

        if let avatarSrc {
            if avatarSrc.hasPrefix("data:image") {
                avatarDataURL = avatarSrc
            } else if avatarSrc.hasPrefix("http") {
                remoteURL = avatarSrc
                // evaluateJavaScript does NOT await Promises — use callAsyncJavaScript.
                let fetchBody = #"""
                try {
                  const resp = await fetch(src, { credentials: 'include', mode: 'cors', cache: 'force-cache' });
                  if (!resp.ok) return null;
                  const blob = await resp.blob();
                  return await new Promise((resolve) => {
                    const reader = new FileReader();
                    reader.onload = () => resolve(reader.result);
                    reader.onerror = () => resolve(null);
                    reader.readAsDataURL(blob);
                  });
                } catch (e) {
                  return null;
                }
                """#
                if let dataURL = try? await webView.callAsyncJavaScript(
                    fetchBody,
                    arguments: ["src": avatarSrc],
                    in: nil,
                    contentWorld: .page
                ) as? String, dataURL.hasPrefix("data:image") {
                    avatarDataURL = dataURL
                    remoteURL = nil
                }
            }
        }

        return Result(
            email: email,
            avatarDataURL: avatarDataURL,
            avatarURL: remoteURL,
            avatarRect: avatarRect
        )
    }
}
