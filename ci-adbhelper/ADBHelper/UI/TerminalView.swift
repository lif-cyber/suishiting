import SwiftUI

struct TerminalView: View {
    @EnvironmentObject var model: AppModel

    @State private var input = ""
    @FocusState private var focused: Bool

    private let quickCommands: [String] = [
        "pm list packages -3",
        "dumpsys battery",
        "getprop ro.product.model",
        "wm size",
        "df -h",
        "logcat -d -t 50"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if model.terminalLines.isEmpty {
                                Text("在这里敲 adb shell 命令，例如 pm list packages -3")
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }

                            ForEach(model.terminalLines) { line in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("$ " + line.command)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(.blue)
                                    Text(line.output.isEmpty ? "(无输出)" : line.output)
                                        .font(.system(.caption, design: .monospaced))
                                        .foregroundColor(line.failed ? .red : .primary)
                                        .textSelection(.enabled)
                                }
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

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickCommands, id: \.self) { command in
                            Button(command) {
                                input = command
                                focused = true
                            }
                            .font(.caption2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.gray.opacity(0.16))
                            .cornerRadius(8)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }

                HStack(spacing: 8) {
                    TextField("输入命令", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focused)
                        .onSubmit { send() }

                    Button("运行") { send() }
                        .buttonStyle(.borderedProminent)
                        .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || !model.isConnected)
                }
                .padding(12)
            }
            .navigationTitle("ADB 命令")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("清空") { model.clearTerminal() }
                        .disabled(model.terminalLines.isEmpty)
                }
            }
        }
    }

    private func send() {
        let command = input
        input = ""
        model.run(command)
    }
}
