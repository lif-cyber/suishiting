import SwiftUI
import UIKit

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
    @ObservedObject private var offline = AudioCache.shared
    @ObservedObject private var customSources = CustomSources.shared
    @Environment(\.dismiss) private var dismiss

    @State private var dragY: CGFloat = 0
    @State private var showingQueue = false
    @State private var showingAdd = false
    @State private var showingLyrics = true
    @State private var swipeX: CGFloat = 0
    @State private var confirmCellular = false
    /// 用户手动上下翻歌词时暂停自动跟随，底部出现「回到当前」
    @State private var lyricUserBrowsing = false

    private var song: Song? { engine.current }
    private var accent: Color {
        library.prefs.dynamicAccent ? Color.accent(engine.accentHex) : Theme.tint
    }

    /// 歌词大小系数。设置 › 外观 › 歌词大小 里调，当前行以 23pt 为基准
    private var lyricScale: CGFloat { CGFloat(library.prefs.lyricScale) }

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
        .sheet(isPresented: $showingAdd) { AddToPlaylistSheet(song: song).presentationDetents([.medium]) }
        .confirmationDialog("当前不是 Wi‑Fi", isPresented: $confirmCellular, titleVisibility: .visible) {
            Button("仍要下载（约 4~10MB）") {
                if let s = song { offline.download(s) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("用蜂窝网络或热点下载这首离线歌曲会消耗流量")
        }
        .onAppear { Haptics.prepare() }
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
            ZStack {
                Color.clear
                    .frame(width: 60, height: 28)
                    .glassSurface(Capsule(style: .continuous))
                    .overlay(
                        Image(systemName: "chevron.down")
                            .font(.system(size: Theme.size(13), weight: .semibold))
                            .foregroundStyle(Theme.label2)
                    )
            }
            // 视觉不变，热区撑到 44pt，单手更容易按到
            .frame(width: 64, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(SpringPressStyle(pressed: 0.92))
        .accessibilityLabel("收起播放页")
        .padding(.top, 4)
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
                        .offset(x: swipeX)
                        .scaleEffect(1 - min(abs(swipeX) / 2600, 0.05))
                        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        // 点封面回到歌词：和下面图标行的「A」是同一个开关，不用再低头找小图标
                        .onTapGesture {
                            Haptics.tap()
                            withAnimation(.easeInOut(duration: 0.25)) { showingLyrics = true }
                        }
                        .accessibilityLabel("显示歌词")
                        .simultaneousGesture(trackSwipe)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxHeight: .infinity)

            if let err = engine.errorText {
                // 取址失败以前是完全静默的，用户只听到「这首怎么没声」
                VStack(spacing: 6) {
                    Text(err)
                        .font(.system(size: Theme.size(12)))
                        .foregroundStyle(Theme.tint)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)

                    HStack(spacing: 14) {
                        Button("重试") { engine.retryCurrent() }
                        Button("下一首") { engine.next() }
                    }
                    .font(.system(size: Theme.size(12), weight: .semibold))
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
            upNextLine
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
                .font(.system(size: Theme.size(10)))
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
            ZStack(alignment: .bottom) {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16 * lyricScale) {
                        Color.clear.frame(height: 60)

                        if engine.lyricLines.isEmpty {
                            Text(engine.isLoading ? "正在取歌词…" : "这首歌没有歌词")
                                .font(.system(size: Theme.size(15)))
                                .foregroundStyle(Theme.label3)
                                .padding(.top, 60)
                        } else {
                            ForEach(Array(engine.lyricLines.enumerated()), id: \.element.id) { pair in
                                let line = pair.element
                                let on = pair.offset == engine.lineIndex

                                Group {
                                    if on {
                                        // 当前行走真逐字。时间轴交给 TimelineView 逐帧推，
                                        // 而不是等 0.1s 的状态刷新：字只有 0.3s，
                                        // 靠状态推必然是一格一格跳。
                                        // 暂停时把时间轴停掉：暂停状态下 30fps 重绘纯属白烧电，
                                        // 拖进度条/切行时 body 仍会因 lineIndex 变化重算一次。
                                        VStack(spacing: 4) {
                                            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !engine.isPlaying || showingQueue)) { _ in
                                                karaokeLine(line, now: engine.lyricNowLive)
                                                    // 当前行淡淡辉光：唱的时候亮一点，暂停时收一半，别像霓虹灯
                                                    .shadow(color: lyricTint.opacity(engine.isPlaying ? 0.30 : 0.12), radius: 9)
                                            }
                                            if let tr = line.translation, !tr.isEmpty {
                                                Text(tr)
                                                    .font(.system(size: Theme.size(13) * lyricScale))
                                                    .foregroundStyle(Theme.label2)
                                            }
                                        }
                                    } else {
                                        VStack(spacing: 3) {
                                            Text(line.text.isEmpty ? "♪" : line.text)
                                                .font(.system(size: Theme.size(16) * lyricScale))
                                                .foregroundStyle(Theme.label2)
                                            if let tr = line.translation, !tr.isEmpty {
                                                Text(tr)
                                                    .font(.system(size: Theme.size(12) * lyricScale))
                                                    .foregroundStyle(Theme.label3)
                                            }
                                        }
                                    }
                                }
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .id(line.id)
                                .onTapGesture {
                                    Haptics.selection()
                                    lyricUserBrowsing = false
                                    engine.seek(to: line.time)
                                }
                                .contextMenu {
                                    Button {
                                        let tr = line.translation ?? ""
                                        UIPasteboard.general.string = tr.isEmpty ? line.text : line.text + "\n" + tr
                                        Haptics.success()
                                    } label: {
                                        Label("复制这句歌词", systemImage: "doc.on.doc")
                                    }
                                }
                            }
                        }

                        Color.clear.frame(height: 80)
                    }
                    .padding(.horizontal, 6)
                }
                .animation(.easeOut(duration: 0.18), value: lyricScale)
                // 用户主动上下翻歌词：暂停自动跟随，避免手指还没松开就被下一句拽回去
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { v in
                            let dy = abs(v.translation.height)
                            let dx = abs(v.translation.width)
                            guard dy > 6, dy > dx * 1.1 else { return }
                            if !lyricUserBrowsing {
                                lyricUserBrowsing = true
                                Haptics.selection()
                            }
                        }
                )
                .onChange(of: engine.lineIndex) { _, idx in
                    guard !lyricUserBrowsing else { return }
                    guard idx >= 0, engine.lyricLines.indices.contains(idx) else { return }
                    withAnimation(.easeInOut(duration: 0.28)) {
                        proxy.scrollTo(engine.lyricLines[idx].id, anchor: .center)
                    }
                }
                .onChange(of: engine.current?.id) { _, _ in
                    lyricUserBrowsing = false
                }
                .onChange(of: engine.index) { _, _ in
                    lyricUserBrowsing = false
                }
                .mask(
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.88),
                        .init(color: .clear, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                )

                if lyricUserBrowsing, !engine.lyricLines.isEmpty {
                    Button {
                        Haptics.tap()
                        lyricUserBrowsing = false
                        if engine.lineIndex >= 0, engine.lyricLines.indices.contains(engine.lineIndex) {
                            withAnimation(.easeInOut(duration: 0.28)) {
                                proxy.scrollTo(engine.lyricLines[engine.lineIndex].id, anchor: .center)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.down.to.line.compact")
                                .font(.system(size: Theme.size(11), weight: .semibold))
                            Text("回到当前")
                                .font(.system(size: Theme.size(13), weight: .semibold))
                        }
                        .foregroundStyle(Theme.label)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassSurface(Capsule(style: .continuous))
                    }
                    .buttonStyle(SpringPressStyle(pressed: 0.92))
                    .padding(.bottom, 8)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                    .accessibilityLabel("回到当前歌词")
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.82), value: lyricUserBrowsing)
        }
    }

    private var titleBlock: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(song?.name ?? "")
                    .font(.system(size: Theme.size(22), weight: .bold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.8)
                Text(artistLine)
                    .font(.system(size: Theme.size(13)))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(1)
            }
            // 必须显式占满剩余宽度，否则超长歌名会按理想宽度排版，
            // 把右边的收藏/加歌单挤出屏幕
            .frame(maxWidth: .infinity, alignment: .leading)

            circleButton("heart.fill", on: song.map { library.isFavorite($0) } == true) {
                if let s = song {
                    _ = library.toggleFavorite(s)
                    Haptics.success()
                }
            }
            circleButton("plus", on: false) { showingAdd = true }
        }
        .padding(.top, 6)
        .offset(x: swipeX * 0.4)
        .simultaneousGesture(trackSwipe)
    }

    /// 左右滑切歌。只在横向位移明显大于纵向时接管，避免和上滑关闭、歌词滚动打架。
    private var trackSwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { v in
                let w = v.translation.width
                guard abs(w) > abs(v.translation.height) * 1.4 else { return }
                swipeX = w
            }
            .onEnded { v in
                let w = v.translation.width
                let horizontal = abs(w) > abs(v.translation.height) * 1.4
                if horizontal, w <= -70 {
                    Haptics.tap()
                    engine.next()
                } else if horizontal, w >= 70 {
                    Haptics.tap()
                    engine.previous()
                }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    swipeX = 0
                }
            }
    }

    private var iconRow: some View {
        HStack {
            Button { Haptics.tap(); withAnimation(.easeInOut(duration: 0.25)) { showingLyrics.toggle() } } label: {
                Image(systemName: showingLyrics ? "text.alignleft" : "textformat.size")
                    .font(.system(size: Theme.size(15), weight: .medium))
                    .foregroundStyle(Theme.label2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showingLyrics ? "关闭歌词" : "显示歌词")

            Spacer()

            Button { cycleRate(); Haptics.selection() } label: {
                Text(rateLabel)
                    .font(.system(size: Theme.size(14), weight: .semibold))
                    .foregroundStyle(engine.rate == 1.0 ? Theme.label2 : accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放速度 \(String(format: "%.2g", engine.rate)) 倍")

            Spacer()

            Button { Haptics.selection(); engine.mode = engine.mode == .shuffle ? .loop : .shuffle } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: Theme.size(15), weight: .medium))
                    .foregroundStyle(engine.mode == .shuffle ? accent : Theme.label2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(engine.mode == .shuffle ? "随机播放，点击关闭" : "顺序播放，点击开启随机")

            Spacer()

            Menu {
                Button("15 分钟后停") { engine.setSleep(after: 15) }
                Button("30 分钟后停") { engine.setSleep(after: 30) }
                Button("45 分钟后停") { engine.setSleep(after: 45) }
                Button("60 分钟后停") { engine.setSleep(after: 60) }
                Button("播完当前这首") { engine.setSleep(after: 0) }
                if engine.sleepDeadline != nil {
                    Divider()
                    Button("取消定时", role: .destructive) { engine.setSleep(after: nil) }
                }
            } label: {
                Image(systemName: engine.sleepDeadline == nil ? "moon" : "moon.fill")
                    .font(.system(size: Theme.size(15), weight: .medium))
                    .foregroundStyle(engine.sleepDeadline == nil ? Theme.label2 : accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(engine.sleepDeadline == nil ? "睡眠定时" : "睡眠定时已开启")

            Spacer()

            offlineButton

            Spacer()

            Button {
                Haptics.tap()
                showingQueue = true
                QueueSheet.present { showingQueue = false }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: Theme.size(15), weight: .medium))
                    .foregroundStyle(Theme.label2)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放队列")
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 0)
    }

    /// 离线缓存按钮：未缓存=下载；下载中=环形进度，点一下取消；已缓存=蓝色实心，点一下删除
    @ViewBuilder
    private var offlineButton: some View {
        if let s = song, s.source != "local" {
            Button {
                if offline.isCached(s) {
                    offline.remove(s)
                    Haptics.success()
                } else if offline.isDownloading(s) {
                    offline.cancel(s)
                    Haptics.tap()
                } else if !offline.isWiFi {
                    // 蜂窝/热点下手动下载先问一句，别悄悄吃掉流量
                    confirmCellular = true
                } else {
                    offline.download(s)
                    Haptics.tap()
                }
            } label: {
                Group {
                    if offline.isCached(s) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: Theme.size(15), weight: .medium))
                            .foregroundStyle(accent)
                    } else if offline.isDownloading(s) {
                        ZStack {
                            Circle()
                                .stroke(Theme.label3.opacity(0.35), lineWidth: 1.6)
                            Circle()
                                .trim(from: 0, to: max(0.04, offline.fraction(s) ?? 0))
                                .stroke(accent, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 15, height: 15)
                    } else {
                        Image(systemName: offline.failed.contains(offline.key(s)) ? "exclamationmark.circle" : "arrow.down.circle")
                            .font(.system(size: Theme.size(15), weight: .medium))
                            .foregroundStyle(Theme.label2)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(offline.isCached(s) ? "已离线缓存，点击删除" : "下载到本机离线听")
        }
    }

    private var progressPill: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Text(Self.mmss(dragging ? dragValue : engine.time))
                    .font(.system(size: Theme.size(11)).monospacedDigit())
                    .foregroundStyle(dragging ? accent : Theme.label2)
                    .contentTransition(.numericText())
                    .frame(width: 40, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { dragging ? dragValue : engine.time },
                        set: { newValue in
                            let wasDragging = dragging
                            if !wasDragging { lastDragHaptic = -1; Haptics.selection() }
                            dragValue = newValue
                            dragging = true
                            // 拖动时约每 1/40 首给一次轻选择触感，像刻度盘；受触感总开关控制
                            let step = max(engine.duration, 1) / 40
                            if lastDragHaptic < 0 || abs(newValue - lastDragHaptic) >= step {
                                lastDragHaptic = newValue
                                Haptics.selection()
                            }
                        }
                    ),
                    in: 0...max(engine.duration, 1),
                    onEditingChanged: { editing in
                        if editing {
                            Haptics.selection()
                        } else {
                            engine.seek(to: dragValue)
                            dragging = false
                            lastDragHaptic = -1
                            Haptics.tap()
                        }
                    }
                )
                .tint(accent)
                .frame(minHeight: 44)

                Text(Self.mmss(engine.duration))
                    .font(.system(size: Theme.size(11)).monospacedDigit())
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
    @State private var lastDragHaptic: Double = -1

    /// 逐字染色：已唱的字用强调色，没唱的字保持灰。
    /// 没有真逐字时间轴（QQ/网易的 yrc 现在都取不到），按行时长 × 字数铺开，
    /// 观感上是一颗一颗点亮，而不是整行一次性变色。
    /// 有 TTML 逐字数据就按字自己的时间点亮；没有才退化成「行内均分」
    /// 当前行的逐字渲染。
    ///
    /// 以前是「这个字到点了就整块换色」，看着一格一格跳；现在每个字内部
    /// 再按 `(now - start) / (end - start)` 把颜色从左往右推过去，
    /// 所以是连续的「涂色」，跟 Apple Music 和网页版一致。
    /// 一个字只有 0.3~0.5 秒，得拿到每个字的真实宽度，所以按字排布。
    @ViewBuilder
    private func karaokeLine(_ line: LyricLine, now: Double) -> some View {
        let chars = line.chars ?? []
        // 提前 45ms：人耳听到某个字比它的时间戳略晚，不补这一点永远慢半拍
        let t = now + 0.045

        if chars.isEmpty {
            // 只有行级时间（没有 TTML 逐字）时不要「按字数匀着刷」冒充逐字：
            // 一句唱 3 秒 8 个字，刷到第一个字时人已经唱到第三个，看着就是慢半拍。
            // 直接整句点亮，跟 Apple Music 的行高亮一致。
            Text(line.text.isEmpty ? "♪" : line.text)
                .font(.system(size: Theme.size(23) * lyricScale, weight: .bold))
                .foregroundStyle(lyricTint)
                .frame(maxWidth: .infinity)
        } else {
            FlowLayout(lineSpacing: 3) {
                ForEach(Array(chars.enumerated()), id: \.offset) { _, c in
                    charView(c, at: t)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func charView(_ c: LyricChar, at t: Double) -> some View {
        let p = fillRatio(c, at: t)
        return ZStack(alignment: .leading) {
            Text(c.text)
                .foregroundStyle(Theme.label2.opacity(0.5))
            Text(c.text)
                .foregroundStyle(lyricTint)
                .mask(alignment: .leading) {
                    GeometryReader { g in
                        Rectangle().frame(width: g.size.width * p, alignment: .leading)
                    }
                }
        }
        .font(.system(size: Theme.size(23) * lyricScale, weight: .bold))
    }

    /// 这个字涂到几成
    private func fillRatio(_ c: LyricChar, at t: Double) -> Double {
        if t <= c.start { return 0 }
        if t >= c.end { return 1 }
        let d = c.end - c.start
        guard d > 0.03 else { return 1 }
        return (t - c.start) / d
    }

    private var artistLine: String {
        guard let s = song else { return "" }
        return s.artist.isEmpty ? s.sourceLabel : s.artist
    }

    /// 可点的音源/音质行：点开就是「音源优选」，能看到当前音源并手动换到其它已启用音源
    private var qualityLine: some View {
        Group {
            if let s = song, s.source == "local" {
                qualityLabel(s, tappable: false)
            } else if let s = song {
                Menu {
                    ForEach(sourceOptions) { opt in
                        Section(opt.name + (opt.id == s.source ? "（当前）" : "")) {
                            ForEach(tiers(for: opt.id)) { tier in
                                Button {
                                    engine.switchToSource(opt.id, quality: tier.id == "auto" ? nil : tier.id)
                                } label: {
                                    Label("\(tier.label) · \(tier.detail)" + (opt.id == s.source && activeTier(opt.id) == tier.id ? "（当前）" : ""),
                                          systemImage: opt.id == s.source && activeTier(opt.id) == tier.id ? "checkmark" : "circle")
                                }
                            }
                        }
                    }
                    Button {
                        engine.retryCurrent()
                    } label: {
                        Label("重新取链", systemImage: "arrow.clockwise")
                    }
                } label: {
                    qualityLabel(s, tappable: true)
                }
                .disabled(engine.isLoading || engine.switchingSource)
            }
        }
        .padding(.top, 6)
    }

    /// 「接下来」预览行（QQ/汽水播放页同款）：只在顺序播放/列表循环时预告下一首，
    /// 随机与单曲循环不预告——显示的会不是真正的下一首，宁可不显示也不骗人。
    @ViewBuilder
    private var upNextLine: some View {
        if let nxt = upNextSong {
            Button {
                Haptics.tap()
                showingQueue = true
                QueueSheet.present { showingQueue = false }
            } label: {
                HStack(spacing: 4) {
                    Text("接下来 · \(nxt.name)\(nxt.artist.isEmpty ? "" : " — \(nxt.artist)")")
                        .font(.system(size: Theme.size(11)))
                        .foregroundStyle(Theme.label3)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.right")
                        .font(.system(size: Theme.size(9), weight: .semibold))
                        .foregroundStyle(Theme.label3)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("接下来播放 \(nxt.name)，点按打开播放队列")
        }
    }

    private var upNextSong: Song? {
        guard engine.queue.count > 1, engine.index >= 0, engine.index < engine.queue.count else { return nil }
        switch engine.mode {
        case .sequential:
            return engine.index + 1 < engine.queue.count ? engine.queue[engine.index + 1] : nil
        case .loop:
            let ni = (engine.index + 1) % engine.queue.count
            return ni == engine.index ? nil : engine.queue[ni]
        default:
            return nil
        }
    }

    private func qualityLabel(_ s: Song, tappable: Bool) -> some View {
        HStack(spacing: 4) {
            if engine.switchingSource {
                ProgressView().scaleEffect(0.55).frame(width: 10, height: 10)
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: Theme.size(9)))
            }
            // 如实显示这一首实际拿到的容器，不再假装「优先音质」生效；点开可手动切源
            Text(engine.switchingSource
                 ? "正在切换音源…"
                 : ((engine.currentFormat.isEmpty ? s.sourceLabel + tierSuffix(s) : "\(s.sourceLabel)\(tierSuffix(s)) · \(engine.currentFormat)")
                    + (offline.isCached(s) ? " · 已离线" : "")))
                .font(.system(size: Theme.size(10), weight: .medium))
            if tappable {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: Theme.size(8), weight: .semibold))
            }
        }
        .foregroundStyle(Theme.label3)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private struct SourceOption: Identifiable {
        let id: String
        let name: String
    }

    private struct QualityTier: Identifiable {
        let id: String
        let label: String
        let detail: String
    }

    /// 当前已启用、可以手动切过去的音源
    private var sourceOptions: [SourceOption] {
        Library.shared.activeSources.map { id in
            let builtin = MusicEngine.sourceDisplayName(id)
            let name: String
            if builtin != id {
                name = builtin
            } else if let r = CustomSources.shared.source(id) {
                name = r.name
            } else if let r = RemoteSources.shared.source(id) {
                name = r.name
            } else {
                name = id
            }
            return SourceOption(id: id, name: name)
        }
    }

    /// 各平台真实可选的档位：酷我三档 MP3 / 咪咕两档是接口真支持参数；
    /// 网易是官方外链、QQ 和酷狗走聚合站，码率由源决定，不假装能选。
    private func tiers(for sourceID: String) -> [QualityTier] {
        switch sourceID {
        case SourceID.kuwo:
            return [
                QualityTier(id: "320", label: "320k 高品质", detail: "MP3"),
                QualityTier(id: "192", label: "192k 标准", detail: "MP3"),
                QualityTier(id: "128", label: "128k 省流量", detail: "MP3")
            ]
        case SourceID.migu:
            return [
                QualityTier(id: "320", label: "320k 高品质", detail: "MP3"),
                QualityTier(id: "128", label: "128k 省流量", detail: "MP3")
            ]
        case SourceID.netease:
            return [QualityTier(id: "auto", label: "标准", detail: "官方外链约 128k")]
        case SourceID.qq:
            return [QualityTier(id: "auto", label: "标准", detail: "自动取链")]
        case SourceID.kugou:
            return [QualityTier(id: "auto", label: "无损优先", detail: "常回 FLAC/320k")]
        default:
            return [QualityTier(id: "auto", label: "自动", detail: "码率由该源决定")]
        }
    }

    private func activeTier(_ sourceID: String) -> String {
        if let s = song, s.source == sourceID, let t = engine.currentTier { return t }
        if sourceID == SourceID.kuwo {
            let q = library.prefs.quality
            return ["320", "192", "128"].contains(q) ? q : "320"
        }
        if sourceID == SourceID.migu {
            return library.prefs.quality == "128" ? "128" : "320"
        }
        return "auto"
    }

    private func tierSuffix(_ s: Song) -> String {
        if s.source == SourceID.kuwo {
            let t = engine.currentTier ?? library.prefs.quality
            return " · " + (["320", "192", "128"].contains(t) ? "\(t)k" : "320k")
        }
        if s.source == SourceID.migu {
            let t = engine.currentTier ?? (library.prefs.quality == "128" ? "128" : "320")
            return " · \(t)k"
        }
        return ""
    }

    private var controls: some View {
        // 中间夹上 ±15 秒：长播客/慢歌想回一句词的时候，比拖进度条准得多。
        // 原来是 3 个按钮 spacing 34，加了两个小按钮后收到 22 才不挤。
        HStack(spacing: 22) {
            controlButton("backward.fill", size: 46) {
                Haptics.tap()
                engine.previous()
            }
            controlButton("gobackward.15", size: 32) {
                Haptics.tap()
                engine.seek(to: max(0, engine.time - 15))
            }
            controlButton(engine.isPlaying ? "pause.fill" : "play.fill", size: 66, primary: true) {
                Haptics.tap(.medium)
                engine.toggle()
            }
            controlButton("goforward.15", size: 32) {
                Haptics.tap()
                engine.seek(to: engine.time + 15)
            }
            controlButton("forward.fill", size: 46) {
                Haptics.tap()
                engine.next()
            }
        }
        .padding(.bottom, 14)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.system(size: Theme.size(34)))
                .foregroundStyle(Theme.label3)
            Text("还没有正在播放的歌")
                .font(.system(size: Theme.size(15), weight: .medium))
                .foregroundStyle(Theme.label2)
            Text("回主页搜一首，或者点开一个榜单")
                .font(.system(size: Theme.size(12)))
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
                        .font(.system(size: Theme.size(15), weight: .semibold))
                        .foregroundStyle(on ? accent : Theme.label)
                )
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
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
    /// 一次可以带一批：搜索页勾了几十首也走得同一张表
    var songs: [Song]
    /// 从某张歌单里把歌「移到别的歌单」时，不再把这张歌单列出来
    var excluding: String? = nil
    /// 加完之后的回调：自建歌单页用它在「移到歌单」成功后把歌从原歌单移出
    var onAdded: (() -> Void)? = nil
    @ObservedObject private var library = Library.shared
    @ObservedObject private var volumes = VolumeWatcher.shared
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    init(song: Song?, excluding: String? = nil, onAdded: (() -> Void)? = nil) {
        self.songs = song.map { [$0] } ?? []
        self.excluding = excluding
        self.onAdded = onAdded
    }

    init(songs: [Song], excluding: String? = nil, onAdded: (() -> Void)? = nil) {
        self.songs = songs
        self.excluding = excluding
        self.onAdded = onAdded
    }

    /// 一首时照旧只写歌名，多首时标题里带上首数，避免以为只加了一首
    private var title: String {
        let base = excluding == nil ? "加入歌单" : "移到歌单"
        return songs.count > 1 ? "\(base)（\(songs.count) 首）" : base
    }

    var body: some View {
        NavigationStack {
            List {
                Section("已有歌单") {
                    let options = library.playlists.filter { $0.id != excluding }
                    if options.isEmpty {
                        Text("还没有歌单").foregroundStyle(Theme.label3)
                    }
                    ForEach(options) { p in
                        Button {
                            library.add(songs, toPlaylist: p.id)
                            onAdded?()
                            Haptics.success()
                            dismiss()
                        } label: {
                            HStack {
                                Text(p.name).foregroundStyle(Theme.label)
                                Spacer()
                                Text("\(p.songs.count) 首")
                                    .font(.system(size: Theme.size(12)))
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
                            library.createPlaylist(named: n, songs: songs)
                            onAdded?()
                            Haptics.success()
                            draft = ""
                            dismiss()
                        }
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .navigationTitle(title)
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

private struct QueueUndoState {
    let queue: [Song]
    let index: Int
    let time: Double
    let wasPlaying: Bool
}

struct QueueSheet: View {
    private let engine = MusicEngine.shared
    /// 关闭回调给宿主页面恢复状态（比如暂停歌词时间轴）
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    /// 只镜像三个低频信号：队列、当前下标、是否在播。
    /// 以前整个视图订阅了 MusicEngine，播放时 time / 进度每 0.25 秒变一次，
    /// 整张列表就跟着重算一次 —— 队列几十首时上下滑动一卡一卡就是这个原因。
    @State private var queue: [Song] = []
    @State private var currentIndex = -1
    @State private var playing = false

    /// 排序模式 / 清空确认 / 撤销条
    @State private var editing = false
    @State private var dropTarget: Int? = nil
    @State private var confirmingClear = false
    @State private var undoState: QueueUndoState? = nil
    @State private var bannerText = ""
    @State private var undoTask: Task<Void, Never>? = nil

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                // 用 ScrollView + LazyVStack 代替 List：队列里同一首歌可能重复出现，
                // 以前按 song.id 做 ForEach 身份，重复 id 会让 List diff 错乱、滑动一卡一卡；
                // 现在按索引做稳定身份，行视图也少了系统 cell 的额外布局开销。
                ScrollView {
                    if queue.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: Theme.size(34)))
                                .foregroundStyle(Theme.label3)
                            Text("播放队列是空的")
                                .font(.system(size: Theme.size(16), weight: .semibold))
                                .foregroundStyle(Theme.label)
                            Text("在歌曲右侧「…」里选「下一首播放」或「添加到队列」")
                                .font(.system(size: Theme.size(13)))
                                .foregroundStyle(Theme.label2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 110)
                        .padding(.horizontal, 32)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(queue.enumerated()), id: \.offset) { pair in
                                let i = pair.offset
                                let song = pair.element

                                SwipeQueueRow(
                                    allowsSwipe: !editing && i != currentIndex,
                                    allowsTap: !editing,
                                    onTap: {
                                        Haptics.selection()
                                        undoTask?.cancel()
                                        undoState = nil
                                        engine.jump(to: i)
                                    },
                                    onRemove: { removeRow(i) }
                                ) {
                                    QueueRow(
                                        song: song,
                                        number: i + 1,
                                        isCurrent: i == currentIndex,
                                        isPlaying: playing,
                                        isEditing: editing,
                                        isDropTarget: editing && dropTarget == i,
                                        onMoveNext: { engine.moveToNext(at: i); Haptics.tap() },
                                        onRemove: { removeRow(i) }
                                    )
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                }
                                .dropDestination(for: String.self) { items, _ in
                                    guard editing, let raw = items.first, let src = Int(raw) else { return false }
                                    return moveRow(from: src, to: i)
                                } isTargeted: { targeting in
                                    guard editing else { return }
                                    withAnimation(.easeOut(duration: 0.12)) {
                                        if targeting { dropTarget = i }
                                        else if dropTarget == i { dropTarget = nil }
                                    }
                                }
                                .id(i)

                                if i < queue.count - 1 {
                                    Divider().padding(.leading, 46)
                                }
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                .background(Color(uiColor: .systemBackground))
                .task {
                    // 打开就定位到正在播的那首，队列几十上百首时不用手动找
                    if currentIndex >= 0, !queue.isEmpty {
                        try? await Task.sleep(nanoseconds: 60_000_000)
                        proxy.scrollTo(currentIndex, anchor: .center)
                    }
                }
            }
            .navigationTitle("播放队列 (\(queue.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 14) {
                        if !queue.isEmpty {
                            Button(editing ? "完成" : "排序") {
                                Haptics.selection()
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    editing.toggle()
                                    dropTarget = nil
                                }
                            }
                        }
                        Button("清空") {
                            Haptics.tap()
                            confirmingClear = true
                        }
                        .disabled(queue.isEmpty)
                    }
                }
            }
        }
        .confirmationDialog("清空播放队列？", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清空队列", role: .destructive) { clearAll() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前播放会停止，5 秒内可以点「撤销」恢复队列和播放进度。")
        }
        .overlay(alignment: .bottom) {
            if undoState != nil {
                HStack(spacing: 14) {
                    Text(bannerText)
                        .font(.system(size: Theme.size(13), weight: .medium))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button("撤销") {
                        undoLast()
                    }
                    .font(.system(size: Theme.size(14), weight: .semibold))
                    .foregroundStyle(Theme.tint)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            Haptics.prepare()
            syncFromEngine()
        }
        .onReceive(engine.$queue) { q in
            queue = q
            if q.isEmpty {
                editing = false
                dropTarget = nil
            }
        }
        .onReceive(engine.$index) { currentIndex = $0 }
        .onReceive(engine.$isPlaying) { playing = $0 }
        .onDisappear {
            undoTask?.cancel()
            onClose?()
        }
    }

    private func snapshot() -> QueueUndoState {
        QueueUndoState(queue: engine.queue, index: engine.index, time: engine.time, wasPlaying: engine.isPlaying)
    }

    private func showUndo(_ state: QueueUndoState, _ text: String) {
        undoTask?.cancel()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            undoState = state
            bannerText = text
        }
        undoTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { undoState = nil }
        }
    }

    private func undoLast() {
        guard let u = undoState else { return }
        undoTask?.cancel()
        undoState = nil
        editing = false
        dropTarget = nil
        Haptics.success()
        engine.restoreQueue(u.queue, startAt: u.index, at: u.time, autoPlay: u.wasPlaying)
    }

    private func removeRow(_ i: Int) {
        guard queue.indices.contains(i), i != currentIndex else { return }
        let snap = snapshot()
        let name = queue[i].name
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.2)) {
            engine.remove(at: IndexSet(integer: i))
        }
        showUndo(snap, "已移除《\(name)》")
    }

    private func clearAll() {
        let snap = snapshot()
        Haptics.warning()
        withAnimation(.easeInOut(duration: 0.2)) {
            engine.clearQueue()
            editing = false
            dropTarget = nil
        }
        showUndo(snap, "已清空播放队列")
    }

    private func moveRow(from src: Int, to dst: Int) -> Bool {
        guard queue.indices.contains(src), queue.indices.contains(dst), src != dst else { return false }
        undoTask?.cancel()
        undoState = nil
        dropTarget = nil
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.2)) {
            if src < dst {
                // SwiftUI move 语义：往后拖要插到目标行的后一格
                engine.move(fromOffsets: IndexSet(integer: src), toOffset: dst + 1)
            } else {
                engine.move(fromOffsets: IndexSet(integer: src), toOffset: dst)
            }
        }
        return true
    }

    /// 用独立的 UIKit sheet 承载，而不是挂在播放页的 SwiftUI `.sheet` 上。
    /// 播放页会因为 time / lineIndex 等 @Published 每 0.25 秒甚至每句歌词刷新一次，
    /// 挂在它上面的弹层内容闭包会被跟着反复重建，滚动位置就被顶回去，表现为“一闪一闪往上跑”。
    /// 独立 UIHostingController 只订阅队列/下标/播放态三个低频信号，彻底不受播放页刷新影响。
    @MainActor
    static func present(onClose: (() -> Void)? = nil) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first,
              let top = topViewController(window.rootViewController) else {
            onClose?()
            return
        }
        if top.restorationIdentifier == "suishiting.queue" { return }
        let host = UIHostingController(rootView: QueueSheet(onClose: onClose))
        host.restorationIdentifier = "suishiting.queue"
        host.modalPresentationStyle = .pageSheet
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.large()]
        }
        top.present(host, animated: true)
    }

    private static func topViewController(_ base: UIViewController?) -> UIViewController? {
        guard let base else { return nil }
        if let presented = base.presentedViewController, !presented.isBeingDismissed {
            return topViewController(presented)
        }
        if let nav = base as? UINavigationController {
            return topViewController(nav.visibleViewController ?? nav)
        }
        if let tab = base as? UITabBarController {
            return topViewController(tab.selectedViewController ?? tab)
        }
        return base
    }

    private func syncFromEngine() {
        queue = engine.queue
        currentIndex = engine.index
        playing = engine.isPlaying
    }
}

