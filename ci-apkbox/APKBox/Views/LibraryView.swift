import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// APK 图标（带玻璃底与回退字母）
struct AppIconView: View {
    @EnvironmentObject private var store: AppStore
    let app: APKInfo
    var size: CGFloat = 56
    var radius: CGFloat = 16

    var body: some View {
        Group {
            if let url = store.iconURL(for: app), let img = UIImage(contentsOfFile: url.path) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Theme.accentGradient
                    Text(String(app.displayName.prefix(1)))
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.black.opacity(0.75))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
        )
    }
}

struct LibraryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var query = ""
    @State private var showingImporter = false
    @State private var selected: APKInfo?
    @State private var showError = false

    private var filtered: [APKInfo] {
        guard !query.isEmpty else { return store.apps }
        return store.apps.filter {
            $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.packageName.localizedCaseInsensitiveContains(query)
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    if store.importing {
                        importingBanner
                    }
                    if filtered.isEmpty {
                        emptyState
                    } else {
                        grid
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .background(Color.clear)
            .navigationTitle("APK 盒子")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingImporter = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: Self.apkTypes,
                          allowsMultipleSelection: true) { result in
                handleImport(result)
            }
            .sheet(item: $selected) { app in
                AppDetailView(app: app)
                    .environmentObject(store)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .alert("出错了", isPresented: $showError) {
                Button("好", role: .cancel) { store.lastError = nil }
            } message: {
                Text(store.lastError ?? "")
            }
        }
    }

    static var apkTypes: [UTType] {
        var types: [UTType] = []
        if let t = UTType(filenameExtension: "apk") { types.append(t) }
        if let t = UTType(filenameExtension: "xapk") { types.append(t) }
        types.append(.data)
        return types
    }

    // MARK: - 区块

    private var header: some View {
        GlassCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Android 运行空间")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                        Text("导入 APK，交给 QEMU 引擎启动")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.accentGradient)
                }

                HStack(spacing: 10) {
                    stat("\(store.apps.count)", "已装应用")
                    stat(store.totalSizeText, "占用空间")
                    stat(RuntimeRegistry.shared.hasJIT ? "JIT" : "无 JIT", "加速状态")
                }

                TextField("搜索应用或包名", text: $query)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )
                    .foregroundStyle(.white)
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
    }

    private var importingBanner: some View {
        HStack(spacing: 10) {
            ProgressView().tint(Theme.accent)
            Text(store.importMessage ?? "解析中…")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06)))
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(filtered) { app in
                Button { selected = app } label: { card(app) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            store.delete(app)
                        } label: {
                            Label("卸载", systemImage: "trash")
                        }
                    }
            }
        }
    }

    private func card(_ app: APKInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                AppIconView(app: app)
                Spacer()
                Text(app.versionName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Text(app.displayName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(app.packageName)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
            HStack(spacing: 6) {
                Pill(text: app.sizeText, color: Theme.accent2)
                if let abi = app.abis.first { Pill(text: abi, color: Theme.success) }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                )
        )
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(.system(size: 46))
                .foregroundStyle(Theme.accentGradient)
            Text("还没有导入 APK")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
            Text("点右上角 +，从「文件」里选择 .apk / .xapk\n（可多选，会逐个解析包名、版本与图标）")
                .font(.system(size: 13))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.55))
            Button {
                showingImporter = true
            } label: {
                Text("导入 APK")
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.top, 4)
        }
        .padding(26)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
                        .foregroundStyle(Color.white.opacity(0.15))
                )
        )
    }

    // MARK: - 导入

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            Task {
                for url in urls {
                    await store.importAPK(from: url)
                }
                if store.lastError != nil { showError = true }
            }
        case .failure(let error):
            store.lastError = error.localizedDescription
            showError = true
        }
    }
}
