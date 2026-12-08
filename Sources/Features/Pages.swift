import SwiftUI

// M1 之前的页面骨架：结构与原网页三 Tab 对齐，内部功能逐步填充

struct HomeView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SearchEntry()
                    sectionTitle("猜你喜欢")
                    HStack(spacing: 12) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.fill)
                                .frame(height: 132)
                        }
                    }
                    sectionTitle("歌单广场")
                    ForEach(0..<4, id: \.self) { _ in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Theme.fill)
                                .frame(width: 56, height: 56)
                            VStack(alignment: .leading, spacing: 6) {
                                RoundedRectangle(cornerRadius: 4).fill(Theme.fill).frame(height: 12)
                                RoundedRectangle(cornerRadius: 4).fill(Theme.fill).frame(width: 120, height: 10)
                            }
                            Spacer()
                        }
                    }
                }
                .padding(16)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("随身听")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.label)
    }
}

struct SearchEntry: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
            Text("搜索歌曲、歌手、专辑")
                .font(.system(size: 15))
            Spacer()
        }
        .foregroundStyle(Theme.label2)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct RankView: View {
    var body: some View {
        NavigationStack {
            List {
                ForEach(0..<8, id: \.self) { i in
                    HStack(spacing: 12) {
                        Text("\(i + 1)")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(i < 3 ? Theme.tint : Theme.label3)
                            .frame(width: 22)
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.fill)
                            .frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 5) {
                            RoundedRectangle(cornerRadius: 4).fill(Theme.fill).frame(width: 160, height: 12)
                            RoundedRectangle(cornerRadius: 4).fill(Theme.fill).frame(width: 90, height: 10)
                        }
                        Spacer()
                    }
                    .listRowBackground(Theme.bg)
                }
            }
            .listStyle(.plain)
            .navigationTitle("排行榜")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}

struct MineView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("我的收藏", systemImage: "heart.fill")
                    Label("最近播放", systemImage: "clock.arrow.circlepath")
                    Label("本地下载", systemImage: "arrow.down.circle.fill")
                }
                Section {
                    Label("设置", systemImage: "gearshape.fill")
                    Label("关于随身听", systemImage: "info.circle.fill")
                }
            }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}
