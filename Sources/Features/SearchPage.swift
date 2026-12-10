import SwiftUI

// MARK: - 搜索页
//
// iOS 26 的 TabBar 最小化后，只会保留「当前 tab」和「带 .search 角色的 tab」。
// 苹果的 Music 就是靠一个搜索标签占住右边那个圆钮的，所以我们补这一页——
// 既是补上一个独立的搜索入口，也让收起态的右侧不至于空着。
//
// 用 role: .search 创建这个 Tab，系统会自己给它放大镜样式。

struct SearchPage: View {
    @State private var query = ""
    @State private var results: [Song] = []
    @State private var searching = false
    @State private var searched = false
    @State private var debounce: Task<Void, Never>?
    // 分页与并发控制：这两个原来只有首页那套搜索有，
    // 搜索框收到底部标签之后要一并带过来，否则结果只能看到第一批。
    @State private var page = 1
    @State private var hasMore = true
    @State private var loadingMore = false
    @State private var lastKeyword = ""
    @State private var searchTask: Task<Void, Never>?

    @FocusState private var focused: Bool
    @ObservedObject private var library = Library.shared
    @ObservedObject private var router = AppRouter.shared
    /// 已经消费过的种子词。首页连着点两个胶囊时，同一个词不能重复消费
    @State private var consumedSeed = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar

                if searching {
                    ProgressView()
                        .padding(.top, 60)
                    Spacer()
                } else if searched && results.isEmpty {
                    emptyState
                } else if results.isEmpty {
                    idleState
                } else {
                    resultList
                }
            }
            .background(Theme.bg)
            .navigationBarHidden(true)
            .onAppear { consumeSeed() }
            .onChange(of: router.searchSeed) { _, _ in consumeSeed() }
            .onChange(of: router.tab) { _, _ in consumeSeed() }
        }
    }

    /// 首页把关键词交过来（并已切到本 tab）就自动搜一次
    private func consumeSeed() {
        let seed = router.searchSeed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !seed.isEmpty, seed != consumedSeed else { return }
        consumedSeed = seed
        query = seed
        run(seed)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.label3)

                TextField("艺人、歌曲、歌词以及更多内容", text: $query)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.label)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { run(query) }
                    .onChange(of: query) { _, value in
                        debounce?.cancel()
                        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard key.count >= 2 else { return }
                        debounce = Task {
                            try? await Task.sleep(nanoseconds: 700_000_000)
                            guard !Task.isCancelled else { return }
                            await MainActor.run { run(key, record: false) }
                        }
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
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
                run(query)
            } label: {
                Image(systemName: "arrow.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.tint))
            }
            .buttonStyle(.plain)
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var resultList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.element.id) { pair in
                    SongRow(song: pair.element, index: pair.offset) {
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
                        query = w
                        run(w)
                    }
                }

                Text(history.isEmpty ? "可以试试" : "也可以试试")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.label2)
                    .padding(.top, 14)

                FlowChips(words: hot) { w in
                    query = w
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
