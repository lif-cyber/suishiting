import SwiftUI
import UIKit
import ImageIO

// MARK: - 图片加载
//
// 原来每个封面都用 AsyncImage。它有三个硬伤，正好都会表现成「一排灰块」：
//   1. 失败一次就永久放弃，不退避不重试（地铁里刷一下，这一屏就全灰）；
//   2. 不落盘，每次冷启动重下（URLCache.shared 换过之后更不保证命中）；
//   3. 不发 UA / Referer，酷我、网易、酷狗的图床对裸请求会偶发 403。
// 这里自己实现一个：内存 + 磁盘缓存、合并并发、失败退避重试一次、带浏览器 UA。
//
// 另外加了「按目标像素解码」：列表里显示 44pt 的封面，原来会把 1000×1000 的原图
// 整张解进内存，一屏二十行就是二十张全尺寸位图。现在按用途给 maxPixel，
// 用 ImageIO 直接出缩略图；播放页那种要全屏放大的不传 maxPixel，画质保持原样。

final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()

    private let mem = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let dir: URL
    private var memoryObserver: NSObjectProtocol?
    private var writes = 0

    /// 磁盘缓存上限。不设的话这个目录只写不删，几个月后就是几百 MB。
    private static let diskLimit: Int64 = 120 * 1024 * 1024

    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("RemoteImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        mem.countLimit = 400
        mem.totalCostLimit = 64 * 1024 * 1024

        // 系统发内存警告时主动把内存缓存清掉，别等系统杀后台
        let mem = self.mem
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            mem.removeAllObjects()
        }
    }

    func cached(_ url: String) -> UIImage? {
        mem.object(forKey: url as NSString)
    }

    /// maxPixel > 0 时按长边缩到这个尺寸解码；0 表示保持原尺寸（播放页、详情页大图用）
    func image(_ raw: String, maxPixel: Int = 0) async -> UIImage? {
        // 进来先归一：{size} 模板、http→https、中文路径编码。
        // 这几步少做一步，这张图就是「灰块」，而不是「失败」。
        let url = CoverURL.normalize(raw)
        guard !url.isEmpty, let u = URL(string: url) else { return nil }

        // 缩略图与原图分开缓存，键后缀带尺寸
        let key = maxPixel > 0 ? "\(url)#\(maxPixel)" : url
        if let hit = mem.object(forKey: key as NSString) { return hit }

        lock.lock()
        if let running = inflight[key] {
            lock.unlock()
            return await running.value
        }
        let dir = self.dir
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            let file = dir.appendingPathComponent(ImageLoader.fileKey(key))
            if let data = try? Data(contentsOf: file), let img = ImageLoader.decode(data, maxPixel: maxPixel) {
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
                } else if host.contains("kugou.cn") || host.contains("kugou.com") {
                    req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
                } else if host.contains("migu.cn") {
                    req.setValue("https://music.migu.cn/", forHTTPHeaderField: "Referer")
                }
            }

            // 封面是「有没有」的问题，不是「快不快」的问题：多试两次，退避拉长一点
            for attempt in 0..<3 {
                if Task.isCancelled { return nil }
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode),
                   let img = ImageLoader.decode(data, maxPixel: maxPixel) {
                    try? data.write(to: file, options: .atomic)
                    return img
                }
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: attempt == 0 ? 350_000_000 : 900_000_000)
                }
            }
            return nil
        }
        inflight[key] = task
        lock.unlock()

        let img = await task.value

        lock.lock()
        inflight[key] = nil
        writes += 1
        let shouldTrim = writes % 40 == 0
        lock.unlock()

        if shouldTrim {
            let d = dir
            Task.detached(priority: .utility) { ImageLoader.trim(d, limit: ImageLoader.diskLimit) }
        }

        if let img {
            mem.setObject(img, forKey: key as NSString, cost: Int(img.size.width * img.size.height * 4))
        }
        return img
    }

    /// 用 ImageIO 按长边出缩略图；maxPixel = 0 时退回原图
    static func decode(_ data: Data, maxPixel: Int) -> UIImage? {
        guard maxPixel > 0 else { return UIImage(data: data) }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else {
            return UIImage(data: data)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        return UIImage(data: data)
    }

    /// 每写 40 张检查一次目录体积，超上限就按修改时间从旧到新删
    private static func trim(_ dir: URL, limit: Int64) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return }

        let total = files.reduce(Int64(0)) { sum, f in
            let v = try? f.resourceValues(forKeys: [.fileSizeKey])
            return sum + Int64(v?.fileSize ?? 0)
        }
        guard total > limit else { return }

        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }
        var now = total
        for f in sorted where now > limit {
            let v = try? f.resourceValues(forKeys: [.fileSizeKey])
            try? FileManager.default.removeItem(at: f)
            now -= Int64(v?.fileSize ?? 0)
        }
    }

    /// 当前磁盘缓存体积（字节）
    func cacheSize() -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return 0 }
        return files.reduce(Int64(0)) { sum, f in
            sum + Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// 设置里的「清除图片缓存」。只删封面文件，不动收藏/歌单/本地音乐。
    func clearCache() {
        mem.removeAllObjects()
        lock.lock()
        inflight.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        URLCache.shared.removeAllCachedResponses()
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
    /// >0 时按长边缩略解码，给小尺寸封面用；大图保持 0（原尺寸）
    var maxPixel: Int = 0
    @State private var image: UIImage?

    init(url: String, contentMode: ContentMode = .fill, maxPixel: Int = 0) {
        self.url = CoverURL.normalize(url)
        self.contentMode = contentMode
        self.maxPixel = maxPixel
    }

    private var cacheKey: String {
        maxPixel > 0 ? "\(url)#\(maxPixel)" : url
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
        .task(id: cacheKey) {
            guard !url.isEmpty else { image = nil; return }
            if let hit = ImageLoader.shared.cached(url), maxPixel == 0 {
                image = hit
                return
            }
            if let hit = ImageLoader.shared.cached(cacheKey) {
                image = hit
                return
            }
            let img = await ImageLoader.shared.image(url, maxPixel: maxPixel)
            // 滚过去的行已经取消等待，就别再赋值触发一次无意义的布局
            guard !Task.isCancelled else { return }
            if let img { image = img }
        }
    }
}
