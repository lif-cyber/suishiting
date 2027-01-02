import SwiftUI
import UniformTypeIdentifiers

// MARK: - 设置
//
// 网页版的设置是一个大浮层，里面再分「播放 / 外观 / 音源 / 数据 / 关于」五个分组。
// 这里用同样的结构：顶部分段控件 + 下面跟着分组的开关列表。
// 所有改动即时写 Library.prefs（onChange 里 flush），没有「保存」按钮。

struct SettingsSheet: View {
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss

    private enum Tab: String, CaseIterable, Identifiable {
        case play = "播放", look = "外观", source = "音源", data = "数据", about = "关于"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .play
    @State private var showingLaunchPicker = false
    @State private var probe: [String: SourceProbe.Result] = [:]
    @State private var probing: Set<String> = []

    // 备份 / 恢复 / 诊断
    @State private var exporting = false
    @State private var importing = false
    @State private var backupDoc = BackupDocument(data: Data())
    @State private var tip: String?
    @State private var showingDiag = false
    @State private var cacheSizeText = ""

    @ObservedObject private var remote = RemoteSources.shared
    @ObservedObject private var offline = AudioCache.shared
    @ObservedObject private var custom = CustomSources.shared
    @State private var sourceLink = ""
    @State private var sourceBusy = false
    @State private var sourceMsg: String?
    /// 音源页按平台分组的展开状态（默认收起）
    @State private var srcGroupOpen: [String: Bool] = [:]

    /// 内置音源 + 远程配置里新增的音源
    private var sources: [(id: String, name: String, note: String)] {
        var base: [(id: String, name: String, note: String)] = [
            (SourceID.kuwo, "酷我", "最稳，直连"),
            (SourceID.netease, "网易云", "靠聚合站，音质 320k"),
            (SourceID.qq, "QQ音乐", "靠聚合站，官方接口已失效"),
            (SourceID.kugou, "酷狗", "经聚合站，常有无损 FLAC"),
            (SourceID.migu, "咪咕", "补位源，只回一条")
        ]
        for s in remote.sources where !base.contains(where: { $0.id == s.id }) {
            base.append((s.id, s.name, s.note.isEmpty ? "远程配置 · 可热更新" : s.note))
        }
        // 用户自己粘链接加的源，排最后但一样能开关、能测
        for s in custom.items where !base.contains(where: { $0.id == s.id }) {
            base.append((s.id, s.name, s.note.isEmpty ? "自定义 · 粘贴链接添加" : s.note))
        }
        let order = remote.config.order
        guard !order.isEmpty else { return base }
        var byId: [String: (id: String, name: String, note: String)] = [:]
        for x in base { byId[x.id] = x }
        return SourceOrder.apply(base.map { $0.id }, order: order).compactMap { byId[$0] }
    }

    /// 平台分组：内置源按自己的平台，远程/自定义源按 plats 或名称/ID 里的平台线索归类
    private struct SrcGroup: Identifiable {
        let id: String
        let title: String
        let items: [(id: String, name: String, note: String)]
    }

    private func platKey(id: String, name: String) -> String {
        if let r = remote.sources.first(where: { $0.id == id }), let p = r.plats.first, !p.isEmpty { return p }
        if let c = custom.source(id), let p = c.plats.first, !p.isEmpty { return p }
        switch id {
        case SourceID.qq: return SourceID.qq
        case SourceID.netease: return SourceID.netease
        case SourceID.kuwo: return SourceID.kuwo
        case SourceID.kugou: return SourceID.kugou
        case SourceID.migu: return SourceID.migu
        default: break
        }
        let low = (id + " " + name).lowercased()
        if low.contains("qq") || low.contains("腾讯") { return SourceID.qq }
        if low.contains("kugou") || low.contains("kgkx") || low.contains("jbkg") || low.contains("酷狗") { return SourceID.kugou }
        if low.contains("kuwo") || low.contains("jbkw") || low.contains("酷我") { return SourceID.kuwo }
        if low.contains("netease") || low.contains("jbwy") || low.contains("网易") { return SourceID.netease }
        if low.contains("migu") || low.contains("咪咕") { return SourceID.migu }
        return "other"
    }

