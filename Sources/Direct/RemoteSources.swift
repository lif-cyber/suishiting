import Foundation
import Combine

// MARK: - 远程音源配置（热更新）
//
// 目的：接口改了就改仓库里的 sources.json，App 启动拉到新配置即可生效，
// 不用重新编译、不用重新签名（免费签名 7 天一次，能省一次是一次）。
//
// 只描述「类 REST」接口：拼 URL、带请求头、取 JSON 里的字段。
// 不做任意代码执行——那需要 JS 引擎，风险和成本都不是一个量级。

struct RemoteConfig: Codable {
    var version: Int = 0
    var updated: String = ""
    var note: String = ""
    /// 云端音源优先级顺序（id 数组）；只排序已启用音源，不影响开关与本地数据
    var order: [String] = []
    var sources: [RemoteSource] = []
    var pluginsV2: [RemoteSource] = []
    enum CodingKeys: String, CodingKey { case version, updated, note, order, sources, pluginsV2 = "plugins_v2" }
}

struct RemoteSource: Codable, Identifiable {
    var id: String
    var name: String
    var note: String = ""
    /// 默认是否开启；用户在设置里关掉后以用户为准
    var enabled: Bool = true
    /// 这个源能解哪些平台（kuwo/qq/netease/kugou/…）。
    /// 填了就能给**别的平台**的歌兜底取链，比如酷狗 hash -> 320k 整首。
    var plats: [String] = []
    /// 3.14.0 JS 插件字段：script 内联脚本或 scriptUrl 远程脚本，version 变化才重新下载
    var platform: String? = nil
    var script: String? = nil
    var scriptUrl: String? = nil
    var version: Int = 0
    var search: RemoteSearch?
    var resolve: RemoteResolve?
    /// 歌词接口（可选）：返回体按 path（默认 data.lrc）取 LRC 文本；缺省不影响旧配置
    var lyrics: RemoteResolve?

    /// 3.14.0：线上 sources.json 的 JS 插件写的是下划线 script_url，必须显式映射，
    /// 否则合成的 CodingKey 是 "scriptUrl"，远程脚本永远解不到（内联 script 不受影响）。
    enum CodingKeys: String, CodingKey {
        case id, name, note, enabled, plats, platform, script, version, search, resolve, lyrics
        case scriptUrl = "script_url"
    }
}

/// 需要先拿一个 cookie 才能用的源（jbsou 这类反爬站）
/// 首页把 cookie 写在 JS 里而不是 Set-Cookie 头，所以只能抓 HTML 再按前缀截。
struct RemoteCookie: Codable {
    var url: String = ""            // 抓 cookie 的页面
    var marker: String = ""         // 页面里的前缀，例如 "mk_visit="
    var ttl: Int = 1200             // 秒；过期重抓
}

struct RemoteSearch: Codable {
    var url: String
    var method: String = "GET"          // GET / POST
    var headers: [String: String] = [:]
    /// POST 表单体，支持 {{kw}}
    var body: String?
    var listPath: String = ""           // 例如 "data.list"
    var fields: RemoteFields
    /// 需要预热的 cookie（可选）
    var cookie: RemoteCookie?
}

struct RemoteFields: Codable {
    var id: String
    var name: String
    var artist: String = ""
    /// 歌手是对象数组时，用这个键取名字，默认 name
    var artistName: String = "name"
    var album: String = ""
    var cover: String = ""
    /// cover 是相对路径时用它拼，支持 {{cover}}
    var coverTemplate: String = ""
    var duration: String = ""
    /// s = 秒，ms = 毫秒
    var durationUnit: String = "s"
}

/// 取链前要算的签名：先把参数模板展开，再算哈希，最后当 {{sign}} 塞回 URL / body。
/// 这样酷狗那种 key=MD5(hash+"kgcloudv2")、B 站那种 hmac-sha256 都不用发版就能支持。
struct RemoteSign: Codable {
    var algo: String = "md5"        // md5 / sha1 / sha256 / hmac-sha1 / hmac-sha256 / base64 / url
    var input: String = "{{id}}"    // 参与签名的串，支持 {{id}} {{name}} {{artist}}
    var key: String = ""            // hmac 的 key（其它算法不用）
    var name: String = "sign"       // 生成后占位符叫 {{sign}}，可以改名避免撞车
}

