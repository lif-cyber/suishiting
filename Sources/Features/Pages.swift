import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 通用

/// 网页版的「区块标题」：左边粗标题，右边一句灰色小字
private struct SectionHead: View {
    var title: String
    var more: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center) {
            Text(title).font(.system(size: Theme.size(19), weight: .bold)).foregroundStyle(Theme.label)
            Spacer()
            if let more {
                // 之前是 onTapGesture：热区只有文字本身（约 60×16），点不准也没按压反馈。
                // 可点的改成 Button 并撑到 44 高，不可点的保持纯文字。
                if let action {
                    Button(action: action) {
                        Text(more)
                            .font(.system(size: Theme.size(13)))
                            .foregroundStyle(Theme.label2)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(more)
                        .font(.system(size: Theme.size(13)))
                        .foregroundStyle(Theme.label2)
                        .frame(minHeight: 44)
                }
            }
        }
        .padding(.top, 6)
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
                .font(.system(size: Theme.size(13), weight: on ? .semibold : .regular))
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

// MARK: - 统一空态与加载态

/// 三页原来各写各的空态：有的只有图标，有的带两行解释，有的有重试按钮。
/// 统一成一套：图标 + 一句主文案 + 可选说明 + 可选重试按钮。
struct EmptyState: View {
    var icon: String = "music.note.list"
    var title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var actionIcon: String = "arrow.clockwise"
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: Theme.size(30)))
                .foregroundStyle(Theme.label3)
            Text(title)
                .font(.system(size: Theme.size(15), weight: .medium))
                .foregroundStyle(Theme.label2)
            if let message {
                Text(message)
                    .font(.system(size: Theme.size(12)))
                    .foregroundStyle(Theme.label3)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 5) {
                        Image(systemName: actionIcon)
                            .font(.system(size: Theme.size(11), weight: .semibold))
                        Text(actionTitle)
                            .font(.system(size: Theme.size(12), weight: .medium))
                    }
                    .foregroundStyle(Theme.tint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.fill))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

struct LoadingBlock: View {
    var text: String = "正在加载…"

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().scaleEffect(0.75)
            Text(text)
                .font(.system(size: Theme.size(12)))
                .foregroundStyle(Theme.label2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

// MARK: - 详情页统一头图

/// 歌单 / 榜单 / 心情三个详情页共用一个头部：封面 + 左下标题副标题 + 右下播放键。
/// 以前三页各写一套（124 方图 / 没有头图 / 全宽图），点进去观感完全不一样。
struct DetailHero: View {
    var cover: String
    var height: CGFloat = 200
    var title: String
    var subtitle: String
    var fallback: [Color] = [Color(hex: 0x8A94A6), Color(hex: 0x39424F)]
    var playEnabled: Bool = true
    var onPlay: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if cover.isEmpty {
                    LinearGradient(colors: fallback,
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                } else {
                    RemoteImage(url: cover)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.60)],
                           startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: Theme.size(22), weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.system(size: Theme.size(11)))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)

            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.system(size: Theme.size(19), weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(Theme.tint))
            }
            .buttonStyle(.plain)
            .disabled(!playEnabled)
            .opacity(playEnabled ? 1 : 0.4)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.top, 8)
    }
}

// MARK: - 歌曲行

struct SongRow: View {
    var song: Song
    var index: Int? = nil
    var showCover: Bool = true
    /// 批量选择态：左侧出勾选圈，整行点击由调用方决定是「播放」还是「勾选」
    var selecting: Bool = false
    var selected: Bool = false
    /// 搜索关键词高亮（3.11.x）：歌名命中的片段用主题色加粗 + 浅色底
    var highlight: String? = nil
    /// 搜索场景的紧凑元信息：歌手 + 音源小标 + 时长，替代默认的单行歌手
    var compactMeta: Bool = false
    var onTap: () -> Void

    // 不再整行订阅 MusicEngine：它每 0.25 秒发一次 time，一屏二十行就是每 0.25 秒
    // 重绘二十次。这里只订阅「队列 / 当前下标 / 播放状态 / 收藏」四个低频信号。
    @State private var isCurrent = false
    @State private var isFav = false
    @State private var isOffline = false
    @State private var dlFrac: Double? = nil
    @State private var showingAdd = false

    private static func mmss(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 歌名关键词高亮：命中片段主题色加粗 + 浅主题底；没有关键词时原样返回
    private func highlightedName() -> AttributedString {
        let raw = song.name
        guard let kw = highlight?.trimmingCharacters(in: .whitespacesAndNewlines), !kw.isEmpty,
              raw.range(of: kw, options: .caseInsensitive) != nil else {
            return AttributedString(raw)
        }
        var out = AttributedString()
        var rest = raw[...]
        var guardCount = 0
        while guardCount < 12, let r = rest.range(of: kw, options: .caseInsensitive) {
            guardCount += 1
            out += AttributedString(String(rest[..<r.lowerBound]))
            var hit = AttributedString(String(rest[r]))
            hit.foregroundColor = Theme.tint
            hit.backgroundColor = Theme.tint.opacity(0.14)
            hit.font = .system(size: Theme.size(15), weight: .semibold)
            out += hit
            rest = rest[r.upperBound...]
        }
        out += AttributedString(String(rest))
        return out
    }

    var body: some View {
        Button {
            Haptics.tap()
            onTap()
        } label: {
            HStack(spacing: 11) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: Theme.size(19)))
                        .foregroundStyle(selected ? Theme.tint : Theme.label3)
                        .transition(.opacity)
                }

                if let index {
                    Text("\(index + 1)")
                        .font(.system(size: Theme.size(14), weight: .medium).monospacedDigit())
                        .foregroundStyle(index < 3 ? Theme.tint : Theme.label3)
                        .frame(width: 22, alignment: .center)
                }

