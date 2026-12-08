import SwiftUI
import UniformTypeIdentifiers

/// iOS 16 可用的空状态占位（ContentUnavailableView 要 iOS 17）
struct EmptyHint: View {
    var title: String
    var symbol: String
    var note: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(SST.tertiary)
            Text(title).font(SST.font(15, .semibold)).foregroundStyle(SST.ink)
            Text(note).font(SST.mini).foregroundStyle(SST.sub).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .listRowBackground(Color.clear)
    }
}

// MARK: - 设置（五组）
struct SettingsView: View {
    @ObservedObject private var library = Library.shared
    @State private var showHealth = false

    private let lyricColors: [(String, UInt32)] = [
        ("珊瑚红", 0xFA2D48), ("苹果蓝", 0x0A84FF), ("Spotify 绿", 0x1ED760),
        ("橙", 0xFF6B35), ("紫", 0x8B5CF6), ("粉", 0xEC4899)
    ]

    var body: some View {
        Form {
            Section("播放") {
                Toggle("自动续播（队列放完接着推）", isOn: Binding(
                    get: { Player.shared.autoContinue },
                    set: { Player.shared.autoContinue = $0 }
                ))
                .tint(SST.accent)
                NavigationLink("播放倍速") { rateList }
                NavigationLink("睡眠定时") { sleepList }
                LabeledContent("后台播放", value: "已开启")
            }

            Section("外观") {
                Picker("主题", selection: $library.appearance) {
                    ForEach(AppearanceMode.allCases, id: \.self) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()

                Picker("歌词配色", selection: $library.lyricColorHex) {
                    ForEach(lyricColors, id: \.1) { pair in
                        Text(pair.0).tag(pair.1)
                    }
                }
            }

            Section("音源") {
                ForEach(Source.allCases, id: \.self) { s in
                    Toggle(s.name, isOn: Binding(
                        get: { library.isOn(s.rawValue) },
                        set: { library.setSource(s.rawValue, on: $0) }
                    ))
                    .tint(SST.accent)
                }
                NavigationLink("音源引擎") { ScriptsView() }
                NavigationLink("音源优先级") { SourceOrderView() }
                Button("音源体检") { showHealth = true }
                    .foregroundStyle(SST.accent)
            }

            Section("下载与排查") {
                NavigationLink("下载中心") { DownloadCenterView() }
                NavigationLink("诊断日志") { DiagnosticsView() }
            }

            Section("数据") {
                Button("清空播放记录", role: .destructive) { library.clearHistory() }
                Button("恢复默认设置", role: .destructive) { library.resetAll() }
            }

            Section("关于") {
                LabeledContent("版本", value: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "—")
                LabeledContent("构建", value: ((Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "—") + " · SwiftUI")
                LabeledContent("许可", value: "MIT")
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .navigationTitle("设置").hidesBottomBars()
        .sheet(isPresented: $showHealth) {
            NavigationStack { HealthView() }
        }
    }

    private var rateList: some View {
        List([0.5, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
            Button(String(format: "%.2gx", r)) { Player.shared.setRate(Float(r)) }
        }
        .navigationTitle("播放倍速")
    }

    private var sleepList: some View {
        List([15, 30, 60], id: \.self) { m in
            Button("\(m) 分钟后暂停") {
                Task {
                    try? await Task.sleep(nanoseconds: UInt64(m) * 60 * 1_000_000_000)
                    if Player.shared.isPlaying { Player.shared.toggle() }
                }
            }
        }
        .navigationTitle("睡眠定时")
    }
}

// MARK: - 本地音乐
struct LocalView: View {
    @ObservedObject private var library = Library.shared
    @State private var importing = false
    @State private var errorText: String?

    var body: some View {
        List {
            if library.localFiles.isEmpty {
                EmptyHint(title: "还没有导入本地音乐", symbol: "folder",
                          note: "点右上角「导入」，同名 .lrc 会一起读")
            }
            ForEach(library.localFiles) { f in
                Button {
                    let songs = library.localFiles.map { Song.local(path: $0.path, name: $0.name) }
                    if let s = songs.first(where: { $0.sid == "file://" + f.path }) {
                        Task { await Player.shared.play(s, in: songs) }
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).font(SST.font(15, .semibold)).foregroundStyle(SST.ink)
                            Text("本机文件").font(SST.mini).foregroundStyle(SST.sub)
                        }
                        Spacer()
                    }
                }
            }
            .onDelete { idx in
                for i in idx { try? FileManager.default.removeItem(atPath: library.localFiles[i].path) }
                library.localFiles.remove(atOffsets: idx)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .navigationTitle("本地音乐").hidesBottomBars()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("导入") { importing = true } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            Task { @MainActor in
                guard case .success(let urls) = result else { return }
                let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                for u in urls {
                    let dst = dir.appendingPathComponent(u.lastPathComponent)
                    try? FileManager.default.copyItem(at: u, to: dst)
                    library.addLocal(.init(name: u.lastPathComponent, path: dst.path))
                }
            }
        }
    }
}

// MARK: - 已下载
struct DownloadsView: View {
    @ObservedObject private var library = Library.shared

    var body: some View {
        List {
            if library.downloads.isEmpty {
                EmptyHint(title: "还没有下载", symbol: "arrow.down.circle",
                          note: "播放页点「下载」，或列表长按 → 下载")
            }
            ForEach(library.downloads) { d in
                Button {
                    let songs = library.downloads.map { Song.local(path: $0.path, name: $0.name) }
                    if let s = songs.first(where: { $0.sid == "file://" + d.path }) {
                        Task { await Player.shared.play(s, in: songs) }
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.name).font(SST.font(15, .semibold)).foregroundStyle(SST.ink)
                            Text("\(d.artist) · \(fileSize(d.path))")
                                .font(SST.mini).foregroundStyle(SST.sub)
                        }
                        Spacer()
                    }
                }
            }
            .onDelete { idx in
                for i in idx { library.removeDownload(library.downloads[i].path) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .navigationTitle("已下载").hidesBottomBars()
    }

    private func fileSize(_ path: String) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let bytes = (attrs?[.size] as? NSNumber)?.doubleValue ?? 0
        return String(format: "%.1f MB", bytes / 1_048_576)
    }
}

// MARK: - 听歌足迹（53 周热力图）
struct HeatmapView: View {
    @ObservedObject private var library = Library.shared

    private var cells: [(Date, Int)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<(53 * 7)).map { i in
            let date = cal.date(byAdding: .day, value: i - (53 * 7 - 1), to: today) ?? today
            let key = Library.dayFormatter.string(from: date)
            return (date, library.heat[key] ?? 0)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    statCard("\(library.totalPlays)", "累计播放")
                    statCard("\(library.activeDays)", "活跃天数")
                    statCard(library.busiestDay.0, "最深夜")
                }
                Text("最近 53 周").font(SST.font(17, .bold)).foregroundStyle(SST.ink)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(4.6), spacing: 2.4), count: 53), spacing: 2.4) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        RoundedRectangle(cornerRadius: 2.2)
                            .fill(SST.accent.opacity(opacity(cell.1)))
                            .frame(width: 4.6, height: 4.6)
                    }
                }
                Text("颜色越深，当天听得越多").font(SST.mini).foregroundStyle(SST.sub)
            }
            .padding(SST.page)
        }
        .background(AppBackdrop())
        .navigationTitle("听歌足迹").hidesBottomBars()
    }

    private func statCard(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(SST.font(24, .bold)).foregroundStyle(SST.ink).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(SST.mini).foregroundStyle(SST.sub)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private func opacity(_ v: Int) -> Double {
        switch v {
        case 0: return 0.05
        case 1..<2: return 0.26
        case 2..<5: return 0.46
        case 5..<10: return 0.68
        default: return 0.94
        }
    }
}

