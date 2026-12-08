import Foundation
import SwiftUI
import ActivityKit

// MARK: - 实时活动（锁屏卡片 / 灵动岛）
//
// 这个结构 App 和 Widget 两个 target 都要编译，所以放在 Shared 目录。
// 注意：ContentState 每秒会被整包重发一次，所以字段一律保持「短」——
// 千万不要把封面图塞进来（每帧几十 KB，一小时能写几十 MB 的 IPC）。

struct NowPlayingAttributes: ActivityAttributes {

    struct ContentState: Codable, Hashable {
        var title: String = ""
        var artist: String = ""
        /// 当前歌词行
        var lyric: String = ""
        /// 下一句，锁屏上做「预告」
        var nextLyric: String = ""
        var progress: Double = 0
        var elapsed: Double = 0
        var total: Double = 0
        var isPlaying: Bool = false
        /// 4 根律动条的高度（0…1）
        var bars: [Double] = [0.2, 0.2, 0.2, 0.2]
        /// 封面取色的十六进制，比如 "FA2D48"
        var accent: String = "FA2D48"
    }

    /// 用来判断「是不是同一首歌」，避免每次更新都重建活动
    var songKey: String = ""
}

// MARK: - 颜色

extension Color {
    /// "FA2D48" / "#FA2D48" -> Color
    init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(
            .sRGB,
            red: Double((v >> 16) & 0xFF) / 255.0,
            green: Double((v >> 8) & 0xFF) / 255.0,
            blue: Double(v & 0xFF) / 255.0,
            opacity: 1
        )
    }

    /// 失败时退回默认红
    static func accent(_ hex: String) -> Color {
        Color(hexString: hex) ?? Color(red: 0.98, green: 0.18, blue: 0.28)
    }
}
