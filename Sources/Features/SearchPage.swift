import SwiftUI

// MARK: - 搜索页
//
// iOS 26 的 TabBar 最小化后，只会保留「当前 tab」和「带 .search 角色的 tab」。
// 苹果的 Music 就是靠一个搜索标签占住右边那个圆钮的，所以我们补这一页——
// 既是补上一个独立的搜索入口，也让收起态的右侧不至于空着。
//
// 用 role: .search 创建这个 Tab，系统会自己给它放大镜样式。

struct SearchPage: View {
    @State private var results: [Song] = []
    @State private var searching = false
    @State private var searched = false
    // 分页与并发控制：这两个原来只有首页那套搜索有，
    // 搜索框收到底部标签之后要一并带过来，否则结果只能看到第一批。
    @State private var page = 1
    @State private var hasMore = true
    @State private var loadingMore = false
    @State private var lastKeyword = ""
    @State private var searchTask: Task<Void, Never>?
    /// 打字联想：本地池没命中时，防抖后去音源捞歌手/歌名
    @State private var suggestTask: Task<Void, Never>?
    /// 回车在系统搜索框上不一定传得到，这里用停顿自动搜兜底
    @State private var autoSearchTask: Task<Void, Never>?
    @State private var remoteWords: [String] = []

    // 批量：搜一个歌手会出来几十首，一首首点「收藏」太笨；这里给全选 + 一次入单
    @State private var selecting = false
    @State private var picked = Set<String>()
    @State private var showingBatchAdd = false
    @State private var askingNewName = false
    @State private var newName = ""

