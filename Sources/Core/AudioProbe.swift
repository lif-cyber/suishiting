import Foundation
import AVFoundation

/// 判断一个直链到底是「歌」还是「一段提示语音 / 试听片段」。
///
/// 这是「当前歌曲仅在酷我音乐手机端最新版可播放」的真正来源：
/// 酷我（酷狗有时也是）对无版权或付费歌曲**不返回错误码**，而是给一个
/// 200 + `audio/mpeg` + ID3 开头的**提示语音频**，女声念完这一句就结束。
/// 也就是说它不是网页，`looksLikeAudio` 的 Content-Type 和首字节检查
/// 全都判它合法，AVPlayer 也正常播——只是播出来是那句话。
///
/// 唯一露馅的地方是**时长**：歌曲本身三四分钟，提示音只有十几秒。
/// 所以拿到直链后再问一次真实时长，短得离谱就判定为假，继续换源。
enum AudioProbe {

    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// 同一个地址只探一次。一首歌会经历「起播 → 预取下一首 → 失败重试」，
    /// 每步都读一遍 moov 太浪费；探测失败也记下来，别反复等超时。
    private static var cache: [String: Double] = [:]
    private static let lock = NSLock()

    /// 读真实音频时长。读不出来返回 nil（网络问题不该把一首好歌判死）。
    static func realDuration(_ raw: String, timeout: Double = 3.5) async -> Double? {
        lock.lock()
        let hit = cache[raw]
        lock.unlock()
        if let hit { return hit > 0 ? hit : nil }

        guard let url = URLSafe.url(raw) else { return nil }

        var headers: [String: String] = ["User-Agent": ua]
        if let host = url.host {
            if host.contains("kuwo.cn") { headers["Referer"] = "https://www.kuwo.cn/" }
            else if host.contains("kugou.com") { headers["Referer"] = "https://www.kugou.com/" }
            else if host.contains("126.net") || host.contains("127.net") { headers["Referer"] = "https://music.163.com/" }
            else if host.contains("qq.com") || host.contains("gtimg") { headers["Referer"] = "https://y.qq.com/" }
            else if host.contains("migu.cn") { headers["Referer"] = "https://music.migu.cn/" }
        }

        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])

        // 探测必须有时限：某些 CDN 读 moov 会挂住十几秒，
        // 不能为了验一首歌把起播拖成转圈。
        let seconds = await withTaskGroup(of: Double?.self) { group in
            group.addTask {
                guard let d = try? await asset.load(.duration) else { return nil }
                let s = CMTimeGetSeconds(d)
                return (s.isFinite && s > 0.5) ? s : nil
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }
            var out: Double?
            for await r in group {
                if let r { out = r }
                group.cancelAll()
                break
            }
            return out
        }

        lock.lock()
        if cache.count > 240 { cache.removeAll() }
        cache[raw] = seconds ?? -1
        lock.unlock()
        return seconds
    }

    /// expected 是歌曲本身的时长（榜单/搜索接口给的，可能为 0）。
    /// 只有「本来就是长歌」的情况才判：短视频、几十秒的纯音乐不该被误杀。
    static func isFake(_ raw: String, expected: Double) async -> Bool {
        guard expected >= 90 else { return false }
        guard let real = await realDuration(raw) else { return false }
        // 正常歌曲偶尔有 20~30 秒的前奏误差，但不会只剩三分之一。
        // 低于 35 秒或不到标称的一半，基本就是提示音 / 试听片段。
        return real < max(35, expected * 0.45)
    }

    // MARK: - 实际规格探测（2026-12-28 音质整改 D3：取链后把真实规格写进诊断日志）

    /// HEAD 读 Content-Length（URLSession 自动跟随 302），拿不到返回 nil；给无损档做体积门槛与码率换算
    static func headBytes(_ raw: String, timeout: Double = 6) async -> Int64? {
        guard let url = URLSafe.url(raw) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = timeout
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        if let host = url.host {
            if host.contains("kuwo.cn") { req.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer") }
            else if host.contains("kugou.com") { req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("126.net") || host.contains("127.net") { req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("qq.com") || host.contains("gtimg") { req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("migu.cn") { req.setValue("https://music.migu.cn/", forHTTPHeaderField: "Referer") }
        }
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return nil }
        guard let v = http.value(forHTTPHeaderField: "Content-Length"), let n = Int64(v), n > 0 else { return nil }
        return n
    }

    /// 真实规格文案（格式 · 码率 · 体积）。时长拿不到就只写格式和体积，不瞎编码率
    static func specLine(_ raw: String) async -> String? {
        let bytes = await headBytes(raw)
        let dur = await realDuration(raw)
        let fmt = formatName(raw)
        var parts: [String] = []
        if !fmt.isEmpty { parts.append(fmt) }
        if let b = bytes, let d = dur, d > 1 {
            parts.append("\(Int((Double(b) * 8.0 / d / 1000.0).rounded()))kbps")
            parts.append(String(format: "%.1fMB", Double(b) / 1048576.0))
        } else if let b = bytes {
            parts.append(String(format: "%.1fMB", Double(b) / 1048576.0))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// 容器格式：看直链路径后缀（CDN 常见 .flac / .mp3 / .m4a）
    static func formatName(_ raw: String) -> String {
        let s = (raw.split(separator: "?").first.map(String.init) ?? raw).lowercased()
        if s.hasSuffix(".flac") { return "FLAC" }
        if s.hasSuffix(".m4a") || s.hasSuffix(".mp4") || s.hasSuffix(".aac") { return "M4A" }
        if s.hasSuffix(".mp3") { return "MP3" }
        if s.hasSuffix(".ogg") { return "OGG" }
        return ""
    }
}