/// 返回体是密文时先解开再取字段（很多站把地址 AES 一段再 base64）
struct RemoteDecode: Codable {
    var algo: String = ""           // base64 / aes-cbc / aes-ecb；空=不解
    var key: String = ""
    var iv: String = ""
    var encoding: String = "base64" // 密文原样是 base64 还是 hex
    var field: String = ""          // 从 JSON 的哪个字段取密文；空=整个返回体就是密文
}

struct RemoteResolve: Codable {
    var url: String
    var headers: [String: String] = [:]
    var path: String = ""               // 结果里取直链的路径
    var method: String = "GET"
    var body: String?
    /// 结果给的是相对地址时用它拼（例如 "https://www.jbsou.cn/"）
    var base: String = ""
    /// 直链还要再 302 一跳才算拿到 CDN：置 true 时跟随并返回最终地址
    var follow: Bool = false
    /// 需要预热的 cookie（可选）
    var cookie: RemoteCookie?
    /// 取链前算签名（可选）
    var sign: RemoteSign?
    /// 返回体是密文时先解（可选）
    var decode: RemoteDecode?
    /// 返回 HTML 时用正则抓地址，第 1 个分组当结果（可选）
    var regex: String = ""
}

// MARK: - 容错解码
//
// Codable 的合成实现要求键必须存在——配置文件少写一个字段就整份解析失败，
// 这对「热更新」是致命的。所以每个类型都自己写 init(from:)，缺的用默认值。

extension RemoteConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0 ?? 0
        updated = (try? c.decodeIfPresent(String.self, forKey: .updated)) ?? "" ?? ""
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? "" ?? ""
        order = (try? c.decodeIfPresent([String].self, forKey: .order)) ?? []
        var list = (try? c.decodeIfPresent([RemoteSource].self, forKey: .sources)) ?? [] ?? []
        if let v2 = try? c.decodeIfPresent([RemoteSource].self, forKey: .pluginsV2), !v2.isEmpty { list.append(contentsOf: v2) }
        sources = list
    }
}

extension RemoteSource {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? id
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? "" ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true ?? true
        plats = (try? c.decodeIfPresent([String].self, forKey: .plats)) ?? [] ?? []
        search = (try? c.decodeIfPresent(RemoteSearch.self, forKey: .search)) ?? nil ?? nil
        resolve = (try? c.decodeIfPresent(RemoteResolve.self, forKey: .resolve)) ?? nil ?? nil
        lyrics = (try? c.decodeIfPresent(RemoteResolve.self, forKey: .lyrics)) ?? nil ?? nil
        platform = try? c.decodeIfPresent(String.self, forKey: .platform)
        script = try? c.decodeIfPresent(String.self, forKey: .script)
        scriptUrl = try? c.decodeIfPresent(String.self, forKey: .scriptUrl)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 0
    }

    var isJS: Bool {
        let s1 = script ?? "", s2 = scriptUrl ?? ""
        return !s1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !s2.isEmpty
    }
}

extension RemoteSearch {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        method = (try? c.decodeIfPresent(String.self, forKey: .method)) ?? "GET" ?? "GET"
        headers = (try? c.decodeIfPresent([String: String].self, forKey: .headers)) ?? [:] ?? [:]
        body = (try? c.decodeIfPresent(String.self, forKey: .body)) ?? nil ?? nil
        listPath = (try? c.decodeIfPresent(String.self, forKey: .listPath)) ?? "" ?? ""
        fields = (try? c.decode(RemoteFields.self, forKey: .fields)) ?? RemoteFields(id: "", name: "")
        cookie = (try? c.decodeIfPresent(RemoteCookie.self, forKey: .cookie)) ?? nil ?? nil
    }
}

extension RemoteCookie {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        marker = (try? c.decode(String.self, forKey: .marker)) ?? ""
        ttl = (try? c.decodeIfPresent(Int.self, forKey: .ttl)) ?? 1200 ?? 1200
    }
}

extension RemoteFields {
    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        artist = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? "" ?? ""
        artistName = (try? c.decodeIfPresent(String.self, forKey: .artistName)) ?? "name" ?? "name"
        album = (try? c.decodeIfPresent(String.self, forKey: .album)) ?? "" ?? ""
        cover = (try? c.decodeIfPresent(String.self, forKey: .cover)) ?? "" ?? ""
        coverTemplate = (try? c.decodeIfPresent(String.self, forKey: .coverTemplate)) ?? "" ?? ""
        duration = (try? c.decodeIfPresent(String.self, forKey: .duration)) ?? "" ?? ""
        durationUnit = (try? c.decodeIfPresent(String.self, forKey: .durationUnit)) ?? "s" ?? "s"
    }
}

