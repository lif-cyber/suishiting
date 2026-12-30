import Foundation
import CoreFoundation

// MARK: - 错误
enum HTTPError: LocalizedError {
    case badURL
    case status(Int)
    case empty
    /// 地址能通，但回的是网页而不是音频（没版权时的「请下载客户端」页）
    case notAudio
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "地址不合法"
        case .status(let code): return "HTTP \(code)"
        case .empty: return "空响应"
        case .notAudio: return "取到的是网页，不是音频"
        case .decode(let head): return "解析失败：\(head)"
        }
    }
}

// MARK: - 网络客户端
// 网页版靠 JSONP 绕跨域；原生没这个限制，但接口仍会吐 callback(...) 外壳，所以照样要剥壳
enum HTTP {
    static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpShouldSetCookies = false
        return URLSession(configuration: c)
    }()

    static func data(_ url: String, headers: [String: String] = [:], referer: String? = nil, timeout: Double = 15) async throws -> Data {
        guard let u = URL(string: url) else { throw HTTPError.badURL }
        var req = URLRequest(url: u)
        req.timeoutInterval = timeout
        var h: [String: String] = [
            "User-Agent": ua,
            "Accept": "*/*",
            "Accept-Language": "zh-CN,zh;q=0.9"
        ]
        for (k, v) in headers { h[k] = v }
        if let referer { h["Referer"] = referer }
        req.allHTTPHeaderFields = h

        let (d, resp) = try await session.data(for: req)
        if let r = resp as? HTTPURLResponse, !(200...299).contains(r.statusCode) {
            throw HTTPError.status(r.statusCode)
        }
        if d.isEmpty { throw HTTPError.empty }
        return d
    }

    /// 表单 POST。聚合站（jbsou 一类）只认 x-www-form-urlencoded，且必须带自定义头
    static func postForm(
        _ url: String,
        fields: [String: String],
        headers: [String: String] = [:]
    ) async throws -> Data {
        guard let u = URL(string: url) else { throw HTTPError.badURL }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        var h: [String: String] = [
            "User-Agent": ua,
            "Accept": "application/json, text/javascript, */*; q=0.01",
            "Accept-Language": "zh-CN,zh;q=0.9",
            "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8"
        ]
        for (k, v) in headers { h[k] = v }
        req.allHTTPHeaderFields = h
        req.httpBody = fields
            .map { "\($0.key)=\(escape($0.value))" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (d, resp) = try await session.data(for: req)
        if let r = resp as? HTTPURLResponse, !(200...299).contains(r.statusCode) {
            throw HTTPError.status(r.statusCode)
        }
        if d.isEmpty { throw HTTPError.empty }
        return d
    }

    /// 原样发一段表单体（远程音源配置里 body 是模板拼出来的，不能拆成字典）
    static func postBody(_ url: String, body: String, headers: [String: String] = [:]) async throws -> Any {
        guard let u = URL(string: url) else { throw HTTPError.badURL }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        var h: [String: String] = [
            "User-Agent": ua,
            "Accept": "application/json, text/javascript, */*; q=0.01",
            "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8"
        ]
        for (k, v) in headers { h[k] = v }
        req.allHTTPHeaderFields = h
        req.httpBody = body.data(using: .utf8)

        let (d, resp) = try await session.data(for: req)
        if let r = resp as? HTTPURLResponse, !(200...299).contains(r.statusCode) {
            throw HTTPError.status(r.statusCode)
        }
        guard !d.isEmpty else { throw HTTPError.empty }
        return try JSONSerialization.jsonObject(with: d, options: [.allowFragments])
    }

    static func text(_ url: String, headers: [String: String] = [:], referer: String? = nil, timeout: Double = 15) async throws -> String {
        decode(try await data(url, headers: headers, referer: referer, timeout: timeout))
    }

    static func json(_ url: String, headers: [String: String] = [:], referer: String? = nil, timeout: Double = 15) async throws -> Any {
        let raw = try await text(url, headers: headers, referer: referer, timeout: timeout)
        let stripped = JSONP.strip(raw)
        guard let d = stripped.data(using: .utf8) else { throw HTTPError.empty }
        do {
            return try JSONSerialization.jsonObject(with: d)
        } catch {
            throw HTTPError.decode(String(stripped.prefix(120)))
        }
    }

    /// 一串镜像地址按序试，全挂才抛最后一个错误
    @discardableResult
    static func firstJSON(
        _ urls: [String],
        headers: [String: String] = [:],
        referer: String? = nil
    ) async throws -> Any {
        var lastError: Error = HTTPError.empty
        for u in urls {
            do {
                return try await json(u, headers: headers, referer: referer)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// 国内接口不少是 GB18030，UTF-8 解不开再退 GB
    static func decode(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8), !s.contains("\u{FFFD}") { return s }
        let gbRaw = UInt32(CFStringEncodings.GB_18030_2000.rawValue)
        let cfEnc = CFStringEncoding(gbRaw)
        let nsEnc = CFStringConvertEncodingToNSStringEncoding(cfEnc)
        if let s = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    /// 严格转义，避免 & + = ? # 把 query 拆坏
    /// 校验一个地址到底是不是音频。
    /// 酷我这类站对免费账号会返回一张「请下载客户端」的网页，
    /// 状态码是 200、Content-Type 是 text/html——不验证的话
    /// AVPlayer 会把它当音频播，用户就只听到没声。
    private static var audioOK: [String: Date] = [:]
    private static let audioLock = NSLock()

    static func looksLikeAudio(_ raw: String) async -> Bool {
        // 验证过的地址记 10 分钟。一首歌要被验证好几次
        // （起播、预取、重试），不缓存等于每次都多花一百多毫秒。
        audioLock.lock()
        if let at = audioOK[raw], Date().timeIntervalSince(at) < 600 {
            audioLock.unlock()
            return true
        }
        audioLock.unlock()

        guard let url = URL(string: raw) else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")

        // 验证不了就放行。网络抖动、超时、CDN 拒绝 HEAD 都不该把一首好歌判死——
        // 真播不出来 AVPlayer 那边会失败并自动跳下一首，代价比误杀小得多。
        // 只有「明确看到是 html/json」才拒绝。
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode < 400 else { return true }

        let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if ct.contains("text/html") || ct.contains("application/json") { return false }

        // 看内容本身，别只信 Content-Type。
        // 酷我的「当前歌曲仅在酷我音乐手机端播放」提示页有时不带标准
        // Content-Type，光看头部会漏过去。HTML/JSON 的首个非空白字节
        // 是 < { [ 之一，音频则是 ID3 / 0xFF / fLaC / OggS / RIFF / ftyp。
        if let first = data.prefix(32).first(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 }) {
            if first == 0x3C || first == 0x7B || first == 0x5B {
                return false
            }
        }

        let ok = ct.contains("audio") || ct.contains("octet-stream") || ct.isEmpty
        if ok {
            audioLock.lock()
            audioOK[raw] = Date()
            if audioOK.count > 240 {
                let cutoff = Date().addingTimeInterval(-600)
                audioOK = audioOK.filter { $0.value > cutoff }
            }
            audioLock.unlock()
        }
        return ok
    }

    static func escape(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#%")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

// MARK: - URL 安全编码
// 部分源（如咪咕）返回的直链路径里直接带中文，例如 /2009年06月26日…/，
// URL(string:) 碰到非 ASCII 会返回 nil，播放器就静默失败。这里只编码非 ASCII，
// 保留 ://?#&= 这些结构字符，避免把本来就正确的地址改坏。
enum URLSafe {
    private static let allowed: CharacterSet = {
        var cs = CharacterSet()
        cs.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        cs.insert(charactersIn: "-._~:/?#[]@!$&'()*+,;=%")
        return cs
    }()

    static func encode(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    static func url(_ raw: String) -> URL? {
        if let u = URL(string: raw) { return u }
        return URL(string: encode(raw))
    }
}

// MARK: - JSONP 剥壳
enum JSONP {
    static func strip(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("\u{FEFF}") { t.removeFirst() }
        if t.hasPrefix("{") || t.hasPrefix("[") { return t }
        guard let start = t.firstIndex(where: { $0 == "{" || $0 == "[" }),
              let end = t.lastIndex(where: { $0 == "}" || $0 == "]" }),
              start <= end else {
            return t
        }
        return String(t[start...end])
    }
}

// MARK: - 取值工具
// 各音源返回结构千奇百怪，用这几个 helper 统一兜底，避免到处 as? 嵌套
enum J {
    static func dict(_ any: Any?) -> [String: Any]? {
        any as? [String: Any]
    }

    static func arr(_ any: Any?) -> [Any]? {
        any as? [Any]
    }

    static func string(_ any: Any?) -> String {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    static func double(_ any: Any?) -> Double {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) ?? 0 }
        return 0
    }

    static func int(_ any: Any?) -> Int {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) ?? 0 }
        return 0
    }

    /// 按路径取，支持 a.b.0.c 这种
    static func value(_ root: Any?, _ path: String) -> Any? {
        var cur: Any? = root
        for seg in path.split(separator: ".") {
            let key = String(seg)
            if let dict = cur as? [String: Any] {
                cur = dict[key]
            } else if let arr = cur as? [Any], let i = Int(key), i >= 0, i < arr.count {
                cur = arr[i]
            } else {
                return nil
            }
        }
        return cur
    }
}
