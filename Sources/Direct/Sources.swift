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

            // 标题原样保留。以前这里会把「晴天 (KTV版伴奏)」的括号段拆进 album，
            // 结果歌名变成「晴天」，跟原曲一模一样 —— 换源时它就成了首选，
            // 于是搜《晴天》放出来的是伴奏。宁可显示长一点的完整标题，也不能丢版本信息。
            let name = Entities.decode(
                J.string(d["SONGNAME"]).isEmpty ? J.string(d["NAME"]) : J.string(d["SONGNAME"])
            )

            // 酷我搜索不返回专辑封面，只给艺人头像（web_artistpic_short）。
            // 有就先用，没有就留空，播放页会退回主色背景。
            let short = J.string(d["web_artistpic_short"])
            let cover = short.isEmpty ? "" : CoverURL.normalize("https://img1.kuwo.cn/star/starheads/\(short)")

            return Song(
                id: rid,
                name: name.isEmpty ? "未知歌曲" : name,
                artist: Entities.decode(J.string(d["ARTIST"])),
                album: Entities.decode(J.string(d["ALBUM"])),
                cover: cover,
                duration: J.double(d["DURATION"]),
                source: SourceID.kuwo
            )
        }
        // 酷我的搜索排序对原曲极不友好：搜「晴天」，前十全是 KTV 伴奏 /
        // DJ 版 / 翻唱 / 片段，正经原曲被压在后面甚至没有。
        // 这里不删结果（确实有人要找伴奏），只把不带版本词的提到前面。
        .sorted { a, b in
            SearchRank.score(a, keyword: keyword) > SearchRank.score(b, keyword: keyword)
        }
    }

    /// 取播放地址。
    ///
    /// 2026-12 实测：同一首曲子，下面两条通道返回的是**不同的 CDN 和不同的鉴权**，
    /// 一条被拒另一条经常还能给：
    ///   1. antiserver 的 convert_url3（官方网页版在用）
    ///   2. nmobi 的 convert_url_with_sign（手机客户端在用，地址里带 sig）
    /// 码率也不是「越高越稳」——320 拒绝时会回一张提示页，降到 128 反而给真音频。
    /// 所以这里按「通道 × 码率」逐个试，每个都验一下确实是音频再返回。
    static func resolve(rid: String, br: String = "320kmp3") async throws -> String {
        for b in ladder(br) {
            if let u = try? await convertURL3(rid: rid, br: b), await HTTP.looksLikeAudio(u) {
                return u
            }
        }
        for b in ladder(br) {
            if let u = try? await mobiSigned(rid: rid, br: b), await HTTP.looksLikeAudio(u) {
                return u
            }
        }
        throw HTTPError.empty
    }

    /// 只试两档。每多试一档就多一次「取址 + 验音频」的往返，
    /// 一首没版权的歌本来就取不到，多等五六秒没有意义。
    private static func ladder(_ first: String) -> [String] {
        first == "128kmp3" ? ["128kmp3"] : [first, "128kmp3"]
    }

    private static func convertURL3(rid: String, br: String) async throws -> String {
        let url = "https://antiserver.kuwo.cn/anti.s?type=convert_url3&rid=\(HTTP.escape(rid))&format=mp3&response=url&br=\(br)"
        let text = try await HTTP.text(url, referer: "https://www.kuwo.cn/")
        guard let root = parseLooseJSON(text),
              J.int(J.dict(root)?["code"]) == 200,
              let u = J.dict(root)?["url"] as? String, u.hasPrefix("http")
        else { throw HTTPError.empty }
        return u
    }

    /// 手机端签名接口。返回体是标准 JSON：{ code, data: { url, bitrate, duration } }
    private static func mobiSigned(rid: String, br: String) async throws -> String {
        let url = "https://nmobi.kuwo.cn/mobi.s?f=web"
            + "&source=kwplayer_ar_5.1.0.0_B_jiakong_vh.apk"
            + "&type=convert_url_with_sign&br=\(br)&rid=\(HTTP.escape(rid))"
        let root = try await HTTP.json(url, referer: "https://www.kuwo.cn/")
        let u = J.string(J.value(root, "data.url"))
        guard u.hasPrefix("http") else { throw HTTPError.empty }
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
            let cover = albumMid.isEmpty ? "" : CoverURL.normalize("https://y.gtimg.cn/music/photo_new/T002R300x300M000\(albumMid).jpg")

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
    private static func officialResolve(mid: String) async throws -> String {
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

    /// 2026-12-28 音质整改（D3 分档）：官方 vkey 拿不到时走 vkeys 落月通道。
    /// QQ quality=8 = MP3 320k（约 10.8MB，免登录实用上限）；quality=14 = FLAC 24bit/192k（约 187MB）。
    /// 无损档只在 Wi‑Fi 下尝试，且必须过体积门槛（>50MB 或读不到 Content-Length 一律退回 quality=8），
    /// 免得一首歌 187MB 把起播和流量都拖垮。quality=13 实测不返回 url，跳过。
    /// QQ 直连快通（cyapi.top，免登录 320k M4A）：国内实测约 0.6 秒回链，优先于官方 vkey / vkeys
    static func cyapiResolve(mid: String) async throws -> String {
        let u = "https://cyapi.top/API/qq_music.php?apikey=1ffdf5733f5d538760e63d7e46ba17438d9f7b9dfc18c51be1109386fd74c3a1&type=json&mid=\(HTTP.escape(mid))"
        let root = try await HTTP.json(u, timeout: 4)
        var url = J.string(J.dict(root)?["url"])
        if url.isEmpty { url = J.string(J.value(root, "data.url")) }
        if url.isEmpty { url = J.string(J.value(root, "data.music")) }
        guard url.hasPrefix("http") else { throw HTTPError.empty }
        return url.replacingOccurrences(of: "http://", with: "https://")
    }

    static func resolve(mid: String, quality: String? = nil) async throws -> String {
        let wifi = await MainActor.run { AudioCache.shared.isWiFi }
        // 无损档 + Wi-Fi：先试 vkeys 无损（体积门槛内才用），失败立刻落 cyapi 320k，不等官方 vkey/vkeys8
        if quality == "lossless", wifi {
            if let hi = try? await vkeysLink(mid: mid, q: 14),
               let bytes = await AudioProbe.headBytes(hi.url),
               bytes > 0, bytes <= 50 * 1024 * 1024 {
                return hi.url
            }
        }
        if let u = try? await cyapiResolve(mid: mid) { return u }
        if let u = try? await officialResolve(mid: mid) { return u }
        let lo = try await vkeysLink(mid: mid, q: 8)
        return lo.url
    }

    /// vkeys `song/link`：返回直链 + 接口自报码率（"320kbps" / "5549kbps"）
    private static func vkeysLink(mid: String, q: Int) async throws -> (url: String, kbps: String) {
        let u = "https://api.vkeys.cn/music/tencent/song/link?mid=\(HTTP.escape(mid))&quality=\(q)"
        let root = try await HTTP.json(u)
        guard J.int(J.dict(root)?["code"]) == 0,
              let d = J.dict(J.dict(root)?["data"]) else { throw HTTPError.empty }
        let url = J.string(d["url"])
        guard url.hasPrefix("http") else { throw HTTPError.empty }
        return (url.replacingOccurrences(of: "http://", with: "https://"), J.string(d["kbps"]))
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

            let cover = CoverURL.normalize(
                ["pic", "cover", "album_pic", "img"]
                    .map { J.string(d[$0]) }
                    .first { $0.hasPrefix("http") } ?? ""
            )

            return Song(
                id: id, name: name, artist: artist,
                album: J.string(d["album"]),
                cover: cover,
                duration: J.double(d["duration"]).isFinite ? J.double(d["duration"]) : 0,
                source: SourceID.netease
            )
        }
    }

    /// 2026-12-28 音质整改（D3 分档）：
    /// - 无损档走 bileizhen 302 → m701 CDN 的 FLAC（48k/16bit，约 20MB，免登录性价比最高）；
    /// - 其余档 / 无损失败时回到官方外链（128k MP3，整首最稳）。
    /// level=320 实测 404（requires higher VIP privileges），不用；jymaster/sky/dolby 只在电脑端实测过，
    /// iOS 端不默认上（119MB/6 声道，AVPlayer 解 6 声道要下混，收益不抵流量）。
    static func resolve(id: String, quality: String? = nil) async throws -> String {
        if quality == "lossless" {
            let u = "https://api.bileizhen.top/api/netease?id=\(HTTP.escape(id))&level=lossless"
            if let final = try? await finalURL(of: u), !final.contains("404") { return final }
        }
        let u = "https://music.163.com/song/media/outer/url?id=\(HTTP.escape(id)).mp3"
        guard let final = try? await finalURL(of: u) else { throw HTTPError.empty }
        // 无版权时网易会跳到一个 404 页面而不是报错，这层挡掉
        if final.contains("404") { throw HTTPError.empty }
        return final
    }

    /// HEAD 跟随 302 取最终直链（不下载正文）；>=400 视为失败
    private static func finalURL(of raw: String) async throws -> String {
        guard let url = URL(string: raw) else { throw HTTPError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 12
        req.setValue(HTTP.ua, forHTTPHeaderField: "User-Agent")
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode < 400 else { throw HTTPError.empty }
        return http.url?.absoluteString ?? raw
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
            cover: CoverURL.normalize(J.string(d["picture"])),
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

    /// 按「歌名 歌手」重新问一次。
    /// 这个接口只回一条，而且经常回错版本（搜《稻香》给「稻香 (Remix摇滚版)」，
    /// 搜《七里香》给同专辑的《我的地盘》），所以必须验：歌名对得上、
    /// 不能多出目标里没有的版本词、时长不能差太多。
    static func resolve(_ song: Song, br: Int = 320) async throws -> String {
        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        let hit = try await query(q, br: br)

        let want = Song.normalize(song.name)
        let got = Song.normalize(hit.name)
        guard !want.isEmpty, got == want || got.contains(want) || want.contains(got) else {
            throw HTTPError.empty
        }
        guard !VersionTag.hasExtraTag(candidate: hit.name, than: song.name) else {
            throw HTTPError.empty
        }
        // 歌手必须对得上：这个接口按整串文本搜，搜「七里香 周杰伦」它给《我的地盘》，
        // 名字不像但歌手一样；反过来也见过给别的歌手的同名翻唱。
        let wa = Song.normalize(song.artist)
        let ha = Song.normalize(hit.artist)
        if !wa.isEmpty, !ha.isEmpty, !ha.contains(wa), !wa.contains(ha) {
            throw HTTPError.empty
        }
        // 时长对不上多半是另一个版本（前奏长度、串烧、剪辑）
        if song.duration > 30, hit.duration > 30, abs(hit.duration - song.duration) > 20 {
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
    // 2026-12-30：源级熔断。同一源连续 3 次取链失败 → 10 分钟内直接走 fallbackAnywhere，不再在该源上耗时间。
    private static let srcLock = NSLock()
    private static var srcFails: [String: Int] = [:]
    private static var srcDeadUntil: [String: Date] = [:]
    static func sourceCooling(_ src: String) -> Bool {
        srcLock.lock(); defer { srcLock.unlock() }
        guard let u = srcDeadUntil[src] else { return false }
        if u > Date() { return true }
        srcDeadUntil[src] = nil; srcFails[src] = nil
        return false
    }
    static func sourceOK(_ src: String) {
        srcLock.lock(); srcFails[src] = nil; srcDeadUntil[src] = nil; srcLock.unlock()
    }
    static func sourceFail(_ src: String) {
        srcLock.lock()
        let n = (srcFails[src] ?? 0) + 1
        if n >= 3 { srcDeadUntil[src] = Date().addingTimeInterval(600); srcFails[src] = nil }
        else { srcFails[src] = n }
        srcLock.unlock()
    }

    static func resolve(_ song: Song, quality: String? = nil) async throws -> String {
        let t0 = Date()
        let label = song.artist.isEmpty ? song.name : "\(song.name) - \(song.artist)"

        do {
            // 2027-01-02 切歌提速：主链路与通用兜底并行竞速，谁先给出能播的地址用谁（以前是串行）
            let (firstURL, alreadyChecked) = try await raceResolve(song, quality: quality)
            var url = firstURL

            // 假音频检测。无版权/付费歌不会报错，而是回一段「仅在酷我音乐
            // 手机端最新版可播放」的提示语音：200、audio/mpeg、ID3 开头，
            // 所有头部检查都判它合法，只有时长露馅。判假就整条换源重来。
            if !alreadyChecked, await AudioProbe.isFake(url, expected: song.duration) {
                Diag.shared.record(
                    source: song.source, op: "resolve.fake", ok: false,
                    ms: Int(Date().timeIntervalSince(t0) * 1000),
                    detail: label + " · 提示音/试听片段，改换源"
                )
                Log.add("fake audio: \(song.source) \(label)")
                url = try await fallbackAnywhere(song)
            }

            Diag.shared.record(
                source: song.source, op: "resolve", ok: true,
                ms: Int(Date().timeIntervalSince(t0) * 1000),
                detail: label
            )
            // D3：取链后把实际规格（格式 / 码率 / 体积）写进诊断日志，排查时不用重测。
            // 放后台任务，不拖慢起播。
            Task.detached(priority: .utility) {
                if let spec = await AudioProbe.specLine(url) {
                    Diag.shared.record(source: song.source, op: "spec", ok: true, ms: 0, detail: label + " · " + spec)
                    Log.add("spec: \(song.source) \(label) → \(spec)")
                }
            }
            sourceOK(song.source)
            return url
        } catch {
            Diag.shared.record(
                source: song.source, op: "resolve", ok: false,
                ms: Int(Date().timeIntervalSince(t0) * 1000),
                detail: label + " · " + String(describing: error)
            )
            sourceFail(song.source)
            if sourceCooling(song.source) {
                Log.add("source cooling: \(song.source) 连续失败，10 分钟内走兜底")
                return try await fallbackAnywhere(song)
            }
            throw error
        }
    }

    /// 2027-01-02：并行竞速取链——主链路（QQ/网易/酷我/咪咕）与通用兜底（咪咕/聚合站/小Q/酷我/网易）
    /// 同时起跑，谁先给出能播的地址就用谁，另一条立即取消。
    /// 以前是「主链路失败或冷却才串行开始兜底」，主链路一慢，用户就得对着转圈等十几秒。
    /// 返回 (地址, 是否已通过假音频校验)：兜底路线内部的 accept() 会验，主链路没验，由调用方补验。
    private static func raceResolve(_ song: Song, quality: String?) async throws -> (String, Bool) {
        try await withThrowingTaskGroup(of: Result<(String, Bool), Error>.self) { group in
            group.addTask {
                do {
                    let u = try await resolveInner(song, quality: quality)
                    return .success((u, false))
                } catch { return .failure(error) }
            }
            group.addTask {
                // 给主链路 700ms 起跑时间：它通常 1 秒内就回来，太早起兜底只会白耗流量
                try? await Task.sleep(nanoseconds: 700_000_000)
                if Task.isCancelled { return .failure(HTTPError.empty) }
                do {
                    let u = try await fallbackAnywhere(song)
                    return .success((u, true))
                } catch { return .failure(error) }
            }
            while let res = try await group.next() {
                if case .success(let v) = res {
                    group.cancelAll()
                    return v
                }
            }
            throw HTTPError.empty
        }
    }

    private static func resolveInner(_ song: Song, quality: String? = nil) async throws -> String {
        // 注意：不要用 song.url 直接播。咪咕这类直链带时间戳、
        // 一旦落盘到队列，下次启动就是死链，而且因为 url 非空会跳过重新取址。
        // 所以每一次播放都重新解析，靠 MusicEngine 的内存缓存兜住 10 分钟内的重复请求。

        // 源级熔断中的源直接走通用兜底（酷我/酷狗有专用链路，不参与）
        if song.source != SourceID.kuwo && song.source != SourceID.kugou && sourceCooling(song.source) {
            return try await fallbackAnywhere(song)
        }

        // 酷我自己最稳，不绕弯（失败才换源）
        if song.source == SourceID.kuwo, !song.id.hasPrefix(JBSou.mark) {
            // 用户选了档位就按档位取（320k / 192k / 128k，实测三档都真实可用）
            if let u = try? await KuwoClient.resolve(rid: song.id, br: kuwoBR(quality)) { return u }
            return try await fallbackAnywhere(song)
        }

        // 用户自己加的音源（粘链接那种）：声明了能解这个平台就让它先试，
        // 比如星海的酷狗整首 320k，比聚合站按名重搜更准，也不会串成翻唱版本。
        if let u = await CustomSources.shared.tryResolve(song) { return u }

        // 酷狗只拿到 hash，官方取址要签名，直接走聚合站按名重搜
        // （顺序里把 QQ/酷狗放前面：它们给的常是原曲，网易那条常是别人的翻唱）
        if song.source == SourceID.kugou {
            if let u = await JBSou.pick(song, kinds: [.kugou, .qq, .netease, .kuwo]) { return u }
            return try await fallbackAnywhere(song)
        }

        // 远程配置定义的热更新音源：JS 插件优先，其次声明式 resolve 规则
        let remote = await MainActor.run(body: { RemoteSources.shared.source(song.source) })
        if let rs = remote, rs.isJS {
            if let u = await JsPluginEngine.shared.resolve(song, src: rs) { return u }
            return try await fallbackAnywhere(song)
        }
        if let spec = remote?.resolve {
            if let u = try? await RemoteRunner.resolve(song, spec: spec) { return u }
            return try await fallbackAnywhere(song)
        }

        // 聚合站给的结果自带 sign，直接跟随 302 最快；过期了再按名重搜
        if song.id.hasPrefix(JBSou.mark) {
            if let u = try? await JBSou.resolve(song.id) { return u }
            return try await fallbackAnywhere(song)
        }

        do {
            switch song.source {
            case SourceID.qq: return try await QQClient.resolve(mid: song.id, quality: quality)
            case SourceID.netease: return try await NeteaseClient.resolve(id: song.id, quality: quality)
            case SourceID.migu: return try await MiguClient.resolve(song, br: quality == "128" ? 128 : 320)
            default: throw HTTPError.empty
            }
        } catch {
            // QQ / 网易主链路失败时，先试一次小Q聚合网关（免登录，可返整首 FLAC）；失败再走通用兜底
            if song.source == SourceID.qq || song.source == SourceID.netease,
               let u = await XiaoQClient.resolve(song, quality: quality) { return u }
            return try await fallbackAnywhere(song)
        }
    }

    /// 酷我码率参数：只支持 MP3 三档；无损/未指定都落回 320k
    static func kuwoBR(_ quality: String?) -> String {
        switch quality {
        case "128": return "128kmp3"
        case "192": return "192kmp3"
        default: return "320kmp3"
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
            let rs = await MainActor.run(body: { RemoteSources.shared.source(src) })
            if let rs, rs.isJS {
                return await JsPluginEngine.shared.search(kw, src: rs)
            }
            if let spec = rs?.search {
                return await RemoteRunner.search(kw, spec: spec, sourceID: src)
            }
            return []
        }
    }

    // MARK: - 换源兜底
    //
    // 失败的不是「这个源挂了」，而是「这一首在这个源上确实没有版权」。
    // 以前只退到酷我一条：酷我搜「晴天」第一条是「KTV版伴奏」，
    // 拿它的 rid 去取址，回来一张「请下载酷我音乐」的网页，于是整首直接报错。
    //
    // 现在按「命中率 × 音质」排四条路，逐条验真音频，任何一条成功就播：
    //   1. 咪咕  一次请求直接给直链，实测主流歌曲命中率最高（且是原曲）
    //   2. 聚合站 QQ → 酷狗 → 网易 → 酷我，覆盖剩下的大部分
    //   3. 酷我按名重搜（多个候选 + 版本过滤 + 多码率）
    //   4. 网易官方搜索 + 外链（免费歌能直接 302 到 CDN）
    //
    // 15 秒预算：一首死歌不该让用户对着转圈等到天荒地老。

    static func fallbackAnywhere(_ song: Song) async throws -> String {
        let started = Date()
        func room() -> Bool { Date().timeIntervalSince(started) < 18 }

        // 每条候选都要过两道闸：不是网页、也不是提示音。
        // 第二道（时长）是这次补的——「仅在酷我手机端播放」就是一段语音，
        // 前一道闸拦不住它。
        func accept(_ u: String?) async -> String? {
            guard let u, !u.isEmpty else { return nil }
            if await AudioProbe.isFake(u, expected: song.duration) { return nil }
            return u
        }

        // 1) 咪咕：一次查询回歌名/歌手/时长/直链，最快
        var cand = try? await MiguClient.resolve(song)
        if let u = await accept(cand) { return u }

        // 2) 聚合站
        if room() {
            cand = await JBSou.pick(song, kinds: [.qq, .kugou, .netease, .kuwo])
            if let u = await accept(cand) { return u }
        }

        // 2.5) 小Q聚合网关：同源/跨源候选都试一遍高码率（慢或 502 就继续，不拖死后面）
        if room() {
            cand = await XiaoQClient.pick(song)
            if let u = await accept(cand) { return u }
        }

        // 3) 酷我：搜回来按分数挑，逐个试
        if room() {
            cand = await pickFromKuwo(song)
            if let u = await accept(cand) { return u }
        }

        // 4) 网易官方搜索 + 外链
        if room() {
            cand = await pickFromNetease(song)
            if let u = await accept(cand) { return u }
        }

        throw HTTPError.empty
    }

    /// 跨源同名判定。名称必须对得上，歌手不符直接判负（那是翻唱），
    /// 时长能对上再加分。
    static func matchScore(_ hit: Song, _ want: Song) -> Int {
        let n = Song.normalize(hit.name)
        let wn = Song.normalize(want.name)
        guard !wn.isEmpty else { return -1 }

        var v = 0
        if n == wn { v += 6 }
        else if !n.isEmpty, n.contains(wn) || wn.contains(n) { v += 2 }
        else { return -1 }

        let a = Song.normalize(hit.artist)
        let wa = Song.normalize(want.artist)
        if !wa.isEmpty, !a.isEmpty {
            if a.contains(wa) || wa.contains(a) { v += 4 } else { v -= 3 }
        }

        if want.duration > 1, hit.duration > 1 {
            let d = abs(hit.duration - want.duration)
            if d <= 3 { v += 3 }
            else if d <= 8 { v += 1 }
            else if d > 30 { v -= 4 }
        }
        return v
    }

    /// 酷我按名重搜。候选池通常有十几个（原曲、伴奏、翻唱、DJ 版都在里面），
    /// 以前只看第一条，一条不对就整首失败；现在按分数排序逐个试。
    static func pickFromKuwo(_ song: Song) async -> String? {
        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        guard let hits = try? await KuwoClient.search(q), !hits.isEmpty else { return nil }

        let ranked = hits
            // 目标里没有的版本词（伴奏/KTV/翻唱/Live…）一律不要：
            // 这类地址经常能正常出声，但放出来根本不是用户点的那首
            .filter { !VersionTag.hasExtraTag(candidate: $0.name, than: song.name) }
            .map { (song: $0, score: matchScore($0, song)) }
            .filter { $0.score >= 4 }
            .sorted { $0.score > $1.score }

        let t0 = Date()
        for cand in ranked.prefix(4) {
            // 每个候选最多给 8 秒，别让一首死歌把整条链路拖成转圈
            if Date().timeIntervalSince(t0) > 8 { break }
            if let u = try? await KuwoClient.resolve(rid: cand.song.id) { return u }
        }
        return nil
    }

    /// 网易官方搜索（免登录、免签名），再走外链 302。
    /// 免费歌能直接播；VIP 歌会跳 404 页，由 NeteaseClient.resolve 挡掉。
    static func pickFromNetease(_ song: Song) async -> String? {
        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        let u = "https://music.163.com/api/search/get?s=\(HTTP.escape(q))&type=1&limit=10"
        guard let root = try? await HTTP.json(u, referer: "https://music.163.com/") else { return nil }
        guard let rows = J.arr(J.value(root, "result.songs")) else { return nil }

        var cands: [Song] = []
        for row in rows {
            guard let d = J.dict(row) else { continue }
            let id = J.string(d["id"])
            guard !id.isEmpty else { continue }
            let artists = (J.arr(d["artists"]) ?? [])
                .compactMap { J.dict($0) }
                .map { Entities.decode(J.string($0["name"])) }
                .filter { !$0.isEmpty }
                .joined(separator: "/")
            cands.append(Song(
                id: id,
                name: Entities.decode(J.string(d["name"])),
                artist: artists,
                album: "",
                cover: "",
                duration: J.double(J.value(d, "duration")) / 1000.0,
                source: SourceID.netease
            ))
        }

        let ranked = cands
            .filter { !VersionTag.hasExtraTag(candidate: $0.name, than: song.name) }
            .map { (song: $0, score: matchScore($0, song)) }
            .filter { $0.score >= 4 }
            .sorted { $0.score > $1.score }

        for c in ranked.prefix(3) {
            if let url = try? await NeteaseClient.resolve(id: c.song.id) { return url }
        }
        return nil
    }
}
