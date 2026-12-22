import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("appearance") private var appearance: String = "dark"
    @State private var cleared = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    appearanceCard
                    storageCard
                    aboutCard
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private var appearanceCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "外观")
                Picker("主题", selection: $appearance) {
                    Text("深色").tag("dark")
                    Text("浅色").tag("light")
                    Text("跟随系统").tag("system")
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var storageCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "存储")
                HStack {
                    Text("已装应用")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Text("\(store.apps.count) 个 · \(store.totalSizeText)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Button {
                    clearImported()
                    cleared = true
                } label: {
                    Label(cleared ? "已清理" : "清理全部导入数据", systemImage: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .background(RoundedRectangle(cornerRadius: 13).fill(Color.red.opacity(0.14)))
                .foregroundStyle(Color.red.opacity(0.9))
            }
        }
    }

    private var aboutCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "关于")
                HStack {
                    Text("版本")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Text("1.0.0 (1)")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
                Text("本项目在架构上参考了以下开源工程：")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                link("utmapp/UTM · QEMU 虚拟机", "https://github.com/utmapp/UTM")
                link("Leviidev/Husk · APK 原生翻译层", "https://github.com/Leviidev/Husk")
                link("LiveContainer · 容器与 JIT", "https://github.com/LiveContainer/LiveContainer")
                link("ish-app/ish · 用户态模拟", "https://github.com/ish-app/ish")
                Text("APK 为 Android 包格式，iOS 无法原生安装；这里的做法是在虚拟机/翻译层里运行。")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
    }

    private func link(_ title: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 12.5))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.3))
            }
            .foregroundStyle(Theme.accent)
        }
    }

    private func clearImported() {
        for app in store.apps { store.delete(app) }
    }
}
