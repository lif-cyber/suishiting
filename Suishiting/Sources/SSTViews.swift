import SwiftUI

// MARK: - 通用组件
struct CoverView: View {
    var url: String
    var size: CGFloat
    var radius: CGFloat = SST.coverR
    var letter: String = ""
    @State private var image: UIImage?
    @State private var ready = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [SST.accent.opacity(0.55), SST.accent2.opacity(0.25), .black],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .opacity(ready ? 1 : 0)
            } else if letter.isEmpty {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.28, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            } else {
                Text(letter)
                    .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: url) {
            ready = false
            guard !url.isEmpty else { return }
            let img = await Sources.image(url)
            guard !Task.isCancelled else { return }
            image = img
            withAnimation(.easeOut(duration: 0.32)) { ready = img != nil }
        }
    }
}

struct CoverFill: View {
    var url: String
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            LinearGradient(colors: [SST.accent.opacity(0.5), SST.accent2.opacity(0.22), .black],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Image(systemName: "music.note").font(.system(size: 44, weight: .semibold)).foregroundStyle(.white.opacity(0.4)) }
        }
        .clipped()
        .task(id: url) { if !url.isEmpty { image = await Sources.image(url) } }
    }
}

struct Chip: View {
    var title: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(SST.font(13, .semibold))
                .foregroundStyle(isOn ? .white : SST.sub)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(
                    Capsule().fill(isOn ? AnyShapeStyle(SST.accent) : AnyShapeStyle(SST.card))
                )
                .overlay(Capsule().strokeBorder(SST.hair, lineWidth: isOn ? 0 : 0.5))
        }
        .buttonStyle(.plain)
    }
}

struct SectionHeader: View {
    var title: String
    var trailing: String?
    var onTrailing: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(SST.font(17, .bold)).foregroundStyle(SST.ink)
            Spacer()
            if let trailing {
                Button(trailing) { onTrailing?() }
                    .font(SST.font(12)).foregroundStyle(SST.sub)
            }
        }
        .padding(.horizontal, SST.page)
    }
}

struct SongRow: View {
    var song: Song
    var showSource = true

