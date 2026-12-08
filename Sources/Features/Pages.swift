import SwiftUI

// MARK: - 主页

struct HomeView: View {
    @State private var query = ""
    @State private var results: [Song] = []
    @State private var searching = false
    @State private var searched = false
    @FocusState private var focused: Bool
    @ObservedObject private var library = Library.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchBar

                    if searching {
                        HStack {
                            ProgressView()
                            Text("正在检索各音源…")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.label2)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 40)
                    } else if !results.isEmpty {
                        resultHeader
                        LazyVStack(spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { i, song in
                                SongRow(song: song, index: i) {
                                    MusicEngine.shared.play(results, startAt: i)
                                }
                                if i < results.count - 1 {
                                    Divider().background(Theme.sep).padding(.leading, 70)
                                }
                            }
                        }
                    } else if searched {
                        emptyState
                    } else {
                        idle
                    }
                }
                .padding(16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("随身听")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    // MARK: 搜索

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.label2)

            TextField("搜索歌曲、歌手", text: $query)
                .font(.system(size: 15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .onSubmit(run)

            if !query.isEmpty {
                Button {
                    query = ""
                    results = []
                    searched = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.label3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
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

    private var resultHeader: some View {
        HStack {
            Text("找到 \(results.count) 首")
                .font(.system(size: 13))
                .foregroundStyle(Theme.label2)
            Spacer()
            Button {
                guard !results.isEmpty else { return }
                MusicEngine.shared.play(results, startAt: 0)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill").font(.system(size: 11))
                    Text("播放全部").font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(Theme.tint)
            }
            .buttonStyle(.plain)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform.slash")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Theme.label3)
            Text("没有找到结果")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.label2)
            Text("换关键词，或到设置里打开更多音源")
                .font(.system(size: 12))
                .foregroundStyle(Theme.label3)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }

    // MARK: 空闲态

    private var idle: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !library.recent.isEmpty {
                Text("最近播放")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.label)
                LazyVStack(spacing: 0) {
                    ForEach(Array(library.recent.prefix(8).enumerated()), id: \.element.id) { i, song in
                        SongRow(song: song, index: i) {
                            MusicEngine.shared.play(Array(library.recent.prefix(30)), startAt: i)
                        }
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(Theme.label3)
                    Text("搜一首歌开始")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.label2)
                    Text("酷我 · QQ音乐 · 网易云 三源并发检索")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.label3)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            }
        }
    }
}

// MARK: - 歌曲行

struct SongRow: View {
    let song: Song
    let index: Int
    var onPlay: () -> Void

    @ObservedObject private var engine = MusicEngine.shared

    private var isCurrent: Bool {
        engine.current?.id == song.id && engine.current?.source == song.source
    }

    var body: some View {
        Button(action: onPlay) {
            HStack(spacing: 12) {
                cover

                VStack(alignment: .leading, spacing: 3) {
                    Text(song.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isCurrent ? Theme.tint : Theme.label)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(song.artist.isEmpty ? "未知歌手" : song.artist)
                            .lineLimit(1)
                        Text("·")
                        Text(song.sourceLabel)
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.label2)
                }

                Spacer(minLength: 0)

                if isCurrent && engine.isPlaying {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tint)
                } else {
                    Text(PlayerView.mmss(song.duration))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.label3)
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.fill)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.label3)
                )
            if let url = URL(string: song.cover), !song.cover.isEmpty {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Color.clear
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .frame(width: 46, height: 46)
    }
}

// MARK: - 排行榜（占位，M3 接真实榜单）

struct RankView: View {
    var body: some View {
        NavigationStack {
            List {
                ForEach(0..<8, id: \.self) { i in
                    HStack(spacing: 12) {
                        Text("\(i + 1)")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(i < 3 ? Theme.tint : Theme.label3)
                            .frame(width: 22)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.fill)
                            .frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 5) {
                            RoundedRectangle(cornerRadius: 4).fill(Theme.fill).frame(width: 160, height: 12)
                            RoundedRectangle(cornerRadius: 4).fill(Theme.fill).frame(width: 90, height: 10)
                        }
                        Spacer()
                    }
                    .listRowBackground(Theme.bg)
                }
            }
            .listStyle(.plain)
            .navigationTitle("排行榜")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}

// MARK: - 我的

struct MineView: View {
    @ObservedObject private var library = Library.shared

    var body: some View {
        NavigationStack {
            List {
                Section("收藏 \(library.favorites.count) 首") {
                    if library.favorites.isEmpty {
                        Text("在播放页点心形收藏").font(.system(size: 13)).foregroundStyle(Theme.label3)
                    }
                    ForEach(Array(library.favorites.prefix(20).enumerated()), id: \.element.id) { i, song in
                        Button {
                            MusicEngine.shared.play(library.favorites, startAt: i)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).font(.system(size: 14, weight: .medium))
                                Text(song.artist).font(.system(size: 11)).foregroundStyle(Theme.label2)
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.label)
                    }
                }

                Section("最近播放 \(library.recent.count) 首") {
                    if library.recent.isEmpty {
                        Text("还没有播放记录").font(.system(size: 13)).foregroundStyle(Theme.label3)
                    }
                    ForEach(Array(library.recent.prefix(20).enumerated()), id: \.element.id) { i, song in
                        Button {
                            MusicEngine.shared.play(Array(library.recent.prefix(30)), startAt: i)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).font(.system(size: 14, weight: .medium))
                                Text(song.artist).font(.system(size: 11)).foregroundStyle(Theme.label2)
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.label)
                    }
                }

                Section {
                    Label("设置", systemImage: "gearshape.fill")
                    Label("关于随身听", systemImage: "info.circle.fill")
                }
            }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}
