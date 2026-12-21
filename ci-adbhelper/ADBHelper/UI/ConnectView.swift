import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var model: AppModel

    @State private var host: String = UserDefaults.standard.string(forKey: "lastHost") ?? ""
    @State private var portText: String = UserDefaults.standard.string(forKey: "lastPort") ?? "5555"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("手机 IP，例如 192.168.1.23", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    TextField("端口，默认 5555", text: $portText)
                        .keyboardType(.numberPad)
                } header: {
                    Text("设备地址")
                }

                Section {
                    Button(action: startConnect) {
                        HStack {
                            Text(model.connState == .connecting ? "连接中…" : "连接")
                            Spacer()
                            if model.connState == .connecting {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(host.isEmpty || model.connState == .connecting || model.isConnected)

                    if model.isConnected {
                        Button("断开连接", role: .destructive) {
                            model.disconnect()
                        }
                    }
                }

                Section {
                    statusRow
                } header: {
                    Text("状态")
                }

                Section {
                    Text("1. 手机和 iPhone 连同一个 Wi-Fi")
                    Text("2. 手机打开「开发者选项 → USB 调试」")
                    Text("3. 用数据线连电脑，执行 adb tcpip 5555，然后拔线")
                    Text("4. 回本页填手机 IP → 连接 → 手机上点「允许」")
                } header: {
                    Text("首次使用（必须先做第 3 步）")
                } footer: {
                    Text("Android 11 及以上的「无线调试 + 配对码」本版本未实现，所以先用电脑把 5555 端口打开。")
                }
            }
            .navigationTitle("ADB 助手")
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch model.connState {
        case .idle:
            Text("未连接").foregroundColor(.secondary)

        case .connecting:
            Text("正在握手，等待手机弹出「允许调试」…").foregroundColor(.orange)

        case .connected:
            VStack(alignment: .leading, spacing: 4) {
                Label("已连接", systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green)
                if !model.deviceSummary.isEmpty {
                    Text(model.deviceSummary)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

        case .failed(let message):
            Text(message)
                .font(.footnote)
                .foregroundColor(.red)
        }
    }

    private func startConnect() {
        let port = UInt16(portText) ?? 5555
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else { return }
        model.connect(host: cleanHost, port: port)
    }
}