    private var sourceGroups: [SrcGroup] {
        let order: [(String, String)] = [
            (SourceID.qq, "QQ音乐"),
            (SourceID.netease, "网易云音乐"),
            (SourceID.kuwo, "酷我音乐"),
            (SourceID.kugou, "酷狗音乐"),
            (SourceID.migu, "咪咕音乐"),
            ("other", "其他音源")
        ]
        var buckets: [String: [(id: String, name: String, note: String)]] = [:]
        for s in sources {
            let k = platKey(id: s.id, name: s.name)
            buckets[k, default: []].append(s)
        }
        var out: [SrcGroup] = []
        for (k, title) in order {
            if let list = buckets[k], !list.isEmpty {
                out.append(SrcGroup(id: k, title: title, items: list))
            }
        }
        // 兜底：没映射到的平台键也别丢
        for (k, list) in buckets where !order.contains(where: { $0.0 == k }) && !list.isEmpty {
            out.append(SrcGroup(id: k, title: k, items: list))
        }
        // 云端 order 非空时：组内已按 order 排好，这里再按每组最靠前的音源排组顺序
        let cloud = remote.config.order
        if !cloud.isEmpty {
            let baseIndex = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.0, $0) })
            out.sort { a, b in
                let ra = a.items.map { SourceOrder.rank($0.id, in: cloud) }.min() ?? Int.max
                let rb = b.items.map { SourceOrder.rank($0.id, in: cloud) }.min() ?? Int.max
                if ra != rb { return ra < rb }
                return (baseIndex[a.id] ?? Int.max) < (baseIndex[b.id] ?? Int.max)
            }
        }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置").font(.system(size: Theme.size(17), weight: .semibold))
                Spacer()
                Button("完成") { dismiss() }
                    .font(.system(size: Theme.size(15), weight: .semibold))
                    .foregroundStyle(Theme.tint)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Tab.allCases) { t in
                        ChipPublic(text: t.rawValue, on: tab == t) { tab = t }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 10) {
                    switch tab {
                    case .play: playTab
                    case .look: lookTab
                    case .source: sourceTab
                    case .data: dataTab
                    case .about: aboutTab
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        // 设置是浮层，用系统材质当底，跟底部玻璃胶囊同一套观感
        .presentationBackground(.ultraThinMaterial)
        .onChange(of: library.prefs) { _, _ in library.flush() }
        .onChange(of: library.prefs.showTranslation) { _, _ in
            // 开关一拨，当前这首歌立刻显示/收起译文，不用等下一首
            MusicEngine.shared.reloadLyricsTranslation()
        }
        .fileExporter(
            isPresented: $exporting,
            document: backupDoc,
            contentType: .json,
            defaultFilename: "随身听备份"
        ) { result in
            switch result {
            case .success: tip = "已导出"
            case .failure(let e): tip = "导出失败：\(e.localizedDescription)"
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let backup = try BackupService.decode(data)
                    let report = BackupService.merge(backup)
                    tip = report.summary
                } catch {
                    tip = "这个文件读不出来，可能不是备份文件"
                }
            case .failure(let e):
                tip = e.localizedDescription
            }
        }
        .sheet(isPresented: $showingDiag) {
            DiagnosticsView()
        }
        .sheet(isPresented: $showingLaunchPicker) {
            LaunchPickerSheet().presentationDetents([.medium, .large])
        }
    }

    // MARK: 播放

    private let qualities: [(key: String, label: String)] = [
        ("320", "320k"), ("192", "192k"), ("128", "128k"), ("lossless", "无损")
    ]

    private var playTab: some View {
        VStack(spacing: 10) {
            card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("优先音质")
                        .font(.system(size: Theme.size(15)))
                        .foregroundStyle(Theme.label)
                    Text("决定先问哪个源：选无损时 QQ / 网易走真无损（QQ 24bit/192k FLAC 仅 Wi‑Fi 且 ≤50MB 才用，超了自动退回 320k；网易 48k/16bit FLAC 约 20MB），酷我只作兜底。播放页会如实显示实际拿到的格式，诊断里会记录格式/码率/体积。")
                        .font(.system(size: Theme.size(11)))
                        .foregroundStyle(Theme.label2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        ForEach(qualities, id: \.key) { q in
                            Button {
                                library.prefs.quality = q.key
                                library.flush()
                            } label: {
                                Text(q.label)
                                    .font(.system(size: Theme.size(13), weight: library.prefs.quality == q.key ? .semibold : .regular))
                                    .foregroundStyle(library.prefs.quality == q.key ? .white : Theme.label)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(library.prefs.quality == q.key
                                                  ? AnyShapeStyle(Theme.tint)
                                                  : AnyShapeStyle(Theme.fill))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 11)
            }

            card {
                toggle("启动自动播放", "打开 App 就开始放下面那个目标；关掉只恢复界面、不出声", $library.prefs.autoplayOnLaunch)
                Divider().background(Theme.sep)
                Button {
                    Haptics.tap()
                    showingLaunchPicker = true
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("启动时播放")
                                .font(.system(size: Theme.size(15)))
                                .foregroundStyle(Theme.label)
                            Text("现在是：\(LaunchChart.title(library.prefs.launchPlaylist))")
                                .font(.system(size: Theme.size(11)))
                                .foregroundStyle(Theme.label2)
                        }
                        Spacer(minLength: 6)
                        Text("更改")
                            .font(.system(size: Theme.size(13)))
                            .foregroundStyle(Theme.tint)
                        Image(systemName: "chevron.right")
                            .font(.system(size: Theme.size(12), weight: .semibold))
                            .foregroundStyle(Theme.label3)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, 11)
                Divider().background(Theme.sep)
                toggle("使用动态背景", "跟着当前封面缓慢流动的模糊底图", $library.prefs.dynamicBackground)
                Divider().background(Theme.sep)
                toggle("播放条显示歌词", "播放条上滚动当前歌词；关掉就只显示歌手", $library.prefs.lyricInBar)
                Divider().background(Theme.sep)
                toggle("蓝牙设备显示歌词", "连上蓝牙耳机/车机时，把当前歌词行写进媒体信息副标题；部分车机屏和蓝牙屏能显示（会占用歌手那一行），默认关", $library.prefs.btLyric)
                Divider().background(Theme.sep)
                toggle("提前解析下一首", "换歌更快更稳；流量紧张时可以先关掉", $library.prefs.prefetchNext)
                Divider().background(Theme.sep)
                toggle("切歌淡入", "150 毫秒音量渐入，避免那一下爆音", $library.prefs.fadeIn)
                Divider().background(Theme.sep)
                rowLabel(title: "音质增强", sub: "暂不可用：开启后会导致 iOS 播放卡住不出声，已临时停用（不影响正常播放）")
                Divider().background(Theme.sep)
                toggle("Wi‑Fi 下自动缓存听过的歌", "把听过的歌存一份到本机，没网也能听；上限 1.5GB，超了自动清最旧的", $library.prefs.autoCache)
                Divider().background(Theme.sep)
                toggle("蜂窝网络也自动缓存当前在听的歌", "用流量听也把正在听的那首存到本机（只存当前这首，不预存下一首）；下次进来直接本地播、秒开", $library.prefs.autoCacheCellular, disabled: !library.prefs.autoCache)
            }

            card {
                toggle("实时活动", "锁屏卡片和灵动岛的总开关", $library.prefs.liveActivity)
                Divider().background(Theme.sep)
                toggle("锁屏显示歌词", "卡片上显示当前这一句和下一句", $library.prefs.lockLyrics, disabled: !library.prefs.liveActivity)
                Divider().background(Theme.sep)
                toggle("灵动岛律动条", "收起时显示 4 根跟拍跳动的条", $library.prefs.islandBars, disabled: !library.prefs.liveActivity)
            }
        }
    }

    // MARK: 外观

    private var lookTab: some View {
        VStack(spacing: 10) {
            card {
                toggle("封面取色", "从专辑图里挑最饱和的一块当强调色", $library.prefs.dynamicAccent)
                Divider().background(Theme.sep)
                toggle("点封面看歌词", "播放页点一下封面翻到歌词", $library.prefs.lyricsOnTap)
                Divider().background(Theme.sep)
                toggle("歌词显示翻译", "有译文时在原文下方显示一行（来源：网易云）", $library.prefs.showTranslation)
                Divider().background(Theme.sep)
                toggle("触感反馈", "开关、收藏成功、拖动排序时给轻微震动；关掉后全部触感静音", $library.prefs.hapticFeedback)
                Divider().background(Theme.sep)
                VStack(alignment: .leading, spacing: 8) {
                    Text("外观").font(.system(size: Theme.size(15))).foregroundStyle(Theme.label)
                    Picker("外观", selection: $library.prefs.appearance) {
                        Text("跟随系统").tag(Appearance.system)
                        Text("浅色").tag(Appearance.light)
                        Text("深色").tag(Appearance.dark)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 11)
                Divider().background(Theme.sep)
                VStack(alignment: .leading, spacing: 8) {
                    Text("界面字号").font(.system(size: Theme.size(15))).foregroundStyle(Theme.label)
                    Text("全局文字放大一档，歌名、设置、按钮都跟着变；排版按 1.0 设计，放到特大时个别长标题会省略。")
                        .font(.system(size: Theme.size(11))).foregroundStyle(Theme.label2)
                        .fixedSize(horizontal: false, vertical: true)
                    Picker("界面字号", selection: Binding(
                        get: { library.prefs.uiScale },
                        set: { library.prefs.uiScale = $0; library.flush() }
                    )) {
                        Text("小").tag(0.92)
                        Text("标准").tag(1.0)
                        Text("大").tag(1.08)
                        Text("特大").tag(1.16)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 11)
                Divider().background(Theme.sep)
                VStack(alignment: .leading, spacing: 8) {
                    Text("歌词高亮色").font(.system(size: Theme.size(15))).foregroundStyle(Theme.label)
                    Text("播放页当前那一句的颜色")
                        .font(.system(size: Theme.size(11))).foregroundStyle(Theme.label2)
                    HStack(spacing: 14) {
                        lyricSwatch("auto", color: nil, label: "封面")
                        lyricSwatch("#007AFF", color: Color(hex: 0x007AFF), label: "蓝")
                        lyricSwatch("#FA2D48", color: Color(hex: 0xFA2D48), label: "红")
                        lyricSwatch("#34C759", color: Color(hex: 0x34C759), label: "绿")
                        lyricSwatch("#AF52DE", color: Color(hex: 0xAF52DE), label: "紫")
                        lyricSwatch("#FF9500", color: Color(hex: 0xFF9500), label: "橙")
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 11)
                Divider().background(Theme.sep)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("歌词大小").font(.system(size: Theme.size(15))).foregroundStyle(Theme.label)
                        Spacer()
                        Text("\(Int((library.prefs.lyricScale * 100).rounded()))%")
                            .font(.system(size: Theme.size(12), weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.label2)
                    }
                    Text("播放页里当前这一句的字号，拖到右边可以更大")
                        .font(.system(size: Theme.size(11))).foregroundStyle(Theme.label2)

                    HStack(spacing: 10) {
                        Text("A").font(.system(size: Theme.size(12))).foregroundStyle(Theme.label3)
                        Slider(value: $library.prefs.lyricScale, in: 0.8...1.6, step: 0.05)
                            .tint(Theme.tint)
                        Text("A").font(.system(size: Theme.size(20), weight: .bold)).foregroundStyle(Theme.label3)
                    }

                    // 就地预览：改完不用进播放页猜效果
                    Text("这句就是播放页里的样子")
                        .font(.system(size: Theme.size(23) * library.prefs.lyricScale, weight: .bold))
                        .foregroundStyle(Theme.tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 4)
                        .animation(.easeOut(duration: 0.15), value: library.prefs.lyricScale)

                    Button {
                        library.prefs.lyricScale = 1.0
                    } label: {
                        Text("恢复默认")
                            .font(.system(size: Theme.size(12), weight: .medium))
                            .foregroundStyle(Theme.tint)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 11)

                Divider().background(Theme.sep)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("歌词延迟").font(.system(size: Theme.size(15))).foregroundStyle(Theme.label)
                        Spacer()
                        Text(String(format: "%+.1f 秒", library.prefs.lyricOffset))
                            .font(.system(size: Theme.size(12), weight: .medium).monospacedDigit())
                            .foregroundStyle(Theme.label2)
                    }
                    Text("歌词比人声慢就往左调、快就往右调。换源后播的版本和歌词不是同一版时，用它对齐。")
                        .font(.system(size: Theme.size(11))).foregroundStyle(Theme.label2)

                    Slider(value: $library.prefs.lyricOffset, in: -5...5, step: 0.1)
                        .tint(Theme.tint)

                    Button {
                        library.prefs.lyricOffset = 0
                    } label: {
                        Text("恢复默认")
                            .font(.system(size: Theme.size(12), weight: .medium))
                            .foregroundStyle(Theme.tint)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 11)
            }
            Text("律动条是按节拍算出来的，不是真实频谱——系统不给第三方读音频电平。")
                .font(.system(size: Theme.size(11)))
                .foregroundStyle(Theme.label3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 音源

    private var sourceTab: some View {
        VStack(spacing: 10) {
            // 配置热更新：改仓库里的 sources.json 就能加源，不用重装
            card {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("音源配置")
                            .font(.system(size: Theme.size(15)))
                            .foregroundStyle(Theme.label)
                        Text(configLine)
                            .font(.system(size: Theme.size(11)))
                            .foregroundStyle(remote.lastError == nil ? Theme.label2 : Theme.tint)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    Button {
                        Task { await remote.refresh(verbose: true) }
                    } label: {
                        HStack(spacing: 4) {
                            if remote.updating { ProgressView().scaleEffect(0.55) }
                            Text(remote.updating ? "检查中" : "检查更新")
                                .font(.system(size: Theme.size(12), weight: .medium))
                        }
                        .foregroundStyle(Theme.tint)
                    }
                    .buttonStyle(.plain)
                    .disabled(remote.updating)
                }
                .padding(.vertical, 11)
            }

            // 粘链接就能加源：跟洛雪一样，找到好源给条链接就行，不用等发版
            card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("添加音源")
                        .font(.system(size: Theme.size(15)))
                        .foregroundStyle(Theme.label)

                    HStack(spacing: 8) {
                        TextField("粘贴音源链接（http 或 sy://add/…）", text: $sourceLink)
                            .font(.system(size: Theme.size(13)))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.fill))
                            .foregroundStyle(Theme.label)

                        Button {
                            addSource()
                        } label: {
                            HStack(spacing: 4) {
                                if sourceBusy { ProgressView().scaleEffect(0.55) }
                                Text(sourceBusy ? "解析中" : "添加")
                                    .font(.system(size: Theme.size(13), weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(Capsule().fill(Theme.tint))
                        }
                        .buttonStyle(.plain)
                        .disabled(sourceBusy || sourceLink.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    if let msg = sourceMsg {
                        Text(msg)
                            .font(.system(size: Theme.size(11)))
                            .foregroundStyle(msg.hasPrefix("已添加") ? Theme.label2 : Theme.tint)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    ForEach(custom.items) { item in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.system(size: Theme.size(13))).foregroundStyle(Theme.label)
                                Text(item.id).font(.system(size: Theme.size(10))).foregroundStyle(Theme.label3).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button {
                                custom.remove(id: item.id)
                                sourceMsg = "已删除「\(item.name)」"
                            } label: {
                                Text("删除").font(.system(size: Theme.size(12))).foregroundStyle(Theme.tint)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 2)
                    }

                    Text("脚本是「URL 模板 + JSON 取值 + 签名(md5/hmac) + AES 解密 + 正则抓地址」，不跑任意 JS；只用免登录接口，要 cookie / 卡密的源别加。")
                        .font(.system(size: Theme.size(11)))
                        .foregroundStyle(Theme.label3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 11)
            }

            ForEach(sourceGroups) { g in
                let open = srcGroupOpen[g.id] ?? false
                card {
                    VStack(spacing: 0) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { srcGroupOpen[g.id] = !open }
                        } label: {
                            HStack(spacing: 8) {
                                Text(g.title)
                                    .font(.system(size: Theme.size(15), weight: .semibold))
                                    .foregroundStyle(Theme.label)
                                Text("\(g.items.filter { library.prefs.enabledSources.contains($0.id) }.count) / \(g.items.count) 已开启")
                                    .font(.system(size: Theme.size(11)))
                                    .foregroundStyle(Theme.label2)
                                Spacer(minLength: 6)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.label3)
                                    .rotationEffect(.degrees(open ? 180 : 0))
                            }
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if open {
                            Divider().background(Theme.sep)
                            ForEach(Array(g.items.enumerated()), id: \.element.id) { pair in
                                let id = pair.element.id
                                HStack(spacing: 10) {
                                    Toggle(isOn: binding(for: id)) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pair.element.name)
                                                .font(.system(size: Theme.size(15)))
                                                .foregroundStyle(Theme.label)
                                            Text(pair.element.note)
                                                .font(.system(size: Theme.size(11)))
                                                .foregroundStyle(Theme.label2)
                                                .lineLimit(1)
                                        }
                                    }
                                    .tint(Theme.tint)

                                    // 探测结果：点一下才发请求，不在后台偷跑
                                    Button {
                                        probeOne(id)
                                    } label: {
                                        HStack(spacing: 4) {
                                            if probing.contains(id) {
                                                ProgressView().scaleEffect(0.55).frame(width: 12)
                                            }
                                            Text(statusText(id))
                                                .font(.system(size: Theme.size(11), weight: .medium))
                                                .foregroundStyle(probeColor(id))
                                                .lineLimit(1)
                                        }
                                        .frame(minWidth: 62, alignment: .trailing)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.vertical, 9)

                                if pair.offset < g.items.count - 1 { Divider().background(Theme.sep) }
                            }
                        }
                    }
                }
            }

            Button {
                probeAll()
            } label: {
                HStack(spacing: 6) {
                    if !probing.isEmpty { ProgressView().scaleEffect(0.65) }
                    Text(probing.isEmpty ? "全部测一下" : "正在测 \(probing.count) 个源…")
                        .font(.system(size: Theme.size(13), weight: .medium))
                }
                .foregroundStyle(Theme.tint)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg))
            }
            .buttonStyle(.plain)
            .disabled(!probing.isEmpty)

            Text("「测」会真的拿「晴天」去搜一次，只问这一个源，不走兜底——所以显示「不通」就是它自己不通。全关掉就搜不到任何东西。")
                .font(.system(size: Theme.size(11)))
                .foregroundStyle(Theme.label3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    private func addSource() {
        let link = sourceLink.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty, !sourceBusy else { return }
        sourceBusy = true
        sourceMsg = nil
        Task {
            defer { sourceBusy = false }
            do {
                let added = try await custom.add(link: link)
                sourceMsg = "已添加 " + added.map { $0.name }.joined(separator: "、") + "（已自动开启）"
                sourceLink = ""
                // 加完立刻探一次，让用户当场知道能不能用
                for s in added { probeOne(s.id) }
            } catch {
                sourceMsg = "没加上：" + (error.localizedDescription)
            }
        }
    }

    private var configLine: String {
        if let err = remote.lastError { return "拉取失败：\(err)" }
        let n = remote.sources.count
        let v = remote.config.version
        let upd = remote.config.updated.isEmpty ? "" : " · \(remote.config.updated)"
        let ord = remote.config.order.isEmpty ? "" : " · 云端排序 \(remote.config.order.count) 项"
        return n == 0 ? "还没有远程音源配置（版本 0）" : "\(n) 个远程音源 · 版本 \(v)\(upd)\(ord)"
    }

    private func statusText(_ id: String) -> String {        if probing.contains(id) { return "测试中" }
        guard let r = probe[id] else { return "测" }
        return r.text
    }

    private func probeColor(_ id: String) -> Color {
        guard let r = probe[id] else { return Theme.tint }
        return r.ok ? Theme.blue : Theme.label3
    }

    private func probeOne(_ id: String) {
        guard !probing.contains(id) else { return }
        probing.insert(id)
        Task {
            let r = await SourceProbe.check(id)
            await MainActor.run {
                probe[id] = r
                probing.remove(id)
            }
        }
    }

    private func probeAll() {
        for s in sources { probeOne(s.id) }
    }

    // MARK: 数据

    private func exportBackup() {
        do {
            let data = try BackupService.encode(BackupService.make())
            backupDoc = BackupDocument(data: data)
            exporting = true
            tip = nil
        } catch {
            tip = "备份生成失败：\(error.localizedDescription)"
        }
    }

    /// 设置页本来就是一组「标题 + 说明」的行，这里抽一个复用
    private func rowLabel(title: String, sub: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: Theme.size(15)))
                    .foregroundStyle(Theme.label)
                Text(sub)
                    .font(.system(size: Theme.size(11)))
                    .foregroundStyle(Theme.label2)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: Theme.size(11), weight: .semibold))
                .foregroundStyle(Theme.label3)
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func refreshCacheSize() {
        Task {
            let bytes = await Task.detached(priority: .utility) {
                ImageLoader.shared.cacheSize()
            }.value
            await MainActor.run {
                if bytes >= 1024 * 1024 {
                    cacheSizeText = String(format: "%.1f MB · 点按清理", Double(bytes) / 1_048_576)
                } else {
                    cacheSizeText = "\(max(bytes / 1024, 0)) KB · 点按清理"
                }
            }
        }
    }

    private var dataTab: some View {
        VStack(spacing: 10) {
            // 备份放最前：这是唯一一样「丢了就找不回来」的东西
            card {
                Button {
                    exportBackup()
                } label: {
                    rowLabel(title: "导出备份", sub: "收藏 · 歌单 · 最近 · 搜索词 · 设置")
                }
                .buttonStyle(.plain)

                Divider().background(Theme.sep)

                Button {
                    importing = true
                } label: {
                    rowLabel(title: "导入备份", sub: "合并式恢复，不会覆盖现有内容")
                }
                .buttonStyle(.plain)
            }

            if let tip {
                Text(tip)
                    .font(.system(size: Theme.size(11)))
                    .foregroundStyle(Theme.label2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }

            Text("免费签名 7 天到期，换设备、重装、换签名工具都可能清空沙盒。建议把备份存到「文件」里，重装后导回来。本地音乐只记数量，音频文件需要重新导入。")
                .font(.system(size: Theme.size(11)))
                .foregroundStyle(Theme.label3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)

            card {
                Button {
                    showingDiag = true
                } label: {
                    rowLabel(title: "诊断与日志", sub: "各音源成功率 · 最近失败记录 · 导出报告")
                }
                .buttonStyle(.plain)
            }

            card {
                row(title: "清除图片缓存", sub: cacheSizeText.isEmpty ? "正在统计…" : cacheSizeText) {
                    ImageLoader.shared.clearCache()
                    Haptics.success()
                    cacheSizeText = "0 KB · 已清理"
                    tip = "封面缓存已清除，收藏、歌单和本地音乐不受影响"
                }
                Divider().background(Theme.sep)
                row(title: "清除离线缓存",
                    sub: offline.sortedEntries.isEmpty
                        ? "暂无离线歌曲"
                        : "\(offline.sortedEntries.count) 首 · \(OfflineListView.sizeText(offline.totalBytes)) · 点按清空") {
                    offline.clearAll()
                    Haptics.success()
                    tip = "离线缓存已清空，收藏、歌单和本地音乐不受影响"
                }
            }
            .onAppear { refreshCacheSize() }

            card {
                row(title: "收藏", sub: "\(library.favorites.count) 首") {
                    library.favorites.removeAll()
                    library.flush()
                }
                Divider().background(Theme.sep)
                row(title: "最近播放", sub: "\(library.recent.count) 条") {
                    library.recent.removeAll()
                    library.flush()
                }
                Divider().background(Theme.sep)
                row(title: "歌单", sub: "\(library.playlists.count) 张") {
                    library.playlists.removeAll()
                    library.flush()
                }
            }
            Text("清掉之后不可恢复。单曲缓存（播放地址）本来就不落盘，不用管。")
                .font(.system(size: Theme.size(11)))
                .foregroundStyle(Theme.label3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
    }

    // MARK: 关于

    private var aboutTab: some View {
        VStack(spacing: 10) {
            card {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("随身听").font(.system(size: Theme.size(16), weight: .semibold)).foregroundStyle(Theme.label)
                        Text("版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-")（\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-")）").font(.system(size: Theme.size(12))).foregroundStyle(Theme.label2)
                    }
                    Spacer()
                }
                .padding(.vertical, 11)
            }
            card {
                VStack(alignment: .leading, spacing: 6) {
                    Text("说明").font(.system(size: Theme.size(13), weight: .semibold)).foregroundStyle(Theme.label)
                    Text("音源来自公开接口聚合，播放地址有时效。取不到时会自动换源，不保证每首都一定成功。")
                        .font(.system(size: Theme.size(12)))
                        .foregroundStyle(Theme.label2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 11)
            }
        }
    }

    // MARK: 零件

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg))
    }

    private func toggle(_ title: String, _ sub: String, _ value: Binding<Bool>, disabled: Bool = false) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: Theme.size(15))).foregroundStyle(Theme.label)
                if !sub.isEmpty {
                    Text(sub).font(.system(size: Theme.size(11))).foregroundStyle(Theme.label2).lineLimit(1)
                }
            }
        }
        .tint(Theme.tint)
        .disabled(disabled)
        .padding(.vertical, 9)
        .opacity(disabled ? 0.45 : 1)
    }

    private func row(title: String, sub: String, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: Theme.size(15))).foregroundStyle(Theme.label)
                Text(sub).font(.system(size: Theme.size(11))).foregroundStyle(Theme.label2)
            }
            Spacer()
            Button("清空", action: action)
                .font(.system(size: Theme.size(13), weight: .medium))
                .foregroundStyle(Theme.tint)
                .buttonStyle(.plain)
        }
        .padding(.vertical, 11)
    }

    private func lyricSwatch(_ value: String, color: Color?, label: String) -> some View {
        let on = library.prefs.lyricColor == value || (value == "auto" && library.prefs.lyricColor.isEmpty)
        return VStack(spacing: 4) {
            ZStack {
                if let color {
                    Circle().fill(color)
                } else {
                    // 跟随封面：用一个渐变示意
                    Circle().fill(AngularGradient(
                        colors: [Color(hex: 0x007AFF), Color(hex: 0xFA2D48), Color(hex: 0xFF9500), Color(hex: 0x34C759), Color(hex: 0x007AFF)],
                        center: .center
                    ))
                }
                if on {
                    Circle().stroke(Theme.label, lineWidth: 2)
                        .padding(-3)
                }
            }
            .frame(width: 24, height: 24)

            Text(label)
                .font(.system(size: Theme.size(10)))
                .foregroundStyle(on ? Theme.label : Theme.label3)
        }
        .onTapGesture { library.prefs.lyricColor = value }
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { library.prefs.enabledSources.contains(id) },
            set: { on in
                var set = library.prefs.enabledSources
                if on {
                    if !set.contains(id) { set.append(id) }
                } else {
                    set.removeAll { $0 == id }
                }
                library.prefs.enabledSources = set
                library.flush()
            }
        )
    }
}

