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
    let plat: String      // qq / ne / kg / ap
}

/// 推荐歌单（网易云人工歌单流）。跟「榜单」是两回事：
/// 榜单是编辑维护的固定 Top N，歌单是主题化的合辑，带播放量和推荐语。
struct CuratedPlaylist: Identifiable, Hashable {
    let id: String
    let name: String
    let desc: String
    let cover: String
    let playCount: Int
    let creator: String

    /// 34.1 万 / 1.2 亿
    var playText: String {
        if playCount >= 100_000_000 { return String(format: "%.1f亿", Double(playCount) / 100_000_000) }
        if playCount >= 10_000 { return String(format: "%.1f万", Double(playCount) / 10_000) }
        if playCount > 0 { return "\(playCount)" }
        return ""
    }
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
        .init(id: "ne:2884035", name: "原创榜", desc: "网易云原创", plat: "ne"),
        .init(id: "ne:1978921795", name: "电音榜", desc: "网易云电音", plat: "ne"),
        .init(id: "ne:991319590", name: "中文说唱榜", desc: "网易云说唱", plat: "ne"),
        .init(id: "ne:5059642708", name: "国风榜", desc: "网易云国风", plat: "ne"),
        .init(id: "ne:2809513713", name: "欧美热歌榜", desc: "网易云欧美", plat: "ne"),
        .init(id: "ne:5059644681", name: "日语榜", desc: "网易云日语", plat: "ne"),
        .init(id: "ne:745956260", name: "韩语榜", desc: "网易云韩语", plat: "ne"),
        .init(id: "ne:5059661515", name: "民谣榜", desc: "网易云民谣", plat: "ne"),
        .init(id: "ne:71384707", name: "古典榜", desc: "网易云古典", plat: "ne")
    ]

    /// 酷我：kbangserver 直连，回 musiclist + 榜单图
    static let kw: [ChartInfo] = [
        .init(id: "kw:16", name: "热歌榜", desc: "酷我 · 全站热歌", plat: "kw"),
        .init(id: "kw:93", name: "飙升榜", desc: "酷我 · 涨得最快", plat: "kw"),
        .init(id: "kw:17", name: "新歌榜", desc: "酷我 · 每日上新", plat: "kw"),
        .init(id: "kw:62", name: "华语榜", desc: "酷我 · 华语", plat: "kw"),
        .init(id: "kw:187", name: "流行趋势榜", desc: "酷我 · 流行风向", plat: "kw"),
        .init(id: "kw:26", name: "经典榜", desc: "酷我 · 经典老歌", plat: "kw"),
        .init(id: "kw:145", name: "畅销榜", desc: "酷我 · 畅销", plat: "kw"),
        .init(id: "kw:12", name: "Billboard Hot 100", desc: "酷我 · 公告牌", plat: "kw")
    ]

    /// 酷狗用 m.kugou.com 的 rank/info，免签名直出；rankid 是实测拉下来的
    static let kg: [ChartInfo] = [
        .init(id: "kg:8888", name: "TOP500", desc: "酷狗 · 全站总榜 · 每日更新", plat: "kg"),
        .init(id: "kg:6666", name: "飙升榜", desc: "酷狗 · 涨得最快", plat: "kg"),
        .init(id: "kg:74534", name: "新歌榜", desc: "酷狗 · 每日上新", plat: "kg"),
        .init(id: "kg:31308", name: "内地榜", desc: "酷狗 · 华语内地", plat: "kg"),
        .init(id: "kg:82831", name: "网络热歌榜", desc: "酷狗 · 全网热歌", plat: "kg"),
        .init(id: "kg:52144", name: "短视频热歌榜", desc: "酷狗 · 短视频 BGM", plat: "kg"),
        .init(id: "kg:51341", name: "民谣榜", desc: "酷狗 · 民谣", plat: "kg"),
        .init(id: "kg:59896", name: "摇滚榜", desc: "酷狗 · 摇滚", plat: "kg"),
        .init(id: "kg:33160", name: "电音榜", desc: "酷狗 · 电音", plat: "kg"),
        .init(id: "kg:24971", name: "DJ热歌榜", desc: "酷狗 · DJ", plat: "kg"),
        .init(id: "kg:80025", name: "国乐榜", desc: "酷狗 · 国风器乐", plat: "kg"),
        .init(id: "kg:85897", name: "国潮音乐榜", desc: "酷狗 · 国潮", plat: "kg"),
        .init(id: "kg:59900", name: "纯音乐榜", desc: "酷狗 · 纯音乐", plat: "kg"),
        .init(id: "kg:100530", name: "视频号热歌榜", desc: "酷狗 · 视频号", plat: "kg")
    ]

    /// Apple Music：iTunes RSS，免授权、免签名，直接就是 JSON
    static let ap: [ChartInfo] = [
        .init(id: "ap:cn", name: "大陆热门歌曲", desc: "Apple Music · 官方日榜", plat: "ap"),
        .init(id: "ap:tw", name: "台湾热门歌曲", desc: "Apple Music · 港台华语", plat: "ap"),
        .init(id: "ap:hk", name: "香港热门歌曲", desc: "Apple Music · 粤语港乐", plat: "ap"),
        .init(id: "ap:jp", name: "日本热门歌曲", desc: "Apple Music · 日系", plat: "ap"),
        .init(id: "ap:kr", name: "韩国热门歌曲", desc: "Apple Music · 韩流", plat: "ap"),
        .init(id: "ap:us", name: "美国热门歌曲", desc: "Apple Music · 欧美", plat: "ap"),
        .init(id: "ap:gb", name: "英国热门歌曲", desc: "Apple Music · 英伦", plat: "ap"),
        .init(id: "ap:de", name: "德国热门歌曲", desc: "Apple Music · 德语区", plat: "ap"),
        .init(id: "ap:fr", name: "法国热门歌曲", desc: "Apple Music · 法语区", plat: "ap"),
        .init(id: "ap:ca", name: "加拿大热门歌曲", desc: "Apple Music · 加区", plat: "ap"),
        .init(id: "ap:au", name: "澳大利亚热门歌曲", desc: "Apple Music · 澳新", plat: "ap"),
        .init(id: "ap:it", name: "意大利热门歌曲", desc: "Apple Music · 意区", plat: "ap"),
        .init(id: "ap:es", name: "西班牙热门歌曲", desc: "Apple Music · 西语区", plat: "ap"),
        .init(id: "ap:sg", name: "新加坡热门歌曲", desc: "Apple Music · 新马", plat: "ap")
    ]

    static func list(_ plat: String) -> [ChartInfo] {
        switch plat {
        case "ne": return ne
        case "kg": return kg
        case "ap": return ap
        case "kw": return kw
        default: return qq
        }
    }

    // MARK: 推荐歌单
    //
    // 之前这块是假的：拿的是网易云「排行榜」那批 playlist id（3778678 热歌榜…），
    // 所以主页上「推荐歌单」和「排行榜」点进去是同一批歌，怪不得看着没区别。
    //
    // 现在换成网易云真正的人工歌单流（/api/personalized/playlist）：
    // 每条都带封面、播放量、编辑推荐语，跟 QQ/网易客户端首页那排是一个东西。

    private static var playlistCache: (items: [CuratedPlaylist], at: Date)?

    static func playlists(limit: Int = 12) async -> [CuratedPlaylist] {
        if let c = playlistCache, Date().timeIntervalSince(c.at) < 600, !c.items.isEmpty {
            return c.items
        }
        guard let root = try? await HTTP.json(
            "https://music.163.com/api/personalized/playlist?limit=\(limit)",
            referer: "https://music.163.com/"
        ), let rows = J.arr(J.value(root, "result")) else {
            return playlistCache?.items ?? []
        }

        var out: [CuratedPlaylist] = []
        for row in rows {
            guard let d = J.dict(row) else { continue }
            let id = J.string(d["id"])
            guard !id.isEmpty else { continue }

            let name = Entities.decode(J.string(d["name"]))
            let copy = Entities.decode(J.string(d["copywriter"]))
            let creator = J.string(J.value(d, "creator.nickname"))
            let cover = CoverURL.normalize(J.string(d["coverImgUrl"]))
            guard !name.isEmpty, !cover.isEmpty else { continue }

            out.append(CuratedPlaylist(
                id: id,
                name: name,
                desc: copy.isEmpty ? (creator.isEmpty ? "网易云精选" : creator) : copy,
                cover: cover,
                playCount: J.int(d["playCount"]),
                creator: creator
            ))
        }
        if !out.isEmpty { playlistCache = (out, Date()) }
        return out.isEmpty ? (playlistCache?.items ?? []) : out
    }

    static func playlistTracks(_ id: String, limit: Int = 200) async -> [Song] {
        await neteaseId(id, offset: 0, limit: limit)
    }

    // MARK: 榜单封面

    private static var coverCache: [String: String] = [:]
    /// 首页/榜单页会同时发起十几个封面请求，裸字典并发写会直接崩
    private static let coverLock = NSLock()

    private static func cachedCover(_ id: String) -> String? {
        coverLock.lock(); defer { coverLock.unlock() }
        return coverCache[id]
    }

    private static func storeCover(_ id: String, _ url: String) {
        coverLock.lock(); coverCache[id] = url; coverLock.unlock()
    }

    /// 榜单自己的官方封面。三个平台各有字段：
    /// QQ = topinfo.pic，网易 = playlist.coverImgUrl，酷狗 = info.imgurl
    static func cover(_ chart: ChartInfo) async -> String? {
        if let hit = cachedCover(chart.id), !hit.isEmpty { return hit }

        var url = ""
        switch chart.plat {
        case "ne":
            let pid = chart.id.replacingOccurrences(of: "ne:", with: "")
            if let root = try? await HTTP.json("https://music.163.com/api/v6/playlist/detail?id=\(pid)&n=1&s=0",
                                               referer: "https://music.163.com/") {
                url = J.string(J.value(root, "playlist.coverImgUrl"))
            }
        case "kg":
            let rid = chart.id.replacingOccurrences(of: "kg:", with: "")
            if let root = try? await HTTP.json("https://m.kugou.com/rank/info/?rankid=\(rid)&page=1&json=true",
                                               referer: "https://m.kugou.com/") {
                // imgurl 是「模版地址」，里面带 {size} 占位符，不换成具体尺寸就是 404
                let raw = J.string(J.value(root, "info.imgurl"))
                url = raw.isEmpty ? J.string(J.value(root, "info.img_cover")) : raw
            }
        case "kw":
            let bid = chart.id.replacingOccurrences(of: "kw:", with: "")
            let ku = "https://kbangserver.kuwo.cn/ksong.s?from=pc&fmt=json&pn=0&rn=1&type=bang&data=content&id=\(bid)"
            if let root = try? await HTTP.json(ku, referer: "https://www.kuwo.cn/") {
                url = J.string(J.value(root, "pic"))
            }
        case "ap":
            let cc = chart.id.replacingOccurrences(of: "ap:", with: "")
            let au = "https://rss.marketingtools.apple.com/api/v2/\(cc)/music/most-played/1/songs.json"
            if let root = try? await HTTP.json(au) {
                url = J.string(J.value(root, "feed.results.0.artworkUrl100"))
                url = url.replacingOccurrences(of: "100x100", with: "300x300")
            }
        default:
            let topid = chart.id.replacingOccurrences(of: "qq:", with: "")
            let u = "https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg"
                + "?topid=\(topid)&format=json&page=detail&tpl=3&type=top&song_begin=0&song_num=1"
            if let root = try? await HTTP.json(u, referer: "https://y.qq.com/") {
                // pic 有时候是空的（不同榜返回的字段不一样），按优先级兜底
                for key in ["topinfo.pic", "topinfo.pic_v12", "topinfo.MacListPicUrl", "topinfo.headPic_v12"] {
                    let s = J.string(J.value(root, key))
                    if s.hasPrefix("http") { url = s; break }
                }
            }
        }

        // 酷狗的 {size} 模版、部分图床返回的 http 地址、以及带中文的路径，
        // 统一交给 CoverURL 归一（少了任何一步都是「一片灰块」）
        url = CoverURL.normalize(url)
        if !url.isEmpty { storeCover(chart.id, url) }
        return url.isEmpty ? nil : url
    }

    /// 榜单卡的「脸面」。
    ///
    /// 四个平台自己的榜单图基本都是**只有字的宣传图**（网易「热歌榜」三个大字、
    /// 酷我那张 au_16_30.jpg 也是），一屏摆开看着就像一排文字海报，
    /// 跟「歌单」完全分不出来。所以这里优先用榜单第一首歌的专辑封面，
    /// 拿不到再退回官方榜单图——至少是一张真正的唱片图。
    private static var artCache: [String: String] = [:]
    private static let artLock = NSLock()

    static func cardArt(_ chart: ChartInfo) async -> String? {
        artLock.lock()
        let hit = artCache[chart.id]
        artLock.unlock()
        if let hit, !hit.isEmpty { return hit }

        let first = await songs(chart, offset: 0, limit: 1)
        if let c = first.first?.cover, !c.isEmpty {
            let fixed = CoverURL.normalize(c)
            artLock.lock(); artCache[chart.id] = fixed; artLock.unlock()
            return fixed
        }
        return await coverWithFallback(chart)
    }

    /// 榜单封面的第二来源：接口没给图时，退到它第一首歌的专辑图。
    /// 这条路几乎不会空——歌单里每首歌都带封面。
    static func coverWithFallback(_ chart: ChartInfo) async -> String? {
        if let u = await cover(chart), !u.isEmpty { return u }
        let first = await songs(chart, offset: 0, limit: 1)
        if let c = first.first?.cover, !c.isEmpty {
            let fixed = CoverURL.normalize(c)
            storeCover(chart.id, fixed)
            return fixed
        }
        return nil
    }

    /// 首页一进来就把几张卡的图预热掉，别等滚动到才一次打七八个接口
    static func prefetchCovers(_ charts: [ChartInfo]) {
        Task {
            await withTaskGroup(of: Void.self) { group in
                for c in charts {
                    group.addTask { _ = await cardArt(c) }
                }
            }
        }
    }

    /// 主页那四张封面卡
    static var featured: [ChartInfo] {
        [qq[0], qq[1], qq[2], qq[3]]
    }

    // MARK: 取歌

    /// 榜单歌曲缓存：10 分钟。以前每次进入都重新请求，来回切榜会一直打接口。
    private static var songsCache: [String: (songs: [Song], at: Date)] = [:]
    private static let songsLock = NSLock()

    static func songs(_ chart: ChartInfo, offset: Int = 0, limit: Int = 40) async -> [Song] {
        let key = "\(chart.id)#\(offset)#\(limit)"

        songsLock.lock()
        let hit = songsCache[key]
        songsLock.unlock()
        if let hit, Date().timeIntervalSince(hit.at) < 600, !hit.songs.isEmpty {
            return hit.songs
        }

        let fresh = await fetchSongs(chart, offset: offset, limit: limit)
        if !fresh.isEmpty {
            songsLock.lock()
            songsCache[key] = (fresh, Date())
            songsLock.unlock()
            // 顺手用它第一首歌的专辑图给这张榜单卡垫底：
            // 榜单接口哪天不回图了，卡片也不至于变成一块纯渐变
            if offset == 0, let c = fresh.first?.cover, !c.isEmpty, cachedCover(chart.id) == nil {
                storeCover(chart.id, CoverURL.normalize(c))
            }
        }
        return fresh
    }

    private static func fetchSongs(_ chart: ChartInfo, offset: Int, limit: Int) async -> [Song] {
        if chart.plat == "ne" {
            let pid = chart.id.replacingOccurrences(of: "ne:", with: "")
            return await neteaseId(pid, offset: offset, limit: limit)
        }
        if chart.plat == "kg" { return await kugou(chart, offset: offset, limit: limit) }
        if chart.plat == "ap" { return await apple(chart, limit: limit) }
        if chart.plat == "kw" { return await kuwoBang(chart, limit: limit) }
        return await qq(chart, offset: offset, limit: limit)
    }

    /// 酷我榜单：kbangserver 免签直连，一次给 50 条，不分页
    private static func kuwoBang(_ chart: ChartInfo, limit: Int) async -> [Song] {
        let bid = chart.id.replacingOccurrences(of: "kw:", with: "")
        let u = "https://kbangserver.kuwo.cn/ksong.s?from=pc&fmt=json&pn=0&rn=\(min(limit, 50))"
            + "&type=bang&data=content&id=\(bid)"

        guard let root = try? await HTTP.json(u, referer: "https://www.kuwo.cn/") else { return [] }
        guard let rows = J.arr(J.value(root, "musiclist")) else { return [] }

        var out: [Song] = []
        for row in rows {
            guard let d = J.dict(row) else { continue }
            let rid = J.string(d["id"]).isEmpty ? J.string(d["rid"]) : J.string(d["id"])
            guard !rid.isEmpty else { continue }

            var pic = J.string(d["pic"])
            if pic.isEmpty { pic = J.string(J.value(root, "pic")) }
            pic = CoverURL.normalize(pic)

            out.append(Song(
                id: rid,
                name: Entities.decode(J.string(d["name"])),
                artist: Entities.decode(J.string(d["artist"])),
                album: Entities.decode(J.string(d["album"])),
                cover: pic,
                duration: J.double(d["duration"]),
                source: SourceID.kuwo
            ))
        }
        return out
    }

    /// Apple Music 官方日榜：iTunes RSS，一次给 100 首，不分页
    private static func apple(_ chart: ChartInfo, limit: Int) async -> [Song] {
        let cc = chart.id.replacingOccurrences(of: "ap:", with: "")
        let u = "https://rss.marketingtools.apple.com/api/v2/\(cc)/music/most-played/\(min(limit, 100))/songs.json"

        guard let root = try? await HTTP.json(u) else { return [] }
        guard let rows = J.arr(J.value(root, "feed.results")) else { return [] }

        var out: [Song] = []
        for row in rows {
            guard let d = J.dict(row) else { continue }
            let sid = J.string(d["id"])
            guard !sid.isEmpty else { continue }

            var cover = J.string(d["artworkUrl100"])
            cover = CoverURL.normalize(cover.replacingOccurrences(of: "100x100", with: "300x300"))

            out.append(Song(
                id: sid,
                name: Entities.decode(J.string(d["name"])),
                artist: Entities.decode(J.string(d["artistName"])),
                album: Entities.decode(J.string(d["collectionName"])),
                cover: cover,
                duration: 0,
                source: SourceID.apple
            ))
        }
        return out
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
                cover: albummid.isEmpty ? "" : CoverURL.normalize("https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albummid).jpg"),
                duration: J.double(d["interval"]),
                source: SourceID.qq
            ))
        }
        return out
    }

    /// 网易云歌单/榜单通用：传入 playlist id
    private static func neteaseId(_ pid: String, offset: Int, limit: Int) async -> [Song] {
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
                cover: CoverURL.normalize(J.string(J.value(d, "al.picUrl"))),
                duration: J.double(d["dt"]) / 1000.0,
                source: SourceID.netease
            ))
        }
        return out
    }

    /// 酷狗：m.kugou.com 的 rank/info 免签名直出，分页用 page（每页 30 条）。
    /// filename 是「歌手 - 歌名」，拆一下；hash 当 id，取址时靠按名重搜。
    private static func kugou(_ chart: ChartInfo, offset: Int, limit: Int) async -> [Song] {
        let rid = chart.id.replacingOccurrences(of: "kg:", with: "")
        let page = offset / 30 + 1
        let u = "https://m.kugou.com/rank/info/?rankid=\(rid)&page=\(page)&json=true"

        guard let root = try? await HTTP.json(u, referer: "https://m.kugou.com/") else { return [] }
        guard let rows = J.arr(J.value(root, "songs.list")) else { return [] }

        var out: [Song] = []
        // 同一页里再从 offset 起点切一次，保证翻页对得上
        let skip = offset % 30
        for row in rows.dropFirst(skip).prefix(limit) {
            guard let d = J.dict(row) else { continue }
            let hash = J.string(d["hash"])
            guard !hash.isEmpty else { continue }

            let file = J.string(d["filename"])
            var singer = Entities.decode(J.string(d["singername"]))
            var name = file
            if let r = file.range(of: " - ") {
                singer = String(file[..<r.lowerBound])
                name = String(file[r.upperBound...])
            }

            // 酷狗给的封面模板里带 {size} 占位，换成 240 就是可用地址
            let tpl = J.string(d["album_sizable_cover"])
            let cover = CoverURL.normalize(tpl)

            out.append(Song(
                id: hash,
                name: name.trimmingCharacters(in: .whitespaces),
                artist: singer.trimmingCharacters(in: .whitespaces),
                album: J.string(d["albumname"]),
                cover: cover,
                duration: J.double(d["duration"]),
                source: SourceID.kugou
            ))
        }
        return out
    }
}