extension RemoteResolve {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        headers = (try? c.decodeIfPresent([String: String].self, forKey: .headers)) ?? [:] ?? [:]
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? "" ?? ""
        method = (try? c.decodeIfPresent(String.self, forKey: .method)) ?? "GET" ?? "GET"
        body = (try? c.decodeIfPresent(String.self, forKey: .body)) ?? nil ?? nil
        base = (try? c.decodeIfPresent(String.self, forKey: .base)) ?? "" ?? ""
        follow = (try? c.decodeIfPresent(Bool.self, forKey: .follow)) ?? false ?? false
        cookie = (try? c.decodeIfPresent(RemoteCookie.self, forKey: .cookie)) ?? nil ?? nil
        sign = (try? c.decodeIfPresent(RemoteSign.self, forKey: .sign)) ?? nil ?? nil
        decode = (try? c.decodeIfPresent(RemoteDecode.self, forKey: .decode)) ?? nil ?? nil
        regex = (try? c.decodeIfPresent(String.self, forKey: .regex)) ?? "" ?? ""
    }
}

extension RemoteSign {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        algo = (try? c.decodeIfPresent(String.self, forKey: .algo)) ?? "md5" ?? "md5"
        input = (try? c.decodeIfPresent(String.self, forKey: .input)) ?? "{{id}}" ?? "{{id}}"
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? "" ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "sign" ?? "sign"
    }
}

extension RemoteDecode {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        algo = (try? c.decodeIfPresent(String.self, forKey: .algo)) ?? "" ?? ""
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? "" ?? ""
        iv = (try? c.decodeIfPresent(String.self, forKey: .iv)) ?? "" ?? ""
        encoding = (try? c.decodeIfPresent(String.self, forKey: .encoding)) ?? "base64" ?? "base64"
        field = (try? c.decodeIfPresent(String.self, forKey: .field)) ?? "" ?? ""
    }
}

// MARK: - 加载与缓存

@MainActor
final class RemoteSources: ObservableObject {
    static let shared = RemoteSources()

    /// 多镜像依次回退。国内 raw.githubusercontent 基本打不通，
    /// 所以先走 ghproxy 这类反代，再退官方地址，最后退 REST API。
    static let mirrors: [String] = [
        "https://ghproxy.net/https://raw.githubusercontent.com/lif-cyber/suishiting/main/sources.json",
        "https://raw.githubusercontent.com/lif-cyber/suishiting/main/sources.json",
        "https://api.github.com/repos/lif-cyber/suishiting/contents/sources.json"
    ]

    @Published private(set) var config = RemoteConfig()
    @Published private(set) var lastChecked: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var updating = false

    private let cacheFile = "sources.json"

    private init() {
        config = loadCache() ?? RemoteConfig()
        SourceOrder.current = config.order
    }

    var sources: [RemoteSource] { config.sources }

    /// 用户自己粘链接加进来的音源优先，其次才是仓库里热更新的
    func source(_ id: String) -> RemoteSource? {
        if let c = CustomSources.shared.source(id) { return c }
        return config.sources.first { $0.id == id }
    }

    private var cachePath: URL { Store.dir.appendingPathComponent(cacheFile) }

    private func loadCache() -> RemoteConfig? {
        guard let data = try? Data(contentsOf: cachePath) else { return nil }
        return try? JSONDecoder().decode(RemoteConfig.self, from: data)
    }

    /// 启动时静默拉一次；失败就用缓存，不打扰用户
    func refreshQuietly() {
        Task { await refresh(verbose: false) }
    }

