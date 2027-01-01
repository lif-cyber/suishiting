import Foundation
import JavaScriptCore

// MARK: - 3.14.0 在线 JS 插件引擎（对标 MusicFree / LX Music）
//
// 与安卓 JsPluginEngine 使用同一套插件契约：
//   module.exports = { platform, search(kw, page), getMediaSource(song, quality), getLyric(song) }
// 插件脚本来自线上 sources.json 的 plugins_v2（内联 script 或 script_url，按 id+version 缓存）。
// 宿主注入同步的 request / crypto / utils，签名、加密、二次跳转全在脚本里完成；
// 换音源只需改线上脚本或 URL，IPA 不用重新打包。

final class JsPluginEngine {
    static let shared = JsPluginEngine()

    private let queue = DispatchQueue(label: "com.suishiting.jsplugin")
    private var ctx: JSContext?
    private var loaded: [String: String] = [:]

    private static let glue = """
    var __plugins = {};
    function __sload(id, script) {
      try {
        var module = { exports: {} };
        var fn = new Function('module','exports','require','request','crypto','utils','console', script + '\\n;return module.exports;');
        var out = fn(module, module.exports, function(n){ return {}; }, __srequest, __scrypto, __sutils, console);
        __plugins[id] = (out && (out.search || out.getMediaSource || out.getLyric)) ? out : module.exports;
        return JSON.stringify({ok:true});
      } catch (e) { return JSON.stringify({ok:false, error:String(e && e.message || e)}); }
    }
    function __scall(id, method, argsJson) {
      var m = __plugins[id];
      if (!m) return JSON.stringify({ok:false, error:'plugin not loaded'});
      var fn = m[method];
      if (typeof fn !== 'function') return JSON.stringify({ok:false, error:'method missing: ' + method});
      var args = JSON.parse(argsJson || '[]');
      try {
        var r = fn.apply(m, args);
        return JSON.stringify({ok:true, data: (r === undefined ? null : r)});
      } catch (e) { return JSON.stringify({ok:false, error:String(e && e.message || e)}); }
    }
    """

    private init() {
        let c = JSContext()!
        c.exceptionHandler = { _, e in
            Log.add("[jsplugin] JS exception: \(e?.toString() ?? "")")
        }
        let request: @convention(block) (String, String, String, String, Double) -> String = { url, method, headersJson, body, timeout in
            JsPluginEngine.syncRequest(url: url, method: method, headersJson: headersJson, body: body, timeoutMs: timeout)
        }
        let md5: @convention(block) (String) -> String = { Digest.md5($0) }
        let sha1: @convention(block) (String) -> String = { Digest.sha1($0) }
        let sha256: @convention(block) (String) -> String = { Digest.sha256($0) }
        let hmac: @convention(block) (String, String) -> String = { Digest.hmac($0, key: $1, algo: "sha256") }
        let b64e: @convention(block) (String) -> String = { Data($0.utf8).base64EncodedString() }
        let b64d: @convention(block) (String) -> String = {
            guard let d = Data(base64Encoded: $0, options: .ignoreUnknownCharacters) else { return "" }
            return String(data: d, encoding: .utf8) ?? ""
        }
        c.setObject(unsafeBitCast(request, to: AnyObject.self), forKeyedSubscript: "__sRequest" as NSString)
        c.setObject(unsafeBitCast(md5, to: AnyObject.self), forKeyedSubscript: "__md5" as NSString)
        c.setObject(unsafeBitCast(sha1, to: AnyObject.self), forKeyedSubscript: "__sha1" as NSString)
        c.setObject(unsafeBitCast(sha256, to: AnyObject.self), forKeyedSubscript: "__sha256" as NSString)
        c.setObject(unsafeBitCast(hmac, to: AnyObject.self), forKeyedSubscript: "__hmac" as NSString)
        c.setObject(unsafeBitCast(b64e, to: AnyObject.self), forKeyedSubscript: "__b64e" as NSString)
        c.setObject(unsafeBitCast(b64d, to: AnyObject.self), forKeyedSubscript: "__b64d" as NSString)
        let js = """
        function __srequest(url, opts) {
          opts = opts || {};
          var raw = __sRequest(String(url), String(opts.method || 'GET'), JSON.stringify(opts.headers || {}), opts.body == null ? '' : String(opts.body), Number(opts.timeout || 10000));
          var r = JSON.parse(raw);
          if (r.error) throw new Error(r.error);
          r.statusCode = r.status; r.data = r.body;
          return r;
        }
        var __scrypto = {
          md5: function(s){ return __md5(String(s)); },
          sha1: function(s){ return __sha1(String(s)); },
          sha256: function(s){ return __sha256(String(s)); },
          hmacSha256: function(s, k){ return __hmac(String(s), String(k)); },
          base64Encode: function(s){ return __b64e(String(s)); },
          base64Decode: function(s){ return __b64d(String(s)); }
        };
        var __sutils = { format: function(f){ return String(f); } };
        """ + JsPluginEngine.glue
        c.evaluateScript(js)
        ctx = c
    }

