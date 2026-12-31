import SwiftUI
import UIKit

struct ConnectView: View {
    @EnvironmentObject var model: AppModel

    @State private var host: String = UserDefaults.standard.string(forKey: "lastHost") ?? ""
    @State private var portText: String = UserDefaults.standard.string(forKey: "lastPort") ?? "5555"
    @State private var prefillNote: String = ""
    @State private var didPrefill = false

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

                    if let hint = model.staleAddressHint(host: host) {
                        Text(hint)
                            .font(.footnote)
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text("设备地址")
                } footer: {
                    Text(prefillNote.isEmpty ? "扫描用的是 iPhone 当前的 Wi-Fi / 热点网段，跟这个输入框里的地址无关。" : prefillNote)
                }

                Section {
                    Button(action: startScan) {
                        HStack {
                            Label("扫描局域网找设备", systemImage: "dot.radiowaves.left.and.right")
                            Spacer()
                            if model.scanning { ProgressView() }
                        }
                    }
                    .disabled(model.scanning || model.connState == .connecting)

                    if !model.scanMessage.isEmpty {
                        Text(model.scanMessage)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }

                    ForEach(model.scanResults) { hit in
                        Button {
                            host = hit.ip
                            portText = String(UInt16(portText) ?? 5555)
                            model.toast = hit.isADB
                                ? "已填入 \(hit.ip)，点下面「连接」"
                                : "\(hit.ip) 不是 ADB 设备，仍然填进去了，但多半连不上"
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: hit.isADB ? "iphone" : "wifi.router")
                                    .foregroundColor(hit.isADB ? .blue : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(hit.ip).monospacedDigit()
                                    Text(hit.label)
                                        .font(.caption2)
                                        .foregroundColor(hit.isADB ? .green : .secondary)
                                }
                                Spacer()
                                Text("填入").font(.caption).foregroundColor(.blue)
                            }
                        }
                    }
                } header: {
                    Text("自动发现")
                } footer: {
                    Text("扫描只找 5555 端口（老式 adb tcpip）。前提：设备已用电脑执行过 adb tcpip 5555，且和 iPhone 在同一个 Wi-Fi / 热点下。")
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

                    if model.connState == .connecting && !model.connectingHint.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            ProgressView().scaleEffect(0.7)
                            Text(model.connectingHint)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }

                    if model.connState == .connecting && model.awaitingApproval {
                        Button {
                            model.retryAfterApproval(host: host.trimmingCharacters(in: .whitespaces),
                                                     port: UInt16(portText) ?? 5555)
                        } label: {
                            Label("我已在设备上点「允许」，立即重连", systemImage: "checkmark.circle")
                        }
                        .buttonStyle(.borderedProminent)
                        Text("公钥已经交给设备。设备点了「允许」之后，有的车机不会自动续上这条连接——点这个按钮，用同一把钥匙重连，第二次就不会再弹窗、直接连上。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }

                    Picker("授权方式", selection: Binding(
                        get: { model.pubkeyStyle },
                        set: { model.pubkeyStyle = $0 }
                    )) {
                        ForEach(ADBKey.PubKeyStyle.allCases, id: \.self) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("连不上就换一档再点连接：三档之间的区别只是「交给车机的那串公钥」写法不同，签名和密钥都不变，所以三档都可以放心试。")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    Button {
                        model.loadMyPublicKey()
                    } label: {
                        Label("复制本机公钥（核对授权用）", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    if !model.myPublicKeyText.isEmpty {
                        Button {
                            UIPasteboard.general.string = model.myPublicKeyText
                            model.appendTrace("[user] 已复制本机公钥")
                        } label: {
                            Label("点这里复制到剪贴板", systemImage: "square.on.square")
                        }
                        .buttonStyle(.borderedProminent)
                        Text("把这段贴到甲壳虫的命令里，和车机 /data/misc/adb/adb_keys 里的记录比一比：有这一段就是车机记了、没记就是车机没写进去。")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }

                    if model.connState == .connecting {
                        Button("取消连接", role: .destructive) {
                            model.cancelConnect()
                        }
                    }

                    if model.isConnected {
                        Button("断开连接", role: .destructive) {
                            model.disconnect()
                        }
                    }
                }

                Section {
                    Button {
                        model.resetKey()
                        model.toast = "已清除本机密钥，重连时会重新弹授权"
                    } label: {
                        Label("清除本机密钥（重新授权）", systemImage: "key.slash")
                    }
                    Text("设备一直要求授权、点了允许也没用的时候，先清一次再连。")
                        .font(.footnote)
                        .foregroundColor(.secondary)

                    Text("连接时会自动轮流试 3 种握手顺序（标准 / 先交公钥 / 只签名），哪种能通就用哪种，不用你选。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                } header: {
                    Text("授权排障")
                }

                if !model.traceLines.isEmpty {
                    Section {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(model.traceLines.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(.caption2, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .frame(maxHeight: 220)

                        Button {
                            UIPasteboard.general.string = model.traceLines.joined(separator: "\n")
                            model.toast = "诊断日志已复制"
                        } label: {
                            Label("复制诊断日志", systemImage: "doc.on.doc")
                        }
                        Button(role: .destructive) {
                            model.clearTrace()
                        } label: {
                            Label("清空日志", systemImage: "trash")
                        }
                    } header: {
                        Text("诊断日志")
                    } footer: {
                        Text("连不上时把这里复制给我，就能看出设备到底回了什么。")
                    }
                }

                if !model.connectionHistory.isEmpty && !model.isConnected {
                    Section {
                        ForEach(model.connectionHistory) { record in
                            Button {
                                host = record.host
                                portText = String(record.port)
                                model.connect(host: record.host, port: record.port)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .foregroundColor(.blue)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.summary)
                                            .font(.subheadline)
                                            .lineLimit(1)
                                        Text(record.address)
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                            .monospacedDigit()
                                    }
                                    Spacer()
                                    Text("直连").font(.caption).foregroundColor(.blue)
                                }
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    model.removeConnection(record)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        Text("最近连接")
                    } footer: {
                        Text("点一下直接重连；左滑可以删掉这条记录。")
                    }
                }

                Section {
                    statusRow
                } header: {
                    Text("状态")
                }

                if let detail = model.deviceDetail, model.isConnected {
                    Section {
                        infoLine("品牌 / 型号", detail.summary)
                        infoLine("Android", "\(detail.android)（API \(detail.sdk)）")
                        infoLine("分辨率", detail.resolution)
                        infoLine("存储", detail.storage)
                        infoLine("CPU 架构", detail.cpuAbi)
                    } header: {
                        Text("设备信息")
                    }
                }

                Section {
                    Text("1. 手机和 iPhone 连同一个 Wi-Fi")
                    Text("2. 手机打开「开发者选项 → USB 调试」")
                    Text("3. 用数据线连电脑，执行 adb tcpip 5555，然后拔线")
                    Text("4. 回本页点「扫描局域网」或手填 IP → 连接 → 手机上点「允许」")
                } header: {
                    Text("首次使用（必须先做第 3 步）")
                } footer: {
                    Text("Android 11 及以上的「无线调试 + 配对码」本版本未实现，所以先用电脑把 5555 端口打开。")
                }
            }
            .navigationTitle("ADB 助手")
            .onAppear {
                model.refreshNetworkPrefix()
                applySmartPrefill()
            }
            .onChange(of: model.scanResults) { results in
                // 扫到东西而且输入框是空的 / 还在填着别的网段的旧地址，就自动填第一台
                guard let first = results.first else { return }
                let prefix = LANScanner.localPrefix() ?? ""
                let hostPrefix = LANScanner.prefix(of: host)
                if host.isEmpty || (hostPrefix != nil && hostPrefix != prefix) {
                    host = first.ip
                    model.toast = first.isADB
                        ? "已把扫描到的 \(first.ip) 填好，点「连接」"
                        : "扫到的 \(first.ip) 不是 ADB 设备，已经填好了但别抱太大希望"
                }
            }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch model.connState {
        case .idle:
            HStack(spacing: 8) {
                Circle().fill(Color.gray).frame(width: 8, height: 8)
                Text("未连接").foregroundColor(.secondary)
            }

        case .connecting:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text(model.connectingSeconds > 0 ? "正在握手…（已 \(model.connectingSeconds) 秒）" : "正在握手…")
                        .foregroundColor(.orange)
                }
                Text("手机可能弹出了「允许 USB 调试」，记得勾选「一律允许」")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

        case .connected:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle().fill(Color.green).frame(width: 8, height: 8)
                    Text("已连接").font(.headline)
                }
                if !model.deviceSummary.isEmpty {
                    Text(model.deviceSummary)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    Text("连接失败").font(.headline)
                }
                Text(message)
                    .font(.footnote)
                    .foregroundColor(.red)
            }
        }
    }

    private func infoLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .foregroundColor(.secondary)
                .frame(width: 96, alignment: .leading)
            Text(value.isEmpty ? "-" : value)
                .font(.footnote)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }

    /// 启动时的智能填充：上次那台设备在当前网段就填上，不在就清空并说明原因
    private func applySmartPrefill() {
        guard !didPrefill else { return }
        didPrefill = true

        let saved = UserDefaults.standard.string(forKey: "lastHost") ?? ""
        guard !saved.isEmpty else { return }

        let nowPrefix = LANScanner.localPrefix()
        let savedPrefix = LANScanner.prefix(of: saved)

        if let nowPrefix, let savedPrefix, savedPrefix != nowPrefix {
            if host == saved { host = "" }
            prefillNote = "上次连的是 \(saved)（\(savedPrefix)x 网段），你现在在 \(nowPrefix)x 网段，旧地址已清空，直接扫描就行"
        } else if let savedPrefix {
            prefillNote = "上次连过 \(saved)（\(savedPrefix)x 网段），已自动填好"
        }
    }

    private func startScan() {        hideKeyboard()
        model.scanLAN(port: UInt16(portText) ?? 5555)
    }

    private func startConnect() {
        guard let port = UInt16(portText), port > 0 else {
            model.toast = "端口要填数字，例如 5555"
            return
        }
        hideKeyboard()
        model.connect(host: host.trimmingCharacters(in: .whitespaces), port: port)
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }
}