    func refresh(verbose: Bool) async {
        guard !updating else { return }
        updating = true
        defer { updating = false }

        do {
            var data: Data?
            for rawURL in Self.mirrors {
                // raw/代理 CDN 可能短时间缓存旧文件；加时间戳强制回源。
                // GitHub contents API 不适合追加 query，保持原 URL。
                let url: String
                if rawURL.contains("api.github.com") {
                    url = rawURL
                } else {
                    url = rawURL + (rawURL.contains("?") ? "&" : "?") + "t=\(Int(Date().timeIntervalSince1970))"
                }
                // api.github.com 的 contents 接口要这个头才回原始内容
                let headers = url.contains("api.github.com")
                    ? ["Accept": "application/vnd.github.raw", "Cache-Control": "no-cache"]
                    : ["Cache-Control": "no-cache", "Pragma": "no-cache"]
                if let d = try? await HTTP.data(url, headers: headers), !d.isEmpty {
                    data = d
                    break
                }
            }
            guard let data else { throw HTTPError.empty }

            let fresh = try JSONDecoder().decode(RemoteConfig.self, from: data)
            lastChecked = Date()
            lastError = nil

            let oldData = try? Data(contentsOf: cachePath)
            let changed = oldData != data
            if fresh.version != config.version || config.sources.isEmpty || changed {
                config = fresh
                SourceOrder.current = fresh.order
                try? data.write(to: cachePath)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}

// MARK: - cookie 预热
//
// 有些站（jbsou）反爬：首页不通过 Set-Cookie 下发，而是 document.cookie="mk_visit=..."，
// 不带这个 cookie 搜索一律 403「请刷新页面后重试」。这里抓一次 HTML、按前缀截出来缓存，
// 过期重抓。拿不到就返回空串，让请求照常发出去（拿不到自然会失败，上层还有本地音源兜着）。

enum RemoteCookies {
    private static let lock = NSLock()
    private static var cache: [String: (value: String, at: Date)] = [:]

    static func value(for spec: RemoteCookie?) async -> String {
        guard let spec, !spec.url.isEmpty, !spec.marker.isEmpty else { return "" }
        let key = spec.url + "|" + spec.marker
        let ttl = Double(max(60, spec.ttl))

        lock.lock()
        let hit = cache[key]
        lock.unlock()
        if let hit, Date().timeIntervalSince(hit.at) < ttl { return hit.value }

        guard let html = try? await HTTP.text(spec.url, headers: [
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
        ]) else { return "" }
        guard let r = html.range(of: spec.marker) else { return "" }

        // 截到 ; " ' 或换行为止，别把后面的 path=/ 一起吞进去
        var v = ""
        for ch in html[r.upperBound...] {
            if ch == ";" || ch == "\"" || ch == "'" || ch == "\n" || ch == "<" { break }
            v.append(ch)
        }
        guard !v.isEmpty else { return "" }

        let header = spec.marker + v
        lock.lock()
        cache[key] = (header, Date())
        lock.unlock()
        return header
    }
}

// MARK: - 通用执行器

enum RemoteRunner {

    static func search(_ kw: String, spec: RemoteSearch, sourceID: String) async -> [Song] {
        let escaped = HTTP.escape(kw)
        var url = spec.url.replacingOccurrences(of: "{{kw}}", with: escaped)
        url = url.replacingOccurrences(of: "{{kw_raw}}", with: kw)
        let headers = await headersWithCookie(spec.headers, cookie: spec.cookie)

        var root: Any?
        if spec.method.uppercased() == "POST" {
            let body = (spec.body ?? "").replacingOccurrences(of: "{{kw}}", with: escaped)
            root = try? await HTTP.postBody(url, body: body, headers: headers)
        } else {
            root = try? await HTTP.json(url, headers: headers)
        }
        guard let root else { return [] }

        let listPath = spec.listPath
        guard let rows = pick(root, listPath) as? [Any] else { return [] }

        var out: [Song] = []
        for row in rows {
            let id = text(row, spec.fields.id)
            let name = text(row, spec.fields.name)
            guard !id.isEmpty, !name.isEmpty else { continue }

            var artist = ""
            if let raw = pick(row, spec.fields.artist) {
                if let arr = raw as? [Any] {
                    artist = arr.compactMap { item -> String? in
                        let v = text(item, spec.fields.artistName)
                        return v.isEmpty ? nil : v
                    }.joined(separator: "/")
                } else {
                    artist = text(row, spec.fields.artist)
                }
            }

            var cover = text(row, spec.fields.cover)
            if !cover.isEmpty, !spec.fields.coverTemplate.isEmpty {
                cover = spec.fields.coverTemplate.replacingOccurrences(of: "{{cover}}", with: cover)
            }
            if cover.hasPrefix("http://") { cover = "https://" + cover.dropFirst(7) }

            var dur = number(row, spec.fields.duration)
            if spec.fields.durationUnit == "ms" { dur /= 1000 }

            out.append(Song(
                id: id,
                name: Entities.decode(name),
                artist: Entities.decode(artist),
                album: Entities.decode(text(row, spec.fields.album)),
                cover: cover,
                duration: dur,
                source: sourceID
            ))
        }
        return out
    }

    /// 取远程源歌词（声明式 lyrics 块）：返回 (lrc文本, 上游给出的时长秒)；失败返回 nil，不抛错、不阻塞主歌词链
    static func lyrics(_ song: Song, spec: RemoteResolve) async -> (lrc: String, duration: Double)? {
        var t = spec.url
        t = t.replacingOccurrences(of: "{{id_raw}}", with: song.id)
        t = t.replacingOccurrences(of: "{{id}}", with: HTTP.escape(song.id))
        t = t.replacingOccurrences(of: "{{artist}}", with: HTTP.escape(song.artist))
        t = t.replacingOccurrences(of: "{{name}}", with: HTTP.escape(song.name))
        t = t.replacingOccurrences(of: "{{title}}", with: HTTP.escape(song.name))
        t = t.replacingOccurrences(of: "{{platform}}", with: "")
        var headers = spec.headers
        for (k, v) in headers { headers[k] = v.replacingOccurrences(of: "{{id}}", with: song.id) }
        guard let root = try? await HTTP.json(t, headers: headers) else { return nil }
        let path = spec.path.isEmpty ? "data.lrc" : spec.path
        let lrc = text(root, path)
        guard !lrc.isEmpty else { return nil }
        let d = Double(text(root, "data.duration")) ?? 0
        return (lrc, d)
    }

    static func resolve(_ song: Song, spec: RemoteResolve) async throws -> String {
        func expand(_ tpl: String) -> String {
            var t = tpl
            t = t.replacingOccurrences(of: "{{id_raw}}", with: song.id)
            t = t.replacingOccurrences(of: "{{id}}", with: HTTP.escape(song.id))
            t = t.replacingOccurrences(of: "{{artist}}", with: HTTP.escape(song.artist))
            t = t.replacingOccurrences(of: "{{name}}", with: HTTP.escape(song.name))
            // 2026-12-30：补 {{title}} / {{platform}}；平台未知传空，由网关按 id 形态推断
            t = t.replacingOccurrences(of: "{{title}}", with: HTTP.escape(song.name))
            t = t.replacingOccurrences(of: "{{platform}}", with: "")
            return t
        }

        // 1) 签名：先把模板展开（用原文，不转义，哈希必须按原始串算），再算
        var extra: [String: String] = [:]
        if let sign = spec.sign {
            let raw = sign.input
                .replacingOccurrences(of: "{{id}}", with: song.id)
                .replacingOccurrences(of: "{{artist}}", with: song.artist)
                .replacingOccurrences(of: "{{name}}", with: song.name)
            extra["{{" + sign.name + "}}"] = Digest.run(sign.algo, input: raw, key: sign.key)
        }
        func apply(_ tpl: String) -> String {
            var t = expand(tpl)
            for (k, v) in extra { t = t.replacingOccurrences(of: k, with: v) }
            return t
        }

        let url = apply(spec.url)
        var headers = await headersWithCookie(spec.headers, cookie: spec.cookie)
        for (k, v) in headers { headers[k] = apply(v) }
        let body = spec.body.map { apply($0) }

        // 2) 发请求：有正则就抓文本，否则按 JSON 打
        var textBody: String?
        var root: Any?
        if !spec.regex.isEmpty {
            textBody = try? await HTTP.text(url, headers: headers)
        } else if spec.method.uppercased() == "POST" {
            root = try? await HTTP.postBody(url, body: body ?? "", headers: headers)
        } else {
            root = try? await HTTP.json(url, headers: headers)
        }

        // 3) 密文先解开
        if let dec = spec.decode, !dec.algo.isEmpty {
            var cipher = textBody ?? ""
            if cipher.isEmpty, let r = root {
                cipher = dec.field.isEmpty ? J.string(r) : text(r, dec.field)
            }
            if let plain = decodeBody(cipher, spec: dec) {
                textBody = plain
                root = try? JSONSerialization.jsonObject(with: Data(plain.utf8))
            }
        }

        // 4) 取地址
        var link = ""
        if !spec.regex.isEmpty {
            link = match(textBody ?? "", pattern: spec.regex)
        } else if let root {
            link = text(root, spec.path)
        }
        guard !link.isEmpty else { throw HTTPError.empty }
        // 聚合站返回的是相对地址（api.php?get=url&...），拼成绝对地址再跟 302
        if !link.hasPrefix("http") {
            guard !spec.base.isEmpty else { throw HTTPError.empty }
            link = spec.base + link
        }
        // 以前这里无条件把 http 改成 https，结果凡是只开 80 端口的自建服
        // （例如 HYW 公益调度 23.254.145.153）全部秒挂：443 有监听但没证书，
        // TLS 握手立刻失败，正好是「取链失败 · 3ms」。
        // 现在先各探一次：谁真能取到东西就用谁；都探不通就保留原样交给播放器。
        var fixed = link
        if link.hasPrefix("http://") {
            let secure = "https://" + link.dropFirst(7)
            async let plainOK = live(link)
            async let secureOK = live(secure)
            let (p, q) = await (plainOK, secureOK)
            if q && !p { fixed = secure }
        }

        if spec.follow {
            let final = try await followFinal(fixed, headers: headers)
            guard await HTTP.looksLikeAudio(final) else { throw HTTPError.empty }
            return final
        }
        guard await HTTP.looksLikeAudio(fixed) else { throw HTTPError.empty }
        return fixed
    }

    /// 只为「挑 http 还是 https」服务的探针：真发一次 Range 请求，
    /// 状态码 <400 且不是 html/json 才算通。和 looksLikeAudio 的区别是
    /// 探不通就返回 false（那边为了不误杀好歌是放行的），这里要用来做二选一。
    static func live(_ raw: String) async -> Bool {
        guard let url = URL(string: raw) else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        req.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              http.statusCode < 400 else { return false }
        let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if ct.contains("text/html") || ct.contains("application/json") { return false }
        return true
    }

    /// 密文解成明文：base64 / AES（key 硬编码的那种常量方案）
    static func decodeBody(_ cipher: String, spec: RemoteDecode) -> String? {
        let c = cipher.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return nil }
        let algo = spec.algo.lowercased()
        if algo == "base64" {
            guard let d = Data(base64Encoded: c) else { return nil }
            return String(data: d, encoding: .utf8)
        }
        return Digest.aesDecrypt(c, key: spec.key, iv: spec.iv, mode: algo, encoding: spec.encoding)
    }

    /// 从 HTML/文本里按正则抓地址，优先第 1 个分组
    static func match(_ text: String, pattern: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return "" }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return "" }
        if m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound {
            return ns.substring(with: m.range(at: 1))
        }
        return ns.substring(with: m.range)
    }

