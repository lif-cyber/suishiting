import SwiftUI
import UIKit

// MARK: - 设计令牌（与 UIKit 版同一套色值）
enum SST {
    static let accent  = Color(red: 0.980, green: 0.176, blue: 0.282)   // #FA2D48
    static let accent2 = Color(red: 1.000, green: 0.384, blue: 0.455)   // #FF6274
    static let cardR: CGFloat = 18
    static let coverR: CGFloat = 14
    static let inlineR: CGFloat = 8
    static let page: CGFloat = 20

    static var canvas: Color   { Color(UIColor.sstBG) }
    static var bg: Color       { .clear }
    static var card: Color     { Color(UIColor.sstCard) }
    static var ink: Color      { Color(UIColor.sstInk) }
    static var sub: Color      { Color(UIColor.sstSub) }
    static var tertiary: Color { Color(UIColor.sstTertiary) }
    static var hair: Color     { Color(UIColor.sstHair) }

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
    static let hero  = font(34, .bold)
    static let pageT = font(22, .bold)
    static let cardT = font(20, .semibold)
    static let key   = font(17, .semibold)
    static let base  = font(15)
    static let mini  = font(11.5)
}

extension UIColor {
    static let sstBG = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(white: 0.024, alpha: 1) : UIColor(white: 0.976, alpha: 1)
    }
    static let sstCard = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.06) : UIColor(white: 0, alpha: 0.05)
    }
    static let sstInk = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(white: 0.98, alpha: 1) : UIColor(white: 0.04, alpha: 1)
    }
    static let sstSub = UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.62) : UIColor(white: 0, alpha: 0.60)
    }
    static let sstTertiary = UIColor { t in
        UIColor(white: t.userInterfaceStyle == .dark ? 1 : 0, alpha: 0.32)
    }
    static let sstHair = UIColor { t in
        UIColor(white: t.userInterfaceStyle == .dark ? 1 : 0, alpha: 0.10)
    }
}

// MARK: - 玻璃
/// iOS 26 起交给系统液态玻璃，老系统退回材质近似
struct Glass: ViewModifier {
    var radius: CGFloat = SST.cardR
    var tint: Double = 0

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
        } else {
            fallback(content)
        }
    }

    private func fallback(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .background { shape.fill(.ultraThinMaterial) }
            .background {
                shape.fill(LinearGradient(colors: [Color.white.opacity(0.12),
                                                   Color.white.opacity(0.03)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.06)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing),
                                   lineWidth: 0.8)
            }
            .overlay(alignment: .top) {
                LinearGradient(colors: [.white.opacity(0.14), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 1.2)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.20), radius: 26, x: 0, y: 12)
            .shadow(color: .black.opacity(0.08), radius: 3, x: 0, y: 1)
    }
}

/// 全局画布：一层很淡的色雾，玻璃才有东西可折射
struct AppBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                SST.canvas
                RadialGradient(colors: [SST.accent.opacity(0.30), .clear],
                               center: .init(x: 0.12, y: 0.02),
                               startRadius: 0, endRadius: geo.size.height * 0.55)
                RadialGradient(colors: [SST.accent2.opacity(0.18), .clear],
                               center: .init(x: 0.9, y: 0.42),
                               startRadius: 0, endRadius: geo.size.height * 0.5)
            }
        }
        .ignoresSafeArea()
    }
}
extension View {
    func glass(_ radius: CGFloat = SST.cardR, tint: Double = 0) -> some View {
        modifier(Glass(radius: radius, tint: tint))
    }
}

// MARK: - 色彩工具（Alger 那套：主色取平均 → 三段渐变 → 亮暗自动反转字色）
extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
    var ui: UIColor { UIColor(self) }

    func lightened(_ amount: CGFloat) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(uiColor: UIColor(hue: h, saturation: max(0, s - amount * 0.25),
                                     brightness: min(1, b + amount), alpha: a))
    }
    func darkened(_ amount: CGFloat) -> Color {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(uiColor: UIColor(hue: h, saturation: min(1, s + amount * 0.15),
                                     brightness: max(0, b - amount), alpha: a))
    }
}

func luminosity(_ c: UIColor) -> CGFloat {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    c.getRed(&r, green: &g, blue: &b, alpha: &a)
    func f(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.052) / 0.336, 2.4) }
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
}

