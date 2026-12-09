import Foundation

// MARK: - 版本标签
//
// 换源时最坑的不是「取不到」，而是「取到了另一首」：
// 拿《晴天》去酷我搜，第一条常年是「晴天 (KTV版伴奏)」；去咪咕搜《稻香》，
// 回来的是「稻香 (Remix摇滚版)」；去网易搜，第一条是别人的翻唱。
// 这些地址大多能正常出声，听起来却完全不对，用户只会觉得「这软件乱播」。
//
// 这里只做一件事：识别标题里的版本词，给打分用。宁可换一个源，
// 也不要把伴奏/翻唱当成原曲放出去。

enum VersionTag {
    /// 明显是「另一个版本」的词。命中即扣分，扣到低于阈值就不会被选中
    private static let marks: [String] = [
        "伴奏", "消音", "卡拉ok", "karaoke", "ktv",
        "纯音乐", "instrumental", "钢琴版", "吉他版", "口琴版", "八音盒", "古筝版", "琵琶版",
        "片段", "试听", "截取", "铃声",
        "翻唱", "cover版", "cover:", "原唱:",
        "dj版", "dj ", "remix", "混音", "慢摇", "电音版",
        "现场版", "live版", "live 版", "演唱会", "音乐节",
        "男声版", "女声版", "童声", "儿歌", "搞笑", "恶搞",
        "串烧", "medley", "加速版", "降速版", "0.8x", "1.2x",
        "完整版", "高音质版", "重制版", "修复版", "怀旧版"
    ]

    /// 命中个数。0 表示标题看着就是正经原曲
    static func penalty(_ name: String) -> Int {
        let n = name.lowercased()
        var hits = 0
        for m in marks where n.contains(m) { hits += 1 }
        return hits
    }

    /// 候选标题里出现了、而目标标题里没有的版本词
    /// —— 搜「晴天」回来「晴天 (KTV版伴奏)」就是这种情况，直接判死。
    static func hasExtraTag(candidate: String, than want: String) -> Bool {
        let c = candidate.lowercased()
        let w = want.lowercased()
        for m in marks where c.contains(m) && !w.contains(m) { return true }
        return false
    }
}

// MARK: - 搜索结果排序

/// 搜索结果的打分。
///
/// 酷我的排序对原曲极不友好：搜「晴天」，前十条是
/// 「晴天 (KTV版伴奏)」「晴天 (DJ版)」「晴天 (Cover: 周杰伦)」「晴天 (片段)」，
/// 正经原曲排在后面甚至根本不返回。用户点第一条，自然就是错的版本。
enum SearchRank {
    static func score(_ s: Song, keyword: String) -> Int {
        var v = 0
        // 一个版本词扣 4 分：只要还有不带版本词的候选，它就排在后面
        v -= VersionTag.penalty(s.name) * 4

        let n = Song.normalize(s.name)
        let k = Song.normalize(keyword)
        if !n.isEmpty, !k.isEmpty {
            if n == k { v += 6 }
            else if n.hasPrefix(k) { v += 3 }
            else if n.contains(k) { v += 1 }
        }

        // 关键词里点了歌手名、结果也是这位歌手 → 明显更相关
        let a = Song.normalize(s.artist)
        if !k.isEmpty, !a.isEmpty, k.contains(a) { v += 5 }
        return v
    }
}

// MARK: - 封面地址归一
//
// 四个平台的图床各有各的毛病，任何一条没处理都是「一片灰块」：
//   · 酷狗给的是模板：https://imge.kugou.com/mcommon/{size}/xxx.png，不换 {size} 直接 404
//   · 网易、酷我、酷狗都会回 http://，全站开 ATS 才勉强能下，但走 HTTPS 更稳
//   · 咪咕的直链路径里带中文，URL(string:) 直接返回 nil
//   · 网易的封面带一长串 imageView 参数，既慢又容易被裁

enum CoverURL {
    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }

        s = s.replacingOccurrences(of: "{size}", with: "240")
        if s.hasPrefix("//") { s = "https:" + s }
        if s.hasPrefix("http://") { s = "https://" + s.dropFirst(7) }

        // 网易图床：去掉那串 imageView/watermark 参数，换成标准缩略图参数
        if let host = URL(string: s)?.host,
           host.contains("126.net") || host.contains("127.net") {
            if let cut = s.firstIndex(of: "?") { s = String(s[..<cut]) }
            s += "?param=400y400"
        }

        return encodeNonASCII(s)
    }

    /// 只编码非 ASCII，保留 ://?#&= 这些结构字符，别把本来就对的地址改坏
    static func encodeNonASCII(_ raw: String) -> String {
        guard raw.unicodeScalars.contains(where: { $0.value > 127 }) else { return raw }
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        allowed.insert(charactersIn: "-._~:/?#[]@!$&'()*+,;=%")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }
}
