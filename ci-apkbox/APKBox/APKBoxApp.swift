import SwiftUI

@main
struct APKBoxApp: App {
    @StateObject private var store = AppStore()
    @AppStorage("appearance") private var appearance: String = "dark"

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(colorScheme)
                .tint(Theme.accent)
        }
    }
}