    private static func syncRequest(url: String, method: String, headersJson: String, body: String, timeoutMs: Double) -> String {
        guard let u = URL(string: url) else { return "{\"error\":\"bad url\"}" }
        let t = max(1.0, min(timeoutMs > 0 ? timeoutMs : 10000, 20000)) / 1000.0
        var req = URLRequest(url: u)
        req.httpMethod = (method.isEmpty ? "GET" : method).uppercased()
        req.timeoutInterval = t
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148", forHTTPHeaderField: "User-Agent")
        if let d = headersJson.data(using: .utf8), let h = try? JSONSerialization.jsonObject(with: d) as? [String: String] {
            for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
        }
        if req.httpMethod != "GET" && req.httpMethod != "HEAD" && !body.isEmpty {
            req.httpBody = Data(body.utf8)
        }
        let sem = DispatchSemaphore(value: 0)
        var result = "{\"error\":\"timeout\"}"
        let task = URLSession.shared.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            if let err { result = "{\"error\":\"\(err.localizedDescription.replacingOccurrences(of: "\"", with: "'"))\"}"; return }
            guard let http = resp as? HTTPURLResponse else { return }
            var hs: [String: String] = [:]
            for (k, v) in http.allHeaderFields { hs[String(describing: k)] = String(describing: v) }
            let obj: [String: Any] = [
                "status": http.statusCode,
                "body": String(data: data ?? Data(), encoding: .utf8) ?? "",
                "headers": hs
            ]
            if let j = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: j, encoding: .utf8) { result = s }
        }
        task.resume()
        _ = sem.wait(timeout: .now() + t + 2.0)
        return result
    }

    /// 与安卓 scriptOf 对齐：内联 script 优先，其次经缓存下载 script_url
    func script(for src: RemoteSource) -> String? {
        if let s = src.script, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
        guard let url = src.scriptUrl, !url.isEmpty else { return nil }
        let file = Store.dir.appendingPathComponent("js_\(src.id).js")
        let stamp = "v\(src.version)\n"
        if let old = try? String(contentsOf: file, encoding: .utf8), old.hasPrefix(stamp) {
            return String(old.dropFirst(stamp.count))
        }
        guard let u = URL(string: url) else { return nil }
        let sem = DispatchSemaphore(value: 0)
        var script: String?
        URLSession.shared.dataTask(with: u) { data, _, _ in
            defer { sem.signal() }
            guard let data, var t = String(data: data, encoding: .utf8) else { return }
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("{"),
               let j = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any] {
                if let d = j["data"] as? String, d.contains("module.exports") { t = d }
                else if let s = j["script"] as? String, s.contains("module.exports") { t = s }
            }
            if t.contains("module.exports") || t.contains("exports.") { script = t }
        }.resume()
        _ = sem.wait(timeout: .now() + 10)
        if let script { try? (stamp + script).write(to: file, atomically: true, encoding: .utf8) }
        return script
    }

    private func loaded(_ id: String, _ script: String) -> Bool {
        if loaded[id] == script { return true }
        guard let ctx else { return false }
        let args = [id, script]
        guard let arr = try? JSONSerialization.data(withJSONObject: args), let js = String(data: arr, encoding: .utf8) else { return false }
        let out = ctx.evaluateScript("__sload(\(String(js.dropFirst().dropLast())))")?.toString() ?? ""
        let ok = out.contains("\"ok\":true")
        if ok { loaded[id] = script }
        return ok
    }

    private func jsQuote(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let t = String(data: d, encoding: .utf8) else { return "\"\"" }
        return String(t.dropFirst().dropLast())
    }

    private func call(_ id: String, _ script: String, _ method: String, _ args: [Any], timeoutMs: Double) -> Any? {
        var boxed: Any?
        queue.sync {
            guard self.loaded(id, script), let ctx = self.ctx else { return }
            guard let ad = try? JSONSerialization.data(withJSONObject: args), let argsJson = String(data: ad, encoding: .utf8) else { return }
            let js = "__scall(\(jsQuote(id)),\(jsQuote(method)),\(jsQuote(argsJson)))"
            let out = ctx.evaluateScript(js)?.toString() ?? ""
            guard let od = out.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: od) as? [String: Any] else { return }
            if (j["ok"] as? Bool) == true { boxed = j["data"] }
        }
        return boxed
    }

    func search(_ keyword: String, src: RemoteSource) async -> [Song] {
        guard let script = script(for: src), let res = call(src.id, script, "search", [keyword, 1], timeoutMs: 12000) else { return [] }
        guard let d = try? JSONSerialization.data(withJSONObject: res), let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
        var out: [Song] = []
        for it in arr.prefix(40) {
            let name = (it["title"] as? String) ?? (it["name"] as? String) ?? ""
            let id = (it["id"] as? String) ?? (it["mid"] as? String) ?? ""
            if name.isEmpty || id.isEmpty { continue }
            var dur = (it["duration"] as? Double) ?? 0
            if dur > 10000 { dur /= 1000 }
            out.append(Song(id: id, name: name, artist: (it["artist"] as? String) ?? (it["singer"] as? String) ?? "", album: it["album"] as? String ?? "", cover: it["cover"] as? String ?? "", duration: dur, source: src.id, url: ""))
        }
        return out
    }

    func resolve(_ song: Song, src: RemoteSource) async -> String? {
        guard let script = script(for: src) else { return nil }
        let info: [String: Any] = ["id": song.id, "mid": song.id, "title": song.name, "name": song.name, "artist": song.artist, "album": song.album, "duration": Int(song.duration * 1000), "platform": src.platform ?? ""]
        guard let res = call(src.id, script, "getMediaSource", [info, 999], timeoutMs: 15000) else { return nil }
        if let s = res as? String { return s.hasPrefix("http") || s.hasPrefix("//") ? (s.hasPrefix("//") ? "https:" + s : s) : nil }
        if let d = res as? [String: Any], let u = d["url"] as? String, !u.isEmpty { return u }
        return nil
    }

    func lyric(_ song: Song, src: RemoteSource) async -> String? {
        guard let script = script(for: src) else { return nil }
        let info: [String: Any] = ["id": song.id, "mid": song.id, "title": song.name, "name": song.name, "artist": song.artist, "album": song.album, "duration": Int(song.duration * 1000), "platform": src.platform ?? ""]
        guard let res = call(src.id, script, "getLyric", [info], timeoutMs: 10000) else { return nil }
        if let s = res as? String, !s.isEmpty { return s }
        if let d = res as? [String: Any] {
            for k in ["rawLrc", "lyric", "lrc"] { if let l = d[k] as? String, !l.isEmpty { return l } }
        }
        return nil
    }
}
