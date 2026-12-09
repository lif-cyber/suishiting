import Foundation

// MARK: - 音源探测
//
// 设置页「音源」里那个「测一下」用它。
// 一定要关掉兜底（useFallback: false），否则咪咕和聚合站会把失败的源伪装成好的。

enum SourceProbe {
    struct Result {
        var ok: Bool
        var count: Int
        var ms: Int

        var text: String {
            if !ok { return "不通" }
            return "\(count) 条 · \(ms)ms"
        }
    }

    static func check(_ id: String, keyword: String = "晴天") async -> Result {
        let t0 = Date()
        let list = await SourceRegistry.search(keyword, sources: [id], useFallback: false)
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        return Result(ok: !list.isEmpty, count: list.count, ms: ms)
    }
}