                if showCover {
                    Cover(url: song.cover, size: 44, radius: 8)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(highlightedName())
                        .font(.system(size: Theme.size(15), weight: .medium))
                        .foregroundStyle(isCurrent ? Theme.tint : Theme.label)
                        .lineLimit(1)
                    if compactMeta {
                        HStack(spacing: 6) {
                            Text(song.artist.isEmpty ? "未知歌手" : song.artist)
                                .font(.system(size: Theme.size(12)))
                                .foregroundStyle(Theme.label2)
                                .lineLimit(1)
                            if !song.artist.isEmpty, !song.sourceLabel.isEmpty, song.source != "local" {
                                Text(song.sourceLabel)
                                    .font(.system(size: Theme.size(10), weight: .medium))
                                    .foregroundStyle(Theme.label2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.fill))
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        Text(song.artist.isEmpty ? song.sourceLabel : song.artist)
                            .font(.system(size: Theme.size(12)))
                            .foregroundStyle(Theme.label2)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if compactMeta, song.duration > 0 {
                    Text(Self.mmss(song.duration))
                        .font(.system(size: Theme.size(11)).monospacedDigit())
                        .foregroundStyle(Theme.label3)
                }

                if isFav {
                    Image(systemName: "heart.fill")
                        .font(.system(size: Theme.size(12)))
                        .foregroundStyle(Theme.tint)
                }

                Menu {
                    Button {
                        _ = Library.shared.toggleFavorite(song)
                        sync()
                    } label: {
                        Label(Library.shared.isFavorite(song) ? "取消收藏" : "收藏", systemImage: "heart")
                    }
                    Button {
                        showingAdd = true
                    } label: {
                        Label("加入歌单", systemImage: "text.badge.plus")
                    }
                    Button {
                        MusicEngine.shared.playNext(song)
                    } label: {
                        Label("下一首播放", systemImage: "text.insert")
                    }
                    Button {
                        MusicEngine.shared.append([song])
                    } label: {
                        Label("添加到队列末尾", systemImage: "text.append")
                    }
                    if !song.artist.isEmpty, song.source != "local" {
                        Button {
                            AppRouter.shared.searchSeed = song.artist
                            AppRouter.shared.tab = .search
                        } label: {
                            Label("找这位歌手的歌", systemImage: "magnifyingglass")
                        }
                    }
                    if song.source != "local" {
                        Divider()
                        offlineMenuButton
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: Theme.size(14), weight: .semibold))
                        .foregroundStyle(Theme.label3)
                        .frame(width: 28, height: 28)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                // 菜单内部的项保持系统样式，别也套一层按压高亮
                .buttonStyle(.plain)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        // 长按整行直接出菜单，比去点右侧那个小三点顺手得多
        .contextMenu {
            Button {
                _ = Library.shared.toggleFavorite(song)
                Haptics.success()
                sync()
            } label: {
                Label(Library.shared.isFavorite(song) ? "取消收藏" : "收藏", systemImage: "heart")
            }
            Button {
                showingAdd = true
            } label: {
                Label("加入歌单", systemImage: "text.badge.plus")
            }
            Button {
                MusicEngine.shared.playNext(song)
                Haptics.tap()
            } label: {
                Label("下一首播放", systemImage: "text.insert")
            }
            Button {
                MusicEngine.shared.append([song])
                Haptics.tap()
            } label: {
                Label("添加到队列末尾", systemImage: "text.append")
            }
            if !song.artist.isEmpty, song.source != "local" {
                Button {
                    AppRouter.shared.searchSeed = song.artist
                    AppRouter.shared.tab = .search
                } label: {
                    Label("找这位歌手的歌", systemImage: "magnifyingglass")
                }
            }
            if song.source != "local" {
                Divider()
                offlineMenuButton
            }
        }
        .onAppear { sync() }
        .sheet(isPresented: $showingAdd) {
            AddToPlaylistSheet(song: song).presentationDetents([.medium])
        }
        .onReceive(MusicEngine.shared.$index) { _ in sync() }
        .onReceive(MusicEngine.shared.$isPlaying) { _ in sync() }
        .onReceive(MusicEngine.shared.$queue) { _ in sync() }
        .onReceive(Library.shared.$favorites) { _ in sync() }
        .onReceive(AudioCache.shared.$entries) { _ in sync() }
        .onReceive(AudioCache.shared.$progress) { _ in sync() }
    }

    @ViewBuilder
    private var offlineMenuButton: some View {
        if isOffline {
            Button {
                AudioCache.shared.remove(song)
                Haptics.success()
            } label: {
                Label("删除离线缓存", systemImage: "arrow.down.circle.fill")
            }
        } else if dlFrac != nil {
            Button {
                AudioCache.shared.cancel(song)
                Haptics.tap()
            } label: {
                Label("取消下载", systemImage: "xmark.circle")
            }
        } else {
            Button {
                AudioCache.shared.download(song)
                Haptics.tap()
            } label: {
                Label("下载到本机离线听", systemImage: "arrow.down.circle")
            }
        }
    }

    private func sync() {
        isCurrent = MusicEngine.shared.current?.dedupeKey == song.dedupeKey
        isFav = Library.shared.isFavorite(song)
        isOffline = AudioCache.shared.isCached(song)
        let k = AudioCache.shared.key(song)
        dlFrac = AudioCache.shared.isDownloading(song) ? (AudioCache.shared.progress[k] ?? 0) : nil
    }
}

/// 统一的封面视图（失败时退回灰块 + 音符）
struct Cover: View {
    var url: String
    var size: CGFloat
    var radius: CGFloat = 10

    var body: some View {
        ZStack {
            Theme.fill
            Image(systemName: "music.note")
                .font(.system(size: size * 0.34))
                .foregroundStyle(Theme.label3)
            if !url.isEmpty {
                RemoteImage(url: url, maxPixel: Int(size * 3))
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// 榜单封面：先铺一层渐变兜底，官方图到了再盖上去
struct ChartCover: View {
    let chart: ChartInfo
    var size: CGFloat
    var radius: CGFloat = 12

    @State private var url: String?
    @State private var tries = 0

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x6E7A8A), Color(hex: 0x2A3340)],
                startPoint: .top, endPoint: .bottom
            )

            if let url, !url.isEmpty {
                RemoteImage(url: url, maxPixel: Int(size * 3))
            } else {
                // 取图期间也给个明确的图形，不要只剩一块渐变 + 标题，
                // 那样看起来像「这张卡本来就只有字」
                Image(systemName: "music.note.list")
                    .font(.system(size: size * 0.26))
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: tries) {
            guard url == nil, tries < 2 else { return }
            if let u = await Charts.cardArt(chart), !u.isEmpty {
                url = u
            } else if tries < 2 {
                // 接口偶尔抽风：隔一秒再来一次，而不是让这块永远空着
                try? await Task.sleep(nanoseconds: 900_000_000)
                tries += 1
            }
        }
    }
}

// MARK: - 推荐歌单卡

/// 歌单卡：1:1 封面 + 右上角播放量 + 两行标题（Apple Music / QQ 音乐都是这个结构）。
/// 跟榜单卡的区别是「有播放量、有编辑推荐语、点进去是合辑」。
struct PlaylistCard: View {
    let item: CuratedPlaylist

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(
                    colors: [Color(hex: 0x8A94A6), Color(hex: 0x39424F)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                RemoteImage(url: item.cover, maxPixel: 540)
                if item.playCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "headphones")
                            .font(.system(size: Theme.size(9), weight: .semibold))
                        Text(item.playText)
                            .font(.system(size: Theme.size(10), weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.black.opacity(0.35)))
                    .padding(7)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            // 平台角标：四个平台混排，不标出来分不清这张卡是谁家的
            .overlay(alignment: .topLeading) {
                Text(item.platName)
                    .font(.system(size: Theme.size(9), weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(.black.opacity(0.4)))
                    .padding(7)
            }

            Text(item.name)
                .font(.system(size: Theme.size(13), weight: .semibold))
                .foregroundStyle(Theme.label)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Text(item.desc)
                .font(.system(size: Theme.size(10.5)))
                .foregroundStyle(Theme.label3)
                .lineLimit(1)
        }
    }
}

// MARK: - 「存为歌单」按钮（榜单 / 推荐歌单 / 心情电台共用）

/// 详情页通用的「存为歌单」菜单：全部收藏、存成以页面名命名的新歌单、或自己起名。
/// 搜索页的整批结果能一键入单，榜单和推荐歌单之前没有入口，看到好歌单只能干看着。
struct SaveAllButton: View {
    let songs: [Song]
    let defaultName: String
    @ObservedObject private var library = Library.shared
    @State private var asking = false

    private var cleanName: String {
        let n = defaultName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "新歌单" : n
    }

    var body: some View {
        Menu {
            Button {
                _ = library.addFavorites(songs)
                Haptics.success()
            } label: {
                Label("全部收藏（\(songs.count) 首）", systemImage: "heart")
            }
            Button {
                _ = library.createPlaylist(named: cleanName, songs: songs)
                Haptics.success()
            } label: {
                Label("存成新歌单「\(cleanName)」", systemImage: "plus.rectangle.on.folder")
            }
            Button {
                asking = true
            } label: {
                Label("新歌单并起名…", systemImage: "square.and.pencil")
            }
        } label: {
            Image(systemName: "plus.rectangle.on.folder")
                .font(.system(size: Theme.size(14), weight: .semibold))
                .foregroundStyle(Theme.label)
                .frame(width: 44, height: 34)
                .background(Capsule().fill(Theme.fill))
        }
        .buttonStyle(.plain)
        .disabled(songs.isEmpty)
        .opacity(songs.isEmpty ? 0.5 : 1)
        .accessibilityLabel("存为歌单")
        .sheet(isPresented: $asking) {
            NewPlaylistNameSheet(defaultName: cleanName) { name in
                _ = library.createPlaylist(named: name, songs: songs)
                Haptics.success()
            }
            .presentationDetents([.medium])
        }
    }
}

/// 自己起名建歌单的小表单（用 sheet 而不是 alert：菜单关掉后弹 sheet 稳，键盘也有地方放）
struct NewPlaylistNameSheet: View {
    let defaultName: String
    let onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("歌单名", text: $name)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { create() }
                } footer: {
                    Text("会把这一页的歌全部放进去，重复的自动跳过。")
                }
            }
            .navigationTitle("新建歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { create() }
                        .disabled(clean.isEmpty)
                }
            }
            .onAppear {
                name = defaultName
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true }
            }
        }
    }

    private func create() {
        guard !clean.isEmpty else { return }
        onCreate(clean)
        dismiss()
    }
}

// MARK: - 主页

struct HomeView: View {
    @State private var showSettings = false
    @State private var chips: [String] = HomeFeeds.chips(shuffle: false)
    @State private var mixing = false

    @State private var recommend: [Song] = []
    @State private var mixCount: Int?
    @State private var loadingRec = false
    @State private var playlists: [CuratedPlaylist] = []
    @State private var loadingPlaylists = false
    @State private var showMoodGrid = false