    @FocusState private var focused: Bool
    @ObservedObject private var library = Library.shared
    @ObservedObject private var router = AppRouter.shared
    /// 已经消费过的种子词。首页连着点两个胶囊时，同一个词不能重复消费
    @State private var consumedSeed = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // iOS 26 起输入框由系统 searchable 提供；低版本没有这套，用回自绘那条
                if #unavailable(iOS 26.0) {
                    searchBar
                }

                // 输入框交给系统（TabView 上的 .searchable，见 ModernRoot），
                // 这里只管「预测词 → 结果」两层内容
                // 建议就画在内容区：系统的 .searchSuggestions 跟 TabView 上的
                // searchable 不在同一层时不生效（实测输入后什么都没有），
                // 所以这里自己出一层，任何输入都至少有一条可点
                if showingSuggestions {
                    suggestionList
                } else if searching {
                    ProgressView()
                        .padding(.top, 60)
                    Spacer()
                } else if searched && results.isEmpty {
                    emptyState
                } else if results.isEmpty {
                    recentList
                } else {
                    resultList
                }
            }
            .background(Theme.bg)
            // 搜索框要停在顶部（系统的导航栏搜索抽屉），所以这里不能把导航栏藏掉
            .navigationBarTitleDisplayMode(.inline)
            // 搜索框挂在搜索页自己的导航栏上（顶部抽屉），
            // 不再跟着系统搜索标签被塞到底部 tab 那一行
            .searchable(
                text: $router.searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "艺人、歌曲、歌词以及更多内容"
            )
            // 点空白处收键盘。系统的搜索框焦点不在我们手里，
            // 直接叫第一响应者 resign 是唯一可靠的办法；
            // 用 simultaneousGesture 是为了不抢走列表行的点击。
            .simultaneousGesture(
                TapGesture().onEnded { endEditing() }
            )
            .onAppear { consumeSeed() }
            .onChange(of: router.searchSeed) { _, _ in consumeSeed() }
            .onChange(of: router.tab) { _, _ in consumeSeed() }
            // 系统搜索框里一回车就搜
            .onSubmit(of: .search) { run(router.searchText) }
            // 清空输入就回到空白态；改词只切到预测层（不重置 searched，
            // 免得刚提交的结果被下一帧的 onChange 抹掉）
            .onChange(of: router.searchText) { _, v in
                let kw = v.trimmingCharacters(in: .whitespacesAndNewlines)
                // 联想：停顿 350ms 才发，连打不会打出一串请求
                suggestTask?.cancel()
                remoteWords = []
                guard !kw.isEmpty else {
                    autoSearchTask?.cancel()
                    results = []
                    searched = false
                    return
                }
                suggestTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled else { return }
                    await refreshRemote(kw)
                }

                // 停 900ms 还没继续打字就直接搜，免得「按了回车没反应」
                autoSearchTask?.cancel()
                autoSearchTask = Task {
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard !typed.isEmpty, typed != lastKeyword else { return }
                        run(typed, record: false)
                    }
                }
            }
        }
    }

    /// 首页把关键词交过来（并已切到本 tab）就自动搜一次
    private func consumeSeed() {
        let seed = router.searchSeed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !seed.isEmpty, seed != consumedSeed else { return }
        consumedSeed = seed
        router.searchText = seed
        run(seed)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: Theme.size(15)))
                    .foregroundStyle(Theme.label3)

                TextField("艺人、歌曲、歌词以及更多内容", text: Binding(get: { router.searchText }, set: { router.searchText = $0 }))
                    .font(.system(size: Theme.size(15)))
                    .foregroundStyle(Theme.label)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { run(router.searchText) }
                    // 打字不再自动发请求：实时过滤出预测词给人挑，
                    // 真正检索只在点预测词/回车时发生，免得边打边闪结果

                if !router.searchText.isEmpty {
                    Button {
                        router.searchText = ""
                        results = []
                        searched = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: Theme.size(14)))
                            .foregroundStyle(Theme.label3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Capsule().fill(Theme.fill))

            Button {
                run(router.searchText)
            } label: {
                Image(systemName: "arrow.right")
                    .font(.system(size: Theme.size(16), weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.tint))
            }
            .buttonStyle(.plain)
            .disabled(router.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func endEditing() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
        )
    }

    private var typed: String {
        router.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 正在打字（输入词和上次搜索词不一致）才给预测，别把旧结果一直遮住
    private var showingSuggestions: Bool {
        !typed.isEmpty && typed != lastKeyword
    }

    /// 本地词池：搜索历史 + 热词 + 自己收藏/最近播放/歌单里的歌手和歌名。
    /// 原来只有几十个词，输入框里打个「周杰伦」会一条建议都没有；
    /// 把用户自己的曲库也算进来，常见词零延迟就能命中。
    private var localWords: [String] {
        var out: [String] = []
        out.append(contentsOf: library.topSearchWords(8))
        out.append(contentsOf: HomeFeeds.hotWords)
        for s in library.favorites { out.append(s.artist); out.append(s.name) }
        for s in library.recent.prefix(40) { out.append(s.artist); out.append(s.name) }
        for p in library.playlists { for s in p.songs.prefix(40) { out.append(s.name) } }
        return out
    }

    /// 输入预测：本地命中优先，不够再补音源联想
    private var suggestions: [String] {
        let kw = typed
        guard !kw.isEmpty else { return [] }

        var seen = Set<String>()
        var out: [String] = []
        for w in localWords {
            guard !w.isEmpty, w.localizedCaseInsensitiveContains(kw) else { continue }
            guard w.localizedCaseInsensitiveCompare(kw) != .orderedSame else { continue }
            if seen.insert(w).inserted { out.append(w) }
            if out.count >= 8 { break }
        }
        for w in remoteWords where out.count < 8 {
            if seen.insert(w).inserted { out.append(w) }
        }
        return out
    }

    /// 打字时去音源捞一批歌手名/歌名当联想词（先歌手，再歌名）
    private func refreshRemote(_ kw: String) async {
        let sources = library.activeSources
        let list = await SourceRegistry.search(kw, sources: sources, page: 1)
        guard !Task.isCancelled else { return }

        var out: [String] = []
        var seen = Set<String>()
        for s in list {
            let artist = s.artist.trimmingCharacters(in: .whitespaces)
            if !artist.isEmpty, seen.insert(artist).inserted { out.append(artist) }
            if out.count >= 3 { break }
        }
        for s in list {
            let name = s.name.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, seen.insert(name).inserted { out.append(name) }
            if out.count >= 8 { break }
        }
        await MainActor.run { remoteWords = out }
    }

    private var suggestionList: some View {
        List {
            Section {
                ForEach(suggestions, id: \.self) { w in
                    Button {
                        router.searchText = w
                        run(w)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: Theme.size(13)))
                                .foregroundStyle(Theme.label3)
                            Text(w)
                                .font(.system(size: Theme.size(15)))
                                .foregroundStyle(Theme.label)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Image(systemName: "arrow.up.left")
                                .font(.system(size: Theme.size(12)))
                                .foregroundStyle(Theme.label3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            // 兜底：不管有没有联想词，永远有一条「搜索 “xxx”」可点，
            // 免得输入之后整屏空白、以为搜索坏了
            Section {
                Button {
                    run(typed)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: Theme.size(13), weight: .semibold))
                            .foregroundStyle(Theme.tint)
                        Text("搜索“\(typed)”")
                            .font(.system(size: Theme.size(15), weight: .medium))
                            .foregroundStyle(Theme.label)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .scrollDismissesKeyboard(.immediately)
    }

    private var resultList: some View {
        VStack(spacing: 0) {
            resultBar
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { pair in
                        let s = pair.element
                        SongRow(
                            song: s,
                            selecting: selecting,
                            selected: picked.contains(s.dedupeKey),
                            highlight: lastKeyword,
                            compactMeta: true
                        ) {
                            if selecting {
                                Haptics.selection()
                                togglePick(s)
                            } else {
                                library.recordSearchSong(s)
                                MusicEngine.shared.playRow(results, startAt: pair.offset)
                            }
                        }
                        if pair.offset < results.count - 1 {
                            Divider().background(Theme.sep).padding(.leading, selecting ? 56 : 22)
                        }
                    }

                    if hasMore {
                        Button { loadMore() } label: {
                            HStack(spacing: 6) {
                                if loadingMore {
                                    ProgressView().scaleEffect(0.8)
                                }
                                Text(loadingMore ? "加载中…" : "加载更多")
                                    .font(.system(size: Theme.size(13), weight: .medium))
                            }
                            .foregroundStyle(Theme.label2)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(loadingMore)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        // 选择态从底部浮一条操作栏，不挤掉列表本身
        .safeAreaInset(edge: .bottom) {
            if selecting { batchBar }
        }
        .sheet(isPresented: $showingBatchAdd) {
            AddToPlaylistSheet(songs: pickedSongs).presentationDetents([.medium, .large])
        }
        // 加完就收起选择态，免得多勾了一次还要手动点「完成」
        .onChange(of: showingBatchAdd) { _, open in
            if !open, selecting {
                selecting = false
                picked.removeAll()
            }
        }
        .alert("新建歌单", isPresented: $askingNewName) {
            TextField("歌单名", text: $newName)
            Button("创建") { createFromAll() }
            Button("取消", role: .cancel) { newName = "" }
        } message: {
            Text("把当前 \(results.count) 首存成一个新歌单")
        }
    }

    /// 结果区顶端那一条：首数 + 选择开关 + 全部操作菜单
    private var resultBar: some View {
        HStack(spacing: 12) {
            Text("共 \(results.count) 首")
                .font(.system(size: Theme.size(12)))
                .foregroundStyle(Theme.label3)

            Spacer(minLength: 4)

            Menu {
                Button {
                    library.createPlaylist(named: defaultName, songs: results)
                    Haptics.success()
                } label: {
                    Label("存成新歌单「\(defaultName)」", systemImage: "plus.rectangle.on.folder")
                }
                Button {
                    library.addFavorites(results)
                    Haptics.success()
                } label: {
                    Label("全部收藏", systemImage: "heart")
                }
                Button {
                    newName = defaultName
                    askingNewName = true
                } label: {
                    Label("新歌单并起名…", systemImage: "square.and.pencil")
                }
                Button {
                    showingBatchAdd = true
                } label: {
                    Label("全部加入歌单…", systemImage: "text.badge.plus")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: Theme.size(17)))
                    .foregroundStyle(Theme.label2)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }

            Button(selecting ? "完成" : "选择") {
                Haptics.tap()
                if selecting {
                    selecting = false
                    picked.removeAll()
                } else {
                    selecting = true
                }
            }
            .font(.system(size: Theme.size(13), weight: .medium))
            .foregroundStyle(Theme.tint)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var batchBar: some View {
        HStack(spacing: 10) {
            Button(picked.count == results.count ? "取消全选" : "全选") {
                Haptics.selection()
                if picked.count == results.count {
                    picked.removeAll()
                } else {
                    picked = Set(results.map { $0.dedupeKey })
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
                showingBatchAdd = true
            } label: {
                Text("加入歌单")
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

    private var pickedSongs: [Song] {
        results.filter { picked.contains($0.dedupeKey) }
    }

    /// 一键建歌单的默认名：直接用搜的词，比如搜「周杰伦」→「周杰伦」
    private var defaultName: String {
        let k = lastKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return k.isEmpty ? "新歌单" : k
    }

    private func togglePick(_ s: Song) {
        if picked.contains(s.dedupeKey) { picked.remove(s.dedupeKey) } else { picked.insert(s.dedupeKey) }
    }

    /// 确认新建后把结果全部塞进新歌单，并退出选择态
    private func createFromAll() {
        let n = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        newName = ""
        guard !n.isEmpty else { return }
        library.createPlaylist(named: n, songs: results)
        Haptics.success()
        selecting = false
        picked.removeAll()
    }

    @ViewBuilder
    /// 最近搜索。行结构照苹果：封面 + 名称 + 「歌曲 · 歌手」+ 右侧菜单。
    /// 全部用系统 List / Section / Menu，分隔线、滚动、滑动、键盘收起都由系统管。
    private var recentList: some View {
        List {
            if library.recentSearchSongs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: Theme.size(30)))
                        .foregroundStyle(Theme.label3)
                    Text("搜点什么")
                        .font(.system(size: Theme.size(15), weight: .medium))
                        .foregroundStyle(Theme.label2)
                    Text("歌名、歌手都行；几个源同时问")
                        .font(.system(size: Theme.size(12)))
                        .foregroundStyle(Theme.label3)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(library.recentSearchSongs) { song in
                        recentRow(song)
                    }
                } header: {
                    HStack {
                        Text("最近搜索")
                            .font(.system(size: Theme.size(15), weight: .semibold))
                            .foregroundStyle(Theme.label)
                        Spacer()
                        Button("清除") {
                            Haptics.tap()
                            library.clearRecentSearches()
                        }
                        .font(.system(size: Theme.size(13)))
                        .foregroundStyle(.red)
                    }
                    .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .scrollDismissesKeyboard(.immediately)
    }

    private func recentRow(_ song: Song) -> some View {
        HStack(spacing: 12) {
            Cover(url: song.cover, size: 44, radius: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.name)
                    .font(.system(size: Theme.size(15), weight: .medium))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                Text(song.artist.isEmpty ? "歌曲" : "歌曲 · \(song.artist)")
                    .font(.system(size: Theme.size(12)))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Menu {
                Button {
                    router.searchText = song.name
                    run(song.name)
                } label: {
                    Label("搜这首歌", systemImage: "magnifyingglass")
                }
                Button {
                    MusicEngine.shared.play([song], startAt: 0)
                } label: {
                    Label("播放", systemImage: "play.fill")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: Theme.size(14)))
                    .foregroundStyle(Theme.label2)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            library.recordSearchSong(song)
            MusicEngine.shared.playRow([song], startAt: 0)
        }
    }


    /// 空态推荐词：搜索历史优先，不足再补热词，排除当前搜的词
    private var emptySuggestions: [String] {
        var seen = Set<String>()
        var out: [String] = []
        let pool = library.topSearchWords(6) + HomeFeeds.hotWords
        for w in pool {
            let t = w.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, t != lastKeyword, seen.insert(t).inserted else { continue }
            out.append(t)
            if out.count >= 8 { break }
        }
        return out
    }

    @ViewBuilder
    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 10) {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: Theme.size(30)))
                    .foregroundStyle(Theme.label3)
                Text(lastKeyword.isEmpty ? "没搜到" : "没搜到「\(lastKeyword)」")
                    .font(.system(size: Theme.size(15), weight: .medium))
                    .foregroundStyle(Theme.label2)
                    .lineLimit(1)
                Text("换个关键词试试，或点下面的词直接搜；也可以到设置里打开更多音源")
                    .font(.system(size: Theme.size(12)))
                    .foregroundStyle(Theme.label3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if !emptySuggestions.isEmpty {
                    FlowChips(words: emptySuggestions) { w in
                        router.searchText = w
                        run(w)
                    }
                    .padding(.top, 6)
                }

                Button {
                    Haptics.tap()
                    run(lastKeyword)
                } label: {
                    Text("重试搜索")
                        .font(.system(size: Theme.size(14), weight: .semibold))
                        .foregroundStyle(Theme.tint)
                        .padding(.horizontal, 20)
                        .frame(height: 38)
                        .background(Capsule().fill(Theme.tint.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 48)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func run(_ raw: String, record: Bool = true) {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        // 连打三个词不应该有三份请求同时跑，先掐掉上一次
        searchTask?.cancel()

        focused = false
        searching = true
        searched = true
        results = []
        // 换了关键词，上一轮的勾选就作废；否则会把「上一批的勾」加进新结果里
        selecting = false
        picked.removeAll()
        page = 1
        hasMore = true
        lastKeyword = key
        if record { library.recordSearch(key) }

        let sources = library.activeSources
        searchTask = Task {
            let list = await SourceRegistry.search(key, sources: sources, page: 1)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                results = list
                hasMore = list.count >= 15
                searching = false
            }
        }
    }

    /// 首页那套「加载更多」搬到搜索页，结果深度不缩水
    private func loadMore() {
        guard !loadingMore, hasMore, !lastKeyword.isEmpty else { return }
        loadingMore = true
        let next = page + 1
        let sources = library.activeSources
        Task {
            let more = await SourceRegistry.search(lastKeyword, sources: sources, page: next)
            await MainActor.run {
                let known = Set(results.map { $0.dedupeKey })
                let fresh = more.filter { !known.contains($0.dedupeKey) }
                results.append(contentsOf: fresh)
                page = next
                hasMore = !fresh.isEmpty && more.count >= 15
                loadingMore = false
            }
        }
    }
}

// MARK: - 换行标签

/// 搜索历史/热词用的自动换行胶囊。用自适应网格实现，不引第三方 Layout。
struct FlowChips: View {
    var words: [String]
    var onTap: (String) -> Void

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 92), spacing: 8, alignment: .leading)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(words, id: \.self) { w in
                Button {
                    Haptics.selection()
                    onTap(w)
                } label: {
                    Text(w)
                        .font(.system(size: Theme.size(13)))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.bg2)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}
