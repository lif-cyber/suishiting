import SwiftUI

// MARK: - 播放页
//
// 照网页版重做：这一页**没有大封面**，是「歌词优先」。
// 背景是封面糊掉的一片色 + 当前强调色的渐变；中间是滚动的歌词（当前行蓝色高亮），
// 左下角歌名/歌手，右侧圆形收藏与加入歌单，一行小图标（歌词/倍速/随机/队列），
// 进度条装在白色胶囊里，底下是三个圆形控制键（中间那个带光晕）。

struct PlayerView: View {
    /// 由 RootView 呈现，关闭要回传，不能再用 dismiss()
    var onClose: (() -> Void)? = nil
    /// iOS 18 走系统 zoom 转场时，关闭手势由系统接管；
    /// 这时再挂一层自己的 DragGesture 会和系统抢手势，两边都不跟手。
    var allowsDrag: Bool = true
    @ObservedObject private var engine = MusicEngine.shared
    @ObservedObject private var library = Library.shared
    @ObservedObject private var volumes = VolumeWatcher.shared
    @Environment(\.dismiss) private var dismiss

    @State private var dragY: CGFloat = 0
    @State private var showingQueue = false
    @State private var showingAdd = false
    @State private var showingLyrics = true

    private var song: Song? { engine.current }
    private var accent: Color {
        library.prefs.dynamicAccent ? Color.accent(engine.accentHex) : Theme.tint
    }

    /// 歌词高亮色：设置里选了固定色就用它，选「跟随封面」就用封面主色
    private var lyricTint: Color {
        let raw = library.prefs.lyricColor
        if raw.isEmpty || raw == "auto" { return accent }
        return Color(hexString: raw) ?? accent
    }

    var body: some View {
        ZStack {
            backdrop
                .opacity(1 - dragProgress * 0.35)

            VStack(spacing: 0) {
                topPill

                if song == nil {
                    empty
                } else {
                    main
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 10)
            // 下拉时整页缩小并收圆角，视觉上「缩回播放条」
            .scaleEffect(1 - dragProgress * 0.12, anchor: .bottom)
            .offset(y: max(0, dragY))
            .clipShape(RoundedRectangle(cornerRadius: 40 * dragProgress, style: .continuous))
        }
        .modifier(DragToClose(enabled: allowsDrag, dragY: $dragY, onClose: { close() }))
        .sheet(isPresented: $showingQueue) { QueueSheet().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showingAdd) { AddToPlaylistSheet(song: song).presentationDetents([.medium]) }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    /// 0…1，下拉 320pt 到满
    private var dragProgress: CGFloat {
        min(max(dragY / 320, 0), 1)
    }

    // MARK: 背景

    private var backdrop: some View {
        ZStack {
            Theme.bg

            if let art = engine.artworkBlur, library.prefs.dynamicBackground {
                // 关键：用 Color.clear 当「尺寸模板」再接 overlay。
                // 直接放 scaledToFill 的 Image 会把 ZStack 撑到图片的填充尺寸
                // （横图比屏幕宽），整页内容就被挤出屏幕外——就是标题跑到左边那种。
                Color.clear
                    .overlay(
                        Image(uiImage: art)
                            .resizable()
                            .interpolation(.medium)
                            .scaledToFill()
                    )
                    .overlay(Color.dyn(light: 0xFFFFFF, dark: 0x000000).opacity(0.55))
                    .clipped()
                    .ignoresSafeArea()
            } else {
                LinearGradient(
                    colors: [accent.opacity(0.30), accent.opacity(0.08), Theme.bg],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()
            }
        }
        .animation(.easeOut(duration: 0.35), value: engine.accentHex)
    }

    // MARK: 顶部

    private var topPill: some View {
        Button { close() } label: {
            Color.clear
                .frame(width: 60, height: 28)
                .glassSurface(Capsule(style: .continuous))
                .overlay(
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.label2)
                )
        }
        .buttonStyle(SpringPressStyle(pressed: 0.92))
        .padding(.top, 8)
    }

    // MARK: 主区

    private var main: some View {
        VStack(spacing: 0) {
            // 歌词 / 封面
            Group {
                if showingLyrics {
                    lyricScroll
                } else {
                    Spacer(minLength: 0)
                    Cover(url: song?.cover ?? "", size: 280, radius: 18)
                        .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity)

            if let err = engine.errorText {
                // 取址失败以前是完全静默的，用户只听到「这首怎么没声」
                VStack(spacing: 6) {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tint)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    HStack(spacing: 14) {
                        Button("重试") { engine.retryCurrent() }
                        Button("下一首") { engine.next() }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.tint)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.tint.opacity(0.12))
                )
                .padding(.bottom, 4)
                .transition(.opacity)
            }

            titleBlock
            iconRow
            progressPill
            qualityLine
            controls
                .padding(.top, 12)

            volumeRow
                .padding(.top, 2)
        }
    }

    /// 音量 + AirPlay。两个都是系统控件：
    /// 音量必须走 MPVolumeView 才能和音量键同步（自己画滑块改不了系统音量），
    /// AirPlay 必须走 AVRoutePickerView 才能拉起系统输出面板。
    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: volumes.icon)
                .font(.system(size: 10))
                .foregroundStyle(Theme.label3)
                .frame(width: 14)

