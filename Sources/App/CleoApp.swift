import SwiftUI

@main
struct CleoApp: App {
    @StateObject private var model = AppModel()
    @ObservedObject private var settings = AppSettings.shared

    var body: some Scene {
        WindowGroup {
            CleoScreen()
                .environmentObject(model)
                .preferredColorScheme(settings.appTheme.scheme)
        }
    }
}
