import SwiftUI
import UIKit

// MARK: - 图片加载
//
// 原来每个封面都用 AsyncImage。它有三个硬伤，正好都会表现成「一排灰块」：
//   1. 失败一次就永久放弃，不退避不重试（地铁里刷一下，这一屏就全灰）；
//   2. 不落盘，每次冷启动重下（URLCache.shared 换过之后更不保证命中）；
//   3. 不发 UA / Referer，酷我、网易、酷狗的图床对裸请求会偶发 403。
// 这里自己实现一个：内存 + 磁盘缓存、合并并发、失败退避重试一次、带浏览器 UA。

final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()

    private let mem = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let dir: URL

    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("RemoteImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        mem.countLimit = 400
        mem.totalCostLimit = 64 * 1024 * 1024
    }

    func cached(_ url: String) -> UIImage? {
        mem.object(forKey: url as NSString)
    }

    func image(_ raw: String) async -> UIImage? {
        // 进来先归一：{size} 模板、http→https、中文路径编码。
        // 这几步少做一步，这张图就是「灰块」，而不是「失败」。
        let url = CoverURL.normalize(raw)
        guard !url.isEmpty, let u = URL(string: url) else { return nil }
        if let hit = cached(url) { return hit }

        lock.lock()
        if let running = inflight[url] {
            lock.unlock()
            return await running.value
        }
        let dir = self.dir
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            let file = dir.appendingPathComponent(ImageLoader.fileKey(url))
            if let data = try? Data(contentsOf: file), let img = UIImage(data: data) {
                return img
            }

            var req = URLRequest(url: u)
            req.timeoutInterval = 15
            req.setValue(ImageLoader.ua, forHTTPHeaderField: "User-Agent")
            // 各平台图床都按 Referer 判断来源，缺了会偶发 403（不是全部，所以很难复现）
            if let host = u.host {
                if host.contains("126.net") || host.contains("127.net") {
                    req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
                } else if host.contains("gtimg.cn") {
                    req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
                } else if host.contains("kuwo.cn") {
                    req.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")
                } else if host.contains("kugou.com") {
                    req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
                } else if host.contains("migu.cn") {
                    req.setValue("https://music.migu.cn/", forHTTPHeaderField: "Referer")
                }
            }

            // 封面是「有没有」的问题，不是「快不快」的问题：多试两次，退避拉长一点
            for attempt in 0..<3 {
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode),
                   let img = UIImage(data: data) {
                    try? data.write(to: file, options: .atomic)
                    return img
                }
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: attempt == 0 ? 350_000_000 : 900_000_000)
                }
            }
            return nil
        }
        inflight[url] = task
        lock.unlock()

        let img = await task.value

        lock.lock()
        inflight[url] = nil
        lock.unlock()

        if let img {
            mem.setObject(img, forKey: url as NSString, cost: Int(img.size.width * img.size.height * 4))
        }
        return img
    }

    /// 落盘文件名。Swift 的 hashValue 每次启动都变，不能拿来当缓存键。
    static func fileKey(_ s: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in s.utf8 {
            h = (h ^ UInt64(b)) &* 0x100_0000_01b3
        }
        return String(h, radix: 16)
    }
}

/// 加载中/失败都不占位，由外面铺兜底色（封面块、渐变卡都是这样处理的）
struct RemoteImage: View {
    var url: String
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    init(url: String, contentMode: ContentMode = .fill) {
        self.url = CoverURL.normalize(url)
        self.contentMode = contentMode
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            guard !url.isEmpty else { image = nil; return }
            if let hit = ImageLoader.shared.cached(url) {
                image = hit
                return
            }
            if let img = await ImageLoader.shared.image(url) {
                image = img
            }
        }
    }
}