    @ObservedObject private var router = AppRouter.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScrollTopSentinel()
                    header
                    discovery
                }
                // 横向 ScrollView 会把 VStack 的「理想宽度」撑成内容总宽，
                // 于是整块内容比屏幕还宽、两侧几乎顶到边。这里强制取父级宽度。
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await reloadAll() }
            .trackScrollCollapse()
            .navigationBarHidden(true)
            .task {
                if recommend.isEmpty { loadRecommend() }
                if playlists.isEmpty { loadPlaylists() }
                // 六张榜单卡的封面在进页面时预热一次就够，别每次回首页都重打
                Charts.prefetchCoversOnce()
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheet().presentationDetents([.large])
            }
        }
    }

    private var header: some View {
        HStack {
            Text("主页")
                .font(.system(size: Theme.size(30), weight: .bold))
                .foregroundStyle(Theme.label)
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: Theme.size(17), weight: .medium))
                    .foregroundStyle(Theme.label2)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.fill))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 8)
    }

    private var featureCovers: [String] {
        let rec = recommend.map(\.cover).filter { !$0.isEmpty }
        if rec.count >= 3 { return Array(rec.prefix(3)) }
        let pl = playlists.map(\.cover).filter { !$0.isEmpty }
        let all = rec + pl
        return Array(all.prefix(3))
    }

    private var todayCard: some View {
        Button {
            startMix()
        } label: {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if featureCovers.count >= 2 {
                        // minWidth: 0 是必须的：只写 maxWidth 时 HStack 会按图片的
                        // 理想宽度分配，三张封面的比例不一样，拼出来就一宽两窄。
                        HStack(spacing: 0) {
                            ForEach(Array(featureCovers.prefix(3).enumerated()), id: \.offset) { pair in
                                RemoteImage(url: pair.element)
                                    .frame(minWidth: 0, maxWidth: .infinity)
                                    .frame(height: 132)
                                    .clipped()
                            }
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        LinearGradient(
                            colors: [Color(hex: 0x3A1F2A), Color(hex: 0xFA2D48), Color(hex: 0x7A2E5A)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    }
                }

                LinearGradient(
                    colors: [.black.opacity(0.10), .black.opacity(0.62)],
                    startPoint: .top, endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("今日新发现")
                        .font(.system(size: Theme.size(17), weight: .bold))
                        .foregroundStyle(.white)
                    Text(todaySubtitle)
                        .font(.system(size: Theme.size(11)))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)

                Image(systemName: mixing ? "hourglass" : "arrow.right")
                    .font(.system(size: Theme.size(13), weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(.white.opacity(0.18)))
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .frame(height: 132)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(mixing ? 0.82 : 1)
        }
        .buttonStyle(.plain)
        .disabled(mixing)
    }

    private var todaySubtitle: String {
        if mixing { return "正在后台收歌，8 组关键词并发检索…" }
        if let mixCount { return "今天的 \(mixCount) 首，全是没听过的" }
        return "\(chips.count) 组关键词 · 只挑没听过的"
    }

    private var topicRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(chips.enumerated()), id: \.offset) { pair in
                    Button {
                        // 搜索归底部「搜索」标签：把关键词交给搜索页，切过去自动搜一次
                        Haptics.tap()
                        router.searchSeed = pair.element
                        router.tab = .search
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: Self.topicIcons[pair.offset % Self.topicIcons.count])
                                .font(.system(size: Theme.size(11), weight: .semibold))
                                .foregroundStyle(Theme.tint)
                            Text(pair.element)
                                .font(.system(size: Theme.size(13), weight: .medium))
                                .foregroundStyle(Theme.label)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.bg2)
                        )
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) { chips = HomeFeeds.chips(shuffle: true) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: Theme.size(11), weight: .semibold))
                        Text("换一批")
                            .font(.system(size: Theme.size(13), weight: .medium))
                    }
                    .foregroundStyle(Theme.label2)
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.sep, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    )
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .contentMargins(.horizontal, 18, for: .scrollContent)
        .padding(.horizontal, -18)
    }

    /// 一行三张卡，且**留出余量**，永远不给裁切线碰到：
    /// 大改版前封面是 104，三张 104 + 两个 12 = 336，可用宽度 350，右边固定空 14pt，
    /// 所以卡片从来不会被切。这里沿用同样的思路——按屏宽三等分后再收 8pt。
    private var rowTriple: CGFloat {
        let usable = UIScreen.main.bounds.width - 36 - 24
        return min(128, max(88, (usable / 3).rounded(.down) - 8))
    }

    private static let topicIcons = [
        "sparkles", "film", "music.note", "mic", "guitar", "clock", "moon.stars", "headphones"
    ]


    // 横向行一律「铺到屏幕边」：行自身用 .padding(.horizontal, -18) 撑出外层 18pt，
    // 呼吸位改由 .contentMargins 加在行内容里。这样滑动时卡片是在屏幕物理边缘被裁掉，
    // 不会再先撞上一条白色裁切线（1.0.15~1.0.18 的「左右白边」就是裁切线露出的底色）。
    // 注意：不要再加任何渐隐/mask——淡出后露出的也是底色，看着同样像白条。
    private var discovery: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 今日新发现：一张全宽大卡（封面层叠 + 黑渐变），点击直接放今天的混播。
            // 原来这里是一排纯文字灰胶囊 + 一块纯红按钮，看起来像筛选栏，
            // 跟下面有封面的内容卡不是一套视觉语言。
            todayCard
                .padding(.top, 14)

            topicRow
                .padding(.top, 10)

            SectionHead(title: "按心情找歌", more: "全部 20 种") {
                showMoodGrid = true
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(HomeFeeds.moods) { m in
                        NavigationLink(value: m) {
                            MoodCard(mood: m, width: 160, height: 96)
                        }
                        .buttonStyle(MoodPressStyle())
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .padding(.horizontal, -18)
            // 松手后停在卡片边界，不再半张卡露在边上
            .scrollTargetBehavior(.viewAligned)

            SectionHead(title: "根据你喜爱的歌曲推荐", more: loadingRec ? "正在挑…" : "换一批") {
                loadRecommend(force: true)
            }

            if !recommend.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(recommend.enumerated()), id: \.element.id) { pair in
                            Button {
                                MusicEngine.shared.playRow(recommend, startAt: pair.offset)
                            } label: {
                                // 标题从封面挪到下方：104 的图里塞两行字会盖掉大半封面，
                                // 也跟心情卡、歌单卡、榜单卡的“图在上、字在下”不一致。
                                VStack(alignment: .leading, spacing: 5) {
                                    Cover(url: pair.element.cover, size: rowTriple, radius: 14)

                                    Text(pair.element.name)
                                        .font(.system(size: Theme.size(13), weight: .semibold))
                                        .foregroundStyle(Theme.label)
                                        .lineLimit(1)
                                        .frame(width: rowTriple, alignment: .leading)

                                    Text(pair.element.artist.isEmpty ? pair.element.sourceLabel : pair.element.artist)
                                        .font(.system(size: Theme.size(11)))
                                        .foregroundStyle(Theme.label2)
                                        .lineLimit(1)
                                        .frame(width: rowTriple, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 10)
                }
                .frame(maxWidth: .infinity)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .padding(.horizontal, -18)
            .scrollTargetBehavior(.viewAligned)
            } else if loadingRec {
                LoadingBlock(text: "正在按你的口味挑歌…")
            } else {
                Text("多收藏几首、多听几首，「熟悉」之后这里就会有推荐。")
                    .font(.system(size: Theme.size(12)))
                    .foregroundStyle(Theme.label3)
                    .padding(.vertical, 12)
            }

            SectionHead(title: "排行榜", more: "每日更新")

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Charts.featured) { c in
                        NavigationLink(value: c) {
                            VStack(alignment: .leading, spacing: 6) {
                                ChartCover(chart: c, size: rowTriple)
                                Text(c.name)
                                    .font(.system(size: Theme.size(14), weight: .semibold))
                                    .foregroundStyle(Theme.label)
                                Text(c.desc)
                                    .font(.system(size: Theme.size(11)))
                                    .foregroundStyle(Theme.label2)
                                    .lineLimit(2)
                            }
                            .frame(width: rowTriple, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity)
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .padding(.horizontal, -18)
            .scrollTargetBehavior(.viewAligned)

            SectionHead(title: "推荐歌单", more: loadingPlaylists ? "正在取…" : "换一批") {
                loadPlaylists(force: true)
            }

            // 这里是**真正的歌单**，不是榜单：来自网易云的人工歌单流，
            // 每条带封面、播放量和编辑推荐语。之前用的是榜单 id，
            // 所以「推荐歌单」和上面的「排行榜」点进去是同一批歌。
            if playlists.isEmpty {
                if loadingPlaylists {
                    LoadingBlock(text: "正在取今天的歌单…")
                } else {
                    EmptyState(icon: "square.stack", title: "四个平台都没取到",
                               message: "点重试，或稍后再来",
                               actionTitle: "重试") {
                        loadPlaylists(force: true)
                    }
                }
            } else {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                    alignment: .leading,
                    spacing: 16
                ) {
                    ForEach(playlists) { p in
                        NavigationLink(value: p) {
                            PlaylistCard(item: p)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 12)
            }
        }
        .navigationDestination(for: ChartInfo.self) { c in
            ChartDetailView(chart: c)
        }
        .navigationDestination(for: CuratedPlaylist.self) { p in
            PlaylistDetailView(item: p)
        }
        .navigationDestination(for: Mood.self) { m in
            MoodDetailView(mood: m)
        }
        .sheet(isPresented: $showMoodGrid) {
            MoodGridSheet()
        }
    }

    /// 下拉刷新：推荐、歌单、话题池一次全换，不用分别在三个“换一批”上点
    private func reloadAll() async {
        chips = HomeFeeds.chips(shuffle: true)
        async let rec = HomeFeeds.recommend()
        async let pls = Charts.playlists(force: true)
        let (r, p) = await (rec, pls)
        recommend = r
        playlists = p
        mixCount = nil
    }

    /// 混播：8 个角度并发搜 → 去重 → 剔掉听过的 → 打散 → 直接开播
    private func loadPlaylists(force: Bool = false) {
        guard !loadingPlaylists else { return }
        loadingPlaylists = true
        Task {
            // force 才绕开缓存：重试按钮和标题右侧的刷新都走这条，
            // 否则点了「重试」拿到的还是上次那份空结果，看起来像按钮没反应
            let list = await Charts.playlists(force: force)
            await MainActor.run {
                playlists = list
                loadingPlaylists = false
            }
        }
    }

    private func loadRecommend(force: Bool = false) {
        guard !loadingRec else { return }
        loadingRec = true
        Task {
            let list = await HomeFeeds.recommend(force: force)
            await MainActor.run {
                recommend = list
                loadingRec = false
            }
        }
    }

    private func startMix() {
        guard !mixing else { return }
        mixing = true
        Task {
            let (_, songs) = await HomeFeeds.mix()
            await MainActor.run {
                mixing = false
                if songs.isEmpty {
                    // 一个都没收到（网络或音源全挂）就退回普通搜索
                    router.searchSeed = HomeFeeds.mixFallbackWord()
                    router.tab = .search
                } else {
                    mixCount = songs.count
                    MusicEngine.shared.play(songs, startAt: 0)
                }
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

extension Mood: Hashable {
    static func == (l: Mood, r: Mood) -> Bool { l.name == r.name }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

// MARK: - 心情卡

/// 心情卡不再用手写渐变：有真实封面就模糊放大当底图（Apple Music 的 mood 卡做法），
/// 没封面才退回原来的双色渐变。
struct MoodCard: View {
    let mood: Mood
    var width: CGFloat = 160
    var height: CGFloat = 96
    @State private var cover: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let cover, !cover.isEmpty {
                    RemoteImage(url: cover, maxPixel: Int(width * 3))
                        .frame(width: width, height: height)
                        .scaleEffect(1.3)
                        .blur(radius: 16)
                        .frame(width: width, height: height)
                        .clipped()
                } else {
                    LinearGradient(colors: mood.colors,
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }

            // 有图时压暗，保证白字可读；没图时渐变本身够深，只补一点
            Color.black.opacity(cover == nil ? 0.10 : 0.40)

            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.45)],
                           startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 2) {
                Text(mood.name)
                    .font(.system(size: Theme.size(17), weight: .bold))
                    .foregroundStyle(.white)
                Text(mood.sub)
                    .font(.system(size: Theme.size(11)))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
            }
            .padding(12)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: mood.name) {
            cover = await MoodArt.shared.cover(for: mood)
        }
    }
}

struct MoodPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

// MARK: - 心情封面缓存

/// 每张心情卡按自己的关键词去搜一次，取第一首有封面的封面图，落盘缓存 7 天量级。
/// 只对真正被滚到的卡触发（LazyHStack），不会一进页面就打 20 个搜索。
@MainActor
final class MoodArt {
    static let shared = MoodArt()

    private var memory: [String: String] = [:]
    private var running: [String: Task<String?, Never>] = [:]
    private let storeKey = "moodArtCovers.v1"

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: storeKey) as? [String: String] {
            memory = saved
        }
    }

    func cover(for mood: Mood) async -> String? {
        if let hit = memory[mood.name] {
            return hit.isEmpty ? nil : hit
        }
        if let task = running[mood.name] { return await task.value }

        let key = mood.q.isEmpty ? HomeFeeds.familiarQuery() : mood.q
        let sources = Library.shared.activeSources
        let task = Task<String?, Never> {
            let list = await SourceRegistry.search(key, sources: sources, page: 1)
            return list.first(where: { !$0.cover.isEmpty })?.cover
        }
        running[mood.name] = task
        let result = await task.value
        running[mood.name] = nil

        memory[mood.name] = result ?? ""
        UserDefaults.standard.set(memory, forKey: storeKey)
        return result
    }
}