// MARK: - 音源体检
struct HealthView: View {
    @State private var rows: [Source: Sources.Probe] = [:]

    var body: some View {
        List {
            Section("免登录实测") {
                ForEach(Source.allCases, id: \.self) { s in
                    probeRow(s)
                }
            }
            Section("判定口径") {
                Text("HTTP 200/206 且体积换算 > 120 秒 = 整首；约 0.4~0.5MB 的 30~45 秒试听片段判无效")
                    .font(SST.mini).foregroundStyle(SST.sub)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .navigationTitle("音源体检").hidesBottomBars()
        .task {
            for s in Source.allCases {
                let demo = demo(s)
                let probe = await Sources.probe(demo)
                rows[s] = probe
            }
        }
    }

    private func probeRow(_ s: Source) -> some View {
        let probe = rows[s]
        let verdict = probe?.verdict ?? "排队中"
        let isGood = verdict.contains("整首")
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(s.name).font(SST.font(15, .semibold)).foregroundStyle(SST.ink)
                Text(detail(s)).font(SST.mini).foregroundStyle(SST.sub)
            }
            Spacer()
            Text(verdict)
                .font(SST.font(12, .semibold))
                .foregroundStyle(isGood ? Color.green : SST.sub)
        }
    }

    private func detail(_ s: Source) -> String {
        guard let p = rows[s] else { return "等待实测…" }
        return "\(p.host) · \(p.bytes / 1024) KB · 约 \(Int(p.secs)) 秒"
    }

