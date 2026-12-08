import SwiftUI
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers

// MARK: - 列表页（含批量选择与长按菜单）
struct SongListView: View {
    var title: String
    var subtitle: String
    var songs: [Song]
    var keywordForLoad: String? = nil
    var playlistName: String? = nil

    @ObservedObject private var player = Player.shared
    @ObservedObject private var library = Library.shared
    @State private var loaded: [Song] = []
    @State private var selecting = false
    @State private var picked = Set<String>()
    @State private var showNewList = false
    @State private var newListName = ""
    @State private var target: DetailTarget?
    @State private var failed = false
    @State private var moreLoading = false

    private var shown: [Song] { songs.isEmpty && keywordForLoad != nil ? loaded : songs }

    var body: some View {
        List {
            Section {
                header
                    .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 12, trailing: 20))
                    .listRowBackground(Color.clear)
            }
            if shown.isEmpty, keywordForLoad != nil {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: failed ? "wifi.exclamationmark" : "hourglass")
                            .font(.system(size: 26, weight: .semibold)).foregroundStyle(SST.sub)
                        Text(failed ? "这个榜单没取到歌" : "正在拉取榜单…")
                            .font(SST.key).foregroundStyle(SST.ink)
                        Text(failed ? "接口在手机上被拦了，会自动换备用通道再试" : "")
                            .font(SST.mini).foregroundStyle(SST.sub).multilineTextAlignment(.center)
                        Button("重新加载") { Task { await loadSongs() } }
                            .font(SST.font(14, .semibold)).foregroundStyle(SST.accent)
                            .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowBackground(Color.clear)
                }
            }
            Section {
                ForEach(shown) { s in
                    Button {
                        if selecting { togglePick(s) } else { play(s) }
                    } label: {
                        HStack {
                            SongRow(song: s)
                            if selecting {
                                Image(systemName: picked.contains(s.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked.contains(s.id) ? SST.accent : SST.tertiary)
                                    .padding(.trailing, 20)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(SST.bg)
                    .contextMenu {
                        Button { play(s) } label: { Label("播放", systemImage: "play.fill") }
                        Button { enqueueNext(s) } label: { Label("下一首播放", systemImage: "text.insert") }
                        Button {
                            library.toggleFavorite(s)
                        } label: {
                            Label(library.isFavorite(s) ? "取消收藏" : "收藏",
                                  systemImage: library.isFavorite(s) ? "heart.slash" : "heart")
                        }
                        Button { DownloadCenter.shared.enqueue(s) } label: { Label("下载", systemImage: "arrow.down.circle") }
                        Divider()
                        Button { target = .init(song: s, album: true) } label: { Label("查看专辑", systemImage: "square.stack") }
                        Button { target = .init(song: s, album: false) } label: { Label("查看歌手", systemImage: "person.crop.circle") }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { remove(s) } label: { Label("删除", systemImage: "trash") }
                    }
                }
                if keywordForLoad != nil, !shown.isEmpty, shown.count >= 30 {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack {
                            Spacer()
                            if moreLoading { ProgressView().scaleEffect(0.8) }
                            Text(moreLoading ? "加载中…" : "加载更多").font(SST.font(13, .semibold))
                            Spacer()
                        }
                        .foregroundStyle(SST.accent)
                        .frame(height: 46)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .navigationTitle(title).hidesBottomBars()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "完成" : "选择") {
                    selecting.toggle()
                    if !selecting { picked.removeAll() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { if selecting { batchBar } }
        .sheet(item: $target) { t in
            NavigationStack {
                Group {
                    if t.album { AlbumView(song: t.song, pool: shown) }
                    else { ArtistView(song: t.song, pool: shown) }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { target = nil } } }
            }
        }
        .task { if shown.isEmpty { await loadSongs() } }
        .alert("加入歌单", isPresented: $showNewList) {
            TextField("歌单名", text: $newListName)
            Button("取消", role: .cancel) { newListName = "" }
            Button("新建") {
                if !newListName.isEmpty {
                    library.createPlaylist(newListName)
                    for s in shown where picked.contains(s.id) { library.add(s, to: newListName) }
                    newListName = ""; selecting = false; picked.removeAll()
                }
            }
        } message: { Text("会新建歌单并把选中歌曲放进去") }
    }

    private func loadMore() async {
        guard !moreLoading, let key = keywordForLoad,
              let entry = ChartCatalog.all.first(where: { $0.id == key }) else { return }
        moreLoading = true
        defer { moreLoading = false }
        let page = await entry.plat.chartMore(entry.cid, offset: loaded.count)
        if page.isEmpty {
            failed = loaded.isEmpty
        } else {
            let existing = Set(loaded.map(\.id))
            loaded.append(contentsOf: page.filter { !existing.contains($0.id) })
            Trace.add("榜单更多 \(title) + \(page.count) 首")
        }
    }

    private func loadSongs() async {
        guard songs.isEmpty, let key = keywordForLoad,
              let entry = ChartCatalog.all.first(where: { $0.id == key }) else { return }
        failed = false
        let disk = entry.plat.cachedChart(entry.cid)
        if !disk.isEmpty { loaded = disk }
        let got = await entry.plat.chart(entry.cid)
        if !got.isEmpty { loaded = got }
        failed = loaded.isEmpty
        Trace.add("榜单加载 \(title) → \(got.count) 首")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            CoverView(url: shown.first?.cover ?? "", size: 104, letter: String((shown.first?.name ?? "").prefix(1)))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(SST.pageT).foregroundStyle(SST.ink)
                Text(subtitle.isEmpty ? "\(shown.count) 首" : subtitle)
                    .font(SST.mini).foregroundStyle(SST.sub)
                PrimaryButton(title: "播放全部", symbol: "play.fill") {
                    if let f = shown.first { Task { await player.play(f, in: shown, at: 0) } }
                }
                .padding(.top, 4)
            }
            Spacer()
        }
    }

    private var batchBar: some View {
        HStack {
            Button("全选") {
                if picked.count == shown.count { picked.removeAll() }
                else { picked = Set(shown.map(\.id)) }
            }
            Spacer()
            Button("收藏") { for s in shown where picked.contains(s.id) { if !library.isFavorite(s) { library.toggleFavorite(s) } } }
            Spacer()
            Button("加歌单") { showNewList = true }
            Spacer()
            Button("下载") { Task { for s in shown where picked.contains(s.id) { await download(s) } } }
        }
        .font(SST.font(13, .semibold))
        .tint(SST.accent)
        .padding(.horizontal, 24)
        .frame(height: 52)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(SST.hair, lineWidth: 0.5))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func togglePick(_ s: Song) {
        if picked.contains(s.id) { picked.remove(s.id) } else { picked.insert(s.id) }
    }

    private func play(_ s: Song) {
        Task { await player.play(s, in: shown) }
    }

    private func enqueueNext(_ s: Song) { player.enqueueNext(s) }

    private func remove(_ s: Song) {
        guard let name = playlistName else { return }
        if let i = library.playlists.firstIndex(where: { $0.name == name }),
           let j = library.playlists[i].songs.firstIndex(of: s) {
            library.playlists[i].songs.remove(at: j)
        }
    }

    private func download(_ s: Song) async {
        guard let r = try? await Sources.resolve(s) else { return }
        let ext = r.url.absoluteString.lowercased().contains(".flac") ? "flac" : "mp3"
        let name = "\(s.name) - \(s.artist).\(ext)".replacingOccurrences(of: "/", with: "_")
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let path = dir.appendingPathComponent(name).path
        try? await Net.download(r.url, to: path)
        library.addDownload(.init(name: s.name, artist: s.artist, path: path, duration: s.duration))
    }
}

// MARK: - 播放页
struct DetailTarget: Identifiable {
    let id = UUID()
    var song: Song
    var album: Bool
}

struct PlayerView: View {
    @ObservedObject private var player = Player.shared
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss

    var ns: Namespace.ID? = nil
    var onClose: (() -> Void)? = nil

    private func close() {
        if let onClose = onClose { onClose() } else { dismiss() }
    }

    @State private var showLyrics = false
    @State private var baseColor = Color(hex: 0x3A0E1A)
    @State private var showQueue = false
    @State private var showRate = false
    @State private var dragY: CGFloat = 0
    @State private var target: DetailTarget?
    @State private var failed = false
    @State private var moreLoading = false
    @AppStorage("sw_lyricScale") private var lyricScale: Double = 1.0
    @AppStorage("sw_lyricShift") private var lyricShift: Double = 0
    @State private var showLyricSettings = false
    @State private var fallbackBusy = false
    @State private var dragTime: Double? = nil

    static let lyricColors: [UInt32] = [0xFA2D48, 0xFFFFFF, 0xFF7AB6, 0x7AB8FF, 0xFFB259, 0x7BE58C]

    private var song: Song? { player.current }

    var body: some View {
        ZStack {
            if let cover = song?.cover, !cover.isEmpty {
                CoverFill(url: cover)
                    .blur(radius: 46)
                    .scaleEffect(1.35)
                    .opacity(0.96)
                    .overlay(Color.black.opacity(0.42))
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.5), value: cover)
            }
            AuroraBackground(base: baseColor).opacity(0.55).ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                if showLyrics { lyricView } else { coverView }
                Spacer(minLength: 8)
                metaBlock
                progressBlock
                controls
                volumeRow
                auxRow
            }
            .padding(.bottom, 8)
        }
        .task(id: song?.cover) {
            guard let url = song?.cover, !url.isEmpty, let img = await Sources.image(url) else { return }
            withAnimation(.easeInOut(duration: 0.45)) { baseColor = Color(uiColor: averageColor(img)) }
        }
        .offset(y: dragY)
        .simultaneousGesture(
            DragGesture(minimumDistance: 24).onChanged { v in
                if v.translation.height > 0 { dragY = v.translation.height * 0.9 }
            }.onEnded { v in
                if dragY > 140 || v.predictedEndTranslation.height > 260 {
                    close()
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) { dragY = 0 }
                }
            }
        )
        .sheet(item: $target) { t in
            NavigationStack {
                Group {
                    if t.album {
                        AlbumView(song: t.song, pool: player.queue)
                    } else {
                        ArtistView(song: t.song, pool: player.queue)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { target = nil }
                    }
                }
            }
        }
        .sheet(isPresented: $showQueue) { QueueView().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showLyricSettings) {
            NavigationStack {
                Form {
                    Section("歌词颜色") {
                        HStack(spacing: 14) {
                            ForEach(Self.lyricColors, id: \.self) { hex in
                                Button {
                                    library.lyricColorHex = hex
                                } label: {
                                    Circle().fill(Color(hex: hex))
                                        .frame(width: 30, height: 30)
                                        .overlay(Circle().strokeBorder(.white.opacity(library.lyricColorHex == hex ? 0.95 : 0),
                                                                       lineWidth: 2))
                                        .shadow(color: Color(hex: hex).opacity(0.4), radius: 5, y: 2)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 2)
                    }
                    Section("歌词字号") {
                        Picker("字号", selection: $lyricScale) {
                            Text("小").tag(0.85); Text("标准").tag(1.0)
                            Text("大").tag(1.15); Text("特大").tag(1.3)
                        }
                        .pickerStyle(.segmented)
                    }
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("歌词延迟"); Spacer()
                                Text(String(format: "%+.1f 秒", lyricShift))
                                    .foregroundStyle(SST.accent).font(SST.font(13, .semibold))
                            }
                            Slider(value: $lyricShift, in: -1...1, step: 0.1)
                            
                        }
                        Button("重置") { lyricScale = 1.0; lyricShift = 0 }
                    } header: { Text("同步") }
                    footer: { Text("对不上拍的时候往正方向拖，最多 ±1 秒") }
                }
                .navigationTitle("歌词设置").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showLyricSettings = false } } }
            }
            .presentationDetents([.medium])
        }
        .confirmationDialog("播放倍速", isPresented: $showRate, titleVisibility: .visible) {
            ForEach([0.5, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                Button(String(format: "%.2gx", r)) { player.setRate(Float(r)) }
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { close() } label: {
                Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 44, height: 44)
            }
            Spacer()
            Text("正在播放").font(SST.font(13)).foregroundStyle(.white.opacity(0.6))
            Spacer()
            Menu {
                Menu("播放速度") {
                    ForEach([0.5, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                        Button(String(format: "%.2gx", r)) { player.setRate(Float(r)) }
                    }
                }
                Button("歌词设置") { showLyricSettings = true }
                if let s = song {
                    Button("下载到本地") { DownloadCenter.shared.enqueue(s) }
                }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
    }

    private var coverView: some View {
        CoverView(url: song?.cover ?? "", size: min(UIScreen.main.bounds.width - 76, 330), radius: 22, letter: String((song?.name ?? "").prefix(1)))
            .npMatch("npcover", ns, isSource: false)
            .shadow(color: .black.opacity(0.55), radius: 26, y: 14)
            .gesture(
                SpatialTapGesture(count: 2).onEnded { v in
                    let w = UIScreen.main.bounds.width
                    let delta: Double = v.location.x < w / 2 ? -15 : 15
                    player.seek(max(0, min(max(0, player.duration - 1), player.currentTime + delta)))
                }
            )
            .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { showLyrics.toggle() } }
    }

    private var lyricView: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { i, line in
                        lyricLine(line, active: isActive(i))
                            .id(i)
                    }
                }
                .padding(.vertical, 120)
                .frame(maxWidth: .infinity)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                         .init(color: .black, location: 0.18),
                                         .init(color: .black, location: 0.82),
                                         .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(height: min(UIScreen.main.bounds.width - 40, 360))
            .onTapGesture { withAnimation(.easeInOut(duration: 0.25)) { showLyrics.toggle() } }
            .onChange(of: activeIndex) { idx in
                if idx >= 0 { withAnimation { proxy.scrollTo(idx, anchor: .center) } }
            }
            .overlay(alignment: .topTrailing) {
                Button { showLyricSettings = true } label: {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .padding(.top, 4).padding(.trailing, 16)
            }
        }
    }

    private func isActive(_ i: Int) -> Bool { i == activeIndex }

    private var activeIndex: Int {
        guard !player.lyrics.isEmpty else { return -1 }
        var idx = -1
        let now = dragTime ?? player.currentTime
        for (i, l) in player.lyrics.enumerated() where l.time <= now + 0.2 + lyricShift { idx = i }
        return idx
    }

    /// 逐字染色 + 对比度校验后的高亮色
    private func lyricLine(_ line: LyricLine, active: Bool) -> some View {
        let highlight = readable(Color(hex: library.lyricColorHex), on: .black, min: 4.5)
        let nextTime = nextTime(after: line)
        let span = max(1.2, nextTime - line.time)
        let now = dragTime ?? player.currentTime
        let progress = active ? max(0, min(1, (now - line.time) / span)) : 0
        let full = line.text
        let cut = active ? Int((Double(full.count) * progress).rounded()) : 0

        var attr = AttributedString(full)
        attr.font = SST.font((active ? 17 : 15) * lyricScale, active ? .semibold : .regular)
        if active {
            let idx = attr.index(attr.startIndex, offsetByCharacters: min(cut, full.count))
            attr[attr.startIndex..<idx].foregroundColor = highlight
            attr[idx...].foregroundColor = Color.white.opacity(0.46)
        } else {
            attr.foregroundColor = Color.white.opacity(0.34)
        }
        return VStack(spacing: 4) {
            Text(attr)
                .multilineTextAlignment(.center)
            if !line.translation.isEmpty {
                Text(line.translation)
                    .font(SST.font(12.5 * lyricScale))
                    .foregroundStyle(.white.opacity(active ? 0.55 : 0.26))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 28)
        .contentShape(Rectangle())
        .onTapGesture {
            dragTime = nil
            player.seek(max(0, line.time - 0.15))
            if !player.isPlaying { player.toggle() }
        }
    }

    /// 当前源取不到链时，按歌名+歌手去其它源找同曲直接放
    private func playFallback() async {
        guard let s = song, !fallbackBusy else { return }
        fallbackBusy = true
        defer { fallbackBusy = false }
        for src in [Source.ne, Source.kg, Source.kw, Source.qq] where src.rawValue != s.src {
            let hits = await src.search("\(s.name) \(s.artist)", limit: 6)
            if let hit = hits.first(where: { $0.name.contains(s.name) || s.name.contains($0.name) }) {
                Trace.add("换源播放：\(s.name) → \(src.name)")
                await player.play(hit, in: [hit], at: 0)
                return
            }
        }
        player.status = "换源也没找到，换一首吧"
    }

    private func nextTime(after line: LyricLine) -> Double {
        guard let i = player.lyrics.firstIndex(of: line), i + 1 < player.lyrics.count else { return line.time + 4 }
        return player.lyrics[i + 1].time
    }

    private var playFailed: Bool {
        player.status.contains("失败") || player.status.contains("取不到") || player.status.contains("停一下")
    }

    private var metaBlock: some View {
        VStack(spacing: 6) {
            Text(song?.name ?? "").font(SST.hero).foregroundStyle(.white).lineLimit(1)
            Text(player.status.isEmpty ? (song?.artist ?? "") : player.status)
                .font(SST.font(15)).foregroundStyle(SST.accent2)
            if !player.quality.isEmpty {
                Text(player.quality)
                    .font(SST.font(10, .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.14)))
            }
            if playFailed {
                Button {
                    Task { await playFallback() }
                } label: {
                    HStack(spacing: 6) {
                        if fallbackBusy { ProgressView().tint(.white).scaleEffect(0.8) }
                        else { Image(systemName: "arrow.triangle.2.circlepath") }
                        Text(fallbackBusy ? "正在换源…" : "换源播放").font(SST.font(12, .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Capsule().fill(SST.accent.opacity(0.85)))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 24)
    }

    private var progressBlock: some View {
        VStack(spacing: 6) {
            Slider(value: Binding(get: { dragTime ?? player.currentTime },
                                  set: { dragTime = $0 }),
                   in: 0...max(player.duration, 1),
                   onEditingChanged: { editing in
                       if !editing, let t = dragTime {
                           player.seek(t)
                           dragTime = nil
                       } else if editing, dragTime == nil {
                           dragTime = player.currentTime
                       }
                   })
                .tint(.white.opacity(0.9))
            HStack {
                Text(timeText(player.currentTime))
                Spacer()
                Text(timeText(player.duration))
            }
            .font(SST.mini).foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 24)
    }

    private var controls: some View {
        HStack {
            Button { player.mode = Player.PlayMode(rawValue: (player.mode.rawValue + 1) % 3) ?? .repeatAll } label: {
                Image(systemName: player.mode.symbol).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
            Button { player.prev() } label: {
                Image(systemName: "backward.fill").font(.system(size: 22)).foregroundStyle(.white)
            }
            Spacer()
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 68, height: 68)
                    .background(Circle().fill(.white.opacity(0.16)))
            }
            Spacer()
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 22)).foregroundStyle(.white)
            }
            Spacer()
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet").foregroundStyle(.white.opacity(0.7))
            }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 28)
        .padding(.top, 14)
    }

    /// 系统音量条 + AirPlay 输出按钮（用系统 MPVolumeView，直接调用硬件音量）
    private var volumeRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
            SystemVolumeView()
                .frame(height: 22)
            SystemVolumeView(onlyRoute: true)
                .frame(width: 28, height: 24)
        }
        .padding(.horizontal, 28)
        .padding(.top, 4)
    }

    private var auxRow: some View {
        HStack(spacing: 0) {
            Button {
                if let s = song { library.toggleFavorite(s) }
            } label: {
                Image(systemName: (song.map { library.isFavorite($0) } ?? false) ? "heart.fill" : "heart")
                    .foregroundStyle((song.map { library.isFavorite($0) } ?? false) ? SST.accent : .white.opacity(0.62))
                    .frame(width: 44, height: 40)
            }
            Spacer()
            Button {
                Task {
                    guard let s = song, let r = try? await Sources.resolve(s) else { return }
                    let name = "\(s.name) - \(s.artist).mp3".replacingOccurrences(of: "/", with: "_")
                    let path = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent(name).path
                    try? await Net.download(r.url, to: path)
                    library.addDownload(.init(name: s.name, artist: s.artist, path: path, duration: s.duration))
                }
            } label: {
                Image(systemName: "arrow.down.to.line").foregroundStyle(.white.opacity(0.62)).frame(width: 44, height: 40)
            }
            Spacer()
            Button { withAnimation { showLyrics.toggle() } } label: {
                Image(systemName: showLyrics ? "text.alignleft" : "quote.bubble")
                    .foregroundStyle(.white.opacity(0.62)).frame(width: 44, height: 40)
            }
            Spacer()
        }
        .padding(.horizontal, 56)
        .padding(.top, 10)
    }

    private func timeText(_ t: Double) -> String {
        guard t.isFinite, t > 0 else { return "0:00" }
        return String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
    }
}

