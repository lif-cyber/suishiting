import Foundation
import Combine

// MARK: - 自定义音源（粘链接就加）
//
// 参考洛雪的做法：音源不是写死在 App 里的，而是一段「脚本」。这里不做任意 JS 执行，
// 只跑「URL 模板 + JSON 取值」这种声明式脚本，安全、可控、够用。
//
// 支持三种粘贴形态：
//   1) http(s) 链接 —— 指向一份音源 JSON（单条 / {sources:[...]} / 数组都认）
//   2) sy://add/<base64url(JSON)> —— 一句话就能发出去的短链
//   3) 直接贴 JSON 文本
//
// 单条音源的结构跟仓库里的 sources.json 完全一致，所以热更新和自己加源走的是同一套执行器。

enum CustomSourceError: LocalizedError {
    case empty
    case badFormat(String)
    case duplicate
    case noRule

    var errorDescription: String? {
        switch self {
        case .empty: return "没读到内容，链接是不是空的"
        case .badFormat(let head): return "格式不对：\(head)"
        case .duplicate: return "这个音源已经加过了"
        case .noRule: return "脚本里没有 search / resolve 规则"
        }
    }
}

@MainActor
final class CustomSources: ObservableObject {
    static let shared = CustomSources()

    @Published private(set) var items: [RemoteSource] = []

    private let fileName = "custom-sources.json"
    private var path: URL { Store.dir.appendingPathComponent(fileName) }

    private init() {
        load()
    }

    // MARK: 读写

    private func load() {
        guard let data = try? Data(contentsOf: path) else { return }
        if let list = try? JSONDecoder().decode([RemoteSource].self, from: data) {
            items = list
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: path)
    }

    func source(_ id: String) -> RemoteSource? {
        items.first { $0.id == id }
    }

    /// 拖进来一条链接：拉取 → 解析 → 存盘 → 自动开启
    @discardableResult
    func add(link raw: String) async throws -> [RemoteSource] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CustomSourceError.empty }

        let body: String
        let low = text.lowercased()
        if low.hasPrefix("sy://") {
            body = try decodeShortLink(text)
        } else if low.hasPrefix("http://") || low.hasPrefix("https://") {
            guard let d = try? await HTTP.data(text),
                  let s = String(data: d, encoding: .utf8), !s.isEmpty else {
                throw CustomSourceError.badFormat("链接打不开")
            }
            body = s
        } else {
            body = text
        }

        let parsed = try decodeScripts(body)
        var added: [RemoteSource] = []
        for var s in parsed {
            if s.id.isEmpty {
                s.id = "custom-" + String(UUID().uuidString.prefix(8)).lowercased()
            }
            if s.name.isEmpty { s.name = s.id }
            guard s.search != nil || s.resolve != nil else { continue }
            if items.contains(where: { $0.id == s.id }) { continue }
            items.append(s)
            added.append(s)
        }
        guard !added.isEmpty else { throw CustomSourceError.duplicate }
        save()

        // 加进来就默认开着，不然用户还得再回列表手动打开
        var set = Library.shared.prefs.enabledSources
        for s in added where !set.contains(s.id) { set.append(s.id) }
        Library.shared.prefs.enabledSources = set
        Library.shared.flush()
        return added
    }

    /// 跨平台兜底：这个源声明了能解哪个平台，就拿它给那个平台的歌取一次链。
    /// 只在用户开着这个源的时候试（关掉的源不该还偷偷发请求）。
    ///
    /// 顺序不是单纯按添加先后：先看「数据 → 诊断」里记下的表现，
    /// 成功率高的排前面、同成功率按平均耗时短的排前面；
    /// 近 24 小时失败多过成功的直接排到最后（约等于临时降级），
    /// 完全没有记录的源保持用户添加顺序，排在两者之间。
    func tryResolve(_ song: Song) async -> String? {
        let enabled = Library.shared.prefs.enabledSources
        let stats = Diag.shared.snapshot(hours: 24)

        // 先按原来的添加顺序取候选，再算一个排序分数
        let pool = items.filter {
            enabled.contains($0.id) && $0.plats.contains(song.source) && $0.resolve != nil
        }
        let ranked = pool.enumerated().sorted { a, b in
            let sa = stats[a.element.id]
            let sb = stats[b.element.id]
            let ra = aRank(sa), rb = aRank(sb)
            if ra != rb { return ra < rb }
            let ma = sa?.avgMs ?? 0, mb = sb?.avgMs ?? 0
            if ma != mb { return ma < mb }
            let oa = SourceOrder.rank(a.element.id), ob = SourceOrder.rank(b.element.id)
            if oa != ob { return oa < ob }       // 其余条件打平就听云端 order
            return a.offset < b.offset          // 再打平按用户添加顺序，保证稳定
        }.map { $0.element }

        for s in ranked {
            guard let spec = s.resolve else { continue }
            let t0 = Date()
            if let u = try? await RemoteRunner.resolve(song, spec: spec) {
                Diag.shared.record(source: s.id, op: "resolve", ok: true,
                                   ms: Int(Date().timeIntervalSince(t0) * 1000), detail: song.name)
                return u
            }
            Diag.shared.record(source: s.id, op: "resolve", ok: false,
                               ms: Int(Date().timeIntervalSince(t0) * 1000), detail: song.name)
        }
        return nil
    }

    /// 0 = 表现好、1 = 还没数据、2 = 明显在失败。数字越小越先试。
    private func aRank(_ s: SourceStat?) -> Int {
        guard let s, s.total > 0 else { return 1 }
        if s.ok == 0 && s.total >= 2 { return 2 }
        return 0
    }

    func remove(id: String) {
        items.removeAll { $0.id == id }
        save()
        var set = Library.shared.prefs.enabledSources
        set.removeAll { $0 == id }
        Library.shared.prefs.enabledSources = set
        Library.shared.flush()
    }

    // MARK: 解析

    /// sy://add/<base64url>  —— 把整份 JSON 塞进链接里，不用挂服务器
    private func decodeShortLink(_ text: String) throws -> String {
        let body = text.replacingOccurrences(of: "sy://add/", with: "")
            .replacingOccurrences(of: "sy://", with: "")
        var b64 = body
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let d = Data(base64Encoded: b64),
              let s = String(data: d, encoding: .utf8) else {
            throw CustomSourceError.badFormat("短链解不开")
        }
        return s
    }

    private func decodeScripts(_ body: String) throws -> [RemoteSource] {
        // 有些分享会裹一层 ```json
        var text = body
        if let r = text.range(of: "```json") {
            text = String(text[r.upperBound...])
            if let end = text.range(of: "```") { text = String(text[..<end.lowerBound]) }
        }
        // 从第一个 { 或 [ 开始截，前面有说明文字也不影响
        if let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) {
            text = String(text[start...])
        }
        guard let data = text.data(using: .utf8) else { throw CustomSourceError.badFormat("不是文本") }

        if let list = try? JSONDecoder().decode([RemoteSource].self, from: data), !list.isEmpty {
            return list
        }
        if let cfg = try? JSONDecoder().decode(RemoteConfig.self, from: data), !cfg.sources.isEmpty {
            return cfg.sources
        }
        if let one = try? JSONDecoder().decode(RemoteSource.self, from: data),
           one.search != nil || one.resolve != nil {
            return [one]
        }
        throw CustomSourceError.badFormat(String(text.prefix(60)))
    }
}