/// 队列行左滑移除：只有横向拖动明显大于纵向才接管，不抢列表上下滚动。
/// 当前正在播放的那首不允许左滑（由外层传 allowsSwipe = false 拦住）。
private struct SwipeQueueRow<Content: View>: View {
    let allowsSwipe: Bool
    let allowsTap: Bool
    let onTap: () -> Void
    let onRemove: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var dragging = false
    @State private var armed = false
    private let actionWidth: CGFloat = 84

    var body: some View {
        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.red.opacity(offset < -2 ? 1 : 0))
            HStack(spacing: 5) {
                Image(systemName: "trash.fill")
                Text("移除")
            }
            .font(.system(size: Theme.size(13), weight: .semibold))
            .foregroundStyle(.white)
            .padding(.trailing, 20)
            .opacity(offset < -2 ? 1 : 0)
            .allowsHitTesting(false)

            content()
                .background(Color(uiColor: .systemBackground))
                .offset(x: offset)
                .contentShape(Rectangle())
                .onTapGesture {
                    if allowsTap { onTap() }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18)
                        .onChanged { v in
                            guard allowsSwipe else { return }
                            let dx = v.translation.width
                            let dy = v.translation.height
                            guard abs(dx) > abs(dy) * 1.2 else { return }
                            dragging = true
                            let raw = min(0, dx)
                            if !armed, raw <= -actionWidth {
                                armed = true
                                Haptics.tap()
                            } else if armed, raw > -actionWidth * 0.5 {
                                armed = false
                                Haptics.selection()
                            }
                            if raw < -actionWidth {
                                offset = -actionWidth - min(24, (-raw - actionWidth) * 0.2)
                            } else {
                                offset = raw
                            }
                        }
                        .onEnded { v in
                            let dx = v.translation.width
                            let shouldRemove = allowsSwipe && dragging && (offset <= -actionWidth || dx <= -actionWidth)
                            dragging = false
                            armed = false
                            if shouldRemove {
                                withAnimation(.easeOut(duration: 0.16)) { offset = 0 }
                                onRemove()
                            } else if offset != 0 {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { offset = 0 }
                            }
                        }
                )
        }
        .clipped()
        .onChange(of: allowsSwipe) { _, on in
            if !on, offset != 0 {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { offset = 0 }
            }
        }
    }
}