// MARK: - 心情电台

/// 点心情卡落到这里：大封面 + 播放全部 + 歌单。以前是直接 query/run() 跳搜索结果，
/// 点一下就从「内容」变成「搜索按钮」，没有落地感。
struct MoodDetailView: View {
    let mood: Mood
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var page = 1
    @State private var hasMore = true
    @State private var loadingMore = false
    @State private var cover: String?
    /// 这里只调 engine 的方法，不读它的发布属性。
    /// 用 @ObservedObject 订阅的话，播放时每 0.25 秒的进度都会让整页重算，
    /// 这个页面又是几十上百行的列表，滚动就发涩。
    private let engine = MusicEngine.shared

    private var keyword: String { mood.q.isEmpty ? HomeFeeds.familiarQuery() : mood.q }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DetailHero(
                    cover: cover ?? songs.first?.cover ?? "",
                    title: "\(mood.name)电台",
                    subtitle: loading ? "正在按这个情绪挑歌…" : "\(mood.sub) · \(songs.count) 首",
                    fallback: mood.colors,
                    playEnabled: !songs.isEmpty
                ) { engine.play(songs, startAt: 0) }

                HStack(spacing: 10) {
                    Button {
                        guard !songs.isEmpty else { return }
                        engine.play(songs, startAt: 0)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: Theme.size(13), weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 34)
                            .background(Capsule().fill(Theme.tint))
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty)
                    .opacity(songs.isEmpty ? 0.5 : 1)

                    Button {
                        guard !songs.isEmpty else { return }
                        engine.append(songs)
                    } label: {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: Theme.size(14), weight: .semibold))
                            .foregroundStyle(Theme.label)
                            .frame(width: 44, height: 34)
                            .background(Capsule().fill(Theme.fill))
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty)

                    SaveAllButton(songs: songs, defaultName: "\(mood.name)电台")

                    Spacer(minLength: 0)
                }
                .padding(.top, 10)

                if loading {
                    LoadingBlock(text: "正在检索各音源…")
                } else if songs.isEmpty {
                    EmptyState(icon: "music.note.list", title: "这个情绪暂时没搜到",
                               message: "换个心情试试",
                               actionTitle: "重试") { load() }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { pair in
                            SongRow(song: pair.element, index: pair.offset) {
                                engine.playRow(songs, startAt: pair.offset)
                            }
                            if pair.offset < songs.count - 1 {
                                Divider().background(Theme.sep).padding(.leading, 22)
                            }
                        }

                        if hasMore {
                            Button { loadMore() } label: {
                                HStack(spacing: 6) {
                                    if loadingMore { ProgressView().scaleEffect(0.7) }
                                    Text(loadingMore ? "加载中…" : "再收 15 首")
                                        .font(.system(size: Theme.size(13), weight: .medium))
                                }
                                .foregroundStyle(Theme.tint)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                            }
                            .buttonStyle(.plain)
                            .disabled(loadingMore)
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        .task { if songs.isEmpty { load() } }
        .task(id: mood.name) { cover = await MoodArt.shared.cover(for: mood) }
    }

    private func load() {
        loading = true
        let sources = Library.shared.activeSources
        let kw = keyword
        Task {
            let list = await SourceRegistry.search(kw, sources: sources, page: 1)
            await MainActor.run {
                songs = list
                hasMore = list.count >= 15
                page = 1
                loading = false
            }
        }
    }

    private func loadMore() {
        guard !loadingMore, hasMore else { return }
        loadingMore = true
        let next = page + 1
        let sources = Library.shared.activeSources
        let kw = keyword
        Task {
            let more = await SourceRegistry.search(kw, sources: sources, page: next)
            await MainActor.run {
                let known = Set(songs.map(\.dedupeKey))
                songs.append(contentsOf: more.filter { !known.contains($0.dedupeKey) })
                page = next
                hasMore = more.count >= 15
                loadingMore = false
            }
        }
    }
}

// MARK: - 全部心情

struct MoodGridSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                          spacing: 10) {
                    ForEach(HomeFeeds.moods) { m in
                        NavigationLink(value: m) {
                            MoodCard(mood: m, width: 160, height: 96)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(MoodPressStyle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("按心情找歌")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.system(size: Theme.size(15), weight: .semibold))
                }
            }
            .navigationDestination(for: Mood.self) { m in
                MoodDetailView(mood: m)
            }
        }
    }
}

enum HomeFeeds {
    /// 渐变照抄网页版（20 张，不是我编的）
    static let moods: [Mood] = [
        Mood(name: "熟悉", sub: "常听常搜的那几首", q: "", colors: [Color(hex: 0x9FD0E8), Color(hex: 0x4A86AD)]),
        Mood(name: "治愈", sub: "慢一点的温柔", q: "治愈 温柔", colors: [Color(hex: 0x7FD6C0), Color(hex: 0x3AA9A0)]),
        Mood(name: "伤感", sub: "适合一个人听", q: "伤感 情歌", colors: [Color(hex: 0x93A6D8), Color(hex: 0x5C6FAE)]),
        Mood(name: "热血", sub: "把音量开大", q: "热血 高燃", colors: [Color(hex: 0xFF9A62), Color(hex: 0xE8563F)]),
        Mood(name: "安静", sub: "钢琴与轻音乐", q: "安静 轻音乐", colors: [Color(hex: 0xCFC9E8), Color(hex: 0x8F86C6)]),
        Mood(name: "通勤", sub: "路上听的流行", q: "通勤 流行", colors: [Color(hex: 0xF7B267), Color(hex: 0xE08E45)]),
        Mood(name: "睡前", sub: "低音量入睡", q: "睡前 舒缓", colors: [Color(hex: 0x7C8CC4), Color(hex: 0x2F3C72)]),
        Mood(name: "怀旧", sub: "老歌电台", q: "经典 老歌", colors: [Color(hex: 0xC9B08F), Color(hex: 0x9A7C55)]),
        Mood(name: "年代", sub: "老影视 老民歌", q: "影视 老歌", colors: [Color(hex: 0xD6B184), Color(hex: 0xA2714A)]),
        Mood(name: "专注", sub: "学习与工作", q: "学习 轻音乐", colors: [Color(hex: 0x8FB6D9), Color(hex: 0x4A7BA7)]),
        Mood(name: "孤独", sub: "一个人待着", q: "孤独 慢歌", colors: [Color(hex: 0x8D93A8), Color(hex: 0x4D5366)]),
        Mood(name: "思念", sub: "想一个人", q: "思念 情歌", colors: [Color(hex: 0xC3A2C9), Color(hex: 0x7B5C8C)]),
        Mood(name: "深夜", sub: "凌晨还没睡", q: "深夜 情歌", colors: [Color(hex: 0x5F6D9C), Color(hex: 0x232B4A)]),
        Mood(name: "浪漫", sub: "心动与表白", q: "浪漫 情歌", colors: [Color(hex: 0xF3A6C0), Color(hex: 0xC2517F)]),
        Mood(name: "国风", sub: "古风与戏腔", q: "古风 国风", colors: [Color(hex: 0xA9C1A0), Color(hex: 0x5F7F5C)]),
        Mood(name: "粤语", sub: "港乐经典", q: "粤语 金曲", colors: [Color(hex: 0xD8A79A), Color(hex: 0x9C5F4E)]),
        Mood(name: "开车", sub: "路上与高速", q: "开车 高速", colors: [Color(hex: 0x9AB7C9), Color(hex: 0x3F6B80)]),
        Mood(name: "运动", sub: "跑步与健身", q: "跑步 节奏", colors: [Color(hex: 0xFFB072), Color(hex: 0xE2603B)]),
        Mood(name: "雨天", sub: "雨声与慢歌", q: "雨天 情歌", colors: [Color(hex: 0xA8BCC9), Color(hex: 0x5B7183)]),
        Mood(name: "甜", sub: "情歌与心动", q: "甜蜜 情歌", colors: [Color(hex: 0xFF9AB8), Color(hex: 0xE2508A)])
    ]

