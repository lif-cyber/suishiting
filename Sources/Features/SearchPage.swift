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
    @State private var remoteWords: [String] = []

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
                // iOS 26 起预测走系统的搜索建议容器（.searchSuggestions，见下方），
                // 低版本没有这套，回退到页面内列表
                if #unavailable(iOS 26.0), showingSuggestions {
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
            .navigationBarHidden(true)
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
            .searchSuggestions {
                if showingSuggestions, #available(iOS 26.0, *) {
                    suggestionList
                }
            }
            .onSubmit(of: .search) { run(router.searchText) }
            // 清空输入就回到空白态；改词只切到预测层（不重置 searched，
            // 免得刚提交的结果被下一帧的 onChange 抹掉）
            .onChange(of: router.searchText) { _, v in
                let kw = v.trimmingCharacters(in: .whitespacesAndNewlines)
                // 联想：停顿 350ms 才发，连打不会打出一串请求
                suggestTask?.cancel()
                remoteWords = []
                guard !kw.isEmpty else {
                    results = []
                    searched = false
                    return
                }
                suggestTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled else { return }
                    await refreshRemote(kw)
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
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.label3)

                TextField("艺人、歌曲、歌词以及更多内容", text: Binding(get: { router.searchText }, set: { router.searchText = $0 }))
                    .font(.system(size: 15))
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
                            .font(.system(size: 14))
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
                    .font(.system(size: 16, weight: .semibold))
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
        !typed.isEmpty && typed != lastKeyword && !suggestions.isEmpty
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
        let sources = library.prefs.enabledSources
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
        List(suggestions, id: \.self) { w in
            Button {
                router.searchText = w
                run(w)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.label3)
                    Text(w)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.label3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
    }

    private var resultList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.element.id) { pair in
                    SongRow(song: pair.element, index: pair.offset) {
                        library.recordSearchSong(pair.element)
                        MusicEngine.shared.play(results, startAt: pair.offset)
                    }
                    if pair.offset < results.count - 1 {
                        Divider().background(Theme.sep).padding(.leading, 22)
                    }
                }

                if hasMore {
                    Button { loadMore() } label: {
                        HStack(spacing: 6) {
                            if loadingMore {
                                ProgressView().scaleEffect(0.8)
                            }
                            Text(loadingMore ? "加载中…" : "加载更多")
                                .font(.system(size: 13, weight: .medium))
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

    @ViewBuilder
    /// 最近搜索。行结构照苹果：封面 + 名称 + 「歌曲 · 歌手」+ 右侧菜单。
    /// 全部用系统 List / Section / Menu，分隔线、滚动、滑动、键盘收起都由系统管。
    private var recentList: some View {
        List {
            if library.recentSearchSongs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 30))
                        .foregroundStyle(Theme.label3)
                    Text("搜点什么")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.label2)
                    Text("歌名、歌手都行；几个源同时问")
                        .font(.system(size: 12))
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
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.label)
                        Spacer()
                        Button("清除") {
                            Haptics.tap()
                            library.clearRecentSearches()
                        }
                        .font(.system(size: 13))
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
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
                Text(song.artist.isEmpty ? "歌曲" : "歌曲 · \(song.artist)")
                    .font(.system(size: 12))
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
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.label2)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            library.recordSearchSong(song)
            MusicEngine.shared.play([song], startAt: 0)
        }
    }

    private var idleState: some View {
        let history = library.topSearchWords(12)
        // 词池和心情词会重叠，先顺序去重再取 8 个，否则 ForEach 里 id 重复
        let hot = Array(
            HomeFeeds.hotWords
                .reduce(into: [String]()) { acc, w in
                    if !acc.contains(w) { acc.append(w) }
                }
                .prefix(8)
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if history.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 30))
                            .foregroundStyle(Theme.label3)
                        Text("搜点什么")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.label2)
                        Text("歌名、歌手都行；四个源同时问")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.label3)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 50)
                } else {
                    HStack {
                        Text("最近搜过")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.label2)
                        Spacer()
                        Button {
                            library.clearSearchWords()
                            Haptics.tap()
                        } label: {
                            Text("清空")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.label3)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 14)

                    FlowChips(words: history) { w in
                        router.searchText = w
                        run(w)
                    }
                }

                Text(history.isEmpty ? "可以试试" : "也可以试试")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label2)
                    .padding(.top, 14)

                FlowChips(words: hot) { w in
                    router.searchText = w
                    run(w)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 30))
                .foregroundStyle(Theme.label3)
            Text("没搜到")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.label2)
            Text("换个关键词，或到设置里打开更多音源")
                .font(.system(size: 12))
                .foregroundStyle(Theme.label3)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        Spacer()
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
        page = 1
        hasMore = true
        lastKeyword = key
        if record { library.recordSearch(key) }

        let sources = library.prefs.enabledSources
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
        let sources = library.prefs.enabledSources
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
                        .font(.system(size: 13))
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
