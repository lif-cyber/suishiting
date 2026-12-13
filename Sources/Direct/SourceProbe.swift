import Foundation

// MARK: - 音源探测
//
// 设置页「音源」里那个「测一下」用它。
// 一定要关掉兜底（useFallback: false），否则咪咕和聚合站会把失败的源伪装成好的。
//
// 2026-12-13：补「只解链的源」判定。像星海那种脚本没有 search 规则、只声明能解酷狗 hash，
// 以前拿「晴天」去搜必然为空，界面永远显示「不通」，其实取链是好的。
// 这类源改成拿固定样本直接跑一次 resolve，测的是「能不能真的给出地址」。

enum SourceProbe {
    struct Result {
        var ok: Bool
        var count: Int
        var ms: Int
        /// 只解链的源不是「几条歌」，文案要另写
        var label: String?

        var text: String {
            if let label { return label }
            if !ok { return "不通" }
            return "\(count) 条 · \(ms)ms"
        }
    }

    /// 各平台的固定样本：id 就是脚本里 {{id}} 会拿到的东西
    private static func sample(for plat: String) -> Song? {
        switch plat {
        case "kugou":
            return Song(id: "b3a52a7a958bf0aed0ebfba2e9a818b7", name: "晴天", artist: "周杰伦",
                        album: "", cover: "", duration: 0, source: SourceID.kugou, url: "")
        case "qq":
            return Song(id: "0039MnYb0qxYhV", name: "晴天", artist: "周杰伦",
                        album: "", cover: "", duration: 0, source: SourceID.qq, url: "")
        case "netease":
            return Song(id: "2668397359", name: "晴天", artist: "周杰伦",
                        album: "", cover: "", duration: 0, source: SourceID.netease, url: "")
        case "kuwo":
            return Song(id: "228627", name: "晴天", artist: "周杰伦",
                        album: "", cover: "", duration: 0, source: SourceID.kuwo, url: "")
        default:
            return nil
        }
    }

    static func check(_ id: String, keyword: String = "晴天") async -> Result {
        // 先看是不是「只解链」的脚本
        if let spec = await MainActor.run(body: { RemoteSources.shared.source(id) }) {
            if spec.search == nil, let res = spec.resolve {
                let plat = spec.plats.first(where: { sample(for: $0) != nil })
                    ?? spec.plats.first ?? ""
                guard let song = sample(for: plat) else {
                    return Result(ok: true, count: 0, ms: 0, label: "只解链")
                }
                let t0 = Date()
                if let link = try? await RemoteRunner.resolve(song, spec: res), !link.isEmpty {
                    let ms = Int(Date().timeIntervalSince(t0) * 1000)
                    return Result(ok: true, count: 1, ms: ms, label: "可用 · \(ms)ms")
                }
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                return Result(ok: false, count: 0, ms: ms, label: "取链失败 · \(ms)ms")
            }
        }

        let t0 = Date()
        let list = await SourceRegistry.search(keyword, sources: [id], useFallback: false)
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        return Result(ok: !list.isEmpty, count: list.count, ms: ms)
    }
}
