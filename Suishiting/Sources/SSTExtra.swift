import SwiftUI
import AVFoundation

// MARK: - 诊断日志（出问题能把现场发出来）
enum Trace {
    private static var lines: [String] = []
    private static let lock = NSLock()

    static func add(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        lines.append("\(f.string(from: Date()))  \(text)")
        if lines.count > 400 { lines.removeFirst(lines.count - 400) }
    }

    static func dump() -> String {
        lock.lock(); defer { lock.unlock() }
        var out = "随身听诊断日志\n生成于 \(Date())\n\n音源引擎：\n"
        for s in ScriptEngine.shared.statuses {
            out += "  - \(s.name) \(s.version) 可用=\(s.alive) 源=\(s.sources.joined(separator: "/")) \(s.note)\n"
        }
        out += "\n日志：\n" + lines.joined(separator: "\n")
        return out
    }
}

struct DiagnosticsView: View {
    @State private var text = ""
    @State private var exportURL: URL?

    var body: some View {
        ScrollView {
            Text(text).font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .background(AppBackdrop())
        .navigationTitle("诊断日志").hidesBottomBars()
        .task { text = Trace.dump() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("刷新") {
                    text = Trace.dump()
                    let u = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("suishiting-log.txt")
                    try? text.write(to: u, atomically: true, encoding: .utf8)
                    exportURL = u
                }
                if let exportURL { ShareLink(item: exportURL) { Image(systemName: "square.and.arrow.up") } }
            }
        }
    }
}

// MARK: - 下载中心（队列 + 进度）
@MainActor
final class DownloadCenter: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = DownloadCenter()

    enum State: String { case waiting = "排队中", running = "下载中", done = "完成", failed = "失败" }

    struct Job: Identifiable {
        var id = UUID()
        var name: String
        var artist: String
        var progress: Double = 0
        var state: State = .waiting
    }

    @Published var jobs: [Job] = []
    private var session: URLSession!
    private var ids: [Int: UUID] = [:]
    private var ready: [(UUID, Song, URL)] = []
    private var running = 0
    private let limit = 2

    private override init() {
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    }

    func enqueue(_ song: Song) {
        if jobs.contains(where: { $0.name == song.name && $0.artist == song.artist && $0.state != .failed }) { return }
        let job = Job(name: song.name, artist: song.artist)
        jobs.insert(job, at: 0)
        Task { @MainActor in
            guard let r = try? await Sources.resolve(song) else {
                self.set(job.id, .failed)
                return
            }
            self.ready.append((job.id, song, r.url))
            self.pump()
        }
    }

    private func set(_ id: UUID, _ s: State) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].state = s }
    }

    private func start(_ job: (UUID, Song, URL)) {
        guard let i = jobs.firstIndex(where: { $0.id == job.0 }) else { return }
        jobs[i].state = .running
        let t = session.downloadTask(with: job.2)
        ids[t.taskIdentifier] = job.0
        running += 1
        t.resume()
    }

    private func pump() {
        while running < limit, !ready.isEmpty {
            start(ready.removeFirst())
        }
    }

    func clearDone() {
        jobs.removeAll { $0.state == .done }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        let p = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        let key = downloadTask.taskIdentifier
        Task { @MainActor in
            guard let id = self.ids[key], let i = self.jobs.firstIndex(where: { $0.id == id }) else { return }
            self.jobs[i].progress = p
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        let key = downloadTask.taskIdentifier
        let name = (downloadTask.originalRequest?.url?.lastPathComponent) ?? "track.mp3"
        let dst = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dl-\(key)-\(name)")
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.copyItem(at: location, to: dst)
        Task { @MainActor in
            guard let id = self.ids[key] else { return }
            if let i = self.jobs.firstIndex(where: { $0.id == id }) {
                self.jobs[i].state = .done
                self.jobs[i].progress = 1
                Library.shared.addDownload(.init(name: self.jobs[i].name, artist: self.jobs[i].artist,
                                                path: dst.path, duration: 0))
            }
            self.ids[key] = nil
            self.running = max(0, self.running - 1)
            self.pump()
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard error != nil else { return }
        let key = task.taskIdentifier
        Task { @MainActor in
            if let id = self.ids[key] { self.set(id, .failed) }
            self.ids[key] = nil
            self.running = max(0, self.running - 1)
            self.pump()
        }
    }
}

struct DownloadCenterView: View {
    @ObservedObject private var center = DownloadCenter.shared
    @ObservedObject private var library = Library.shared

    var body: some View {
        List {
            Section("队列") {
                if center.jobs.isEmpty {
                    EmptyHint(title: "没有下载任务", symbol: "arrow.down.circle",
                              note: "播放页点下载，或列表长按 → 下载")
                }
                ForEach(center.jobs) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(job.name).font(SST.font(15, .semibold)).foregroundStyle(SST.ink)
                            Spacer()
                            Text(job.state.rawValue).font(SST.mini).foregroundStyle(SST.sub)
                        }
                        Text(job.artist).font(SST.mini).foregroundStyle(SST.tertiary)
                        if job.state == .running || job.state == .done {
                            ProgressView(value: job.progress).tint(SST.accent)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if center.jobs.contains(where: { $0.state == .done }) {
                    Button("清掉已完成") { center.clearDone() }
                }
            }

            Section("已下载 \(library.downloads.count) 首") {
                ForEach(library.downloads) { d in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).font(SST.font(14.5, .semibold)).foregroundStyle(SST.ink)
                        Text(d.artist).font(SST.mini).foregroundStyle(SST.sub)
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) { library.removeDownload(d.path) }
                    }
                }
            }
        }
        .navigationTitle("下载中心").hidesBottomBars()
    }
}