/// Pages.swift 里的 Chip 是 private，这里要一个同款
private struct ChipPublic: View {
    var text: String
    var on: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: Theme.size(13), weight: on ? .semibold : .regular))
                .foregroundStyle(on ? .white : Theme.label)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(on ? AnyShapeStyle(Theme.tint) : AnyShapeStyle(Theme.bg)))
        }
        .buttonStyle(.plain)
    }
}


// MARK: - 启动时播放的选择器

/// 用系统 List + 勾选，把「打开 App 先放什么」摊开给用户挑：
/// 接着上次 / 我的收藏 / 最近播放 / 我的歌单（逐个）/ 本地音乐 / 平台热歌榜。
struct LaunchPickerSheet: View {
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row(id: "", title: "继续上次播放", detail: "接上一首的位置和进度")
                } footer: {
                    Text("选中后，每次打开 App 就从这里从头开始放。曲库是空的会自动退回到上次播放。")
                }

                Section("我的") {
                    row(id: "fav", title: "我的收藏", detail: "\(library.favorites.count) 首")
                    row(id: "recent", title: "最近播放", detail: "\(library.recent.count) 首")
                    row(id: "local", title: "本地音乐", detail: "\(library.localSongs.count) 首")
                }

                Section("我的歌单") {
                    if library.playlists.isEmpty {
                        Text("还没有歌单").foregroundStyle(Theme.label3)
                    }
                    ForEach(library.playlists) { p in
                        row(id: "playlist:\(p.id)", title: p.name, detail: "\(p.songs.count) 首")
                    }
                }

                Section("热门榜单") {
                    ForEach(LaunchChart.charts) { c in
                        row(id: c.id, title: c.title, detail: "每天更新")
                    }
                }
            }
            .navigationTitle("启动时播放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func row(id: String, title: String, detail: String) -> some View {
        Button {
            Haptics.selection()
            library.prefs.launchPlaylist = id
            // 选了具体目标就顺手把自动播放打开，否则选了不放等于没选
            library.prefs.autoplayOnLaunch = true
            library.flush()
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: Theme.size(15)))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    Text(detail)
                        .font(.system(size: Theme.size(11)))
                        .foregroundStyle(Theme.label3)
                }
                Spacer(minLength: 8)
                if library.prefs.launchPlaylist == id {
                    Image(systemName: "checkmark")
                        .font(.system(size: Theme.size(14), weight: .semibold))
                        .foregroundStyle(Theme.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