    /// 把 {{cookie}} 展开；配置了 cookie 规格时，没写 Cookie 头也自动补上
    static func headersWithCookie(_ raw: [String: String], cookie spec: RemoteCookie?) async -> [String: String] {
        var headers = raw
        let ck = await RemoteCookies.value(for: spec)
        guard !ck.isEmpty else { return headers }
        for (k, v) in headers {
            headers[k] = v.replacingOccurrences(of: "{{cookie}}", with: ck)
        }
        if !headers.keys.contains(where: { $0.lowercased() == "cookie" }) {
            headers["Cookie"] = ck
        }
        return headers
    }

    /// 跟随 302 拿到 CDN 最终地址。
    /// 不用 HEAD：这类站对 HEAD 经常直接掐连接，带 Range 的 GET 只取 1 字节最稳。
    static func followFinal(_ url: String, headers: [String: String]) async throws -> String {
        guard let u = URL(string: url) else { throw HTTPError.badURL }
        var req = URLRequest(url: u)
        req.timeoutInterval = 12
        req.setValue(HTTP.ua, forHTTPHeaderField: "User-Agent")
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        for (k, v) in headers where k.lowercased() != "range" {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode < 400 else { throw HTTPError.empty }
        let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if ct.contains("text/html") { throw HTTPError.notAudio }
        guard let final = http.url?.absoluteString, final.hasPrefix("http") else { throw HTTPError.empty }
        return final
    }

    // MARK: 取值

    /// 支持 "a.b.c" 和数组下标 "list.0.name"
    static func pick(_ obj: Any?, _ path: String) -> Any? {
        guard !path.isEmpty else { return obj }
        var cur: Any? = obj
        for part in path.split(separator: ".") {
            if let dict = cur as? [String: Any] {
                cur = dict[String(part)]
            } else if let arr = cur as? [Any], let i = Int(part), arr.indices.contains(i) {
                cur = arr[i]
            } else {
                return nil
            }
        }
        return cur
    }

    static func text(_ obj: Any?, _ path: String) -> String {
        guard !path.isEmpty else { return "" }
        return J.string(pick(obj, path))
    }

    static func number(_ obj: Any?, _ path: String) -> Double {
        guard !path.isEmpty else { return 0 }
        return J.double(pick(obj, path))
    }
}
