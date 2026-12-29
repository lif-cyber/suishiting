import Foundation

/// 小Q lxgateway 聚合网关：免登录，服务端轮换多个上游，QQ/网易高码率补强
/// （2026-12-29 实测：QQ 晴天/网易翻唱版可返 24bit FLAC 整首）。
/// 只作为高码率候选：慢或 502 就返回 nil，交给后面的源，不拖慢起播。
enum XiaoQClient {
    private static let endpoint = "https://lx.ozewa.icu/eJLebOEWXfFfb3iGljgDfkYj/api/resolve"

    /// 单曲直取：仅 QQ / 网易，其他源返回 nil。
    static func resolve(_ song: Song, quality: String? = nil) async -> String? {
        let source: String
        if song.source == SourceID.qq { source = "tx" }
        else if song.source == SourceID.netease { source = "wy" }
        else { return nil }
        let id = song.id
        guard !id.isEmpty else { return nil }

        let type: String
        if quality == "lossless" { type = "flac" }
        else if quality == "128" { type = "128k" }
        else { type = "320k" }

        let payload: [String: Any] = [
            "source": source,
            "action": "musicUrl",
            "info": [
                "type": type,
                "musicInfo": ["songmid": id]
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload),
              let url = URL(string: endpoint) else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 7
        req.setValue(HTTP.ua, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              ((root["code"] as? NSNumber)?.intValue ?? -1) == 0,
              let raw = root["url"] as? String, raw.hasPrefix("http") else { return nil }

        return raw.hasPrefix("http://") ? "https://" + String(raw.dropFirst(7)) : raw
    }

    /// 跨源兜底：同源先试，失败后按歌名+歌手匹配 QQ/网易候选，再交给网关取高码率。
    static func pick(_ song: Song, quality: String? = nil) async -> String? {
        if let u = await resolve(song, quality: quality) { return u }

        let q = song.artist.isEmpty ? song.name : "\(song.name) \(song.artist)"
        var cands: [Song] = []
        if song.source != SourceID.qq, let hits = try? await QQClient.search(q) { cands += hits }
        if song.source != SourceID.netease, let hits = try? await NeteaseClient.search(q) { cands += hits }
        guard !cands.isEmpty else { return nil }

        let ranked = cands
            .filter { !VersionTag.hasExtraTag(candidate: $0.name, than: song.name) }
            .map { (song: $0, score: SourceRegistry.matchScore($0, song)) }
            .filter { $0.score >= 7 }        // 歌名命中 + 歌手相符，避开同名翻唱
            .sorted { $0.score > $1.score }

        for c in ranked.prefix(3) {
            if let u = await resolve(c.song, quality: quality) { return u }
        }
        return nil
    }
}