// MARK: - 队列
struct QueueView: View {
    @ObservedObject private var player = Player.shared
    @State private var editMode: EditMode = .inactive

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { i, s in
                    HStack {
                        SongRow(song: s)
                        if i == player.index {
                            Image(systemName: "waveform").foregroundStyle(SST.accent).padding(.trailing, 20)
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(SST.bg)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !editMode.isEditing else { return }
                        Task { await player.play(s, in: player.queue, at: i) }
                    }
                }
                .onMove { player.move(from: $0, to: $1) }
                .onDelete { player.remove(at: $0) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppBackdrop())
            .environment(\.editMode, $editMode)
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editMode.isEditing ? "完成" : "编辑") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("清空", role: .destructive) { player.clearQueue() }
                }
            }
        }
    }
}

/// MPVolumeView：音量滑块 + 路由按钮
struct SystemVolumeView: UIViewRepresentable {
    var onlyRoute: Bool = false

    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 120, height: 22))
        v.showsVolumeSlider = !onlyRoute
        v.showsRouteButton = onlyRoute
        v.tintColor = UIColor.white.withAlphaComponent(0.75)
        for sub in v.subviews {
            if let sl = sub as? UISlider {
                sl.minimumTrackTintColor = UIColor.white.withAlphaComponent(0.92)
                sl.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.22)
                sl.thumbTintColor = UIColor.white
            }
        }
        return v
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