/// 队列里的一行。单独拆出来，行内不引用 engine，
/// 只有歌单数据、序号、是否当前这几项变化时才重画。
private struct QueueRow: View {
    let song: Song
    let number: Int
    let isCurrent: Bool
    let isPlaying: Bool
    var isEditing: Bool = false
    var isDropTarget: Bool = false
    /// 队列行尾「…」菜单：把这首挪到下一首播 / 直接移出队列。
    /// 正在播的那首不给这两个操作（移掉它就得立刻换歌，容易手滑打断）。
    var onMoveNext: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            if isCurrent {
                Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                    .font(.system(size: Theme.size(12)))
                    .foregroundStyle(Theme.tint)
                    .frame(width: 16)
            } else {
                Text("\(number)")
                    .font(.system(size: Theme.size(12)).monospacedDigit())
                    .foregroundStyle(Theme.label3)
                    .frame(width: 16)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(song.name)
                    .font(.system(size: Theme.size(14), weight: .medium))
                    .lineLimit(1)
                Text(song.artist)
                    .font(.system(size: Theme.size(11)))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(1)
            }

            Spacer()

            Text(PlayerView.mmss(song.duration))
                .font(.system(size: Theme.size(11)).monospacedDigit())
                .foregroundStyle(Theme.label3)

            if isEditing {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: Theme.size(14), weight: .semibold))
                    .foregroundStyle(Theme.label3)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
                    .draggable(String(number - 1)) {
                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                            Text(song.name).lineLimit(1)
                        }
                        .font(.system(size: Theme.size(13), weight: .medium))
                        .foregroundStyle(Theme.label)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .accessibilityLabel("拖动排序")
            } else if !isCurrent, onRemove != nil {
                Menu {
                    if let onMoveNext {
                        Button { onMoveNext() } label: {
                            Label("下一首播放", systemImage: "text.insert")
                        }
                    }
                    if let onRemove {
                        Button(role: .destructive) { onRemove() } label: {
                            Label("从队列移除", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: Theme.size(14), weight: .semibold))
                        .foregroundStyle(Theme.label3)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(Theme.label)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, isDropTarget ? 8 : 0)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.tint.opacity(isDropTarget ? 0.12 : 0))
        )
        .animation(.easeOut(duration: 0.12), value: isDropTarget)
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