    /// 词池直接照抄网页版 DISC_POOL（6 类 58 个），不是我编的
    private static let pool: [String] = [
        // 年代
        "80年代 华语 老歌", "90年代 华语 金曲", "2000年代 华语 流行", "千禧年 港台 金曲", "2010 华语 独立",
        "老磁带 华语", "校园民谣 90年代", "港乐 黄金时代",
        // 语种
        "粤语 经典 老歌", "粤语 小众 女声", "粤语 慢歌", "闽南语 歌", "日语 抒情 女声", "日语 独立 乐队",
        "韩语 抒情", "英文 民谣", "英文 独立 乐队", "法语 香颂", "西班牙语 歌", "意大利 歌剧 选段", "俄语 老歌",
        // 流派
        "后摇 纯音乐", "独立 摇滚", "City Pop", "Funk", "灵魂乐", "蓝调 吉他", "爵士 钢琴", "Bossa Nova",
        "国风 古风", "中国风 器乐", "说唱 地下", "氛围 纯音乐", "New Age 冥想", "凯尔特 民谣", "雷鬼",
        // 乐器
        "大提琴 独奏", "口琴 独奏", "陶笛", "手碟", "竖琴", "二胡 独奏", "古琴", "萨克斯", "吉他 指弹", "钢琴 即兴",
        // 场景
        "深夜 电台", "通勤 路上 听", "厨房 做饭 背景", "睡前 助眠", "开车 高速 听", "清晨 清醒",
        "午后 慵懒", "图书馆 安静", "打扫 房间 听",
        // 冷门 / 遗珠
        "冷门 好歌 华语", "遗珠 华语", "小众 高分", "翻唱 经典", "live 现场 版", "电影 原声 配乐",
        "翻唱 女声 好听", "被低估 专辑"
    ]

    static func chips(shuffle: Bool) -> [String] {
        if !shuffle { return Array(pool.prefix(5)) }
        return Array(pool.shuffled().prefix(5))
    }

    /// 「熟悉」：用搜得最多的两三个词当引子；一个都没记过就退回最近听的那首
    static func familiarQuery() -> String {
        let top = Library.shared.topSearchWords(3)
        if !top.isEmpty {
            // 多词拼一起会搜不到，只取最高频的那个
            return top[0]
        }
        return Library.shared.recent.first.map { "\($0.name) \($0.artist)" } ?? "华语 流行"
    }

    /// 混播全空时的兜底关键词
    static func mixFallbackWord() -> String {
        pool.randomElement() ?? "华语 流行"
    }

    // MARK: 推荐
    //
    // 没有服务端，也不该假装有。这里做的是「本地口味画像 + 现搜」：
    //   收藏的歌手 ×3 分、最近播放的歌手 ×1 分、搜过的词 ×2 分（词加权到搜索种子）
    // 取分数最高的几个当种子，去各音源搜，再把听过的、收藏过的剔掉。
    // 优点是完全本地、不需要账号；缺点是没有协同过滤，冷启动阶段只能靠搜索词。

    /// 5 分钟结果缓存：同一批种子重复点“换一批”会连打三组搜索，
    /// 缓存只作用于自动加载，手动换一批（force: true）永远重新搜。
    private static var recCache: (key: String, at: Date, songs: [Song])?

    static func recommend(limit: Int = 12, force: Bool = false) async -> [Song] {
        let lib = Library.shared

        var artistScore: [String: Int] = [:]
        for s in lib.favorites where !s.artist.isEmpty { artistScore[s.artist, default: 0] += 3 }
        for s in lib.recent.prefix(60) where !s.artist.isEmpty { artistScore[s.artist, default: 0] += 1 }

        let artists = artistScore.sorted { $0.value > $1.value }.prefix(3).map { $0.key }

        var seeds = artists
        if seeds.isEmpty { seeds = lib.topSearchWords(2) }
        if seeds.isEmpty { seeds = ["华语 流行"] }

        let cacheKey = seeds.joined(separator: "|") + "#\(limit)"
        if !force,
           let hit = recCache,
           hit.key == cacheKey,
           Date().timeIntervalSince(hit.at) < 300 {
            return hit.songs
        }

        let sources = lib.activeSources
        let known = Set((lib.favorites + Array(lib.recent.prefix(120))).map { $0.dedupeKey })

        var merged: [Song] = []
        await withTaskGroup(of: [Song].self) { group in
            for s in seeds {
                group.addTask { await SourceRegistry.search(s, sources: sources) }
            }
            for await batch in group { merged.append(contentsOf: batch) }
        }

        var seen = Set<String>()
        var preferred: [Song] = []
        var rest: [Song] = []
        for s in merged {
            guard !known.contains(s.dedupeKey) else { continue }
            guard seen.insert(s.dedupeKey).inserted else { continue }
            let hitArtist = !artists.isEmpty && artists.contains { !$0.isEmpty && s.artist.contains($0) }
            if hitArtist { preferred.append(s) } else { rest.append(s) }
        }

        // 同一歌手最多留 3 首，避免整屏都是一个人
        var capped: [Song] = []
        var perArtist: [String: Int] = [:]
        for s in preferred.shuffled() + rest.shuffled() {
            let a = s.artist.isEmpty ? "?" : s.artist
            if perArtist[a, default: 0] >= 3 { continue }
            perArtist[a, default: 0] += 1
            capped.append(s)
            if capped.count >= limit { break }
        }
        recCache = (cacheKey, Date(), capped)
        return capped
    }

    /// 搜索预测用：把词池和心情词合起来当候选
    static var hotWords: [String] {
        pool + moods.compactMap { $0.q.isEmpty ? nil : $0.q }
    }

    /// 今天的混播：按 8 个角度并发搜、合并去重、剔掉最近听过的、打散
    /// 网页版就是这个逻辑（今天的 8 个角度，只挑没听过的）
    static func mix() async -> (words: [String], songs: [Song]) {
        let words = Array(pool.shuffled().prefix(8))
        let sources = Library.shared.activeSources
        let heard = Set(Library.shared.recent.prefix(120).map { $0.dedupeKey })

        var merged: [Song] = []
        await withTaskGroup(of: [Song].self) { group in
            for w in words {
                group.addTask { await SourceRegistry.search(w, sources: sources) }
            }
            for await list in group {
                merged.append(contentsOf: list)
            }
        }

        var seen = Set<String>()
        var out: [Song] = []
        for s in merged where !heard.contains(s.dedupeKey) {
            if seen.insert(s.dedupeKey).inserted { out.append(s) }
            if out.count >= 60 { break }
        }
        // 口味排序（汽水「猜你喜欢」的本地版）：常听完 / 收藏过的歌与歌手往前排，
        // 但仍是权重轮盘抽样，不是死板排序，每天看到的不一样
        return (words, PlayWeight.shared.weightedShuffle(out))
    }
}

// MARK: - 排行榜

struct RankView: View {
    @State private var plat = "qq"
    @ObservedObject private var library = Library.shared

    private let plats: [(id: String, name: String)] = [
        ("qq", "QQ音乐"), ("ne", "网易云"), ("kg", "酷狗"), ("kw", "酷我"), ("ap", "Apple Music")
    ]

    private static func platIcon(_ id: String) -> String {
        switch id {
        case "qq": return "music.note"
        case "ne": return "cloud.fill"
        case "kg": return "waveform"
        case "kw": return "radio.fill"
        default: return "applelogo"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScrollTopSentinel()
                    Text("排行榜")
                        .font(.system(size: Theme.size(30), weight: .bold))
                        .foregroundStyle(Theme.label)
                        .padding(.top, 8)

                    SectionHead(title: "全部榜单")

                    // 平台切换：从纯文字灰胶囊改成带图标的小卡，跟主页话题卡同一套
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(plats, id: \.id) { p in
                                Button { plat = p.id } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: Self.platIcon(p.id))
                                            .font(.system(size: Theme.size(11), weight: .semibold))
                                            .foregroundStyle(plat == p.id ? Theme.tint : Theme.label3)
                                        Text(p.name)
                                            .font(.system(size: Theme.size(13), weight: plat == p.id ? .semibold : .medium))
                                            .foregroundStyle(plat == p.id ? Theme.tint : Theme.label)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 38)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(plat == p.id ? Theme.tint.opacity(0.12) : Theme.bg2)
                                    )
                                    .padding(.vertical, 3)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .frame(maxWidth: .infinity)
                    .contentMargins(.horizontal, 18, for: .scrollContent)
                    .padding(.horizontal, -18)

