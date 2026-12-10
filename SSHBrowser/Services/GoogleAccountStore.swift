import Foundation
import WebKit

/// Tracks Google *web* sign-in inside this browser's persistent WKWebsiteDataStore.
/// Not Chrome Sync. We never collect Google passwords in our own forms.
@MainActor
final class GoogleAccountStore: ObservableObject {
    static let signInURL = URL(string: "https://accounts.google.com/")!
    static let manageURL = URL(string: "https://myaccount.google.com/")!

    @Published private(set) var isSignedIn = false
    /// Email or name only when confidently read from the page; otherwise nil → UI shows「已登录」.
    @Published private(set) var accountLabel: String?
    @Published var lastNote: String?

    private let labelKey = "lan.browser.google.accountLabel"
    private let defaults = UserDefaults.standard

    init() {
        let saved = defaults.string(forKey: labelKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let saved, !saved.isEmpty {
            accountLabel = saved
        }
    }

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
        // Non-email labels: only keep if we already know signed-in via cookies.
        if isSignedIn {
            accountLabel = text
            defaults.set(text, forKey: labelKey)
        }
    }

    func clearLocalIdentity() {
        accountLabel = nil
        defaults.removeObject(forKey: labelKey)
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
        // Also drop matching cookies explicitly.
        let cookies = await store.httpCookieStore.allCookies()
        for cookie in cookies where cookie.domain.lowercased().contains("google") || cookie.domain.lowercased().contains("youtube") {
            await store.httpCookieStore.deleteCookie(cookie)
        }
        isSignedIn = false
        clearLocalIdentity()
        lastNote = "已退出此浏览器里的谷歌网页登录"
    }
}
