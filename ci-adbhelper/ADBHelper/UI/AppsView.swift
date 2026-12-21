import SwiftUI
import UniformTypeIdentifiers

struct AppsView: View {
    @EnvironmentObject var model: AppModel

    @State private var search = ""
    @State private var showImporter = false
    @State private var selected: AppEntry?

    private var filtered: [AppEntry] {
        if search.isEmpty { return model.apps }
        let key = search.lowercased()
        return model.apps.filter {
            $0.name.lowercased().contains(key) || $0.packageName.lowercased().contains(key)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if !model.isConnected {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("还没连接设备").font(.headline)
                            Text("先到「连接」页填手机 IP 并连接")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                } else if model.loadingApps && model.apps.isEmpty {
                    Section {
                        HStack {
                            ProgressView()
                            Text("读取应用列表…").foregroundColor(.secondary)
                        }
                    }
                } else if filtered.isEmpty {
                    Section {
                        Text(model.apps.isEmpty ? "列表为空，下拉刷新重试" : "没有匹配的应用")
                            .foregroundColor(.secondary)
                    }
                } else {
                    Section {
                        ForEach(filtered) { entry in
                            Button {
                                selected = entry
                            } label: {
                                row(entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .refreshable {
                await model.refreshApps()
            }
            .searchable(text: $search,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜应用名或包名")
            .navigationTitle("应用")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .disabled(!model.isConnected)
                }
            }
            .overlay { installOverlay }
            .sheet(item: $selected) { entry in
                AppDetailView(entry: entry)
                    .environmentObject(model)
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: false) { result in
                handleImport(result)
            }
            .task {
                if model.isConnected && model.apps.isEmpty {
                    await model.refreshApps()
                }
            }
        }
    }

    // MARK: - 行

    private func row(_ entry: AppEntry) -> some View {
        HStack(spacing: 12) {
            Text(String(entry.name.prefix(1)))
                .font(.headline)
                .foregroundColor(.white)
                .frame(width: 38, height: 38)
                .background(color(for: entry.packageName))
                .cornerRadius(9)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.body)
                    .lineLimit(1)
                Text(entry.packageName)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if !entry.versionCode.isEmpty {
                Text("v" + entry.versionCode)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func color(for text: String) -> Color {
        let palette: [Color] = [.blue, .green, .orange, .pink, .purple, .teal, .indigo, .brown]
        var hash = 0
        for scalar in text.unicodeScalars {
            hash = (hash &* 31 &+ Int(scalar.value)) & 0x7FFFFFFF
        }
        return palette[hash % palette.count]
    }

    // MARK: - 安装进度

    @ViewBuilder
    private var installOverlay: some View {
        if let progress = model.installProgress {
            VStack(spacing: 10) {
                Text("正在安装").font(.headline)
                Text(model.installingName)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                ProgressView(value: progress)
                    .frame(width: 220)
                Text("\(Int(progress * 100))%")
                    .font(.caption)
                    .monospacedDigit()
            }
            .padding(22)
            .background(.regularMaterial)
            .cornerRadius(14)
            .shadow(radius: 12)
        }
    }

    // MARK: - 选择 APK

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            guard url.pathExtension.lowercased() == "apk" else {
                model.toast = "请选择 .apk 文件"
                return
            }

            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }

            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: temp)
            do {
                try FileManager.default.copyItem(at: url, to: temp)
                model.install(url: temp, name: url.deletingPathExtension().lastPathComponent)
            } catch {
                model.toast = "读取文件失败：" + error.localizedDescription
            }

        case .failure(let error):
            model.toast = error.localizedDescription
        }
    }
}
