import SwiftUI
import UIKit

/// 全屏播放页：封面 + 进度 + 传输控制 + 播放队列
struct PlayerView: View {
    @ObservedObject private var engine = MusicEngine.shared
    @ObservedObject private var library = Library.shared
    @Environment(\.dismiss) private var dismiss

    @State private var dragging = false
    @State private var dragValue: Double = 0
    @State private var showQueue = false
    /// 点封面在「封面 / 歌词」之间切换
    @State private var showLyrics = false

    private var song: Song? { engine.current }

    /// 强调色：开了封面取色就跟着专辑转，否则用品牌红
    private var accent: Color {
        library.prefs.dynamicAccent ? Color.accent(engine.accentHex) : Theme.tint
    }

    var body: some View {
        ZStack {
            backdrop
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if showLyrics, !engine.lyricLines.isEmpty {
                    lyricsPanel
                } else {
                    cover
                }
                Spacer(minLength: 0)
                titles
                progress
                controls
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 18)
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet().presentationDetents([.medium, .large])
        }
        .onChange(of: song?.id) { _, _ in
            // 换歌时回到封面，避免看着上一首的歌词
            showLyrics = false
        }
    }

    // MARK: - 背景

    private var backdrop: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            if let art = engine.artwork {
                Image(uiImage: art)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 60, opaque: true)
                    .opacity(0.42)
                    .ignoresSafeArea()
            }
            LinearGradient(
                colors: [.black.opacity(0.06), .black.opacity(0.34)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .animation(.easeOut(duration: 0.25), value: engine.artwork)
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            // 中间这枚胶囊兼任「歌词开关」：有词才可点
            Button {
                guard !engine.lyricLines.isEmpty else { return }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                    showLyrics.toggle()
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                HStack(spacing: 4) {
                    if showLyrics {
                        Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
                    }
                    Text(showLyrics ? "收起歌词" : (song?.sourceLabel ?? "正在播放"))
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(showLyrics ? accent : Theme.label2)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Theme.fill))
            }
            .buttonStyle(.plain)
            .disabled(engine.lyricLines.isEmpty)

            Spacer()

            Button { showQueue = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Theme.label)
        .padding(.top, 6)
    }

    // MARK: - 封面

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.fill)
                .aspectRatio(1, contentMode: .fit)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 54, weight: .light))
                        .foregroundStyle(Theme.label3)
                )
            if let art = engine.artwork {
                Image(uiImage: art)
                    .resizable()
                    .scaledToFill()
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: 320, maxHeight: 320)
        .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
        .scaleEffect(engine.isPlaying ? 1 : 0.94)
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: engine.isPlaying)
        .padding(.vertical, 10)
        // 点一下翻到歌词。没有歌词就保持原样，不做无反馈的假交互
        .onTapGesture {
            guard library.prefs.lyricsOnTap, !engine.lyricLines.isEmpty else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                showLyrics = true
            }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
    }

    // MARK: - 歌词

    private var lyricsPanel: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 15) {
                    ForEach(Array(engine.lyricLines.enumerated()), id: \.element.id) { i, line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.system(size: i == engine.lineIndex ? 19 : 15,
                                          weight: i == engine.lineIndex ? .bold : .regular))
                            .foregroundStyle(i == engine.lineIndex ? accent : Theme.label2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .id(line.id)
                            .onTapGesture { engine.seek(to: line.time) }
                    }
                }
                .padding(.vertical, 60)
            }
            .frame(maxWidth: 330, maxHeight: 330)
            .mask(
                LinearGradient(
                    colors: [.clear, .black, .black, .clear],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .onAppear {
                // 进来先落在当前行附近，别从第一句滚起
                if engine.lineIndex >= 0, engine.lyricLines.indices.contains(engine.lineIndex) {
                    proxy.scrollTo(engine.lyricLines[engine.lineIndex].id, anchor: .center)
                }
            }
            .onChange(of: engine.lineIndex) { _, idx in
                guard idx >= 0, engine.lyricLines.indices.contains(idx) else { return }
                withAnimation(.easeOut(duration: 0.35)) {
                    proxy.scrollTo(engine.lyricLines[idx].id, anchor: .center)
                }
            }
        }
        .padding(.vertical, 10)
    }

    // MARK: - 标题

    private var titles: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text(song?.name ?? "未播放")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(song?.artist ?? "")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            // 律动条：App 内用 TimelineView 跑，30fps 丝滑；灵动岛里只能是 1 秒一帧
            LiveBars(tint: accent, playing: engine.isPlaying && engine.isLoading == false)
                .opacity(song == nil ? 0 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    // MARK: - 进度

    private var progress: some View {
        VStack(spacing: 2) {
            Slider(
                value: Binding(
                    get: { dragging ? dragValue : engine.progress },
                    set: { dragValue = $0 }
                ),
                in: 0...1,
                onEditingChanged: { editing in
                    if editing {
                        dragging = true
                        dragValue = engine.progress
                    } else {
                        dragging = false
                        engine.seek(to: dragValue * max(engine.duration, 0.001))
                    }
                }
            )
            .tint(accent)

            HStack {
                Text(Self.mmss(dragging ? dragValue * engine.duration : engine.time))
                Spacer()
                Text(Self.mmss(engine.duration))
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(Theme.label2)
        }
        .padding(.top, 8)
    }

    // MARK: - 控制

    private var controls: some View {
        HStack(spacing: 0) {
            Button {
                engine.mode = engine.mode.next
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: engine.mode.icon)
                    .font(.system(size: 17))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(engine.mode == .sequential ? Theme.label2 : accent)

            Spacer(minLength: 0)

            Button { engine.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 24))
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                engine.toggle()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } label: {
                ZStack {
                    Circle().fill(Theme.label)
                    if engine.isLoading {
                        ProgressView().tint(Theme.bg)
                    } else {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(Theme.bg)
                            .offset(x: engine.isPlaying ? 0 : 2)
                    }
                }
                .frame(width: 66, height: 66)
            }
            .buttonStyle(.plain)
            .disabled(song == nil)

            Spacer(minLength: 0)

            Button { engine.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 24))
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                guard let s = song else { return }
                Library.shared.toggleFavorite(s)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: library.isFavorite(song ?? Song(name: "", source: "")) ? "heart.fill" : "heart")
                    .font(.system(size: 17))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(song.map { library.isFavorite($0) } == true ? accent : Theme.label2)
            .disabled(song == nil)
        }
        .foregroundStyle(Theme.label)
        .padding(.top, 12)
    }

    static func mmss(_ t: Double) -> String {
        guard t.isFinite, t > 0 else { return "0:00" }
        let s = Int(t.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - 播放队列

struct QueueSheet: View {
    @ObservedObject private var engine = MusicEngine.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(engine.queue.enumerated()), id: \.element.id) { i, s in
                    Button {
                        engine.jump(to: i)
                    } label: {
                        HStack(spacing: 10) {
                            if i == engine.index {
                                Image(systemName: engine.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.tint)
                                    .frame(width: 16)
                            } else {
                                Text("\(i + 1)")
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(Theme.label3)
                                    .frame(width: 16)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                Text(s.artist).font(.system(size: 11)).foregroundStyle(Theme.label2).lineLimit(1)
                            }
                            Spacer()
                            Text(PlayerView.mmss(s.duration))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.label3)
                        }
                        .foregroundStyle(Theme.label)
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

// MARK: - 律动条

/// 一条「跟节奏在跳」的假频谱。
///
/// 再说一次：拿不到真实音频电平（音频走 AVPlayer，不在我们手里），
/// 这里是用播放时间算的双正弦包络 —— 每根条子速度/相位不同，看着像在跟拍，
/// 暂停时压成一条平线。App 内 TimelineView 给到 24~30fps，看着是连续的。
struct LiveBars: View {
    var tint: Color
    var playing: Bool
    var height: CGFloat = 16
    var count: Int = 4

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.2) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule()
                        .fill(tint)
                        .frame(width: 3, height: max(3, height * level(t, i)))
                }
            }
            .frame(height: height, alignment: .center)
        }
    }

    private func level(_ t: Double, _ i: Int) -> Double {
        guard playing else { return 0.14 }
        let speed = 2.6 + Double(i) * 1.45
        let phase = Double(i) * 2.1
        let a = sin(t * speed + phase)
        let b = sin(t * speed * 0.47 + phase * 1.7)
        return 0.28 + 0.72 * abs(a * 0.62 + b * 0.38)
    }
}
