import SwiftUI

@main
struct SSHBrowserApp: App {
    @StateObject private var model = BrowserModel()

    var body: some Scene {
        WindowGroup {
            BrowserChrome()
                .environmentObject(model)
                .environmentObject(model.routes)
                .environmentObject(model.progress)
                .environmentObject(model.prefs)
                .environmentObject(model.startPage)
                .environmentObject(model.googleAccount)
                .environmentObject(model.favicons)
        }
    }
}
