import SwiftUI

struct RootView: View {
    @State private var tab: Int = 0

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            // 顶部氛围光
            RadialGradient(colors: [Theme.accent2.opacity(0.22), .clear],
                           center: .topLeading, startRadius: 4, endRadius: 420)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            TabView(selection: $tab) {
                LibraryView()
                    .tabItem { Label("应用库", systemImage: "square.grid.2x2.fill") }
                    .tag(0)
                EnvironmentView()
                    .tabItem { Label("运行环境", systemImage: "cpu") }
                    .tag(1)
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape.fill") }
                    .tag(2)
            }
        }
        .toolbarBackground(.visible, for: .tabBar)
    }
}
