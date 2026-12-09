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

    @FocusState private var focused: Bool
    @ObservedObject private var library = Library.shared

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
        }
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
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder
    private var idleState: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 30))
                .foregroundStyle(Theme.label3)
            Text("搜点什么")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.label2)
            Text("歌名、歌手都行；两个源同时问")
                .font(.system(size: 12))
                .foregroundStyle(Theme.label3)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        Spacer()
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
        focused = false
        searching = true
        searched = true
        if record { library.recordSearch(key) }

        let sources = library.prefs.enabledSources
        Task {
            let list = await SourceRegistry.search(key, sources: sources)
            await MainActor.run {
                results = list
                searching = false
            }
        }
    }
}