                    // 每个平台的头号榜做成一张大卡：排行榜页以前没有任何头图，一进来就是小封面列表
                    if let top = Charts.list(plat).first {
                        NavigationLink(value: top) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("今日推荐")
                                        .font(.system(size: Theme.size(11), weight: .medium))
                                        .foregroundStyle(.white.opacity(0.75))
                                    Text(top.name)
                                        .font(.system(size: Theme.size(17), weight: .bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(top.desc)
                                        .font(.system(size: Theme.size(11)))
                                        .foregroundStyle(.white.opacity(0.88))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                ChartCover(chart: top, size: 84, radius: 12)
                            }
                            .padding(.horizontal, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 132)
                            .background(
                                LinearGradient(
                                    colors: [Color(hex: 0x6E7A8A), Color(hex: 0x2A3340)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 8)
                    }

                    if Charts.list(plat).isEmpty {
                        EmptyState(icon: "chart.bar", title: "这个平台暂时没有榜单",
                                   message: "换一个平台看看")
                    } else {
                        LazyVStack(spacing: 0) {
                            let list = Charts.list(plat)
                            ForEach(Array(list.enumerated()), id: \.element.id) { pair in
                                NavigationLink(value: pair.element) {
                                    HStack(spacing: 12) {
                                        ChartCover(chart: pair.element, size: 44, radius: 10)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pair.element.name)
                                                .font(.system(size: Theme.size(15), weight: .semibold))
                                                .foregroundStyle(Theme.label)
                                                .lineLimit(1)
                                            Text(pair.element.desc)
                                                .font(.system(size: Theme.size(11)))
                                                .foregroundStyle(Theme.label2)
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 4)

                                        Image(systemName: "chevron.right")
                                            .font(.system(size: Theme.size(13), weight: .semibold))
                                            .foregroundStyle(Theme.label3)
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if pair.offset < list.count - 1 {
                                    Divider().background(Theme.sep).padding(.leading, 60)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.hidden)
            .trackScrollCollapse()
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
    @State private var loadingMore = false
    @State private var hasMore = true

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                DetailHero(
                    cover: songs.first?.cover ?? "",
                    title: chart.name,
                    subtitle: chart.desc,
                    playEnabled: !songs.isEmpty,
                    onPlay: playAll
                )

                if loading {
                    LoadingBlock(text: "正在取榜单…")
                } else if songs.isEmpty {
                    EmptyState(icon: "chart.bar", title: "榜单取不到",
                               message: "接口偶尔会抽风，点重试或下拉刷新",
                               actionTitle: "重试") {
                        reload()
                    }
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { pair in
                        SongRow(song: pair.element, index: pair.offset) {
                            MusicEngine.shared.playRow(songs, startAt: pair.offset)
                        }
                        if pair.offset < songs.count - 1 {
                            Divider().background(Theme.sep).padding(.leading, 22)
                        }
                    }

                    if hasMore {
                        Button {
                            loadMore()
                        } label: {
                            HStack(spacing: 6) {
                                if loadingMore { ProgressView().scaleEffect(0.7) }
                                Text(loadingMore ? "加载中…" : "加载更多")
                                    .font(.system(size: Theme.size(13), weight: .medium))
                            }
                            .foregroundStyle(Theme.tint)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .buttonStyle(.plain)
                        .disabled(loadingMore)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            let fresh = await Charts.songs(chart, offset: 0, limit: 40)
            songs = fresh
            hasMore = fresh.count >= 40
            loading = false
        }
        .navigationTitle(chart.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SaveAllButton(songs: songs, defaultName: chart.name)
            }
        }
        .task {
            guard songs.isEmpty else { return }
            await loadFirst()
        }
    }

    private func playAll() {
        guard !songs.isEmpty else { return }
        MusicEngine.shared.play(songs, startAt: 0)
    }

    private func reload() {
        loading = true
        Task { await loadFirst() }
    }

    private func loadFirst() async {
        let fresh = await Charts.songs(chart, offset: 0, limit: 40)
        songs = fresh
        hasMore = fresh.count >= 40
        loading = false
    }

    private func loadMore() {
        guard !loadingMore, hasMore else { return }
        loadingMore = true
        Task {
            let more = await Charts.songs(chart, offset: songs.count, limit: 40)
            await MainActor.run {
                // 接口偶尔会重复吐同一批，按 id 去重再拼
                let existing = Set(songs.map { $0.id })
                songs.append(contentsOf: more.filter { !existing.contains($0.id) })
                hasMore = more.count >= 40
                loadingMore = false
            }
        }
    }
}

// MARK: - 歌单详情

struct PlaylistDetailView: View {
    let item: CuratedPlaylist

    @State private var songs: [Song] = []
    @State private var loading = true

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                header

                if loading {
                    LoadingBlock(text: "正在取歌单…")
                } else if songs.isEmpty {
                    EmptyState(icon: "music.note.list", title: "这个歌单取不到",
                               message: "换一个试试，或者过一会儿再来",
                               actionTitle: "重试") {
                        Task { await load() }
                    }
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { pair in
                        SongRow(song: pair.element, index: pair.offset) {
                            MusicEngine.shared.playRow(songs, startAt: pair.offset)
                        }
                        if pair.offset < songs.count - 1 {
                            Divider().background(Theme.sep).padding(.leading, 22)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .background(Theme.bg)
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        loading = true
        let list = await Charts.playlistTracks(item)
        await MainActor.run {
            songs = list
            loading = false
        }
    }

    private var countLine: String {
        let n = songs.isEmpty ? "…" : "\(songs.count)"
        if item.playCount > 0 { return "\(item.playText)次播放 · \(n) 首" }
        return "\(n) 首"
    }

    /// 歌单头：跟榜单详情、心情电台共用同一个 DetailHero，三页点进去观感一致。
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            DetailHero(
                cover: item.cover,
                title: item.name,
                subtitle: item.creator.isEmpty ? countLine : "\(item.creator) · \(countLine)",
                playEnabled: !songs.isEmpty
            ) { playAll() }

            HStack(spacing: 6) {
                Text(item.platName)
                    .font(.system(size: Theme.size(9.5), weight: .semibold))
                    .foregroundStyle(Theme.label2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.fill))
                Text(countLine)
                    .font(.system(size: Theme.size(11)))
                    .foregroundStyle(Theme.label3)
                Spacer(minLength: 4)
            }

            if !item.desc.isEmpty {
                Text(item.desc)
                    .font(.system(size: Theme.size(12)))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button { playAll() } label: {
                    Label("播放全部", systemImage: "play.fill")
                        .font(.system(size: Theme.size(13), weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 34)
                        .background(Capsule().fill(Theme.tint))
                }
                .buttonStyle(.plain)
                .disabled(songs.isEmpty)
                .opacity(songs.isEmpty ? 0.5 : 1)

                Button {
                    guard !songs.isEmpty else { return }
                    MusicEngine.shared.append(songs)
                } label: {
                    Image(systemName: "text.badge.plus")
                        .font(.system(size: Theme.size(14), weight: .semibold))
                        .foregroundStyle(Theme.label)
                        .frame(width: 44, height: 34)
                        .background(Capsule().fill(Theme.fill))
                }
                .buttonStyle(.plain)
                .disabled(songs.isEmpty)

                SaveAllButton(songs: songs, defaultName: item.name)

                Spacer(minLength: 0)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func playAll() {
        guard !songs.isEmpty else { return }
        MusicEngine.shared.play(songs, startAt: 0)
    }
}

// MARK: - 我的

/// 歌单卡顶部 2×2 封面拼贴。以前歌单卡只有两个文字，跟主页有封面的卡完全是两种东西。
struct PlaylistMosaic: View {
    let songs: [Song]

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                tile(0)
                tile(1)
            }
            HStack(spacing: 2) {
                tile(2)
                tile(3)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 126)
        .background(Theme.fill)
        .clipped()
    }

    private func tile(_ i: Int) -> some View {
        ZStack {
            Theme.fill
            Image(systemName: "music.note")
                .font(.system(size: Theme.size(13)))
                .foregroundStyle(Theme.label3)
            if songs.count > i, !songs[i].cover.isEmpty {
                RemoteImage(url: songs[i].cover, maxPixel: 300)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 62)
        .clipped()
    }
}

struct MineView: View {
    @ObservedObject private var library = Library.shared
    @ObservedObject private var offline = AudioCache.shared
    @State private var showSettings = false
    @State private var newPlaylist = false
    @State private var draftName = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScrollTopSentinel()

                    HStack {
                        Text("我的")
                            .font(.system(size: Theme.size(30), weight: .bold))
                            .foregroundStyle(Theme.label)
                        Spacer()
                        Button { showSettings = true } label: {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: Theme.size(17), weight: .medium))
                                .foregroundStyle(Theme.label2)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Theme.fill))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("设置")
                    }
                    .padding(.top, 8)

                    // 一行统计，让「我的」有“我”的存在感，而不是三行设置列表
                    HStack(spacing: 6) {
                        statItem("\(library.favorites.count)", "首收藏")
                        dot
                        statItem("\(library.playlists.count)", "张歌单")
                        dot
                        statItem("\(library.recent.count)", "首听过")
                    }
                    .padding(.top, 6)

                    SectionHead(title: "资料库", more: "共 \(library.favorites.count + library.localSongs.count) 首")

                    VStack(spacing: 0) {
                        libRow(icon: "heart.fill", tintB: 0xFA2D38, tintE: 0xE01E5A,
                               title: "我的收藏", sub: "\(library.favorites.count) 首歌曲") {
                            SongListView(title: "我的收藏", kind: .favorites)
                        }
                        Divider().background(Theme.sep).padding(.leading, 64)
                        libRow(icon: "folder.fill", tintB: 0x6E7A8A, tintE: 0x3B4652,
                               title: "本地音乐",
                               sub: library.localSongs.isEmpty
                                   ? "手机里的歌 · 点进去导入"
                                   : "\(library.localSongs.count) 首 · 点进去可继续导入") {
                            LocalMusicView()
                        }
                        Divider().background(Theme.sep).padding(.leading, 64)
                        libRow(icon: "clock.fill", tintB: 0x2E8BE6, tintE: 0x1B5FBF,
                               title: "最近播放",
                               sub: library.recent.isEmpty ? "还没有播放记录" : "\(library.recent.count) 首") {
                            SongListView(title: "最近播放", kind: .recent)
                        }
                        Divider().background(Theme.sep).padding(.leading, 64)
                        libRow(icon: "arrow.down.circle.fill", tintB: 0x34C759, tintE: 0x1E9E4A,
                               title: "离线音乐",
                               sub: offline.sortedEntries.isEmpty
                                   ? "下载到本机的歌 · 没网也能听"
                                   : "\(offline.sortedEntries.count) 首 · \(OfflineListView.sizeText(offline.totalBytes))") {
                            OfflineListView()
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg2)
                    )

                    SectionHead(title: "歌单", more: "新建") { newPlaylist = true }

                    // 一张歌单都没有时不要只放一张 1/2 宽的虚线卡，右边会空一大块。
                    // 空状态改成整行的横卡，把「怎么开始」说清楚。
                    if library.playlists.isEmpty {
                        Button { newPlaylist = true } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Theme.tint.opacity(0.10))
                                    .frame(width: 44, height: 44)
                                    .overlay(
                                        Image(systemName: "plus")
                                            .font(.system(size: Theme.size(18), weight: .semibold))
                                            .foregroundStyle(Theme.tint)
                                    )

                                VStack(alignment: .leading, spacing: 3) {
                                    Text("新建歌单")
                                        .font(.system(size: Theme.size(15), weight: .semibold))
                                        .foregroundStyle(Theme.tint)
                                    Text("把喜欢的歌攒成一张自己的歌单")
                                        .font(.system(size: Theme.size(11)))
                                        .foregroundStyle(Theme.label3)
                                }

                                Spacer(minLength: 8)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: Theme.size(12), weight: .semibold))
                                    .foregroundStyle(Theme.label3)
                            }
                            .padding(.horizontal, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 82)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg2)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Theme.sep, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 10)
                    } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                              spacing: 10) {
                        // 结构和歌单卡一一对应：上面 126 的封面区 + 下面两行文字块。
                        // 以前写死 148 高，比歌单卡矮一截，同一行并排看着一高一低
                        Button { newPlaylist = true } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                VStack(spacing: 6) {
                                    Image(systemName: "plus")
                                        .font(.system(size: Theme.size(17), weight: .semibold))
                                    Text("新建歌单")
                                        .font(.system(size: Theme.size(13), weight: .semibold))
                                }
                                .foregroundStyle(Theme.tint)
                                .frame(maxWidth: .infinity)
                                .frame(height: 126)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("新建歌单")
                                        .font(.system(size: Theme.size(13), weight: .semibold))
                                        .foregroundStyle(Theme.tint)
                                        .lineLimit(1)
                                    Text("攒一张自己的歌单")
                                        .font(.system(size: Theme.size(11)))
                                        .foregroundStyle(Theme.label2)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.bg2)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(Theme.sep, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            )
                        }
                        .buttonStyle(.plain)

                        ForEach(library.playlists) { p in
                            NavigationLink {
                                MyPlaylistDetailView(playlistID: p.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    PlaylistMosaic(songs: p.songs)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.name)
                                            .font(.system(size: Theme.size(13), weight: .semibold))
                                            .foregroundStyle(Theme.label)
                                            .lineLimit(1)
                                        Text("\(p.songs.count) 首")
                                            .font(.system(size: Theme.size(11)))
                                            .foregroundStyle(Theme.label2)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                }
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg2)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    library.deletePlaylist(p.id)
                                } label: {
                                    Label("删除歌单", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.top, 10)
                    }

                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .trackScrollCollapse()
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

    private func statItem(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: Theme.size(17), weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.label)
            Text(label)
                .font(.system(size: Theme.size(11)))
                .foregroundStyle(Theme.label2)
        }
    }

    private var dot: some View {
        Circle()
            .fill(Theme.label3)
            .frame(width: 3, height: 3)
            .padding(.horizontal, 2)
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
                    .overlay(Image(systemName: icon).font(.system(size: Theme.size(17), weight: .semibold)).foregroundStyle(.white))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: Theme.size(15), weight: .semibold)).foregroundStyle(Theme.label)
                    Text(sub).font(.system(size: Theme.size(11))).foregroundStyle(Theme.label2).lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: Theme.size(13), weight: .semibold))
                    .foregroundStyle(Theme.label3)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 歌曲列表（收藏 / 最近共用）