// MARK: - 逐字排布

/// 把每个字当独立子视图排，按可用宽度自动折行、每行居中。
///
/// 为什么不用 HStack：歌词一行二十几个字，HStack 不换行会直接顶出屏幕。
/// 用 Layout 才有「每个字的真实宽度」——逐字涂色必须知道字宽，
/// 否则只能用整行百分比估，遇到中英混排就会错位。
struct FlowLayout: Layout {
    var lineSpacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineH: CGFloat = 0
        var widest: CGFloat = 0

        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxW {
                y += lineH + lineSpacing
                x = 0
                lineH = 0
            }
            x += s.width
            lineH = max(lineH, s.height)
            widest = max(widest, x)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxW = bounds.width

        var lines: [[(index: Int, size: CGSize)]] = [[]]
        var widths: [CGFloat] = [0]

        for (i, sv) in subviews.enumerated() {
            let s = sv.sizeThatFits(.unspecified)
            let last = widths.count - 1
            if widths[last] > 0, widths[last] + s.width > maxW {
                lines.append([])
                widths.append(0)
            }
            lines[lines.count - 1].append((i, s))
            widths[widths.count - 1] += s.width
        }

        var y = bounds.minY
        for (li, line) in lines.enumerated() {
            let lh = line.map { $0.size.height }.max() ?? 0
            var x = bounds.minX + max(0, (maxW - widths[li]) / 2)
            for item in line {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (lh - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width
            }
            y += lh + lineSpacing
        }
    }
}
