import SwiftUI
import UIKit

struct TerminalView: View {
    @EnvironmentObject var model: AppModel

    @State private var input = ""
    @FocusState private var focused: Bool

    private struct Quick: Identifiable {
        let id = UUID()
        let command: String
        let hint: String
    }

    private let quickCommands: [Quick] = [
        Quick(command: "pm list packages -3", hint: "第三方应用"),
        Quick(command: "dumpsys battery", hint: "电池"),
        Quick(command: "wm size", hint: "分辨率"),
        Quick(command: "df -h /data", hint: "存储占用"),
        Quick(command: "getprop ro.product.model", hint: "机型"),
        Quick(command: "settings get global device_name", hint: "设备名"),
        Quick(command: "logcat -d -t 60", hint: "最近日志")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if model.terminalLines.isEmpty {
                                hintBlock
                            }

                            ForEach(model.terminalLines) { line in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("$ " + line.command)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundColor(.blue)
                                        Spacer(minLength: 4)
                                        Button {
                                            UIPasteboard.general.string = line.output
                                            model.toast = "已复制输出"
                                        } label: {
                                            Image(systemName: "doc.on.doc")
                                                .font(.caption2)
                                        }
                                        .buttonStyle(.borderless)
                                    }
                                    Text(line.output.isEmpty ? "(无输出)" : line.output)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(line.failed ? .red : .primary)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(10)
                                .background(Color.gray.opacity(0.08))
                                .cornerRadius(10)
                                .id(line.id)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                    .onChange(of: model.terminalLines.count) { _ in
                        if let last = model.terminalLines.last {
                            withAnimation {
                                proxy.scrollTo(last.id, anchor: .bottom)
                            }
                        }
                    }
                }

                Divider()

                if !model.favoriteCommands.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundColor(.yellow)
                            ForEach(model.favoriteCommands, id: \.self) { command in
                                Button {
                                    input = command
                                    focused = true
                                } label: {
                                    Text(command)
                                        .font(.system(size: 11, design: .monospaced))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(Color.yellow.opacity(0.16))
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        model.toggleFavorite(command)
                                    } label: {
                                        Label("取消收藏", systemImage: "star.slash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickCommands) { item in
                            Button {
                                input = item.command
                                focused = true
                            } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.hint).font(.caption2).foregroundColor(.secondary)
                                    Text(item.command)
                                        .font(.system(size: 11, design: .monospaced))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.gray.opacity(0.14))
                                .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }

                if !model.commandHistory.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("最近")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                            ForEach(Array(model.commandHistory.prefix(6)), id: \.self) { command in
                                Button {
                                    input = command
                                    focused = true
                                } label: {
                                    Text(command)
                                        .font(.system(size: 11, design: .monospaced))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.blue.opacity(0.12))
                                        .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                            }
                            Button {
                                model.clearHistory()
                            } label: {
                                Image(systemName: "xmark.circle")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                    }
                }

                HStack(spacing: 8) {
                    TextField("输入命令，例如 pm list packages -3", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focused)
                        .onSubmit { send() }

                    Button {
                        model.toggleFavorite(input)
                        model.toast = model.isFavorite(input) ? "已收藏这条命令" : "已取消收藏"
                    } label: {
                        Image(systemName: model.isFavorite(input) ? "star.fill" : "star")
                            .foregroundColor(.yellow)
                    }
                    .buttonStyle(.borderless)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)

                    Button {
                        send()
                    } label: {
                        if model.runningCommand {
                            ProgressView()
                        } else {
                            Text("运行")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty
                              || !model.isConnected
                              || model.runningCommand)
                }
                .padding(12)
            }
            .navigationTitle("ADB 命令")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            if let last = model.terminalLines.last {
                                UIPasteboard.general.string = last.output
                                model.toast = "已复制最后一条输出"
                            }
                        } label: {
                            Label("复制最后一条输出", systemImage: "doc.on.doc")
                        }
                        .disabled(model.terminalLines.isEmpty)

                        Button(role: .destructive) {
                            model.clearTerminal()
                        } label: {
                            Label("清空全部", systemImage: "trash")
                        }
                        .disabled(model.terminalLines.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
    }

    private var hintBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("在这里敲 adb shell 命令")
                .font(.footnote)
                .foregroundColor(.secondary)
            Text("省略前面的 adb shell，直接写后面的部分。\n超过 20 秒的命令会被强制中断，避免界面卡死。")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private func send() {
        let command = input
        input = ""
        model.run(command)
    }
}