    private func demo(_ s: Source) -> Song {
        switch s {
        case .qq: return Song(sid: "0039MnYb0qxYhV", src: "qq", name: "晴天", artist: "周杰伦", duration: 269)
        case .ne: return Song(sid: "2668397359", src: "ne", name: "晴天", artist: "周杰伦", duration: 269)
        case .kw: return Song(sid: "MUSIC_228627", src: "kw", name: "晴天", artist: "周杰伦", duration: 269)
        case .kg: return Song(sid: "b3a52a7a958bf0aed0ebfba2e9a818b7", src: "kg", name: "晴天", artist: "周杰伦", duration: 269)
        }
    }
}


// MARK: - 音源引擎（洛雪脚本 / 在线更新）
struct ScriptsView: View {
    @ObservedObject private var engine = ScriptEngine.shared
    @State private var manual = ""
    @State private var showAdd = false

    private var alive: Int { engine.statuses.filter { $0.alive }.count }

    var body: some View {
        List {
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("已装 \(alive) / \(engine.statuses.count) 个音源包")
                            .font(SST.font(15, .semibold))
                        Text(engine.message.isEmpty
                             ? (engine.manifestHost.isEmpty ? "脚本只负责取链，搜索与榜单仍走原生" : "清单来源：\(engine.manifestHost)")
                             : engine.message)
                            .font(SST.mini).foregroundStyle(SST.sub)
                    }
                    Spacer()
                    if engine.busy { ProgressView().scaleEffect(0.8) }
                }
                Button("检查更新") { Task { await engine.refresh(force: true) } }
                Button("添加自定义脚本") { showAdd = true }
            }

            Section("脚本") {
                if engine.statuses.isEmpty {
                    EmptyHint(title: "还没有音源包", symbol: "square.stack.3d.up",
                              note: "点「检查更新」从远端清单拉取")
                }
                ForEach(engine.statuses) { st in
                    ScriptRow(status: st) { engine.remove(ScriptEngine.Pack(name: st.name, url: st.url, version: st.version)) }
                }
            }

            Section("说明") {
                Text("音源包来自洛雪生态，脚本自身会随作者更新；App 每次启动会拉远端清单，发现版本变化自动替换。脚本在本地沙箱里运行，只能通过 App 代理发请求。")
                    .font(SST.mini).foregroundStyle(SST.sub)
            }
        }
        .navigationTitle("音源引擎").hidesBottomBars()
        .alert("添加脚本地址", isPresented: $showAdd) {
            TextField("https://...js", text: $manual)
            Button("取消", role: .cancel) { manual = "" }
            Button("添加") {
                let u = manual; manual = ""
                Task { await engine.addPack(url: u) }
            }
        }
    }
}


struct ScriptRow: View {
    var status: ScriptEngine.Status
    var onDelete: () -> Void

    private var detail: String {
        if !status.sources.isEmpty { return "支持：" + status.sources.joined(separator: " / ") }
        return status.note
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                titleLine
                if !detail.isEmpty {
                    Text(detail).font(SST.mini).foregroundStyle(SST.sub)
                }
            }
            Spacer(minLength: 4)
        }
        .swipeActions {
            Button("删除", role: .destructive, action: onDelete)
        }
    }

    private var titleLine: some View {
        HStack(spacing: 6) {
            Text(status.name).font(SST.font(15, .semibold)).foregroundStyle(SST.ink)
            Text(status.version).font(SST.mini).foregroundStyle(SST.tertiary)
            Spacer(minLength: 4)
            Text(status.alive ? "可用" : "不可用").font(SST.font(11, .semibold))
                .foregroundStyle(status.alive ? Color.green : SST.sub)
        }
    }
}
