import Foundation

// MARK: - 榜单
//
// 网页版「排行榜」页是「榜单纯列表 → 点进去看歌」，不是把所有平台的歌混成一个列表。
// 这里照做：QQ 巅峰榜用 c.y.qq.com 的 topList 接口（免登录、直接回 songlist），
// 网易云用 playlist detail。两个接口都不用签名，最省事。

struct ChartInfo: Identifiable, Hashable {
    let id: String        // "qq:26" / "ne:3778678"
    let name: String
    let desc: String
    let plat: String      // qq / ne
}

enum Charts {

    // MARK: 元数据（照抄网页版文案）

    static let qq: [ChartInfo] = [
        .init(id: "qq:26", name: "热歌榜", desc: "巅峰榜 · 全站热度 · 每日更新", plat: "qq"),
        .init(id: "qq:62", name: "飙升榜", desc: "巅峰榜 · 涨得最快 · 每日更新", plat: "qq"),
        .init(id: "qq:27", name: "新歌榜", desc: "巅峰榜 · 每日上新 · 每日更新", plat: "qq"),
        .init(id: "qq:60", name: "抖音热歌榜", desc: "短视频热歌 · 抖音热门 BGM · 每周更新", plat: "qq"),
        .init(id: "qq:4", name: "流行指数榜", desc: "巅峰榜 · 流行风向 · 每日更新", plat: "qq"),
        .init(id: "qq:67", name: "听歌识曲榜", desc: "巅峰榜 · 大家都在搜 · 每日更新", plat: "qq"),
        .init(id: "qq:58", name: "说唱榜", desc: "特色榜 · 中文说唱 · 每周更新", plat: "qq"),
        .init(id: "qq:65", name: "国风热歌榜", desc: "特色榜 · 国风古风 · 每周更新", plat: "qq"),
        .init(id: "qq:64", name: "综艺新歌榜", desc: "特色榜 · 综艺现场 · 每周更新", plat: "qq")
    ]

    static let ne: [ChartInfo] = [
        .init(id: "ne:3778678", name: "热歌榜", desc: "网易云官方 · 每日更新", plat: "ne"),
        .init(id: "ne:19723756", name: "飙升榜", desc: "网易云官方 · 每日更新", plat: "ne"),
        .init(id: "ne:3779629", name: "新歌榜", desc: "网易云官方 · 每日上新", plat: "ne"),
        .init(id: "ne:991319590", name: "中文说唱榜", desc: "网易云说唱", plat: "ne")
    ]

    static func list(_ plat: String) -> [ChartInfo] {
        switch plat {
        case "ne": return ne
        default: return qq
        }
    }

    /// 主页那四张封面卡
    static var featured: [ChartInfo] {
        [qq[0], qq[1], qq[2], qq[3]]
    }

    // MARK: 取歌

    static func songs(_ chart: ChartInfo, offset: Int = 0, limit: Int = 40) async -> [Song] {
        if chart.plat == "ne" { return await netease(chart, offset: offset, limit: limit) }
        return await qq(chart, offset: offset, limit: limit)
    }

    private static func qq(_ chart: ChartInfo, offset: Int, limit: Int) async -> [Song] {
        let topid = chart.id.replacingOccurrences(of: "qq:", with: "")
        let u = "https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg"
            + "?topid=\(topid)&format=json&page=detail&tpl=3&type=top&song_begin=\(offset)&song_num=\(limit)"

        guard let root = try? await HTTP.json(u, referer: "https://y.qq.com/") else { return [] }
        guard let rows = J.arr(J.value(root, "songlist")) else { return [] }

        var out: [Song] = []
        for row in rows {
            guard let d = J.dict(J.value(row, "data")) else { continue }
            let mid = J.string(d["songmid"])
            guard !mid.isEmpty else { continue }

            let singers = (J.arr(d["singer"]) ?? [])
                .compactMap { J.dict($0) }
                .map { Entities.decode(J.string($0["name"])) }
                .filter { !$0.isEmpty }

            let albummid = J.string(d["albummid"])
            out.append(Song(
                id: mid,
                name: Entities.decode(J.string(d["songname"])),
                artist: singers.joined(separator: "/"),
                album: Entities.decode(J.string(d["albumname"])),
                cover: albummid.isEmpty ? "" : "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albummid).jpg",
                duration: J.double(d["interval"]),
                source: SourceID.qq
            ))
        }
        return out
    }

    private static func netease(_ chart: ChartInfo, offset: Int, limit: Int) async -> [Song] {
        let pid = chart.id.replacingOccurrences(of: "ne:", with: "")
        // 这个接口只认「取多少」，不认起点，所以一次多拿点再自己切
        let want = min(offset + limit, 200)
        let u = "https://music.163.com/api/v6/playlist/detail?id=\(pid)&n=\(want)&s=0"

        guard let root = try? await HTTP.json(u, referer: "https://music.163.com/") else { return [] }
        guard let tracks = J.arr(J.value(root, "playlist.tracks")) else { return [] }

        var out: [Song] = []
        let slice = tracks.dropFirst(offset).prefix(limit)
        for t in slice {
            guard let d = J.dict(t) else { continue }
            let sid = J.string(d["id"])
            guard !sid.isEmpty else { continue }

            let artists = (J.arr(d["ar"]) ?? [])
                .compactMap { J.dict($0) }
                .map { Entities.decode(J.string($0["name"])) }
                .filter { !$0.isEmpty }

            out.append(Song(
                id: sid,
                name: Entities.decode(J.string(d["name"])),
                artist: artists.joined(separator: "/"),
                album: Entities.decode(J.string(J.value(d, "al.name"))),
                cover: J.string(J.value(d, "al.picUrl")),
                duration: J.double(d["dt"]) / 1000.0,
                source: SourceID.netease
            ))
        }
        return out
    }
}
