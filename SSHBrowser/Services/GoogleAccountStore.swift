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


/// Hidden WKWebView that loads google.com with the persistent data store + current proxy to read avatar.
@MainActor
final class GoogleAvatarProbe: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Void, Never>?
    private var finished = false
    private weak var account: GoogleAccountStore?

    func refreshIfNeeded(
        account: GoogleAccountStore,
        proxySpec: BrowserProxySpec?,
        proxyExpected: Bool
    ) async {
        await account.refreshFromCookies()
        guard account.isSignedIn, !account.hasLocalAvatar else { return }
        if proxyExpected && proxySpec == nil { return }

        self.account = account
        finished = false

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        BrowserWebView.applyProxy(to: configuration.websiteDataStore, spec: proxySpec)

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        web.navigationDelegate = self
        web.isHidden = true
        self.webView = web

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            self.continuation = cont
            web.load(URLRequest(url: URL(string: "https://www.google.com/")!))
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                self.finish()
            }
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            let result = await GoogleIdentityProbe.run(in: webView)
            if let account {
                account.adoptIdentityHint(result.email)
                account.adoptAvatarDataURL(result.avatarDataURL)
            }
            if account?.hasLocalAvatar != true {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                let again = await GoogleIdentityProbe.run(in: webView)
                account?.adoptIdentityHint(again.email)
                account?.adoptAvatarDataURL(again.avatarDataURL)
            }
            finish()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish()
    }
}


enum GoogleIdentityProbe {
    struct Result {
        var email: String?
        var avatarDataURL: String?
    }

    static func run(in webView: WKWebView) async -> Result {
        let discoverJS = [
            "(function(){",
            "  try {",
            "    let email = null;",
            "    const text = (document.body && (document.body.innerText || '')) || '';",
            "    const mail = text.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}/i);",
            "    if (mail && mail[0] && mail[0].length < 80) email = mail[0];",
            "    if (!email) {",
            "      const aria = document.querySelector('[aria-label*=\"@\"]');",
            "      if (aria) {",
            "        const label = aria.getAttribute('aria-label') || '';",
            "        const m = label.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}/i);",
            "        if (m) email = m[0];",
            "      }",
            "    }",
            "    if (!email) {",
            "      const imgAlt = document.querySelector('img[alt*=\"@\"]');",
            "      if (imgAlt) {",
            "        const alt = imgAlt.getAttribute('alt') || '';",
            "        const m = alt.match(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}/i);",
            "        if (m) email = m[0];",
            "      }",
            "    }",
            "    let avatarSrc = null;",
            "    const imgs = Array.from(document.querySelectorAll('img'));",
            "    for (const img of imgs) {",
            "      const src = img.currentSrc || img.src || '';",
            "      if (!src) continue;",
            "      if (src.indexOf('googleusercontent.com') !== -1 || src.indexOf('lh3.google') !== -1) {",
            "        avatarSrc = src;",
            "        break;",
            "      }",
            "    }",
            "    if (!avatarSrc) {",
            "      const btn = document.querySelector('a[aria-label*=\"Google\"], a[href*=\"accounts.google\"], header img');",
            "      if (btn) {",
            "        const img = btn.tagName === 'IMG' ? btn : btn.querySelector('img');",
            "        if (img) avatarSrc = img.currentSrc || img.src || null;",
            "      }",
            "    }",
            "    return { email: email, avatarSrc: avatarSrc };",
            "  } catch (e) {",
            "    return { email: null, avatarSrc: null };",
            "  }",
            "})();"
        ].joined(separator: "\n")

        var email: String?
        var avatarSrc: String?
        if let raw = try? await webView.evaluateJavaScript(discoverJS) as? [String: Any] {
            email = raw["email"] as? String
            avatarSrc = raw["avatarSrc"] as? String
        }

        var avatarDataURL: String?
        if let avatarSrc, avatarSrc.hasPrefix("http") {
            let fetchJS = [
                "(async function(src){",
                "  try {",
                "    const resp = await fetch(src, { credentials: 'include', mode: 'cors', cache: 'force-cache' });",
                "    if (!resp.ok) return null;",
                "    const blob = await resp.blob();",
                "    return await new Promise((resolve) => {",
                "      const reader = new FileReader();",
                "      reader.onload = () => resolve(reader.result);",
                "      reader.onerror = () => resolve(null);",
                "      reader.readAsDataURL(blob);",
                "    });",
                "  } catch (e) { return null; }",
                "})(" + Self.jsStringLiteral(avatarSrc) + ");"
            ].joined(separator: "\n")
            if let dataURL = try? await webView.evaluateJavaScript(fetchJS) as? String {
                avatarDataURL = dataURL
            }
        } else if let avatarSrc, avatarSrc.hasPrefix("data:image") {
            avatarDataURL = avatarSrc
        }

        return Result(email: email, avatarDataURL: avatarDataURL)
    }

    private static func jsStringLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        return "'\(escaped)'"
    }
}
