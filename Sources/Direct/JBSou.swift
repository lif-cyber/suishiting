import Foundation

// MARK: - 聚合站（jbsou.cn）
//
// 它自己把网易云 / 酷我 / 酷狗 / QQ 的搜索和取址都做完了，我们只要发一个表单，
// 再跟随一次 302 就能拿到 CDN 直链。2026-12 实测四条源全部 206 可播，
// 酷狗甚至直接吐 FLAC，而 QQ 是官方接口（purl 恒空）全线失效之后唯一还能走通的活路。
//
// 两个必须处理的坑：
// 1. 反爬：首页是一段 JS，`document.cookie="mk_visit=..."`，不带这个 cookie 搜索一律
//    403「请刷新页面后重试」。所以这里自己抓一次，缓存 20 分钟，403 时强制刷新一次。
// 2. 限频：api.php 大约 20 次/分钟就回 429。取址因此带一次退避重试，
//    再失败就交给上层换源，而不是傻等。
//
// 定位：补位 + 加固，不做唯一来源。它挂了还有酷我 / 咪咕两条本地实现兜着。

enum JBSou {
    static let base = "https://www.jbsou.cn/"
    /// 存进 Song.id 的前缀，用来区分「聚合站的相对地址」和「各平台自己的 id」
    static let mark = "jb|"

    enum Kind: String {
        case netease, kuwo, kugou, qq
    }

    // MARK: cookie

    private static let lock = NSLock()
    private static var cookieValue: String = ""
    private static var cookieAt: Date = .distantPast
    private static let cookieTTL: TimeInterval = 20 * 60

    /// 抓 / 复用 mk_visit。force = true 时无视缓存重新抓
    private static func cookie(force: Bool) async throws -> String {
        lock.lock()
        let cached = cookieValue
        let at = cookieAt
        lock.unlock()

        if !force, !cached.isEmpty, Date().timeIntervalSince(at) < cookieTTL { return cached }

        let html = try await HTTP.text(base, headers: [
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
        ])
        guard let r = html.range(of: "mk_visit=") else { throw HTTPError.empty }

        // 截到 ; 或引号为止，别把后面的 path=/ 一起吞进去
        var v = ""
        for ch in html[r.upperBound...] {
            if ch == ";" || ch == "\"" || ch == "'" || ch == "\n" { break }
            v.append(ch)
        }
        guard !v.isEmpty else { throw HTTPError.empty }

        let header = "mk_visit=" + v
        lock.lock()
        cookieValue = header
        cookieAt = Date()
        lock.unlock()
        return header
    }

    // MARK: 搜索

