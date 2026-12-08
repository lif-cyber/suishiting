import Foundation
import JavaScriptCore
import CryptoKit

/// 洛雪（LX）音源脚本引擎。
/// 脚本本身只提供 musicUrl 能力，搜索/榜单仍走原生实现；
/// 但取链这一步交给脚本，能把酷狗、酷我等签名逻辑交给脚本作者维护，
/// 且音源清单可从远端拉取、自动随版本更新。
final class ScriptEngine: NSObject, ObservableObject {
    static let shared = ScriptEngine()

    /// 远端音源清单：国内直连 GitHub raw 多数不通，所以先走 jsDelivr，再退 raw
    static let manifests = [
        "https://gcore.jsdelivr.net/gh/lif-cyber/suishiting@main/sources.json",
        "https://fastly.jsdelivr.net/gh/lif-cyber/suishiting@main/sources.json",
        "https://cdn.jsdelivr.net/gh/lif-cyber/suishiting@main/sources.json",
        "https://raw.gitmirror.com/lif-cyber/suishiting/main/sources.json",
        "https://raw.githubusercontent.com/lif-cyber/suishiting/main/sources.json"
    ]

    /// 把 GitHub raw 地址自动换成 CDN 镜像，手机端先试 CDN
    static func mirrors(_ url: String) -> [String] {
        var out: [String] = []
        if let r = url.range(of: "https://raw.githubusercontent.com/") {
            let tail = String(url[r.upperBound...])            // owner/repo/branch/path
            let parts = tail.components(separatedBy: "/")
            if parts.count >= 4 {
                let owner = parts[0], repo = parts[1], branch = parts[2]
                let path = parts.dropFirst(3).joined(separator: "/")
                out.append("https://gcore.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)")
                out.append("https://cdn.jsdelivr.net/gh/\(owner)/\(repo)@\(branch)/\(path)")
                out.append("https://raw.gitmirror.com/\(owner)/\(repo)/\(branch)/\(path)")
            }
        }
        out.append(url)
        return out
    }

    struct Pack: Codable, Hashable, Identifiable {
        var name: String
        var url: String
        var version: String
        var id: String { url }
    }

    struct Status: Identifiable {
        var id: String { url }
        var name: String
        var url: String
        var version: String
        var sources: [String]
        var note: String
        var alive: Bool
    }

    @Published var packs: [Pack] = []
    @Published var statuses: [Status] = []
    @Published var busy = false
    @Published var message = ""
    @Published var lastCheck: Date?
    @Published var manifestHost: String = ""