func contrastRatio(_ a: UIColor, _ b: UIColor) -> CGFloat {
    let l1 = luminosity(a), l2 = luminosity(b)
    let hi = max(l1, l2), lo = min(l1, l2)
    return (hi + 0.05) / (lo + 0.05)
}

/// 封面平均色（1x1 重绘取像素）
func averageColor(_ image: UIImage) -> UIColor {
    guard let cg = image.cgImage else { return .gray }
    let space = CGColorSpaceCreateDeviceRGB()
    var px = [UInt8](repeating: 0, count: 4)
    guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8,
                              bytesPerRow: 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .gray }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255,
                   blue: CGFloat(px[2]) / 255, alpha: 1)
}

/// 歌词高亮色：对比度不足就逐步提亮（WCAG 4.5）
func readable(_ color: Color, on background: UIColor = .black, min ratio: CGFloat = 4.5) -> Color {
    var result = color
    if contrastRatio(color.ui, background) < ratio {
        for step in stride(from: 0.08, through: 0.72, by: 0.08) {
            result = color.lightened(CGFloat(step))
            if contrastRatio(result.ui, background) >= ratio { return result }
        }
    }
    return result
}

/// 封面主色雾（提亮 / 压暗 / 黑 三段）
struct AuroraBackground: View {
    var base: Color
    var body: some View {
        ZStack {
            base.darkened(0.65)
            LinearGradient(
                stops: [
                    .init(color: base.lightened(0.30), location: 0),
                    .init(color: base, location: 0.44),
                    .init(color: .black, location: 1)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            LinearGradient(colors: [.clear, .black.opacity(0.9)],
                           startPoint: .center, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}


/// 仿系统滚动边缘：内容到屏幕边有一点柔化
struct EdgeBlur: View {
    enum Side { case top, bottom }
    var side: Side = .top
    var height: CGFloat = 74

    var body: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .mask(
                LinearGradient(colors: side == .top
                               ? [.black.opacity(0.85), .clear]
                               : [.clear, .black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            )
            .frame(height: height)
            .allowsHitTesting(false)
    }
}


/// 滚动时收起底部两条的信号
final class BarState: ObservableObject {
    static let shared = BarState()
    @Published var compact = false
}

extension View {
    /// iOS 18+ 才有滚动几何回调；老系统保持展开
    @ViewBuilder func compactOnScroll() -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y
            } action: { _, y in
                // y: 0 = 顶部；>60 视为往下翻，回到顶部立刻展开
                if y <= 0 { BarState.shared.compact = false }
                else if y >= 64 { BarState.shared.compact = true }
            }
        } else {
            self
        }
    }
}


// MARK: - 网络请求日志（诊断用）
struct NetEntry: Identifiable {
    let id = UUID()
    var time = Date()
    var url: String
    var status: Int
    var ms: Int
    var err: String = ""
}

enum NetLog {
    private static var items: [NetEntry] = []
    private static let lock = NSLock()

    static func record(_ url: String, status: Int, ms: Int, err: String = "") {
        lock.lock(); defer { lock.unlock() }
        var e = NetEntry(url: url, status: status, ms: ms)
        e.err = err
        items.append(e)
        if items.count > 120 { items.removeFirst(items.count - 120) }
    }

    static func dump() -> String {
        lock.lock(); defer { lock.unlock() }
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        var out = "最近 \(items.count) 次网络请求（新的在下）：\n"
        for e in items.suffix(60) {
            let path = e.url
                .replacingOccurrences(of: "https://", with: "")
                .prefix(70)
            out += "\(f.string(from: e.time)) [\(e.status)] \(e.ms)ms \(path)"
            if !e.err.isEmpty { out += "  ⚠️ \(e.err.prefix(48))" }
            out += "\n"
        }
        if items.isEmpty { out += "（无）\n" }
        return out
    }

    static func clear() {
        lock.lock(); defer { lock.unlock() }
        items.removeAll()
    }
}


extension UIImage {
    /// 等比缩到最长边 max 以内，省内存
    func downscaled(max: CGFloat) -> UIImage? {
        let w = size.width, h = size.height
        guard w > 0, h > 0, Swift.max(w, h) > max else { return self }
        let scale = max / Swift.max(w, h)
        let target = CGSize(width: w * scale, height: h * scale)
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: target, format: fmt).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
