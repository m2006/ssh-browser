import Foundation
import SwiftUI
import UIKit

enum StartBackgroundKind: String, Codable, CaseIterable, Identifiable {
    case solidDark
    case solidLight
    case gradientMidnight
    case gradientOcean
    case gradientDusk
    case gradientForest
    case customImage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solidDark: return "深色纯色"
        case .solidLight: return "浅色纯色"
        case .gradientMidnight: return "午夜渐变"
        case .gradientOcean: return "海洋渐变"
        case .gradientDusk: return "黄昏渐变"
        case .gradientForest: return "森林渐变"
        case .customImage: return "相册图片"
        }
    }

    var isLightBase: Bool {
        self == .solidLight
    }
}

struct StartShortcut: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var title: String
    var url: String
}

@MainActor
final class StartPageStore: ObservableObject {
    @Published var backgroundKind: StartBackgroundKind {
        didSet { defaults.set(backgroundKind.rawValue, forKey: Keys.background) }
    }
    @Published var showClock: Bool {
        didSet { defaults.set(showClock, forKey: Keys.showClock) }
    }
    @Published var showShortcuts: Bool {
        didSet { defaults.set(showShortcuts, forKey: Keys.showShortcuts) }
    }
    @Published var showTitle: Bool {
        didSet { defaults.set(showTitle, forKey: Keys.showTitle) }
    }
    @Published var shortcuts: [StartShortcut] {
        didSet { saveShortcuts() }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let background = "lan.browser.start.background"
        static let showClock = "lan.browser.start.showClock"
        static let showShortcuts = "lan.browser.start.showShortcuts"
        static let showTitle = "lan.browser.start.showTitle"
        static let shortcuts = "lan.browser.start.shortcuts"
    }

    static var customImageURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StartPageBackground.jpg")
    }

    init() {
        backgroundKind = StartBackgroundKind(rawValue: defaults.string(forKey: Keys.background) ?? "") ?? .gradientMidnight
        if defaults.object(forKey: Keys.showClock) == nil {
            showClock = true
        } else {
            showClock = defaults.bool(forKey: Keys.showClock)
        }
        if defaults.object(forKey: Keys.showShortcuts) == nil {
            showShortcuts = true
        } else {
            showShortcuts = defaults.bool(forKey: Keys.showShortcuts)
        }
        if defaults.object(forKey: Keys.showTitle) == nil {
            showTitle = true
        } else {
            showTitle = defaults.bool(forKey: Keys.showTitle)
        }
        if let data = defaults.data(forKey: Keys.shortcuts),
           let decoded = try? JSONDecoder().decode([StartShortcut].self, from: data),
           !decoded.isEmpty {
            shortcuts = decoded
        } else {
            shortcuts = Self.defaultShortcuts
        }
    }

    static let defaultShortcuts: [StartShortcut] = [
        StartShortcut(title: "Google", url: "https://www.google.com"),
        StartShortcut(title: "必应", url: "https://www.bing.com"),
        StartShortcut(title: "百度", url: "https://www.baidu.com"),
        StartShortcut(title: "GitHub", url: "https://github.com")
    ]

    func addShortcut(title: String, url: String) {
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return }
        let resolved = AddressBar.resolve(trimmedURL, engine: .bing).absoluteString
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = name.isEmpty ? (URL(string: resolved)?.host ?? resolved) : name
        shortcuts.append(StartShortcut(title: finalTitle, url: resolved))
    }

    func removeShortcut(_ id: UUID) {
        shortcuts.removeAll { $0.id == id }
    }

    func updateShortcut(_ id: UUID, title: String, url: String) {
        guard let index = shortcuts.firstIndex(where: { $0.id == id }) else { return }
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return }
        let resolved = AddressBar.resolve(trimmedURL, engine: .bing).absoluteString
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        shortcuts[index].title = name.isEmpty ? (URL(string: resolved)?.host ?? resolved) : name
        shortcuts[index].url = resolved
    }

    func resetShortcuts() {
        shortcuts = Self.defaultShortcuts
    }

    @discardableResult
    func saveCustomImage(_ image: UIImage) -> Bool {
        guard let data = image.jpegData(compressionQuality: 0.86) else { return false }
        do {
            try data.write(to: Self.customImageURL, options: .atomic)
            backgroundKind = .customImage
            return true
        } catch {
            return false
        }
    }

    func clearCustomImage() {
        try? FileManager.default.removeItem(at: Self.customImageURL)
        if backgroundKind == .customImage {
            backgroundKind = .gradientMidnight
        }
    }

    var customImage: UIImage? {
        guard FileManager.default.fileExists(atPath: Self.customImageURL.path) else { return nil }
        return UIImage(contentsOfFile: Self.customImageURL.path)
    }

    private func saveShortcuts() {
        if let data = try? JSONEncoder().encode(shortcuts) {
            defaults.set(data, forKey: Keys.shortcuts)
        }
    }
}

enum WebDarkMode: String, Codable, CaseIterable, Identifiable {
    case off
    case matchAppearance
    case alwaysDark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .matchAppearance: return "跟随外观"
        case .alwaysDark: return "始终深色"
        }
    }

    var detail: String {
        switch self {
        case .off: return "网页按站点自己的浅色或深色显示。"
        case .matchAppearance: return "应用是深色时，网页也优先走深色（prefers-color-scheme）。"
        case .alwaysDark: return "无论应用外观如何，都优先请求网页深色。"
        }
    }
}