    private var runners: [Runner] = []
    private let defaults = UserDefaults.standard
    private var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("scripts", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    private static let fallbackPacks: [Pack] = [
        Pack(name: "长青", url: "https://raw.githubusercontent.com/pdone/lx-music-source/main/changqing/latest.js", version: "1.3.0"),
        Pack(name: "fish", url: "https://raw.githubusercontent.com/pdone/lx-music-source/main/fish/latest.js", version: "1.9.0"),
        Pack(name: "非常刀", url: "https://raw.githubusercontent.com/pdone/lx-music-source/main/feichangdao/latest.js", version: "4.0.0")
    ]

    // MARK: - 生命周期
    func bootstrap() async {
        seedBundled()
        loadPacksFromDisk()
        reload()
        if statuses.isEmpty || packs.isEmpty {
            packs = Self.fallbackPacks
            await refresh(force: true)
        } else if let last = lastCheck, Date().timeIntervalSince(last) < 6 * 3600 {
            return
        } else {
            await refresh(force: false)
        }
    }

    /// 把打进 App 包里的脚本铺到沙盒，第一次启动不依赖网络也能有音源
    private func seedBundled() {
        let map = ["长青": "changqing", "fish": "fish", "非常刀": "feichangdao"]
        for pack in Self.fallbackPacks {
            let f = fileURL(pack)
            if FileManager.default.fileExists(atPath: f.path) { continue }
            guard let name = map[pack.name] else { continue }
            let bundled = Bundle.main.url(forResource: name, withExtension: "js")
                ?? Bundle.main.url(forResource: name, withExtension: "js", subdirectory: "scripts")
            guard let bundled, let code = try? String(contentsOf: bundled, encoding: .utf8), code.count > 500 else { continue }
            try? code.write(to: f, atomically: true, encoding: .utf8)
            defaults.set(pack.version, forKey: "sw_ver_" + key(pack.url))
            Trace.add("已铺入内置脚本：\(pack.name)")
        }
    }

    private func loadPacksFromDisk() {
        if let d = defaults.data(forKey: "sw_packs"), let p = try? JSONDecoder().decode([Pack].self, from: d) {
            packs = p
        }
        if let t = defaults.object(forKey: "sw_packs_at") as? Date { lastCheck = t }
    }

    private func savePacks() {
        if let d = try? JSONEncoder().encode(packs) { defaults.set(d, forKey: "sw_packs") }
        defaults.set(Date(), forKey: "sw_packs_at")
        lastCheck = Date()
    }

    private func key(_ url: String) -> String {
        let alnum = url.filter { $0.isLetter || $0.isNumber }
        return String(alnum.suffix(48))
    }

    private func fileURL(_ pack: Pack) -> URL {
        dir.appendingPathComponent(key(pack.url) + ".js")
    }

    // MARK: - 远端刷新
    @MainActor
    func refresh(force: Bool) async {
        busy = true
        message = "正在拉取音源清单…"
        defer { busy = false }

        var raw: [[String: Any]] = []
        var lastErr = ""
        for m in Self.manifests {
            guard let murl = URL(string: m) else { continue }
            do {
                let data = try await Net.data(murl)
                if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let packs = obj["packs"] as? [[String: Any]], !packs.isEmpty {
                    raw = packs
                    manifestHost = (murl.host ?? m)
                    Trace.add("清单来源：\(manifestHost)，共 \(packs.count) 个音源包")
                    break
                } else {
                    lastErr = "返回内容不是清单"
                }
            } catch {
                lastErr = error.localizedDescription
            }
        }
        guard !raw.isEmpty else {
            message = "清单拉取失败（\(lastErr.isEmpty ? "网络不可达" : lastErr)），沿用本地脚本"
            Trace.add("清单拉取失败：\(lastErr)")
            reload()
            return
        }

        var newPacks: [Pack] = []
        for it in raw {
            guard let name = it["name"] as? String, let url = it["url"] as? String else { continue }
            let ver = (it["version"] as? String) ?? ""
            newPacks.append(Pack(name: name, url: url, version: ver))
        }
        guard !newPacks.isEmpty else {
            message = "清单为空"
            reload()
            return
        }

        var updated = 0
        for pack in newPacks {
            let f = fileURL(pack)
            let exists = FileManager.default.fileExists(atPath: f.path)
            let localVer = defaults.string(forKey: "sw_ver_" + key(pack.url)) ?? ""
            if !force, exists, localVer == pack.version { continue }
            var got = false
            for m in Self.mirrors(pack.url) {
                guard let u = URL(string: m), let body = try? await Net.data(u), body.count > 2000 else { continue }
                try? body.write(to: f, options: .atomic)
                defaults.set(pack.version, forKey: "sw_ver_" + key(pack.url))
                updated += 1
                got = true
                Trace.add("下载 \(pack.name) 成功（\(u.host ?? "")）")
                break
            }
            if !got { Trace.add("下载 \(pack.name) 全部镜像失败") }
        }
        packs = newPacks
        savePacks()
        reload()
        message = updated == 0 ? "已是最新（\(packs.count) 个音源包）" : "已更新 \(updated) 个音源包"
    }

    func addPack(url: String) async {
        let cleaned = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: cleaned) else {
            message = "地址格式不对"
            return
        }
        var data: Data?
        for m in Self.mirrors(cleaned) {
            if let v = URL(string: m), let d = try? await Net.data(v), d.count > 2000 { data = d; break }
        }
        guard let data else {
            message = "脚本下载失败（CDN 与原站都不通）"
            return
        }
        let name = (String(data: data, encoding: .utf8) ?? "")
            .components(separatedBy: "\n")
            .first { $0.contains("@name") }?
            .replacingOccurrences(of: "@name", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " */")) ?? "自定义"
        let pack = Pack(name: name.isEmpty ? "自定义" : name, url: u.absoluteString, version: "手动")
        try? data.write(to: fileURL(pack), options: .atomic)
        defaults.set("手动", forKey: "sw_ver_" + key(pack.url))
        if !packs.contains(where: { $0.url == pack.url }) { packs.append(pack) }
        savePacks()
        reload()
        message = "已添加 \(pack.name)"
    }

    func remove(_ pack: Pack) {
        try? FileManager.default.removeItem(at: fileURL(pack))
        packs.removeAll { $0.url == pack.url }
        savePacks()
        reload()
    }

    // MARK: - 加载
    func reload() {
        var list: [Status] = []
        runners = []
        for pack in packs {
            let f = fileURL(pack)
            guard let code = try? String(contentsOf: f, encoding: .utf8), code.count > 500 else {
                list.append(Status(name: pack.name, url: pack.url, version: pack.version,
                                   sources: [], note: "未下载", alive: false))
                continue
            }
            if let r = Runner(name: pack.name, url: pack.url, code: code) {
                runners.append(r)
                list.append(Status(name: pack.name, url: pack.url, version: pack.version,
                                   sources: r.sources, note: r.note, alive: !r.sources.isEmpty))
            } else {
                list.append(Status(name: pack.name, url: pack.url, version: pack.version,
                                   sources: [], note: "脚本初始化失败", alive: false))
            }
        }
        statuses = list
    }

    // MARK: - 对外能力
    /// 我们内部的 source 标识 → 洛雪脚本的 source 标识
    static func scriptID(_ source: String) -> String? {
        switch source {
        case "qq": return "tx"
        case "ne": return "wy"
        case "kw": return "kw"
        case "kg": return "kg"
        case "mg": return "mg"
        default: return nil
        }
    }

    /// 可用的脚本源集合（用于设置页展示）
    var availableSources: [String] {
        Array(Set(runners.flatMap { $0.sources })).sorted()
    }

    func hasSource(_ source: String) -> Bool {
        guard let id = Self.scriptID(source) else { return false }
        return runners.contains { $0.sources.contains(id) }
    }

    func musicURL(source: String, song: Song) async -> String? {
        guard let id = Self.scriptID(source) else { return nil }
        for q in ["320k", "128k"] {
            for r in runners where r.sources.contains(id) {
                if let u = await r.musicURL(src: id, song: song, quality: q) {
                    if u.hasPrefix("http") { return u }
                }
            }
        }
        return nil
    }
}

