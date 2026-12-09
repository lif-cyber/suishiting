import SwiftUI

// MARK: - 诊断页
//
// 目的很朴素：让你自己能看见「为什么这首没声」。
// 以前只能靠回忆跟我说「又不能听了」，我在这边猜；现在页面上一目了然——
// 哪个源成功率掉下来了、最近失败的是哪几首、报的什么错。
// 右上角能直接把报告分享出来（复制/存文件/发微信都行）。

struct DiagnosticsView: View {
    @ObservedObject private var diag = Diag.shared
    @Environment(\.dismiss) private var dismiss

    @State private var confirmClear = false

    private var stats: [SourceStat] { diag.stats() }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    summaryCard

                    if stats.isEmpty {
                        emptyCard
                    } else {
                        statsCard
                    }

                    if !diag.failures.isEmpty {
                        failuresCard
                    }

                    if !diag.events.isEmpty {
                        recentCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(Theme.bg)
            .navigationTitle("诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    ShareLink(item: diag.reportText()) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .disabled(diag.events.isEmpty)
                }
            }
            .confirmationDialog("清空全部诊断记录？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空", role: .destructive) { diag.clear() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删本地记录，不影响收藏和歌单。")
            }
        }
    }

    // MARK: 卡片

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("这段时间发生了什么")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.label)

            HStack(spacing: 18) {
                metric("\(diag.events.count)", "条记录")
                metric("\(diag.failures.count)", "次失败")
                metric("\(stats.count)", "个音源")
            }

            Text("每次搜索和取址都会记一条，滚动保留最近 300 条。记录只是旁路，写失败不影响播放。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.label3)
                .fixedSize(horizontal: false, vertical: true)

            Button(role: .destructive) {
                confirmClear = true
            } label: {
                Text("清空记录")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.tint)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 28))
                .foregroundStyle(Theme.label3)
            Text("还没有记录")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.label2)
            Text("回主页搜一次歌，或者放一首，这里就有数据了")
                .font(.system(size: 12))
                .foregroundStyle(Theme.label3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("各源表现 · 近 24 小时")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.label)

            ForEach(stats) { s in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(sourceName(s.source))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.label)

                        Text("\(s.ok) 成 / \(s.fail) 败")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.label3)

                        Spacer(minLength: 0)

                        Text("\(Int((s.rate * 100).rounded()))% · \(s.avgMs)ms")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(s.rate < 0.5 ? Theme.tint : Theme.label2)
                    }

                    // 成功率条：低于一半就用品牌红，一眼能看出哪个源废了
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.fill)
                            Capsule()
                                .fill(s.rate < 0.5 ? Theme.tint : Theme.blue)
                                .frame(width: geo.size.width * max(0.02, s.rate))
                        }
                    }
                    .frame(height: 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var failuresCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近失败")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.label)

            ForEach(diag.failures.prefix(12)) { e in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(sourceName(e.source))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.tint)
                        Text(opName(e.op))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.label3)
                        Spacer(minLength: 0)
                        Text(timeText(e.at))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(Theme.label3)
                    }
                    Text(e.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.label2)
                        .lineLimit(2)
                }
                .padding(.vertical, 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近记录")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.label)

            ForEach(Array(diag.events.suffix(25).reversed())) { e in
                HStack(spacing: 6) {
                    Circle()
                        .fill(e.ok ? Theme.blue : Theme.tint)
                        .frame(width: 5, height: 5)
                    Text(sourceName(e.source))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.label2)
                        .frame(width: 52, alignment: .leading)
                    Text(e.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.label3)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(e.ms)ms")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(Theme.label3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: 零件

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 19, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.label)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Theme.label3)
        }
    }

    private func sourceName(_ id: String) -> String {
        switch id {
        case SourceID.kuwo: return "酷我"
        case SourceID.netease: return "网易云"
        case SourceID.qq: return "QQ音乐"
        case SourceID.kugou: return "酷狗"
        case SourceID.migu: return "咪咕"
        default: return id
        }
    }

    private func opName(_ op: String) -> String {
        switch op {
        case "search": return "搜索"
        case "resolve": return "取址"
        default: return op
        }
    }

    private func timeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }
}
