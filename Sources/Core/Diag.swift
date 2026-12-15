import Foundation
import SwiftUI

// MARK: - 诊断记录
//
// 出问题时最缺的是「现场」。以前你说「又不能听了」，我只能在猜音源挂了、
// 网络问题、还是这首歌本身取不到——谁也说不清。
//
// 这里把每次搜索和取址的结果都记下来（带耗时和错误摘要），
// 存进 Documents/diag.json，滚动保留最近 300 条。
// 记录本身是纯旁路：写失败、写满了都不影响播放。

struct DiagEvent: Codable, Identifiable {
    var id = UUID()
    var at: Date = Date()
    var source: String     // kuwo / netease / qq / kugou / migu / 远程源 id
    var op: String         // search / resolve
    var ok: Bool
    var ms: Int
    var detail: String
}

struct SourceStat: Identifiable {
    var source: String
    var ok: Int
    var fail: Int
    var avgMs: Int

    var id: String { source }
    var total: Int { ok + fail }
    var rate: Double { total == 0 ? 0 : Double(ok) / Double(total) }
}

final class Diag: ObservableObject {
    static let shared = Diag()

    /// 只在主线程写，UI 直接读
    @Published private(set) var events: [DiagEvent] = []

    private var buffer: [DiagEvent] = []
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "diag.record")
    private let file = "diag.json"
    private let cap = 300

    private var lastSave = Date.distantPast

    private init() {
        // 从后台线程首次访问也可能走到这里，所以读盘后统一回主线程赋值
        let loaded = Store.load([DiagEvent].self, file) ?? []
        buffer = loaded
        DispatchQueue.main.async { self.events = loaded }
    }

    /// 可以从任意线程调用
    func record(source: String, op: String, ok: Bool, ms: Int, detail: String) {
        let event = DiagEvent(source: source, op: op, ok: ok, ms: ms, detail: detail)
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.buffer.append(event)
            if self.buffer.count > self.cap {
                self.buffer.removeFirst(self.buffer.count - self.cap)
            }
            let snapshot = self.buffer
            self.lock.unlock()

            // 写盘节流：一次搜索会连记好几条，没必要每条都落盘
            if Date().timeIntervalSince(self.lastSave) > 2 {
                self.lastSave = Date()
                Store.save(snapshot, self.file)
            }

            DispatchQueue.main.async { self.events = snapshot }
        }
    }

    func clear() {
        queue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.buffer.removeAll()
            self.lock.unlock()
            Store.save([DiagEvent](), self.file)
            DispatchQueue.main.async { self.events = [] }
        }
    }

    /// 后台线程也能读的快照，给「取链排序」用。
    /// stats() 读的是主线程的 events，排源发生在后台，所以这里直接算 buffer。
    func snapshot(hours: Int = 24) -> [String: SourceStat] {
        let since = Date().addingTimeInterval(-Double(hours) * 3600)
        lock.lock()
        let copy = buffer
        lock.unlock()

        var map: [String: (ok: Int, fail: Int, sumMs: Int, n: Int)] = [:]
        for e in copy where e.at >= since {
            var cur = map[e.source] ?? (0, 0, 0, 0)
            if e.ok { cur.ok += 1 } else { cur.fail += 1 }
            cur.sumMs += e.ms
            cur.n += 1
            map[e.source] = cur
        }
        var out: [String: SourceStat] = [:]
        for pair in map {
            out[pair.key] = SourceStat(
                source: pair.key,
                ok: pair.value.ok,
                fail: pair.value.fail,
                avgMs: pair.value.n > 0 ? pair.value.sumMs / pair.value.n : 0
            )
        }
        return out
    }

    /// 每个源在最近若干小时里的成功/失败与平均耗时
    func stats(hours: Int = 24) -> [SourceStat] {
        let since = Date().addingTimeInterval(-Double(hours) * 3600)
        var map: [String: (ok: Int, fail: Int, sumMs: Int, n: Int)] = [:]

        for e in events where e.at >= since {
            var cur = map[e.source] ?? (0, 0, 0, 0)
            if e.ok { cur.ok += 1 } else { cur.fail += 1 }
            cur.sumMs += e.ms
            cur.n += 1
            map[e.source] = cur
        }

        // 不用 { key, v in } 的元组解构：不同 Swift 版本对它的支持不一致，
        // 写成单参数 + 显式取 key/value 永远不会踩坑
        return map.map { pair in
            SourceStat(
                source: pair.key,
                ok: pair.value.ok,
                fail: pair.value.fail,
                avgMs: pair.value.n > 0 ? pair.value.sumMs / pair.value.n : 0
            )
        }
        .sorted { $0.total > $1.total }
    }

    /// 最近失败的记录（诊断时先看这个）
    var failures: [DiagEvent] {
        events.reversed().filter { !$0.ok }.prefix(40).map { $0 }
    }

    /// 纯文本报告——可以直接复制发给我
    func reportText() -> String {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"

        var out = "随身听诊断报告\n"
        out += "生成时间：\(df.string(from: Date()))\n"
        out += "记录条数：\(events.count)\n"

        out += "\n== 各源表现（近 24 小时）==\n"
        let s = stats()
        if s.isEmpty {
            out += "（这段时间没有记录）\n"
        } else {
            for stat in s {
                let pct = Int((stat.rate * 100).rounded())
                out += "\(stat.source)：成功 \(stat.ok) / 失败 \(stat.fail) / 成功率 \(pct)% / 平均 \(stat.avgMs)ms\n"
            }
        }

        out += "\n== 最近失败 =="
        let f = failures
        if f.isEmpty {
            out += "\n（没有失败记录）\n"
        } else {
            out += "\n"
            for e in f.prefix(20) {
                out += "\(df.string(from: e.at)) [\(e.source)/\(e.op)] \(e.ms)ms  \(e.detail)\n"
            }
        }

        out += "\n== 最近记录 ==\n"
        for e in events.suffix(40) {
            let mark = e.ok ? "OK  " : "FAIL"
            out += "\(df.string(from: e.at)) \(mark) [\(e.source)/\(e.op)] \(e.ms)ms  \(e.detail)\n"
        }
        return out
    }
}
