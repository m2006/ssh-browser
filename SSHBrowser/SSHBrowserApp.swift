import SwiftUI
import UIKit

@main
struct SSHBrowserApp: App {
    @StateObject private var model = BrowserModel()

    init() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            BrowserChrome()
                .environmentObject(model)
                .environmentObject(model.routes)
                .environmentObject(model.progress)
                .environmentObject(model.prefs)
                .environmentObject(model.startPage)
                .environmentObject(model.favicons)
                .tint(LanTheme.accent)
        }
    }
}
