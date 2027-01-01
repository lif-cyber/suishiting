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

/// 推荐歌单。跟「榜单」是两回事：榜单是编辑维护的固定 Top N，
/// 歌单是主题化的合辑，带播放量和推荐语。
///
/// `plat` 必须留着：四个平台的歌单 id 空间是重叠的（都有 3170369961 这种数字），
/// 取歌时得知道该问哪一家。
struct CuratedPlaylist: Identifiable, Hashable, Codable {
    let plat: String      // ne / qq / kg / kw
    let key: String       // 平台自己的歌单 id
    let name: String
    let desc: String
    let cover: String
    let playCount: Int
    let creator: String

    var id: String { "\(plat):\(key)" }

    var platName: String {
        switch plat {
        case "qq": return "QQ音乐"
        case "kg": return "酷狗"
        case "kw": return "酷我"
        default: return "网易云"
        }
    }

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
    // 以前这块只问网易一家。问题是实打实的：手机走的是运营商出口 IP，
    // 网易 personalized 接口对这类 IP 经常直接回空（或者 460），
    // 于是整块变成「歌单没取到，点这里重试」——点几次也没用，因为源只有一个。
    //
    // 现在四家并发问：网易 / QQ / 酷狗 / 酷我。谁回来都能出内容，
    // 结果按平台轮流插进列表，保证一屏里能看到不同平台的歌单。
    // 单源 12 秒超时，挂掉的接口不能拖住整块。

/// 落盘用的载体：内存里是元组，磁盘上得是 Codable，所以单独包一层
    private struct PlaylistCacheFile: Codable {
        var items: [CuratedPlaylist]
        var at: Date
    }

    private static var playlistCache: (items: [CuratedPlaylist], at: Date)?
    private static let playlistLock = NSLock()
    /// 「换一批」的翻页游标：每家一次多取几页量，按游标轮转窗口切片，
    /// 否则每次 force 都拿各平台第 0~7 条，内容一模一样，点了当然“没反应”
    private static var playlistPage = 0

    static func playlists(limit: Int = 12, force: Bool = false) async -> [CuratedPlaylist] {
        playlistLock.lock()
        if playlistCache == nil,
           let f = Store.load(PlaylistCacheFile.self, "playlists.json"), !f.items.isEmpty {
            // 冷启动内存是空的，先把上次的落盘结果顶上来：
            // 首页立刻有歌单卡可点，后台照常刷新。只有超过 12 小时才丢掉。
            if Date().timeIntervalSince(f.at) < 12 * 3600 {
                playlistCache = (f.items, f.at)
            }
        }
        let cached = playlistCache
        if force { playlistPage &+= 1 }
        let page = playlistPage
        playlistLock.unlock()
        if !force, let c = cached, Date().timeIntervalSince(c.at) < 600, !c.items.isEmpty {
            return c.items
        }

        // 一次多要一点（每家 30 条），后面靠游标切窗口，翻几轮都不会重复
        async let a = nePlaylists(30)
        async let b = qqPlaylists(30)
        async let c2 = kgPlaylists(30)
        async let d = kwPlaylists(30)
        var groups = await [a, b, c2, d]

        // 按游标轮转每个平台的窗口：第 0 批取 [0..]、第 1 批从第 3 条开始……
        groups = groups.map { g in
            guard g.count > 3 else { return g }
            let start = (page * 3) % g.count
            return Array(g[start...]) + Array(g[..<start])
        }

        // 轮流取：第一轮每家出 1 条，第二轮再各出 1 条……
        // 直接拼接的话前 12 条会全是网易，等于又回到「只靠一家」。
        var out: [CuratedPlaylist] = []
        var round = 0
        var progressed = true
        while out.count < limit, progressed {
            progressed = false
            for g in groups where round < g.count {
                out.append(g[round])
                progressed = true
                if out.count >= limit { break }
            }
            round += 1
        }

        // 极端情况：几家都只回同一条，翻页切不出新内容 —— 至少把顺序洗一次，
        // 让「换一批」有可见反馈（首页那张大卡会换封面）
        if let c = cached, !out.isEmpty, out.map(\.id) == c.items.map(\.id) {
            var s = UInt64(page &+ 1) &* 2654435761
            for i in stride(from: out.count - 1, to: 0, by: -1) {
                s = s &* 6364136223846793005 &+ 1442695040888963407
                let j = Int(s >> 33) % (i + 1)
                out.swapAt(i, j)
            }
        }

        if !out.isEmpty {
            playlistLock.lock(); playlistCache = (out, Date()); playlistLock.unlock()
            Store.save(PlaylistCacheFile(items: out, at: Date()), "playlists.json")
            return out
        }
        return cached?.items ?? []
    }