    var body: some View {
        HStack(spacing: 12) {
            CoverView(url: song.cover, size: 46, radius: SST.inlineR, letter: String(song.name.prefix(1)))
            VStack(alignment: .leading, spacing: 3) {
                Text(song.name).font(SST.font(15, .semibold)).foregroundStyle(SST.ink).lineLimit(1)
                Text(showSource ? "\(song.artist) · \(song.srcName)" : song.artist)
                    .font(SST.mini).foregroundStyle(SST.sub).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !song.quality.isEmpty {
                Text(song.quality)
                    .font(SST.font(10, .semibold))
                    .foregroundStyle(SST.accent2)
            }
        }
        .padding(.horizontal, SST.page)
        .frame(height: 64)
        .contentShape(Rectangle())
    }
}

struct PrimaryButton: View {
    var title: String
    var symbol: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13, weight: .bold))
                Text(title).font(SST.font(13, .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Capsule().fill(LinearGradient(colors: [SST.accent, SST.accent2],
                                                     startPoint: .leading, endPoint: .trailing)))
            .shadow(color: SST.accent.opacity(0.16), radius: 6, y: 3)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 首页
struct HomeView: View {
    @ObservedObject var library = Library.shared
    @ObservedObject var player = Player.shared
    @State private var daily: [Song] = []
    @State private var discover: [Song] = []
    @State private var trending: [Song] = []
    @State private var keyword = ""
    @State private var showSearch = false
    @State private var mood = "推荐"
    @State private var hot: [Song] = []
    @State private var fresh: [Song] = []
    @State private var rising: [Song] = []
    @State private var showDiscoverAll = false
    @State private var showChartsAll = false
    @State private var loadFailed = false
    @State private var reloadToken = 0
    @State private var quick: QuickChart?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("随身听")
                    .font(SST.font(30, .bold))
                    .foregroundStyle(SST.ink)
                    .padding(.horizontal, SST.page)
                    .padding(.top, 56)
                HStack(spacing: 14) {
                    Button { showSearch = true } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundStyle(SST.sub)
                            Text("搜索歌曲、歌手、专辑").font(SST.font(14)).foregroundStyle(SST.sub)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .background(Capsule().fill(SST.card))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, SST.page)

                Text("今日新发现")
                    .font(SST.font(11.5, .bold)).tracking(2)
                    .foregroundStyle(SST.tertiary)
                    .padding(.horizontal, SST.page)

                HStack(spacing: 8) {
                    ForEach(["推荐", "热歌", "新歌", "飙升"], id: \.self) { t in
                        Chip(title: t, isOn: t == mood) {
                            withAnimation(.easeInOut(duration: 0.2)) { mood = t }
                        }
                    }
                }
                .padding(.horizontal, SST.page)

                if loadFailed {
                    Button { reloadToken += 1 } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "wifi.exclamationmark")
                            Text("数据没取到，点这里重试").font(SST.font(13, .semibold))
                            Spacer()
                            Image(systemName: "arrow.clockwise")
                        }
                        .foregroundStyle(SST.accent)
                        .padding(.horizontal, 14).frame(height: 40)
                        .background(Capsule().fill(SST.card))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, SST.page)
                }

                heroCard

                dailyMixButton

                SectionHeader(title: "发现更多", trailing: "全部") { showDiscoverAll = true }
                    .padding(.top, 4)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(discover.prefix(6).enumerated()), id: \.element.id) { i, song in
                            Button {
                                Task { await player.play(song, in: discover, at: i) }
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    CoverView(url: song.cover, size: 120, radius: SST.coverR)
                                        .frame(width: 120, height: 168)
                                        .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
                                    Text(song.name).font(SST.font(12.5, .semibold))
                                        .foregroundStyle(SST.ink).lineLimit(1)
                                        .frame(width: 120, alignment: .leading)
                                    Text(song.artist).font(SST.font(11)).foregroundStyle(SST.sub)
                                        .lineLimit(1).frame(width: 120, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .contentShape(Rectangle())
                        }
                    }
                    .padding(.horizontal, SST.page)
                }

                SectionHeader(title: "排行榜", trailing: "全部") { showChartsAll = true }
                HStack(spacing: 12) {
                    chartCard(title: "QQ 热歌榜", songs: daily) {
                        quick = QuickChart(title: "QQ 音乐热歌榜", sub: "巅峰榜 · 站内热度前 300", songs: daily)
                    }
                    chartCard(title: "网易热歌榜", songs: trending) {
                        quick = QuickChart(title: "网易云热歌榜", sub: "云音乐热歌榜", songs: trending)
                    }
                }
                .padding(.horizontal, SST.page)

                Spacer(minLength: 120)
            }
            .padding(.top, 8)
        }
        .background(AppBackdrop())
        .toolbar(.hidden, for: .navigationBar)
        .ignoresSafeArea(edges: .top)
        .compactOnScroll()
        .refreshable {
            reloadToken += 1
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
        .sheet(isPresented: $showSearch) { SearchView() }
        .sheet(isPresented: $showDiscoverAll) {
            NavigationStack {
                SongListView(title: "发现更多", subtitle: "\(discover.count) 首", songs: discover)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showDiscoverAll = false } } }
            }
        }
        .sheet(item: $quick) { q in
            NavigationStack {
                SongListView(title: q.title, subtitle: q.sub, songs: q.songs)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { quick = nil } } }
            }
        }
        .sheet(isPresented: $showChartsAll) {
            NavigationStack {
                ChartsView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showChartsAll = false } } }
            }
        }
        .task(id: reloadToken) {
            if daily.isEmpty { daily = Source.qq.cachedChart("26") }
            if daily.isEmpty { daily = Source.ne.cachedChart("3778678") }
            if discover.isEmpty { discover = Source.qq.cachedChart("62") }
            if trending.isEmpty { trending = Source.ne.cachedChart("3778678") }
            loadFailed = daily.isEmpty
            async let qq26 = Source.qq.chart("26")
            async let neHot = Source.ne.chart("3778678")
            async let qq62 = Source.qq.chart("62")
            async let qq27 = Source.qq.chart("27")
            let (rawQ, rawT, rawD, rawN) = await (qq26, neHot, qq62, qq27)

            var q = rawQ
            if q.isEmpty { q = rawT }
            daily = Array(q.prefix(12))
            trending = rawT
            var d = rawD
            if d.isEmpty { d = await Source.ne.chart("19723756") }
            discover = d
            rising = d
            hot = q
            var n = rawN
            if n.isEmpty { n = await Source.ne.chart("3779629") }
            fresh = n
            loadFailed = daily.isEmpty && hot.isEmpty && trending.isEmpty
        }
    }

    private var moodSongs: [Song] {
        switch mood {
        case "热歌": return hot.isEmpty ? daily : hot
        case "新歌": return fresh.isEmpty ? daily : fresh
        case "飙升": return rising.isEmpty ? daily : rising
        default: return daily
        }
    }

    private var heroSong: Song? { moodSongs.first }

    private var moodColor: Color {
        switch mood {
        case "热歌": return Color(hex: 0x6C7BFF)
        case "新歌": return Color(hex: 0x2ED9C3)
        case "飙升": return Color(hex: 0xFF8A3D)
        default: return SST.accent
        }
    }

    private var moodWash: some View {
        LinearGradient(colors: [moodColor.opacity(0.50), moodColor.opacity(0.08), .clear],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .animation(.easeInOut(duration: 0.3), value: mood)
    }

    private var heroTitle: String {
        switch mood {
        case "热歌": return "全网都在听"
        case "新歌": return "今天刚发的"
        case "飙升": return "热度涨最快"
        default: return "为你挑的今天"
        }
    }

    private var heroCard: some View {
        ZStack(alignment: .bottomLeading) {
            CoverFill(url: heroSong?.cover ?? "")
                .frame(height: 208)
            moodWash
            LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(mood) · \(max(moodSongs.count, 1)) 首")
                    .font(SST.font(11.5, .bold)).tracking(1.6).foregroundStyle(SST.accent2)
                Text(heroTitle).font(SST.pageT).foregroundStyle(.white)
                ForEach(moodSongs.prefix(3)) { s in
                    Text("\(s.name) · \(s.artist)")
                        .font(SST.font(13)).foregroundStyle(.white.opacity(0.78))
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)

            HStack {
                Spacer()
                Button {
                    if let s = heroSong { Task { await player.play(s, in: moodSongs, at: 0) } }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(LinearGradient(colors: [SST.accent, SST.accent2],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
                        .shadow(color: SST.accent.opacity(0.45), radius: 16, y: 8)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 16).padding(.bottom, 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .frame(height: 208)
        .clipShape(RoundedRectangle(cornerRadius: SST.cardR, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SST.cardR, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .clear],
                                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.30), radius: 26, y: 14)
        .padding(.horizontal, SST.page)
    }

    private var dailyMixButton: some View {
        Button {
            Task {
                if moodSongs.isEmpty { return }
                await player.play(moodSongs[0], in: moodSongs, at: 0)
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("放今天的混播").font(SST.font(16, .bold)).foregroundStyle(.white)
                    Text("按你的口味随机 · 无限").font(SST.mini).foregroundStyle(.white.opacity(0.8))
                }
                Spacer()
                Image(systemName: "infinity")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(.white.opacity(0.22)))
            }
            .padding(.horizontal, 18)
            .frame(height: 76)
            .background(RoundedRectangle(cornerRadius: SST.cardR, style: .continuous)
                .fill(LinearGradient(colors: [SST.accent.opacity(0.92), SST.accent2.opacity(0.85)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(RoundedRectangle(cornerRadius: SST.cardR, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, SST.page)
    }

    private func chartCard(title: String, songs: [Song], action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(SST.font(15, .bold)).foregroundStyle(SST.ink)
                ForEach(songs.prefix(3)) { s in
                    Text("· \(s.name) · \(s.artist)")
                        .font(SST.mini).foregroundStyle(SST.sub).lineLimit(1)
                }
                if songs.isEmpty {
                    Text("未取到 · 点这里看全部榜").font(SST.mini).foregroundStyle(SST.sub)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glass()
    }
}

// MARK: - 排行榜
struct ChartsView: View {
    @State private var filter: Source? = nil
    @State private var cache: [String: [Song]] = [:]

    private var entries: [ChartEntry] {
        filter == nil ? ChartCatalog.all : ChartCatalog.all.filter { $0.plat == filter }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("排行榜")
                    .font(SST.font(30, .bold)).foregroundStyle(SST.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SST.page)
                    .padding(.top, 56)
                    .padding(.bottom, 4)

                HStack(spacing: 8) {
                    Chip(title: "全部", isOn: filter == nil) { filter = nil }
                    ForEach(Source.allCases, id: \.self) { s in
                        Chip(title: s.name, isOn: filter == s) { filter = s }
                    }
                }
                .padding(.horizontal, SST.page)

                ForEach(entries) { e in
                    NavigationLink {
                        SongListView(title: "\(e.plat.name)\(e.name)", subtitle: e.subtitle,
                                     songs: cache[e.id] ?? [], keywordForLoad: e.id)
                    } label: {
                        HStack(spacing: 12) {
                            CoverView(url: cache[e.id]?.first?.cover ?? "", size: 72, radius: 12)
                                .frame(width: 72, height: 90)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(e.plat.name)\(e.name)").font(SST.font(16, .bold)).foregroundStyle(SST.ink)
                                Text(e.subtitle).font(SST.mini).foregroundStyle(SST.sub)
                                ForEach((cache[e.id] ?? []).prefix(2)) { s in
                                    Text("· \(s.name) · \(s.artist)")
                                        .font(SST.mini).foregroundStyle(SST.sub).lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(SST.tertiary)
                        }
                        .padding(14)
                        .glass()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, SST.page)
                    .task {
                        guard cache[e.id] == nil else { return }
                        let disk = e.plat.cachedChart(e.cid)
                        if !disk.isEmpty { cache[e.id] = disk }
                        let fresh = await e.plat.chart(e.cid)
                        if !fresh.isEmpty { cache[e.id] = fresh }
                        else if disk.isEmpty { cache[e.id] = [] }
                    }
                }
                Spacer(minLength: 120)
            }
            .padding(.top, 8)
        }
        .background(AppBackdrop())
        .toolbar(.hidden, for: .navigationBar)
        .ignoresSafeArea(edges: .top)
        .compactOnScroll()
    }
}

// MARK: - 我的音乐
struct LibraryView: View {
    @ObservedObject var library = Library.shared
    @State private var newList = ""
    @State private var showNewList = false

    var body: some View {
        List {
            Text("我的音乐")
                .font(SST.font(30, .bold)).foregroundStyle(SST.ink)
                .listRowInsets(EdgeInsets(top: 56, leading: 20, bottom: 4, trailing: 20))
                .listRowBackground(Color.clear)
            Section("资料库") {
                row("收藏", "heart.fill", "\(library.favorites.count)") { FavoritesView() }
                row("本地音乐", "folder.fill", "\(library.localFiles.count)") { LocalView() }
                row("最近播放", "clock.fill", "\(library.history.count)") { HistoryView() }
                row("已下载", "arrow.down.circle.fill", "\(library.downloads.count)") { DownloadsView() }
                row("下载队列", "arrow.down.to.line", "") { DownloadCenterView() }
                row("听歌足迹", "calendar", "") { HeatmapView() }
            }
            Section("歌单") {
                ForEach(library.playlists) { pl in
                    NavigationLink {
                        PlaylistDetailView(name: pl.name)
                    } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 8).fill(SST.accent.opacity(0.2))
                                .frame(width: 34, height: 34)
                                .overlay(Image(systemName: "music.note.list").foregroundStyle(SST.accent))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pl.name).font(SST.font(14.5, .semibold)).foregroundStyle(SST.ink)
                                Text("\(pl.songs.count) 首").font(SST.mini).foregroundStyle(SST.sub)
                            }
                        }
                    }
                }
                Button {
                    showNewList = true
                } label: {
                    Label("新建歌单", systemImage: "plus")
                        .foregroundStyle(SST.accent)
                }
            }
            Section {
                NavigationLink { SettingsView() } label: {
                    Label("设置", systemImage: "gearshape")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .toolbar(.hidden, for: .navigationBar)
        .ignoresSafeArea(edges: .top)
        .compactOnScroll()
        .alert("新建歌单", isPresented: $showNewList) {
            TextField("歌单名", text: $newList)
            Button("取消", role: .cancel) { newList = "" }
            Button("创建") {
                if !newList.isEmpty { library.createPlaylist(newList); newList = "" }
            }
        }
    }

    private func row<D: View>(_ title: String, _ symbol: String, _ count: String, @ViewBuilder destination: () -> D) -> some View {
        NavigationLink { destination() } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 7).fill(SST.accent.opacity(0.16))
                    .frame(width: 28, height: 28)
                    .overlay(Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(SST.accent))
                Text(title).font(SST.font(15)).foregroundStyle(SST.ink)
                Spacer()
                Text(count).font(SST.font(13)).foregroundStyle(SST.sub)
            }
        }
    }
}

struct FavoritesView: View {
    @ObservedObject var library = Library.shared
    var body: some View {
        SongListView(title: "收藏", subtitle: "\(library.favorites.count) 首", songs: library.favorites)
    }
}

struct HistoryView: View {
    @ObservedObject var library = Library.shared
    var body: some View {
        SongListView(title: "最近播放", subtitle: "\(library.history.count) 首", songs: library.history)
    }
}

// MARK: - 搜索
struct SearchView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var keyword = ""
    @State private var results: [Song] = []
    @State private var loading = false
    @State private var filter: Source? = nil
    @State private var pending: Task<Void, Never>? = nil
    private let hots = ["周杰伦", "林俊杰", "邓紫棋", "陈奕迅", "薛之谦"]
    @ObservedObject private var library = Library.shared

    var body: some View {
        NavigationStack {
            List {
                if keyword.isEmpty {
                    if !library.recentSearch.isEmpty {
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(library.recentSearch, id: \.self) { h in
                                        Chip(title: h, isOn: false) { keyword = h; runNow() }
                                    }
                                }
                            }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        } header: {
                            HStack {
                                Text("最近搜索")
                                Spacer()
                                Button("清空") { library.clearRecentSearch() }
                                    .font(SST.mini)
                            }
                        }
                    }
                    Section("热门") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(hots, id: \.self) { h in
                                    Chip(title: h, isOn: false) { keyword = h; runNow() }
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        HStack(spacing: 8) {
                            Chip(title: "全部", isOn: filter == nil) { filter = nil; runNow() }
                            ForEach(Source.allCases, id: \.self) { s in
                                Chip(title: s.name, isOn: filter == s) { filter = s; runNow() }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        if loading {
                            ProgressView()
                        }
                        ForEach(shown) { s in
                            Button {
                                Task { await Player.shared.play(s, in: shown) }
                                dismiss()
                            } label: { SongRow(song: s) }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("\(shown.count) 个结果").font(SST.mini)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppBackdrop())
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "歌曲 / 歌手 / 专辑")
            .onSubmit(of: .search) { runNow(record: true) }
            .onChange(of: keyword) { _ in
                schedule()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
        }
    }

    private var shown: [Song] {
        filter == nil ? results : results.filter { $0.src == filter!.rawValue }
    }

    /// 敲字后延迟 450ms 再发请求：省接口、防止结果乱序
    private func schedule() {
        pending?.cancel()
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard kw.count >= 1 else { results = []; loading = false; return }
        pending = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            if Task.isCancelled { return }
            await perform(kw)
        }
    }

    private func runNow(record: Bool = false) {
        pending?.cancel()
        let kw = keyword.trimmingCharacters(in: .whitespaces)
        guard kw.count >= 1 else { results = []; return }
        if record { Library.shared.rememberSearch(kw) }
        pending = Task { await perform(kw) }
    }

    private func perform(_ kw: String) async {
        loading = true
        var all: [Song] = []
        for s in Library.shared.orderedSources where s.supportsSearch {
            if Task.isCancelled { return }
            all += await s.search(kw)
        }
        if Task.isCancelled { return }
        let seen = all
        await MainActor.run {
            self.results = seen
            self.loading = false
        }
    }
}


struct QuickChart: Identifiable {
    var id = UUID()
    var title: String
    var sub: String
    var songs: [Song]
}
