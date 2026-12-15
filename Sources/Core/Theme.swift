import SwiftUI
import UIKit

// 设计 token 全部取自原网页 :root 变量，保证视觉一致性
enum Theme {
    static let bg = Color.dyn(light: 0xFFFFFF, dark: 0x000000)
    static let bg2 = Color.dyn(light: 0xF2F2F7, dark: 0x1C1C1E)
    static let fill = Color.dyn(light: 0xF0F0F4, dark: 0x2C2C2E)
    static let label = Color.dyn(light: 0x1C1C1E, dark: 0xFFFFFF)
    static let label2 = Color.dyn(light: 0x3C3C43, dark: 0xEBEBF5).opacity(0.62)
    static let label3 = Color.dyn(light: 0x3C3C43, dark: 0xEBEBF5).opacity(0.34)
    static let sep = Color.dyn(light: 0x3C3C43, dark: 0x545458).opacity(0.16)
    static let tint = Color(hex: 0xFA2D48)

    /// 界面字号统一入口：全工程 .system(size:) 都走这里，乘上设置里的缩放系数。
    /// 之前 249 处全是写死点数，系统「文字大小」对它完全无效。
    static func size(_ base: CGFloat) -> CGFloat {
        let f = Library.shared.prefs.uiScale
        let clamped = min(1.20, max(0.85, f))
        return (base * clamped).rounded()
    }
    static let blue = Color(hex: 0x007AFF)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    static func dyn(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { trait in
            UIColor(hex: trait.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}

// MARK: - 封面取色
//
// 不做 k-means（重且没必要）：把封面缩到 12×12，挑「饱和度×亮度」得分最高的
// 那一格，再统一把饱和度和亮度抬到能当强调色的水平。
// 结果是灰度封面（黑白专辑）直接返回 nil，界面退回品牌红，不会出现一片泥色。

enum AccentPalette {
    static let fallback = "FA2D48"

    static func hex(from image: UIImage) -> String? {
        guard let cg = image.cgImage else { return nil }

        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &pixels,
            width: side, height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        var bestScore = -1.0
        var best: (r: Double, g: Double, b: Double, sat: Double) = (0, 0, 0, 0)

        for i in 0..<(side * side) {
            let r = Double(pixels[i * 4]) / 255.0
            let g = Double(pixels[i * 4 + 1]) / 255.0
            let b = Double(pixels[i * 4 + 2]) / 255.0
            let mx = max(r, max(g, b))
            let mn = min(r, min(g, b))
            // 太暗的边角（黑边）不参与评选
            guard mx > 0.12 else { continue }
            let sat = mx <= 0.0001 ? 0 : (mx - mn) / mx
            let score = sat * 0.78 + mx * 0.22
            if score > bestScore {
                bestScore = score
                best = (r, g, b, sat)
            }
        }

        // 黑白/灰阶封面：别硬造一个颜色出来
        guard bestScore >= 0, best.sat >= 0.22 else { return nil }

        let base = UIColor(red: best.r, green: best.g, blue: best.b, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        guard base.getHue(&h, saturation: &s, brightness: &v, alpha: &a) else { return nil }

        // 当强调色用：饱和度够高才跳得出来，亮度压到 0.9 免得刺眼
        let tuned = UIColor(
            hue: h,
            saturation: min(max(s, 0.62), 0.95),
            brightness: min(max(v, 0.72), 0.95),
            alpha: 1
        )

        var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
        guard tuned.getRed(&tr, green: &tg, blue: &tb, alpha: &ta) else { return nil }
        return String(
            format: "%02X%02X%02X",
            Int((tr * 255).rounded()),
            Int((tg * 255).rounded()),
            Int((tb * 255).rounded())
        )
    }
}
