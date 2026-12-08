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
