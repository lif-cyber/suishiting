import SwiftUI

/// 我的 › 离线音乐：列出已存到本机的歌，可整首播放、单曲删除或清空
struct OfflineListView: View {
    @ObservedObject private var cache = AudioCache.shared
    @State private var showClear = false

    var body: some View {
        Group {
            if cache.sortedEntries.isEmpty && cache.pendingList.isEmpty {
                EmptyState(icon: "arrow.down.circle", title: "还没有离线歌曲",
                           message: "播放页点下载图标即可存到本机；听过的歌也会自动存一份（流量下也会存当前在听的这首）")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        // 正在后台缓存：显示进度，看得出「这首到底存好没有」
                        if !cache.pendingList.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("正在缓存 \(cache.pendingList.count) 首")
                                    .font(.system(size: Theme.size(12), weight: .medium))
                                    .foregroundStyle(Theme.label2)
                                ForEach(cache.pendingList, id: \.dedupeKey) { song in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(song.name)
                                                .font(.system(size: Theme.size(13)))
                                                .foregroundStyle(Theme.label)
                                                .lineLimit(1)
                                            Text(song.artist.isEmpty ? song.sourceLabel : song.artist)
                                                .font(.system(size: Theme.size(11)))
                                                .foregroundStyle(Theme.label2)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 6)
                                        let f = cache.fraction(song) ?? 0
                                        ProgressView(value: min(1, max(0, f)))
                                            .frame(width: 70)
                                            .tint(Theme.tint)
                                        Text("\(Int((min(1, max(0, f)) * 100).rounded()))%")
                                            .font(.system(size: Theme.size(11), weight: .medium))
                                            .foregroundStyle(Theme.tint)
                                            .frame(width: 38, alignment: .trailing)
                                        Button("取消") { cache.cancel(song) }
                                            .font(.system(size: Theme.size(11)))
                                            .foregroundStyle(Theme.label3)
                                            .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.bg2))
                        }

                        if !cache.sortedEntries.isEmpty {
                        HStack {
                            Text("共 \(cache.sortedEntries.count) 首 · \(Self.sizeText(cache.totalBytes))")
                                .font(.system(size: Theme.size(12)))
                                .foregroundStyle(Theme.label2)
                            Spacer()
                            Button("清空") { showClear = true }
                                .font(.system(size: Theme.size(12), weight: .medium))
                                .foregroundStyle(Theme.tint)
                                .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 4)
                        }

                        let list = cache.sortedEntries
                        LazyVStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.element.song.dedupeKey) { pair in
                                SongRow(song: pair.element.song) {
                                    MusicEngine.shared.playRow(list.map { $0.song }, startAt: pair.offset)
                                }
                                if pair.offset < list.count - 1 {
                                    Divider().background(Theme.sep).padding(.leading, 22)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 20)
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Theme.bg)
        .navigationTitle("离线音乐")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清空全部离线歌曲？", isPresented: $showClear, titleVisibility: .visible) {
            Button("清空 \(cache.sortedEntries.count) 首", role: .destructive) {
                cache.clearAll()
                Haptics.success()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删本机缓存，收藏和歌单不受影响")
        }
    }

    static func sizeText(_ bytes: Int64) -> String {
        if bytes >= 1_048_576 { return String(format: "%.1f MB", Double(bytes) / 1_048_576) }
        return "\(bytes / 1024) KB"
    }
}