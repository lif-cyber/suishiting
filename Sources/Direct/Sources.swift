import Foundation

/// HTML 实体与脏字符清理
/// 酷我接口返回的歌名会带 `&nbsp;`、`&#39;` 这类实体，直接显示会很难看
enum Entities {
    private static let map: [String: String] = [
        "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">",
        "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&middot;": "·",
        "&#40;": "(", "&#41;": ")", "&#38;": "&"
    ]

    static func decode(_ raw: String) -> String {
        var s = raw
        for (k, v) in map { s = s.replacingOccurrences(of: k, with: v) }
        // 剩下的数字实体统一处理
        if s.contains("&#") {
            var out = ""
            var i = s.startIndex
            while i < s.endIndex {
                var consumed = false
                if s[i] == "&", let semi = s[i...].firstIndex(of: ";") {
                    let body = s[s.index(after: i)..<semi]
                    let digits = body.dropFirst()
                    if body.hasPrefix("#"), !digits.isEmpty, digits.count <= 7,
                       let code = Int(digits),
                       let scalar = UnicodeScalar(UInt16(clamping: code)) {
                        out.unicodeScalars.append(scalar)
                        i = s.index(after: semi)
                        consumed = true
                    }
                }
                if !consumed {
                    out.append(s[i])
                    i = s.index(after: i)
                }
            }
            s = out
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 酷我

enum KuwoClient {
    /// 搜索
    static func search(_ keyword: String, page: Int = 1) async throws -> [Song] {
        let kw = HTTP.escape(keyword)
        let pn = max(0, page - 1)
        let url = "https://search.kuwo.cn/r.s?all=\(kw)&ft=music&itemset=web_2013&client=kt&pn=\(pn)&rn=40&rformat=json&encoding=utf8"
        let text = try await HTTP.text(url, referer: "https://www.kuwo.cn/")
                guard let root = parseLooseJSON(text) else { throw HTTPError.decode("kuwo search") }
        let list = J.arr(J.dict(root)?["abslist"]) ?? []

        return list.compactMap { item -> Song? in
            guard let d = J.dict(item) else { return nil }
            let rid = J.string(d["MUSICRID"])
            guard !rid.isEmpty else { return nil }

            var name = Entities.decode(J.string(d["SONGNAME"]).isEmpty ? J.string(d["NAME"]) : J.string(d["SONGNAME"]))
            var sub = ""
            // 歌名里带括号版本信息时拆出来，跨源比对会更准
            if let r = name.range(of: "[（(]", options: .regularExpression) {
                let tail = String(name[r.lowerBound...])
                if tail.hasSuffix("）") || tail.hasSuffix(")") {
                    sub = String(tail.dropFirst().dropLast())
                    name = String(name[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                }
            }

            let short = J.string(d["web_artistpic_short"])
            let cover = short.isEmpty ? "" : "https://img1.kuwo.cn/star/starheads/\(short)"

            return Song(
                id: rid,
                name: name.isEmpty ? "未知歌曲" : name,
                artist: Entities.decode(J.string(d["ARTIST"])),
                album: sub,
                cover: cover,
                duration: J.double(d["DURATION"]),
                source: SourceID.kuwo
            )
        }
    }

    /// 取播放地址
    static func resolve(rid: String, br: String = "320kmp3") async throws -> String {
        let url = "https://antiserver.kuwo.cn/anti.s?type=convert_url3&rid=\(HTTP.escape(rid))&format=mp3&response=url&br=\(br)"
        let text = try await HTTP.text(url, referer: "https://www.kuwo.cn/")
        guard let root = parseLooseJSON(text),
              J.int(J.dict(root)?["code"]) == 200,
              let u = J.dict(root)?["url"] as? String, u.hasPrefix("http")
        else { throw HTTPError.empty }
        // 免费账号有时拿到的是「请下载酷我音乐」的网页，不是音频
        guard await HTTP.looksLikeAudio(u) else { throw HTTPError.empty }
        return u
    }

    /// 酷我 web 接口返回的是「近似 JSON」：单引号、裸键、尾逗号都可能出现
    private static func parseLooseJSON(_ text: String) -> Any? {
        let cleaned = JSONP.strip(text)
        if let d = cleaned.data(using: .utf8), let v = try? JSONSerialization.jsonObject(with: d) {
            return v
        }
        var s = cleaned
            .replacingOccurrences(of: "\\'", with: "\u{1F}")     // 先保护转义单引号
            .replacingOccurrences(of: "'", with: "\"")
            .replacingOccurrences(of: "\u{1F}", with: "'")
        // 去掉键名外的裸标识符/尾逗号
        s = s.replacingOccurrences(of: ",\\s*([}\\]])", with: "$1", options: .regularExpression)
        guard let d = s.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }
}

// MARK: - QQ 音乐

enum QQClient {
    static func search(_ keyword: String, page: Int = 1) async throws -> [Song] {
        let kw = HTTP.escape(keyword)
        let url = "https://c.y.qq.com/soso/fcgi-bin/client_search_cp?p=\(max(1, page))&n=20&w=\(kw)&format=jsonp&callback=cb"
        let text = try await HTTP.text(url, referer: "https://y.qq.com/")
        guard let root = try? JSONSerialization.jsonObject(with: Data(JSONP.strip(text).utf8)) as? [String: Any]
        else { throw HTTPError.decode("qq search") }

        let list = J.arr(J.value(root, "data.song.list")) ?? []
        return list.compactMap { item -> Song? in
            guard let d = J.dict(item) else { return nil }
            let mid = J.string(d["songmid"])
            guard !mid.isEmpty else { return nil }

            let singers = J.arr(d["singer"])?.compactMap { J.string(J.dict($0)?["name"]) }.joined(separator: "/") ?? ""
            let albumMid = J.string(d["albummid"])
            let cover = albumMid.isEmpty ? "" : "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albumMid).jpg"

            return Song(
                id: mid,
                name: Entities.decode(J.string(d["songname"])),
                artist: Entities.decode(singers),
                album: Entities.decode(J.string(d["albumname"])),
                cover: cover,
                duration: J.double(d["interval"]),
                source: SourceID.qq
            )
        }
    }

    /// 取播放地址。
    /// 2026-12 实测：官方 vkey 接口一律回空 purl（无论是否带 filename），
    /// 聚合站 vkeys 的 tencent 通道回 503。所以这条路目前基本取不到，
    /// 保留实现是为了它哪天恢复，真正保底靠 SourceRegistry 的酷我兜底。
    static func resolve(mid: String) async throws -> String {
        let payload: [String: Any] = [
            "req_0": [
                "module": "vkey.GetVkeyServer",
                "method": "CgiGetVkey",
                "param": [
                    "guid": "1429837613",
                    "songmid": [mid],
                    "songtype": [0],
                    "uin": "0",
                    "loginflag": 1,
                    "platform": "20"
                ]
            ]
        ]
        guard let raw = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: raw, encoding: .utf8) else { throw HTTPError.badURL }

        let url = "https://u.y.qq.com/cgi-bin/musicu.fcg?format=jsonp&data=\(HTTP.escape(json))&callback=cb"
        let text = try await HTTP.text(url, referer: "https://y.qq.com/")
        guard let root = try? JSONSerialization.jsonObject(with: Data(JSONP.strip(text).utf8)) as? [String: Any],
              let info = J.arr(J.value(root, "req_0.data.midurlinfo"))?.first,
              let purl = J.dict(info)?["purl"] as? String, !purl.isEmpty
        else { throw HTTPError.empty }
        return "https://ws.stream.qqmusic.qq.com/\(purl)"
    }
}

// MARK: - 网易云

enum NeteaseClient {
    /// 网易云的搜索依赖第三方聚合站，字段名不稳定，这里做多别名兼容
    static func search(_ keyword: String) async throws -> [Song] {
        let url = "https://api.vkeys.cn/v2/music/netease?word=\(HTTP.escape(keyword))&num=30"
        let root = try await HTTP.json(url)
        let list = J.arr(J.dict(root)?["data"]) ?? []

        return list.compactMap { item -> Song? in
            guard let d = J.dict(item) else { return nil }
            let id = J.string(d["id"]).isEmpty ? J.string(d["song_id"]) : J.string(d["id"])
            guard !id.isEmpty else { return nil }

            let name = ["song", "name", "title", "songname"]
                .map { Entities.decode(J.string(d[$0])) }
                .first { !$0.isEmpty } ?? ""
            guard !name.isEmpty else { return nil }

            let artist = ["singer", "artist", "artists", "song_artist"]
                .map { Entities.decode(J.string(d[$0])) }
                .first { !$0.isEmpty } ?? ""

            let cover = ["pic", "cover", "album_pic", "img"]
                .map { J.string(d[$0]) }
                .first { $0.hasPrefix("http") } ?? ""

            return Song(
                id: id, name: name, artist: artist,
                album: J.string(d["album"]),
                cover: cover,
                duration: J.double(d["duration"]).isFinite ? J.double(d["duration"]) : 0,
                source: SourceID.netease
            )
        }
    }

    /// 官方外链会 302 到 CDN。这里必须用 HEAD 探路：
    /// 用 GET 会把整首歌下载一遍再交给播放器，等于每播一首浪费一次流量
    static func resolve(id: String) async throws -> String {
        let u = "https://music.163.com/song/media/outer/url?id=\(HTTP.escape(id)).mp3"
        guard let url = URL(string: u) else { throw HTTPError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 12
        req.setValue(HTTP.ua, forHTTPHeaderField: "User-Agent")
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode < 400 else { throw HTTPError.empty }
        let final = http.url?.absoluteString ?? u
        // 无版权时网易会跳到一个 404 页面而不是报错，这层挡掉
        if final.contains("404") { throw HTTPError.empty }
        return final
    }
}

// MARK: - 咪咕
// 2026-12 实测：官方 v3 / MIGUM2.0 两个接口都已失效（一个回 HTML，一个回 870001），
// GDStudio 回 503。目前唯一还能用的一次性通道是 oiapi 的 MiGu 聚合——
// 一次请求直接给回歌名/歌手/封面/时长/直链/LRC，没有 songmid 中转，最省事也最稳。

enum MiguClient {
    struct Hit {
        var id: String
        var name: String
        var artist: String
        var cover: String
        var duration: TimeInterval
        var url: String
        var lyric: String
    }

    /// 只返回一条最匹配结果，这是该接口的固有限制（n 参数无效，实测 1/3/5 都是单条）
    static func query(_ keyword: String, br: Int = 320) async throws -> Hit {
        let u = "https://oiapi.net/api/MiGu_Music?msg=\(HTTP.escape(keyword))&br=\(br)&n=1"
        let root = try await HTTP.json(u)
        guard let d = J.dict(J.dict(root)?["data"]) else { throw HTTPError.empty }

        let name = Entities.decode(J.string(d["song"]))
        let raw = J.string(d["url"])
        guard !name.isEmpty, raw.hasPrefix("http") else { throw HTTPError.empty }

        let cid = J.string(d["copyrightId"])
        return Hit(
            id: cid.isEmpty ? name : cid,
            name: name,
            artist: Entities.decode(J.string(d["singer"])),
            cover: J.string(d["picture"]),
            duration: clock(J.string(d["time"])),
            // 直链路径里带中文，不编码的话 URL(string:) 直接返回 nil
            url: URLSafe.encode(raw),
            lyric: J.string(d["lrcUrl"])
        )
    }

    /// 作为「补位源」参与搜索：只有别的源全军覆没时才会被调用，所以一条也够
    static func search(_ keyword: String) async -> [Song] {
        guard let hit = try? await query(keyword) else { return [] }
        return [Song(
            id: hit.id, name: hit.name, artist: hit.artist, album: "咪咕",
            cover: hit.cover, duration: hit.duration, source: SourceID.migu,
            url: hit.url
        )]
    }

    /// 按「歌名 歌手」重新问一次，靠 copyrightId 或同名判定是不是同一首
    static func resolve(_ song: Song) async throws -> String {
        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        let hit = try await query(q)
        guard hit.name == song.name || hit.name.contains(song.name) || song.name.contains(hit.name) else {
            throw HTTPError.empty
        }
        return hit.url
    }

    /// "00:04:30" -> 270
    private static func clock(_ s: String) -> TimeInterval {
        let parts = s.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2 || parts.count == 3 else { return 0 }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }
}

// MARK: - 统一入口

enum SourceRegistry {
    /// 并发检索已启用的音源，按「歌名+歌手」去重后返回。
    /// useFallback = false 时只用指定源，给「测一下」功能使用——探测不能被兜底掩盖。
    static func search(_ keyword: String, sources: [String], page: Int = 1, useFallback: Bool = true) async -> [Song] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }

        // 并发上限：混播一次会打 8 个词 × 5 个源，全放出去必被限流。
        // 按 3 个一批跑，速度和稳定能兼顾。
        var list: [Song] = []
        let batchSize = 3
        var seen = Set<String>()

        for chunk in stride(from: 0, to: sources.count, by: batchSize).map({ Array(sources[$0..<min($0 + batchSize, sources.count)]) }) {
            let part: [Song] = await withTaskGroup(of: [Song].self) { group in
                for src in chunk {
                    group.addTask {
                        let t0 = Date()
                        let songs = await searchOne(src, kw, page: page)
                        Diag.shared.record(
                            source: src,
                            op: "search",
                            ok: !songs.isEmpty,
                            ms: Int(Date().timeIntervalSince(t0) * 1000),
                            detail: kw
                        )
                        return songs
                    }
                }
                var acc: [Song] = []
                for await b in group { acc.append(contentsOf: b) }
                return acc
            }
            for song in part where seen.insert(song.dedupeKey).inserted {
                list.append(song)
            }
        }

        guard useFallback else { return list }

        // 所有源都没结果时最后问一次咪咕：只有一条，但经常恰好在
        if list.isEmpty {
            list = await MiguClient.search(kw)
        }
        // 还空就兜到聚合站，一次问四个平台
        if list.isEmpty {
            var agg: [Song] = []
            for kind in [JBSou.Kind.kuwo, .netease, .qq, .kugou] {
                if let hits = try? await JBSou.search(kw, kind: kind) { agg.append(contentsOf: hits) }
            }
            var seen = Set<String>()
            list = agg.filter { seen.insert($0.dedupeKey).inserted }
        }
        return list
    }

    /// 播放地址按源解析。失败会向上抛，由播放器决定跳过还是换源。
    ///
    /// 这里只做计时和记录，真正的解析在 resolveInner —— 那里面 return 点太多，
    /// 每个都埋一次既啰嗦又容易漏。
    static func resolve(_ song: Song) async throws -> String {
        let t0 = Date()
        let label = song.artist.isEmpty ? song.name : "\(song.name) - \(song.artist)"

        do {
            let url = try await resolveInner(song)
            Diag.shared.record(
                source: song.source, op: "resolve", ok: true,
                ms: Int(Date().timeIntervalSince(t0) * 1000),
                detail: label
            )
            return url
        } catch {
            Diag.shared.record(
                source: song.source, op: "resolve", ok: false,
                ms: Int(Date().timeIntervalSince(t0) * 1000),
                detail: label + " · " + String(describing: error)
            )
            throw error
        }
    }

    private static func resolveInner(_ song: Song) async throws -> String {
        // 注意：不要用 song.url 直接播。咪咕这类直链带时间戳、
        // 一旦落盘到队列，下次启动就是死链，而且因为 url 非空会跳过重新取址。
        // 所以每一次播放都重新解析，靠 MusicEngine 的内存缓存兜住 10 分钟内的重复请求。

        // 酷我自己最稳，不绕弯（失败才去聚合站按名重搜）
        if song.source == SourceID.kuwo, !song.id.hasPrefix(JBSou.mark) {
            if let u = try? await KuwoClient.resolve(rid: song.id) { return u }
            if let u = await JBSou.pick(song) { return u }
            throw HTTPError.empty
        }

        // 酷狗只拿到 hash，官方取址要签名，直接走聚合站按名重搜（优先酷狗自己的源）
        if song.source == SourceID.kugou {
            if let u = await JBSou.pick(song, kinds: [.kugou, .kuwo, .netease, .qq]) { return u }
            return try await fallbackToKuwo(song)
        }

        // 远程配置定义的热更新音源，用自己的 resolve 规则
        if let spec = await MainActor.run(body: { RemoteSources.shared.source(song.source)?.resolve }) {
            if let u = try? await RemoteRunner.resolve(song, spec: spec) { return u }
            if let u = await JBSou.pick(song) { return u }
            return try await fallbackToKuwo(song)
        }

        // 聚合站给的结果自带 sign，直接跟随 302 最快；过期了再按名重搜
        if song.id.hasPrefix(JBSou.mark) {
            if let u = try? await JBSou.resolve(song.id) { return u }
            if let u = await JBSou.pick(song) { return u }
            if let u = try? await MiguClient.resolve(song) { return u }
            return try await fallbackToKuwo(song)
        }

        do {
            switch song.source {
            case SourceID.qq: return try await QQClient.resolve(mid: song.id)
            case SourceID.netease: return try await NeteaseClient.resolve(id: song.id)
            case SourceID.migu: return try await MiguClient.resolve(song)
            default: throw HTTPError.empty
            }
        } catch {
            // 聚合站先上：QQ 官方 purl 已经恒空，它是目前唯一能出 QQ 直链的通道
            if let u = await JBSou.pick(song) { return u }
            // 咪咕其次：一次请求直接回直链
            if let u = try? await MiguClient.resolve(song) { return u }
            // 再退酷我：按「歌名 歌手」搜回来取址
            return try await fallbackToKuwo(song)
        }
    }

    /// 单个源的检索。单独抽出来是为了能在外面统一计时、统一记录，
    /// 而不是在每个 return 点各埋一次（那样很容易漏）。
    private static func searchOne(_ src: String, _ kw: String, page: Int) async -> [Song] {
        switch src {
        case SourceID.kuwo: return (try? await KuwoClient.search(kw, page: page)) ?? []
        case SourceID.qq: return (try? await QQClient.search(kw, page: page)) ?? []
        case SourceID.netease: return (try? await NeteaseClient.search(kw)) ?? []
        case SourceID.migu: return await MiguClient.search(kw)
        case SourceID.kugou: return (try? await JBSou.search(kw, kind: .kugou, page: page)) ?? []
        default:
            if let spec = await MainActor.run(body: { RemoteSources.shared.source(src)?.search }) {
                return await RemoteRunner.search(kw, spec: spec, sourceID: src)
            }
            return []
        }
    }

    /// 兜底链路。网易/QQ 的取址都有随时挂掉的先例，用酷我接住，
    /// 这样「能搜到」基本等于「能播出来」
    static func fallbackToKuwo(_ song: Song) async throws -> String {
        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        let hits = try await KuwoClient.search(q)
        guard !hits.isEmpty else { throw HTTPError.empty }

        // 优先同名，其次时长接近（±5 秒），最后才退第一条，避免放到翻唱
        let exact = hits.filter { $0.name == song.name }
        let pool = exact.isEmpty ? hits : exact
        if song.duration > 0 {
            let near = pool.filter { abs($0.duration - song.duration) <= 5 }
            if let best = near.first { return try await KuwoClient.resolve(rid: best.id) }
        }
        guard let first = pool.first else { throw HTTPError.empty }
        return try await KuwoClient.resolve(rid: first.id)
    }
}
