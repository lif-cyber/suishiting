import SwiftUI
import UniformTypeIdentifiers

struct AppsView: View {
    @EnvironmentObject var model: AppModel

    @State private var search = ""
    @State private var showImporter = false
    @State private var selected: AppEntry?
    @State private var sortByName = true

    private var filtered: [AppEntry] {
        var list = model.apps
        if !search.isEmpty {
            let key = search.lowercased()
            list = list.filter {
                $0.name.lowercased().contains(key) || $0.packageName.lowercased().contains(key)
            }
        }
        return list.sorted { a, b in
            if sortByName {
                let result = a.name.localizedStandardCompare(b.name)
                return result == .orderedSame ? a.packageName < b.packageName : result == .orderedAscending
            }
            return a.packageName < b.packageName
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
                    ForEach(grouped, id: \.letter) { group in
                        Section {
                            ForEach(group.items) { entry in
                                Button {
                                    selected = entry
                                } label: {
                                    row(entry)
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            HStack {
                                Text(group.letter)
                                Spacer()
                                Text("\(group.items.count)")
                                    .foregroundColor(.secondary)
                            }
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
                    Menu {
                        Toggle("显示系统应用", isOn: Binding(
                            get: { model.includeSystemApps },
                            set: { model.setIncludeSystem($0) }
                        ))
                        Toggle("按名称排序", isOn: $sortByName)
                        Button {
                            Task { await model.refreshApps(includeSystem: model.includeSystemApps) }
                        } label: {
                            Label("刷新列表", systemImage: "arrow.clockwise")
                        }
                        .disabled(!model.isConnected)
                        Divider()
                        Button {
                            showImporter = true
                        } label: {
                            Label("安装 APK…", systemImage: "square.and.arrow.down")
                        }
                        .disabled(!model.isConnected)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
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

    private var grouped: [(letter: String, items: [AppEntry])] {
        var buckets: [String: [AppEntry]] = [:]
        for entry in filtered {
            let first = entry.name.first.map { String($0).uppercased() } ?? "#"
            let key = first.range(of: "^[A-Z]$", options: .regularExpression) != nil ? first : "#"
            buckets[key, default: []].append(entry)
        }
        return buckets.keys.sorted().map { key in
            (letter: key, items: buckets[key] ?? [])
        }
    }

    // MARK: - 行

    private var countText: String {
        let total = model.apps.count
        let shown = filtered.count
        let kind = model.includeSystemApps ? "含系统应用" : "仅第三方"
        if search.isEmpty {
            return "共 \(total) 个（\(kind)）"
        }
        return "匹配 \(shown) / 共 \(total) 个（\(kind)）"
    }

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
