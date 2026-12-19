import SwiftUI

@main
struct SuishitingApp: App {
    init() {
        // Siri / 快捷指令 / 主屏小组件按钮的 Intent 在 App 进程里执行，
        // 启动时把真正的播放逻辑交给 Shared 里的桥
        PlayIntentBridge.runner = { action in
            await MainActor.run {
                MusicEngine.shared.performShortcut(action)
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(nil)
        }
    }
}
