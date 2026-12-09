import SwiftUI

// MARK: - 通用

/// 网页版的「区块标题」：左边粗标题，右边一句灰色小字
private struct SectionHead: View {
    var title: String
    var more: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.label)
            Spacer()
            if let more {
                Text(more)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.label2)
                    .onTapGesture { action?() }
            }
        }
        .padding(.top, 14)
    }
}

/// 横向胶囊标签
private struct Chip: View {
    var text: String
    var on: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? .white : Theme.label)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule().fill(on ? AnyShapeStyle(Theme.tint) : AnyShapeStyle(Theme.fill))
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 歌曲行

struct SongRow: View {
    var song: Song
    var index: Int? = nil
    var showCover: Bool = true
    var onTap: () -> Void

    @ObservedObject private var library = Library.shared
    @ObservedObject private var engine = MusicEngine.shared

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 11) {
                if let index {
                    Text("\(index + 1)")
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(index < 3 ? Theme.tint : Theme.label3)
                        .frame(width: 22, alignment: .center)
                }

                if showCover {
                    Cover(url: song.cover, size: 44, radius: 8)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(song.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(engine.current?.dedupeKey == song.dedupeKey ? Theme.tint : Theme.label)
                        .lineLimit(1)
                    Text(song.artist.isEmpty ? song.sourceLabel : song.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.label2)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if library.isFavorite(song) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tint)
                }

                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.label3)
                    .padding(.leading, 2)
                    .onTapGesture { }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 统一的封面视图（失败时退回灰块 + 音符）
struct Cover: View {
    var url: String
    var size: CGFloat
    var radius: CGFloat = 10