    static func search(_ keyword: String, kind: Kind, page: Int = 1) async throws -> [Song] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return [] }
        let rows = try await rows(kw, kind: kind, retried: false)
        return rows.compactMap { song(from: $0, kind: kind) }
    }

    private static func rows(_ kw: String, kind: Kind, page: Int = 1, retried: Bool) async throws -> [Any] {
        let ck = try await cookie(force: retried)
        let data = try await HTTP.postForm(
            base,
            fields: ["input": kw, "filter": "name", "type": kind.rawValue, "page": String(page)],
            headers: [
                "Cookie": ck,
                "X-Requested-With": "XMLHttpRequest",
                "Origin": "https://www.jbsou.cn",
                "Referer": base
            ]
        )

        let text = JSONP.strip(HTTP.decode(data))
        guard let raw = text.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        else { throw HTTPError.decode(String(text.prefix(120))) }

        // 业务错误一律 200 + code:403，靠 body 区分是「不支持该站」还是「cookie 过期」
        if J.int(root["code"]) == 403 {
            let message = J.string(root["error"])
            if !retried { return try await rows(kw, kind: kind, page: page, retried: true) }
            throw HTTPError.decode(message.isEmpty ? "403" : message)
        }
        return J.arr(root["data"]) ?? []
    }

    private static func song(from raw: Any, kind: Kind) -> Song? {
        guard let d = J.dict(raw) else { return nil }
        let path = J.string(d["url"])
        let name = Entities.decode(J.string(d["name"]))
        guard !path.isEmpty, !name.isEmpty else { return nil }

        // 聚合站的歌手字段用 "/" 分隔多人，换成常规写法，去重才能和别的源对上
        let artist = Entities.decode(J.string(d["artist"]))
            .replacingOccurrences(of: "/", with: ", ")
            .trimmingCharacters(in: .whitespaces)

        var cover = J.string(d["cover"])
        if !cover.isEmpty, !cover.hasPrefix("http") { cover = base + cover }

        return Song(
            id: mark + path,
            name: name,
            artist: artist,
            album: Entities.decode(J.string(d["album"])),
            cover: cover,
            duration: 0,          // 聚合站不返回时长，同名判定退化成「歌名相等」
            source: sourceID(kind)
        )
    }

    private static func sourceID(_ kind: Kind) -> String {
        switch kind {
        case .netease: return SourceID.netease
        case .kuwo: return SourceID.kuwo
        case .kugou: return SourceID.kugou
        case .qq: return SourceID.qq
        }
    }

    // MARK: 取址

    /// path 是搜索结果里的相对地址（api.php?get=url&type=kw&id=..&sign=..&t=..）。
    /// sign 有时效，所以这个 id 只适合当场播放；过期了就走 pick() 重搜。
    static func resolve(_ idOrPath: String) async throws -> String {
        var path = idOrPath
        if path.hasPrefix(mark) { path = String(path.dropFirst(mark.count)) }
        if path.hasPrefix("http") { return path }
        guard let u = URL(string: base + path) else { throw HTTPError.badURL }
        return try await follow(u, retried: false)
    }

    /// 跟随 302 到 CDN。
    /// 这里刻意不用 HEAD：实测 api.php 对 HEAD 直接掐连接（curl 回 000），
    /// 改用带 Range 的 GET 只取 1 个字节，顺带还能用 Content-Type 挡掉错误页。
    private static func follow(_ url: URL, retried: Bool) async throws -> String {
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue(HTTP.ua, forHTTPHeaderField: "User-Agent")
        req.setValue(base, forHTTPHeaderField: "Referer")
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")

        let (body, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw HTTPError.empty }

        if http.statusCode == 429 {
            guard !retried else { throw HTTPError.status(429) }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            return try await follow(url, retried: true)
        }
        guard http.statusCode < 400 else { throw HTTPError.status(http.statusCode) }

        // 没版权/出错时是 200 + 一页 HTML，别当音频丢给播放器
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if type.contains("text/html") || body.starts(with: [0x3C]) { throw HTTPError.empty }

        guard let final = http.url?.absoluteString,
              final != url.absoluteString,
              !final.contains("jbsou.cn")
        else { throw HTTPError.empty }
        return final
    }

    // MARK: 兜底

    /// 按「歌名 歌手」在聚合站重搜一遍再取址。给官方接口失效的源（QQ）和
    /// sign 过期的结果接住。限定 kinds 是有意的：酷狗那侧经常回 FLAC / octet-stream，
    /// 明确要 mp3 的场合就把它排在最后。
    ///
    /// 聚合站按歌名搜，翻唱/改编会一起回来（搜「晴天」第一条常是 RyaVocal 的翻唱），
    /// 所以这里必须打分：歌名对得上给基础分，歌手对得上再加权重，歌手明显不符直接扣分。
    /// 音质偏好决定「先问哪个源」。
    /// 说实话，聚合站的 api.php 不吃音质参数（我们实测过 &br=320 毫无差别），
    /// 所以这里不是「指定码率」，而是「猜测哪个源更可能给到想要的规格」：
    /// 酷狗那侧最常回无损 FLAC，其余情况按「原曲命中率」排 ——
    /// 网易那条经常回翻唱（搜「晴天」第一条是 RyaVocal 版），所以放最后。
    static func preferredKinds() async -> [Kind] {
        let quality = await MainActor.run { Library.shared.prefs.quality }
        if quality == "lossless" {
            return [.kugou, .qq, .kuwo, .netease]
        }
        return [.qq, .kugou, .kuwo, .netease]
    }

    /// 按「歌名 歌手」在聚合站重搜一遍再取址。
    ///
    /// 三个硬约束，缺一个就会出现「明明点了周杰伦，放出来是别人翻唱」：
    ///   1. 名称必须对得上，歌手不符直接判负；
    ///   2. 目标里没有的版本词（伴奏/KTV/Live/翻唱…）一律不要；
    ///   3. 第一名取址失败时继续试第二名，不要一条不通就整首放弃。
    static func pick(_ song: Song, kinds: [Kind]? = nil) async -> String? {
        let order: [Kind]
        if let kinds {
            order = kinds
        } else {
            order = await preferredKinds()
        }
        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        let wantName = Song.normalize(song.name)
        let wantArtist = Song.normalize(song.artist)

        func score(_ hit: Song) -> Int {
            let n = Song.normalize(hit.name)
            var v = 0
            if n == wantName { v += 4 }
            else if !n.isEmpty, n.contains(wantName) || wantName.contains(n) { v += 1 }
            else { return -1 }

            let a = Song.normalize(hit.artist)
            if !wantArtist.isEmpty, !a.isEmpty {
                if a.contains(wantArtist) || wantArtist.contains(a) { v += 3 }
                else { v -= 2 }   // 歌名对、歌手不对 = 翻唱，宁可换源
            }

            // 时长是最后一道保险：同名同歌手也可能是现场版/伴奏版，差太多就别硬放
            if song.duration > 1, hit.duration > 1 {
                let diff = abs(hit.duration - song.duration)
                if diff <= 3 { v += 2 }
                else if diff <= 8 { v += 1 }
                else if diff > 45 { v -= 3 }
            }
            return v
        }

        let t0 = Date()
        for kind in order {
            // 聚合站一次搜索 + 一次取址就要两三秒，四个源轮下来太久，给个总预算
            if Date().timeIntervalSince(t0) > 12 { break }
            guard let hits = try? await search(q, kind: kind), !hits.isEmpty else { continue }
            let ranked = hits
                .filter { !VersionTag.hasExtraTag(candidate: $0.name, than: song.name) }
                .map { (song: $0, score: score($0)) }
                .filter { $0.score >= 2 }
                .sorted { $0.score > $1.score }

            for cand in ranked.prefix(2) {
                if let u = try? await resolve(cand.song.id), await HTTP.looksLikeAudio(u) {
                    return u
                }
            }
        }
        return nil
    }
}