            SystemVolumeSlider(tint: UIColor(Theme.label))
                .frame(height: 28)

            AirPlayRouteButton(tint: UIColor(Theme.label))
                .frame(width: 24, height: 24)
        }
        .padding(.horizontal, 2)
    }

    private var lyricScroll: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    Color.clear.frame(height: 60)

                    if engine.lyricLines.isEmpty {
                        Text(engine.isLoading ? "正在取歌词…" : "这首歌没有歌词")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.label3)
                            .padding(.top, 60)
                    } else {
                        ForEach(Array(engine.lyricLines.enumerated()), id: \.element.id) { pair in
                            let line = pair.element
                            let on = pair.offset == engine.lineIndex

                            Group {
                                if on {
                                    // 当前行逐字染色；别再叠 foregroundStyle，会盖掉逐字颜色
                                    Text(karaoke(line, index: pair.offset, now: engine.time))
                                        .font(.system(size: 23, weight: .bold))
                                } else {
                                    Text(line.text.isEmpty ? "♪" : line.text)
                                        .font(.system(size: 16))
                                        .foregroundStyle(Theme.label2)
                                }
                            }
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .id(line.id)
                            .onTapGesture { engine.seek(to: line.time) }
                        }
                    }

                    Color.clear.frame(height: 80)
                }
                .padding(.horizontal, 6)
            }
            .onChange(of: engine.lineIndex) { _, idx in
                guard idx >= 0, engine.lyricLines.indices.contains(idx) else { return }
                withAnimation(.easeInOut(duration: 0.28)) {
                    proxy.scrollTo(engine.lyricLines[idx].id, anchor: .center)
                }
            }
        }
        .mask(
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.12),
                .init(color: .black, location: 0.88),
                .init(color: .clear, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        )
    }

    private var titleBlock: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(song?.name ?? "")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.8)
                Text(artistLine)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(1)
            }
            // 必须显式占满剩余宽度，否则超长歌名会按理想宽度排版，
            // 把右边的收藏/加歌单挤出屏幕
            .frame(maxWidth: .infinity, alignment: .leading)

            circleButton("heart.fill", on: song.map { library.isFavorite($0) } == true) {
                if let s = song { _ = library.toggleFavorite(s) }
            }
            circleButton("plus", on: false) { showingAdd = true }
        }
        .padding(.top, 6)
    }

    private var iconRow: some View {
        HStack {
            Button { withAnimation(.easeInOut(duration: 0.25)) { showingLyrics.toggle() } } label: {
                Image(systemName: showingLyrics ? "text.alignleft" : "textformat.size")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.label2)
            }
            .buttonStyle(.plain)

            Spacer()

            Button { cycleRate() } label: {
                Text(rateLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(engine.rate == 1.0 ? Theme.label2 : Theme.blue)
            }
            .buttonStyle(.plain)

            Spacer()

            Button { engine.mode = engine.mode == .shuffle ? .loop : .shuffle } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(engine.mode == .shuffle ? Theme.blue : Theme.label2)
            }
            .buttonStyle(.plain)

            Spacer()

            Button { showingQueue = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.label2)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 26)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var progressPill: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Text(Self.mmss(dragging ? dragValue : engine.time))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.label2)
                    .frame(width: 40, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { dragging ? dragValue : engine.time },
                        set: { dragValue = $0; dragging = true }
                    ),
                    in: 0...max(engine.duration, 1),
                    onEditingChanged: { editing in
                        if !editing {
                            engine.seek(to: dragValue)
                            dragging = false
                        }
                    }
                )
                .tint(Theme.blue)

                Text(Self.mmss(engine.duration))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.label2)
                    .frame(width: 40, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassSurface(Capsule(style: .continuous))
        }
    }

    @State private var dragging = false
    @State private var dragValue: Double = 0

    /// 逐字染色：已唱的字用强调色，没唱的字保持灰。
    /// 没有真逐字时间轴（QQ/网易的 yrc 现在都取不到），按行时长 × 字数铺开，
    /// 观感上是一颗一颗点亮，而不是整行一次性变色。
    /// 有 TTML 逐字数据就按字自己的时间点亮；没有才退化成「行内均分」
    private func karaoke(_ line: LyricLine, index: Int, now: Double) -> AttributedString {
        if let chars = line.chars, !chars.isEmpty {
            var out = AttributedString()
            for c in chars {
                var piece = AttributedString(c.text)
                piece.foregroundColor = now >= c.start ? lyricTint : Theme.label2.opacity(0.7)
                out.append(piece)
            }
            return out
        }

        let text = line.text.isEmpty ? "♪" : line.text
        let progress = engine.progressInLine(index)
        let all = Array(text)
        guard !all.isEmpty else { return AttributedString(text) }
        let filled = Int((Double(all.count) * progress).rounded(.down))

        var out = AttributedString()
        for (i, c) in all.enumerated() {
            var piece = AttributedString(String(c))
            piece.foregroundColor = i < filled ? lyricTint : Theme.label2.opacity(0.7)
            out.append(piece)
        }
        return out
    }

    private var artistLine: String {
        guard let s = song else { return "" }
        return s.artist.isEmpty ? s.sourceLabel : s.artist
    }

    private var qualityLine: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform")
                .font(.system(size: 9))
            // 如实显示这一首实际拿到的容器，不再假装「优先音质」生效
            Text(engine.currentFormat.isEmpty ? song?.sourceLabel ?? "" : engine.currentFormat)
                .font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(Theme.label3)
        .padding(.top, 6)
    }

    private var controls: some View {
        HStack(spacing: 34) {
            controlButton("backward.fill", size: 50) { engine.previous() }
            controlButton(engine.isPlaying ? "pause.fill" : "play.fill", size: 66, primary: true) {
                engine.toggle()
            }
            controlButton("forward.fill", size: 50) { engine.next() }
        }
        .padding(.bottom, 14)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.system(size: 34))
                .foregroundStyle(Theme.label3)
            Text("还没有正在播放的歌")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.label2)
            Text("回主页搜一首，或者点开一个榜单")
                .font(.system(size: 12))
                .foregroundStyle(Theme.label3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 零件

    private func circleButton(_ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Color.clear
                .frame(width: 34, height: 34)
                .glassSurface(Circle())
                .overlay(
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(on ? Theme.tint : Theme.label)
                )
        }
        .buttonStyle(SpringPressStyle(pressed: 0.88))
    }

    private func controlButton(_ icon: String, size: CGFloat, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Color.clear
                .frame(width: size, height: size)
                .glassSurface(Circle())
                // 主按钮盖一层强调色，副按钮保持玻璃原色——三个按钮就统一到一套材质上了
                .overlay(
                    Circle().fill(primary ? accent.opacity(0.88) : Color.clear)
                )
                .overlay(
                    Image(systemName: icon)
                        .font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundStyle(primary ? Color.white : Theme.label)
                )
                .shadow(color: primary ? accent.opacity(0.35) : .clear, radius: 16, y: 4)
        }
        .buttonStyle(SpringPressStyle(pressed: 0.9))
    }

    private var rateLabel: String {
        let r = engine.rate
        if abs(r - 1.0) < 0.01 { return "1×" }
        return String(format: "%.2g×", r)
    }

    private func cycleRate() {
        let seq: [Double] = [1.0, 1.25, 1.5, 2.0, 0.75]
        let i = seq.firstIndex { abs($0 - engine.rate) < 0.01 } ?? 0
        engine.rate = seq[(i + 1) % seq.count]
    }

    static func mmss(_ t: Double) -> String {
        guard t.isFinite, t > 0 else { return "0:00" }
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - 加入歌单

struct AddToPlaylistSheet: View {
    var song: Song?
    @ObservedObject private var library = Library.shared
    @ObservedObject private var volumes = VolumeWatcher.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    var body: some View {
        NavigationStack {
            List {
                Section("已有歌单") {
                    if library.playlists.isEmpty {
                        Text("还没有歌单").foregroundStyle(Theme.label3)
                    }
                    ForEach(library.playlists) { p in
                        Button {
                            if let s = song { library.add(s, toPlaylist: p.id) }
                            dismiss()
                        } label: {
                            HStack {
                                Text(p.name).foregroundStyle(Theme.label)
                                Spacer()
                                Text("\(p.songs.count) 首")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.label3)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section("新建") {
                    HStack {
                        TextField("歌单名", text: $draft)
                        Button("创建") {
                            let n = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !n.isEmpty else { return }
                            let p = library.createPlaylist(named: n)
                            if let s = song { library.add(s, toPlaylist: p.id) }
                            draft = ""
                            dismiss()
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .navigationTitle("加入歌单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 播放队列

struct QueueSheet: View {
    @ObservedObject private var engine = MusicEngine.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(engine.queue.enumerated()), id: \.element.id) { pair in
                    Button {
                        engine.jump(to: pair.offset)
                    } label: {
                        HStack(spacing: 10) {
                            if pair.offset == engine.index {
                                Image(systemName: engine.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.tint)
                                    .frame(width: 16)
                            } else {
                                Text("\(pair.offset + 1)")
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(Theme.label3)
                                    .frame(width: 16)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pair.element.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                Text(pair.element.artist).font(.system(size: 11)).foregroundStyle(Theme.label2).lineLimit(1)
                            }
                            Spacer()
                            Text(PlayerView.mmss(pair.element.duration))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.label3)
                        }
                        .foregroundStyle(Theme.label)
                        // 不加这个的话命中区只有文字本身，点右侧空白没反应
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { engine.remove(at: $0) }
            }
            .listStyle(.plain)
            .navigationTitle("播放队列 (\(engine.queue.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("清空") { engine.clearQueue() }
                        .disabled(engine.queue.isEmpty)
                }
            }
        }
    }
}

// MARK: - 辅助

extension Song {
    var sourceLabel: String {
        switch source {
        case SourceID.kuwo: return "酷我"
        case SourceID.netease: return "网易云"
        case SourceID.qq: return "QQ音乐"
        case SourceID.kugou: return "酷狗"
        case SourceID.migu: return "咪咕"
        case SourceID.apple: return "iTunes"
        case SourceID.script: return "脚本源"
        default: return source.isEmpty ? "本地" : source
        }
    }
}

extension PlayMode {
    /// 顺序 → 列表循环 → 单曲 → 随机 → 顺序
    var next: PlayMode {
        switch self {
        case .sequential: return .loop
        case .loop: return .single
        case .single: return .shuffle
        case .shuffle: return .sequential
        }
    }
}