    /// 单个源最多等 12 秒。超时就返回 fallback，不让它拖住其他三家。
    private static func race<T>(_ seconds: Double, _ fallback: T, _ work: @escaping () async -> T) async -> T {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            var result = fallback
            for await r in group {
                if let r { result = r }
                group.cancelAll()
                break
            }
            return result
        }
    }

    // MARK: 四个平台的歌单列表

    private static func nePlaylists(_ n: Int) async -> [CuratedPlaylist] {
        await race(12, []) {
            let u = "https://music.163.com/api/personalized/playlist?limit=\(max(n, 12))&_=\(Int(Date().timeIntervalSince1970))"
            guard let root = try? await HTTP.json(
                u,
                headers: ["Cookie": "os=ios; appver=8.7.01; osver=18.0; channel= AppStore"],
                referer: "https://music.163.com/"
            ), let rows = J.arr(J.value(root, "result")) else { return [] }

            return rows.compactMap { row -> CuratedPlaylist? in
                guard let d = J.dict(row) else { return nil }
                let id = J.string(d["id"])
                let name = Entities.decode(J.string(d["name"]))
                let cover = CoverURL.normalize(J.string(d["coverImgUrl"]))
                guard !id.isEmpty, !name.isEmpty, !cover.isEmpty else { return nil }
                let copy = Entities.decode(J.string(d["copywriter"]))
                let who = J.string(J.value(d, "creator.nickname"))
                return CuratedPlaylist(
                    plat: "ne", key: id, name: name,
                    desc: copy.isEmpty ? (who.isEmpty ? "网易云精选" : who) : copy,
                    cover: cover, playCount: J.int(d["playCount"]), creator: who
                )
            }
        }
    }

    private static func qqPlaylists(_ n: Int) async -> [CuratedPlaylist] {
        await race(12, []) {
            let u = "https://c.y.qq.com/splcloud/fcgi-bin/fcg_get_diss_by_tag.fcg"
                + "?picmid=1&rnd=\(Int(Date().timeIntervalSince1970))&g_tk=5381&loginUin=0&hostUin=0"
                + "&format=json&inCharset=utf8&outCharset=utf-8&notice=0&platform=yqq.json&needNewCode=0"
                + "&categoryId=10000000&sortId=5&sin=0&ein=\(max(n, 10) - 1)"
            guard let root = try? await HTTP.json(u, referer: "https://y.qq.com/"),
                  let rows = J.arr(J.value(root, "data.list")) else { return [] }

            return rows.compactMap { row -> CuratedPlaylist? in
                guard let d = J.dict(row) else { return nil }
                let id = J.string(d["dissid"])
                let name = Entities.decode(J.string(d["dissname"]))
                let cover = CoverURL.normalize(J.string(d["imgurl"]))
                guard !id.isEmpty, !name.isEmpty, !cover.isEmpty else { return nil }
                let who = J.string(J.value(d, "creator.name"))
                let intro = Entities.decode(J.string(d["introduction"]))
                return CuratedPlaylist(
                    plat: "qq", key: id, name: name,
                    desc: intro.isEmpty ? (who.isEmpty ? "QQ音乐精选" : who) : intro,
                    cover: cover, playCount: J.int(d["listennum"]), creator: who
                )
            }
        }
    }

    private static func kgPlaylists(_ n: Int) async -> [CuratedPlaylist] {
        await race(12, []) {
            guard let root = try? await HTTP.json("https://m.kugou.com/plist/index&json=true",
                                                  referer: "https://m.kugou.com/"),
                  let rows = J.arr(J.value(root, "plist.list.info")) else { return [] }

            // 用户要的是「点赞/播放量高的歌单」，所以按播放量从高到低排一遍再取
            let sorted = rows.sorted {
                J.int(J.value($0, "playcount")) > J.int(J.value($1, "playcount"))
            }
            return sorted.prefix(max(n, 8)).compactMap { row -> CuratedPlaylist? in
                guard let d = J.dict(row) else { return nil }
                let id = J.string(d["specialid"])
                let name = Entities.decode(J.string(d["specialname"]))
                // imgurl 是带 {size} 的模版，不归一就是 404
                let cover = CoverURL.normalize(J.string(d["imgurl"]))
                guard !id.isEmpty, !name.isEmpty, !cover.isEmpty else { return nil }
                let intro = Entities.decode(J.string(d["intro"]))
                let who = J.string(d["username"])
                return CuratedPlaylist(
                    plat: "kg", key: id, name: name,
                    desc: intro.isEmpty ? (who.isEmpty ? "酷狗精选" : who) : intro,
                    cover: cover, playCount: J.int(d["playcount"]), creator: who
                )
            }
        }
    }

    private static func kwPlaylists(_ n: Int) async -> [CuratedPlaylist] {
        await race(12, []) {
            let u = "https://www.kuwo.cn/api/pc/classify/playlist/getRcmPlayList?pn=1&rn=\(max(n, 8))&order=hot"
            guard let root = try? await HTTP.json(u, referer: "https://www.kuwo.cn/"),
                  let rows = J.arr(J.value(root, "data.data")) else { return [] }

            return rows.compactMap { row -> CuratedPlaylist? in
                guard let d = J.dict(row) else { return nil }
                let id = J.string(d["id"])
                let name = Entities.decode(J.string(d["name"]))
                let cover = CoverURL.normalize(J.string(d["img"]))
                guard !id.isEmpty, !name.isEmpty, !cover.isEmpty else { return nil }
                let who = J.string(d["uname"])
                let intro = Entities.decode(J.string(d["desc"]))
                return CuratedPlaylist(
                    plat: "kw", key: id, name: name,
                    desc: intro.isEmpty ? (who.isEmpty ? "酷我精选" : who) : intro,
                    cover: cover, playCount: J.int(d["listencnt"]), creator: who
                )
            }
        }
    }

    // MARK: 歌单里的歌（按平台分发）

    static func playlistTracks(_ p: CuratedPlaylist, limit: Int = 200) async -> [Song] {
        switch p.plat {
        case "qq": return await qqPlaylistTracks(p.key, limit: limit)
        case "kg": return await kgPlaylistTracks(p.key, limit: limit)
        case "kw": return await kwPlaylistTracks(p.key, limit: limit)
        default: return await neteaseId(p.key, offset: 0, limit: limit)
        }
    }

    /// QQ 歌单详情。注意 `fcg_ucc_getcdinfo_byids` 会回 "check privacy error"，
    /// 别用那个；`fcg_v8_playlist_cp` 免登录且字段齐全。
    private static func qqPlaylistTracks(_ id: String, limit: Int) async -> [Song] {
        let u = "https://c.y.qq.com/v8/fcg-bin/fcg_v8_playlist_cp.fcg"
            + "?id=\(id)&format=json&newsong=1&platform=yqq.json"
        guard let root = try? await HTTP.json(u, referer: "https://y.qq.com/"),
              let rows = J.arr(J.value(root, "data.cdlist.0.songlist")) else { return [] }

        var out: [Song] = []
        for row in rows.prefix(limit) {
            guard let d = J.dict(row) else { continue }
            let mid = J.string(d["mid"])
            guard !mid.isEmpty else { continue }

            let singers = (J.arr(d["singer"]) ?? [])
                .compactMap { J.dict($0) }
                .map { Entities.decode(J.string($0["name"])) }
                .filter { !$0.isEmpty }

            let albumMid = J.string(J.value(d, "album.mid"))
            out.append(Song(
                id: mid,
                name: Entities.decode(J.string(d["name"])),
                artist: singers.joined(separator: "/"),
                album: Entities.decode(J.string(J.value(d, "album.name"))),
                cover: albumMid.isEmpty ? "" : CoverURL.normalize("https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albumMid).jpg"),
                duration: J.double(d["interval"]),
                source: SourceID.qq
            ))
        }
        return out
    }

    /// 酷狗歌单详情。
    /// 2026-12-13（第二次修）：真机只出 10 首的真因找到了 —— 主路用的是
    /// `http://mobilecdn.kugou.com`，iOS 上这条 http 请求失败（ATS/http 跳转），
    /// 于是掉到兜底 `m.kugou.com/plist/list`，而那个接口**固定只回 10 首**
    /// （total 写着 220，info 只有 10 条），所以每个歌单都显示 10 首。
    /// 现在主路换成 https 的 `mobiles.kugou.com/api/v5/special/song`（同源数据、
    /// 一页 200 首、可以翻页到 total），旧的 http 口降为备选。
    private static func kgPlaylistTracks(_ id: String, limit: Int) async -> [Song] {
        let need = min(limit, 400)

        for host in ["https://mobiles.kugou.com/api/v5", "http://mobilecdn.kugou.com/api/v3"] {
            var out: [Song] = []
            var page = 1
            var total = Int.max
            while out.count < need, page <= 5 {
                guard let root = try? await HTTP.json(
                    "\(host)/special/song?specialid=\(id)&page=\(page)&pagesize=200&version=9108",
                    referer: "https://m.kugou.com/"
                ), let rows = J.arr(J.value(root, "data.info")), !rows.isEmpty else { break }

                if let t = J.value(root, "data.total") { total = J.int(t) }
                for row in rows {
                    guard let d = J.dict(row) else { continue }
                    let hash = J.string(d["hash"])
                    guard !hash.isEmpty else { continue }

                    let file = J.string(d["filename"])
                    var singer = J.string(d["singername"])
                    var name = J.string(d["songname"])
                    if name.isEmpty {
                        name = file
                        if let r = file.range(of: " - ") {
                            if singer.isEmpty { singer = String(file[..<r.lowerBound]) }
                            name = String(file[r.upperBound...])
                        }
                    }

                    out.append(Song(
                        id: hash,
                        name: Entities.decode(name).trimmingCharacters(in: .whitespaces),
                        artist: Entities.decode(singer).trimmingCharacters(in: .whitespaces),
                        album: Entities.decode(J.string(d["remark"])),
                        cover: "",
                        duration: J.double(d["duration"]),
                        source: SourceID.kugou
                    ))
                    if out.count >= need { break }
                }
                if rows.count < 200 { break }
                if out.count >= total { break }
                page += 1
            }
            if out.count > 10 { return out }
            if !out.isEmpty && host.hasPrefix("http:") { return out }
        }

        // 兜底：m.kugou 的 plist/list（老接口，跟着 301 走，能通就用；
        // 注意这条**固定只回 10 首**，所以只在前两条都挂了时当保底）
        var out: [Song] = []
        guard let root = try? await HTTP.json("https://m.kugou.com/plist/list/\(id)/?json=true",
                                              referer: "https://m.kugou.com/"),
              let rows = J.arr(J.value(root, "list.list.info")) else { return [] }

        for row in rows.prefix(limit) {
            guard let d = J.dict(row) else { continue }
            let hash = J.string(d["hash"])
            guard !hash.isEmpty else { continue }

            let file = J.string(d["filename"])
            var singer = ""
            var name = file
            if let r = file.range(of: " - ") {
                singer = String(file[..<r.lowerBound])
                name = String(file[r.upperBound...])
            }

            out.append(Song(
                id: hash,
                name: Entities.decode(name).trimmingCharacters(in: .whitespaces),
                artist: Entities.decode(singer).trimmingCharacters(in: .whitespaces),
                album: Entities.decode(J.string(d["remark"])),
                cover: "",
                duration: J.double(d["duration"]),
                source: SourceID.kugou
            ))
        }
        return out
    }

    /// 酷我歌单详情：nplserver 免签，一次最多 200 首
    private static func kwPlaylistTracks(_ id: String, limit: Int) async -> [Song] {
        let u = "https://nplserver.kuwo.cn/pl.svc?op=getlistinfo&pid=\(id)"
            + "&pn=0&rn=\(min(limit, 200))&encode=utf8&keyset=pl2012&identity=kuwo&pcmp4=1&vipver=MUSIC_9.1.1.2"
        guard let root = try? await HTTP.json(u, referer: "https://www.kuwo.cn/"),
              let rows = J.arr(J.value(root, "musiclist")) else { return [] }

        var out: [Song] = []
        for row in rows {
            guard let d = J.dict(row) else { continue }
            let rid = J.string(d["id"])
            guard !rid.isEmpty else { continue }

            let pic = J.string(d["albumpic"])
            out.append(Song(
                id: rid,
                name: Entities.decode(J.string(d["name"])),
                artist: Entities.decode(J.string(d["artist"])),
                album: Entities.decode(J.string(d["album"])),
                cover: CoverURL.normalize(pic),
                duration: J.double(d["duration"]),
                source: SourceID.kuwo
            ))
        }
        return out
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

    private static var didPrefetchCovers = false

    /// 首页每次出现都会触发 .task；预取一次就够，回首页不重复打接口
    static func prefetchCoversOnce() {
        songsLock.lock()
        if didPrefetchCovers {
            songsLock.unlock()
            return
        }
        didPrefetchCovers = true
        songsLock.unlock()
        prefetchCovers(featured)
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

    /// 歌名归一：去掉括号注释（原版 / DJ 版 / Live）、空格与标点，只留正文
    private static func rankKeyName(_ s: String) -> String {
        var t = s.lowercased()
        while let r = t.range(of: "[（(\\[【][^）)\\]】]*[）)\\]】]", options: .regularExpression) {
            t.removeSubrange(r)
        }
        return t.replacingOccurrences(of: "[^0-9a-z\\u{4e00}-\\u{9fa5}]", with: "",
                                      options: .regularExpression)
    }

    /// 榜单同曲去重：同一首歌在榜里常占两三行（多版本），只留先出现（热度更高）的那条。
    /// 歌名相同但歌手明确不同 → 是真·同名不同曲，照样保留。
    static func dedupeRank(_ list: [Song]) -> [Song] {
        var out: [Song] = []
        var index: [String: Int] = [:]
        for s in list {
            let n = rankKeyName(s.name)
            if n.isEmpty { out.append(s); continue }
            let a = rankKeyName(s.artist)
            if let i = index[n] {
                let pa = rankKeyName(out[i].artist)
                if !a.isEmpty, !pa.isEmpty, a != pa,
                   !a.contains(pa), !pa.contains(a) {
                    out.append(s)
                }
                continue
            }
            index[n] = out.count
            out.append(s)
        }
        return out
    }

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

        let fresh = dedupeRank(await fetchSongs(chart, offset: offset, limit: limit))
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
    /// 2026-12-13：`playlist.tracks` 对**用户歌单**只会给前 10 首（n 传 200 也一样），
    /// 但 `playlist.trackIds` 是全量的 —— 之前歌单点进去只有 10 首就是这个原因。
    /// 现在按 trackIds 顺序走，缺详情的用 `api/song/detail` 每批 100 个 id 补。
    private static func neteaseId(_ pid: String, offset: Int, limit: Int) async -> [Song] {
        let want = min(offset + limit, 200)
        let u = "https://music.163.com/api/v6/playlist/detail?id=\(pid)&n=\(want)&s=0"

        guard let root = try? await HTTP.json(u, referer: "https://music.163.com/") else { return [] }
        let tracks = J.arr(J.value(root, "playlist.tracks")) ?? []
        let trackIds = (J.arr(J.value(root, "playlist.trackIds")) ?? [])
            .compactMap { J.string(J.value($0, "id")) }

        var byId: [String: Song] = [:]
        for t in tracks {
            if let s = neSong(t) { byId[s.id] = s }
        }

        // 有 trackIds 就用它（还能保住原顺序），没有就退回 tracks 里的
        let order: [String] = trackIds.isEmpty
            ? tracks.compactMap { J.string(J.value($0, "id")) }
            : trackIds
        let picked = Array(order.dropFirst(offset).prefix(limit))
        guard !picked.isEmpty else { return [] }

        let missing = picked.filter { byId[$0] == nil }
        if !missing.isEmpty {
            var i = 0
            while i < missing.count {
                let chunk = Array(missing[i..<min(i + 100, missing.count)])
                i += 100
                let q = chunk.joined(separator: ",")
                guard let r2 = try? await HTTP.json(
                    "https://music.163.com/api/song/detail?ids=%5B\(q)%5D",
                    referer: "https://music.163.com/"),
                      let rows = J.arr(J.value(r2, "songs")) else { continue }
                for row in rows {
                    guard let d = J.dict(row) else { continue }
                    let sid = J.string(d["id"])
                    guard !sid.isEmpty else { continue }
                    let artists = (J.arr(d["artists"]) ?? [])
                        .compactMap { J.dict($0) }
                        .map { Entities.decode(J.string($0["name"])) }
                        .filter { !$0.isEmpty }
                    byId[sid] = Song(
                        id: sid,
                        name: Entities.decode(J.string(d["name"])),
                        artist: artists.joined(separator: "/"),
                        album: Entities.decode(J.string(J.value(d, "album.name"))),
                        cover: CoverURL.normalize(J.string(J.value(d, "album.picUrl"))),
                        duration: J.double(d["duration"]) / 1000.0,
                        source: SourceID.netease
                    )
                }
            }
        }

        return picked.compactMap { byId[$0] }
    }

    /// v6 详情里的单条曲目（ar/al/dt 结构）
    private static func neSong(_ t: Any) -> Song? {
        guard let d = J.dict(t) else { return nil }
        let sid = J.string(d["id"])
        guard !sid.isEmpty else { return nil }

        let artists = (J.arr(d["ar"]) ?? [])
            .compactMap { J.dict($0) }
            .map { Entities.decode(J.string($0["name"])) }
            .filter { !$0.isEmpty }

        return Song(
            id: sid,
            name: Entities.decode(J.string(d["name"])),
            artist: artists.joined(separator: "/"),
            album: Entities.decode(J.string(J.value(d, "al.name"))),
            cover: CoverURL.normalize(J.string(J.value(d, "al.picUrl"))),
            duration: J.double(d["dt"]) / 1000.0,
            source: SourceID.netease
        )
    }

    /// 酷狗：m.kugou.com 的 rank/info 免签名直出，分页用 page（每页 30 条）。
    /// filename 是「歌手 - 歌名」，拆一下；hash 当 id，取址时靠按名重搜。
    private static func kugou(_ chart: ChartInfo, offset: Int, limit: Int) async -> [Song] {
        let rid = chart.id.replacingOccurrences(of: "kg:", with: "")
        let page = offset / 30 + 1
        // 2027-01-01：真机出现“榜单取不到”——同一接口在电脑上 0.5s 返回 200，手机端偶发超时/被缓存空响应。
        // 这里做 3 次带时间戳的抖动重试 + 两个路径，并对两种常见返回结构都兼容。
        let stamp = Int(Date().timeIntervalSince1970)
        var rows: [Any]? = nil
        for attempt in 0..<3 {
            let urls = [
                "https://m.kugou.com/rank/info/?rankid=\(rid)&page=\(page)&json=true&_=\(stamp + attempt)",
                "https://m.kugou.com/rank/info?rankid=\(rid)&page=\(page)&json=true&_=\(stamp + attempt)"
            ]
            for u in urls {
                if let root = try? await HTTP.json(u, referer: "https://m.kugou.com/", timeout: 8),
                   let r = J.arr(J.value(root, "songs.list")) ?? J.arr(J.value(root, "data.info")) ?? J.arr(J.value(root, "info")) {
                    if !r.isEmpty { rows = r; break }
                }
            }
            if rows != nil { break }
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        guard let rows else { return [] }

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

// MARK: - 启动时播放哪个榜单

/// 设置里「启动时播放」的选项。空字符串 = 接着上次那首（老行为）。
/// 存的是 "chart:qq:26" 这种串，取的时候再去 Charts.list 里查回 ChartInfo，
/// 这样以后改了榜单 id 也不会把用户设置读坏——查不到就退回「接着上次」。
struct LaunchOption: Identifiable {
    let id: String
    let title: String
}

enum LaunchChart {
    /// 现在「启动时播放」不只榜单了：自己的收藏、最近播放、本地音乐、任意歌单都能选。
    /// 存进 prefs.launchPlaylist 的串形如：
    ///   "" / "resume"     接着上次
    ///   "fav" / "recent" / "local"
    ///   "playlist:<id>"   自己建的歌单
    ///   "chart:qq:26"     平台榜单
    static let charts: [LaunchOption] = [
        LaunchOption(id: "chart:qq:26", title: "QQ·热歌榜"),
        LaunchOption(id: "chart:qq:60", title: "抖音热歌榜"),
        LaunchOption(id: "chart:ne:3778678", title: "网易·热歌榜"),
        LaunchOption(id: "chart:kw:16", title: "酷我·热歌榜"),
        LaunchOption(id: "chart:kg:82831", title: "酷狗·热歌榜")
    ]

    /// 老版本只有榜单 + 空串，这里保持兼容
    static let options: [LaunchOption] = [LaunchOption(id: "", title: "继续上次播放")] + charts

    static func title(_ raw: String) -> String {
        source(raw).title
    }

    static func source(_ raw: String) -> LaunchSource {
        switch raw {
        case "", "resume":
            return .resume
        case "fav":
            return .favorites
        case "recent":
            return .recent
        case "local":
            return .local
        default:
            break
        }
        if raw.hasPrefix("playlist:") {
            let id = String(raw.dropFirst("playlist:".count))
            if let p = Library.shared.playlists.first(where: { $0.id == id }) {
                return .playlist(p)
            }
            // 歌单被删了：别让启动播放卡死在空目标上，退回接着上次
            return .resume
        }
        if let chart = chartInfo(raw) { return .chart(chart) }
        return .resume
    }

    static func resolve(_ raw: String) -> ChartInfo? {
        chartInfo(raw)
    }

    private static func chartInfo(_ raw: String) -> ChartInfo? {
        guard raw.hasPrefix("chart:") else { return nil }
        let id = String(raw.dropFirst("chart:".count))
        guard let plat = id.split(separator: ":").first.map(String.init) else { return nil }
        return Charts.list(plat).first { $0.id == id }
    }
}

/// 启动时从哪儿开始放
enum LaunchSource {
    case resume
    case favorites
    case recent
    case local
    case playlist(Playlist)
    case chart(ChartInfo)

    var title: String {
        switch self {
        case .resume: return "继续上次播放"
        case .favorites: return "我的收藏"
        case .recent: return "最近播放"
        case .local: return "本地音乐"
        case .playlist(let p): return p.name
        case .chart(let c): return c.name
        }
    }
}