// MARK: - 专辑页 / 歌手页
struct AlbumView: View {
    var song: Song
    var pool: [Song] = []
    @State private var extra: [Song] = []

    private var songs: [Song] {
        let local = pool.filter { !$0.album.isEmpty && $0.album == song.album }
        var seen = Set<String>()
        return (local + extra).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    CoverView(url: song.cover, size: 88, radius: 12)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(song.album.isEmpty ? song.name : song.album)
                            .font(SST.font(18, .bold)).foregroundStyle(SST.ink)
                        Text(song.artist).font(SST.mini).foregroundStyle(SST.sub)
                        Text("\(songs.count) 首").font(SST.mini).foregroundStyle(SST.tertiary)
                    }
                    Spacer()
                }
                .listRowBackground(Color.clear)
                if songs.count > 1 {
                    Button("播放整张") {
                        Task { await Player.shared.play(songs[0], in: songs) }
                    }
                    .foregroundStyle(SST.accent)
                }
            }
            Section("曲目") {
                ForEach(songs) { s in
                    Button {
                        Task { await Player.shared.play(s, in: songs) }
                    } label: {
                        SongRow(song: s)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("专辑").hidesBottomBars()
        .background(AppBackdrop())
        .task {
            guard extra.isEmpty, !song.album.isEmpty,
                  let e = "\(song.album) \(song.artist)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                  let src = Library.shared.orderedSources.first else { return }
            extra = await src.search(e, limit: 12).filter { $0.album == song.album }
        }
    }
}

struct ArtistView: View {
    var song: Song
    var pool: [Song] = []
    @State private var fetched: [Song] = []
    @State private var loading = false

    private var songs: [Song] {
        var seen = Set<String>()
        let local = pool.filter { !$0.artist.isEmpty && $0.artist == song.artist }
        return (local + fetched).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(SST.accent.opacity(0.18)).frame(width: 76, height: 76)
                        Text(String(song.artist.prefix(1)))
                            .font(.system(size: 30, weight: .bold)).foregroundStyle(SST.accent)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(song.artist.isEmpty ? "未知歌手" : song.artist)
                            .font(SST.font(18, .bold)).foregroundStyle(SST.ink)
                        Text("\(songs.count) 首相关作品").font(SST.mini).foregroundStyle(SST.sub)
                    }
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
            Section("作品") {
                if loading { ProgressView() }
                ForEach(songs) { s in
                    Button {
                        Task { await Player.shared.play(s, in: songs) }
                    } label: { SongRow(song: s) }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("歌手").hidesBottomBars()
        .background(AppBackdrop())
        .task {
            guard fetched.isEmpty, !song.artist.isEmpty,
                  let e = song.artist.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return }
            loading = true
            for src in Library.shared.orderedSources.prefix(2) {
                let r = await src.search(e, limit: 15)
                if !r.isEmpty { fetched = r; break }
            }
            loading = false
        }
    }
}

// MARK: - 歌单详情（可编辑）
struct PlaylistDetailView: View {
    var name: String
    @ObservedObject private var library = Library.shared
    @State private var renaming = false
    @State private var newName = ""

    private var list: Playlist? { library.playlists.first { $0.name == name } }
    private var songs: [Song] { list?.songs ?? [] }

    var body: some View {
        List {
            if songs.isEmpty {
                EmptyHint(title: "空歌单", symbol: "music.note.list",
                          note: "在列表里长按 → 加入歌单")
            }
            ForEach(songs) { s in
                Button {
                    Task { await Player.shared.play(s, in: songs) }
                } label: { SongRow(song: s) }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("移除", role: .destructive) {
                        if let i = songs.firstIndex(where: { $0.id == s.id }) {
                            library.removeSong(in: name, at: IndexSet(integer: i))
                        }
                    }
                }
            }
            .onMove { from, to in library.moveSong(in: name, from: from, to: to) }
        }
        .navigationTitle(name).hidesBottomBars()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Menu {
                    Button("重命名") { newName = name; renaming = true }
                    Button("删除歌单", role: .destructive) { library.deletePlaylist(name) }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("重命名歌单", isPresented: $renaming) {
            TextField("歌单名", text: $newName)
            Button("取消", role: .cancel) {}
            Button("保存") { library.renamePlaylist(name, to: newName) }
        }
    }
}

// MARK: - 音源排序（拖拽决定搜索/取链优先级）
struct SourceOrderView: View {
    @ObservedObject private var library = Library.shared

    var body: some View {
        List {
            Section("优先级（上面的先用）") {
                ForEach(library.sourceOrder, id: \.self) { raw in
                    HStack {
                        Image(systemName: "line.3.horizontal")
                            .foregroundStyle(SST.tertiary)
                        Text(Source(rawValue: raw)?.name ?? raw)
                            .font(SST.font(15, .semibold)).foregroundStyle(SST.ink)
                        Spacer()
                        Text("\(library.orderIndex(of: raw) + 1)")
                            .font(SST.mini).foregroundStyle(SST.sub)
                    }
                }
                .onMove { from, to in library.sourceOrder.move(fromOffsets: from, toOffset: to) }
            }
            Section {
                Text("搜索会按这个顺序逐家问，取链也优先用排在前面的源；拖右边的把手调顺序。")
                    .font(SST.mini).foregroundStyle(SST.sub)
            }
        }
        .navigationTitle("音源优先级").hidesBottomBars()
        .toolbar { EditButton() }
    }
}