/// 列表的「身份」：决定能不能批量选、底部操作栏给什么动作。
/// 收藏和最近都要读 Library 的实时数据（而不是进页面那一刻的快照），
/// 否则批量取消收藏后列表不会跟着变。
enum SongListKind {
    case plain
    case favorites
    case recent
}

struct SongListView: View {
    let title: String
    var songs: [Song] = []
    var kind: SongListKind = .plain
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = Library.shared

    @State private var selecting = false
    @State private var picked = Set<String>()
    @State private var confirmClearRecent = false
    @State private var confirmUnfavorite = false

    private var list: [Song] {
        switch kind {
        case .favorites: return library.favorites
        case .recent: return library.recent
        case .plain: return songs
        }
    }

    private var pickedSongs: [Song] { list.filter { picked.contains($0.dedupeKey) } }

    var body: some View {
        Group {
            if list.isEmpty {
                EmptyState(icon: "music.note.list", title: "这里还是空的",
                           message: "去主页逛逛，收藏几首喜欢的",
                           actionTitle: "去主页逛逛",
                           actionIcon: "house") {
                    AppRouter.shared.tab = .home
                    dismiss()
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { pair in
                                let s = pair.element
                                SongRow(song: s,
                                        index: selecting ? nil : pair.offset,
                                        selecting: selecting,
                                        selected: picked.contains(s.dedupeKey)) {
                                    if selecting {
                                        Haptics.selection()
                                        togglePick(s)
                                    } else {
                                        MusicEngine.shared.playRow(list, startAt: pair.offset)
                                    }
                                }
                                if pair.offset < list.count - 1 {
                                    Divider().background(Theme.sep).padding(.leading, selecting ? 56 : 22)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.hidden)

                    if selecting && kind == .favorites { batchBar }
                }
            }
        }
        .background(Theme.bg)
        .navigationTitle(selecting && !picked.isEmpty ? "已选 \(picked.count) 首" : title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                switch kind {
                case .plain:
                    EmptyView()
                case .favorites:
                    if !list.isEmpty {
                        Button(selecting ? "完成" : "选择") {
                            Haptics.tap()
                            picking(favoritesMode: !selecting)
                        }
                        .font(.system(size: Theme.size(13), weight: .medium))
                        .foregroundStyle(Theme.tint)
                    }
                case .recent:
                    if !list.isEmpty {
                        Button("清空") { confirmClearRecent = true }
                            .font(.system(size: Theme.size(13), weight: .medium))
                            .foregroundStyle(Theme.tint)
                    }
                }
            }
        }
        .confirmationDialog("清空最近播放记录？", isPresented: $confirmClearRecent, titleVisibility: .visible) {
            Button("清空", role: .destructive) {
                library.clearRecent()
                Haptics.success()
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("取消收藏选中的 \(picked.count) 首？", isPresented: $confirmUnfavorite, titleVisibility: .visible) {
            Button("取消收藏", role: .destructive) {
                _ = library.removeFavorites(pickedSongs)
                picked.removeAll()
                selecting = false
                Haptics.success()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var batchBar: some View {
        HStack(spacing: 10) {
            Button(picked.count == list.count ? "取消全选" : "全选") {
                Haptics.selection()
                if picked.count == list.count {
                    picked.removeAll()
                } else {
                    picked = Set(list.map { $0.dedupeKey })
                }
            }
            .font(.system(size: Theme.size(14), weight: .medium))
            .foregroundStyle(Theme.label)

            Spacer(minLength: 0)

            Text("已选 \(picked.count)")
                .font(.system(size: Theme.size(12)))
                .foregroundStyle(Theme.label3)

            Button {
                Haptics.tap()
                confirmUnfavorite = true
            } label: {
                Text("取消收藏")
                    .font(.system(size: Theme.size(14), weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Capsule().fill(Theme.tint))
            }
            .buttonStyle(.plain)
            .disabled(picked.isEmpty)
            .opacity(picked.isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func picking(favoritesMode: Bool) {
        selecting = favoritesMode
        picked.removeAll()
    }

    private func togglePick(_ s: Song) {
        if picked.contains(s.dedupeKey) { picked.remove(s.dedupeKey) } else { picked.insert(s.dedupeKey) }
    }
}

// MARK: - 自建歌单详情

/// 自己的歌单：右上角「…」改名 / 删除，列表可批量多选后移出歌单或移到别的歌单。
/// 以前直接复用只读的 SongListView，Library 里的 remove(_:fromPlaylist:) 根本没接到界面。
struct MyPlaylistDetailView: View {
    let playlistID: String
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selecting = false
    @State private var picked = Set<String>()
    @State private var showingAdd = false
    @State private var confirmRemove = false
    @State private var confirmDelete = false
    @State private var askingRename = false
    @State private var draftName = ""

    private var playlist: Playlist? { library.playlists.first(where: { $0.id == playlistID }) }
    private var songs: [Song] { playlist?.songs ?? [] }
    private var pickedSongs: [Song] { songs.filter { picked.contains($0.dedupeKey) } }

    var body: some View {
        Group {
            if let p = playlist {
                if p.songs.isEmpty {
                    EmptyState(icon: "music.note.list", title: "这张歌单还是空的",
                               message: "去搜索里选歌加入，或长按任意歌曲选「加入歌单」",
                               actionTitle: "去搜索",
                               actionIcon: "magnifyingglass") {
                        AppRouter.shared.tab = .search
                        dismiss()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                HStack(spacing: 8) {
                                    Text("共 \(p.songs.count) 首")
                                        .font(.system(size: Theme.size(12)))
                                        .foregroundStyle(Theme.label3)
                                    Spacer(minLength: 4)
                                    if !selecting {
                                        Button("选择") {
                                            Haptics.tap()
                                            selecting = true
                                        }
                                        .font(.system(size: Theme.size(13), weight: .medium))
                                        .foregroundStyle(Theme.tint)
                                    }
                                }
                                .padding(.top, 10)
                                .padding(.bottom, 4)

                                ForEach(Array(p.songs.enumerated()), id: \.element.id) { pair in
                                    let s = pair.element
                                    SongRow(song: s,
                                            index: selecting ? nil : pair.offset,
                                            selecting: selecting,
                                            selected: picked.contains(s.dedupeKey)) {
                                        if selecting {
                                            Haptics.selection()
                                            togglePick(s)
                                        } else {
                                            MusicEngine.shared.playRow(p.songs, startAt: pair.offset)
                                        }
                                    }
                                    if pair.offset < p.songs.count - 1 {
                                        Divider().background(Theme.sep).padding(.leading, selecting ? 56 : 22)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                        }
                        .scrollIndicators(.hidden)

                        if selecting { batchBar }
                    }
                }
            } else {
                EmptyState(icon: "music.note.list", title: "这张歌单已经不在了",
                           message: "可能刚才删掉了，返回「我的」看看别的")
                    .frame(maxHeight: .infinity)
            }
        }
        .background(Theme.bg)
        .navigationTitle(selecting && !picked.isEmpty ? "已选 \(picked.count) 首" : (playlist?.name ?? "歌单"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if selecting {
                    Button("完成") {
                        selecting = false
                        picked.removeAll()
                    }
                    .font(.system(size: Theme.size(13), weight: .medium))
                    .foregroundStyle(Theme.tint)
                } else if playlist != nil {
                    Menu {
                        Button {
                            draftName = playlist?.name ?? ""
                            askingRename = true
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Label("删除歌单", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: Theme.size(17)))
                            .foregroundStyle(Theme.label2)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                }
            }
        }
        .sheet(isPresented: $showingAdd) {
            AddToPlaylistSheet(songs: pickedSongs, excluding: playlistID, onAdded: { removePicked() })
                .presentationDetents([.medium, .large])
        }
        .alert("重命名歌单", isPresented: $askingRename) {
            TextField("歌单名", text: $draftName)
            Button("取消", role: .cancel) { draftName = "" }
            Button("保存") {
                _ = library.renamePlaylist(playlistID, to: draftName)
                draftName = ""
                Haptics.success()
            }
        }
        .confirmationDialog("把选中的 \(picked.count) 首从这张歌单移出？", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("移出歌单", role: .destructive) { removePicked() }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("删除歌单「\(playlist?.name ?? "")」？只删歌单，收藏和其它歌单不受影响。",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除歌单", role: .destructive) {
                library.deletePlaylist(playlistID)
                Haptics.success()
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var batchBar: some View {
        HStack(spacing: 10) {
            Button(picked.count == songs.count ? "取消全选" : "全选") {
                Haptics.selection()
                if picked.count == songs.count {
                    picked.removeAll()
                } else {
                    picked = Set(songs.map { $0.dedupeKey })
                }
            }
            .font(.system(size: Theme.size(14), weight: .medium))
            .foregroundStyle(Theme.label)

            Spacer(minLength: 0)

            Text("已选 \(picked.count)")
                .font(.system(size: Theme.size(12)))
                .foregroundStyle(Theme.label3)

            Button {
                Haptics.tap()
                showingAdd = true
            } label: {
                Text("移到…")
                    .font(.system(size: Theme.size(14), weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Capsule().fill(Theme.fill))
            }
            .buttonStyle(.plain)
            .disabled(picked.isEmpty)
            .opacity(picked.isEmpty ? 0.45 : 1)

            Button {
                Haptics.tap()
                confirmRemove = true
            } label: {
                Text("移出歌单")
                    .font(.system(size: Theme.size(14), weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Capsule().fill(Theme.tint))
            }
            .buttonStyle(.plain)
            .disabled(picked.isEmpty)
            .opacity(picked.isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func togglePick(_ s: Song) {
        if picked.contains(s.dedupeKey) { picked.remove(s.dedupeKey) } else { picked.insert(s.dedupeKey) }
    }

    private func removePicked() {
        let n = library.remove(pickedSongs, fromPlaylist: playlistID)
        picked.removeAll()
        selecting = false
        if n > 0 { Haptics.success() }
    }
}

// MARK: - 本地音乐

/// 从「文件」里选音频导入。拷到沙盒 Documents/Local 下，Song.url 存的是绝对路径。
/// 本地歌不走任何音源解析，也跳过联网取词（按名字搜反而会抓到别的版本）。
struct LocalMusicView: View {
    @ObservedObject private var library = Library.shared
    @State private var importing = false
    @State private var importingTip: String?

    /// .lrc 不是标准 UTI，得按扩展名现造一个，否则选择器里选不到字幕文件
    private var importTypes: [UTType] {
        var t: [UTType] = [.audio]
        if let lrc = UTType(filenameExtension: "lrc") { t.append(lrc) }
        t.append(.plainText)
        return t
    }

    var body: some View {
        Group {
            if library.localSongs.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: Theme.size(34)))
                        .foregroundStyle(Theme.label3)
                    Text("还没有导入本地歌")
                        .font(.system(size: Theme.size(15), weight: .medium))
                        .foregroundStyle(Theme.label2)
                    Text("支持 mp3 / flac / m4a / wav，同名 .lrc 一起选进来就有歌词")
                        .font(.system(size: Theme.size(12)))
                        .foregroundStyle(Theme.label3)
                    Button("从文件导入") { importing = true }
                        .font(.system(size: Theme.size(14), weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Theme.tint))
                        .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(library.localSongs.enumerated()), id: \.element.url) { pair in
                            SongRow(song: pair.element) {
                                MusicEngine.shared.playRow(library.localSongs, startAt: pair.offset)
                            }
                            if pair.offset < library.localSongs.count - 1 {
                                Divider().background(Theme.sep).padding(.leading, 22)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    if let tip = importingTip {
                        Text(tip)
                            .font(.system(size: Theme.size(12)))
                            .foregroundStyle(Theme.label3)
                            .padding(.top, 10)
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Theme.bg)
        .navigationTitle("本地音乐")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("导入") { importing = true }
            }
        }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: importTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                let added = LocalImport.add(urls)
                importingTip = added > 0 ? "已导入 \(added) 首" : "没有新增（可能已经导过）"
            case .failure(let e):
                importingTip = "导入失败：\(e.localizedDescription)"
            }
        }
    }
}

enum LocalImport {
    static var dir: URL {
        let u = Store.dir.appendingPathComponent("Local", isDirectory: true)
        if !FileManager.default.fileExists(atPath: u.path) {
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        }
        return u
    }

    @discardableResult
    static func add(_ urls: [URL]) -> Int {
        var n = 0
        for src in urls {
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }

            let ext = src.pathExtension.lowercased()
            let base = src.deletingPathExtension().lastPathComponent
            var dest = dir.appendingPathComponent(src.lastPathComponent)

            if FileManager.default.fileExists(atPath: dest.path) {
                if ext == "lrc" {
                    // 字幕同名直接覆盖，方便你改了再导一次
                    try? FileManager.default.removeItem(at: dest)
                } else {
                    dest = dir.appendingPathComponent("\(base)-\(Int(Date().timeIntervalSince1970)).\(ext)")
                }
            }

            do {
                try FileManager.default.copyItem(at: src, to: dest)
            } catch {
                continue
            }

            // .lrc 只是顺带拷进来，不单独算一首歌
            guard ext != "lrc" else { continue }

            var song = Song(
                id: dest.lastPathComponent,
                name: base,
                artist: "本地",
                album: "",
                cover: "",
                duration: 0,
                source: "local",
                url: dest.path
            )
            // 同名 .lrc 存在就挂上，播放时直接读本地字幕
            let lrc = dir.appendingPathComponent(base + ".lrc")
            if FileManager.default.fileExists(atPath: lrc.path) {
                song.lrcPath = lrc.path
            }

            Library.shared.addLocal(song)
            n += 1
        }
        return n
    }
}
