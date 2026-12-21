import SwiftUI

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            ConnectView()
                .tabItem { Label("连接", systemImage: "wifi") }
                .tag(0)

            AppsView()
                .tabItem { Label("应用", systemImage: "square.grid.2x2") }
                .tag(1)

            TerminalView()
                .tabItem { Label("命令", systemImage: "terminal") }
                .tag(2)
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.footnote)
                    .foregroundColor(.white)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.85))
                    .cornerRadius(10)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 70)
                    .onTapGesture { model.toast = nil }
            }
        }
    }
}