    var body: some View {
        AsyncImage(url: URL(string: url)) { phase in
            switch phase {
            case .success(let img):
                img.resizable().scaledToFill()
            default:
                ZStack {
                    Theme.fill
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.34))
                        .foregroundStyle(Theme.label3)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - 主页

struct HomeView: View {
    @State private var query = ""
    @State private var results: [Song] = []
    @State private var searching = false
    @State private var searched = false
    @State private var showSettings = false
    @State private var chips: [String] = HomeFeeds.chips(shuffle: false)

    @FocusState private var focused: Bool
    @ObservedObject private var library = Library.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    searchBar
                    if searched {
                        resultBlock
                    } else {
                        discovery
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .navigationBarHidden(true)
            .sheet(isPresented: $showSettings) {
                SettingsSheet().presentationDetents([.large])
            }
        }
    }

    private var header: some View {
        HStack {
            Text("主页")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.label)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Theme.label2)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.fill))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.label3)
                TextField("艺人、歌曲、歌词以及更多内容", text: $query)
                    .font(.system(size: 15))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($focused)
                    .onSubmit(run)
                if !query.isEmpty {
                    Button {
                        query = ""; results = []; searched = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.label3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Capsule().fill(Theme.fill))

            Button(action: run) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.tint))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 12)
    }

    // MARK: 发现区

    private var discovery: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "今日新发现", more: "换一批") {
                chips = HomeFeeds.chips(shuffle: true)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chips, id: \.self) { c in
                        Chip(text: c) { query = c; run() }
                    }
                }
                .padding(.vertical, 10)
            }

            Button {
                query = HomeFeeds.mixQuery()
                run()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("放今天的混播")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text("今天的 8 个角度，只挑没听过的")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.tint)
                )
            }
            .buttonStyle(.plain)

            SectionHead(title: "按心情找歌", more: "挑一个感觉")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(HomeFeeds.moods) { m in
                        Button {
                            // 「熟悉」没有固定关键词，用最近听的那首当引子
                            query = m.q.isEmpty ? HomeFeeds.familiarQuery() : m.q
                            run()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(m.name)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text(m.sub)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white.opacity(0.86))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(width: 92, height: 64, alignment: .topLeading)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(LinearGradient(colors: m.colors,
                                                         startPoint: .topLeading,
                                                         endPoint: .bottomTrailing))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 10)
            }

            SectionHead(title: "排行榜", more: "每日更新")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Charts.featured) { c in
                        NavigationLink(value: c) {
                            VStack(alignment: .leading, spacing: 6) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(LinearGradient(colors: [Color(hex: 0x6E7A8A), Color(hex: 0x2A3340)],
                                                         startPoint: .top, endPoint: .bottom))
                                    .frame(width: 116, height: 116)
                                    .overlay(
                                        Image(systemName: "music.note.list")
                                            .font(.system(size: 30))
                                            .foregroundStyle(.white.opacity(0.9))
                                    )
                                Text(c.name)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.label)
                                Text(c.desc)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.label2)
                                    .lineLimit(2)
                            }
                            .frame(width: 116, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 10)
            }
        }
        .navigationDestination(for: ChartInfo.self) { c in
            ChartDetailView(chart: c)
        }
    }

    // MARK: 结果区

    private var resultBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            if searching {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在检索各音源…").font(.system(size: 13)).foregroundStyle(Theme.label2)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 50)
            } else if results.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 34))
                        .foregroundStyle(Theme.label3)
                    Text("没搜到").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.label2)
                    Text("换个关键词，或到设置里打开更多音源")
                        .font(.system(size: 12)).foregroundStyle(Theme.label3)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            } else {
                HStack {
                    Text("找到 \(results.count) 首")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.label2)
                    Spacer()
                    Button {
                        guard !results.isEmpty else { return }
                        MusicEngine.shared.play(results, startAt: 0)
                    } label: {
                        Label("全部播放", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.tint)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 14)

                LazyVStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { pair in
                        SongRow(song: pair.element, index: pair.offset) {
                            MusicEngine.shared.play(results, startAt: pair.offset)
                        }
                        if pair.offset < results.count - 1 {
                            Divider().background(Theme.sep).padding(.leading, 22)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private func run() {
        let kw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        focused = false
        searching = true
        searched = true
        results = []
        let sources = Library.shared.prefs.enabledSources
        Task {
            let list = await SourceRegistry.search(kw, sources: sources)
            await MainActor.run {
                results = list
                searching = false
            }
        }
    }
}

// MARK: - 发现区数据

struct Mood: Identifiable {
    var name: String
    var sub: String
    var q: String
    var colors: [Color]
    var id: String { name }
}

enum HomeFeeds {
    /// 渐变照抄网页版
    static let moods: [Mood] = [
        Mood(name: "熟悉", sub: "常听常搜的那几首", q: "", colors: [Color(hex: 0x9FD0E8), Color(hex: 0x4A86AD)]),
        Mood(name: "治愈", sub: "慢一点的温柔", q: "治愈 温柔", colors: [Color(hex: 0x7FD6C0), Color(hex: 0x3AA9A0)]),
        Mood(name: "伤感", sub: "适合一个人听", q: "伤感 情歌", colors: [Color(hex: 0x93A6D8), Color(hex: 0x5C6FAE)]),
        Mood(name: "热血", sub: "把音量开大", q: "热血 高燃", colors: [Color(hex: 0xFF9A62), Color(hex: 0xE8563F)])
    ]

    private static let pool: [String] = [
        "午后 慵懒", "2000年代 华语 流行", "New Age 冥想", "蓝调 吉他",
        "夜晚 城市", "清晨 钢琴", "粤语 经典", "电子 氛围",
        "民谣 故事", "爵士 小酒馆", "雨天 慢歌", "公路 摇滚",
        "自习 纯音乐", "复古 迪斯科", "国风 古筝", "夏日 海边"
    ]

    static func chips(shuffle: Bool) -> [String] {
        if !shuffle { return Array(pool.prefix(5)) }
        return Array(pool.shuffled().prefix(5))
    }

    static func mixQuery() -> String {
        moods.filter { !$0.q.isEmpty }.randomElement()?.q ?? "华语 流行"
    }

    /// 「熟悉」用最近播放里第一首当关键词（没有就退回一个通用词）
    static func familiarQuery() -> String {
        Library.shared.recent.first?.name ?? "华语 流行"
    }
}

// MARK: - 排行榜

struct RankView: View {
    @State private var plat = "qq"
    @ObservedObject private var library = Library.shared

    private let plats: [(id: String, name: String)] = [
        ("qq", "QQ音乐"), ("ne", "网易云")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("排行榜")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.label)
                        .padding(.top, 8)

                    SectionHead(title: "全部榜单")

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(plats, id: \.id) { p in
                                Chip(text: p.name, on: plat == p.id) { plat = p.id }
                            }
                        }
                        .padding(.vertical, 10)
                    }

                    VStack(spacing: 0) {
                        let list = Charts.list(plat)
                        ForEach(Array(list.enumerated()), id: \.element.id) { pair in
                            NavigationLink(value: pair.element) {
                                HStack(spacing: 12) {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(LinearGradient(colors: [Color(hex: 0x6E7A8A), Color(hex: 0x2A3340)],
                                                             startPoint: .top, endPoint: .bottom))
                                        .frame(width: 52, height: 52)
                                        .overlay(
                                            Image(systemName: "music.note.list")
                                                .font(.system(size: 20))
                                                .foregroundStyle(.white.opacity(0.9))
                                        )

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(pair.element.name)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(Theme.label)
                                        Text(pair.element.desc)
                                            .font(.system(size: 11))
                                            .foregroundStyle(Theme.label2)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.label3)
                                }
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if pair.offset < list.count - 1 {
                                Divider().background(Theme.sep).padding(.leading, 64)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .navigationBarHidden(true)
            .navigationDestination(for: ChartInfo.self) { c in
                ChartDetailView(chart: c)
            }
        }
    }
}

// MARK: - 榜单详情

struct ChartDetailView: View {
    let chart: ChartInfo

    @State private var songs: [Song] = []
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在取榜单…").font(.system(size: 13)).foregroundStyle(Theme.label2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if songs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 30)).foregroundStyle(Theme.label3)
                    Text("榜单取不到").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.label2)
                    Text("这个接口偶尔会抽风，退出去再进一次试试")
                        .font(.system(size: 12)).foregroundStyle(Theme.label3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { pair in
                            SongRow(song: pair.element, index: pair.offset) {
                                MusicEngine.shared.play(songs, startAt: pair.offset)
                            }
                            if pair.offset < songs.count - 1 {
                                Divider().background(Theme.sep).padding(.leading, 22)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Theme.bg)
        .navigationTitle(chart.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            songs = await Charts.songs(chart)
            loading = false
        }
    }
}

// MARK: - 我的

struct MineView: View {
    @ObservedObject private var library = Library.shared
    @State private var showSettings = false
    @State private var newPlaylist = false
    @State private var draftName = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("我的音乐")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(Theme.label)
                        .padding(.top, 8)

                    SectionHead(title: "资料库", more: "存在手机本地")

                    VStack(spacing: 0) {
                        libRow(icon: "heart.fill", tintB: 0xFA2D38, tintE: 0xE01E5A,
                               title: "我的收藏", sub: "\(library.favorites.count) 首歌曲") {
                            SongListView(title: "我的收藏", songs: library.favorites)
                        }
                        Divider().background(Theme.sep).padding(.leading, 64)
                        libRow(icon: "music.note", tintB: 0xFA2D38, tintE: 0xE01E5A,
                               title: "本地音乐", sub: "手机里的歌 · 全格式 + .lrc 歌词") {
                            SongListView(title: "本地音乐", songs: [])
                        }
                        Divider().background(Theme.sep).padding(.leading, 64)
                        libRow(icon: "clock.fill", tintB: 0x2E8BE6, tintE: 0x1B5FBF,
                               title: "最近播放",
                               sub: library.recent.isEmpty ? "还没有播放记录" : "\(library.recent.count) 首") {
                            SongListView(title: "最近播放", songs: library.recent)
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg2)
                    )

                    SectionHead(title: "歌单", more: "新建") { newPlaylist = true }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                        Button { newPlaylist = true } label: {
                            VStack {
                                Text("+ 新建歌单")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.tint)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 92)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.bg2)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Theme.sep, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            )
                        }
                        .buttonStyle(.plain)

                        ForEach(library.playlists) { p in
                            NavigationLink {
                                SongListView(title: p.name, songs: p.songs)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(p.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.label)
                                        .lineLimit(1)
                                    Text("\(p.songs.count) 首")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.label2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .frame(height: 92)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg2)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 10)

                    if library.playlists.isEmpty {
                        Text("还没有歌单，点「新建歌单」攒几张自己的。")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.label3)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 14)
                    }

                    Button { showSettings = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.label2)
                            Text("设置").font(.system(size: 15)).foregroundStyle(Theme.label)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.label3)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg2))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 18)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .navigationBarHidden(true)
            .sheet(isPresented: $showSettings) {
                SettingsSheet().presentationDetents([.large])
            }
            .alert("新建歌单", isPresented: $newPlaylist) {
                TextField("歌单名", text: $draftName)
                Button("取消", role: .cancel) { draftName = "" }
                Button("创建") {
                    let n = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !n.isEmpty { _ = library.createPlaylist(named: n) }
                    draftName = ""
                }
            }
        }
    }

    private func libRow<D: View>(
        icon: String, tintB: UInt32, tintE: UInt32,
        title: String, sub: String,
        @ViewBuilder destination: @escaping () -> D
    ) -> some View {
        NavigationLink { destination() } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: tintB), Color(hex: tintE)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 40, height: 40)
                    .overlay(Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.label)
                    Text(sub).font(.system(size: 11)).foregroundStyle(Theme.label2).lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 歌曲列表（收藏 / 最近 / 歌单共用）

struct SongListView: View {
    let title: String
    let songs: [Song]

    var body: some View {
        Group {
            if songs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 30)).foregroundStyle(Theme.label3)
                    Text("这里还是空的").font(.system(size: 14)).foregroundStyle(Theme.label2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { pair in
                            SongRow(song: pair.element, index: pair.offset) {
                                MusicEngine.shared.play(songs, startAt: pair.offset)
                            }
                            if pair.offset < songs.count - 1 {
                                Divider().background(Theme.sep).padding(.leading, 22)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Theme.bg)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