// MARK: - 单个脚本运行器
final class Runner {
    let name: String
    let url: String
    var sources: [String] = []
    var note: String = ""
    private let ctx: JSContext

    init?(name: String, url: String, code: String) {
        guard let c = JSContext() else { return nil }
        self.ctx = c
        self.name = name
        self.url = url
        var err: String?
        c.exceptionHandler = { _, e in err = e?.toString() ?? "未知错误" }
        installBridge()
        c.evaluateScript(code)
        if let e = err, !e.isEmpty { note = "出错：" + e }
        if let raw = c.evaluateScript("JSON.stringify(__sstInited && __sstInited.sources ? Object.keys(__sstInited.sources) : [])")?.toString(),
           let d = raw.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: d) as? [String] {
            sources = arr
        }
        if sources.isEmpty, note.isEmpty { note = "脚本未注册音源" }
    }

    // MARK: JS 侧桥接
    private func installBridge() {
        let shim = """
        var __sstH = {}, __sstPending = {}, __sstId = 0, __sstInited = null;
        globalThis.__sstH = __sstH;
        globalThis.lx = {
          EVENT_NAMES: { request: 'request', inited: 'inited', updateAlert: 'updateAlert' },
          request: function(url, options, cb){
            var id = ++__sstId;
            __sstPending[id] = cb;
            try { __sstNativeRequest(id, String(url), JSON.stringify(options || {})); }
            catch(e){ try { cb(e, null, '') } catch(_){} }
          },
          on: function(name, fn){ __sstH[name] = fn },
          send: function(name, data){ if (name === 'inited') __sstInited = data; return Promise.resolve() },
          utils: {
            crypto: {
              md5: function(s){ return __sstMd5(String(s)) },
              randomBytes: function(n){
                var a = new Uint8Array(n);
                for (var i = 0; i < n; i++) a[i] = Math.floor(Math.random() * 256);
                return a;
              }
            }
          }
        };
        globalThis.__sstResolve = function(id, err, body){
          var cb = __sstPending[id];
          if (!cb) return;
          delete __sstPending[id];
          try { cb(err ? new Error(String(err)) : null, { statusCode: 200, headers: {} }, String(body)); }
          catch(e) { globalThis.__sstErr = String(e); }
        };
        globalThis.__sstDone = false; globalThis.__sstOut = null; globalThis.__sstErr = null;
        """
        ctx.evaluateScript(shim)

        let req: @convention(block) (Int, String, String) -> Void = { [weak self] id, url, opts in
            self?.perform(id: id, url: url, optsJson: opts)
        }
        ctx.setObject(req, forKeyedSubscript: "__sstNativeRequest" as NSString)

        let md5: @convention(block) (String) -> String = { s in
            let digest = Insecure.MD5.hash(data: Data(s.utf8))
            return digest.map { String(format: "%02x", UInt8($0)) }.joined()
        }
        ctx.setObject(md5, forKeyedSubscript: "__sstMd5" as NSString)
    }

    private func jsLiteral(_ s: String) -> String {
        if let d = try? JSONSerialization.data(withJSONObject: [s]),
           let raw = String(data: d, encoding: .utf8) {
            return String(raw.dropFirst().dropLast())
        }
        return "\"\""
    }

    private func perform(id: Int, url: String, optsJson: String) {
        guard let u = URL(string: url) else { return }
        var req = URLRequest(url: u)
        req.timeoutInterval = 20
        if let d = optsJson.data(using: .utf8),
           let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            if let m = o["method"] as? String { req.httpMethod = m.uppercased() }
            if let h = o["headers"] as? [String: String] {
                for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
            }
            if let b = o["body"] as? String { req.httpBody = Data(b.utf8) }
            else if let b = o["body"] as? [String: Any],
                    let d2 = try? JSONSerialization.data(withJSONObject: b) { req.httpBody = d2 }
        }
        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        }
        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            let body = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let e = err?.localizedDescription ?? ""
            DispatchQueue.main.async {
                guard let self = self else { return }
                let errLit = e.isEmpty ? "null" : self.jsLiteral(e)
                self.ctx.evaluateScript("globalThis.__sstResolve(\(id), \(errLit), \(self.jsLiteral(body)))")
            }
        }.resume()
    }

    // MARK: 取链
    func musicURL(src: String, song: Song, quality: String) async -> String? {
        var mid: Any = song.sid
        if let n = Int(song.sid) { mid = n }
        let info: [String: Any] = [
            "musicInfo": [
                "id": mid,
                "songmid": song.sid,
                "hash": song.sid,
                "name": song.name,
                "singer": song.artist,
                "albumName": song.album,
                "source": src,
                "interval": interval(song.duration)
            ],
            "type": quality
        ]
        guard let d = try? JSONSerialization.data(withJSONObject: info),
              let json = String(data: d, encoding: .utf8) else { return nil }

        ctx.evaluateScript("globalThis.__sstDone=false; globalThis.__sstOut=null; globalThis.__sstErr=null;")
        let call = """
        (function(){
          try {
            var p = globalThis.__sstH['request']({ source: \(jsLiteral(src)), action: 'musicUrl', info: \(json) });
            Promise.resolve(p).then(function(v){ globalThis.__sstOut = v; globalThis.__sstDone = true; },
                                    function(e){ globalThis.__sstErr = String(e); globalThis.__sstDone = true; });
          } catch(e) { globalThis.__sstErr = String(e); globalThis.__sstDone = true; }
        })();
        """
        ctx.evaluateScript(call)
        // 最多等 5 秒；等待是协程式让出，不会占住主线程的空转
        for _ in 0..<42 {
            if ctx.evaluateScript("globalThis.__sstDone === true")?.toBool() == true { break }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        guard let v = ctx.evaluateScript("globalThis.__sstOut"), !v.isUndefined, !v.isNull else { return nil }
        let s = v.toString() ?? ""
        return s.hasPrefix("http") ? s : nil
    }

    private func interval(_ sec: Double) -> String {
        guard sec > 0 else { return "03:00" }
        return String(format: "%02d:%02d", Int(sec) / 60, Int(sec) % 60)
    }
}
